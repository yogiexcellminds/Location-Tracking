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
        )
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
        val token = accessToken ?: refresh()
        return try {
            send(method, path, body, token, idempotencyKey)
        } catch (e: ApiException) {
            if (e.status != 401) throw e
            send(method, path, body, refresh(), idempotencyKey)
        }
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
            if (body != null) {
                val bytes = body.toString().toByteArray()
                connection.doOutput = true
                connection.setRequestProperty("Content-Type", "application/json")
                connection.outputStream.use { it.write(bytes) }
            }
            val status = connection.responseCode
            val stream = if (status < 400) connection.inputStream else connection.errorStream
            val text = stream?.bufferedReader()?.use { it.readText() }.orEmpty()
            if (status == 204) return JSONObject()
            val json = try {
                JSONObject(text)
            } catch (_: JSONException) {
                throw ApiException(status, null, "Unexpected reply from the server ($status)")
            }
            if (status in 200..299) return json
            val error = json.optJSONObject("error")
            throw ApiException(
                status,
                error?.optString("code"),
                error?.optString("message") ?: "Server error ($status)",
            )
        } finally {
            connection.disconnect()
        }
    }
}
