import Foundation

public enum OpenCodePaths {
    public static let cliTimeout: TimeInterval = 3
    public static let maxStdoutBytes = 64_1024

    private static func migrateRemoteDBIfNeeded() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let remoteNew = home.appendingPathComponent(".local/share/opencode/opencode.db.new")
        if !FileManager.default.isReadableFile(atPath: remoteNew.path) {
            return false
        }
        do {
            let localDB = home.appendingPathComponent(".local/share/opencode/opencode.db")
            // Replace existing DB with remote copy (archive old if needed)
            try? FileManager.default.removeItem(at: localDB)
            try FileManager.default.copyItem(at: remoteNew, to: localDB)
            // Copy WAL/shm for consistency (handles both .db-shm.new and .db.new-shm variants)
            let candidates = [
                (".local/share/opencode/opencode.db-shm.new", ".local/share/opencode/opencode.db-shm"),
                (".local/share/opencode/opencode.db-wal.new", ".local/share/opencode/opencode.db-wal"),
                (".local/share/opencode/opencode.db.new-shm", ".local/share/opencode/opencode.db-shm"),
                (".local/share/opencode/opencode.db.new-wal", ".local/share/opencode/opencode.db-wal"),
            ]
            for (newRel, localRel) in candidates {
                let newPath = home.appendingPathComponent(newRel)
                let localPath = home.appendingPathComponent(localRel)
                if FileManager.default.isReadableFile(atPath: newPath.path) {
                    try FileManager.default.copyItem(at: newPath, to: localPath)
                }
            }
            try? FileManager.default.removeItem(at: remoteNew)
            for (newRel, _) in candidates {
                let newPath = home.appendingPathComponent(newRel)
                try? FileManager.default.removeItem(at: newPath)
            }
            print("✅ Opencode remote DB migrated from .db.new* to main DB")
            return true
        } catch {
            print("⚠️ Remote DB migration failed: \(error)")
            return false
        }
    }

    public static func discover(userDefined path: String? = nil) -> URL? {
        _ = migrateRemoteDBIfNeeded()
        if let path, !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.isReadableFile(atPath: url.path) {
                return url
            }
            return nil
        }
        if let cliPath = detectViaCLI() {
            return cliPath
        }
        return defaultPath()
    }

    static func detectViaCLI() -> URL? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        process.arguments = ["opencode", "db", "path"]
        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr

        do {
            try process.run()
        } catch {
            return nil
        }

        let deadline = Date().addingTimeInterval(cliTimeout)
        while process.isRunning, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            return nil
        }

        let data = stdout.fileHandleForReading.readDataToEndOfFile()
        guard !data.isEmpty, data.count <= maxStdoutBytes else { return nil }
        let raw = String(decoding: data, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty else { return nil }
        let url = URL(fileURLWithPath: raw)
        guard url.path.hasPrefix("/"),
              FileManager.default.isReadableFile(atPath: url.path) else { return nil }
        return url
    }

    static func defaultPath() -> URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let localDB = home.appendingPathComponent(".local/share/opencode/opencode.db")

        let candidates = [
            localDB,
            home.appendingPathComponent(".local/share/opencode/opencode-v2.db"),
        ]
        for url in candidates {
            if FileManager.default.isReadableFile(atPath: url.path) {
                return url
            }
        }
        let dir = home.appendingPathComponent(".local/share/opencode")
        if let contents = try? FileManager.default.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey]
        ) {
            let dbs = contents.filter { $0.pathExtension == "db" || $0.lastPathComponent.hasPrefix("opencode") }
            if let first = dbs.first {
                return first
            }
        }
        return nil
    }
}
