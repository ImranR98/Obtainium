package dev.imranr.obtainium.archiving

import android.content.Context
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import androidx.annotation.RequiresApi
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

class AppArchivingPlugin : FlutterPlugin, MethodChannel.MethodCallHandler {
    private companion object {
        const val CHANNEL = "dev.imranr.obtainium/archiving"
    }

    private lateinit var channel: MethodChannel
    private lateinit var context: Context
    private val mainHandler = Handler(Looper.getMainLooper())

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        context = binding.applicationContext
        channel = MethodChannel(binding.binaryMessenger, CHANNEL)
        channel.setMethodCallHandler(this)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) {
            when (call.method) {
                "isSupported" -> result.success(false)
                "archivedPackages" -> result.success(emptyList<String>())
                else -> result.error("UNSUPPORTED", "App archiving needs Android 15 or newer", null)
            }
            return
        }
        handle(call, result)
    }

    @RequiresApi(Build.VERSION_CODES.VANILLA_ICE_CREAM)
    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "isSupported" -> result.success(true)
            "archivedPackages" -> runOffThread(result) { archivedPackages() }
            "canArchive" -> {
                val packageName = call.argument<String>("packageName")
                    ?: return result.error("BAD_ARGS", "Missing packageName", null)
                runOffThread(result) { canArchive(packageName) }
            }
            "requestArchive" -> {
                val packageName = call.argument<String>("packageName")
                    ?: return result.error("BAD_ARGS", "Missing packageName", null)
                requestArchive(packageName, result)
            }
            "requestUnarchive" -> {
                val packageName = call.argument<String>("packageName")
                    ?: return result.error("BAD_ARGS", "Missing packageName", null)
                requestUnarchive(packageName, result)
            }
            "nextUnarchiveRequest" -> result.success(UnarchiveService.takeNextRequest())
            "reportUnarchivalStatus" -> {
                val unarchiveId = call.argument<Int>("unarchiveId")
                val status = call.argument<Int>("status")
                if (unarchiveId == null || status == null) {
                    return result.error("BAD_ARGS", "Missing unarchiveId or status", null)
                }
                val requiredBytes = call.argument<Number>("requiredBytes")?.toLong() ?: 0L
                runOffThread(result) {
                    UnarchiveSessions.reportStatus(context, unarchiveId, status, requiredBytes)
                }
            }
            "beginUnarchiveSession" -> {
                val packageName = call.argument<String>("packageName")
                val unarchiveId = call.argument<Int>("unarchiveId")
                if (packageName == null || unarchiveId == null) {
                    return result.error("BAD_ARGS", "Missing packageName or unarchiveId", null)
                }
                val expectedBytes = call.argument<Number>("expectedBytes")?.toLong() ?: 0L
                runOffThread(result) {
                    UnarchiveSessions.begin(context, packageName, unarchiveId, expectedBytes)
                }
            }
            "setUnarchiveProgress" -> {
                val packageName = call.argument<String>("packageName")
                    ?: return result.error("BAD_ARGS", "Missing packageName", null)
                val progress = call.argument<Number>("progress")?.toDouble()
                if (progress != null) {
                    UnarchiveSessions.setProgress(packageName, progress.toFloat())
                }
                UnarchiveService.updateProgress(packageName, progress, call.argument<String>("text"))
                result.success(null)
            }
            "installUnarchiveSession" -> {
                val packageName = call.argument<String>("packageName")
                val apkPaths = call.argument<List<String>>("apkPaths")
                if (packageName == null || apkPaths.isNullOrEmpty()) {
                    return result.error("BAD_ARGS", "Missing packageName or apkPaths", null)
                }
                UnarchiveSessions.install(context, packageName, apkPaths) { outcome ->
                    mainHandler.post { result.success(outcome) }
                }
            }
            "abandonUnarchiveSession" -> {
                val packageName = call.argument<String>("packageName")
                    ?: return result.error("BAD_ARGS", "Missing packageName", null)
                runOffThread(result) { UnarchiveSessions.abandon(packageName) }
            }
            else -> result.notImplemented()
        }
    }

    @RequiresApi(Build.VERSION_CODES.VANILLA_ICE_CREAM)
    private fun archivedPackages(): List<String> =
        context.packageManager
            .getInstalledPackages(
                PackageManager.PackageInfoFlags.of(PackageManager.MATCH_ARCHIVED_PACKAGES),
            )
            .filter { it.applicationInfo?.isArchived == true }
            .map { it.packageName }

    @RequiresApi(Build.VERSION_CODES.VANILLA_ICE_CREAM)
    private fun canArchive(packageName: String): Boolean {
        val packageManager = context.packageManager
        val info = try {
            packageManager.getApplicationInfo(packageName, PackageManager.ApplicationInfoFlags.of(0))
        } catch (_: PackageManager.NameNotFoundException) {
            return false
        }
        if (info.isArchived) return false
        if (info.flags and (ApplicationInfo.FLAG_SYSTEM or ApplicationInfo.FLAG_UPDATED_SYSTEM_APP) != 0) {
            return false
        }
        val source = packageManager.getInstallSourceInfo(packageName)
        val responsibleInstaller = source.updateOwnerPackageName ?: source.installingPackageName
        return responsibleInstaller == context.packageName
    }

    @RequiresApi(Build.VERSION_CODES.VANILLA_ICE_CREAM)
    private fun requestArchive(packageName: String, result: MethodChannel.Result) {
        try {
            val statusReceiver = PackageStatusReceiver.create(
                context,
                PackageInstaller.EXTRA_STATUS,
            ) { status, message ->
                mainHandler.post { result.success(mapOf("status" to status, "message" to message)) }
            }
            context.packageManager.packageInstaller.requestArchive(packageName, statusReceiver)
        } catch (e: Exception) {
            result.error("ARCHIVE_FAILED", e.message, null)
        }
    }

    @RequiresApi(Build.VERSION_CODES.VANILLA_ICE_CREAM)
    private fun requestUnarchive(packageName: String, result: MethodChannel.Result) {
        try {
            val statusReceiver = PackageStatusReceiver.create(
                context,
                PackageInstaller.EXTRA_UNARCHIVE_STATUS,
            ) { status, message ->
                mainHandler.post { result.success(mapOf("status" to status, "message" to message)) }
            }
            context.packageManager.packageInstaller.requestUnarchive(packageName, statusReceiver)
        } catch (e: Exception) {
            result.error("UNARCHIVE_FAILED", e.message, null)
        }
    }

    private fun <T> runOffThread(result: MethodChannel.Result, work: () -> T) {
        Thread {
            try {
                val value = work()
                mainHandler.post { result.success(if (value is Unit) null else value) }
            } catch (e: Exception) {
                mainHandler.post { result.error("ARCHIVING_ERROR", e.message, null) }
            }
        }.start()
    }
}
