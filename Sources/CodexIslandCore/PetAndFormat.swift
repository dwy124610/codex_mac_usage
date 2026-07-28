import Foundation

public enum PetState: String, Sendable {
    case idle
    case working
    case waiting
    case attention

    public var assetName: String { "zhumi-\(rawValue)" }
}

public enum PetResolver {
    public static func resolve(
        running: Int,
        calibrating: Bool = false,
        allSourcesUnavailable: Bool = false,
        unseen: Int = 0
    ) -> PetState {
        if running > 0 { return .working }
        if calibrating { return .waiting }
        if allSourcesUnavailable || unseen > 0 { return .attention }
        return .idle
    }
}

public enum ResetFormatting {
    public static func clock(_ resetsAt: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(resetsAt.timeIntervalSince(now)))
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        return String(format: "%d:%02d:%02d", h, m, s)
    }

    public static func verbose(_ resetsAt: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(resetsAt.timeIntervalSince(now)))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3600
        let minutes = (seconds % 3600) / 60
        let secs = seconds % 60
        if days > 0 {
            return "\(days) 天 \(hours) 小时 \(minutes) 分 \(secs) 秒"
        }
        if hours > 0 {
            return "\(hours) 小时 \(minutes) 分 \(secs) 秒"
        }
        return "\(minutes) 分 \(secs) 秒"
    }

    /// Compact per-source countdown for overview week cells.
    public static func countdownCompact(_ resetsAt: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(resetsAt.timeIntervalSince(now)))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3600
        let minutes = (seconds % 3600) / 60
        if days > 0 {
            return "\(days)天\(hours)时"
        }
        if hours > 0 {
            return "\(hours)时\(minutes)分"
        }
        return "\(minutes)分"
    }

    /// Countdown as 天/小时/分 for longer banners.
    public static func countdownDHM(_ resetsAt: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(resetsAt.timeIntervalSince(now)))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3600
        let minutes = (seconds % 3600) / 60
        if days > 0 {
            return "\(days)天 \(hours)小时 \(minutes)分"
        }
        if hours > 0 {
            return "\(hours)小时 \(minutes)分"
        }
        return "\(minutes)分"
    }

    /// Shorter countdown for the compact island (larger type, less width).
    public static func verboseShort(_ resetsAt: Date, now: Date = Date()) -> String {
        let seconds = max(0, Int(resetsAt.timeIntervalSince(now)))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3600
        let minutes = (seconds % 3600) / 60
        if days > 0 {
            return "\(days)天 \(hours)小时"
        }
        if hours > 0 {
            return "\(hours)小时 \(minutes)分"
        }
        return "\(minutes)分"
    }

    public static func resetDateLabel(_ resetsAt: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "重置 M月d日 HH:mm"
        return formatter.string(from: resetsAt)
    }

    public static func tokens(_ value: Int64) -> String {
        if value >= 1_000_000_000 {
            return String(format: "%.1fB", Double(value) / 1_000_000_000)
        }
        if value >= 1_000_000 {
            return String(format: "%.1fM", Double(value) / 1_000_000)
        }
        if value >= 1_000 {
            return String(format: "%.1fK", Double(value) / 1_000)
        }
        return "\(value)"
    }

    public static func hitRate(_ value: Double?) -> String {
        guard let value else { return "—" }
        return String(format: "%.1f%%", value * 100)
    }

    public static func requestCount(_ value: Int, known: Bool) -> String {
        known ? "\(value)" : "—"
    }

    public static func usd(_ value: Double, partial: Bool) -> String {
        let body = String(format: "$%.2f", value)
        return partial ? "\(body)*" : body
    }
}
