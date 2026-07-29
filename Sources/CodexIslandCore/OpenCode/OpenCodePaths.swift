import Foundation

public enum OpenCodePaths {
    public static let cliTimeout: TimeInterval = 3
    public static let maxStdoutBytes = 64_1024

    public static func executorDatabasePath(
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        homeDirectory.appendingPathComponent(
            ".local/share/codex-opencode-local/opencode/opencode.db"
        )
    }

    public static func discover(
        userDefined path: String? = nil,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        cliResolver: (() -> URL?)? = nil
    ) -> URL? {
        if let path, !path.isEmpty {
            let url = URL(fileURLWithPath: path)
            if FileManager.default.isReadableFile(atPath: url.path) {
                return url
            }
            return nil
        }
        if let localPath = defaultPath(homeDirectory: homeDirectory) {
            return localPath
        }
        return (cliResolver ?? detectViaCLI)()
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

    static func defaultPath(homeDirectory: URL) -> URL? {
        let candidates = [
            homeDirectory.appendingPathComponent(".local/share/opencode/opencode.db"),
            homeDirectory.appendingPathComponent(".local/share/opencode/opencode-v2.db"),
        ]
        for url in candidates {
            if FileManager.default.isReadableFile(atPath: url.path) {
                return url
            }
        }
        return nil
    }
}
