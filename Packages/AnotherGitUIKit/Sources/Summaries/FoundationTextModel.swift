import Foundation
import FoundationModels

/// Apple Intelligence on this Mac. Apple's server model (Private Cloud Compute) needs a managed entitlement that
/// Apple grants to eligible teams, which a build from source doesn't have, so summaries never leave the Mac.
public struct FoundationTextModel: TextModel {
    public let contextSize: Int
    public let name = "Apple Intelligence on this Mac"

    /// Why summaries can't be written, in words that say what to do; nil when the model is ready.
    public static var unavailableReason: String? {
        switch SystemLanguageModel.default.availability {
        case .available:
            nil
        case .unavailable(.deviceNotEligible):
            "This Mac doesn't support Apple Intelligence, which writes the summaries."
        case .unavailable(.appleIntelligenceNotEnabled):
            "Turn on Apple Intelligence in System Settings ▸ Apple Intelligence & Siri to write summaries."
        case .unavailable(.modelNotReady):
            "Apple Intelligence is still downloading its model. Try again later."
        case .unavailable:
            "Apple Intelligence isn't available right now."
        }
    }

    /// Throws `SummaryError.unavailable` saying why when the model can't be used.
    public init() throws {
        if let reason = Self.unavailableReason {
            throw SummaryError.unavailable(reason)
        }
        contextSize = SystemLanguageModel.default.contextSize
    }

    public var variant: String {
        if #available(macOS 27, *) {
            return String(describing: SystemLanguageModel.default.variant)
        }
        return "default"
    }

    /// A new session per request, so one file's transcript doesn't fill the next one's context. Greedy sampling gives
    /// the same answer to the same prompt, which the cache relies on. The permissive guardrails cover text answers only
    /// and let a request through that the default ones refused for reading a token-revocation PR's code (M9 step 6).
    /// A request that's refused throws `ModelRefusal`; one a background app is rate limited on is asked again.
    public func respond(to prompt: String, instructions: String, maximumTokens: Int) async throws -> String {
        let options = GenerationOptions(samplingMode: .greedy, maximumResponseTokens: maximumTokens)
        var waits = 0
        while true {
            do {
                // A new session for each attempt, so a failed one's transcript isn't carried into the next.
                let session = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: Instructions(instructions))
                return try await session.respond(to: prompt, options: options).content
            } catch {
                switch Self.failure(of: error) {
                case .tooLong where prompt.count > 2_000:
                    // The token estimate was too low for this text; try once more with half of it.
                    return try await respond(to: String(prompt.prefix(prompt.count / 2)) + "\n[cut short]", instructions: instructions, maximumTokens: maximumTokens)
                case .refused:
                    throw ModelRefusal()
                case .rateLimited where waits < 3:
                    waits += 1
                    try await Task.sleep(for: .seconds(2 * waits))
                default:
                    throw error
                }
            }
        }
    }

    enum Failure {
        case refused, rateLimited, tooLong
    }

    /// What an error from the model means for the summarizer. macOS 27 throws `LanguageModelError`, and macOS 26 the
    /// cases of `GenerationError`, which 27 deprecates.
    static func failure(of error: any Error) -> Failure? {
        if let error = error as? LanguageModelSession.GenerationError {
            switch error {
            case .guardrailViolation, .refusal: return .refused
            case .rateLimited: return .rateLimited
            case .exceededContextWindowSize: return .tooLong
            default: return nil
            }
        }
        if #available(macOS 27, *), let error = error as? LanguageModelError {
            switch error {
            case .guardrailViolation, .refusal: return .refused
            case .rateLimited: return .rateLimited
            case .contextSizeExceeded: return .tooLong
            default: return nil
            }
        }
        return nil
    }
}

public enum SummaryError: LocalizedError, Equatable {
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case .unavailable(let reason): reason
        }
    }
}
