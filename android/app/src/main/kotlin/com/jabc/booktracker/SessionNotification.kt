package com.jabc.booktracker

import android.annotation.SuppressLint
import android.content.Context
import android.content.SharedPreferences
import android.net.Uri
import android.util.Log
import androidx.core.app.NotificationChannelCompat
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import es.antonborri.home_widget.HomeWidgetBackgroundIntent
import es.antonborri.home_widget.HomeWidgetLaunchIntent
import es.antonborri.home_widget.HomeWidgetPlugin

/**
 * Notificación fija de la sesión de lectura: libro, cronómetro, progreso y
 * botones, también en la pantalla de bloqueo. Usa los mismos datos y acciones
 * que el widget (lib/services/home_widget_sync.dart).
 *
 * No usa los controles multimedia: la app no reproduce nada y le quitaría los
 * botones de los auriculares a la música que suene mientras se lee. En Android
 * 16 pide mostrarse como "actualización en vivo". El cronómetro lo mueve el
 * sistema, así que no hace falta un servicio en segundo plano.
 */
object SessionNotification {
    private const val TAG = "SessionNotification"
    private const val CHANNEL_ID = "live_session"

    // Lejos de los identificadores de NotificationService (Dart)
    private const val NOTIFICATION_ID = 5001

    fun update(context: Context) {
        try {
            val data = HomeWidgetPlugin.getData(context)
            val manager = NotificationManagerCompat.from(context)
            if (shouldShow(data) && manager.areNotificationsEnabled()) {
                show(context, manager, data)
            } else {
                manager.cancel(NOTIFICATION_ID)
            }
        } catch (e: Exception) {
            Log.w(TAG, "No se pudo actualizar la notificación de la sesión", e)
        }
    }

    private fun shouldShow(data: SharedPreferences): Boolean {
        val bookId = data.getString("bookId", null)
        return data.getString("sessionNotification", "on") != "off" &&
            (data.getString("sessionState", "none") ?: "none") != "none" &&
            !bookId.isNullOrEmpty() &&
            data.getString("sessionBookId", null) == bookId
    }

    @SuppressLint("MissingPermission") // se comprueba en update()
    private fun show(context: Context, manager: NotificationManagerCompat, data: SharedPreferences) {
        // Importancia normal pero sin sonido ni vibración: con importancia baja
        // muchos teléfonos la ocultan en la pantalla de bloqueo
        manager.createNotificationChannel(
            NotificationChannelCompat.Builder(CHANNEL_ID, NotificationManagerCompat.IMPORTANCE_DEFAULT)
                .setName(label(data, "label_session_channel", "Sesión de lectura"))
                .setDescription(label(data, "label_session_channel_description", "Cronómetro de la sesión en curso"))
                .setSound(null, null)
                .setVibrationEnabled(false)
                .setShowBadge(false)
                .build()
        )

        val bookId = data.getString("bookId", null)
        val isRunning = data.getString("sessionState", null) == "running"
        val accumulatedMs = data.getString("sessionAccumulatedMs", null)?.toLongOrNull() ?: 0L
        val runningSinceMs = data.getString("sessionRunningSinceMs", null)?.toLongOrNull() ?: 0L
        val progress = data.getString("bookProgress", null)?.toIntOrNull()?.coerceIn(0, 100) ?: 0

        val status = if (isRunning) {
            label(data, "label_reading", "LEYENDO")
        } else {
            "${label(data, "label_paused", "EN PAUSA")} · ${formatElapsed(accumulatedMs)}"
        }
        val details = listOfNotNull(
            status,
            "$progress%",
            data.getString("pagesInfo", null)?.takeIf { it.isNotEmpty() },
            data.getString("sessionGoal", null)?.takeIf { it.isNotEmpty() },
        ).joinToString(" · ")

        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.drawable.ic_stat_reading)
            .setColor(context.getColor(R.color.session_notification))
            .setContentTitle(data.getString("bookTitle", "") ?: "")
            .setContentText(details)
            .setProgress(100, progress, false)
            .setCategory(NotificationCompat.CATEGORY_STOPWATCH)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setRequestPromotedOngoing(true)
            .setContentIntent(launch(context, "open_book", bookId))
            .addAction(
                if (isRunning) R.drawable.widget_ic_pause else R.drawable.widget_ic_play,
                if (isRunning) label(data, "label_pause", "Pausar") else label(data, "label_resume", "Reanudar"),
                HomeWidgetBackgroundIntent.getBroadcast(context, Uri.parse("booktracker://toggle_pause"))
            )
            // Abre la app en el libro con el diálogo de páginas
            .addAction(0, label(data, "label_finish", "Finalizar"), launch(context, "finish_session", bookId))

        if (isRunning && runningSinceMs > 0) {
            // Momento en el que habría empezado sin pausas
            builder.setWhen(runningSinceMs - accumulatedMs).setShowWhen(true).setUsesChronometer(true)
        } else {
            builder.setShowWhen(false)
        }
        CoverArt.load(context, data.getString("bookCover", null))?.let { builder.setLargeIcon(it.thumbnail) }

        manager.notify(NOTIFICATION_ID, builder.build())
    }

    private fun formatElapsed(ms: Long): String {
        val s = ms / 1000
        val h = s / 3600
        val mm = (s % 3600 / 60).toString()
        val ss = (s % 60).toString().padStart(2, '0')
        return if (h > 0) "$h:${mm.padStart(2, '0')}:$ss" else "$mm:$ss"
    }

    private fun label(data: SharedPreferences, key: String, fallback: String): String =
        data.getString(key, null)?.takeIf { it.isNotEmpty() } ?: fallback

    private fun launch(context: Context, host: String, bookId: String?) =
        HomeWidgetLaunchIntent.getActivity(
            context,
            MainActivity::class.java,
            Uri.parse("booktracker://$host?bookId=$bookId")
        )
}
