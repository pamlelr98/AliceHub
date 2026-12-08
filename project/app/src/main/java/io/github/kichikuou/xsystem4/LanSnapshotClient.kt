package io.github.kichikuou.xsystem4

import org.json.JSONArray
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URI
import java.security.MessageDigest
import java.util.UUID

/** LAN protocol v1. No game directory, lifecycle hook or credentials are owned by this transport. */
internal class LanSnapshotClient(
    origin: String,
    private val token: String,
    private val game: String,
    private val format: String,
    syntheticTest: Boolean = false
) {
    companion object {
        const val LIMIT = 32 * 1024 * 1024
        private val key = Regex("[A-Za-z0-9_-]{1,80}")
        private val hash = Regex("[0-9a-f]{64}")
        fun sha(bytes: ByteArray): String = MessageDigest.getInstance("SHA-256")
            .digest(bytes).joinToString("") { "%02x".format(it.toInt() and 255) }
        private fun uuid(s: String): Boolean = runCatching { UUID.fromString(s).toString() == s }.getOrDefault(false)
        private fun privateIpv4(host: String): Boolean {
            val parts = host.split('.')
            if (parts.size != 4) return false
            val n = parts.map { it.toIntOrNull() ?: return false }
            if (n.any { it !in 0..255 } || parts.zip(n).any { (s,v) -> s != v.toString() }) return false
            return n[0] == 10 || n[0] == 127 || (n[0] == 192 && n[1] == 168) ||
                (n[0] == 172 && n[1] in 16..31)
        }
    }

    data class Snapshot(val id: String, val parents: List<String>, val size: Int, val digest: String)

    private val base: String
    init {
        val uri = URI(origin.trim())
        require(uri.host != null && uri.userInfo == null && uri.query == null && uri.fragment == null &&
            (uri.path == "" || uri.path == "/") && (uri.port == -1 || uri.port in 1..65535)) { "Invalid server address" }
        require(uri.scheme == "https" || (uri.scheme == "http" && BuildConfig.DEBUG && syntheticTest &&
            game == "alicehub-lan-test" && format == "synthetic-v1" && privateIpv4(uri.host))) {
            "HTTPS required outside the private LAN synthetic test channel"
        }
        require(token.isNotBlank() && token.length <= 512 && token.none { it.code < 33 || it.code > 126 }) { "Invalid token" }
        require(key.matches(game) && key.matches(format)) { "Invalid save channel" }
        base = uri.toString().trimEnd('/')
    }

    private fun request(path: String, bytes: ByteArray? = null, cap: Int = LIMIT): ByteArray {
        if (Thread.currentThread().isInterrupted) throw IOException("Cancelled")
        val connection = URI(base + path).toURL().openConnection() as HttpURLConnection
        try {
            connection.instanceFollowRedirects = false
            connection.connectTimeout = 10000
            connection.readTimeout = 15000
            connection.useCaches = false
            connection.requestMethod = if (bytes == null) "GET" else "PUT"
            connection.setRequestProperty("Authorization", "Bearer " + token)
            if (bytes != null) {
                require(bytes.isNotEmpty() && bytes.size <= LIMIT)
                connection.doOutput = true
                connection.setFixedLengthStreamingMode(bytes.size)
                connection.setRequestProperty("Content-Type", "application/octet-stream")
                connection.outputStream.use { it.write(bytes) }
            }
            val status = connection.responseCode
            if (status !in 200..299) throw IOException("LAN server HTTP " + status)
            require(connection.contentLengthLong <= cap.toLong()) { "Response exceeds limit" }
            return connection.inputStream.use { input ->
                val result = ByteArrayOutputStream()
                val buffer = ByteArray(16384)
                while (true) {
                    if (Thread.currentThread().isInterrupted) throw IOException("Cancelled")
                    val n = input.read(buffer)
                    if (n < 0) break
                    require(n <= cap - result.size()) { "Response exceeds limit" }
                    result.write(buffer, 0, n)
                }
                result.toByteArray()
            }
        } finally { connection.disconnect() }
    }

    private val prefix: String get() = "/v1/games/" + game + "/" + format + "/"
    private fun obj(bytes: ByteArray) = JSONObject(bytes.toString(Charsets.UTF_8))

    fun checkConnection() {
        val health = obj(request("/health", cap = 4096))
        require(health.getInt("version") == 1 && health.getBoolean("ready")) { "Unsupported LAN server" }
        // Also authenticate without transferring a save payload.
        obj(request(prefix + "snapshots?limit=1&cursor=0", cap = 128 * 1024))
            .getJSONArray("snapshots")
    }

    private fun parse(m: JSONObject): Snapshot {
        val id = m.getString("snapshot_id")
        val parents = m.getJSONArray("parent_ids").let { arr ->
            require(arr.length() <= 16)
            (0 until arr.length()).map { arr.getString(it) }
        }
        val size = m.getLong("payload_size")
        val digest = m.getString("payload_sha256")
        require(m.getInt("schema_version") == 1 && m.getString("game_id") == game &&
            m.getString("format") == format && uuid(id) && parents.all { uuid(it) } &&
            parents.distinct().size == parents.size && id !in parents &&
            size in 1L..LIMIT.toLong() && hash.matches(digest)) { "Invalid manifest" }
        return Snapshot(id, parents, size.toInt(), digest)
    }

    fun listSnapshots(): List<Snapshot> {
        val records = linkedMapOf<String, Snapshot>()
        var cursor = 0L
        repeat(1000) {
            val page = obj(request(prefix + "snapshots?limit=50&cursor=" + cursor, cap = 4 * 1024 * 1024))
            val arr = page.getJSONArray("snapshots")
            require(arr.length() <= 50)
            for (i in 0 until arr.length()) {
                val item = parse(arr.getJSONObject(i))
                require(records.put(item.id, item) == null) { "Duplicate manifest" }
            }
            if (page.isNull("next_cursor")) {
                // Server publishes in ancestry order. Reject missing or cyclic histories.
                val prior = hashSetOf<String>()
                records.values.forEach {
                    require(it.parents.all { p -> p in prior }) { "Incomplete history" }
                    prior.add(it.id)
                }
                return records.values.toList()
            }
            val next = page.getLong("next_cursor")
            require(next > cursor && arr.length() > 0) { "Invalid pagination" }
            cursor = next
        }
        throw IOException("Too many snapshots")
    }

    fun heads(): List<Snapshot> {
        val all = listSnapshots()
        val parents = all.flatMap { it.parents }.toSet()
        return all.filter { it.id !in parents }
    }

    /** Explicit parents only: a concurrent publication creates a new branch, not an overwrite. */
    fun publish(payload: ByteArray, parents: List<String>): String {
        require(payload.isNotEmpty() && payload.size <= LIMIT)
        require(parents.size <= 16 && parents.distinct().size == parents.size &&
            parents.toSet() == heads().map { it.id }.toSet()) { "Head changed; refresh and review all versions" }
        val id = UUID.randomUUID().toString()
        val manifest = JSONObject().put("schema_version", 1).put("game_id", game)
            .put("format", format).put("snapshot_id", id).put("parent_ids", JSONArray(parents))
            .put("payload_size", payload.size).put("payload_sha256", sha(payload))
        request(prefix + "payloads/" + id, payload, 4096)
        request(prefix + "snapshots/" + id, manifest.toString().toByteArray(Charsets.UTF_8), 4096)
        return id
    }

    fun download(id: String): ByteArray {
        require(uuid(id)) { "Invalid snapshot ID" }
        val manifest = listSnapshots().singleOrNull { it.id == id } ?: throw IOException("Snapshot not found")
        val payload = request(prefix + "payloads/" + id, cap = manifest.size)
        require(payload.size == manifest.size && sha(payload) == manifest.digest) { "Snapshot verification failed" }
        return payload
    }
}
