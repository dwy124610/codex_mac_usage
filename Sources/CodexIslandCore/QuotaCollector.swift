import Foundation

public enum QuotaCollector {
    public static let freshness: TimeInterval = 15 * 60

    public static func read(fileURL: URL, now: Date = Date()) -> (QuotaSnapshot, CollectorHealth) {
        do {
            let data = try Data(contentsOf: fileURL)
            return parse(data: data, now: now)
        } catch {
            let code: CollectorErrorCode =
                (error as NSError).code == NSFileReadNoPermissionError
                ? .permissionDenied
                : .sourceUnavailable
            return (
                QuotaSnapshot(),
                CollectorHealth(collector: .quota, status: .error, checkedAt: now, errorCode: code)
            )
        }
    }

    public static func parse(data: Data, now: Date = Date()) -> (QuotaSnapshot, CollectorHealth) {
        let errorHealth = CollectorHealth(
            collector: .quota,
            status: .error,
            checkedAt: now,
            errorCode: .invalidData
        )
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let version = root["version"] as? Int,
            version == 1,
            let accounts = root["accounts"] as? [String: Any]
        else {
            return (QuotaSnapshot(), errorHealth)
        }

        let preferred = root["preferredAccountKey"] as? String
        guard let accountKey = selectAccount(preferred: preferred, accounts: accounts, now: now) else {
            return (
                QuotaSnapshot(),
                CollectorHealth(
                    collector: .quota,
                    status: .error,
                    checkedAt: now,
                    errorCode: .sourceUnavailable
                )
            )
        }

        guard let windowsRaw = accounts[accountKey] as? [[String: Any]] else {
            return (QuotaSnapshot(), errorHealth)
        }

        let windows = currentWindows(from: windowsRaw, now: now, maximumAge: freshness)
        let hasWeekly = windows.contains(where: { $0.kind == .weekly })
        if hasWeekly {
            return (
                QuotaSnapshot(windows: windows),
                CollectorHealth(collector: .quota, status: .ok, checkedAt: now)
            )
        }
        // The history file is only refreshed while CodexBar is running. A cold launch of
        // Codex Island must still show the reset date from a non-expired window, while
        // keeping error health so callers know that the percentage itself is stale.
        let nonExpiredWindows = currentWindows(from: windowsRaw, now: now, maximumAge: nil)
        return (
            QuotaSnapshot(windows: nonExpiredWindows),
            CollectorHealth(
                collector: .quota,
                status: .error,
                checkedAt: now,
                errorCode: .sourceUnavailable
            )
        )
    }

    private static func selectAccount(
        preferred: String?,
        accounts: [String: Any],
        now: Date
    ) -> String? {
        if let preferred, accounts[preferred] != nil {
            return preferred
        }

        var bestKey: String?
        var bestCaptured: Date?
        for (key, value) in accounts {
            guard let windows = value as? [[String: Any]] else { continue }
            for window in windows {
                guard let entries = window["entries"] as? [[String: Any]] else { continue }
                for entry in entries {
                    guard let captured = AppleTime.parse(entry["capturedAt"]), captured <= now else {
                        continue
                    }
                    if let best = bestCaptured {
                        if captured > best || (captured == best && (bestKey.map { key < $0 } ?? false)) {
                            bestCaptured = captured
                            bestKey = key
                        }
                    } else {
                        bestCaptured = captured
                        bestKey = key
                    }
                }
            }
        }
        return bestKey
    }

    private static func currentWindows(
        from windowsRaw: [[String: Any]],
        now: Date,
        maximumAge: TimeInterval?
    ) -> [QuotaWindow] {
        var best: [QuotaWindowKind: (captured: Date, percent: Double, resets: Date)] = [:]

        for window in windowsRaw {
            guard
                let name = window["name"] as? String,
                let minutes = window["windowMinutes"] as? Int,
                let kind = mapKind(name: name, minutes: minutes),
                let entries = window["entries"] as? [[String: Any]]
            else { continue }

            for entry in entries {
                guard
                    let captured = AppleTime.parse(entry["capturedAt"]),
                    let resets = AppleTime.parse(entry["resetsAt"]),
                    captured <= now,
                    let percent = doubleValue(entry["usedPercent"]),
                    percent >= 0, percent <= 100,
                    resets > now
                else { continue }
                if let maximumAge, now.timeIntervalSince(captured) > maximumAge {
                    continue
                }

                if let existing = best[kind] {
                    if captured > existing.captured {
                        best[kind] = (captured, percent, resets)
                    }
                } else {
                    best[kind] = (captured, percent, resets)
                }
            }
        }

        var result: [QuotaWindow] = []
        for kind in [QuotaWindowKind.fiveHour, .weekly] {
            if let item = best[kind] {
                result.append(QuotaWindow(kind: kind, usedPercent: item.percent, resetsAt: item.resets))
            }
        }
        return result
    }

    private static func mapKind(name: String, minutes: Int) -> QuotaWindowKind? {
        if name == "session", minutes == 300 { return .fiveHour }
        if name == "weekly", minutes == 10080 { return .weekly }
        return nil
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        return nil
    }
}
