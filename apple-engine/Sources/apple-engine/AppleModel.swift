// Apple's on-device language model, through the FoundationModels framework.
//
// This file is compiled only on a Mac that has the framework. It has been
// written from Apple's documentation and NOT yet built or run on a Mac: see
// docs/apple-engine.md, "What has been checked". It keeps to the oldest and
// plainest calls, which Apple documents from macOS 26.0 on.
#if canImport(FoundationModels)
import Foundation
import FoundationModels

/// The hub's reply form. With it the framework makes the model keep to the
/// form, so a small model cannot write something the hub cannot read.
@Generable
struct HubReply {
    @Guide(description: "The ids of the engines this reply is addressed to. Empty when no one needs to answer.")
    var to: [String]

    @Guide(description: "The reply itself, in Markdown.")
    var text: String
}

struct AppleModel: LocalModel {
    let name = "apple-on-device"

    func ready() -> (ok: Bool, reason: String) {
        switch SystemLanguageModel.default.availability {
        case .available:
            return (true, "")
        case .unavailable(let reason):
            // For example: Apple Intelligence is switched off, the Mac is not
            // eligible, or the model is still being downloaded.
            return (false, shortName(reason))
        @unknown default:
            return (false, "unknown")
        }
    }

    func answer(_ request: ChatRequest) async throws -> ModelAnswer {
        let state = ready()
        guard state.ok else { throw ModelProblem.unavailable(state.reason) }

        // A new session for each request: nothing is remembered between them.
        let session = request.instructions.isEmpty
            ? LanguageModelSession()
            : LanguageModelSession(instructions: request.instructions)
        var options = GenerationOptions()
        if let temperature = request.temperature { options.temperature = temperature }
        if let limit = request.maxTokens { options.maximumResponseTokens = limit }

        do {
            if request.hubForm {
                let response = try await session.respond(to: request.prompt, generating: HubReply.self, options: options)
                return ModelAnswer(text: hubReplyText(to: response.content.to, text: response.content.text), finish: "stop")
            }
            let response = try await session.respond(to: request.prompt, options: options)
            return ModelAnswer(text: response.content, finish: "stop")
        } catch {
            // The names of these errors differ between macOS 26 and 27, so
            // they are told apart by name and not by type. Only the short
            // name is kept: the full description can hold the request.
            let kind = shortName(error)
            let lower = kind.lowercased()
            if lower.contains("context") { throw ModelProblem.tooLong }
            if lower.contains("guardrail") || lower.contains("refus") {
                return ModelAnswer(text: "", finish: "content_filter")
            }
            throw ModelProblem.failed(kind)
        }
    }
}

/// The case name of a value, such as "modelNotReady", and nothing it carries.
private func shortName(_ value: Any) -> String {
    let whole = String(describing: value)
    let name = whole.prefix { $0.isLetter || $0.isNumber || $0 == "." || $0 == "_" }
    return name.isEmpty ? "unknown" : String(name.prefix(60))
}
#endif
