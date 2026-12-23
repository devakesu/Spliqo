package com.devakesu.apps.spliqo

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.drawable.BitmapDrawable
import android.graphics.drawable.Drawable
import android.net.Uri
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.view.View
import android.widget.RemoteViews
import androidx.core.app.ActivityCompat
import androidx.core.app.NotificationCompat
import androidx.core.content.ContextCompat
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

class MainActivity : FlutterActivity() {
    private val channelName = "com.devakesu.apps.spliqo/payment_assist"
    private val notifChannelId = "spliqo_payment_assist"
    private val notifPermissionRequestCode = 9412

    private val backgroundExecutor = Executors.newSingleThreadExecutor()
    private val mainHandler = Handler(Looper.getMainLooper())

    private var pendingNotificationArgs: PendingNotifArgs? = null
    private var pendingNotificationResult: MethodChannel.Result? = null

    private data class PendingNotifArgs(
        val sessionId: String,
        val headerLabel: String,
        val formattedAmount: String,
        val subtitle: String,
    )

    private val preferredPackages = listOf(
        "com.google.android.apps.nbu.paisa.user",
        "com.phonepe.app",
        "net.one97.paytm",
        "in.org.npci.upiapp",
        "com.dreamplug.androidapp",
        "in.amazon.mShop.android.shopping",
        "com.whatsapp",
        "com.whatsapp.w4b",
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getInstalledUpiApps" -> {
                        backgroundExecutor.execute {
                            val apps = queryInstalledUpiApps()
                            mainHandler.post { result.success(apps) }
                        }
                    }

                    "launchUpiApp" -> {
                        val packageName = call.argument<String>("id")
                        if (packageName.isNullOrBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        result.success(launchAppHomeScreen(packageName))
                    }

                    "showPaymentNotification" -> {
                        val sessionId = call.argument<String>("sessionId") ?: ""
                        val headerLabel = call.argument<String>("headerLabel") ?: ""
                        val formattedAmount = call.argument<String>("formattedAmount") ?: ""
                        val subtitle = call.argument<String>("subtitle") ?: ""
                        if (sessionId.isBlank() || formattedAmount.isBlank()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        val args = PendingNotifArgs(
                            sessionId = sessionId,
                            headerLabel = headerLabel,
                            formattedAmount = formattedAmount,
                            subtitle = subtitle,
                        )
                        handleShowPaymentNotification(args, result)
                    }

                    "cancelPaymentNotification" -> {
                        val sessionId = call.argument<String>("sessionId") ?: ""
                        if (sessionId.isNotBlank()) {
                            cancelPaymentNotification(sessionId)
                        }
                        result.success(null)
                    }

                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        backgroundExecutor.shutdownNow()
        super.onDestroy()
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != notifPermissionRequestCode) {
            return
        }
        val granted = grantResults.isNotEmpty() &&
            grantResults[0] == PackageManager.PERMISSION_GRANTED
        val args = pendingNotificationArgs
        val pendingResult = pendingNotificationResult
        pendingNotificationArgs = null
        pendingNotificationResult = null
        if (granted && args != null) {
            postPaymentNotification(args)
            pendingResult?.success(true)
        } else {
            pendingResult?.success(false)
        }
    }

    private fun queryInstalledUpiApps(): List<Map<String, Any>> {
        val pm = packageManager
        val intent = Intent(Intent.ACTION_VIEW, Uri.parse("upi://pay"))
        val resolveInfos = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            pm.queryIntentActivities(intent, PackageManager.ResolveInfoFlags.of(0L))
        } else {
            @Suppress("DEPRECATION")
            pm.queryIntentActivities(intent, 0)
        }

        val seenPackages = HashSet<String>()
        val results = ArrayList<Map<String, Any>>()

        for (info in resolveInfos) {
            val activityInfo = info.activityInfo ?: continue
            val pkg = activityInfo.packageName ?: continue
            if (!seenPackages.add(pkg)) {
                continue
            }
            val label = info.loadLabel(pm)?.toString()?.trim().orEmpty()
            if (label.isEmpty()) {
                continue
            }
            val iconBytes = try {
                drawableToPngBytes(info.loadIcon(pm), 96)
            } catch (_: Exception) {
                ByteArray(0)
            }
            results.add(
                mapOf(
                    "id" to pkg,
                    "name" to label,
                    "iconBytes" to iconBytes,
                ),
            )
        }

        return results.sortedWith(
            compareBy<Map<String, Any>>(
                { item ->
                    val idx = preferredPackages.indexOf(item["id"] as String)
                    if (idx >= 0) idx else Int.MAX_VALUE
                },
                { item -> (item["name"] as String).lowercase() },
            ),
        )
    }

    private fun drawableToPngBytes(drawable: Drawable, sizePx: Int): ByteArray {
        val bitmap = if (drawable is BitmapDrawable && drawable.bitmap != null) {
            Bitmap.createScaledBitmap(drawable.bitmap, sizePx, sizePx, true)
        } else {
            val created = Bitmap.createBitmap(sizePx, sizePx, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(created)
            drawable.setBounds(0, 0, canvas.width, canvas.height)
            drawable.draw(canvas)
            created
        }
        val stream = ByteArrayOutputStream()
        bitmap.compress(Bitmap.CompressFormat.PNG, 90, stream)
        return stream.toByteArray()
    }

    // SECURITY: Always launch the UPI app's home screen only. Never construct or
    // fire a P2P upi://pay deep link (blocked by NPCI for unverified P2P flows).
    private fun launchAppHomeScreen(packageName: String): Boolean {
        val launchIntent = packageManager.getLaunchIntentForPackage(packageName) ?: return false
        launchIntent.addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        return try {
            startActivity(launchIntent)
            true
        } catch (_: Exception) {
            false
        }
    }

    private fun handleShowPaymentNotification(
        args: PendingNotifArgs,
        result: MethodChannel.Result,
    ) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val granted = ContextCompat.checkSelfPermission(
                this,
                Manifest.permission.POST_NOTIFICATIONS,
            ) == PackageManager.PERMISSION_GRANTED
            if (!granted) {
                pendingNotificationResult?.success(false)
                pendingNotificationArgs = args
                pendingNotificationResult = result
                ActivityCompat.requestPermissions(
                    this,
                    arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                    notifPermissionRequestCode,
                )
                return
            }
        }
        postPaymentNotification(args)
        result.success(true)
    }

    private fun ensureNotificationChannel(manager: NotificationManager) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                notifChannelId,
                "Payment Assist",
                NotificationManager.IMPORTANCE_HIGH,
            ).apply {
                description = "Pinned payment amount reminder while switching to a UPI app."
                lockscreenVisibility = Notification.VISIBILITY_PRIVATE
                enableVibration(true)
                setShowBadge(true)
            }
            manager.createNotificationChannel(channel)
        }
    }

    // Parses "PAY TO @DEVA.KESU • REF SPL-A31F9C" into clean display title + ref label.
    private fun parseHeaderParts(headerLabel: String): Pair<String, String> {
        val parts = headerLabel.split("•", limit = 2).map { it.trim() }
        val rawTitle = parts.firstOrNull().orEmpty()
        val refLabel = if (parts.size > 1) parts[1] else ""
        val displayTitle = when {
            rawTitle.equals("PAY RESTAURANT", ignoreCase = true) -> "Pay restaurant"
            rawTitle.startsWith("PAY TO ", ignoreCase = true) -> {
                val payee = rawTitle.substring(7).trim()
                if (payee.isNotEmpty()) "Pay to $payee" else "Pay host"
            }
            rawTitle.isNotEmpty() -> rawTitle
            else -> "Pay split share"
        }
        return displayTitle to refLabel
    }

    // SECURITY: Callers pass headerLabel, formattedAmount, and subtitle only —
    // never raw UPI VPAs or phone numbers. Lock-screen publicVersion redacts amount.
    private fun postPaymentNotification(args: PendingNotifArgs) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        ensureNotificationChannel(manager)

        val (displayTitle, refLabel) = parseHeaderParts(args.headerLabel)
        val shortRef = refLabel.removePrefix("REF").trim()
        val collapsedSubtitle = if (shortRef.isNotEmpty()) {
            "$shortRef · ${args.subtitle}"
        } else {
            args.subtitle
        }

        val collapsedViews = RemoteViews(packageName, R.layout.notif_upi_collapsed).apply {
            setTextViewText(R.id.notif_collapsed_title, displayTitle)
            setTextViewText(R.id.notif_collapsed_subtitle, collapsedSubtitle)
            setTextViewText(R.id.notif_collapsed_amount, args.formattedAmount)
        }

        val expandedViews = RemoteViews(packageName, R.layout.notif_upi_expanded).apply {
            setTextViewText(R.id.notif_expanded_amount, args.formattedAmount)
            setTextViewText(R.id.notif_expanded_payee, displayTitle)
            setTextViewText(R.id.notif_expanded_subtitle, args.subtitle)
            if (refLabel.isNotEmpty()) {
                setViewVisibility(R.id.notif_expanded_ref, View.VISIBLE)
                setTextViewText(R.id.notif_expanded_ref, refLabel)
            } else {
                setViewVisibility(R.id.notif_expanded_ref, View.GONE)
            }
        }

        val reopenIntent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        val contentIntent = PendingIntent.getActivity(
            this,
            notificationIdFor(args.sessionId),
            reopenIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val brandEmerald = 0xFF047857.toInt()
        val publicVersion = NotificationCompat.Builder(this, notifChannelId)
            .setSmallIcon(R.drawable.ic_stat_spliqo)
            .setColor(brandEmerald)
            .setContentTitle("Spliqo")
            .setContentText("Payment in progress")
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .build()

        val notification = NotificationCompat.Builder(this, notifChannelId)
            .setSmallIcon(R.drawable.ic_stat_spliqo)
            .setColor(brandEmerald)
            .setStyle(NotificationCompat.DecoratedCustomViewStyle())
            .setCustomContentView(collapsedViews)
            .setCustomBigContentView(expandedViews)
            .setCustomHeadsUpContentView(collapsedViews)
            .setContentTitle("$displayTitle · ${args.formattedAmount}")
            .setContentText(collapsedSubtitle)
            .setVisibility(NotificationCompat.VISIBILITY_PRIVATE)
            .setPublicVersion(publicVersion)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setOnlyAlertOnce(true)
            .setOngoing(true)
            .setAutoCancel(false)
            .setContentIntent(contentIntent)
            .build()

        manager.notify(notificationIdFor(args.sessionId), notification)
    }

    private fun cancelPaymentNotification(sessionId: String) {
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.cancel(notificationIdFor(sessionId))
    }

    private fun notificationIdFor(sessionId: String): Int = sessionId.hashCode() and 0x7FFFFFFF
}
