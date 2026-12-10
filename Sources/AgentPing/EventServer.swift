import Foundation
import AgentPingCore
import Network

/// A tiny HTTP server bound to 127.0.0.1 that receives hook events from the
/// CLIs. It intentionally implements only what is needed: POST /notify,
/// POST /hook, POST /test and GET /status.
final class EventServer {
    static let shared = EventServer()

    var onPayload: ((HookPayload, Bool) -> Void)?
    var onReady: ((UInt16) -> Void)?
    var onFailure: ((String) -> Void)?
    var onStatus: (() -> [[String: Any]])?
    var onClear: (() -> Void)?

    private(set) var port: UInt16 = 0

    private var token = ""
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.agentping.http")
    private var candidates: [UInt16] = []
    private var starting = false
    private var connectionCount = 0
    private let maxConnections = 32
    private var timeouts: [ObjectIdentifier: DispatchWorkItem] = [:]

    private init() {}

    func start() {
        loadOrCreateToken()
        queue.async {
            guard !self.starting else { return }
            self.starting = true
            self.candidates = Array(45731...45740)
            self.tryNext()
        }
    }

    /// A shared secret written to ~/.agentping/token (mode 600). The hooks read
    /// it and send it back so only our own integrations can talk to the server.
    func loadOrCreateToken() {
        let url = Log.directory.appendingPathComponent("token")
        if let existing = try? String(contentsOf: url, encoding: .utf8),
           existing.trimmingCharacters(in: .whitespacesAndNewlines).count >= 16 {
            token = existing.trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }

        var generator = SystemRandomNumberGenerator()
        let bytes = (0..<32).map { _ in UInt8.random(in: 0...255, using: &generator) }
        let newToken = bytes.map { String(format: "%02x", $0) }.joined()

        token = newToken
        Log.ensurePrivateDirectory()
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: Data(newToken.utf8),
                                       attributes: [.posixPermissions: 0o600])
        Log.write("auth token generated")
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
        }
    }

    private func tryNext() {
        guard let port = candidates.first else {
            starting = false
            DispatchQueue.main.async { self.onFailure?("No free localhost port available") }
            return
        }
        candidates.removeFirst()

        guard let nwPort = NWEndpoint.Port(rawValue: port) else {
            tryNext()
            return
        }

        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host("127.0.0.1"), port: nwPort)

        do {
            let listener = try NWListener(using: parameters)
            self.listener = listener

            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    let actual = listener.port?.rawValue ?? port
                    self.port = actual
                    Log.write("server listening on 127.0.0.1:\(actual)")
                    DispatchQueue.main.async { self.onReady?(actual) }
                case .failed(let error):
                    Log.write("listener on \(port) failed: \(error)")
                    listener.cancel()
                    if self.listener === listener { self.listener = nil }
                    self.tryNext()
                case .waiting(let error):
                    if case let .posix(code) = error, code == .EADDRINUSE {
                        Log.write("listener on \(port) is in use; trying another port")
                        listener.cancel()
                        if self.listener === listener { self.listener = nil }
                        self.tryNext()
                    } else {
                        // Transient (sleep/wake, network change); NWListener retries.
                        Log.write("listener on \(port) waiting: \(error)")
                    }
                default:
                    break
                }
            }

            listener.newConnectionHandler = { [weak self] connection in
                self?.accept(connection)
            }

            listener.start(queue: queue)
        } catch {
            Log.write("could not create listener on \(port): \(error)")
            tryNext()
        }
    }

    // MARK: - Connections

    private func accept(_ connection: NWConnection) {
        // Cap concurrent connections and time each one out so a slow client
        // can't tie up the listener (slowloris).
        if connectionCount >= maxConnections {
            connection.cancel()
            return
        }
        connectionCount += 1
        let id = ObjectIdentifier(connection)

        let timeout = DispatchWorkItem { [weak self] in
            self?.timeouts.removeValue(forKey: id)
            connection.cancel()
        }
        timeouts[id] = timeout

        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled:
                self?.timeouts.removeValue(forKey: id)
                self?.connectionCount = max(0, (self?.connectionCount ?? 1) - 1)
            default:
                break
            }
        }

        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5, execute: timeout)
        receive(connection, buffer: Data())
    }

    private func clearTimeout(for connection: NWConnection) {
        timeouts.removeValue(forKey: ObjectIdentifier(connection))?.cancel()
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            var accumulated = buffer
            if let data { accumulated.append(data) }

            switch HTTPRequest.parse(accumulated) {
            case .request(let request):
                self.handle(connection, request: request)
                return
            case .rejected:
                self.clearTimeout(for: connection)
                self.reply(connection, status: "400 Bad Request", json: #"{"ok":false,"error":"bad request"}"#)
                return
            case .incomplete:
                break
            }

            if isComplete || error != nil || accumulated.count > 1_000_000 {
                self.clearTimeout(for: connection)
                self.reply(connection, status: "400 Bad Request", json: #"{"ok":false,"error":"bad request"}"#)
                return
            }

            self.receive(connection, buffer: accumulated)
        }
    }

    private func handle(_ connection: NWConnection, request: HTTPRequest) {
        clearTimeout(for: connection)

        // /health is a public liveness probe; everything else is authenticated.
        if request.path == "/health" {
            reply(connection, status: "200 OK", json: #"{"ok":true}"#)
            return
        }

        guard isAuthorized(request) else {
            reply(connection, status: "401 Unauthorized", json: #"{"ok":false,"error":"unauthorized"}"#)
            return
        }

        switch (request.method, request.path) {
        case ("GET", "/status"):
            var alerts: [[String: Any]] = []
            DispatchQueue.main.sync {
                alerts = self.onStatus?() ?? []
            }
            let body: [String: Any] = ["ok": true, "port": Int(port), "alerts": alerts]
            reply(connection, status: "200 OK", object: body)

        case ("POST", "/clear"):
            DispatchQueue.main.async { self.onClear?() }
            reply(connection, status: "200 OK", json: #"{"ok":true}"#)

        case ("POST", "/notify"), ("POST", "/hook"), ("POST", "/test"):
            let payload = HookPayload.parse(headers: request.headers, body: request.body, path: request.path)
            let isTest = request.path == "/test"
            Log.write("event \(payload.kind.rawValue) from \(payload.source): \(payload.message)")
            DispatchQueue.main.async {
                self.onPayload?(payload, isTest)
            }
            reply(connection, status: "200 OK", json: #"{"ok":true}"#)

        default:
            reply(connection, status: "404 Not Found", json: #"{"ok":false,"error":"not found"}"#)
        }
    }

    /// Reject browser-originated requests (Origin/Referer), requests that
    /// didn't target loopback (Host), and anything without the shared token.
    private func isAuthorized(_ request: HTTPRequest) -> Bool {
        if let origin = request.headers["origin"], !origin.isEmpty { return false }
        if let referer = request.headers["referer"], !referer.isEmpty { return false }
        if let host = request.headers["host"], !isLoopbackHost(host) { return false }

        // Fail closed: if the token is somehow missing, reject everything.
        guard !token.isEmpty else { return false }
        guard let provided = request.headers["x-agentping-token"] else { return false }
        return constantTimeEqual(provided, token)
    }

    /// Accept only 127.0.0.1 / localhost / ::1 (with or without a port), so a
    /// DNS-rebinding request targeting attacker.com can't reach the listener.
    private func isLoopbackHost(_ raw: String) -> Bool {
        let value = raw.trimmingCharacters(in: .whitespaces).lowercased()
        var name = value
        if name.hasPrefix("[") {
            if let end = name.firstIndex(of: "]") {
                name = String(name[name.index(after: name.startIndex)..<end])
            }
        } else if name.filter({ $0 == ":" }).count == 1, let colon = name.firstIndex(of: ":") {
            name = String(name[..<colon])
        }
        return name == "127.0.0.1" || name == "localhost" || name == "::1"
    }

    /// Constant-time comparison so token timing can't be probed.
    private func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var result: UInt8 = 0
        for i in 0..<aBytes.count { result |= aBytes[i] ^ bBytes[i] }
        return result == 0
    }

    private func reply(_ connection: NWConnection, status: String, json: String) {
        reply(connection, status: status, body: Data(json.utf8), contentType: "application/json")
    }

    private func reply(_ connection: NWConnection, status: String, object: Any) {
        let data = (try? JSONSerialization.data(withJSONObject: object, options: [])) ?? Data("{}".utf8)
        reply(connection, status: status, body: data, contentType: "application/json")
    }

    private func reply(_ connection: NWConnection, status: String, body: Data, contentType: String) {
        var header = "HTTP/1.1 \(status)\r\n"
        header += "Content-Type: \(contentType)\r\n"
        header += "Content-Length: \(body.count)\r\n"
        header += "Connection: close\r\n"
        header += "\r\n"

        var response = Data(header.utf8)
        response.append(body)

        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }
}

// MARK: - Request parsing

enum HTTPParseResult {
    case incomplete
    case request(HTTPRequest)
    case rejected
}

struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    static func parse(_ buffer: Data) -> HTTPParseResult {
        guard let headerRange = buffer.range(of: Data("\r\n\r\n".utf8)) else { return .incomplete }
        let headerData = Data(buffer[buffer.startIndex..<headerRange.lowerBound])
        guard let headerText = String(data: headerData, encoding: .utf8) else { return .rejected }

        var lines = headerText.components(separatedBy: "\r\n")
        guard let requestLine = lines.first else { return .rejected }
        lines.removeFirst()

        let parts = requestLine.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return .rejected }
        let method = String(parts[0])
        let path = String(parts[1].split(separator: "?").first ?? parts[1])

        // Reject duplicate security-relevant headers (request smuggling / auth
        // ambiguity) rather than silently keeping the last value.
        var seen = Set<String>()
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let name = line[line.startIndex..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if ["content-length", "host", "x-agentping-token"].contains(name) {
                if seen.contains(name) { return .rejected }
                seen.insert(name)
            }
            headers[name] = value
        }

        let contentLength = Int(headers["content-length"] ?? "") ?? 0
        let bodyStart = headerRange.upperBound
        guard buffer.count - bodyStart >= contentLength else { return .incomplete }
        let body = Data(buffer[bodyStart..<(bodyStart + contentLength)])

        return .request(HTTPRequest(method: method, path: path, headers: headers, body: body))
    }
}
