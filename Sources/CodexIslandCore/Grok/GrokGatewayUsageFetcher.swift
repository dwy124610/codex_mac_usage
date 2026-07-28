import Foundation

// MARK: - Models

struct GatewayUsageBucket: Sendable, Equatable, Codable {
    var requests: Int
    var inputTokens: Int
    var outputTokens: Int
    var cacheCreationTokens: Int
    var cacheReadTokens: Int
    var totalTokens: Int
    var cost: Double
    var actualCost: Double

    static let zero = GatewayUsageBucket(
        requests: 0, inputTokens: 0, outputTokens: 0,
        cacheCreationTokens: 0, cacheReadTokens: 0, totalTokens: 0,
        cost: 0, actualCost: 0
    )
}

struct GatewayDailyUsage: Sendable, Equatable, Codable {
    var date: String
    var requests: Int
    var inputTokens: Int
    var outputTokens: Int
    var cacheReadTokens: Int
    var cacheWriteTokens: Int
    var totalTokens: Int
    var cost: Double
    var actualCost: Double
}

struct GatewayModelStat: Sendable, Equatable, Codable, Identifiable {
    var id: String { model }
    var model: String
    var requests: Int
    var inputTokens: Int
    var outputTokens: Int
    var cacheCreationTokens: Int
    var cacheReadTokens: Int
    var totalTokens: Int
    var cost: Double
    var actualCost: Double
}

struct GatewayUsageSnapshot: Sendable, Equatable {
    var rangeStart: String
    var rangeEnd: String
    var timezone: String
    var rangeLabel: String
    var fetchedAt: Date

    /// 所选范围内汇总（优先由 daily_usage 累加，与网页「总请求/Token/消费」一致）
    var rangeTotal: GatewayUsageBucket
    var today: GatewayUsageBucket
    var averageDurationMs: Double?
    var rpm: Int?
    var tpm: Int?

    var daily: [GatewayDailyUsage]
    var models: [GatewayModelStat]

    /// 数据源 origin，仅展示用
    var sourceHost: String
}

enum GatewayUsageError: LocalizedError {
    case missingConfig
    case requestFailed(Int, String)
    case invalidResponse
    case decodeFailed(String)

    var errorDescription: String? {
        switch self {
        case .missingConfig:
            return "缺少网关配置（~/.grok/config.toml [model.grok]）"
        case .requestFailed(let status, let body):
            if status == 401 || status == 403 {
                return "网关鉴权失败，请检查 config.toml 中的 api_key"
            }
            return "用量请求失败 HTTP \(status): \(body)"
        case .invalidResponse:
            return "网关返回了无效响应"
        case .decodeFailed(let message):
            return "解析用量数据失败: \(message)"
        }
    }
}

// MARK: - Range presets

enum GatewayUsageRange: String, CaseIterable, Sendable {
    case today
    case last24h
    case last7d
    case last30d

    var label: String {
        switch self {
        case .today: return "今日"
        case .last24h: return "近24小时"
        case .last7d: return "近7天"
        case .last30d: return "近30天"
        }
    }

    /// 返回 (start_date, end_date, days) 日历日参数（Sub2API 按自然日聚合）
    func dateParams(now: Date = Date(), timezone: TimeZone = .current) -> (start: String, end: String, days: Int) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timezone
        let fmt = DateFormatter()
        fmt.calendar = cal
        fmt.timeZone = timezone
        fmt.locale = Locale(identifier: "en_US_POSIX")
        fmt.dateFormat = "yyyy-MM-dd"

        let endDay = cal.startOfDay(for: now)
        let end = fmt.string(from: endDay)

        let startDay: Date
        let days: Int
        switch self {
        case .today:
            startDay = endDay
            days = 1
        case .last24h:
            // 网页「近24小时」实际跨昨天+今天两个自然日
            startDay = cal.date(byAdding: .day, value: -1, to: endDay) ?? endDay
            days = 2
        case .last7d:
            startDay = cal.date(byAdding: .day, value: -6, to: endDay) ?? endDay
            days = 7
        case .last30d:
            startDay = cal.date(byAdding: .day, value: -29, to: endDay) ?? endDay
            days = 30
        }
        return (fmt.string(from: startDay), end, days)
    }
}

// MARK: - Fetcher

enum GatewayUsageFetcher {
    private static let timeout: TimeInterval = 20

    static func fetch(
        config: GatewayConfig,
        range: GatewayUsageRange = .last24h,
        now: Date = Date(),
        timezone: TimeZone = .current
    ) async throws -> GatewayUsageSnapshot {
        let params = range.dateParams(now: now, timezone: timezone)
        var components = URLComponents(url: config.usageURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "start_date", value: params.start),
            URLQueryItem(name: "end_date", value: params.end),
            URLQueryItem(name: "days", value: String(params.days)),
            URLQueryItem(name: "timezone", value: timezone.identifier)
        ]
        guard let url = components.url else { throw GatewayUsageError.invalidResponse }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue("Bearer \(config.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("CodexIsland/0.2", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw GatewayUsageError.invalidResponse
        }
        guard http.statusCode == 200 else {
            let body = String(data: data.prefix(400), encoding: .utf8) ?? ""
            throw GatewayUsageError.requestFailed(http.statusCode, body)
        }

        return try parse(
            data: data,
            rangeStart: params.start,
            rangeEnd: params.end,
            rangeLabel: range.label,
            timezone: timezone.identifier,
            sourceHost: config.origin.host ?? config.origin.absoluteString,
            fetchedAt: now
        )
    }

    static func parse(
        data: Data,
        rangeStart: String,
        rangeEnd: String,
        rangeLabel: String,
        timezone: String,
        sourceHost: String,
        fetchedAt: Date
    ) throws -> GatewayUsageSnapshot {
        let obj: Any
        do {
            obj = try JSONSerialization.jsonObject(with: data)
        } catch {
            throw GatewayUsageError.decodeFailed(error.localizedDescription)
        }
        guard let root = obj as? [String: Any] else {
            throw GatewayUsageError.decodeFailed("根节点不是对象")
        }

        let usageObj = root["usage"] as? [String: Any] ?? [:]
        let today = parseBucket(usageObj["today"] as? [String: Any])
        let allTimeTotal = parseBucket(usageObj["total"] as? [String: Any])

        let daily: [GatewayDailyUsage] = (root["daily_usage"] as? [[String: Any]] ?? []).map { row in
            GatewayDailyUsage(
                date: string(row["date"]) ?? "",
                requests: int(row["requests"]),
                inputTokens: int(row["input_tokens"]),
                outputTokens: int(row["output_tokens"]),
                cacheReadTokens: int(row["cache_read_tokens"]),
                cacheWriteTokens: int(row["cache_write_tokens"]),
                totalTokens: int(row["total_tokens"]),
                cost: double(row["cost"]),
                actualCost: double(row["actual_cost"])
            )
        }

        let models: [GatewayModelStat] = (root["model_stats"] as? [[String: Any]] ?? []).map { row in
            GatewayModelStat(
                model: string(row["model"]) ?? "unknown",
                requests: int(row["requests"]),
                inputTokens: int(row["input_tokens"]),
                outputTokens: int(row["output_tokens"]),
                cacheCreationTokens: int(row["cache_creation_tokens"]),
                cacheReadTokens: int(row["cache_read_tokens"]),
                totalTokens: int(row["total_tokens"]),
                cost: double(row["cost"]),
                actualCost: double(row["actual_cost"])
            )
        }
        .sorted { $0.totalTokens > $1.totalTokens }

        // 范围汇总：有 daily 则按日累加（与网页顶部卡片一致）；否则回退 total
        let rangeTotal: GatewayUsageBucket
        if daily.isEmpty {
            rangeTotal = allTimeTotal
        } else {
            rangeTotal = daily.reduce(into: .zero) { acc, d in
                acc.requests += d.requests
                acc.inputTokens += d.inputTokens
                acc.outputTokens += d.outputTokens
                acc.cacheReadTokens += d.cacheReadTokens
                acc.cacheCreationTokens += d.cacheWriteTokens
                acc.totalTokens += d.totalTokens
                acc.cost += d.cost
                acc.actualCost += d.actualCost
            }
        }

        return GatewayUsageSnapshot(
            rangeStart: rangeStart,
            rangeEnd: rangeEnd,
            timezone: timezone,
            rangeLabel: rangeLabel,
            fetchedAt: fetchedAt,
            rangeTotal: rangeTotal,
            today: today,
            averageDurationMs: doubleOpt(usageObj["average_duration_ms"]),
            rpm: intOpt(usageObj["rpm"]),
            tpm: intOpt(usageObj["tpm"]),
            daily: daily,
            models: models,
            sourceHost: sourceHost
        )
    }

    // MARK: - JSON helpers

    private static func parseBucket(_ obj: [String: Any]?) -> GatewayUsageBucket {
        guard let obj else { return .zero }
        return GatewayUsageBucket(
            requests: int(obj["requests"]),
            inputTokens: int(obj["input_tokens"]),
            outputTokens: int(obj["output_tokens"]),
            cacheCreationTokens: int(obj["cache_creation_tokens"]),
            cacheReadTokens: int(obj["cache_read_tokens"]),
            totalTokens: int(obj["total_tokens"]),
            cost: double(obj["cost"]),
            actualCost: double(obj["actual_cost"])
        )
    }

    private static func string(_ raw: Any?) -> String? {
        guard let s = raw as? String else { return nil }
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    private static func int(_ raw: Any?) -> Int {
        intOpt(raw) ?? 0
    }

    private static func intOpt(_ raw: Any?) -> Int? {
        switch raw {
        case let v as Int: return v
        case let v as Int64: return Int(v)
        case let v as Double: return Int(v)
        case let v as NSNumber: return v.intValue
        case let v as String: return Int(v)
        default: return nil
        }
    }

    private static func double(_ raw: Any?) -> Double {
        doubleOpt(raw) ?? 0
    }

    private static func doubleOpt(_ raw: Any?) -> Double? {
        switch raw {
        case let v as Double: return v
        case let v as Int: return Double(v)
        case let v as Int64: return Double(v)
        case let v as NSNumber: return v.doubleValue
        case let v as String: return Double(v)
        default: return nil
        }
    }
}
