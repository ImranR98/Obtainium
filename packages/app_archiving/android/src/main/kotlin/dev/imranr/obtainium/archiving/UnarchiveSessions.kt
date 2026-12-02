package dev.imranr.obtainium.archiving

import android.content.Context
import android.content.pm.PackageInstaller
import android.os.Build
import android.os.storage.StorageManager
import android.util.Log
import androidx.annotation.RequiresApi
import java.io.File
import java.io.FileInputStream

@RequiresApi(Build.VERSION_CODES.VANILLA_ICE_CREAM)
internal object UnarchiveSessions {
    private const val TAG = "ObtainiumArchiving"

    private class ActiveSession(
        val unarchiveId: Int,
        val sessionId: Int,
        val session: PackageInstaller.Session,
    )

    private val active = HashMap<String, ActiveSession>()

    fun reportStatus(
        context: Context,
        unarchiveId: Int,
        status: Int,
        requiredStorageBytes: Long = 0,
    ): Boolean {
        return try {
            context.packageManager.packageInstaller.reportUnarchivalStatus(
                unarchiveId,
                status,
                requiredStorageBytes,
                null,
            )
            Log.i(TAG, "Reported unarchival status $status for ID $unarchiveId")
            true
        } catch (e: Exception) {
            Log.w(TAG, "Could not report unarchival status $status for ID $unarchiveId", e)
            false
        }
    }

    fun storageShortfall(context: Context, expectedBytes: Long): Long {
        if (expectedBytes <= 0) return 0
        return try {
            val storageManager = context.getSystemService(StorageManager::class.java)
            val uuid = storageManager.getUuidForPath(context.filesDir)
            val allocatable = storageManager.getAllocatableBytes(uuid)
            val needed = expectedBytes * 2
            if (allocatable >= needed) 0 else needed - allocatable
        } catch (e: Exception) {
            Log.w(TAG, "Could not check free storage", e)
            0
        }
    }

    fun begin(
        context: Context,
        packageName: String,
        unarchiveId: Int,
        expectedBytes: Long,
    ): Map<String, Any?> {
        val shortfall = storageShortfall(context, expectedBytes)
        if (shortfall > 0) {
            reportStatus(
                context,
                unarchiveId,
                PackageInstaller.UNARCHIVAL_ERROR_INSUFFICIENT_STORAGE,
                shortfall,
            )
            return mapOf("started" to false, "requiredBytes" to shortfall)
        }
        val reported = reportStatus(context, unarchiveId, PackageInstaller.UNARCHIVAL_OK)
        val installer = context.packageManager.packageInstaller
        val params = PackageInstaller.SessionParams(
            PackageInstaller.SessionParams.MODE_FULL_INSTALL,
        ).apply {
            setAppPackageName(packageName)
            setUnarchiveId(unarchiveId)
            setRequireUserAction(PackageInstaller.SessionParams.USER_ACTION_NOT_REQUIRED)
        }
        val sessionId = installer.createSession(params)
        val session = installer.openSession(sessionId)
        val previous = synchronized(active) {
            active.put(packageName, ActiveSession(unarchiveId, sessionId, session))
        }
        previous?.let { abandonQuietly(it) }
        Log.i(TAG, "Opened unarchive session $sessionId for $packageName (ID $unarchiveId)")
        return mapOf(
            "started" to true,
            "statusReported" to reported,
            "sessionId" to sessionId,
        )
    }

    fun setProgress(packageName: String, progress: Float) {
        val entry = synchronized(active) { active[packageName] } ?: return
        try {
            entry.session.setStagingProgress(progress.coerceIn(0f, 1f))
        } catch (e: Exception) {
            Log.w(TAG, "Could not update staging progress for $packageName", e)
        }
    }

    fun install(
        context: Context,
        packageName: String,
        apkPaths: List<String>,
        onResult: (Map<String, Any?>) -> Unit,
    ) {
        val entry = synchronized(active) { active[packageName] }
        if (entry == null) {
            onResult(result(PackageInstaller.STATUS_FAILURE, "No unarchive session for $packageName"))
            return
        }
        Thread {
            try {
                apkPaths.forEachIndexed { index, path ->
                    val file = File(path)
                    entry.session.openWrite("$index-${file.name}", 0, file.length()).use { out ->
                        FileInputStream(file).use { it.copyTo(out) }
                        entry.session.fsync(out)
                    }
                }
                val statusReceiver = PackageStatusReceiver.create(
                    context,
                    PackageInstaller.EXTRA_STATUS,
                ) { status, message ->
                    synchronized(active) {
                        if (active[packageName] === entry) active.remove(packageName)
                    }
                    Log.i(TAG, "Unarchive session ${entry.sessionId} for $packageName finished: $status $message")
                    onResult(result(status, message))
                }
                entry.session.commit(statusReceiver)
                entry.session.close()
            } catch (e: Exception) {
                Log.e(TAG, "Unarchive install failed for $packageName", e)
                abandon(packageName)
                onResult(result(PackageInstaller.STATUS_FAILURE, e.message))
            }
        }.start()
    }

    fun abandon(packageName: String) {
        val entry = synchronized(active) { active.remove(packageName) } ?: return
        abandonQuietly(entry)
    }

    private fun abandonQuietly(entry: ActiveSession) {
        try {
            entry.session.abandon()
            Log.i(TAG, "Abandoned unarchive session ${entry.sessionId} (ID ${entry.unarchiveId})")
        } catch (e: Exception) {
            Log.w(TAG, "Could not abandon unarchive session ${entry.sessionId}", e)
        }
    }

    private fun result(status: Int, message: String?): Map<String, Any?> =
        mapOf("status" to status, "message" to message)
}
