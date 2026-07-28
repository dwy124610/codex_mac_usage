import Foundation

struct GrokCredentials: Sendable {
    let accessToken: String
    let refreshToken: String?
    let email: String?
    let displayName: String?
    let teamId: String?
    let principalType: String?
    let authMode: String?
    let expiresAt: Date?
    let userId: String?

    var isExpired: Bool {
        guard let expiresAt else { return false }
        // Refresh a bit early so menu bar does not show a false "ok" state.
        return Date() >= expiresAt.addingTimeInterval(-60)
    }

    var loginMethod: String {
        switch authMode?.lowercased() {
        case "oidc": return "SuperGrok"
        case "session": return "session"
        case .some(let mode): return mode
        case nil: return "unknown"
        }
    }
}

enum AuthError: LocalizedError {
    case notFound
    case decodeFailed(String)
    case missingTokens

    var errorDescription: String? {
        switch self {
        case .notFound:
            return "未找到 ~/.grok/auth.json。请先运行 `grok login`。"
        case .decodeFailed(let message):
            return "解析 Grok 凭证失败: \(message)"
        case .missingTokens:
            return "auth.json 存在但没有可用 token，请重新 `grok login`。"
        }
    }
}

enum GrokCredentialsStore {
    static let oidcScopePrefix = "https://auth.x.ai::"
    static let legacySessionScope = "https://accounts.x.ai/sign-in"

    static func grokHomeURL(
        env: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL {
        if let custom = env["GROK_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
        }
        return fileManager.homeDirectoryForCurrentUser.appendingPathComponent(".grok", isDirectory: true)
    }

    static func authFileURL(
        env: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL {
        grokHomeURL(env: env, fileManager: fileManager).appendingPathComponent("auth.json")
    }

    static func load(
        env: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) throws -> GrokCredentials {
        let url = authFileURL(env: env, fileManager: fileManager)
        guard fileManager.fileExists(atPath: url.path) else {
            throw AuthError.notFound
        }
        let data = try Data(contentsOf: url)
        return try parse(data: data)
    }

    static func parse(data: Data) throws -> GrokCredentials {
        let raw: Any
        do {
            raw = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw AuthError.decodeFailed(error.localizedDescription)
        }

        guard let root = raw as? [String: Any] else {
            throw AuthError.decodeFailed("根节点不是 JSON 对象")
        }

        // auth.json values may be nested objects OR Python-style stringified dicts.
        var entries: [(scope: String, entry: [String: Any])] = []
        for (scope, value) in root {
            if let entry = value as? [String: Any] {
                entries.append((scope, entry))
            } else if let text = value as? String, let entry = parsePythonishDict(text) {
                entries.append((scope, entry))
            }
        }

        guard let preferred = selectPreferredEntry(entries) else {
            throw AuthError.missingTokens
        }

        let entry = preferred.entry
        guard let key = entry["key"] as? String, !key.isEmpty else {
            throw AuthError.missingTokens
        }

        let first = stringValue(entry["first_name"])
        let last = stringValue(entry["last_name"])
        let nameParts = [first, last].compactMap { $0 }.filter { !$0.isEmpty }

        return GrokCredentials(
            accessToken: key,
            refreshToken: stringValue(entry["refresh_token"]),
            email: stringValue(entry["email"]),
            displayName: nameParts.isEmpty ? nil : nameParts.joined(separator: " "),
            teamId: stringValue(entry["team_id"]),
            principalType: stringValue(entry["principal_type"]),
            authMode: stringValue(entry["auth_mode"]),
            expiresAt: parseDate(entry["expires_at"]),
            userId: stringValue(entry["user_id"])
        )
    }

    private static func selectPreferredEntry(
        _ entries: [(scope: String, entry: [String: Any])]
    ) -> (scope: String, entry: [String: Any])? {
        var oidc: (String, [String: Any])?
        var legacy: (String, [String: Any])?
        for item in entries {
            guard let key = item.entry["key"] as? String, !key.isEmpty else { continue }
            if item.scope.hasPrefix(oidcScopePrefix) {
                oidc = item
            } else if item.scope == legacySessionScope || item.scope.contains("/sign-in") {
                legacy = item
            }
        }
        return oidc ?? legacy ?? entries.first(where: {
            ($0.entry["key"] as? String)?.isEmpty == false
        })
    }

    private static func stringValue(_ raw: Any?) -> String? {
        guard let value = raw as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func parseDate(_ raw: Any?) -> Date? {
        guard let value = raw as? String, !value.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }

    /// Best-effort parser for Python `str(dict)` values sometimes written by older clients.
    private static func parsePythonishDict(_ text: String) -> [String: Any]? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("{"), trimmed.hasSuffix("}") else { return nil }

        // Convert common Python literals into JSON-ish form.
        var s = trimmed
        s = s.replacingOccurrences(of: "True", with: "true")
        s = s.replacingOccurrences(of: "False", with: "false")
        s = s.replacingOccurrences(of: "None", with: "null")

        // Single-quoted keys/values -> double quotes (simple heuristic).
        // Handles: {'key': 'value', 'n': 1}
        var out = ""
        var i = s.startIndex
        var inString = false
        var quote: Character = "\""
        while i < s.endIndex {
            let ch = s[i]
            if inString {
                if ch == "\\" {
                    let next = s.index(after: i)
                    if next < s.endIndex {
                        out.append(ch)
                        out.append(s[next])
                        i = s.index(after: next)
                        continue
                    }
                }
                if ch == quote {
                    out.append("\"")
                    inString = false
                } else if ch == "\"" {
                    out.append("\\\"")
                } else {
                    out.append(ch)
                }
                i = s.index(after: i)
                continue
            }

            if ch == "'" || ch == "\"" {
                inString = true
                quote = ch
                out.append("\"")
                i = s.index(after: i)
                continue
            }
            out.append(ch)
            i = s.index(after: i)
        }

        guard let data = out.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            return nil
        }
        return obj
    }
}
