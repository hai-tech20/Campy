package com.campy.app.campy

import android.app.DownloadManager
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import android.widget.Toast
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val channelName = "campy/native"
    private val apkMimeType = "application/vnd.android.package-archive"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "toast" -> {
                        val message = call.arguments as? String
                        if (message != null) {
                            Toast.makeText(this, message, Toast.LENGTH_SHORT).show()
                        }
                        result.success(null)
                    }
                    "canInstallApkUpdates" -> runNative(result, "install_permission_check_failed") {
                        canInstallApkUpdates()
                    }
                    "requestInstallApkPermission" -> runNative(result, "install_permission_request_failed") {
                        requestInstallApkPermission()
                    }
                    "startApkDownload" -> runNative(result, "download_failed") {
                        val url = call.argument<String>("url")
                            ?: throw IllegalArgumentException("Missing download URL")
                        startApkDownload(url)
                    }
                    "getApkDownloadProgress" -> runNative(result, "download_status_failed") {
                        val id = call.argument<Number>("id")?.toLong()
                            ?: throw IllegalArgumentException("Missing download ID")
                        getApkDownloadProgress(id)
                    }
                    "cancelApkDownload" -> runNative(result, "download_cancel_failed") {
                        val id = call.argument<Number>("id")?.toLong()
                            ?: throw IllegalArgumentException("Missing download ID")
                        getSystemService(DOWNLOAD_SERVICE)
                            .let { it as DownloadManager }
                            .remove(id)
                        null
                    }
                    "installApkUpdate" -> runNative(result, "install_failed") {
                        val id = call.argument<Number>("id")?.toLong()
                            ?: throw IllegalArgumentException("Missing download ID")
                        installApkUpdate(id)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun canInstallApkUpdates(): Boolean {
        return Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            packageManager.canRequestPackageInstalls()
    }

    /// Sends the user to Android's "Install unknown apps" screen before any
    /// APK download starts, so the update never stalls waiting for permission.
    private fun requestInstallApkPermission(): Boolean {
        if (canInstallApkUpdates()) return true
        startActivity(
            Intent(
                Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                Uri.parse("package:$packageName")
            ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        )
        return false
    }

    private fun startApkDownload(url: String): Long {
        val uri = Uri.parse(url)
        require(
            uri.scheme == "https" &&
                uri.host == "campy.skybuildtechnologies.com" &&
                uri.path == "/api/download-apk"
        ) { "Only the official Campy APK download is allowed" }

        val downloadDirectory = getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
            ?: throw IllegalStateException("The update download directory is unavailable")
        val apkFile = File(downloadDirectory, "campy-update.apk")
        if (apkFile.exists() && !apkFile.delete()) {
            throw IllegalStateException("The previous update file could not be replaced")
        }

        val request = DownloadManager.Request(uri)
            .setTitle("Campy update")
            .setDescription("Downloading the latest Campy update")
            .setMimeType(apkMimeType)
            .setNotificationVisibility(DownloadManager.Request.VISIBILITY_VISIBLE)
            .setAllowedOverRoaming(false)
            .setDestinationInExternalFilesDir(
                this,
                Environment.DIRECTORY_DOWNLOADS,
                "campy-update.apk"
            )

        val manager = getSystemService(DOWNLOAD_SERVICE) as DownloadManager
        return manager.enqueue(request)
    }

    private fun getApkDownloadProgress(id: Long): Map<String, Any> {
        val manager = getSystemService(DOWNLOAD_SERVICE) as DownloadManager
        val cursor = manager.query(DownloadManager.Query().setFilterById(id))
        cursor.use {
            if (!it.moveToFirst()) {
                throw IllegalStateException("The update download could not be found")
            }

            val status = when (
                it.getInt(it.getColumnIndexOrThrow(DownloadManager.COLUMN_STATUS))
            ) {
                DownloadManager.STATUS_PENDING -> "pending"
                DownloadManager.STATUS_RUNNING -> "running"
                DownloadManager.STATUS_PAUSED -> "paused"
                DownloadManager.STATUS_SUCCESSFUL -> "successful"
                DownloadManager.STATUS_FAILED -> "failed"
                else -> throw IllegalStateException("Unknown update download status")
            }

            return mapOf(
                "status" to status,
                "downloadedBytes" to it.getLong(
                    it.getColumnIndexOrThrow(DownloadManager.COLUMN_BYTES_DOWNLOADED_SO_FAR)
                ),
                "totalBytes" to it.getLong(
                    it.getColumnIndexOrThrow(DownloadManager.COLUMN_TOTAL_SIZE_BYTES)
                ),
                "reason" to it.getInt(
                    it.getColumnIndexOrThrow(DownloadManager.COLUMN_REASON)
                )
            )
        }
    }

    private fun installApkUpdate(id: Long): Boolean {
        if (
            Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
            !packageManager.canRequestPackageInstalls()
        ) {
            startActivity(
                Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:$packageName")
                )
            )
            return false
        }

        val manager = getSystemService(DOWNLOAD_SERVICE) as DownloadManager
        val apkUri = manager.getUriForDownloadedFile(id)
            ?: throw IllegalStateException("The completed APK is unavailable")
        val installIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(apkUri, apkMimeType)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        if (installIntent.resolveActivity(packageManager) == null) {
            throw IllegalStateException("No Android package installer is available")
        }
        startActivity(installIntent)
        return true
    }

    private inline fun <T> runNative(
        result: MethodChannel.Result,
        errorCode: String,
        operation: () -> T
    ) {
        try {
            result.success(operation())
        } catch (error: Exception) {
            result.error(errorCode, error.message ?: "Android update operation failed", null)
        }
    }
}
