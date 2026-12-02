package dev.imranr.obtainium.archiving

import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.IntentSender
import android.content.pm.PackageInstaller
import android.os.Build
import android.util.Log
import androidx.annotation.RequiresApi
import java.util.concurrent.atomic.AtomicInteger

@RequiresApi(Build.VERSION_CODES.VANILLA_ICE_CREAM)
internal object PackageStatusReceiver {
    private const val TAG = "ObtainiumArchiving"
    private const val ACTION_PREFIX = "dev.imranr.obtainium.archiving.STATUS."
    private val counter = AtomicInteger()

    fun create(
        context: Context,
        statusExtra: String,
        onFinished: (status: Int, message: String?) -> Unit,
    ): IntentSender {
        val app = context.applicationContext
        val requestCode = counter.incrementAndGet()
        val action = "$ACTION_PREFIX${System.nanoTime()}.$requestCode"
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(receiverContext: Context, intent: Intent) {
                val status = intent.getIntExtra(statusExtra, PackageInstaller.STATUS_FAILURE)
                val message = intent.getStringExtra(PackageInstaller.EXTRA_STATUS_MESSAGE)
                val followUp = intent.getParcelableExtra(Intent.EXTRA_INTENT, Intent::class.java)
                if (followUp != null) {
                    try {
                        app.startActivity(followUp.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    } catch (e: Exception) {
                        Log.w(TAG, "Could not show the system follow-up screen", e)
                    }
                }
                if (status == PackageInstaller.STATUS_PENDING_USER_ACTION && followUp != null) {
                    return
                }
                try {
                    app.unregisterReceiver(this)
                } catch (_: Exception) {
                }
                onFinished(status, message)
            }
        }
        app.registerReceiver(receiver, IntentFilter(action), Context.RECEIVER_NOT_EXPORTED)
        val pendingIntent = PendingIntent.getBroadcast(
            app,
            requestCode,
            Intent(action).setPackage(app.packageName),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE,
        )
        return pendingIntent.intentSender
    }
}
