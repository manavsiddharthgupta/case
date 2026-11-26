import CaseCore
import Foundation
import Network

/// Case's tools as an MCP server over HTTP, reachable only from this Mac and only with a secret
/// that changes every launch. Claude Code connects with `mcpConfig`.
public final class ToolServer: Sendable {
    private let handler: MCPHandler
    private let token = UUID().uuidString
    private let queue = DispatchQueue(label: "case.tool-server")
    private let listener: NWListener

    public init(tools: [Tool]) throws {
        handler = MCPHandler(tools: tools)
        let parameters = NWParameters.tcp
        parameters.acceptLocalOnly = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
    }

    public func start() async throws -> String {
        let port: UInt16 = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready: continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error): continuation.resume(throwing: error)
                default: return
                }
                // Resume only once; later states don't matter here.
                listener.stateUpdateHandler = nil
            }
            listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
            listener.start(queue: queue)
        }
        let config: JSON = ["mcpServers": ["case": [
            "type": "http",
            "url": .string("http://127.0.0.1:\(port)/mcp"),
            "headers": ["Authorization": .string("Bearer \(token)")],
        ]]]
        return config.text()
    }

    public func stop() {
        listener.cancel()
    }

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        read(connection, Data())
    }

    private func read(_ connection: NWConnection, _ buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            let buffer = buffer + (data ?? Data())
            if let request = HTTPRequest(buffer) {
                respond(to: request, on: connection)
            } else if isComplete || error != nil {
                connection.cancel()
            } else {
                read(connection, buffer)
            }
        }
    }

    private func respond(to request: HTTPRequest, on connection: NWConnection) {
        // Web pages send an Origin header; only Claude Code, holding the secret, gets in.
        guard request.path == "/mcp" else { return send(404, on: connection) }
        guard request.headers["authorization"] == "Bearer \(token)" else { return send(401, on: connection) }
        guard request.headers["origin"] == nil else { return send(403, on: connection) }
        switch request.method {
        case "POST": break
        case "DELETE": return send(200, on: connection)
        default: return send(405, on: connection)
        }

        let work = Task { [handler] in
            let reply = await handler.reply(to: request.body)
            guard !Task.isCancelled else { return }
            if let reply { send(200, reply, on: connection) } else { send(202, on: connection) }
        }
        // Stop the call if the connection drops.
        connection.stateUpdateHandler = { state in
            if case .cancelled = state { work.cancel() }
            if case .failed = state { work.cancel() }
        }
    }

    private func send(_ status: Int, _ body: JSON? = nil, on connection: NWConnection) {
        let data = (try? body?.data()) ?? Data()
        var head = "HTTP/1.1 \(status) \(HTTPURLResponse.localizedString(forStatusCode: status).capitalized)\r\n"
        head += "Content-Length: \(data.count)\r\nConnection: close\r\n"
        if body != nil { head += "Content-Type: application/json\r\n" }
        connection.send(content: Data((head + "\r\n").utf8) + data, completion: .contentProcessed { _ in connection.cancel() })
    }
}

/// A complete HTTP request, or nil while more of it is still arriving.
struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    init?(_ data: Data) {
        guard let end = data.firstRange(of: Data("\r\n\r\n".utf8)) else { return nil }
        let lines = String(decoding: data[..<end.lowerBound], as: UTF8.self).components(separatedBy: "\r\n")
        let start = lines[0].split(separator: " ")
        guard start.count >= 2 else { return nil }

        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "") ?? 0
        let body = data[end.upperBound...]
        guard body.count >= length else { return nil }

        method = String(start[0])
        path = String(start[1].prefix { $0 != "?" })
        self.headers = headers
        self.body = Data(body.prefix(length))
    }
}
