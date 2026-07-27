import Foundation

public enum OpenCodePaths {
    public static let cliTimeout: TimeInterval = 3
    public static let maxStdoutBytes = 64_1024

    public static func discover(userDefined path: String? = nil) -> URL? {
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
        let candidates = [
            home.appendingPathComponent(".local/share/opencode/opencode.db"),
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
