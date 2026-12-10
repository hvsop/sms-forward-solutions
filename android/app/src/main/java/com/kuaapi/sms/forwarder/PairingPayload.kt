package com.kuaapi.sms.forwarder

import android.util.JsonReader
import android.util.JsonToken
import java.io.StringReader
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.util.Base64

/** Pairing QR codes only carry a short-lived code and, in v2, a service origin. */
object PairingPayload {
    data class Decoded(val code: String, val endpoint: String? = null)

    fun parse(raw: String): Decoded? = runCatching {
        require(raw.length <= 2048)
        when {
            raw.startsWith("private-sms:pair:v1:") -> {
                require(raw.length <= 80)
                Decoded(normalizedCode(raw.removePrefix("private-sms:pair:v1:")))
            }
            raw.startsWith("private-sms:pair:v2:") -> parseV2(raw.removePrefix("private-sms:pair:v2:"))
            else -> null
        }
    }.getOrNull()

    private fun normalizedCode(raw: String): String {
        require(raw.length <= 64)
        return MessageIdentity.normalizeCode(raw).also { require(MessageIdentity.validCode(it)) }
    }

    private fun parseV2(encoded: String): Decoded {
        require(encoded.isNotEmpty() && encoded.matches(Regex("[A-Za-z0-9_-]+")))
        val bytes = Base64.getUrlDecoder().decode(encoded)
        require(bytes.size <= 1024)
        require(Base64.getUrlEncoder().withoutPadding().encodeToString(bytes) == encoded)
        val json = Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT).onUnmappableCharacter(CodingErrorAction.REPORT)
            .decode(ByteBuffer.wrap(bytes)).toString()
        val fields = mutableMapOf<String, String>()
        JsonReader(StringReader(json)).use { reader ->
            reader.isLenient = false
            reader.beginObject()
            while (reader.hasNext()) {
                val key = reader.nextName()
                require(key in setOf("endpoint", "code") && key !in fields)
                require(reader.peek() == JsonToken.STRING)
                fields[key] = reader.nextString()
            }
            reader.endObject()
            require(reader.peek() == JsonToken.END_DOCUMENT)
        }
        require(fields.keys == setOf("endpoint", "code"))
        val endpoint = fields.getValue("endpoint")
        require(endpoint.length <= 512 && endpoint.startsWith("https://"))
        require(endpoint.all { it.code in 33..126 } && endpoint.none { it in "%\\?#" })
        require(!endpoint.removeSuffix("/").endsWith(":"))
        return Decoded(normalizedCode(fields.getValue("code")), ServerEndpoint.normalize(endpoint))
    }
}
