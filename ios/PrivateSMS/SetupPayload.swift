import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

// Local QR/text data only. Never registered as a URL scheme or opened in a browser.
enum SetupPayload {
    static let connectionPrefix = "private-sms:connect:v1:"
    static let pairingPrefix = "private-sms:pair:v2:"
    static let maximumTextBytes = 2048

    struct ConnectionInfo: Equatable {
        let endpoint: String
        let readToken: String
    }
    struct PairingInfo: Equatable {
        let endpoint: String
        let code: String
    }
    enum Invalid: LocalizedError {
        case connection, pairing, endpoint
        var errorDescription: String? {
            switch self {
            case .connection: return "连接码无效。请使用可信管理员或旧接收端提供的私人连接码；发送端配对码不能用于连接收件箱。"
            case .pairing: return "配对信息无效，请重新生成。"
            case .endpoint: return "服务地址必须是完整的 HTTPS 地址，不能包含路径、账户、查询参数或片段。"
            }
        }
    }

    static func normalizeEndpoint(_ input: String) throws -> String {
        guard !input.isEmpty, input.utf8.count <= 512,
              input.unicodeScalars.allSatisfy({ $0.value > 32 && $0.value < 127 }),
              !input.contains("\\"), !input.contains("%"),
              let parts = URLComponents(string: input), parts.scheme == "https",
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              parts.path.isEmpty || parts.path == "/", let host = parts.host, !host.isEmpty,
              let url = parts.url, url.host != nil else { throw Invalid.endpoint }
        let authority = input.dropFirst("https://".count).split(separator: "/", omittingEmptySubsequences: false).first ?? ""
        guard !authority.hasSuffix(":") else { throw Invalid.endpoint }
        if let port = parts.port, !(1...65535).contains(port) { throw Invalid.endpoint }
        if host.hasPrefix("[") && host.hasSuffix("]") {
            let address = String(host.dropFirst().dropLast())
            var parsed = in6_addr()
            guard address.withCString({ inet_pton(AF_INET6, $0, &parsed) }) == 1 else { throw Invalid.endpoint }
        } else {
            guard host.count <= 253, host.split(separator: ".", omittingEmptySubsequences: false).allSatisfy({ label in
                !label.isEmpty && label.count <= 63 && label.first != "-" && label.last != "-" && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
            }) else { throw Invalid.endpoint }
        }
        var normalized = parts
        normalized.host = host.lowercased()
        normalized.path = ""
        if normalized.port == 443 { normalized.port = nil }
        guard let result = normalized.string else { throw Invalid.endpoint }
        return result
    }

    static func parseConnection(_ text: String) throws -> ConnectionInfo {
        do {
            let object = try decode(text, prefix: connectionPrefix, keys: ["endpoint", "read_token"])
            let endpoint = try normalizeEndpoint(object["endpoint"]!)
            let token = object["read_token"]!
            guard token.range(of: "^[a-fA-F0-9]{64}$", options: .regularExpression) != nil else { throw Invalid.connection }
            return ConnectionInfo(endpoint: endpoint, readToken: token.lowercased())
        } catch { throw Invalid.connection }
    }

    static func connection(endpoint: String, readToken: String) throws -> String {
        let origin = try normalizeEndpoint(endpoint)
        guard readToken.range(of: "^[a-fA-F0-9]{64}$", options: .regularExpression) != nil else { throw Invalid.connection }
        return try encode(["endpoint": origin, "read_token": readToken.lowercased()], prefix: connectionPrefix)
    }

    static func parsePairing(_ text: String) throws -> PairingInfo {
        do {
            let object = try decode(text, prefix: pairingPrefix, keys: ["endpoint", "code"])
            return PairingInfo(endpoint: try normalizeEndpoint(object["endpoint"]!), code: try normalizeCode(object["code"]!))
        } catch { throw Invalid.pairing }
    }

    static func pairing(endpoint: String, code: String) throws -> String {
        try encode(["endpoint": normalizeEndpoint(endpoint), "code": normalizeCode(code)], prefix: pairingPrefix)
    }

    private static func normalizeCode(_ code: String) throws -> String {
        guard code.utf8.count <= 64, code.unicodeScalars.allSatisfy({ $0.value < 128 }) else { throw Invalid.pairing }
        let result = code.replacingOccurrences(of: "-", with: "").replacingOccurrences(of: " ", with: "").uppercased()
        guard result.range(of: "^[A-Z2-7]{16}$", options: .regularExpression) != nil else { throw Invalid.pairing }
        return result
    }

    private static func encode(_ object: [String: String], prefix: String) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])
        guard data.count <= 1024 else { throw Invalid.connection }
        return prefix + base64URL(data)
    }
    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    private static func decode(_ text: String, prefix: String, keys: Set<String>) throws -> [String: String] {
        guard text.utf8.count <= maximumTextBytes, text.hasPrefix(prefix) else { throw Invalid.connection }
        let encoded = String(text.dropFirst(prefix.count))
        guard !encoded.isEmpty, encoded.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 }), encoded.count % 4 != 1 else { throw Invalid.connection }
        let base64 = encoded.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), data.count <= 1024, base64URL(data) == encoded,
              String(data: data, encoding: .utf8) != nil else { throw Invalid.connection }
        // Parse only a flat object of strings; preserve and reject duplicate/unknown keys.
        // JSONDecoder/JSONSerialization alone silently collapse duplicate object keys.
        let bytes = Array(data)
        var offset = 0
        func whitespace() { while offset < bytes.count && [9, 10, 13, 32].contains(bytes[offset]) { offset += 1 } }
        func consume(_ byte: UInt8) throws {
            whitespace(); guard offset < bytes.count, bytes[offset] == byte else { throw Invalid.connection }; offset += 1
        }
        func string() throws -> String {
            whitespace()
            guard offset < bytes.count, bytes[offset] == 34 else { throw Invalid.connection }
            let start = offset; offset += 1
            var escaped = false
            while offset < bytes.count {
                let byte = bytes[offset]; offset += 1
                if escaped { escaped = false; continue }
                if byte == 92 { escaped = true; continue }
                if byte == 34 { return try JSONDecoder().decode(String.self, from: Data(bytes[start..<offset])) }
            }
            throw Invalid.connection
        }
        try consume(123)
        var object: [String: String] = [:]
        for index in 0..<keys.count {
            if index > 0 { try consume(44) }
            let key = try string()
            guard keys.contains(key), object[key] == nil else { throw Invalid.connection }
            try consume(58); object[key] = try string()
        }
        try consume(125); whitespace()
        guard offset == bytes.count, Set(object.keys) == keys else { throw Invalid.connection }
        return object
    }
}
