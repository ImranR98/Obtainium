package dev.imranr.obtainium

import android.content.ContentProvider
import android.content.ContentValues
import android.content.Context
import android.database.Cursor
import android.net.Uri
import android.os.Binder
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.os.Process
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor.DartEntrypoint
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileNotFoundException
import java.io.IOException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.FutureTask
import java.util.concurrent.TimeUnit

/**
 * Lets `adb shell` control Obtainium (docs/ADB.md):
 *
 *     content read --uri 'content://<package>.adb/<command>?<parameter>=<value>'
 *
 * The answer goes to stdout as JSON Lines. Nothing runs between commands: the
 * system starts the process for a command and keeps it alive until the answer
 * has been read. The commands themselves are in lib/services/adb_control.dart.
 */
class AdbProvider : ContentProvider() {
    private companion object {
        const val INPUT_TIMEOUT_S = 30L
        const val INPUT_LIFETIME_MS = 60_000L
    }

    private val inputs = ConcurrentHashMap<String, FutureTask<ByteArray>>()

    override fun onCreate() = true

    override fun openFile(uri: Uri, mode: String): ParcelFileDescriptor {
        // The manifest asks for a permission that apps cannot get by themselves;
        // this also covers one that was granted DUMP.
        val caller = Binder.getCallingUid()
        if (caller != Process.SHELL_UID && caller != Process.ROOT_UID) {
            throw SecurityException("Only adb shell can control Obtainium")
        }
        val path = uri.pathSegments
        return when {
            mode.startsWith("w") -> receiveInput(path)
            path == listOf("file") -> openDownload(uri.getQueryParameter("path"))
            else -> run(
                path.joinToString("/"),
                uri.queryParameterNames.associateWith { uri.getQueryParameter(it).orEmpty() },
            )
        }
    }

    /** `content write --uri .../input/<name>`: kept until a command with `input=<name>` takes it. */
    private fun receiveInput(path: List<String>): ParcelFileDescriptor {
        if (path.size != 2 || path[0] != "input") throw FileNotFoundException("Write to input/<name>")
        val (read, write) = ParcelFileDescriptor.createPipe()
        val task = FutureTask {
            ParcelFileDescriptor.AutoCloseInputStream(read).use { input ->
                ByteArrayOutputStream().also { input.copyTo(it) }.toByteArray()
            }
        }
        inputs[path[1]] = task
        Thread(task, "adb-input").start()
        // Nobody may come for it.
        Handler(Looper.getMainLooper()).postDelayed(
            { inputs.remove(path[1], task) },
            INPUT_LIFETIME_MS,
        )
        return write
    }

    /** A file from the `download` command. */
    private fun openDownload(path: String?): ParcelFileDescriptor {
        val file = File(path.orEmpty()).canonicalFile
        val roots = with(context!!) { listOfNotNull(cacheDir, *externalCacheDirs) }
        if (file.extension.lowercase() !in listOf("apk", "obb") || roots.none { file.startsWith(it.canonicalFile) }) {
            throw FileNotFoundException("Not a downloaded file: $path")
        }
        return ParcelFileDescriptor.open(file, ParcelFileDescriptor.MODE_READ_ONLY)
    }

    private fun run(command: String, params: Map<String, String>): ParcelFileDescriptor {
        val (read, write) = ParcelFileDescriptor.createPipe()
        val request = AdbRequest(command, params, write)
        val inputName = params["input"]
        if (inputName == null) {
            AdbBridge.run(context!!, request)
        } else {
            request.offload {
                val input = inputs.remove(inputName)?.let {
                    // `content write` returns before its last bytes have arrived.
                    runCatching { it.get(INPUT_TIMEOUT_S, TimeUnit.SECONDS) }.getOrNull()
                }
                if (input == null) {
                    request.fail("NO_INPUT", "Nothing was written to input/$inputName")
                } else {
                    request.input = String(input)
                    AdbBridge.run(context!!, request)
                }
            }
        }
        return read
    }

    override fun getType(uri: Uri): String? = null

    override fun query(
        uri: Uri,
        projection: Array<String>?,
        selection: String?,
        selectionArgs: Array<String>?,
        sortOrder: String?,
    ): Cursor? = null

    override fun insert(uri: Uri, values: ContentValues?): Uri? = null

    override fun delete(uri: Uri, selection: String?, selectionArgs: Array<String>?) = 0

    override fun update(
        uri: Uri,
        values: ContentValues?,
        selection: String?,
        selectionArgs: Array<String>?,
    ) = 0
}

/** One command and the pipe its answer goes to. */
internal class AdbRequest(
    val command: String,
    val params: Map<String, String>,
    pipe: ParcelFileDescriptor,
) {
    var input: String? = null

    /** Called on the writer thread when the reader is gone (e.g. Ctrl+C). */
    @Volatile
    var onAbandoned: (() -> Unit)? = null

    private val output = ParcelFileDescriptor.AutoCloseOutputStream(pipe)

    // A pipe blocks when the reader is slow, so it is never written to on the main thread.
    private val writer = Executors.newSingleThreadExecutor()

    fun offload(work: () -> Unit) = writer.execute(work)

    fun write(line: String) = offload {
        try {
            output.write("$line\n".toByteArray())
        } catch (_: IOException) {
            onAbandoned?.invoke()
            onAbandoned = null
        }
    }

    fun finish(line: String) {
        if (writer.isShutdown) return
        onAbandoned = null
        write(line)
        offload { runCatching { output.close() } }
        writer.shutdown()
    }

    fun fail(code: String, message: String) {
        val error = JSONObject().put("code", code).put("message", message)
        finish(JSONObject().put("ok", false).put("error", error).toString())
    }
}

/**
 * Hands commands to Dart: to the running UI if there is one, so that it shows
 * the changes and nothing is done twice, otherwise to an engine without UI that
 * exists only while there are commands. Main thread only, except for [run].
 */
internal object AdbBridge {
    private const val CHANNEL = "dev.imranr.obtainium/adb"
    private const val DART_LIBRARY = "package:obtainium/main.dart"
    private const val DART_ENTRYPOINT = "adbControlMain"

    /** Enough for the next command of a script and the automatic export after a change. */
    private const val IDLE_MS = 10_000L
    private const val START_TIMEOUT_MS = 30_000L

    private val main = Handler(Looper.getMainLooper())

    /** Usually one. A link opened from another app may have an activity of its own. */
    private val uis = LinkedHashMap<FlutterEngine, Session>()
    private val ui get() = uis.values.lastOrNull()
    private var headless: Session? = null
    private var headlessEngine: FlutterEngine? = null
    private val stopHeadless = Runnable {
        headless?.close()
        headless = null
        headlessEngine?.destroy()
        headlessEngine = null
    }

    private class Session(
        messenger: BinaryMessenger,
        private val onDone: () -> Unit = {},
        private val onIdle: () -> Unit = {},
    ) {
        private val channel = MethodChannel(messenger, CHANNEL)
        private val requests = HashMap<Int, AdbRequest>()
        private var nextId = 0
        private var ready = false
        private var closed = false

        init {
            channel.setMethodCallHandler { call, result ->
                val id = call.argument<Int>("id")
                val line = call.argument<String>("line").orEmpty()
                when (call.method) {
                    // Dart takes a while to start; what came before is sent now.
                    "ready" -> {
                        ready = true
                        requests.forEach(::send)
                    }
                    "progress" -> requests[id]?.write(line)
                    "done" -> {
                        requests.remove(id)?.finish(line)
                        onDone()
                    }
                }
                result.success(null)
                if (requests.isEmpty()) onIdle()
            }
        }

        fun run(request: AdbRequest) {
            val id = nextId++
            requests[id] = request
            if (ready) {
                send(id, request)
                return
            }
            main.postDelayed({
                if (!ready) {
                    requests.remove(id)?.fail("START_FAILED", "Obtainium did not start")
                    if (requests.isEmpty()) onIdle()
                }
            }, START_TIMEOUT_MS)
        }

        /** Another engine has changed the apps on disk. */
        fun reload() {
            if (ready) channel.invokeMethod("reload", null)
        }

        private fun send(id: Int, request: AdbRequest) {
            request.onAbandoned = {
                main.post { if (!closed && id in requests) channel.invokeMethod("cancel", id) }
            }
            channel.invokeMethod(
                "run",
                mapOf(
                    "id" to id,
                    "command" to request.command,
                    "params" to request.params,
                    "input" to request.input,
                ),
            )
        }

        fun close() {
            closed = true
            channel.setMethodCallHandler(null)
            requests.values.forEach { it.fail("STOPPED", "Obtainium was closed") }
            requests.clear()
        }
    }

    fun attachUi(engine: FlutterEngine) {
        uis[engine] = Session(engine.dartExecutor.binaryMessenger)
    }

    fun detachUi(engine: FlutterEngine) {
        uis.remove(engine)?.close()
    }

    fun run(context: Context, request: AdbRequest) = main.post {
        try {
            (ui ?: startHeadless(context)).run(request)
        } catch (e: Exception) {
            request.fail("START_FAILED", e.toString())
        }
    }

    private fun startHeadless(context: Context): Session {
        main.removeCallbacks(stopHeadless)
        headless?.let { return it }
        val loader = FlutterInjector.instance().flutterLoader()
        loader.startInitialization(context)
        loader.ensureInitializationComplete(context, null)
        val engine = FlutterEngine(context)
        val session = Session(
            engine.dartExecutor.binaryMessenger,
            onDone = { ui?.reload() },
            onIdle = {
                main.removeCallbacks(stopHeadless)
                main.postDelayed(stopHeadless, IDLE_MS)
            },
        )
        try {
            engine.dartExecutor.executeDartEntrypoint(
                DartEntrypoint(loader.findAppBundlePath(), DART_LIBRARY, DART_ENTRYPOINT),
            )
        } catch (e: Exception) {
            engine.destroy()
            throw e
        }
        headlessEngine = engine
        headless = session
        return session
    }
}
