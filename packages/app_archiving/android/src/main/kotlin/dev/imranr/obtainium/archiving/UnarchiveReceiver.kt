package dev.imranr.obtainium.archiving

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInstaller
import android.os.Build
import android.util.Log

class UnarchiveReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.VANILLA_ICE_CREAM) return
        if (intent.action != Intent.ACTION_UNARCHIVE_PACKAGE) return
        val packageName = intent.getStringExtra(PackageInstaller.EXTRA_UNARCHIVE_PACKAGE_NAME)
        val unarchiveId = intent.getIntExtra(PackageInstaller.EXTRA_UNARCHIVE_ID, -1)
        if (packageName.isNullOrEmpty() || unarchiveId < 0) {
            Log.w(TAG, "Ignoring unarchive request without a package name or ID")
            return
        }
        val request = UnarchiveRequest(
            packageName = packageName,
            unarchiveId = unarchiveId,
            allUsers = intent.getBooleanExtra(PackageInstaller.EXTRA_UNARCHIVE_ALL_USERS, false),
        )
        Log.i(TAG, "Unarchive requested for $packageName (ID $unarchiveId)")
        try {
            UnarchiveService.start(context, request)
        } catch (e: Exception) {
            Log.e(TAG, "Could not start the unarchive service for $packageName", e)
            UnarchiveSessions.reportStatus(
                context,
                unarchiveId,
                PackageInstaller.UNARCHIVAL_GENERIC_ERROR,
            )
        }
    }

    private companion object {
        const val TAG = "ObtainiumArchiving"
    }
}
