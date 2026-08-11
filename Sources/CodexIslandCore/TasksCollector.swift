import Foundation

public enum TasksCollector {
    /// Local session JSONL mtime window. Codex Desktop keeps writing during long
    /// tool turns (~45s gaps are common); 5 minutes avoids false idle mid-turn.
    public static let localWriteWindow: TimeInterval = 300
    public static let maxFutureSkew: TimeInterval = 60

    public static func collect(
        codexHome: URL = AppPaths.defaults().codexHome,
        now: Date = Date()
    ) -> ([IslandTask], CollectorHealth) {
        collectFromLocalSessions(codexHome: codexHome, now: now)
    }

    // MARK: - Local ~/.codex/sessions (Codex Desktop / CLI)

    /// Detect running Codex turns by recent JSONL writes under `sessions/`.
    /// Codex Desktop keeps appending while a turn is in progress; idle threads stop writing.
    public static func collectFromLocalSessions(
        codexHome: URL,
        now: Date = Date(),
        fileManager: FileManager = .default
    ) -> ([IslandTask], CollectorHealth) {
        let sessionsRoot = codexHome.appendingPathComponent("sessions", isDirectory: true)
        guard fileManager.fileExists(atPath: sessionsRoot.path) else {
            return (
                [],
                CollectorHealth(collector: .tasks, status: .ok, checkedAt: now)
            )
        }

        let titles = loadThreadTitles(codexHome: codexHome, fileManager: fileManager)
        let cutoff = now.addingTimeInterval(-localWriteWindow)
        var tasks: [IslandTask] = []
        var seenIDs = Set<String>()

        let enumerator = fileManager.enumerator(
            at: sessionsRoot,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey],
            options: [.skipsHiddenFiles]
        )

        while let item = enumerator?.nextObject() as? URL {
            guard item.pathExtension == "jsonl" else { continue }
            let values = try? item.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard values?.isRegularFile == true else { continue }
            guard let mtime = values?.contentModificationDate, mtime >= cutoff else { continue }
            // Reject clock-skewed files far in the future.
            guard mtime <= now.addingTimeInterval(maxFutureSkew) else { continue }

            guard let sessionID = sessionID(from: item) else { continue }
            if seenIDs.contains(sessionID) { continue }
            seenIDs.insert(sessionID)

            let meta = peekSessionMeta(file: item)
            let started = meta.startedAt ?? mtime
            let rawTitle = titles[sessionID]
                ?? meta.threadHint
                ?? ""
            var title = TitleSanitizer.sanitize(rawTitle)
            if title.isEmpty, let cwd = meta.cwd, !cwd.isEmpty {
                // last path component is sanitized (no slash) — good display fallback
                title = TitleSanitizer.sanitize((cwd as NSString).lastPathComponent)
            }
            if title.isEmpty {
                title = String(sessionID.prefix(8))
            }

            tasks.append(
                IslandTask(
                    id: sessionID,
                    title: title,
                    startedAt: min(started, mtime),
                    lastActivityAt: mtime,
                    source: .codex,
                    confidence: .inferred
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

    // MARK: - Helpers

    /// `session_index.jsonl` lines: `{"id":"...","thread_name":"...","updated_at":"..."}`.
    /// Later lines win for the same id.
    static func loadThreadTitles(
        codexHome: URL,
        fileManager: FileManager = .default
    ) -> [String: String] {
        let url = codexHome.appendingPathComponent("session_index.jsonl")
        guard fileManager.isReadableFile(atPath: url.path),
              let handle = try? FileHandle(forReadingFrom: url)
        else { return [:] }

        defer { try? handle.close() }
        // Index is append-only and usually small; cap to 8MB to stay safe.
        let data = handle.readData(ofLength: 8 * 1024 * 1024)
        guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else { return [:] }

        var map: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let row = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
                  let id = row["id"] as? String,
                  !id.isEmpty
            else { continue }
            if let name = row["thread_name"] as? String, !name.isEmpty {
                map[id] = name
            }
        }
        return map
    }

    /// Extract UUID from `rollout-…-<uuid>.jsonl`.
    public static func sessionID(from file: URL) -> String? {
        let name = file.deletingPathExtension().lastPathComponent
        // Prefer trailing UUID (standard rollout naming).
        let pattern = #"[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let range = NSRange(name.startIndex..<name.endIndex, in: name)
        guard let match = regex.firstMatch(in: name, range: range),
              let swiftRange = Range(match.range, in: name)
        else { return nil }
        return String(name[swiftRange]).lowercased()
    }

    private struct SessionMetaPeek {
        var startedAt: Date?
        var cwd: String?
        var threadHint: String?
    }

    /// Read only the first few KB for `session_meta` — safe on multi-hundred-MB rollouts.
    private static func peekSessionMeta(file: URL) -> SessionMetaPeek {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            return SessionMetaPeek()
        }
        defer { try? handle.close() }
        let data = handle.readData(ofLength: 16 * 1024)
        guard !data.isEmpty, let text = String(data: data, encoding: .utf8) else {
            return SessionMetaPeek()
        }

        var result = SessionMetaPeek()
        for line in text.split(whereSeparator: \.isNewline).prefix(30) {
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any]
            else { continue }
            let type = obj["type"] as? String
            let payload = obj["payload"] as? [String: Any] ?? [:]
            if type == "session_meta" {
                if let ts = obj["timestamp"] as? String {
                    result.startedAt = ISO8601Parsing.date(from: ts)
                }
                if result.startedAt == nil, let ts = payload["timestamp"] as? String {
                    result.startedAt = ISO8601Parsing.date(from: ts)
                }
                if let cwd = payload["cwd"] as? String {
                    result.cwd = cwd
                }
            }
        }
        return result
    }
}
