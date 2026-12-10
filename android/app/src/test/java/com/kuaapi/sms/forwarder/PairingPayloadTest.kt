package com.kuaapi.sms.forwarder

import org.junit.Assert.*
import org.junit.Test
import org.junit.runner.RunWith
import org.robolectric.RobolectricTestRunner
import org.robolectric.annotation.Config
import java.util.Base64

@RunWith(RobolectricTestRunner::class)
@Config(sdk = [35])
class PairingPayloadTest {
    private val code = "ABCDEFGHIJKLMNOP"
    private fun v2(json: String) = "private-sms:pair:v2:" + Base64.getUrlEncoder().withoutPadding().encodeToString(json.toByteArray(Charsets.UTF_8))
    private fun payload(endpoint: String, value: String = code) = v2("""{"endpoint":"$endpoint","code":"$value"}""")

    @Test fun acceptsLegacyCodesWithoutInventingAnEndpoint() {
        assertEquals(PairingPayload.Decoded(code), PairingPayload.parse("private-sms:pair:v1:ABCD-EFGH-IJKL-MNOP"))
        assertNull(PairingPayload.parse("https://evil.example/pair?token=$code"))
        assertNull(PairingPayload.parse("private-sms:pair:v3:$code"))
        assertNull(PairingPayload.parse("private-sms:pair:v1:$code&server=evil"))
        assertNull(PairingPayload.parse("private-sms:pair:v1:short"))
    }
    @Test fun v2NormalizesHttpsOriginAndCode() {
        assertEquals(PairingPayload.Decoded(code, "https://sms.example.com"), PairingPayload.parse(payload("https://SMS.Example.com:443/", "ABCD-EFGH-IJKL-MNOP")))
        assertEquals("https://sms.example.com:9443", PairingPayload.parse(payload("https://sms.example.com:9443"))?.endpoint)
        assertEquals("https://[::1]:9443", PairingPayload.parse(payload("https://[::1]:9443"))?.endpoint)
    }
    @Test fun v2RejectsUnsafeOrigins() {
        for (endpoint in listOf("http://sms.example.com", "http://127.0.0.1:8080", "https://user:secret@sms.example.com", "https://sms.example.com/path", "https://sms.example.com/?x=1", "https://sms.example.com/#a", "https://sms.example.com:0", "https://sms.example.com:65536", "javascript:alert(1)", "https://", " https://sms.example.com", "https://sms.example.com ", "HTTPS://sms.example.com", "https://sms.example.com:", "https://sms.example.com:/", "https://sms.example.com/%2f", "https://%65xample.com", "https://[fe80::1%25en0]")) {
            assertNull(endpoint, PairingPayload.parse(payload(endpoint)))
        }
    }
    @Test fun v2RejectsUnknownDuplicateOrNonStringFields() {
        for (json in listOf(
            """{"endpoint":"https://sms.example.com","code":"$code","read_token":"secret"}""",
            """{"endpoint":"https://sms.example.com","endpoint":"https://other.example.com","code":"$code"}""",
            """{"endpoint":"https://sms.example.com","code":"$code","code":"$code"}""",
            """{"code":"$code"}""", """{"endpoint":"https://sms.example.com"}""",
            """{"endpoint":null,"code":"$code"}""", """{"endpoint":123,"code":"$code"}""",
            """{"endpoint":"https://sms.example.com","code":["$code"]}""",
            """{'endpoint':'https://sms.example.com','code':'$code'}""",
            """{endpoint:"https://sms.example.com",code:"$code"}""",
            """{"endpoint":"https://sms.example.com","code":"$code"} {}"""
        )) assertNull(json, PairingPayload.parse(v2(json)))
    }
    @Test fun rejectsOversizedMalformedOrNonCanonicalEncoding() {
        val valid = payload("https://sms.example.com")
        assertNull(PairingPayload.parse(valid + "="))
        assertNull(PairingPayload.parse(valid + "\n"))
        assertNull(PairingPayload.parse("private-sms:pair:v2:"))
        assertNull(PairingPayload.parse("private-sms:pair:v2:!"))
        assertNull(PairingPayload.parse("private-sms:pair:v2:gA")) // invalid UTF-8
        assertNull(PairingPayload.parse("private-sms:pair:v1:" + "A".repeat(10000)))
        assertNull(PairingPayload.parse(v2(" ".repeat(1025))))
        assertNull(PairingPayload.parse(payload("https://" + "a".repeat(510) + ".example.com")))
        assertNull(PairingPayload.parse(payload("https://sms.example.com", "a".repeat(64))))
        assertNull(PairingPayload.parse(payload("https://sms.example.com", " ".repeat(65) + code)))
    }
}
