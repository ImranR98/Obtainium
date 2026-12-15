package dev.imranr.obtainium

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import rikka.shizuku.Shizuku

/**
 * Hands an APK to Android's own package installer, started by the shell through Shizuku.
 *
 * The package installer keeps the requested installer of record
 * (EXTRA_INSTALLER_PACKAGE_NAME) only when the app that started it may install packages itself,
 * which the shell may and Obtainium may not. It then commits the install itself, so Android
 * records it as the initiating package rather than the shell, as it would for a session that
 * Obtainium or the shell commits. Android Auto on car head units lists an app from outside
 * Google Play only when both look like a Play install: installed by com.android.vending and
 * initiated by the package installer.
 */
internal object ShellInstall {
    private const val APK_MIME = "application/vnd.android.package-archive"
    private const val EXTRA_NOT_UNKNOWN_SOURCE = "android.intent.extra.NOT_UNKNOWN_SOURCE"
    private const val EXTRA_INSTALLER_PACKAGE_NAME = "android.intent.extra.INSTALLER_PACKAGE_NAME"

    /** The package installer that came with the device, or null if none takes APKs. */
    fun systemInstaller(context: Context): ComponentName? {
        @Suppress("DEPRECATION")
        val intent = Intent(Intent.ACTION_INSTALL_PACKAGE)
            .setDataAndType(Uri.parse("content://dev.imranr.obtainium.probe/sample.apk"), APK_MIME)
        return context.packageManager
            .queryIntentActivities(intent, PackageManager.MATCH_SYSTEM_ONLY)
            .map { it.activityInfo }
            .firstOrNull { it.applicationInfo.flags and ApplicationInfo.FLAG_SYSTEM != 0 }
            ?.let { ComponentName(it.packageName, it.name) }
    }

    /**
     * Starts [installer] on [uri] as the shell, with [installerPackageName] as the installer of
     * record when given. [done] gets null once the installer is open, else why it is not; it runs
     * on the main thread.
     */
    fun start(
        context: Context,
        installer: ComponentName,
        uri: String,
        type: String,
        installerPackageName: String?,
        done: (String?) -> Unit,
    ) {
        val main = Handler(Looper.getMainLooper())
        val shizukuReady = try {
            Shizuku.pingBinder() &&
                Shizuku.checkSelfPermission() == PackageManager.PERMISSION_GRANTED
        } catch (_: Exception) {
            false
        }
        if (!shizukuReady) {
            done("Shizuku is not running or has not allowed Obtainium")
            return
        }
        val args = mutableListOf(
            "--user", "current",
            "-a", Intent.ACTION_INSTALL_PACKAGE,
            "-d", uri,
            "-t", type,
            "-n", installer.flattenToShortString(),
            "--ez", EXTRA_NOT_UNKNOWN_SOURCE, "true",
        )
        if (!installerPackageName.isNullOrEmpty()) {
            args += listOf("--es", EXTRA_INSTALLER_PACKAGE_NAME, installerPackageName)
        }
        val serviceArgs = Shizuku.UserServiceArgs(
            ComponentName(context.packageName, ShellService::class.java.name),
        )
            .daemon(false)
            .processNameSuffix("shell")
            .version(1)
        val connection = object : ServiceConnection {
            private var handled = false

            override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
                if (handled) return
                handled = true
                val connection = this
                Thread {
                    val error = try {
                        IShellService.Stub.asInterface(binder).startActivity(args.toTypedArray())
                    } catch (e: Exception) {
                        e.message ?: e.toString()
                    }
                    main.post {
                        try {
                            Shizuku.unbindUserService(serviceArgs, connection, true)
                        } catch (_: Exception) {
                        }
                        done(error)
                    }
                }.start()
            }

            override fun onServiceDisconnected(name: ComponentName?) {}
        }
        try {
            Shizuku.bindUserService(serviceArgs, connection)
        } catch (e: Exception) {
            done(e.message ?: e.toString())
        }
    }
}
