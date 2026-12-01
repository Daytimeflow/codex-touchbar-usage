import Foundation

public enum UsageFormatting {
    public static func clamp(_ value: Double, low: Double = 0, high: Double = 100) -> Double {
        max(low, min(high, value))
    }

    public static func remainingPercent(usedPercent: Double?) -> Double? {
        guard let usedPercent else { return nil }
        return clamp(100 - usedPercent)
    }

    public static func balanceLabel(usedPercent: Double?) -> String {
        percentLabel(remainingPercent(usedPercent: usedPercent))
    }

    public static func percentLabel(_ value: Double?) -> String {
        guard let value, value.isFinite else { return "--%" }
        if abs(value - value.rounded()) < 0.05, let rounded = Int(exactly: value.rounded()) {
            return "\(rounded)%"
        }
        return String(format: "%.1f%%", value)
    }

    private static let dateLock = NSLock()
    private static let resetFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = "MM/dd HH:mm"
        return formatter
    }()

    public static func resetLabel(_ timestamp: Int?) -> String {
        guard let timestamp, timestamp > 0 else { return "--/-- --:--" }
        dateLock.lock()
        defer { dateLock.unlock() }
        return resetFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }

    public static func currency(_ amount: Double?, symbol: String = "$") -> String {
        guard let amount, amount.isFinite else { return "--" }
        return symbol + String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), amount)
    }

    public static func shortModelName(_ raw: String?) -> String {
        guard let raw, !raw.isEmpty else { return "--" }
        let name = raw.split(separator: "/").last.map(String.init) ?? raw
        let stripped = name.replacingOccurrences(of: "^claude-|-?[0-9]{8}$", with: "", options: .regularExpression)
        return stripped.replacingOccurrences(of: #"^(opus|sonnet|haiku)-(\d+)-(\d+)$"#,
                                             with: "$1-$2.$3", options: .regularExpression)
    }

    public static func resetCreditCountLabel(_ availableCount: Int?) -> String {
        guard let availableCount else { return "--张" }
        return "\(max(0, availableCount))张"
    }

    public static func windowLabel(_ window: LimitWindow?) -> String {
        guard let window else { return "--" }
        let normalizedName = window.name.lowercased()
        if normalizedName.contains("spark") || normalizedName.contains("bengalfox") {
            return "Spark"
        }
        guard let minutes = window.windowMinutes, minutes > 0 else { return "--" }
        if minutes == 10_080 { return "1周" }
        if minutes % 1_440 == 0 { return "\(minutes / 1_440)天" }
        if minutes % 60 == 0 { return "\(minutes / 60)小时" }
        return "\(minutes)分"
    }

    public static func tokenCount(_ value: Int?) -> String {
        guard let value else { return "--" }
        if value >= 100_000_000 {
            let amount = Double(value) / 100_000_000
            return amount < 10 ? String(format: "%.1f亿", amount) : String(format: "%.0f亿", amount)
        }
        if value >= 10_000 {
            let amount = Double(value) / 10_000
            return amount < 100 ? String(format: "%.1f万", amount) : String(format: "%.0f万", amount)
        }
        if value >= 1_000 {
            let amount = Double(value) / 1_000
            return String(format: "%.1fK", amount)
        }
        return "\(value)"
    }

    public static func cumulativeTokenCount(_ snapshot: UsageSnapshot) -> Int? {
        snapshot.cumulativeTokens ?? snapshot.totalTokens
    }

    public static func tokenRows(_ snapshot: UsageSnapshot) -> (String, String) {
        return (
            "昨日 \(tokenCount(snapshot.yesterdayTokens))",
            "累计 \(tokenCount(cumulativeTokenCount(snapshot)))"
        )
    }
}
