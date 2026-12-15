package dev.imranr.obtainium

import androidx.annotation.Keep
import kotlin.system.exitProcess

/**
 * Shizuku user service: runs in its own process as the shell (or root) and starts activities
 * with `am start`, which Android then sees as started by com.android.shell.
 */
@Keep
class ShellService @Keep constructor() : IShellService.Stub() {
    override fun destroy() {
        exitProcess(0)
    }

    override fun startActivity(args: Array<String>): String? {
        val process = ProcessBuilder(listOf("/system/bin/am", "start") + args)
            .redirectErrorStream(true)
            .start()
        val output = process.inputStream.bufferedReader().use { it.readText() }.trim()
        val code = process.waitFor()
        // am reports most failures as "Error: ..." with a zero exit code.
        return if (code == 0 && !output.contains("Error")) null
        else output.ifEmpty { "am exited with $code" }
    }
}
