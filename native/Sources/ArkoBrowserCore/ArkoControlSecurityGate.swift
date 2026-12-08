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
    private let expectedAuthUTF8: [UInt8]

    public init(bearerToken: String) {
        self.bearerToken = bearerToken
        self.expectedAuthUTF8 = Array("Bearer \(bearerToken)".utf8)
    }

    public static func constantTimeEquals(_ a: String, _ b: String) -> Bool {
        let aUTF8 = a.utf8
        let bUTF8 = b.utf8
        guard aUTF8.count == bUTF8.count else { return false }
        var diff: UInt8 = 0
        var aIdx = aUTF8.startIndex
        var bIdx = bUTF8.startIndex
        while aIdx < aUTF8.endIndex {
            diff |= aUTF8[aIdx] ^ bUTF8[bIdx]
            aUTF8.formIndex(after: &aIdx)
            bUTF8.formIndex(after: &bIdx)
        }
        return diff == 0
    }

    private func constantTimeMatchesExpectedBearer(_ authHeader: String) -> Bool {
        let utf8 = authHeader.utf8
        guard utf8.count == expectedAuthUTF8.count else { return false }
        var diff: UInt8 = 0
        var i = 0
        for b in utf8 {
            diff |= b ^ expectedAuthUTF8[i]
            i &+= 1
        }
        return diff == 0
    }

    public func authorize(_ req: ControlHTTPRequest) -> ControlHTTPResponse? {
        // Hard block cross-origin browser fetch/XHR attempts against localhost
        if let origin = req.headers["origin"],
           origin.contains(where: { !$0.isWhitespace }) {
            return ControlHTTPResponse(
                statusCode: 403,
                jsonBody: #"{"ok":false,"error":"Cross-origin browser requests are forbidden"}"#
            )
        }

        guard let authHeader = req.headers["authorization"],
              constantTimeMatchesExpectedBearer(authHeader) else {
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
