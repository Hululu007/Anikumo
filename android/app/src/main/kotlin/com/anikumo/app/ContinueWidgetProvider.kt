package com.anikumo.app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.BitmapFactory
import android.net.Uri
import android.view.View
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider
import java.io.File

/**
 * Batch 276 (#61): the "继续观看" home-screen widget.
 * Data is published from Dart (HomeWidgetPublisher)
 * into the plugin's shared preferences; this provider
 * only renders it.
 *
 * Batch 298 (#9): cover image, progress bar (hidden
 * when the zone stores no total, hw_progress = -1) and
 * a tap deep link (anikumo://continue) that opens the
 * work itself instead of just the app.
 */
class ContinueWidgetProvider : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val title = widgetData.getString("hw_title", null) ?: "Anikumo"
        val subtitle = widgetData.getString("hw_subtitle", null) ?: ""
        val progress = widgetData.getInt("hw_progress", -1)
        val coverPath = widgetData.getString("hw_cover_path", null) ?: ""
        val deepLink = widgetData.getString("hw_deep_link", null)
            ?: "anikumo://continue"
        val launchIntent = Intent(Intent.ACTION_VIEW, Uri.parse(deepLink)).apply {
            setPackage(context.packageName)
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val pendingIntent = PendingIntent.getActivity(
            context,
            0,
            launchIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val coverBitmap = decodeCover(coverPath)
        for (id in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.continue_widget)
            views.setTextViewText(R.id.hw_title, title)
            views.setTextViewText(R.id.hw_subtitle, subtitle)
            if (coverBitmap != null) {
                views.setImageViewBitmap(R.id.hw_cover, coverBitmap)
                views.setViewVisibility(R.id.hw_cover, View.VISIBLE)
            } else {
                views.setViewVisibility(R.id.hw_cover, View.GONE)
            }
            if (progress in 0..100) {
                views.setProgressBar(R.id.hw_progress, 100, progress, false)
                views.setViewVisibility(R.id.hw_progress, View.VISIBLE)
            } else {
                views.setViewVisibility(R.id.hw_progress, View.GONE)
            }
            views.setOnClickPendingIntent(R.id.hw_root, pendingIntent)
            appWidgetManager.updateAppWidget(id, views)
        }
    }

    /** Downsampled decode so a large cover never blows
     * the RemoteViews bitmap budget. */
    private fun decodeCover(path: String): android.graphics.Bitmap? {
        if (path.isEmpty()) return null
        val file = File(path)
        if (!file.exists() || file.length() == 0L) return null
        return try {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeFile(path, bounds)
            var sample = 1
            while (bounds.outWidth / sample > 256 || bounds.outHeight / sample > 256) {
                sample *= 2
            }
            val options = BitmapFactory.Options().apply { inSampleSize = sample }
            BitmapFactory.decodeFile(path, options)
        } catch (_: Exception) {
            null
        }
    }
}
