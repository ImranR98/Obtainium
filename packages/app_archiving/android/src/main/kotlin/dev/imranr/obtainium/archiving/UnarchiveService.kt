package dev.imranr.obtainium.archiving

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageInstaller
import android.content.pm.PackageManager
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.util.Log
import androidx.annotation.RequiresApi
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor

@RequiresApi(Build.VERSION_CODES.VANILLA_ICE_CREAM)
class UnarchiveService : Service() {
    companion object {
        private const val TAG = "ObtainiumArchiving"
        private const val CHANNEL_ID = "APP_DOWNLOADING"
        private const val NOTIFICATION_ID = -3505
        private const val NOTIFICATION_ICON_META_DATA = "dev.imranr.obtainium.service.NOTIFICATION_ICON"
        private const val DART_LIBRARY = "package:obtainium/main.dart"
        private const val DART_ENTRYPOINT = "unarchiveMain"

        private val pending = ArrayDeque<UnarchiveRequest>()
        private var instance: UnarchiveService? = null

        fun start(context: Context, request: UnarchiveRequest) {
            val intent = request.writeTo(Intent(context, UnarchiveService::class.java))
            context.startForegroundService(intent)
        }

        fun takeNextRequest(): Map<String, Any>? {
            val next = pending.removeFirstOrNull()
            val service = instance
            if (next != null) {
                service?.showRequest(next)
                return next.toMap()
            }
            service?.finishIdle()
            return null
        }

        fun updateProgress(packageName: String, progress: Double?, text: String?) {
            instance?.showProgress(packageName, progress, text)
        }
    }

    private val handler = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var lastStartId = 0
    private var currentPackage: String? = null
    private var currentTitle: String? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onCreate() {
        super.onCreate()
        instance = this
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        lastStartId = startId
        val request = UnarchiveRequest.readFrom(intent)
        val title = currentTitle ?: request?.let { labelFor(it.packageName) } ?: appLabel()
        startForeground(
            NOTIFICATION_ID,
            buildNotification(title, null, null),
            ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
        )
        if (request != null) {
            pending.removeAll { it.packageName == request.packageName }
            pending.addLast(request)
        }
        if (engine == null) {
            if (pending.isEmpty()) {
                stopSelfResult(startId)
            } else {
                startEngine()
            }
        }
        return START_NOT_STICKY
    }

    override fun onTimeout(startId: Int, fgsType: Int) {
        Log.w(TAG, "Unarchive service reached its foreground time limit")
        failPending()
        finishIdle()
    }

    override fun onDestroy() {
        engine?.destroy()
        engine = null
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun startEngine() {
        try {
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            val flutterEngine = FlutterEngine(applicationContext)
            engine = flutterEngine
            flutterEngine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(
                    loader.findAppBundlePath(),
                    DART_LIBRARY,
                    DART_ENTRYPOINT,
                ),
            )
        } catch (e: Exception) {
            Log.e(TAG, "Could not start the unarchive worker", e)
            failPending()
            finishIdle()
        }
    }

    private fun failPending() {
        while (pending.isNotEmpty()) {
            val request = pending.removeFirst()
            UnarchiveSessions.reportStatus(
                this,
                request.unarchiveId,
                PackageInstaller.UNARCHIVAL_GENERIC_ERROR,
            )
        }
    }

    private fun finishIdle() {
        val finished = engine
        engine = null
        currentPackage = null
        currentTitle = null
        if (finished != null) handler.post { finished.destroy() }
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelfResult(lastStartId)
    }

    private fun showRequest(request: UnarchiveRequest) {
        currentPackage = request.packageName
        currentTitle = labelFor(request.packageName)
        notify(buildNotification(currentTitle!!, null, null))
    }

    private fun showProgress(packageName: String, progress: Double?, text: String?) {
        if (packageName != currentPackage) return
        notify(buildNotification(currentTitle ?: packageName, text, progress))
    }

    private fun notify(notification: Notification) {
        getSystemService(NotificationManager::class.java).notify(NOTIFICATION_ID, notification)
    }

    private fun buildNotification(title: String, text: String?, progress: Double?): Notification {
        ensureChannel()
        return Notification.Builder(this, CHANNEL_ID)
            .setSmallIcon(notificationIcon())
            .setContentTitle(title)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_PROGRESS)
            .setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
            .apply {
                if (text != null) setContentText(text)
                if (progress == null) {
                    setProgress(0, 0, true)
                } else {
                    setProgress(100, (progress.coerceIn(0.0, 1.0) * 100).toInt(), false)
                }
            }
            .build()
    }

    private fun ensureChannel() {
        val manager = getSystemService(NotificationManager::class.java)
        if (manager.getNotificationChannel(CHANNEL_ID) != null) return
        manager.createNotificationChannel(
            NotificationChannel(CHANNEL_ID, appLabel(), NotificationManager.IMPORTANCE_LOW),
        )
    }

    private fun notificationIcon(): Int {
        return try {
            val info = packageManager.getApplicationInfo(
                packageName,
                PackageManager.ApplicationInfoFlags.of(PackageManager.GET_META_DATA.toLong()),
            )
            info.metaData?.getInt(NOTIFICATION_ICON_META_DATA)?.takeIf { it != 0 }
                ?: info.icon
        } catch (_: Exception) {
            applicationInfo.icon
        }
    }

    private fun appLabel(): String = applicationInfo.loadLabel(packageManager).toString()

    private fun labelFor(packageName: String): String {
        return try {
            val info: ApplicationInfo = packageManager.getApplicationInfo(
                packageName,
                PackageManager.ApplicationInfoFlags.of(PackageManager.MATCH_ARCHIVED_PACKAGES),
            )
            info.loadLabel(packageManager).toString()
        } catch (_: Exception) {
            packageName
        }
    }
}
