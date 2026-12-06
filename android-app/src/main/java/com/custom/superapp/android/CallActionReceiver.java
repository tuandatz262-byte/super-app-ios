package com.custom.superapp.android;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;
import android.content.SharedPreferences;

import org.json.JSONObject;

import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;

/**
 * Xử lý bấm nút "✕ Từ chối" trực tiếp ngay trên thanh thông báo / màn hình khoá Android mà không cần mở app!
 */
public final class CallActionReceiver extends BroadcastReceiver {
    public static final String ACTION_DECLINE_CALL = "com.custom.superapp.android.ACTION_DECLINE_CALL";

    @Override
    public void onReceive(Context context, Intent intent) {
        if (intent == null || !ACTION_DECLINE_CALL.equals(intent.getAction())) return;
        final String callId = intent.getStringExtra("call_id");
        CallListenerService.clearIncomingAlert(context);
        if (callId == null || callId.isEmpty()) return;

        final Context appCtx = context.getApplicationContext();
        final PendingResult pr = goAsync();
        new Thread(() -> {
            HttpURLConnection conn = null;
            try {
                SharedPreferences prefs = appCtx.getSharedPreferences("superapp_vn_prefs", Context.MODE_PRIVATE);
                String token = prefs.getString("auth_token", "");
                if (token != null && !token.isEmpty()) {
                    String base = RustCoreBridge.getApiBaseUrl().replaceAll("[/ ]+$", "");
                    String url = base + "/index.php?route=" + URLEncoder.encode("/calls/signal", "UTF-8");
                    conn = (HttpURLConnection) new URL(url).openConnection();
                    conn.setRequestMethod("POST");
                    conn.setConnectTimeout(6000);
                    conn.setReadTimeout(6000);
                    conn.setDoOutput(true);
                    conn.setRequestProperty("Authorization", "Bearer " + token);
                    conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
                    JSONObject body = new JSONObject();
                    body.put("action", "declined");
                    body.put("call_id", callId);
                    try (OutputStream os = conn.getOutputStream()) {
                        os.write(body.toString().getBytes(StandardCharsets.UTF_8));
                    }
                    conn.getResponseCode();
                }
            } catch (Throwable ignored) {
            } finally {
                if (conn != null) conn.disconnect();
                pr.finish();
            }
        }, "SuperApp-DeclineCall").start();
    }
}
