package com.custom.superapp.android;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.pm.ServiceInfo;
import android.os.Build;
import android.os.Handler;
import android.os.IBinder;
import android.os.Looper;

/**
 * Dịch vụ nền bắt buộc cho MediaProjection trên Android 10–15 (targetSdkVersion 35).
 * Cho phép chia sẻ toàn bộ màn hình điện thoại Android ngay cả khi chuyển sang ứng dụng khác!
 */
public final class ScreenShareService extends Service {
    private static final String CHANNEL_ID = "superapp_screenshare";
    private static final int NOTIF_ID = 2027;

    private static volatile Runnable pendingReadyCallback;
    private static final Handler mainHandler = new Handler(Looper.getMainLooper());

    public static void start(Context ctx, Runnable onForegroundReady) {
        pendingReadyCallback = onForegroundReady;
        Intent intent = new Intent(ctx, ScreenShareService.class);
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            ctx.startForegroundService(intent);
        } else {
            ctx.startService(intent);
        }
    }

    public static void stop(Context ctx) {
        pendingReadyCallback = null;
        try {
            ctx.stopService(new Intent(ctx, ScreenShareService.class));
        } catch (Throwable ignored) {}
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        createChannel();

        Intent openApp = new Intent(this, MainActivity.class);
        openApp.setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        int piFlags = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                ? PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT
                : PendingIntent.FLAG_UPDATE_CURRENT;
        PendingIntent pi = PendingIntent.getActivity(this, 2027, openApp, piFlags);

        Notification notif = new Notification.Builder(this, CHANNEL_ID)
                .setContentTitle("SuperApp VN · Đang chia sẻ màn hình")
                .setContentText("Màn hình của bạn đang phát trực tiếp trong cuộc gọi · Chạm để quay lại")
                .setSmallIcon(android.R.drawable.ic_menu_share)
                .setOngoing(true)
                .setContentIntent(pi)
                .build();

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION);
        } else {
            startForeground(NOTIF_ID, notif);
        }

        Runnable cb = pendingReadyCallback;
        pendingReadyCallback = null;
        if (cb != null) {
            mainHandler.post(cb);
        }
        return START_NOT_STICKY;
    }

    private void createChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
            if (nm != null && nm.getNotificationChannel(CHANNEL_ID) == null) {
                NotificationChannel ch = new NotificationChannel(
                        CHANNEL_ID,
                        "Chia sẻ màn hình cuộc gọi",
                        NotificationManager.IMPORTANCE_LOW
                );
                ch.setDescription("Giữ luồng chia sẻ màn hình hoạt động ổn định trong cuộc gọi SuperApp VN");
                nm.createNotificationChannel(ch);
            }
        }
    }

    @Override
    public void onDestroy() {
        stopForeground(true);
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
