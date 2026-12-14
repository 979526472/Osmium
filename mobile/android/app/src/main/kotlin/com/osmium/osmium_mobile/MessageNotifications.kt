package com.osmium.osmium_mobile

import android.Manifest
import android.app.Activity
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.os.Build
import androidx.core.app.NotificationCompat

internal class MessageNotifications(private val activity: Activity) {
    private data class Message(val id: Long, val title: String, val preview: String, val channelName: String)

    private var pending: Message? = null
    private var requesting = false

    fun post(id: Long, title: String, preview: String, channelName: String) {
        val message = Message(id, title, preview, channelName)
        if (!hasPermission()) {
            pending = message
            requestWhenVisible()
            return
        }
        show(message)
    }

    fun dismiss(id: Long) {
        if (pending?.id == id) pending = null
        activity.getSystemService(NotificationManager::class.java)?.cancel("osmium.message.$id", 0)
    }

    fun onPermissionResult(requestCode: Int) {
        if (requestCode != PERMISSION_REQUEST) return
        requesting = false
        val message = pending ?: return
        pending = null
        if (hasPermission()) show(message)
    }

    fun requestWhenVisible() {
        val message = pending ?: return
        if (hasPermission()) {
            pending = null
            show(message)
            return
        }
        if (requesting || activity.isFinishing || !activity.hasWindowFocus()) return
        val state = activity.getSharedPreferences("osmium_message_notifications", Context.MODE_PRIVATE)
        if (state.getBoolean("requested", false)) {
            pending = null
            return
        }
        requesting = true
        state.edit().putBoolean("requested", true).apply()
        activity.requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), PERMISSION_REQUEST)
    }

    private fun hasPermission(): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            activity.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED

    private fun show(message: Message) {
        val manager = activity.getSystemService(NotificationManager::class.java) ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            manager.createNotificationChannel(
                NotificationChannel(CHANNEL_ID, message.channelName, NotificationManager.IMPORTANCE_HIGH)
            )
        }
        val open = Intent(activity, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        val onClick = PendingIntent.getActivity(activity, 0, open, PendingIntent.FLAG_IMMUTABLE)
        val notification = NotificationCompat.Builder(activity, CHANNEL_ID)
            .setSmallIcon(android.R.drawable.ic_dialog_email)
            .setContentTitle(message.title)
            .setContentText(message.preview)
            .setStyle(NotificationCompat.BigTextStyle().bigText(message.preview))
            .setContentIntent(onClick)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setAutoCancel(true)
            .build()
        try {
            manager.notify("osmium.message.${message.id}", 0, notification)
        } catch (_: SecurityException) {
        }
    }

    companion object {
        private const val CHANNEL_ID = "osmium_messages"
        private const val PERMISSION_REQUEST = 6361
    }
}
