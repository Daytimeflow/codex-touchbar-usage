import Foundation
import CoreFoundation

struct ZCodeCommandCodeUsage {
    let rolling: ZCodeQuota?
    let weekly: ZCodeQuota?
    let monthly: ZCodeQuota?
}

final class ZCodeCommandCodeClient {
    private let reader: ZCodeCredentialReader
    init(zcodeHome: URL) { reader = ZCodeCredentialReader(zcodeHome: zcodeHome) }

    func fetchResult(apiKey: String? = nil) async -> Result<ZCodeCommandCodeUsage, ZCodeClientError> {
        do {
            guard let key = apiKey ?? reader.discover().commandCodeKey else { throw ZCodeClientError.missingAPIKey }
            async let credits = ZCodeHTTP.get(
                url: URL(string: "https://api.commandcode.ai/alpha/billing/credits")!, apiKey: key, commandCode: true)
            async let subscription = optionalSubscription(key: key)
            let result = try await ZCodeCommandCodeParser.parse(credits: credits, subscription: subscription)
            try Task.checkCancellation()
            return .success(result)
        } catch let error as ZCodeClientError { return .failure(error) }
        catch is CancellationError { return .failure(.cancelled) }
        catch { return .failure(.networkFailure) }
    }

    private func optionalSubscription(key: String) async -> Data? {
        try? await ZCodeHTTP.get(
            url: URL(string: "https://api.commandcode.ai/alpha/billing/subscriptions")!, apiKey: key, commandCode: true)
    }
}

enum ZCodeCommandCodeParser {
    static func parse(credits: Data, subscription: Data?, now: Int = Int(Date().timeIntervalSince1970)) throws -> ZCodeCommandCodeUsage {
        guard let root = try? JSONSerialization.jsonObject(with: credits) as? [String: Any],
              let credit = root["credits"] as? [String: Any],
              let windows = root["windowLimits"] as? [String: Any] else {
            throw ZCodeClientError.invalidResponse("CommandCode credits")
        }
        var monthly: ZCodeQuota?
        // Only GOAT's verified allowance is supported; never guess unknown plans.
        if let subscription,
           let envelope = try? JSONSerialization.jsonObject(with: subscription) as? [String: Any],
           envelope["success"] as? Bool == true,
           let plan = envelope["data"] as? [String: Any],
           plan["status"] as? String == "active", plan["planId"] as? String == "individual-goat",
           let reset = zcodeISOSeconds(plan["currentPeriodEnd"]), reset > now,
           let remaining = amount(credit["monthlyCredits"]) {
            monthly = ZCodeQuota(usedPercent: max(0, min(100, (70 - remaining) / 70 * 100)), resetsAt: reset)
        }
        return ZCodeCommandCodeUsage(rolling: window(windows["fiveHour"]),
                                     weekly: window(windows["weekly"]), monthly: monthly)
    }

    private static func window(_ value: Any?) -> ZCodeQuota? {
        guard let value = value as? [String: Any], let used = amount(value["used"]),
              let cap = amount(value["cap"]), cap > 0 else { return nil }
        return ZCodeQuota(usedPercent: min(100, used / cap * 100), resetsAt: zcodeMillisSeconds(value["resetAt"]))
    }

    private static func amount(_ value: Any?) -> Double? {
        let result: Double?
        if let text = value as? String { result = Double(text) }
        else if let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() { result = number.doubleValue }
        else { result = nil }
        guard let result, result.isFinite, result >= 0 else { return nil }
        return result
    }
}
