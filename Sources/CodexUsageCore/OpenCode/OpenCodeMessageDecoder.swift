import Foundation

public struct DecodedMessage: Equatable, Sendable {
    public var id: String
    public var sessionID: String
    public var title: String
    public var timestamp: Date
    public var agent: String?
    public var modelID: String?
    public var providerID: String?
    public var cost: Double?
    public var tokens: TokenBreakdown
    public var timeCompleted: Date?
    public var hasRunningTool: Bool
}

public enum OpenCodeMessageDecoder {
    /// Decodes both v1 (message table) and v2 (session_message table) JSON formats.
    ///
    /// v1 format (message.data):
    ///   { "role":"assistant", "cost":0, "tokens":{"input":N,"output":N,"reasoning":N,"cache":{"read":N,"write":N}},
    ///     "modelID":"...", "providerID":"...", "time":{"created":ms,"completed":ms}, "agent":"..." }
    ///
    /// v2 format (session_message.data):
    ///   { "agent":"...", "model":{"id":"...","providerID":"..."}, "cost":N,
    ///     "tokens":{"input":N,"output":N,"reasoning":N,"cache":{"read":N,"write":N}},
    ///     "time":{"created":ms,"completed":ms} }
    public static func decode(
        id: String,
        sessionID: String,
        title: String,
        timeCreatedMS: Int64,
        dataJSON: String
    ) -> DecodedMessage? {
        guard let data = dataJSON.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }

        let timestamp = Date(timeIntervalSince1970: Double(timeCreatedMS) / 1000)
        let agent = obj["agent"] as? String

        // v1: modelID/provderID top-level; v2: model.id / model.providerID
        var modelID: String?
        var providerID: String?
        if let v1id = obj["modelID"] as? String {
            modelID = v1id
            providerID = obj["providerID"] as? String
        } else if let model = obj["model"] as? [String: Any] {
            modelID = model["id"] as? String
            providerID = model["providerID"] as? String
        }

        let cost = obj["cost"] as? Double

        var tokens = TokenBreakdown()
        if let tokensObj = obj["tokens"] as? [String: Any] {
            tokens.input = int64(tokensObj["input"])
            tokens.output = int64(tokensObj["output"])
            tokens.reasoning = int64(tokensObj["reasoning"])
            if let cache = tokensObj["cache"] as? [String: Any] {
                tokens.cacheRead = int64(cache["read"])
                tokens.cacheWrite = int64(cache["write"])
            }
        }

        var timeCompleted: Date?
        var hasRunningTool = false
        if let time = obj["time"] as? [String: Any] {
            if let completedMS = time["completed"] as? Int64 {
                timeCompleted = Date(timeIntervalSince1970: Double(completedMS) / 1000)
            } else if let completedMS = time["completed"] as? Double {
                timeCompleted = Date(timeIntervalSince1970: completedMS / 1000)
            }
        }

        // v1: content.tool.state.status; v2: same format potentially
        if let content = obj["content"] as? [String: Any],
           let toolState = content["tool"] as? [String: Any],
           let state = toolState["state"] as? [String: Any],
           let status = state["status"] as? String {
            hasRunningTool = (status == "running")
        }

        return DecodedMessage(
            id: id,
            sessionID: sessionID,
            title: title,
            timestamp: timestamp,
            agent: agent,
            modelID: modelID,
            providerID: providerID,
            cost: cost,
            tokens: tokens,
            timeCompleted: timeCompleted,
            hasRunningTool: hasRunningTool
        )
    }

    private static func int64(_ any: Any?) -> Int64 {
        if let v = any as? Int64 { return v }
        if let v = any as? Int { return Int64(v) }
        if let v = any as? Double { return Int64(v) }
        if let v = any as? NSNumber { return v.int64Value }
        return 0
    }
}
