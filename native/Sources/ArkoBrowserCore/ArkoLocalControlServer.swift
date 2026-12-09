import CryptoKit
import Darwin
import Foundation
import Network

/// Route A Security-Hardened Unix Domain Socket (`AF_UNIX`, `0600`, `getpeereid` same-UID verified)
/// External CLI & MCP Control Bridge (with optional `ARKO_ENABLE_TCP_LOOPBACK=1` fallback).
/// Eliminates localhost TCP DNS-rebinding and local webpage port-scanning attack vectors.
public final class ArkoLocalControlServer: @unchecked Sendable {
    public typealias CommandHandler = @Sendable (_ name: String, _ argumentsJSON: String) async throws -> String

    public let gate: ArkoControlSecurityGate
    public let endpointFileURL: URL
    public let socketFileURL: URL
    public let appVersion: String
    public let chromiumVersion: String
    private let commandHandler: CommandHandler

    private var udsSocketFd: Int32 = -1
    private var udsAcceptSource: DispatchSourceRead?
    private var tcpListener: NWListener?
    private let queue = DispatchQueue(label: "com.mistbreak.arko.uds-control-server", qos: .userInitiated)
    private(set) public var boundSocketPath: String = ""
    private(set) public var boundPort: UInt16 = 0

    public init(
        token: String = UUID().uuidString.replacingOccurrences(of: "-", with: "") + UUID().uuidString.replacingOccurrences(of: "-", with: ""),
        endpointFileURL: URL? = nil,
        socketFileURL: URL? = nil,
        appVersion: String = "0.7.0",
        chromiumVersion: String = ArkoNativeRuntime.embeddedCefChromiumVersion,
        commandHandler: @escaping CommandHandler
    ) {
        self.gate = ArkoControlSecurityGate(bearerToken: token)
        let resolvedEndpointURL: URL
        if let endpointFileURL {
            resolvedEndpointURL = endpointFileURL
        } else {
            let arkoHome = ProcessInfo.processInfo.environment["ARKO_HOME"]
                ?? (NSHomeDirectory() as NSString).appendingPathComponent(".arko")
            resolvedEndpointURL = URL(fileURLWithPath: arkoHome).appendingPathComponent("control-endpoint.json")
        }
        self.endpointFileURL = resolvedEndpointURL

        if let socketFileURL {
            self.socketFileURL = Self.resolveSafeUnixSocketURL(preferred: socketFileURL)
        } else {
            let candidate = resolvedEndpointURL.deletingLastPathComponent().appendingPathComponent("control.sock")
            self.socketFileURL = Self.resolveSafeUnixSocketURL(preferred: candidate)
        }

        self.appVersion = appVersion
        self.chromiumVersion = chromiumVersion
        self.commandHandler = commandHandler
    }

    /// Ensures `sockaddr_un.sun_path` stays strictly below Darwin's 104-byte limit even inside deep temp directories.
    public static func resolveSafeUnixSocketURL(preferred: URL) -> URL {
        if preferred.path.utf8.count < 98 {
            return preferred
        }
        let digest = SHA256.hash(data: Data(preferred.path.utf8))
        let hex = digest.prefix(6).map { String(format: "%02x", $0) }.joined()
        return URL(fileURLWithPath: "/tmp/arko-ctl-\(getuid())-\(hex).sock")
    }

    public func start(preferredPort: UInt16 = 43915, enableLoopbackFallback: Bool? = nil) throws {
        try startUnixDomainSocketListener()

        let wantTcp = enableLoopbackFallback ?? (ProcessInfo.processInfo.environment["ARKO_ENABLE_TCP_LOOPBACK"] == "1")
        if wantTcp {
            try startLoopbackTcpFallback(preferredPort: preferredPort)
        } else {
            writeEndpointDiscoveryFile()
        }
    }

    private func startUnixDomainSocketListener() throws {
        let fm = FileManager.default
        let sockDir = socketFileURL.deletingLastPathComponent()
        try fm.createDirectory(at: sockDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        let path = socketFileURL.path
        unlink(path)

        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else {
            throw NSError(domain: "ArkoLocalControlServer", code: Int(errno), userInfo: [NSLocalizedDescriptionKey: "AF_UNIX socket() failed"])
        }

        let currentFlags = fcntl(fd, F_GETFL, 0)
        _ = fcntl(fd, F_SETFL, currentFlags | O_NONBLOCK)

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let utf8 = Array(path.utf8CString)
        let maxSunLen = MemoryLayout.size(ofValue: addr.sun_path)
        guard utf8.count <= maxSunLen else {
            Darwin.close(fd)
            throw NSError(domain: "ArkoLocalControlServer", code: Int(ENAMETOOLONG), userInfo: [NSLocalizedDescriptionKey: "Unix socket path exceeds sun_path limit"])
        }
        addr.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &addr.sun_path) { rawBuf in
            for i in 0..<utf8.count {
                rawBuf[i] = UInt8(bitPattern: utf8[i])
            }
        }

        let bindRes = withUnsafePointer(to: &addr) { ptr -> Int32 in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                Darwin.bind(fd, sockPtr, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard bindRes == 0 else {
            let err = errno
            Darwin.close(fd)
            throw NSError(domain: "ArkoLocalControlServer", code: Int(err), userInfo: [NSLocalizedDescriptionKey: "AF_UNIX bind() failed (\(err))"])
        }

        // Enforce owner-only `0600` permissions on the Unix Domain Socket inode
        _ = Darwin.chmod(path, mode_t(0o600))

        guard Darwin.listen(fd, 32) == 0 else {
            let err = errno
            Darwin.close(fd)
            unlink(path)
            throw NSError(domain: "ArkoLocalControlServer", code: Int(err), userInfo: [NSLocalizedDescriptionKey: "AF_UNIX listen() failed (\(err))"])
        }

        self.udsSocketFd = fd
        self.boundSocketPath = path

        let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in
            self?.acceptPendingUnixConnections()
        }
        source.setCancelHandler {
            if fd >= 0 {
                Darwin.close(fd)
            }
        }
        self.udsAcceptSource = source
        source.resume()
    }

    private func acceptPendingUnixConnections() {
        guard udsSocketFd >= 0 else { return }
        let expectedUid = Darwin.getuid()

        while true {
            var clientAddr = sockaddr_un()
            var addrLen = socklen_t(MemoryLayout<sockaddr_un>.size)
            let clientFd = withUnsafeMutablePointer(to: &clientAddr) { ptr -> Int32 in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { sockPtr in
                    Darwin.accept(udsSocketFd, sockPtr, &addrLen)
                }
            }
            if clientFd < 0 {
                break
            }

            // Keep accepted client socket non-blocking (`O_NONBLOCK`) and drive reads via GCD `DispatchSourceRead`
            // so stalled/slow local clients never starve GCD's `.userInitiated` worker thread pool!
            let acceptedFlags = fcntl(clientFd, F_GETFL, 0)
            if acceptedFlags >= 0 && (acceptedFlags & O_NONBLOCK) == 0 {
                _ = fcntl(clientFd, F_SETFL, acceptedFlags | O_NONBLOCK)
            }

            // Kernel-verified peer credential check (`getpeereid` prevents cross-UID local privilege escalation!)
            var peerUid: uid_t = UInt32.max
            var peerGid: gid_t = UInt32.max
            if Darwin.getpeereid(clientFd, &peerUid, &peerGid) != 0 || peerUid != expectedUid {
                Darwin.close(clientFd)
                continue
            }

            // Prevent SIGPIPE on abrupt client disconnect
            var noSigPipe: Int32 = 1
            _ = Darwin.setsockopt(clientFd, SOL_SOCKET, SO_NOSIGPIPE, &noSigPipe, socklen_t(MemoryLayout<Int32>.size))

            handleUnixClient(fd: clientFd)
        }
    }

    /// Single-pass O(M) incremental HTTP/1.1 request framer (parses headers at most once regardless of chunk count).
    private final class IncrementalHTTPFramer: @unchecked Sendable {
        static let maxPayloadBytes = 2_097_152
        private static let headerDelimiter = Data("\r\n\r\n".utf8)

        enum Outcome {
            case needMoreBytes
            case complete(ControlHTTPRequest)
            case rejected(statusCode: Int, jsonBody: String)
        }

        private var buffer = Data()
        private var parsedHeaderMeta: (method: String, path: String, headers: [String: String], bodyStart: Int, contentLength: Int)?
        private var searchScanOffset: Int = 0

        func appendAndEvaluate(_ bytes: UnsafeRawBufferPointer) -> Outcome {
            if bytes.count > 0, let base = bytes.baseAddress {
                buffer.append(base.assumingMemoryBound(to: UInt8.self), count: bytes.count)
            }
            return evaluateCurrentBuffer()
        }

        func appendAndEvaluate(_ data: Data) -> Outcome {
            if !data.isEmpty {
                buffer.append(data)
            }
            return evaluateCurrentBuffer()
        }

        private func evaluateCurrentBuffer() -> Outcome {
            if parsedHeaderMeta == nil {
                let startSearch = max(0, searchScanOffset - 3)
                guard buffer.count >= 4,
                      let sep = buffer.range(of: Self.headerDelimiter, options: [], in: startSearch..<buffer.count)
                else {
                    searchScanOffset = buffer.count
                    if buffer.count > 65_536 {
                        return .rejected(statusCode: 431, jsonBody: #"{"ok":false,"error":"HTTP header too large"}"#)
                    }
                    return .needMoreBytes
                }

                guard let headerText = String(data: buffer[0..<sep.lowerBound], encoding: .utf8) else {
                    return .rejected(statusCode: 400, jsonBody: #"{"ok":false,"error":"Malformed UTF-8 HTTP header"}"#)
                }
                var lines = headerText.split(separator: "\r\n", omittingEmptySubsequences: false)
                guard let requestLine = lines.first else {
                    return .rejected(statusCode: 400, jsonBody: #"{"ok":false,"error":"Missing HTTP request line"}"#)
                }
                lines.removeFirst()
                let parts = requestLine.split(separator: " ")
                guard parts.count >= 2 else {
                    return .rejected(statusCode: 400, jsonBody: #"{"ok":false,"error":"Malformed HTTP request line"}"#)
                }
                let method = String(parts[0]).uppercased()
                let rawPath = parts[1]
                let cleanPath = String(rawPath.split(separator: "?", maxSplits: 1).first ?? rawPath)

                var headers: [String: String] = [:]
                headers.reserveCapacity(min(lines.count, 16))
                for line in lines where !line.isEmpty {
                    guard let colon = line.firstIndex(of: ":") else { continue }
                    let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                    let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                    headers[key] = val
                }

                let contentLength: Int
                if let rawLen = headers["content-length"] {
                    guard let parsedLen = Int(rawLen), parsedLen >= 0 else {
                        return .rejected(statusCode: 400, jsonBody: #"{"ok":false,"error":"Invalid Content-Length"}"#)
                    }
                    if parsedLen > Self.maxPayloadBytes {
                        return .rejected(statusCode: 413, jsonBody: #"{"ok":false,"error":"Payload exceeds 2MB limit"}"#)
                    }
                    contentLength = parsedLen
                } else {
                    contentLength = 0
                }

                let bodyStart = sep.upperBound
                let (totalNeeded, overflow) = bodyStart.addingReportingOverflow(contentLength)
                if overflow || totalNeeded > Self.maxPayloadBytes + 65_536 {
                    return .rejected(statusCode: 413, jsonBody: #"{"ok":false,"error":"Payload exceeds 2MB limit"}"#)
                }
                if buffer.count < totalNeeded {
                    buffer.reserveCapacity(totalNeeded)
                }
                parsedHeaderMeta = (method, cleanPath, headers, bodyStart, contentLength)
            }

            guard let meta = parsedHeaderMeta else { return .needMoreBytes }
            let totalNeeded = meta.bodyStart + meta.contentLength
            guard buffer.count >= totalNeeded else {
                return .needMoreBytes
            }
            let bodyStr: String
            if meta.contentLength == 0 {
                bodyStr = ""
            } else {
                bodyStr = String(data: buffer[meta.bodyStart..<totalNeeded], encoding: .utf8) ?? ""
            }
            return .complete(ControlHTTPRequest(method: meta.method, path: meta.path, headers: meta.headers, body: bodyStr))
        }
    }

    private static func writeResponseAndCloseUnixSocket(fd: Int32, response: ControlHTTPResponse) {
        var tv = timeval(tv_sec: 10, tv_usec: 0)
        var flags = fcntl(fd, F_GETFL, 0)
        if flags >= 0 && (flags & O_NONBLOCK) != 0 {
            flags &= ~O_NONBLOCK
            _ = fcntl(fd, F_SETFL, flags)
        }
        _ = Darwin.setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        let packet = serializeHTTPResponsePacket(response)
        packet.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var offset = 0
            while offset < rawBuf.count {
                let written = Darwin.write(fd, base.advanced(by: offset), rawBuf.count - offset)
                if written > 0 {
                    offset += written
                } else if written < 0 && errno == EINTR {
                    continue
                } else {
                    break
                }
            }
        }
        Darwin.close(fd)
    }

    private func handleUnixClient(fd: Int32) {
        let framer = IncrementalHTTPFramer()
        let readSource = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        var finished = false
        var handoffToWriter = false

        let timeoutWork = DispatchWorkItem {
            guard !finished else { return }
            finished = true
            readSource.cancel()
        }
        queue.asyncAfter(deadline: .now() + 15.0, execute: timeoutWork)

        readSource.setCancelHandler {
            timeoutWork.cancel()
            if !handoffToWriter {
                Darwin.close(fd)
            }
        }

        readSource.setEventHandler { [weak self] in
            guard !finished else { return }
            var stackBuf = [UInt8](repeating: 0, count: 32_768)
            while true {
                let n = Darwin.read(fd, &stackBuf, stackBuf.count)
                if n > 0 {
                    let outcome = stackBuf.withUnsafeBytes { raw in
                        framer.appendAndEvaluate(UnsafeRawBufferPointer(rebasing: raw[0..<n]))
                    }
                    switch outcome {
                    case .needMoreBytes:
                        continue
                    case .rejected(let status, let errJson):
                        finished = true
                        handoffToWriter = true
                        readSource.cancel()
                        DispatchQueue.global(qos: .utility).async {
                            Self.writeResponseAndCloseUnixSocket(
                                fd: fd,
                                response: ControlHTTPResponse(statusCode: status, jsonBody: errJson)
                            )
                        }
                        return
                    case .complete(let req):
                        finished = true
                        handoffToWriter = true
                        readSource.cancel()
                        guard let self else {
                            Darwin.close(fd)
                            return
                        }
                        Task {
                            let resp = await self.routeRequest(req)
                            Self.writeResponseAndCloseUnixSocket(fd: fd, response: resp)
                        }
                        return
                    }
                } else if n == 0 {
                    finished = true
                    readSource.cancel()
                    return
                } else {
                    let err = errno
                    if err == EINTR {
                        continue
                    }
                    if err == EAGAIN || err == EWOULDBLOCK {
                        return
                    }
                    finished = true
                    readSource.cancel()
                    return
                }
            }
        }
        readSource.resume()
    }

    private func startLoopbackTcpFallback(preferredPort: UInt16) throws {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = NWEndpoint.hostPort(
            host: .ipv4(.loopback),
            port: NWEndpoint.Port(rawValue: preferredPort) ?? .any
        )

        let nwListener: NWListener
        if let preferred = try? NWListener(using: params) {
            nwListener = preferred
        } else {
            let fallbackParams = NWParameters.tcp
            fallbackParams.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
            nwListener = try NWListener(using: fallbackParams)
        }

        nwListener.newConnectionHandler = { [weak self] conn in
            self?.handleTcpConnection(conn)
        }

        nwListener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            if case .ready = state, let port = nwListener.port?.rawValue {
                self.boundPort = port
                self.writeEndpointDiscoveryFile()
            }
        }

        self.tcpListener = nwListener
        nwListener.start(queue: queue)
    }

    public func stop() {
        if let source = udsAcceptSource {
            udsAcceptSource = nil
            udsSocketFd = -1
            source.cancel()
        } else if udsSocketFd >= 0 {
            Darwin.close(udsSocketFd)
            udsSocketFd = -1
        }
        if !boundSocketPath.isEmpty {
            unlink(boundSocketPath)
            boundSocketPath = ""
        }
        tcpListener?.cancel()
        tcpListener = nil
        boundPort = 0
        try? FileManager.default.removeItem(at: endpointFileURL)
    }

    private func writeEndpointDiscoveryFile() {
        let fm = FileManager.default
        let dir = endpointFileURL.deletingLastPathComponent()
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])

        var payload: [String: Any] = [
            "transport": "unix",
            "socketPath": boundSocketPath,
            "token": gate.bearerToken,
            "pid": Int(ProcessInfo.processInfo.processIdentifier),
            "uid": Int(Darwin.getuid()),
            "version": appVersion,
            "chromiumVersion": chromiumVersion,
            "updatedAt": ISO8601DateFormatter().string(from: Date())
        ]
        if boundPort > 0 {
            payload["host"] = "127.0.0.1"
            payload["port"] = Int(boundPort)
        }
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted]) else { return }
        try? data.write(to: endpointFileURL, options: [.atomic])
        try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: endpointFileURL.path)
    }

    private final class SendableTimeoutToken: @unchecked Sendable {
        private let lock = NSLock()
        private var item: DispatchWorkItem?

        init(_ item: DispatchWorkItem) {
            self.item = item
        }

        func cancel() {
            lock.lock()
            let current = item
            item = nil
            lock.unlock()
            current?.cancel()
        }
    }

    private func handleTcpConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        let framer = IncrementalHTTPFramer()
        let timeoutWork = DispatchWorkItem { [weak conn] in
            if let conn, conn.state != .cancelled {
                conn.cancel()
            }
        }
        queue.asyncAfter(deadline: .now() + 30.0, execute: timeoutWork)
        let timeoutToken = SendableTimeoutToken(timeoutWork)
        receiveTcpHTTPRequest(on: conn, framer: framer, timeoutToken: timeoutToken)
    }

    private func receiveTcpHTTPRequest(
        on conn: NWConnection,
        framer: IncrementalHTTPFramer,
        timeoutToken: SendableTimeoutToken
    ) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] chunk, _, isComplete, error in
            guard let self else {
                timeoutToken.cancel()
                conn.cancel()
                return
            }
            if error != nil {
                timeoutToken.cancel()
                conn.cancel()
                return
            }

            let outcome = framer.appendAndEvaluate(chunk ?? Data())
            switch outcome {
            case .complete(let parsed):
                Task {
                    let resp = await self.routeRequest(parsed)
                    let packet = Self.serializeHTTPResponsePacket(resp)
                    conn.send(content: packet, completion: .contentProcessed { _ in
                        timeoutToken.cancel()
                        conn.cancel()
                    })
                }
            case .rejected(let status, let errJson):
                let packet = Self.serializeHTTPResponsePacket(
                    ControlHTTPResponse(statusCode: status, jsonBody: errJson)
                )
                conn.send(content: packet, completion: .contentProcessed { _ in
                    timeoutToken.cancel()
                    conn.cancel()
                })
            case .needMoreBytes:
                if isComplete {
                    timeoutToken.cancel()
                    conn.cancel()
                } else {
                    self.receiveTcpHTTPRequest(on: conn, framer: framer, timeoutToken: timeoutToken)
                }
            }
        }
    }

    public static func tryParseHTTPRequest(from data: Data) -> ControlHTTPRequest? {
        let framer = IncrementalHTTPFramer()
        if case .complete(let req) = framer.appendAndEvaluate(data) {
            return req
        }
        return nil
    }

    public func routeRequest(_ req: ControlHTTPRequest) async -> ControlHTTPResponse {
        if let rejected = gate.authorize(req) {
            return rejected
        }

        if req.method == "GET" && (req.path == "/v1/health" || req.path == "/v1/status") {
            do {
                let statusJson = try await commandHandler("browser.status", "{}")
                let statusDict = (statusJson.data(using: .utf8))
                    .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
                let parsedMilestone = Int(chromiumVersion.split(separator: ".").first ?? "156") ?? 156
                var payload: [String: Any] = [
                    "ok": true,
                    "product": "Arko Native",
                    "transport": "unix_domain_socket",
                    "socketPath": boundSocketPath,
                    "version": appVersion,
                    "pid": Int(ProcessInfo.processInfo.processIdentifier),
                    "chromiumVersion": chromiumVersion,
                    "milestone": parsedMilestone,
                    "status": statusDict
                ]
                for (k, v) in statusDict where payload[k] == nil {
                    payload[k] = v
                }
                return jsonResponse(statusCode: 200, payload: payload)
            } catch {
                return jsonResponse(statusCode: 500, payload: ["ok": false, "error": error.localizedDescription])
            }
        }

        if req.method == "GET" && req.path == "/v1/tools" {
            return ControlHTTPResponse(statusCode: 200, jsonBody: Self.preencodedToolsEndpointJSON)
        }

        if req.method == "POST" && req.path == "/v1/call" {
            guard let bodyData = req.body.data(using: .utf8),
                  let json = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
                  let name = json["name"] as? String
            else {
                return jsonResponse(statusCode: 400, payload: ["ok": false, "error": "Missing tool name"])
            }
            let argsObj = (json["arguments"] as? [String: Any]) ?? [:]
            let argsData = (try? JSONSerialization.data(withJSONObject: argsObj)) ?? Data("{}".utf8)
            let argsJson = String(data: argsData, encoding: .utf8) ?? "{}"
            do {
                let resultJson = try await commandHandler(name, argsJson)
                let resultObj = (resultJson.data(using: .utf8)).flatMap { try? JSONSerialization.jsonObject(with: $0) } ?? [:]
                var envelope: [String: Any] = ["ok": true, "result": resultObj]
                if let dict = resultObj as? [String: Any] {
                    for (k, v) in dict {
                        envelope[k] = v
                    }
                }
                return jsonResponse(statusCode: 200, payload: envelope)
            } catch {
                return jsonResponse(statusCode: 500, payload: ["ok": false, "error": error.localizedDescription])
            }
        }

        if req.method == "POST" && req.path == "/v1/mcp" {
            guard let bodyData = req.body.data(using: .utf8),
                  let rpc = try? JSONSerialization.jsonObject(with: bodyData) as? [String: Any],
                  let method = rpc["method"] as? String
            else {
                return jsonResponse(statusCode: 400, payload: ["jsonrpc": "2.0", "error": ["code": -32600, "message": "Invalid Request"]])
            }
            let reqId = rpc["id"] ?? NSNull()
            if method == "initialize" {
                return jsonResponse(statusCode: 200, payload: [
                    "jsonrpc": "2.0",
                    "id": reqId,
                    "result": [
                        "protocolVersion": "2024-11-05",
                        "serverInfo": ["name": "arko-native-mcp", "version": appVersion],
                        "capabilities": ["tools": [:]]
                    ]
                ])
            }
            if method == "tools/list" {
                return jsonResponse(statusCode: 200, payload: [
                    "jsonrpc": "2.0",
                    "id": reqId,
                    "result": ["tools": Self.toolDefinitions]
                ])
            }
            if method == "tools/call",
               let params = rpc["params"] as? [String: Any],
               let name = params["name"] as? String {
                let argsObj = (params["arguments"] as? [String: Any]) ?? [:]
                let argsData = (try? JSONSerialization.data(withJSONObject: argsObj)) ?? Data("{}".utf8)
                let argsJson = String(data: argsData, encoding: .utf8) ?? "{}"
                do {
                    let textStr = try await commandHandler(name, argsJson)
                    return jsonResponse(statusCode: 200, payload: [
                        "jsonrpc": "2.0",
                        "id": reqId,
                        "result": [
                            "content": [["type": "text", "text": textStr]]
                        ]
                    ])
                } catch {
                    return jsonResponse(statusCode: 200, payload: [
                        "jsonrpc": "2.0",
                        "id": reqId,
                        "result": [
                            "isError": true,
                            "content": [["type": "text", "text": error.localizedDescription]]
                        ]
                    ])
                }
            }
            return jsonResponse(statusCode: 200, payload: ["jsonrpc": "2.0", "id": reqId, "result": [:]])
        }

        return ControlHTTPResponse(statusCode: 404, jsonBody: #"{"ok":false,"error":"Not found"}"#)
    }

    private func jsonResponse(statusCode: Int, payload: [String: Any]) -> ControlHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
        return ControlHTTPResponse(statusCode: statusCode, jsonBody: String(data: data, encoding: .utf8) ?? "{}")
    }

    public static func serializeHTTPResponsePacket(_ resp: ControlHTTPResponse) -> Data {
        let statusText: String
        switch resp.statusCode {
        case 200: statusText = "OK"
        case 400: statusText = "Bad Request"
        case 401: statusText = "Unauthorized"
        case 403: statusText = "Forbidden"
        case 404: statusText = "Not Found"
        case 413: statusText = "Payload Too Large"
        case 431: statusText = "Request Header Fields Too Large"
        default: statusText = "Internal Server Error"
        }
        let bodyBytes = Data(resp.jsonBody.utf8)
        let header = [
            "HTTP/1.1 \(resp.statusCode) \(statusText)",
            "Content-Type: application/json; charset=utf-8",
            "Content-Length: \(bodyBytes.count)",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        var packet = Data(header.utf8)
        packet.append(bodyBytes)
        return packet
    }

    private static let preencodedToolsEndpointJSON: String = {
        let data = (try? JSONSerialization.data(withJSONObject: ["ok": true, "tools": buildToolDefinitions()])) ?? Data("{}".utf8)
        return String(data: data, encoding: .utf8) ?? "{}"
    }()

    nonisolated(unsafe) public static let toolDefinitions: [[String: Any]] = buildToolDefinitions()

    private static func buildToolDefinitions() -> [[String: Any]] {
        [
            [
                "name": "list_open_tabs",
                "description": "List all open tabs in the active Arko Space.",
                "inputSchema": ["type": "object", "properties": [:] as [String: Any]]
            ],
            [
                "name": "open_or_navigate_tab",
                "description": "Open a URL or search query in Arko Browser.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "urlOrQuery": ["type": "string"],
                        "target": ["type": "string", "enum": ["new-tab", "current-tab", "split-right", "background-tab"]],
                        "tabId": ["type": "string"]
                    ],
                    "required": ["urlOrQuery"]
                ]
            ],
            [
                "name": "run_shadow_task",
                "description": "Execute a non-intrusive parallel offscreen Shadow Surface task sharing the Space's Profile/Cookies without stealing focus, harvesting AXTree, structured JSON/GraphQL network APIs, and WebMCP tools.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "urls": ["type": "array", "items": ["type": "string"]],
                        "url": ["type": "string"],
                        "extractMode": ["type": "string", "enum": ["full", "ax", "apis", "webmcp", "reader", "links", "tables"]],
                        "promoteToTab": ["type": "boolean"]
                    ]
                ]
            ],
            [
                "name": "capture_network_apis",
                "description": "Read captured structured JSON/GraphQL HTTP API responses from the target tab's CDP network ring-buffer without DOM scraping.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["tabId": ["type": "string"]]
                ]
            ],
            [
                "name": "read_workspace_oplog",
                "description": "Read Event-Sourced Hybrid Logical Clock (HLC) CRDT workspace operations from SQLite WAL.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "sinceSeq": ["type": "number"],
                        "limit": ["type": "number"]
                    ]
                ]
            ],
            [
                "name": "inspect_page_elements",
                "description": "Scan interactive elements [e1]..[e95] via Chromium AXTree.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "tabId": ["type": "string"],
                        "filter": ["type": "string"],
                        "scope": ["type": "string", "enum": ["viewport", "full"]]
                    ]
                ]
            ],
            [
                "name": "interact_with_page",
                "description": "Interact with webpage elements by ref (click, double_click, hover, fill, select, check, press_key, scroll, wait).",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "action": ["type": "string", "enum": ["click", "double_click", "hover", "fill", "select", "check", "press_key", "scroll", "wait"]],
                        "ref": ["type": "string"],
                        "value": ["type": "string"],
                        "pressEnter": ["type": "boolean"],
                        "checked": ["type": "boolean"],
                        "key": ["type": "string"],
                        "scrollDirection": ["type": "string"],
                        "waitMs": ["type": "number"],
                        "tabId": ["type": "string"]
                    ],
                    "required": ["action"]
                ]
            ],
            [
                "name": "read_tab_content",
                "description": "Extract clean Markdown article and headings from a tab.",
                "inputSchema": ["type": "object", "properties": ["tabId": ["type": "string"]]]
            ],
            [
                "name": "extract_page_data",
                "description": "Extract structured links, tables, forms, WebMCP declarative tools, or CSS selector matches.",
                "inputSchema": [
                    "type": "object",
                    "properties": [
                        "mode": ["type": "string", "enum": ["links", "tables", "forms", "webmcp", "selector"]],
                        "selector": ["type": "string"],
                        "filter": ["type": "string"],
                        "tabId": ["type": "string"]
                    ]
                ]
            ],
            [
                "name": "evaluate_page_script",
                "description": "Evaluate a JavaScript expression inside a non-sensitive webpage tab.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["expression": ["type": "string"], "tabId": ["type": "string"]],
                    "required": ["expression"]
                ]
            ],
            [
                "name": "read_browser_console",
                "description": "Read captured uncaught error and rejection logs from the target tab.",
                "inputSchema": ["type": "object", "properties": ["tabId": ["type": "string"]]]
            ],
            [
                "name": "capture_page_screenshot",
                "description": "Capture live viewport PNG screenshot of the target tab.",
                "inputSchema": ["type": "object", "properties": ["tabId": ["type": "string"]]]
            ],
            [
                "name": "manage_tabs",
                "description": "Manage tabs (switch, close, close_others, clear_unpinned, reopen_closed, duplicate, pin, unpin, favorite, mute, hibernate, organize_ai).",
                "inputSchema": [
                    "type": "object",
                    "properties": ["action": ["type": "string"], "tabId": ["type": "string"], "matchQuery": ["type": "string"]],
                    "required": ["action"]
                ]
            ],
            [
                "name": "manage_spaces",
                "description": "List or switch Arc Spaces.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["action": ["type": "string", "enum": ["list", "switch"]], "space": ["type": "string"]]
                ]
            ],
            [
                "name": "control_browser_view",
                "description": "Control browser navigation, Split View, Zoom, and Find-in-Page.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["action": ["type": "string"], "tabId": ["type": "string"], "findText": ["type": "string"]],
                    "required": ["action"]
                ]
            ],
            [
                "name": "read_connected_tool",
                "description": "Read context from a connected workspace app (github, linear, notion, gmail...).",
                "inputSchema": [
                    "type": "object",
                    "properties": ["toolId": ["type": "string"], "query": ["type": "string"]],
                    "required": ["toolId"]
                ]
            ],
            [
                "name": "search_browsing_history",
                "description": "Search local browsing history via SQLite FTS5 BM25.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["query": ["type": "string"]],
                    "required": ["query"]
                ]
            ],
            [
                "name": "manage_bookmarks",
                "description": "List, add, or remove bookmarks.",
                "inputSchema": [
                    "type": "object",
                    "properties": ["action": ["type": "string", "enum": ["list", "add", "remove"]], "url": ["type": "string"], "title": ["type": "string"], "query": ["type": "string"]]
                ]
            ],
            [
                "name": "get_agent_permission_policy",
                "description": "Read the external-agent permission policy (ask | readOnly | allowAll), scoped always-allow grants, and any approval requests currently waiting for the user.",
                "inputSchema": ["type": "object", "properties": [:] as [String: Any]]
            ],
            [
                "name": "read_agent_audit_log",
                "description": "Read the audit trail of external-agent actions and how each was resolved (allow, approved, denied, timeout, blocked).",
                "inputSchema": [
                    "type": "object",
                    "properties": ["limit": ["type": "number"]]
                ]
            ]
        ]
    }
}
