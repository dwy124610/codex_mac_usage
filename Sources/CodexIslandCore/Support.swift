import Foundation

public struct AppPaths: Equatable, Sendable {
    public var codexBarHistory: URL
    public var codexHome: URL
    public var codexBarCLI: URL

    public init(codexBarHistory: URL, codexHome: URL, codexBarCLI: URL) {
        self.codexBarHistory = codexBarHistory
        self.codexHome = codexHome
        self.codexBarCLI = codexBarCLI
    }

    public static func defaults(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> AppPaths {
        AppPaths(
            codexBarHistory: home
                .appendingPathComponent("Library/Application Support/com.steipete.codexbar/history/codex.json"),
            codexHome: home.appendingPathComponent(".codex"),
            codexBarCLI: URL(fileURLWithPath: "/Applications/CodexBar.app/Contents/Helpers/CodexBarCLI")
        )
    }
}

public enum TitleSanitizer {
    public static let maxRunes = 80

    public static func sanitize(_ raw: String) -> String {
        let trimmed = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        if trimmed.contains(where: { $0 == "/" || $0 == "\\" || $0 == "@" }) {
            return ""
        }
        var out = ""
        var count = 0
        var lastWasSpace = false
        for ch in trimmed {
            if ch.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) {
                continue
            }
            if ch.isWhitespace {
                if out.isEmpty || lastWasSpace { continue }
                out.append(" ")
                lastWasSpace = true
                count += 1
            } else {
                out.append(ch)
                lastWasSpace = false
                count += 1
            }
            if count >= maxRunes { break }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

enum AppleTime {
    static let epochOffset: TimeInterval = 978_307_200

    static func parse(_ value: Any?) -> Date? {
        if let string = value as? String {
            return ISO8601Parsing.date(from: string)
        }
        if let number = value as? Double {
            return Date(timeIntervalSince1970: number + epochOffset)
        }
        if let number = value as? Int {
            return Date(timeIntervalSince1970: Double(number) + epochOffset)
        }
        if let number = value as? NSNumber {
            return Date(timeIntervalSince1970: number.doubleValue + epochOffset)
        }
        return nil
    }
}

public enum ISO8601Parsing {
    public static func date(from string: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractional.date(from: string) { return date }
        let plain = ISO8601DateFormatter()
        plain.formatOptions = [.withInternetDateTime]
        return plain.date(from: string)
    }
}
