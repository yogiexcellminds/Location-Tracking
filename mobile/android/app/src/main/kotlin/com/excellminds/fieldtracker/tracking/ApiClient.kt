package com.excellminds.fieldtracker.tracking

import org.json.JSONException
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/** The API answered with an error. [code] is null when the answer did not come from our API. */
class ApiException(val status: Int, val code: String?, message: String) : IOException(message)

/** The engineer has to sign in again before anything more can be uploaded. */
class SignInRequiredException : IOException("Sign in again")

class ApiClient(private val baseUrl: String, private val state: LocalState) {
    @Volatile private var accessToken: String? = null

    fun signIn(username: String, password: String): Account {
        val body = JSONObject().put("username", username).put("password", password)
        val reply = send("POST", "/auth/token", body, null)
        accessToken = reply.getString("access_token")
        return Account(
            username.lowercase(),
            reply.getString("display_name"),
            if (reply.isNull("employee_code")) null else reply.getString("employee_code"),
            reply.getString("refresh_token"),
            role = reply.optString("role").takeIf { it in ROLES },
        )
    }

    /** The next request needs an account again. */
    fun forgetAccess() {
        accessToken = null
    }

    fun signOut(refreshToken: String) {
        send("POST", "/auth/logout", JSONObject().put("refresh_token", refreshToken), null)
        accessToken = null
    }

    /** Sends an authenticated request, renewing the access token once if it has expired. */
    fun call(
        method: String,
        path: String,
        body: JSONObject? = null,
        idempotencyKey: String? = null,
    ): JSONObject {
        return withToken { send(method, path, body, it, idempotencyKey) }
    }

    /** [onProgress] gets how much has gone, from 0 to 1. What it throws ends the upload. */
    fun upload(path: String, jpeg: ByteArray, onProgress: (Double) -> Unit) {
        withToken { exchange("PUT", path, jpeg, "image/jpeg", it, onProgress = onProgress) }
    }

    fun download(path: String): ByteArray = withToken { token ->
        val reply = exchange("GET", path, null, null, token)
        // A Wi-Fi sign-in page is not a photo.
        if (reply.type?.startsWith("image/") != true) throw unexpected(reply.status)
        reply.content
    }

    /** A report as a file. */
    fun export(body: JSONObject): ByteArray = withToken { token ->
        val content = body.toString().toByteArray()
        val reply = exchange("POST", "/exports", content, "application/json", token)
        // Nor is it a report.
        if (reply.type == null || reply.type.startsWith("text/html")) throw unexpected(reply.status)
        reply.content
    }

    private fun <T> withToken(request: (String) -> T): T = try {
        request(accessToken ?: refresh())
    } catch (e: ApiException) {
        if (e.status != 401) throw e
        request(refresh())
    }

    private fun refresh(): String {
        val account = state.account ?: throw SignInRequiredException()
        val body = JSONObject().put("refresh_token", account.refreshToken)
        val reply = try {
            send("POST", "/auth/refresh", body, null)
        } catch (e: ApiException) {
            if (e.code == "INVALID_REFRESH_TOKEN") throw SignInRequiredException()
            throw e
        }
        return reply.getString("access_token").also { accessToken = it }
    }

    private fun send(
        method: String,
        path: String,
        body: JSONObject?,
        token: String?,
        idempotencyKey: String? = null,
    ): JSONObject {
        val reply = exchange(
            method, path, body?.toString()?.toByteArray(), "application/json", token, idempotencyKey,
        )
        if (reply.status == 204) return JSONObject()
        return try {
            JSONObject(String(reply.content))
        } catch (_: JSONException) {
            throw unexpected(reply.status)
        }
    }

    private class Reply(val status: Int, val type: String?, val content: ByteArray)

    private fun unexpected(status: Int) =
        ApiException(status, null, "Unexpected reply from the server ($status)")

    private fun exchange(
        method: String,
        path: String,
        content: ByteArray?,
        type: String?,
        token: String?,
        idempotencyKey: String? = null,
        onProgress: ((Double) -> Unit)? = null,
    ): Reply {
        val connection = URL(baseUrl + path).openConnection() as HttpURLConnection
        try {
            connection.requestMethod = method
            connection.connectTimeout = 15_000
            connection.readTimeout = 30_000
            // A captive portal's redirect must not be mistaken for a successful upload.
            connection.instanceFollowRedirects = false
            connection.setRequestProperty("Accept", "application/json")
            token?.let { connection.setRequestProperty("Authorization", "Bearer $it") }
            idempotencyKey?.let { connection.setRequestProperty("Idempotency-Key", it) }
            if (content != null) {
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", type)
                if (onProgress != null) connection.setFixedLengthStreamingMode(content.size)
                connection.outputStream.use { out ->
                    val step = if (onProgress != null) PIECE_BYTES else maxOf(1, content.size)
                    for (start in content.indices step step) {
                        val end = minOf(start + step, content.size)
                        out.write(content, start, end - start)
                        onProgress?.invoke(end.toDouble() / content.size)
                    }
                }
            }
            val status = connection.responseCode
            val stream = if (status < 400) connection.inputStream else connection.errorStream
            val answer = stream?.use { it.readBytes() } ?: ByteArray(0)
            if (status in 200..299) return Reply(status, connection.contentType, answer)
            val error = try {
                JSONObject(String(answer)).optJSONObject("error")
            } catch (_: JSONException) {
                throw unexpected(status)
            }
            throw ApiException(
                status,
                error?.optString("code"),
                error?.optString("message") ?: "Server error ($status)",
            )
        } finally {
            connection.disconnect()
        }
    }

    private companion object {
        const val PIECE_BYTES = 16 * 1024
        val ROLES = listOf("ADMIN", "MANAGER", "ENGINEER")
    }
}
