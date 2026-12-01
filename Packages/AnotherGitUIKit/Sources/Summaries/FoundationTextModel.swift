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

    /// A new session per request, so one part's transcript doesn't fill the next one's context.
    public func respond(to prompt: String, instructions: String, maximumTokens: Int) async throws -> String {
        let session = LanguageModelSession(model: .default, instructions: Instructions(instructions))
        let options = GenerationOptions(temperature: 0.3, maximumResponseTokens: maximumTokens)
        do {
            return try await session.respond(to: prompt, options: options).content
        } catch LanguageModelSession.GenerationError.exceededContextWindowSize where prompt.count > 2_000 {
            // The token estimate was too low for this text; try once more with half of it.
            return try await respond(to: String(prompt.prefix(prompt.count / 2)) + "\n[cut short]", instructions: instructions, maximumTokens: maximumTokens)
        }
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
