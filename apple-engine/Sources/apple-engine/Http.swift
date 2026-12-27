// The smallest web server that does this job: one request at a time, on this
// machine's own address only. The model answers one request at a time anyway.
import Foundation

#if canImport(Glibc)
import Glibc
#elseif canImport(Darwin)
import Darwin
#endif

struct HTTPRequest {
    var method: String
    var path: String
    var headers: [String: String]  // names in lower case
    var body: Data
}

struct HTTPResponse {
    var status: Int
    var body: Data

    static func json(_ status: Int, _ object: Any) -> HTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])) ?? Data("{}".utf8)
        return HTTPResponse(status: status, body: data)
    }

    /// An error in the shape that programs written for the OpenAI format expect.
    static func problem(_ status: Int, _ message: String, code: String) -> HTTPResponse {
        json(status, ["error": ["message": message, "type": status < 500 ? "invalid_request_error" : "server_error", "code": code]])
    }
}

enum HTTPProblem: Error {
    case malformed
    case tooLarge
    case closed
}

private let reasons: [Int: String] = [
    200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found",
    405: "Method Not Allowed", 408: "Request Timeout", 413: "Content Too Large",
    415: "Unsupported Media Type", 500: "Internal Server Error", 503: "Service Unavailable",
]

/// Listens on 127.0.0.1 only, so nothing outside this machine can connect.
func openListener(port: UInt16) throws -> Int32 {
    #if canImport(Glibc)
    let stream = Int32(SOCK_STREAM.rawValue)
    #else
    let stream = SOCK_STREAM
    #endif
    let fd = socket(AF_INET, stream, 0)
    guard fd >= 0 else { throw HTTPProblem.closed }
    var yes: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
    var address = sockaddr_in()
    #if canImport(Darwin)
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    #endif
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    address.sin_addr = in_addr(s_addr: inet_addr("127.0.0.1"))
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    guard bound == 0, listen(fd, 16) == 0 else {
        close(fd)
        throw HTTPProblem.closed
    }
    return fd
}

/// Waits for the next caller. A caller that sends nothing is dropped after 15 seconds.
func acceptClient(_ listener: Int32) -> Int32? {
    let fd = accept(listener, nil, nil)
    guard fd >= 0 else { return nil }
    var wait = timeval(tv_sec: 15, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    return fd
}

private func receive(_ fd: Int32, into data: inout Data) throws {
    var buffer = [UInt8](repeating: 0, count: 16384)
    let count = recv(fd, &buffer, buffer.count, 0)
    guard count > 0 else { throw HTTPProblem.closed }
    data.append(contentsOf: buffer[0..<count])
}

func readRequest(_ fd: Int32, maxBody: Int) throws -> HTTPRequest {
    let end = Data("\r\n\r\n".utf8)
    var data = Data()
    var split: Range<Data.Index>?
    while split == nil {
        try receive(fd, into: &data)
        split = data.range(of: end)
        if split == nil, data.count > 16384 { throw HTTPProblem.tooLarge }
    }
    guard let split, let head = String(data: data[data.startIndex..<split.lowerBound], encoding: .utf8) else {
        throw HTTPProblem.malformed
    }
    var lines = head.components(separatedBy: "\r\n")
    let first = lines.removeFirst().split(separator: " ")
    guard first.count == 3, first[2].hasPrefix("HTTP/1.") else { throw HTTPProblem.malformed }
    var headers: [String: String] = [:]
    for line in lines {
        guard let colon = line.firstIndex(of: ":") else { throw HTTPProblem.malformed }
        headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
    }
    // A body sent in pieces of unstated length is not accepted.
    guard headers["transfer-encoding"] == nil else { throw HTTPProblem.malformed }
    var length = 0
    if let stated = headers["content-length"] {
        guard let number = Int(stated), number >= 0 else { throw HTTPProblem.malformed }
        length = number
    }
    guard length <= maxBody else { throw HTTPProblem.tooLarge }
    if headers["expect"]?.lowercased() == "100-continue" {
        sendAll(fd, Data("HTTP/1.1 100 Continue\r\n\r\n".utf8))
    }
    var body = Data(data[split.upperBound...])
    while body.count < length {
        try receive(fd, into: &body)
    }
    let path = String(first[1].split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false).first ?? "")
    return HTTPRequest(method: String(first[0]), path: path, headers: headers, body: Data(body.prefix(length)))
}

private func sendAll(_ fd: Int32, _ data: Data) {
    data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) in
        var sent = 0
        while sent < raw.count {
            let count = send(fd, raw.baseAddress! + sent, raw.count - sent, 0)
            if count <= 0 { return }
            sent += count
        }
    }
}

func writeResponse(_ fd: Int32, _ response: HTTPResponse) {
    let head = "HTTP/1.1 \(response.status) \(reasons[response.status] ?? "Error")\r\n"
        + "Content-Type: application/json\r\n"
        + "Content-Length: \(response.body.count)\r\n"
        + "Connection: close\r\n\r\n"
    sendAll(fd, Data(head.utf8) + response.body)
}

func closeClient(_ fd: Int32) {
    close(fd)
}
