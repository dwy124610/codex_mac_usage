import Foundation

public actor OpenCodeQuotaCollector {
    private enum CLIResult: Sendable {
        case success(Data)
        case failure(CollectorErrorCode)
    }

    public static let freshness: TimeInterval = 15 * 60
    private static let refreshInterval: TimeInterval = 60
    private static let commandTimeout: TimeInterval = 2.5

    private var cliURL: URL
    private var cached: (QuotaSnapshot, CollectorHealth)?
    private var lastAttemptAt: Date?

    public init(cliURL: URL) {
        self.cliURL = cliURL
    }

    public func setCLIURL(_ url: URL) {
        guard cliURL != url else { return }
        cliURL = url
        cached = nil
        lastAttemptAt = nil
    }

    public func collect(now: Date) async -> (QuotaSnapshot, CollectorHealth) {
        if
            let cached,
            let lastAttemptAt,
            now.timeIntervalSince(lastAttemptAt) < Self.refreshInterval
        {
            return cached
        }

        lastAttemptAt = now
        let url = cliURL
        let result = await Task.detached(priority: .utility) {
            Self.runCLI(at: url)
        }.value

        let collected: (QuotaSnapshot, CollectorHealth)
        switch result {
        case .success(let data):
            collected = Self.parse(data: data, now: now)
        case .failure(let code):
            collected = (
                QuotaSnapshot(),
                CollectorHealth(
                    collector: .quota,
                    status: .error,
                    checkedAt: now,
                    errorCode: code
                )
            )
        }
        cached = collected
        return collected
    }

    public static func parse(
        data: Data,
        now: Date = Date()
    ) -> (QuotaSnapshot, CollectorHealth) {
        let invalid = (
            QuotaSnapshot(),
            CollectorHealth(
                collector: .quota,
                status: .error,
                checkedAt: now,
                errorCode: .invalidData
            )
        )
        guard
            let root = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
            let provider = root.first(where: { $0["provider"] as? String == "opencodego" }),
            provider["error"] == nil || provider["error"] is NSNull,
            let usage = provider["usage"] as? [String: Any],
            let updatedAt = AppleTime.parse(usage["updatedAt"]),
            updatedAt <= now,
            now.timeIntervalSince(updatedAt) <= freshness
        else {
            if
                let root = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
                root.contains(where: { $0["provider"] as? String == "opencodego" })
            {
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
            return invalid
        }

        var windows: [QuotaWindow] = []
        for value in usage.values {
            guard
                let raw = value as? [String: Any],
                let minutes = intValue(raw["windowMinutes"]),
                let kind = kind(for: minutes),
                let percent = doubleValue(raw["usedPercent"]),
                (0 ... 100).contains(percent),
                let resetsAt = AppleTime.parse(raw["resetsAt"]),
                resetsAt > now
            else { continue }
            windows.append(
                QuotaWindow(kind: kind, usedPercent: percent, resetsAt: resetsAt)
            )
        }

        guard windows.contains(where: { $0.kind == .weekly }) else {
            return (
                QuotaSnapshot(windows: windows),
                CollectorHealth(
                    collector: .quota,
                    status: .error,
                    checkedAt: now,
                    errorCode: .sourceUnavailable
                )
            )
        }
        return (
            QuotaSnapshot(windows: windows),
            CollectorHealth(collector: .quota, status: .ok, checkedAt: now)
        )
    }

    private static func runCLI(at url: URL) -> CLIResult {
        guard FileManager.default.isExecutableFile(atPath: url.path) else {
            return .failure(.sourceUnavailable)
        }

        let process = Process()
        let output = Pipe()
        process.executableURL = url
        process.arguments = ["usage", "--provider", "opencodego", "--json"]
        process.standardOutput = output
        process.standardError = Pipe()

        do {
            try process.run()
        } catch {
            return .failure(
                (error as NSError).code == NSFileReadNoPermissionError
                    ? .permissionDenied
                    : .sourceUnavailable
            )
        }

        let timeout = DispatchWorkItem {
            if process.isRunning {
                process.terminate()
            }
        }
        DispatchQueue.global(qos: .utility).asyncAfter(
            deadline: .now() + commandTimeout,
            execute: timeout
        )
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        timeout.cancel()
        guard process.terminationStatus == 0 else {
            return .failure(.sourceUnavailable)
        }
        return .success(data)
    }

    private static func kind(for minutes: Int) -> QuotaWindowKind? {
        switch minutes {
        case 300: .fiveHour
        case 10_080: .weekly
        default: nil
        }
    }

    private static func intValue(_ any: Any?) -> Int? {
        if let value = any as? Int { return value }
        if let number = any as? NSNumber { return number.intValue }
        return nil
    }

    private static func doubleValue(_ any: Any?) -> Double? {
        if let value = any as? Double { return value }
        if let number = any as? NSNumber { return number.doubleValue }
        return nil
    }
}
