package com.custom.superapp.android;

import android.content.BroadcastReceiver;
import android.content.Context;
import android.content.Intent;

/**
 * Tự động khởi động lại dịch vụ lắng nghe cuộc gọi 24/7 sau khi khởi động lại máy hoặc cập nhật SuperApp.
 */
public final class BootReceiver extends BroadcastReceiver {
    @Override
    public void onReceive(Context context, Intent intent) {
        if (context == null || intent == null) return;
        String action = intent.getAction();
        if (Intent.ACTION_BOOT_COMPLETED.equals(action) || Intent.ACTION_MY_PACKAGE_REPLACED.equals(action)) {
            CallListenerService.start(context);
        }
    }
}
