import Foundation

public struct ControlHTTPRequest: Sendable, Equatable {
    public let method: String
    public let path: String
    public let headers: [String: String]
    public let body: String

    public init(method: String, path: String, headers: [String: String], body: String = "") {
        self.method = method.uppercased()
        self.path = path
        var lowerHeaders: [String: String] = [:]
        for (k, v) in headers {
            lowerHeaders[k.lowercased()] = v
        }
        self.headers = lowerHeaders
        self.body = body
    }
}

public struct ControlHTTPResponse: Sendable, Equatable {
    public let statusCode: Int
    public let jsonBody: String
}

/// Security-hardened request router for Arko's 127.0.0.1 external CLI/MCP control bridge.
/// Enforces constant-time Bearer token verification and blocks browser cross-site Origin requests.
public struct ArkoControlSecurityGate: Sendable {
    public let bearerToken: String

    public init(bearerToken: String) {
        self.bearerToken = bearerToken
    }

    public static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let aBytes = Array(a.utf8)
        let bBytes = Array(b.utf8)
        guard aBytes.count == bBytes.count else { return false }
        var diff: UInt8 = 0
        for idx in 0..<aBytes.count {
            diff |= aBytes[idx] ^ bBytes[idx]
        }
        return diff == 0
    }

    public func authorize(_ req: ControlHTTPRequest) -> ControlHTTPResponse? {
        // Hard block cross-origin browser fetch/XHR attempts against localhost
        if let origin = req.headers["origin"], !origin.trimmingCharacters(in: .whitespaces).isEmpty {
            return ControlHTTPResponse(
                statusCode: 403,
                jsonBody: #"{"ok":false,"error":"Cross-origin browser requests are forbidden"}"#
            )
        }

        let authHeader = req.headers["authorization"] ?? ""
        let expected = "Bearer \(bearerToken)"
        guard Self.constantTimeEquals(authHeader, expected) else {
            return ControlHTTPResponse(
                statusCode: 401,
                jsonBody: #"{"ok":false,"error":"Unauthorized: missing or invalid Bearer token"}"#
            )
        }

        return nil
    }

    public func handleHealthRequest(
        _ req: ControlHTTPRequest,
        chromiumVersion: String,
        milestone: Int,
        activeTabCount: Int
    ) -> ControlHTTPResponse {
        if let rejection = authorize(req) {
            return rejection
        }
        guard req.method == "GET" && req.path == "/v1/health" else {
            return ControlHTTPResponse(statusCode: 404, jsonBody: #"{"ok":false,"error":"Not found"}"#)
        }
        let body = """
        {"ok":true,"product":"Arko Native","chromiumVersion":"\(chromiumVersion)","milestone":\(milestone),"activeTabs":\(activeTabCount)}
        """
        return ControlHTTPResponse(statusCode: 200, jsonBody: body)
    }
}
