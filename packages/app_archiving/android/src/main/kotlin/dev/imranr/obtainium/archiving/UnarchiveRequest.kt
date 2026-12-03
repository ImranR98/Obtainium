package dev.imranr.obtainium.archiving

import android.content.Intent

data class UnarchiveRequest(
    val packageName: String,
    val unarchiveId: Int,
    val allUsers: Boolean,
) {
    fun toMap(): Map<String, Any> = mapOf(
        "packageName" to packageName,
        "unarchiveId" to unarchiveId,
        "allUsers" to allUsers,
    )

    fun writeTo(intent: Intent): Intent = intent
        .putExtra(EXTRA_PACKAGE_NAME, packageName)
        .putExtra(EXTRA_UNARCHIVE_ID, unarchiveId)
        .putExtra(EXTRA_ALL_USERS, allUsers)

    companion object {
        private const val EXTRA_PACKAGE_NAME = "dev.imranr.obtainium.archiving.PACKAGE_NAME"
        private const val EXTRA_UNARCHIVE_ID = "dev.imranr.obtainium.archiving.UNARCHIVE_ID"
        private const val EXTRA_ALL_USERS = "dev.imranr.obtainium.archiving.ALL_USERS"

        fun readFrom(intent: Intent?): UnarchiveRequest? {
            val packageName = intent?.getStringExtra(EXTRA_PACKAGE_NAME)
            val unarchiveId = intent?.getIntExtra(EXTRA_UNARCHIVE_ID, -1) ?: -1
            if (packageName.isNullOrEmpty() || unarchiveId < 0) return null
            return UnarchiveRequest(
                packageName,
                unarchiveId,
                intent?.getBooleanExtra(EXTRA_ALL_USERS, false) ?: false,
            )
        }
    }
}
