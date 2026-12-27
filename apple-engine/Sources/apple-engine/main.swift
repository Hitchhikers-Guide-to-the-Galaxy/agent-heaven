// apple-engine: a local server that gives this Mac's on-device Apple model
// the same doorway that Ollama or LM Studio give a local model, the OpenAI
// chat format. See docs/apple-engine.md.
//
//   apple-engine [--port 11535] [--key-file PATH] [--context-tokens 4096] [--stub]
//
// It listens on 127.0.0.1 only, keeps nothing, and writes one line per
// request to its log: the time, the path, the answer's code and how long it
// took. It never writes what was asked or answered.
import Foundation

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

var port: UInt16 = 11535
var keyFile = ""
var contextTokens = 4096
var useStub = false

func stop(_ message: String, code: Int32 = 2) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

var arguments = Array(CommandLine.arguments.dropFirst())
while !arguments.isEmpty {
    let flag = arguments.removeFirst()
    func value() -> String {
        guard !arguments.isEmpty else { stop("\(flag) needs a value.") }
        return arguments.removeFirst()
    }
    switch flag {
    case "--port":
        guard let number = UInt16(value()), number > 0 else { stop("--port needs a number from 1 to 65535.") }
        port = number
    case "--key-file":
        keyFile = value()
    case "--context-tokens":
        guard let number = Int(value()), number >= 512 else { stop("--context-tokens needs a number of 512 or more.") }
        contextTokens = number
    case "--stub":
        useStub = true
    default:
        stop("usage: apple-engine [--port 11535] [--key-file PATH] [--context-tokens 4096] [--stub]")
    }
}

// An optional key. With one, every caller must send it. Without one, any
// program on this Mac can ask the model, and nothing outside it can.
var key = ""
if !keyFile.isEmpty {
    guard let read = try? String(contentsOfFile: keyFile, encoding: .utf8) else { stop("The key file could not be read.") }
    key = read.trimmingCharacters(in: .whitespacesAndNewlines)
    guard key.count >= 16 else { stop("The key in the key file must be at least 16 characters.") }
}

let model: LocalModel
if useStub {
    model = StubModel()
} else {
    #if canImport(FoundationModels)
    model = AppleModel()
    #else
    stop("This machine has no Apple on-device model. Use --stub to try the server without one.")
    #endif
}

// A caller that goes away while it is being answered must not stop the server.
signal(SIGPIPE, SIG_IGN)

let listener: Int32
do {
    listener = try openListener(port: port)
} catch {
    stop("Port \(port) on this machine could not be opened. Is the server already running?", code: 1)
}
let server = Server(model: model, key: key, contextTokens: contextTokens)
let state = model.ready()
log("listening on 127.0.0.1:\(port), model \(model.name), " + (state.ok ? "ready" : "NOT ready (\(state.reason))"))

// One megabyte is far more than the model can read.
let maxBody = 1_048_576
while true {
    guard let client = acceptClient(listener) else { continue }
    let began = Date()
    var line = "-"
    let response: HTTPResponse
    do {
        let request = try readRequest(client, maxBody: maxBody)
        line = "\(request.method) \(request.path.prefix(40))"
        response = await server.handle(request)
    } catch HTTPProblem.tooLarge {
        response = .problem(413, "The request is too large.", code: "request_too_large")
    } catch HTTPProblem.closed {
        closeClient(client)
        continue
    } catch {
        response = .problem(400, "The request could not be read.", code: "invalid_request")
    }
    writeResponse(client, response)
    closeClient(client)
    log("\(line) -> \(response.status) in \(Int(Date().timeIntervalSince(began) * 1000)) ms")
}
