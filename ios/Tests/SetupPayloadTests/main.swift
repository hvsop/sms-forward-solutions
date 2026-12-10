import Foundation

let token = String(repeating: "a1", count: 32)
func wrapped(_ json: String, prefix: String = SetupPayload.connectionPrefix) -> String {
    prefix + Data(json.utf8).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
}
func reject(_ input: String) {
    do { _ = try SetupPayload.parseConnection(input); fatalError("Accepted malformed connection") }
    catch { }
}
let encoded = try SetupPayload.connection(endpoint: "https://EXAMPLE.com:443/", readToken: token.uppercased())
let info = try SetupPayload.parseConnection(encoded)
precondition(info.endpoint == "https://example.com" && info.readToken == token)
precondition(!encoded.contains(token))
let port = try SetupPayload.parseConnection(SetupPayload.connection(endpoint: "https://sms.example.com:9080", readToken: token))
precondition(port.endpoint == "https://sms.example.com:9080")
let pair = try SetupPayload.pairing(endpoint: "https://sms.example.com", code: "ABCD-EFGH-IJKL-MN23")
let parsedPair = try SetupPayload.parsePairing(pair)
precondition(parsedPair.endpoint == "https://sms.example.com" && parsedPair.code == "ABCDEFGHIJKLMN23")
precondition(!pair.contains("read_token"))
reject(pair)
reject(encoded + "=")
// Reject alternate encodings with nonzero unused base64 bits.
let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
let canonicalShort = wrapped("{}")
let lastIndex = alphabet.firstIndex(of: canonicalShort.last!)!
reject(String(canonicalShort.dropLast()) + String(alphabet[lastIndex + 1]))
reject(encoded + "\n")
reject(encoded.replacingOccurrences(of: ":v1:", with: ":v2:"))
reject("https://example.com/?connection=" + encoded)
reject(String(repeating: "a", count: 2049))
reject(wrapped("{\"endpoint\":\"https://example.com\",\"read_token\":\"bad\"}"))
reject(wrapped("{\"endpoint\":\"https://example.com\",\"read_token\":\"\(token)\",\"code\":\"ABCDEFGHIJKLMN23\"}"))
reject(wrapped("{\"endpoint\":\"https://example.com\",\"endpoint\":\"https://evil.example\",\"read_token\":\"\(token)\"}"))
reject(wrapped("{\"endpoint\":\"https://example.com\",\"read_token\":\"\(token)\",\"read_token\":\"\(token)\"}"))
reject(wrapped("{\"endpoint\":null,\"read_token\":\"\(token)\"}"))
reject(wrapped("{\"endpoint\":\"https://example.com\",\"read_token\":\"\(token)\"}{}"))
reject(wrapped("{\"endp\\u006fint\":\"https://example.com\",\"endpoint\":\"https://evil.example\"}"))
reject(wrapped(String(repeating: " ", count: 1025)))
for endpoint in ["http://example.com", "https://user:pass@example.com", "https://example.com/path", "https://example.com?x=1", "https://example.com#fragment", "https://example.com?", "https://example.com#", "https://example.com\\evil", "https://example.com\n", "https://example.com:", "https://example.com:/", "https://example.com:0", "https://example.com:65536", "https://%65xample.com", "https://例.example", "https://example..com", "https://-bad.example", "https://example.com:443@evil.example", "https://", "https://[::::]"] {
    reject(wrapped("{\"endpoint\":\(String(data: try JSONEncoder().encode(endpoint), encoding: .utf8)!),\"read_token\":\"\(token)\"}"))
}
let escaped = try SetupPayload.parseConnection(wrapped("{ \"endpoint\" : \"https:\\/\\/example.com\", \"read_token\" : \"\(token)\" }"))
precondition(escaped.endpoint == "https://example.com")
let ipv6 = try SetupPayload.normalizeEndpoint("https://[2001:db8::1]:8443/")
precondition(ipv6 == "https://[2001:db8::1]:8443")
let invalidUTF8 = SetupPayload.connectionPrefix + Data([0xff, 0xfe]).base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
reject(invalidUTF8)
let pairData = Data(base64Encoded: String(pair.dropFirst(SetupPayload.pairingPrefix.count)).replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") + String(repeating: "=", count: (4 - pair.dropFirst(SetupPayload.pairingPrefix.count).count % 4) % 4))!
let pairObject = try JSONSerialization.jsonObject(with: pairData) as! [String: String]
precondition(Set(pairObject.keys) == ["endpoint", "code"] && !pairObject.values.contains(token))
print("PASS: connection/pairing round trips, normalized origins, IPv6, type separation, duplicate/extra keys, size/UTF8/base64 validation, endpoint attacks, no read token in pair payload")
