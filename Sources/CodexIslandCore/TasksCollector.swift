import Foundation

public enum TasksCollector {
    public static let activeWindow: TimeInterval = 120
    public static let maxFutureSkew: TimeInterval = 60
    public static let cliTimeout: TimeInterval = 5

    public static func collect(
        cliURL: URL,
        now: Date = Date()
    ) -> ([IslandTask], CollectorHealth) {
        guard FileManager.default.isExecutableFile(atPath: cliURL.path) else {
            return (
                [],
                CollectorHealth(
                    collector: .tasks,
                    status: .error,
                    checkedAt: now,
                    errorCode: .sourceUnavailable
                )
            )
        }

        let process = Process()
        process.executableURL = cliURL
        process.arguments = ["sessions", "--json"]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            return (
                [],
                CollectorHealth(
                    collector: .tasks,
                    status: .error,
                    checkedAt: now,
                    errorCode: .sourceUnavailable
                )
            )
        }

        let deadline = Date().addingTimeInterval(cliTimeout)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            return (
                [],
                CollectorHealth(
                    collector: .tasks,
                    status: .error,
                    checkedAt: now,
                    errorCode: .sourceUnavailable
                )
            )
        }

        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        if data.count > 1_048_576 {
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
                (item["provider"] as? String) == "codex",
                (item["state"] as? String) == "active",
                let id = item["id"] as? String,
                !id.isEmpty,
                let lastRaw = item["lastActivityAt"] as? String,
                let lastActivity = ISO8601Parsing.date(from: lastRaw),
                lastActivity <= now.addingTimeInterval(maxFutureSkew),
                now.timeIntervalSince(lastActivity) <= activeWindow
            else { continue }

            let started: Date
            if let startedRaw = item["startedAt"] as? String,
               let parsed = ISO8601Parsing.date(from: startedRaw) {
                if parsed > lastActivity { continue }
                started = parsed
            } else {
                started = lastActivity
            }

            let title = TitleSanitizer.sanitize((item["sessionName"] as? String) ?? "")
            tasks.append(
                IslandTask(
                    id: id,
                    title: title,
                    startedAt: started,
                    lastActivityAt: lastActivity
                )
            )
        }

        tasks.sort {
            if $0.startedAt != $1.startedAt { return $0.startedAt < $1.startedAt }
            return $0.id < $1.id
        }

        return (
            tasks,
            CollectorHealth(collector: .tasks, status: .ok, checkedAt: now)
        )
    }
}
