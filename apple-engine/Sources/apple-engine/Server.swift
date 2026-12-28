// What the server answers to each request.
import Foundation

func log(_ line: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write(Data("\(stamp) \(line)\n".utf8))
}

struct Server: Sendable {
    let model: any LocalModel
    /// Empty for no key.
    let key: String
    /// The model's whole context, for its instructions, the request and the reply.
    let contextTokens: Int

    /// A browser on this Mac must not be able to reach the model from a web
    /// page. Two things stop it: the request must name this machine as its host,
    /// and a request with a body must say it is JSON, which a page cannot send
    /// to another site without asking first, and this server never says yes.
    func allowed(_ request: HTTPRequest) -> HTTPResponse? {
        let host = (request.headers["host"] ?? "").lowercased()
        let name = host.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        guard name == "127.0.0.1" || name == "localhost" else {
            return .problem(403, "This server answers only on this machine's own address.", code: "forbidden_host")
        }
        guard request.headers["origin"] == nil else {
            return .problem(403, "Requests from web pages are not answered.", code: "forbidden_origin")
        }
        if !key.isEmpty {
            let sent = request.headers["authorization"] ?? ""
            guard sent == "Bearer " + key else {
                return .problem(401, "A key is needed.", code: "invalid_api_key")
            }
        }
        return nil
    }

    func handle(_ request: HTTPRequest) async -> HTTPResponse {
        if let refusal = allowed(request) { return refusal }
        switch request.path {
        case "/health":
            guard request.method == "GET" else { return .problem(405, "Use GET.", code: "method_not_allowed") }
            let state = model.ready()
            return state.ok
                ? .json(200, ["status": "ok", "model": model.name, "context_tokens": contextTokens])
                : .json(503, ["status": "unavailable", "model": model.name, "reason": state.reason])

        case "/v1/models":
            guard request.method == "GET" else { return .problem(405, "Use GET.", code: "method_not_allowed") }
            return .json(200, ["object": "list", "data": [["id": model.name, "object": "model", "owned_by": "this-machine"]]])

        case "/v1/chat/completions":
            guard request.method == "POST" else { return .problem(405, "Use POST.", code: "method_not_allowed") }
            guard (request.headers["content-type"] ?? "").lowercased().hasPrefix("application/json") else {
                return .problem(415, "Send the request as application/json.", code: "unsupported_media_type")
            }
            let chat: ChatRequest
            do {
                chat = try parseChat(request.body)
            } catch let problem as ChatProblem {
                return .problem(400, problem.message, code: problem.code)
            } catch {
                return .problem(400, "The request could not be read.", code: "invalid_request")
            }
            // Refused here only when it cannot possibly fit. Otherwise the model
            // itself says whether it fits.
            let fewest = fewestTokens(chat.instructions) + fewestTokens(chat.prompt)
            guard fewest < contextTokens else {
                return .problem(
                    413, "The request is at least \(fewest) tokens. The model's whole context, with its reply, is \(contextTokens).",
                    code: "context_length_exceeded")
            }
            do {
                let answer = try await model.answer(chat)
                return .json(200, chatAnswer(model: model.name, text: answer.text, finish: answer.finish))
            } catch ModelProblem.tooLong {
                return .problem(413, "The request and its reply do not fit the model's context of \(contextTokens) tokens.",
                                code: "context_length_exceeded")
            } catch ModelProblem.unavailable(let reason) {
                return .problem(503, "The model cannot be used now (\(reason)).", code: "model_unavailable")
            } catch ModelProblem.failed(let kind) {
                return .problem(500, "The model did not answer (\(kind)).", code: "model_failed")
            } catch {
                return .problem(500, "The model did not answer.", code: "model_failed")
            }

        default:
            return .problem(404, "There is nothing at this path.", code: "not_found")
        }
    }
}
