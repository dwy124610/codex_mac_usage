import Foundation

struct BillingSnapshot: Sendable, Equatable {
    let usedPercent: Double
    let remainingPercent: Double
    let resetsAt: Date?
    let periodStart: Date?
    let fetchedAt: Date
    let source: String

    var cycleLabel: String {
        guard let resetsAt, let periodStart else { return "额度" }
        let days = resetsAt.timeIntervalSince(periodStart) / 86_400
        if days >= 25 && days <= 35 { return "月度额度" }
        if days >= 6 && days <= 9 { return "周额度" }
        return "额度"
    }
}

enum BillingError: LocalizedError {
    case missingCredentials
    case emptyResponse
    case invalidResponse
    case requestFailed(Int, String)
    case rpcFailed(Int, String)
    case parseFailed
    case tokenExpired

    var errorDescription: String? {
        switch self {
        case .missingCredentials:
            return "缺少 Grok 凭证，请运行 `grok login`。"
        case .emptyResponse:
            return "额度接口返回空数据。"
        case .invalidResponse:
            return "额度接口返回了无效响应。"
        case .requestFailed(let status, let body):
            if status == 401 || status == 403 {
                return "鉴权失败，请重新 `grok login` 或在浏览器登录 grok.com。"
            }
            return "额度请求失败 HTTP \(status): \(body)"
        case .rpcFailed(let status, let message):
            if status == 16 {
                return "鉴权失败，请重新 `grok login`。"
            }
            return "额度 RPC 失败 (\(status)): \(message)"
        case .parseFailed:
            return "无法解析额度数据。"
        case .tokenExpired:
            return "本地 token 已过期，请运行 `grok login` 刷新。"
        }
    }
}

enum BillingFetcher {
    static let endpoint = URL(string: "https://grok.com/grok_api_v2.GrokBuildBilling/GetGrokCreditsConfig")!
    private static let timeout: TimeInterval = 15

    static func fetch(credentials: GrokCredentials) async throws -> BillingSnapshot {
        if credentials.isExpired {
            throw BillingError.tokenExpired
        }
        return try await fetchOnce(authorizationHeader: "Bearer \(credentials.accessToken)")
    }

    private static func fetchOnce(authorizationHeader: String) async throws -> BillingSnapshot {
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        // Empty protobuf message framed as gRPC-web.
        request.httpBody = Data([0x00, 0x00, 0x00, 0x00, 0x00])
        request.setValue(authorizationHeader, forHTTPHeaderField: "Authorization")
        request.setValue("https://grok.com", forHTTPHeaderField: "Origin")
        request.setValue("https://grok.com/?_s=usage", forHTTPHeaderField: "Referer")
        request.setValue("*/*", forHTTPHeaderField: "Accept")
        request.setValue("application/grpc-web+proto", forHTTPHeaderField: "Content-Type")
        request.setValue("1", forHTTPHeaderField: "x-grpc-web")
        request.setValue("connect-es/2.1.1", forHTTPHeaderField: "x-user-agent")
        request.setValue("CodexIsland/0.1", forHTTPHeaderField: "User-Agent")

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else {
            throw BillingError.invalidResponse
        }
        guard http.statusCode == 200 else {
            let body = String(data: data.prefix(400), encoding: .utf8) ?? ""
            throw BillingError.requestFailed(http.statusCode, body)
        }

        try validateGRPCStatusFields(grpcHeaderFields(from: http.allHeaderFields))
        try validateGRPCWebTrailers(data)
        return try parseGRPCWebResponse(data)
    }

    // MARK: - Protobuf / gRPC-web parsing (inspired by CodexBar's Grok provider)

    static func parseGRPCWebResponse(_ data: Data, now: Date = Date()) throws -> BillingSnapshot {
        var payloads = grpcWebDataFrames(from: data)
        if payloads.isEmpty, looksLikeProtobufPayload(data) {
            payloads = [data]
        }
        guard !payloads.isEmpty else { throw BillingError.emptyResponse }

        var scan = ProtobufScan()
        for payload in payloads {
            scan.merge(scanProtobuf(payload, depth: 0))
        }

        let parsedPercent = scan.fixed32Fields
            .filter { field in
                field.path.last == 1 && field.value.isFinite && field.value >= 0 && field.value <= 100
            }
            .min { lhs, rhs in
                lhs.path.count == rhs.path.count ? lhs.order < rhs.order : lhs.path.count < rhs.path.count
            }
            .map { Double($0.value) }

        let timestampFields = scan.varintFields.compactMap { field -> (path: [UInt64], date: Date)? in
            let raw = field.value
            guard raw >= 1_700_000_000, raw <= 2_100_000_000 else { return nil }
            return (field.path, Date(timeIntervalSince1970: TimeInterval(raw)))
        }

        let reset = timestampFields
            .filter { $0.path == [1, 5, 1] }
            .map(\.date)
            .min()
            ?? timestampFields.filter { $0.date > now }.map(\.date).min()

        let periodStart = timestampFields
            .filter { $0.path == [1, 4, 1] }
            .map(\.date)
            .min()
            ?? timestampFields.filter { $0.date <= now }.map(\.date).max()

        let hasUsagePeriod = scan.varintFields.contains { field in
            field.path.starts(with: [1, 6]) ||
                (field.path == [1, 8, 1] && (field.value == 1 || field.value == 2))
        }
        let noUsageYet = parsedPercent == nil &&
            scan.fixed32Fields.isEmpty &&
            reset != nil &&
            hasUsagePeriod

        guard let percent = parsedPercent ?? (noUsageYet ? 0 : nil) else {
            throw BillingError.parseFailed
        }

        let clamped = min(max(percent, 0), 100)
        return BillingSnapshot(
            usedPercent: clamped,
            remainingPercent: 100 - clamped,
            resetsAt: reset,
            periodStart: periodStart,
            fetchedAt: now,
            source: "grok.com billing"
        )
    }

    private static func looksLikeProtobufPayload(_ data: Data) -> Bool {
        guard let first = data.first else { return false }
        let fieldNumber = first >> 3
        let wireType = first & 0x07
        return fieldNumber > 0 && (wireType == 0 || wireType == 1 || wireType == 2 || wireType == 5)
    }

    private static func grpcWebDataFrames(from data: Data) -> [Data] {
        let bytes = [UInt8](data)
        var frames: [Data] = []
        var index = 0
        while index < bytes.count {
            guard index + 5 <= bytes.count else { return [] }
            let flags = bytes[index]
            let length = (Int(bytes[index + 1]) << 24)
                | (Int(bytes[index + 2]) << 16)
                | (Int(bytes[index + 3]) << 8)
                | Int(bytes[index + 4])
            let start = index + 5
            let end = start + length
            guard length >= 0, end <= bytes.count else { return [] }
            if flags & 0x80 == 0 {
                frames.append(Data(bytes[start..<end]))
            }
            index = end
        }
        return frames
    }

    private static func validateGRPCWebTrailers(_ data: Data) throws {
        try validateGRPCStatusFields(grpcWebTrailerFields(from: data))
    }

    private static func validateGRPCStatusFields(_ fields: [String: String]) throws {
        guard let rawStatus = fields["grpc-status"],
              let status = Int(rawStatus),
              status != 0
        else { return }
        throw BillingError.rpcFailed(status, fields["grpc-message"] ?? "")
    }

    private static func grpcHeaderFields(from headers: [AnyHashable: Any]) -> [String: String] {
        var fields: [String: String] = [:]
        for (key, value) in headers {
            let normalizedKey = String(describing: key)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard normalizedKey.hasPrefix("grpc-") else { continue }
            fields[normalizedKey] = String(describing: value)
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .removingPercentEncoding ?? ""
        }
        return fields
    }

    private static func grpcWebTrailerFields(from data: Data) -> [String: String] {
        let bytes = [UInt8](data)
        var fields: [String: String] = [:]
        var index = 0
        while index + 5 <= bytes.count {
            let flags = bytes[index]
            let length = (Int(bytes[index + 1]) << 24)
                | (Int(bytes[index + 2]) << 16)
                | (Int(bytes[index + 3]) << 8)
                | Int(bytes[index + 4])
            let start = index + 5
            let end = start + length
            guard length >= 0, end <= bytes.count else { break }
            if flags & 0x80 != 0, let text = String(data: Data(bytes[start..<end]), encoding: .utf8) {
                for line in text.components(separatedBy: .newlines) where !line.isEmpty {
                    guard let separator = line.firstIndex(of: ":") else { continue }
                    let key = line[..<separator]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .lowercased()
                    let value = line[line.index(after: separator)...]
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                        .removingPercentEncoding ?? ""
                    fields[key] = value
                }
            }
            index = end
        }
        return fields
    }

    private struct ProtobufScan {
        struct Fixed32Field {
            var path: [UInt64]
            var value: Float
            var order: Int
        }
        struct VarintField {
            var path: [UInt64]
            var value: UInt64
        }

        var fixed32Fields: [Fixed32Field] = []
        var varintFields: [VarintField] = []

        mutating func merge(_ other: ProtobufScan) {
            fixed32Fields.append(contentsOf: other.fixed32Fields)
            varintFields.append(contentsOf: other.varintFields)
        }
    }

    private static func scanProtobuf(_ data: Data, depth: Int) -> ProtobufScan {
        scanProtobuf(data, depth: depth, path: [], order: 0).scan
    }

    private static func scanProtobuf(
        _ data: Data,
        depth: Int,
        path: [UInt64],
        order: Int
    ) -> (scan: ProtobufScan, order: Int) {
        let bytes = [UInt8](data)
        var scan = ProtobufScan()
        var index = 0
        var nextOrder = order

        while index < bytes.count {
            let fieldStart = index
            guard let key = readVarint(bytes, index: &index), key != 0 else {
                index = fieldStart + 1
                continue
            }
            let fieldNumber = key >> 3
            let wireType = key & 0x07
            let fieldPath = path + [fieldNumber]

            switch wireType {
            case 0:
                if let value = readVarint(bytes, index: &index) {
                    scan.varintFields.append(.init(path: fieldPath, value: value))
                } else {
                    index = fieldStart + 1
                }
            case 1:
                guard index + 8 <= bytes.count else { return (scan, nextOrder) }
                index += 8
            case 2:
                guard let length = readVarint(bytes, index: &index),
                      length <= UInt64(bytes.count - index)
                else {
                    index = fieldStart + 1
                    continue
                }
                let start = index
                let end = index + Int(length)
                if depth < 4 {
                    let nested = scanProtobuf(
                        Data(bytes[start..<end]),
                        depth: depth + 1,
                        path: fieldPath,
                        order: nextOrder
                    )
                    scan.merge(nested.scan)
                    nextOrder = nested.order
                }
                index = end
            case 5:
                guard index + 4 <= bytes.count else { return (scan, nextOrder) }
                let bitPattern = UInt32(bytes[index])
                    | (UInt32(bytes[index + 1]) << 8)
                    | (UInt32(bytes[index + 2]) << 16)
                    | (UInt32(bytes[index + 3]) << 24)
                scan.fixed32Fields.append(.init(
                    path: fieldPath,
                    value: Float(bitPattern: bitPattern),
                    order: nextOrder
                ))
                nextOrder += 1
                index += 4
            default:
                index = fieldStart + 1
            }
        }
        return (scan, nextOrder)
    }

    private static func readVarint(_ bytes: [UInt8], index: inout Int) -> UInt64? {
        var value: UInt64 = 0
        var shift: UInt64 = 0
        while index < bytes.count, shift < 64 {
            let byte = bytes[index]
            index += 1
            value |= UInt64(byte & 0x7F) << shift
            if byte & 0x80 == 0 { return value }
            shift += 7
        }
        return nil
    }
}
