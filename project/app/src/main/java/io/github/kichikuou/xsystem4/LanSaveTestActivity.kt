package io.github.kichikuou.xsystem4

import android.app.Activity
import android.content.Context
import android.content.Intent
import android.os.Bundle
import android.text.InputType
import android.widget.Button
import android.widget.EditText
import android.widget.LinearLayout
import android.widget.ScrollView
import android.widget.TextView
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors
import java.util.zip.ZipEntry
import java.util.zip.ZipInputStream
import java.util.zip.ZipOutputStream

/** Debug-only test console. It never opens a real save directory. */
class LanSaveTestActivity : Activity() {
    companion object {
        internal fun open(context: Context) {
            if (BuildConfig.DEBUG) context.startActivity(Intent(context, LanSaveTestActivity::class.java))
        }
    }

    private val worker = Executors.newSingleThreadExecutor()
    private val buttons = mutableListOf<Button>()
    private lateinit var output: TextView

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (!BuildConfig.DEBUG) { finish(); return }
        title = "LAN Save — development"
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            val p = (16 * resources.displayMetrics.density).toInt()
            setPadding(p, p, p, p)
        }
        setContentView(ScrollView(this).apply { addView(root) })
        fun label(value: String) = TextView(this).apply { text = value; root.addView(this) }
        fun field(hintText: String, secret: Boolean = false) = EditText(this).apply {
            hint = hintText
            isSingleLine = true
            inputType = InputType.TYPE_CLASS_TEXT or
                (if (secret) InputType.TYPE_TEXT_VARIATION_PASSWORD else InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS)
            isSaveEnabled = false
            root.addView(this)
        }
        fun button(title: String, action: () -> Unit) {
            buttons += Button(this).apply { text = title; setOnClickListener { action() }; root.addView(this) }
        }

        label("Manual mode. Synthetic fixture only. No real saves, automatic sync, or stored token.")
        val host = field("http://192.168.1.20:8765")
        val token = field("Pairing token", true)
        val probe = field("Sample text to upload").apply { setText("Android LAN test") }
        val parentIds = field("All current head UUIDs, comma-separated")
        val snapshotId = field("Snapshot UUID to download")
        fun submit(task: (LanSnapshotClient) -> String) {
            val address = host.text.toString().trim()
            val key = token.text.toString().trim()
            buttons.forEach { it.isEnabled = false }
            output.text = "Working…"
            worker.execute {
                val result = runCatching {
                    task(LanSnapshotClient(address, key, "alicehub-lan-test", "synthetic-v1", syntheticTest = true))
                }
                runOnUiThread {
                    if (!isFinishing && !isDestroyed) {
                        output.text = result.getOrElse { "Failed: " + (it.message ?: it.javaClass.simpleName) }
                        buttons.forEach { it.isEnabled = true }
                    }
                }
            }
        }
        button("Test connection") {
            submit { it.checkConnection(); "Server reachable; pairing accepted." }
        }
        button("Refresh snapshot heads") {
            submit { client ->
                val heads = client.heads()
                if (heads.isEmpty()) "No snapshots." else heads.joinToString("\n") { it.id + " · " + it.size + " bytes" }
            }
        }
        button("Upload test snapshot") {
            val bytes = probe.text.toString().toByteArray(Charsets.UTF_8)
            val parents = parentIds.text.toString().split(',').map { it.trim() }.filter { it.isNotEmpty() }
            submit { client ->
                require(bytes.size in 1..65536) { "Sample must contain 1–65536 bytes" }
                val out = ByteArrayOutputStream()
                ZipOutputStream(out).use { zip ->
                    zip.putNextEntry(ZipEntry("probe.txt"))
                    zip.write(bytes)
                    zip.closeEntry()
                }
                "Published: " + client.publish(out.toByteArray(), parents)
            }
        }
        button("Download and verify test snapshot") {
            val id = snapshotId.text.toString().trim()
            submit { client ->
                val data = client.download(id)
                val sample = ZipInputStream(ByteArrayInputStream(data)).use { zip ->
                    val entry = zip.nextEntry ?: error("Missing test fixture")
                    require(entry.name == "probe.txt" && !entry.isDirectory)
                    val out = ByteArrayOutputStream()
                    val buf = ByteArray(4096)
                    while (true) {
                        val n = zip.read(buf)
                        if (n < 0) break
                        require(n <= 65536 - out.size()) { "Fixture too large" }
                        out.write(buf, 0, n)
                    }
                    zip.closeEntry()
                    require(zip.nextEntry == null) { "Unexpected fixture entries" }
                    out.toByteArray().toString(Charsets.UTF_8)
                }
                "Verified SHA-256: " + LanSnapshotClient.sha(data) + "\nSample:\n" + sample
            }
        }
        output = label("Not connected.").apply { setTextIsSelectable(true) }
    }

    override fun onDestroy() {
        worker.shutdownNow()
        super.onDestroy()
    }
}
