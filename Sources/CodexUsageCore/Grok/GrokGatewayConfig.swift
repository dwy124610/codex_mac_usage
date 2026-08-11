import Foundation

/// Sub2API 网关配置：从 `~/.grok/config.toml` 的 `[model.grok]` 读取 base_url / api_key。
struct GatewayConfig: Sendable, Equatable {
    let baseURL: URL
    let apiKey: String
    let sourcePath: String

    /// 例如 `https://api.dwy520ryj.xin`
    var origin: URL {
        var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false)!
        components.path = ""
        components.query = nil
        components.fragment = nil
        return components.url ?? baseURL
    }

    /// Key 级用量接口：`GET {origin}/v1/usage`
    var usageURL: URL {
        origin.appendingPathComponent("v1/usage")
    }
}

enum GatewayConfigError: LocalizedError {
    case configNotFound(String)
    case missingAPIKey
    case missingBaseURL
    case invalidBaseURL(String)

    var errorDescription: String? {
        switch self {
        case .configNotFound(let path):
            return "未找到网关配置文件: \(path)"
        case .missingAPIKey:
            return "config.toml 的 [model.grok] 缺少 api_key"
        case .missingBaseURL:
            return "config.toml 的 [model.grok] 缺少 base_url"
        case .invalidBaseURL(let value):
            return "无效的 base_url: \(value)"
        }
    }
}

enum GatewayConfigStore {
    static func configFileURL(
        env: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) -> URL {
        if let custom = env["GROK_HOME"], !custom.isEmpty {
            return URL(fileURLWithPath: (custom as NSString).expandingTildeInPath, isDirectory: true)
                .appendingPathComponent("config.toml")
        }
        return fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent(".grok", isDirectory: true)
            .appendingPathComponent("config.toml")
    }

    static func load(
        env: [String: String] = ProcessInfo.processInfo.environment,
        fileManager: FileManager = .default
    ) throws -> GatewayConfig {
        let url = configFileURL(env: env, fileManager: fileManager)
        guard fileManager.fileExists(atPath: url.path) else {
            throw GatewayConfigError.configNotFound(url.path)
        }
        let text = try String(contentsOf: url, encoding: .utf8)
        return try parse(text: text, sourcePath: url.path)
    }

    static func parse(text: String, sourcePath: String) throws -> GatewayConfig {
        let section = extractSection(text, named: "model.grok")
            ?? extractSection(text, named: "models")
        let body = section ?? text

        let apiKey = firstStringValue(in: body, keys: ["api_key", "apiKey", "key"])
        let baseRaw = firstStringValue(in: body, keys: ["base_url", "baseURL", "base-url"])
            ?? "https://api.dwy520ryj.xin/v1"

        guard let apiKey, !apiKey.isEmpty else {
            throw GatewayConfigError.missingAPIKey
        }
        guard !baseRaw.isEmpty else {
            throw GatewayConfigError.missingBaseURL
        }
        guard let baseURL = normalizeBaseURL(baseRaw) else {
            throw GatewayConfigError.invalidBaseURL(baseRaw)
        }

        return GatewayConfig(baseURL: baseURL, apiKey: apiKey, sourcePath: sourcePath)
    }

    /// 取出 TOML 表 `[name]` 的正文（直到下一个 `[` 段）。
    private static func extractSection(_ text: String, named name: String) -> String? {
        let pattern = #"\[\s*"# + NSRegularExpression.escapedPattern(for: name) + #"\s*\]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        let full = NSRange(location: 0, length: ns.length)
        guard let match = regex.firstMatch(in: text, range: full) else { return nil }
        let start = match.range.location + match.range.length
        let rest = ns.substring(from: start)
        if let next = rest.range(of: #"^\s*\["#, options: .regularExpression) {
            return String(rest[..<next.lowerBound])
        }
        return rest
    }

    private static func firstStringValue(in text: String, keys: [String]) -> String? {
        for key in keys {
            let pattern = #"(?m)^\s*"# + NSRegularExpression.escapedPattern(for: key)
                + #"\s*=\s*("(?:\\.|[^"\\])*"|'(?:\\.|[^'\\])*')"#
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let ns = text as NSString
            let full = NSRange(location: 0, length: ns.length)
            guard let match = regex.firstMatch(in: text, range: full), match.numberOfRanges >= 2 else {
                continue
            }
            var raw = ns.substring(with: match.range(at: 1))
            if (raw.hasPrefix("\"") && raw.hasSuffix("\"")) || (raw.hasPrefix("'") && raw.hasSuffix("'")) {
                raw = String(raw.dropFirst().dropLast())
            }
            raw = raw
                .replacingOccurrences(of: "\\\"", with: "\"")
                .replacingOccurrences(of: "\\'", with: "'")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty { return raw }
        }
        return nil
    }

    private static func normalizeBaseURL(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasSuffix("/") { s = String(s.dropLast()) }
        guard let url = URL(string: s), url.scheme != nil, url.host != nil else { return nil }
        return url
    }
}
