// What the server needs from a model, and a stand-in for trying the server
// on a machine that has no model.
import Foundation

struct ModelAnswer: Sendable {
    var text: String
    /// "stop" for a whole reply, "content_filter" for one the model declined.
    var finish: String
}

enum ModelProblem: Error {
    /// The model cannot be used on this machine now. The text says why.
    case unavailable(String)
    /// The request and the reply together do not fit the model's context.
    case tooLong
    /// Anything else. The text is a short name, never part of the request.
    case failed(String)
}

protocol LocalModel: Sendable {
    var name: String { get }
    /// Whether the model can be asked now, and if not, why.
    func ready() -> (ok: Bool, reason: String)
    func answer(_ request: ChatRequest) async throws -> ModelAnswer
}

/// Answers without a model, so that the server and whatever calls it can be
/// tried anywhere. Started with --stub. It says how much it was given, and a
/// few marker words in the request make it fail in each way a real model can.
struct StubModel: LocalModel {
    let name = "stub"

    func ready() -> (ok: Bool, reason: String) { (true, "") }

    func answer(_ request: ChatRequest) async throws -> ModelAnswer {
        if request.prompt.contains("STUB-TOO-LONG") { throw ModelProblem.tooLong }
        if request.prompt.contains("STUB-UNAVAILABLE") { throw ModelProblem.unavailable("modelNotReady") }
        if request.prompt.contains("STUB-FAIL") { throw ModelProblem.failed("stubFailure") }
        if request.prompt.contains("STUB-DECLINE") { return ModelAnswer(text: "", finish: "content_filter") }
        let said = "Stand-in reply: \(request.instructions.count) characters of instructions and "
            + "\(request.prompt.count) characters of request were read."
        return ModelAnswer(text: request.hubForm ? hubReplyText(to: [], text: said) : said, finish: "stop")
    }
}
