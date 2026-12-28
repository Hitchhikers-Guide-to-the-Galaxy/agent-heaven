// Reading a request in the OpenAI chat format, and writing the answer in it.
import Foundation

/// What the caller asked, in the terms the model needs.
struct ChatRequest: Sendable {
    /// The system messages: who the model is here and what the rules are.
    var instructions: String
    /// Everything else, as one text.
    var prompt: String
    var maxTokens: Int?
    var temperature: Double?
    /// The caller asked for the hub's reply form: {"to": [...], "text": "..."}.
    var hubForm: Bool
}

struct ChatProblem: Error {
    var message: String
    var code: String
}

private func text(of content: Any?) -> String? {
    if let string = content as? String { return string }
    // Some programs send a list of parts. Only text parts are understood.
    if let parts = content as? [[String: Any]] {
        var out: [String] = []
        for part in parts {
            guard part["type"] as? String == "text", let piece = part["text"] as? String else { return nil }
            out.append(piece)
        }
        return out.joined(separator: "\n")
    }
    return nil
}

func parseChat(_ body: Data) throws -> ChatRequest {
    guard let object = try? JSONSerialization.jsonObject(with: body), let request = object as? [String: Any] else {
        throw ChatProblem(message: "The request is not a JSON object.", code: "invalid_json")
    }
    if request["stream"] as? Bool == true {
        throw ChatProblem(message: "Streaming is not offered. Send \"stream\": false.", code: "unsupported_stream")
    }
    if request["tools"] != nil || request["functions"] != nil {
        throw ChatProblem(message: "Tools are not offered.", code: "unsupported_tools")
    }
    guard let messages = request["messages"] as? [[String: Any]], !messages.isEmpty else {
        throw ChatProblem(message: "\"messages\" must be a list with at least one message.", code: "invalid_messages")
    }
    var instructions: [String] = []
    var turns: [(role: String, text: String)] = []
    for message in messages {
        guard let role = message["role"] as? String, let content = text(of: message["content"]) else {
            throw ChatProblem(message: "Each message needs a role and text content.", code: "invalid_messages")
        }
        switch role {
        case "system", "developer": instructions.append(content)
        case "user", "assistant": turns.append((role, content))
        default: throw ChatProblem(message: "A message has a role this server does not know.", code: "invalid_messages")
        }
    }
    guard let last = turns.last, last.role == "user" else {
        throw ChatProblem(message: "The last message must be from the user.", code: "invalid_messages")
    }
    // The model is asked afresh each time, so an earlier exchange is put into
    // the text, with each turn labelled.
    let prompt = turns.count == 1
        ? last.text
        : turns.map { ($0.role == "user" ? "User" : "Assistant") + ":\n" + $0.text }.joined(separator: "\n\n")

    var hubForm = false
    if let format = request["response_format"] as? [String: Any], let kind = format["type"] as? String, kind != "text" {
        let schema = (format["json_schema"] as? [String: Any])?["schema"] as? [String: Any]
        let properties = schema?["properties"] as? [String: Any]
        guard kind == "json_schema", let properties, Set(properties.keys) == ["to", "text"] else {
            // The hub's runner tries again without a form when it gets this.
            throw ChatProblem(message: "Only the hub's reply form (to, text) can be asked for.", code: "unsupported_response_format")
        }
        hubForm = true
    }
    let limit = (request["max_completion_tokens"] as? Int) ?? (request["max_tokens"] as? Int)
    return ChatRequest(
        instructions: instructions.joined(separator: "\n\n"), prompt: prompt,
        maxTokens: limit.flatMap { $0 > 0 ? $0 : nil },
        temperature: (request["temperature"] as? NSNumber)?.doubleValue, hubForm: hubForm)
}

/// The fewest tokens this text can be. Apple's note on the context window
/// gives 3 to 4 characters to a token for languages in the Latin alphabet, and
/// about one for Chinese, Japanese and Korean. Counting 4, and 1, gives a
/// number the true count is never below. A request is refused before the
/// model is asked only when even this number does not fit.
func fewestTokens(_ text: String) -> Int {
    var wide = 0
    var narrow = 0
    for scalar in text.unicodeScalars {
        if scalar.value >= 0x2E80 { wide += 1 } else { narrow += 1 }
    }
    return wide + narrow / 4
}

func chatAnswer(model: String, text: String, finish: String) -> [String: Any] {
    [
        "id": "chatcmpl-" + UUID().uuidString.lowercased(),
        "object": "chat.completion",
        "created": Int(Date().timeIntervalSince1970),
        "model": model,
        "choices": [["index": 0, "message": ["role": "assistant", "content": text], "finish_reason": finish]],
        // No "usage": this server does not know the true count, and does not invent one.
    ]
}

/// The hub's reply form, as the text of a message.
func hubReplyText(to: [String], text: String) -> String {
    let data = (try? JSONSerialization.data(withJSONObject: ["to": to, "text": text], options: [.sortedKeys])) ?? Data()
    return String(data: data, encoding: .utf8) ?? "{}"
}
