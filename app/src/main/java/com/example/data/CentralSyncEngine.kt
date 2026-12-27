package com.example.data

import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import com.example.BuildConfig
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import org.json.JSONArray
import org.json.JSONObject
import java.net.URI
import java.util.UUID
import java.util.concurrent.TimeUnit

/**
 * Honest synchronization state between this Android Admin APK and a centralized
 * backend API (e.g., Vercel Functions + Supabase PostgreSQL/Realtime).
 *
 * NEVER reports SYNCED unless a real HTTPS health/sync request succeeded.
 */
enum class SyncStatus(val displayLabel: String) {
    NOT_CONFIGURED("Local Mode · No Production API"),
    OFFLINE("Offline · Stale Data"),
    CONNECTING("Connecting to Backend…"),
    SYNCED("Connected · Live Backend"),
    STALE("Sync Stale · Reconnect Needed"),
    ERROR("Backend Unreachable · Local Only"),
}

data class BackendHealthReport(
    val ok: Boolean,
    val httpCode: Int,
    val apiStatus: String,
    val dbStatus: String,
    val authStatus: String,
    val message: String,
)

data class RemoteOrderDto(
    val id: String,
    val tokenCode: String,
    val customerName: String,
    val customerType: String,
    val mobileNumber: String,
    val email: String,
    val enrollmentNo: String,
    val course: String,
    val semester: String,
    val department: String,
    val slotId: String,
    val slotLabel: String,
    val itemsSummary: String,
    val itemCount: Int,
    val totalPaise: Long,
    val totalInr: Long,
    val orderStatus: String,
    val paymentState: String,
    val merchantConfirmed: Boolean,
    val utrReference: String,
    val evidenceState: String,
    val consistencyScore: Int,
    val createdAtIso: String,
)

data class CentralSyncState(
    val status: SyncStatus = SyncStatus.NOT_CONFIGURED,
    val apiBaseUrl: String = "",
    val publicWebsiteUrl: String = "",
    val isNetworkConnected: Boolean = false,
    val lastSyncedAtMs: Long = 0L,
    val apiStatus: String = "not_configured",
    val dbStatus: String = "not_configured",
    val authStatus: String = "not_configured",
    val pendingOpsCount: Int = 0,
    val lastSyncError: String = "",
    val detailMessage: String = "Set CANTEEN_API_BASE_URL to connect this APK to the centralized PostgreSQL backend.",
) {
    val isStale: Boolean
        get() = status == SyncStatus.OFFLINE || status == SyncStatus.STALE || status == SyncStatus.ERROR
}

/**
 * Strict URL validation, idempotency keys, and deterministic SyncStatus resolution.
 * Zero secrets, zero hardcoded localhost defaults.
 */
object CentralSyncConfig {

    private val LOOPBACK_HOSTS = setOf("localhost", "127.0.0.1", "0.0.0.0", "10.0.2.2", "::1")
    const val DEFAULT_STALE_THRESHOLD_MS: Long = 120_000L

    val DEFAULT_API_BASE_URL: String
        get() = runCatching { BuildConfig.CANTEEN_API_BASE_URL }.getOrNull()
            ?.takeIf { it.isNotBlank() } ?: "https://dscybercanteen.vercel.app"

    val DEFAULT_PUBLIC_WEBSITE_URL: String
        get() = runCatching { BuildConfig.CANTEEN_PUBLIC_WEBSITE_URL }.getOrNull()
            ?.takeIf { it.isNotBlank() } ?: "https://dscybercanteen.vercel.app"

    val DEFAULT_STAFF_SYNC_KEY: String
        get() = runCatching { BuildConfig.CANTEEN_STAFF_SYNC_KEY }.getOrNull()?.trim().orEmpty()

    fun validateProductionApiUrl(rawUrl: String, allowDevLoopback: Boolean = false): Result<String> {
        val trimmed = rawUrl.trim().trimEnd('/')
        if (trimmed.isEmpty()) {
            return Result.failure(IllegalArgumentException("API base URL is empty."))
        }
        val uri = try {
            URI(trimmed)
        } catch (_: Exception) {
            return Result.failure(IllegalArgumentException("Invalid API URL format."))
        }
        val scheme = uri.scheme?.lowercase() ?: ""
        val host = uri.host?.lowercase() ?: ""
        if (host.isEmpty()) {
            return Result.failure(IllegalArgumentException("API URL must include a valid host."))
        }
        val isLoopback = host in LOOPBACK_HOSTS
        if (isLoopback && !allowDevLoopback) {
            return Result.failure(
                IllegalArgumentException("Production APK must connect to a deployed HTTPS API, not localhost.")
            )
        }
        if (scheme != "https" && !(allowDevLoopback && isLoopback && scheme == "http")) {
            return Result.failure(
                IllegalArgumentException("Production backend URL must use HTTPS.")
            )
        }
        return Result.success(trimmed)
    }

    fun validatePublicWebsiteUrl(rawUrl: String): Result<String> {
        val trimmed = rawUrl.trim().trimEnd('/')
        if (trimmed.isEmpty()) {
            return Result.failure(IllegalArgumentException("Website URL is empty."))
        }
        return validateProductionApiUrl(trimmed, allowDevLoopback = false)
    }

    fun generateIdempotencyKey(action: String): String {
        val safeAction = action.trim().lowercase().replace(Regex("[^a-z0-9_-]"), "_").take(24)
        return "${safeAction}_${UUID.randomUUID().toString().replace("-", "")}"
    }

    fun resolveStatus(
        apiBaseUrl: String,
        isNetworkConnected: Boolean,
        lastSyncedAtMs: Long,
        nowMs: Long,
        staleThresholdMs: Long = DEFAULT_STALE_THRESHOLD_MS,
    ): SyncStatus {
        if (apiBaseUrl.isBlank()) return SyncStatus.NOT_CONFIGURED
        if (!isNetworkConnected) return SyncStatus.OFFLINE
        if (lastSyncedAtMs <= 0L) return SyncStatus.STALE
        return if ((nowMs - lastSyncedAtMs) > staleThresholdMs) SyncStatus.STALE else SyncStatus.SYNCED
    }
}

class CentralSyncClient {
    private val httpClient = OkHttpClient.Builder()
        .connectTimeout(6, TimeUnit.SECONDS)
        .readTimeout(8, TimeUnit.SECONDS)
        .build()

    /**
     * Performs a real HTTPS GET against `<baseUrl>/api/health`.
     * Never fabricates a successful response when unreachable.
     */
    suspend fun checkHealth(apiBaseUrl: String): Result<String> =
        checkHealthDetails(apiBaseUrl).mapCatching { report ->
            if (report.ok) report.message else throw IllegalStateException(report.message)
        }

    /**
     * Performs a real HTTPS GET against `<baseUrl>/api/health` and parses API,
     * database, and auth readiness fields truthfully (handles HTTP 503 payloads).
     */
    suspend fun checkHealthDetails(apiBaseUrl: String): Result<BackendHealthReport> = withContext(Dispatchers.IO) {
        val validated = CentralSyncConfig.validateProductionApiUrl(apiBaseUrl)
            .getOrElse { return@withContext Result.failure(it) }
        val req = Request.Builder()
            .url("$validated/api/health")
            .header("X-Idempotency-Key", CentralSyncConfig.generateIdempotencyKey("health"))
            .header("Accept", "application/json")
            .get()
            .build()
        try {
            httpClient.newCall(req).execute().use { resp ->
                val rawBody = resp.body?.string().orEmpty()
                val json = try {
                    if (rawBody.isNotBlank()) JSONObject(rawBody) else null
                } catch (_: Exception) {
                    null
                }
                val dbConnected = json?.optBoolean("dbConnected", resp.isSuccessful) ?: resp.isSuccessful
                val apiStatus = json?.optString("apiStatus")?.ifBlank { null }
                    ?: if (resp.code in 200..599) "online" else "unknown"
                val dbStatus = json?.optString("dbStatus")?.ifBlank { null }
                    ?: if (resp.isSuccessful && dbConnected) "connected" else "unreachable"
                val authStatus = json?.optString("authStatus")?.ifBlank { null } ?: "not_configured"
                val message = json?.optString("message")?.ifBlank { null }
                    ?: if (resp.isSuccessful) "Backend healthy (HTTP ${resp.code})" else "Backend returned HTTP ${resp.code}."

                Result.success(
                    BackendHealthReport(
                        ok = resp.isSuccessful && dbConnected,
                        httpCode = resp.code,
                        apiStatus = apiStatus,
                        dbStatus = dbStatus,
                        authStatus = authStatus,
                        message = message,
                    )
                )
            }
        } catch (e: Exception) {
            Result.failure(IllegalStateException("Could not reach backend: ${e.javaClass.simpleName}."))
        }
    }

    suspend fun fetchOrders(
        apiBaseUrl: String,
        staffSyncKey: String = CentralSyncConfig.DEFAULT_STAFF_SYNC_KEY,
    ): Result<List<RemoteOrderDto>> = withContext(Dispatchers.IO) {
        val validated = CentralSyncConfig.validateProductionApiUrl(apiBaseUrl)
            .getOrElse { return@withContext Result.failure(it) }
        if (staffSyncKey.isBlank()) {
            return@withContext Result.failure(IllegalStateException("Staff sync key is not configured."))
        }
        val req = Request.Builder()
            .url("$validated/api/orders?limit=100")
            .header("X-Staff-Sync-Key", staffSyncKey)
            .header("Accept", "application/json")
            .get()
            .build()
        try {
            httpClient.newCall(req).execute().use { resp ->
                val rawBody = resp.body?.string().orEmpty()
                val json = if (rawBody.isNotBlank()) JSONObject(rawBody) else JSONObject()
                if (!resp.isSuccessful) {
                    val errMsg = json.optString("error").ifBlank { "Order sync failed (HTTP ${resp.code})." }
                    return@withContext Result.failure(IllegalStateException(errMsg))
                }
                val arr: JSONArray = json.optJSONArray("orders") ?: JSONArray()
                val list = buildList {
                    for (i in 0 until arr.length()) {
                        val obj = arr.optJSONObject(i) ?: continue
                        add(
                            RemoteOrderDto(
                                id = obj.optString("id"),
                                tokenCode = obj.optString("tokenCode"),
                                customerName = obj.optString("customerName", "Website Guest"),
                                customerType = obj.optString("customerType", "STUDENT"),
                                mobileNumber = obj.optString("mobileNumber"),
                                email = obj.optString("email"),
                                enrollmentNo = obj.optString("enrollmentNo"),
                                course = obj.optString("course"),
                                semester = obj.optString("semester"),
                                department = obj.optString("department", "General"),
                                slotId = obj.optString("slotId"),
                                slotLabel = obj.optString("slotLabel"),
                                itemsSummary = obj.optString("itemsSummary", "Canteen Order"),
                                itemCount = obj.optInt("itemCount", 1).coerceAtLeast(1),
                                totalPaise = obj.optLong("totalPaise", 0L),
                                totalInr = obj.optLong("totalInr", 0L),
                                orderStatus = obj.optString("orderStatus", "PAYMENT_PENDING"),
                                paymentState = obj.optString("paymentState", "UNVERIFIED"),
                                merchantConfirmed = obj.optBoolean("merchantConfirmed", false),
                                utrReference = obj.optString("utrReference"),
                                evidenceState = obj.optString("evidenceState", "NOT_SUBMITTED"),
                                consistencyScore = obj.optInt("consistencyScore", 0),
                                createdAtIso = obj.optString("createdAt"),
                            )
                        )
                    }
                }
                Result.success(list)
            }
        } catch (e: Exception) {
            Result.failure(IllegalStateException("Could not sync orders: ${e.javaClass.simpleName}."))
        }
    }

    suspend fun updateRemoteOrder(
        apiBaseUrl: String,
        staffSyncKey: String = CentralSyncConfig.DEFAULT_STAFF_SYNC_KEY,
        orderId: String,
        tokenCode: String,
        orderStatus: String? = null,
        paymentState: String? = null,
        merchantConfirmed: Boolean? = null,
        actor: String = "android_staff_app",
    ): Result<Unit> = withContext(Dispatchers.IO) {
        val validated = CentralSyncConfig.validateProductionApiUrl(apiBaseUrl)
            .getOrElse { return@withContext Result.failure(it) }
        if (staffSyncKey.isBlank()) {
            return@withContext Result.failure(IllegalStateException("Staff sync key is not configured."))
        }
        val payload = JSONObject().apply {
            if (orderId.isNotBlank()) put("orderId", orderId)
            if (tokenCode.isNotBlank()) put("tokenCode", tokenCode)
            if (!orderStatus.isNullOrBlank()) put("orderStatus", orderStatus)
            if (!paymentState.isNullOrBlank()) put("paymentState", paymentState)
            if (merchantConfirmed != null) put("merchantConfirmed", merchantConfirmed)
            put("actor", actor)
        }
        val mediaType = "application/json; charset=utf-8".toMediaType()
        val req = Request.Builder()
            .url("$validated/api/orders")
            .header("X-Staff-Sync-Key", staffSyncKey)
            .header("Accept", "application/json")
            .patch(payload.toString().toRequestBody(mediaType))
            .build()
        try {
            httpClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) {
                    val rawBody = resp.body?.string().orEmpty()
                    val msg = runCatching { JSONObject(rawBody).optString("error") }.getOrNull()
                        ?.ifBlank { null } ?: "Remote update failed (HTTP ${resp.code})."
                    return@withContext Result.failure(IllegalStateException(msg))
                }
                Result.success(Unit)
            }
        } catch (e: Exception) {
            Result.failure(IllegalStateException("Could not push order update: ${e.javaClass.simpleName}."))
        }
    }

    suspend fun upsertRemoteMenuItem(
        apiBaseUrl: String,
        staffSyncKey: String = CentralSyncConfig.DEFAULT_STAFF_SYNC_KEY,
        dishId: String,
        name: String? = null,
        category: String? = null,
        description: String? = null,
        priceInr: Int? = null,
        prepMinutes: Int? = null,
        jainAvailable: Boolean? = null,
        bestseller: Boolean? = null,
        available: Boolean? = null,
        isNew: Boolean = false,
    ): Result<Unit> = withContext(Dispatchers.IO) {
        val validated = CentralSyncConfig.validateProductionApiUrl(apiBaseUrl)
            .getOrElse { return@withContext Result.failure(it) }
        if (staffSyncKey.isBlank()) {
            return@withContext Result.failure(IllegalStateException("Staff sync key is not configured."))
        }
        val payload = JSONObject().apply {
            put("dishId", dishId)
            put("sku", dishId)
            if (!name.isNullOrBlank()) put("name", name)
            if (!category.isNullOrBlank()) put("category", category)
            if (description != null) put("description", description)
            if (priceInr != null && priceInr > 0) put("pricePaise", priceInr * 100)
            if (prepMinutes != null && prepMinutes > 0) put("prepMinutes", prepMinutes)
            if (jainAvailable != null) put("jainAvailable", jainAvailable)
            if (bestseller != null) put("bestseller", bestseller)
            if (available != null) put("available", available)
        }
        val mediaType = "application/json; charset=utf-8".toMediaType()
        val builder = Request.Builder()
            .url("$validated/api/menu")
            .header("X-Staff-Sync-Key", staffSyncKey)
            .header("Accept", "application/json")
        val req = if (isNew) {
            builder.post(payload.toString().toRequestBody(mediaType)).build()
        } else {
            builder.patch(payload.toString().toRequestBody(mediaType)).build()
        }
        try {
            httpClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) {
                    val rawBody = resp.body?.string().orEmpty()
                    val msg = runCatching { JSONObject(rawBody).optString("error") }.getOrNull()
                        ?.ifBlank { null } ?: "Menu sync failed (HTTP ${resp.code})."
                    return@withContext Result.failure(IllegalStateException(msg))
                }
                Result.success(Unit)
            }
        } catch (e: Exception) {
            Result.failure(IllegalStateException("Could not push menu update: ${e.javaClass.simpleName}."))
        }
    }

    suspend fun deleteRemoteMenuItem(
        apiBaseUrl: String,
        staffSyncKey: String = CentralSyncConfig.DEFAULT_STAFF_SYNC_KEY,
        dishId: String,
    ): Result<Unit> = withContext(Dispatchers.IO) {
        val validated = CentralSyncConfig.validateProductionApiUrl(apiBaseUrl)
            .getOrElse { return@withContext Result.failure(it) }
        if (staffSyncKey.isBlank()) {
            return@withContext Result.failure(IllegalStateException("Staff sync key is not configured."))
        }
        val req = Request.Builder()
            .url("$validated/api/menu?dishId=${java.net.URLEncoder.encode(dishId, "UTF-8")}")
            .header("X-Staff-Sync-Key", staffSyncKey)
            .header("Accept", "application/json")
            .delete()
            .build()
        try {
            httpClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) {
                    val rawBody = resp.body?.string().orEmpty()
                    val msg = runCatching { JSONObject(rawBody).optString("error") }.getOrNull()
                        ?.ifBlank { null } ?: "Menu delete failed (HTTP ${resp.code})."
                    return@withContext Result.failure(IllegalStateException(msg))
                }
                Result.success(Unit)
            }
        } catch (e: Exception) {
            Result.failure(IllegalStateException("Could not delete remote dish: ${e.javaClass.simpleName}."))
        }
    }

    suspend fun updateRemoteSlotStatus(
        apiBaseUrl: String,
        staffSyncKey: String = CentralSyncConfig.DEFAULT_STAFF_SYNC_KEY,
        slotId: String,
        slotStatus: String,
    ): Result<Unit> = withContext(Dispatchers.IO) {
        val validated = CentralSyncConfig.validateProductionApiUrl(apiBaseUrl)
            .getOrElse { return@withContext Result.failure(it) }
        if (staffSyncKey.isBlank()) {
            return@withContext Result.failure(IllegalStateException("Staff sync key is not configured."))
        }
        val payload = JSONObject().apply {
            put("slotId", slotId)
            put("slotStatus", slotStatus)
        }
        val mediaType = "application/json; charset=utf-8".toMediaType()
        val req = Request.Builder()
            .url("$validated/api/menu")
            .header("X-Staff-Sync-Key", staffSyncKey)
            .header("Accept", "application/json")
            .patch(payload.toString().toRequestBody(mediaType))
            .build()
        try {
            httpClient.newCall(req).execute().use { resp ->
                if (!resp.isSuccessful) {
                    val rawBody = resp.body?.string().orEmpty()
                    val msg = runCatching { JSONObject(rawBody).optString("error") }.getOrNull()
                        ?.ifBlank { null } ?: "Slot sync failed (HTTP ${resp.code})."
                    return@withContext Result.failure(IllegalStateException(msg))
                }
                Result.success(Unit)
            }
        } catch (e: Exception) {
            Result.failure(IllegalStateException("Could not push slot update: ${e.javaClass.simpleName}."))
        }
    }

    /**
     * Observes real Android network availability via ConnectivityManager.
     * Returns an unregister callback to be called when leaving scope.
     */
    fun observeNetworkConnectivity(context: Context, onChanged: (Boolean) -> Unit): () -> Unit {
        val cm = context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager
            ?: run {
                onChanged(false)
                return {}
            }

        fun checkNow(): Boolean {
            val active = cm.activeNetwork ?: return false
            val caps = cm.getNetworkCapabilities(active) ?: return false
            return caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
        }

        onChanged(checkNow())

        val callback = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                onChanged(checkNow())
            }

            override fun onLost(network: Network) {
                onChanged(checkNow())
            }

            override fun onCapabilitiesChanged(network: Network, networkCapabilities: NetworkCapabilities) {
                onChanged(
                    networkCapabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) &&
                        networkCapabilities.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED)
                )
            }
        }

        return try {
            cm.registerDefaultNetworkCallback(callback)
            val unregister: () -> Unit = {
                try {
                    cm.unregisterNetworkCallback(callback)
                } catch (_: Exception) {
                }
            }
            unregister
        } catch (_: Exception) {
            {}
        }
    }
}
