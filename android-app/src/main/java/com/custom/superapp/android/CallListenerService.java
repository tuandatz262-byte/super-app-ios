package com.custom.superapp.android;

import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.app.Service;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;
import android.content.pm.ServiceInfo;
import android.media.AudioAttributes;
import android.media.RingtoneManager;
import android.os.Build;
import android.os.IBinder;
import android.os.PowerManager;

import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;

/**
 * Dịch vụ lắng nghe cuộc gọi nền 24/7 cho Android (giống Messenger / Zalo):
 * - Hoạt động cả khi đã thoát SuperApp, chuyển app khác hoặc khoá màn hình!
 * - Khi có cuộc gọi đến: bật sáng màn hình + đổ chuông + rung + hiện thông báo toàn màn hình (Full-Screen Intent)
 *   kèm nút "✓ Chấp nhận" & "✕ Từ chối" ngay trên màn hình khoá / thanh thông báo!
 */
public final class CallListenerService extends Service {
    public static final String CHANNEL_BG_ID = "superapp_call_listener_bg";
    public static final String CHANNEL_INCOMING_ID = "superapp_incoming_call_v2";
    public static final int NOTIF_BG_ID = 2026;
    public static final int NOTIF_INCOMING_ID = 2028;

    public static final String EXTRA_INCOMING_JSON = "superapp_incoming_json";
    public static final String EXTRA_CALL_ACTION = "superapp_call_action"; // "show" | "accept"

    public static volatile boolean isAppInForeground = false;
    public static volatile boolean isCallActiveInUi = false;
    public static volatile String lastAlertedCallId = "";
    private static volatile SoundEngine bgSound;

    private volatile boolean running = false;
    private Thread pollThread;
    private String apiBaseUrl;

    public static void start(Context ctx) {
        try {
            SharedPreferences prefs = ctx.getApplicationContext().getSharedPreferences("superapp_vn_prefs", MODE_PRIVATE);
            String tok = prefs.getString("auth_token", "");
            if (tok == null || tok.isEmpty()) return;
            Intent intent = new Intent(ctx.getApplicationContext(), CallListenerService.class);
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                ctx.getApplicationContext().startForegroundService(intent);
            } else {
                ctx.getApplicationContext().startService(intent);
            }
        } catch (Throwable ignored) {}
    }

    public static void stop(Context ctx) {
        clearIncomingAlert(ctx);
        try {
            ctx.getApplicationContext().stopService(new Intent(ctx.getApplicationContext(), CallListenerService.class));
        } catch (Throwable ignored) {}
    }

    public static void clearIncomingAlert(Context ctx) {
        if (bgSound != null) {
            try {
                bgSound.stopLooping();
            } catch (Throwable ignored) {}
        }
        try {
            NotificationManager nm = (NotificationManager) ctx.getApplicationContext().getSystemService(NOTIFICATION_SERVICE);
            if (nm != null) nm.cancel(NOTIF_INCOMING_ID);
        } catch (Throwable ignored) {}
    }

    @Override
    public void onCreate() {
        super.onCreate();
        apiBaseUrl = RustCoreBridge.getApiBaseUrl().replaceAll("[/ ]+$", "");
        if (bgSound == null) {
            bgSound = new SoundEngine(getApplicationContext());
        }
        ensureChannels();
    }

    @Override
    public int onStartCommand(Intent intent, int flags, int startId) {
        ensureChannels();
        Notification bgNotif = buildSilentServiceNotification();
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(NOTIF_BG_ID, bgNotif, ServiceInfo.FOREGROUND_SERVICE_TYPE_REMOTE_MESSAGING);
        } else {
            startForeground(NOTIF_BG_ID, bgNotif);
        }

        if (!running) {
            running = true;
            pollThread = new Thread(this::pollLoop, "SuperApp-BgCallListener");
            pollThread.setDaemon(true);
            pollThread.start();
        }
        return START_STICKY;
    }

    private void pollLoop() {
        SharedPreferences prefs = getApplicationContext().getSharedPreferences("superapp_vn_prefs", MODE_PRIVATE);
        while (running) {
            try {
                String token = prefs.getString("auth_token", "");
                if (token == null || token.isEmpty()) {
                    Thread.sleep(5000);
                    continue;
                }

                // Khi app đang mở trước mặt hoặc đang gọi -> MainActivity tự xử lý, dịch vụ chỉ ngủ nhẹ 2s
                if (isAppInForeground || isCallActiveInUi) {
                    Thread.sleep(2000);
                    continue;
                }

                JSONObject resp = httpJson("GET", "/calls/poll", token, null);
                if (resp != null) {
                    JSONObject inc = resp.optJSONObject("incoming_call");
                    if (inc != null) {
                        String cid = inc.optString("call_id", "");
                        if (!cid.isEmpty() && !cid.equals(lastAlertedCallId)) {
                            lastAlertedCallId = cid;
                            triggerBackgroundIncomingCall(inc, token);
                        }
                    }
                }
            } catch (InterruptedException e) {
                break;
            } catch (Throwable ignored) {}

            try {
                Thread.sleep(2000);
            } catch (InterruptedException e) {
                break;
            }
        }
    }

    private void triggerBackgroundIncomingCall(JSONObject incomingJson, String token) {
        final String cid = incomingJson.optString("call_id", "");
        final String callerName = incomingJson.optString("caller_name", "Bạn bè");
        final boolean isVideo = incomingJson.optBoolean("is_video", false);
        final boolean isGaming = incomingJson.optBoolean("is_gaming_mode", false);

        // 1. Giữ CPU thức ngắn 12 giây để chuông & thông báo nổ ngay lập tức dù màn hình đang khoá
        PowerManager.WakeLock wl = null;
        try {
            PowerManager pm = (PowerManager) getSystemService(POWER_SERVICE);
            if (pm != null) {
                wl = pm.newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "SuperApp:IncomingCall");
                wl.acquire(12_000L);
            }
        } catch (Throwable ignored) {}

        // 2. Phát chuông & rung trực tiếp từ dịch vụ nền!
        if (bgSound != null) {
            bgSound.startIncomingRingtone();
        }

        // 3. Đẩy Thông báo Cuộc Gọi Toàn Màn Hình (Full-Screen Intent + nút Chấp nhận / Từ chối)
        postIncomingCallNotification(incomingJson, cid, callerName, isVideo, isGaming);

        // 4. Theo dõi trạng thái cuộc gọi: nếu người gọi huỷ máy -> dừng chuông & tắt thông báo ngay!
        while (running && cid.equals(lastAlertedCallId) && !isAppInForeground && !isCallActiveInUi) {
            try {
                Thread.sleep(1300);
                JSONObject syncBody = new JSONObject();
                syncBody.put("call_id", cid);
                syncBody.put("sync_mode", "audio");
                JSONObject syncResp = httpJson("POST", "/calls/sync", token, syncBody);
                if (syncResp != null && !"ringing".equals(syncResp.optString("status", ""))) {
                    clearIncomingAlert(this);
                    break;
                }
            } catch (InterruptedException e) {
                break;
            } catch (Throwable ignored) {}
        }

        if (wl != null && wl.isHeld()) {
            try { wl.release(); } catch (Throwable ignored) {}
        }
    }

    private void postIncomingCallNotification(
            JSONObject incomingJson,
            String callId,
            String callerName,
            boolean isVideo,
            boolean isGaming
    ) {
        try {
            NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
            if (nm == null) return;
            ensureChannels();

            int piFlags = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                    ? PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT
                    : PendingIntent.FLAG_UPDATE_CURRENT;

            // Intent mở màn hình Cuộc gọi đến toàn màn hình (khi màn hình khoá tự bật lên!)
            Intent showIntent = new Intent(this, MainActivity.class);
            showIntent.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            showIntent.putExtra(EXTRA_INCOMING_JSON, incomingJson.toString());
            showIntent.putExtra(EXTRA_CALL_ACTION, "show");
            PendingIntent fullScreenPi = PendingIntent.getActivity(this, 3001, showIntent, piFlags);

            // Nút "✓ Chấp nhận" ngay trên thông báo / màn hình khoá
            Intent acceptIntent = new Intent(this, MainActivity.class);
            acceptIntent.setFlags(Intent.FLAG_ACTIVITY_NEW_TASK | Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            acceptIntent.putExtra(EXTRA_INCOMING_JSON, incomingJson.toString());
            acceptIntent.putExtra(EXTRA_CALL_ACTION, "accept");
            PendingIntent acceptPi = PendingIntent.getActivity(this, 3002, acceptIntent, piFlags);

            // Nút "✕ Từ chối" xử lý trực tiếp không cần mở app!
            Intent declineIntent = new Intent(this, CallActionReceiver.class);
            declineIntent.setAction(CallActionReceiver.ACTION_DECLINE_CALL);
            declineIntent.putExtra("call_id", callId);
            PendingIntent declinePi = PendingIntent.getBroadcast(this, 3003, declineIntent, piFlags);

            String subtitle = isGaming
                    ? "Gaming Voice Squad đang gọi · Bấm Chấp nhận hoặc Từ chối"
                    : (isVideo ? "Cuộc gọi Video HD đến · Bấm Chấp nhận hoặc Từ chối" : "Cuộc gọi Thoại đến · Bấm Chấp nhận hoặc Từ chối");

            Notification.Action acceptAction = new Notification.Action.Builder(
                    android.R.drawable.sym_call_incoming,
                    "✓ Chấp nhận",
                    acceptPi
            ).build();
            Notification.Action declineAction = new Notification.Action.Builder(
                    android.R.drawable.ic_menu_close_clear_cancel,
                    "✕ Từ chối",
                    declinePi
            ).build();

            Notification notif = new Notification.Builder(this, CHANNEL_INCOMING_ID)
                    .setContentTitle("📞 " + callerName + " đang gọi...")
                    .setContentText(subtitle)
                    .setSmallIcon(android.R.drawable.sym_call_incoming)
                    .setCategory(Notification.CATEGORY_CALL)
                    .setVisibility(Notification.VISIBILITY_PUBLIC)
                    .setOngoing(true)
                    .setAutoCancel(true)
                    .setContentIntent(fullScreenPi)
                    .setFullScreenIntent(fullScreenPi, true)
                    .addAction(declineAction)
                    .addAction(acceptAction)
                    .build();

            nm.notify(NOTIF_INCOMING_ID, notif);
        } catch (Throwable ignored) {}
    }

    private Notification buildSilentServiceNotification() {
        Intent open = new Intent(this, MainActivity.class);
        open.setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
        int flags = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                ? PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT
                : PendingIntent.FLAG_UPDATE_CURRENT;
        PendingIntent pi = PendingIntent.getActivity(this, 2026, open, flags);

        return new Notification.Builder(this, CHANNEL_BG_ID)
                .setContentTitle("SuperApp VN · Sẵn sàng nhận cuộc gọi")
                .setContentText("Đang lắng nghe cuộc gọi đến từ bạn bè 24/7")
                .setSmallIcon(android.R.drawable.sym_action_call)
                .setOngoing(true)
                .setContentIntent(pi)
                .build();
    }

    private void ensureChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return;
        NotificationManager nm = (NotificationManager) getSystemService(NOTIFICATION_SERVICE);
        if (nm == null) return;

        if (nm.getNotificationChannel(CHANNEL_BG_ID) == null) {
            NotificationChannel bg = new NotificationChannel(
                    CHANNEL_BG_ID,
                    "Trạng thái kết nối cuộc gọi SuperApp",
                    NotificationManager.IMPORTANCE_MIN
            );
            bg.setShowBadge(false);
            bg.setSound(null, null);
            nm.createNotificationChannel(bg);
        }

        if (nm.getNotificationChannel(CHANNEL_INCOMING_ID) == null) {
            NotificationChannel inc = new NotificationChannel(
                    CHANNEL_INCOMING_ID,
                    "Cuộc gọi đến SuperApp VN",
                    NotificationManager.IMPORTANCE_HIGH
            );
            inc.enableVibration(true);
            inc.setVibrationPattern(new long[]{0, 400, 300, 400});
            inc.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
            inc.setBypassDnd(true);
            AudioAttributes aa = new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build();
            inc.setSound(RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE), aa);
            nm.createNotificationChannel(inc);
        }
    }

    private JSONObject httpJson(String method, String route, String token, JSONObject body) {
        HttpURLConnection conn = null;
        try {
            String url = apiBaseUrl + "/index.php?route=" + URLEncoder.encode(route, "UTF-8");
            conn = (HttpURLConnection) new URL(url).openConnection();
            conn.setRequestMethod(method);
            conn.setConnectTimeout(6000);
            conn.setReadTimeout(6000);
            conn.setRequestProperty("Accept", "application/json");
            conn.setRequestProperty("Authorization", "Bearer " + token);
            if (body != null) {
                conn.setDoOutput(true);
                conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                byte[] bytes = body.toString().getBytes(StandardCharsets.UTF_8);
                try (OutputStream os = conn.getOutputStream()) {
                    os.write(bytes);
                }
            }
            int code = conn.getResponseCode();
            InputStream is = (code >= 200 && code < 400) ? conn.getInputStream() : conn.getErrorStream();
            if (is == null) return null;
            StringBuilder sb = new StringBuilder();
            try (BufferedReader br = new BufferedReader(new InputStreamReader(is, StandardCharsets.UTF_8))) {
                String line;
                while ((line = br.readLine()) != null) sb.append(line);
            }
            return new JSONObject(sb.toString());
        } catch (Throwable ignored) {
            return null;
        } finally {
            if (conn != null) conn.disconnect();
        }
    }

    @Override
    public void onDestroy() {
        running = false;
        if (pollThread != null) {
            pollThread.interrupt();
            pollThread = null;
        }
        clearIncomingAlert(this);
        super.onDestroy();
    }

    @Override
    public IBinder onBind(Intent intent) {
        return null;
    }
}
