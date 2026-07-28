import Darwin
import Foundation

public enum GrokTasksCollector {
    public static func collect(
        now: Date = Date(),
        grokHome: URL = GrokDefaults.grokHomeURL(),
        fileManager: FileManager = .default
    ) -> ([IslandTask], CollectorHealth) {
        let url = grokHome.appendingPathComponent("active_sessions.json")
        guard fileManager.fileExists(atPath: url.path) else {
            return (
                [],
                CollectorHealth(collector: .tasks, status: .ok, checkedAt: now)
            )
        }
        guard let data = try? Data(contentsOf: url) else {
            return (
                [],
                CollectorHealth(
                    collector: .tasks,
                    status: .error,
                    checkedAt: now,
                    errorCode: .invalidData
                )
            )
        }
        return parse(data: data, now: now)
    }

    public static func parse(data: Data, now: Date = Date()) -> ([IslandTask], CollectorHealth) {
        let error = CollectorHealth(
            collector: .tasks,
            status: .error,
            checkedAt: now,
            errorCode: .invalidData
        )
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            return ([], error)
        }

        var tasks: [IslandTask] = []
        for item in root {
            guard
                let id = item["session_id"] as? String,
                !id.isEmpty,
                let pid = intValue(item["pid"]),
                pid > 0,
                processAlive(pid)
            else { continue }

            let openedAt = ISO8601Parsing.date(from: item["opened_at"] as? String ?? "")
                ?? now
            let cwd = (item["cwd"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let project = cwd.isEmpty ? "" : (cwd as NSString).lastPathComponent
            let sanitized = TitleSanitizer.sanitize(project)
            let title = sanitized.isEmpty ? String(id.prefix(8)) : sanitized

            tasks.append(
                IslandTask(
                    id: "grok-\(id)",
                    title: title,
                    startedAt: openedAt,
                    lastActivityAt: now,
                    source: .grok,
                    confidence: .exact
                )
            )
        }

        tasks.sort {
            if $0.lastActivityAt != $1.lastActivityAt {
                return $0.lastActivityAt > $1.lastActivityAt
            }
            return $0.id < $1.id
        }
        return (
            tasks,
            CollectorHealth(collector: .tasks, status: .ok, checkedAt: now)
        )
    }

    private static func processAlive(_ pid: Int) -> Bool {
        kill(pid_t(pid), 0) == 0 || errno == EPERM
    }

    private static func intValue(_ raw: Any?) -> Int? {
        switch raw {
        case let v as Int: return v
        case let v as Int64: return Int(v)
        case let v as Double: return Int(v)
        case let v as NSNumber: return v.intValue
        case let v as String: return Int(v)
        default: return nil
        }
    }
}
