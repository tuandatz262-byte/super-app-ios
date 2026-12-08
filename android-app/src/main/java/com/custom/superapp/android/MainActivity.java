package com.custom.superapp.android;

import android.Manifest;
import android.app.Activity;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.media.projection.MediaProjectionManager;
import android.net.Uri;
import android.os.Build;
import android.os.Bundle;
import android.os.Handler;
import android.os.Looper;
import android.os.PowerManager;
import android.provider.Settings;
import android.view.Gravity;
import android.view.View;
import android.view.WindowInsets;
import android.view.WindowManager;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import org.json.JSONObject;

import java.util.ArrayList;
import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Màn hình chính SuperApp VN Android v2.9.0 Official — Thoại Jitter Ring-Buffer +22dB to rõ,
 * Video HD 720p & Share màn hình 960p sắc nét, Nhận cuộc gọi 24/7 khi đóng app & TikTok VN.
 */
public final class MainActivity extends Activity {
    private static final int REQ_PICK_IMAGE = 1001;
    private static final int REQ_PERMS = 1002;
    private static final int REQ_SCREEN_SHARE = 1003;

    private LocalCacheStore localStore;
    private SoundEngine sound;
    private ApiClient api;

    private FrameLayout rootContainer;
    private AuthView authView;
    private LinearLayout mainShell;
    private FrameLayout tabHost;
    private LinearLayout bottomNav;
    private CallOverlayView callOverlay;

    private ChatTabView chatTab;
    private FeedTabView feedTab;
    private TikTokTabView tiktokTab;
    private FriendsTabView friendsTab;
    private ProfileTabView profileTab;

    private final TextView[] navItems = new TextView[5];
    private int selectedTab = 0;
    private int insetTop = 0;
    private int insetBottom = 0;

    private ChatTabView.ImageCallback pendingImageCallback;
    private final Set<String> handledIncomingCalls = new HashSet<>();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    private final Runnable callPoller = new Runnable() {
        @Override
        public void run() {
            if (api != null && !api.authToken.isEmpty() && callOverlay != null
                    && !callOverlay.isInCall() && !callOverlay.hasPendingIncomingCall()) {
                api.pollIncomingCall(new ApiClient.Callback<Models.IncomingCallSignal>() {
                    @Override
                    public void onSuccess(Models.IncomingCallSignal sig) {
                        if (sig != null && handledIncomingCalls.add(sig.callId)) {
                            callOverlay.showIncomingCallPrompt(sig);
                        }
                    }
                    @Override public void onError(String message) {}
                });
            }
            mainHandler.postDelayed(this, 1800);
        }
    };

    @Override
    protected void onCreate(Bundle savedInstanceState) {
        super.onCreate(savedInstanceState);

        // Cho phép bật sáng & hiển thị đè lên màn hình khoá khi có cuộc gọi đến (giống Messenger / Zalo)!
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true);
            setTurnScreenOn(true);
        } else {
            //noinspection deprecation
            getWindow().addFlags(
                    WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED
                            | WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            );
        }

        // Edge-to-edge trong suốt thanh trạng thái cho cả Android 10..15
        getWindow().setStatusBarColor(Color.TRANSPARENT);
        getWindow().setNavigationBarColor(UiKit.BG_DARK);
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.R) {
            //noinspection deprecation
            getWindow().getDecorView().setSystemUiVisibility(
                    View.SYSTEM_UI_FLAG_LAYOUT_STABLE | View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN);
        }

        localStore = new LocalCacheStore(this);
        sound = new SoundEngine(this);
        api = new ApiClient(this, localStore);

        rootContainer = new FrameLayout(this);
        rootContainer.setBackgroundColor(UiKit.BG_DARK);
        setContentView(rootContainer);

        rootContainer.setOnApplyWindowInsetsListener((v, insets) -> {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                android.graphics.Insets sys = insets.getInsets(WindowInsets.Type.systemBars());
                insetTop = sys.top;
                insetBottom = sys.bottom;
            } else {
                //noinspection deprecation
                insetTop = insets.getSystemWindowInsetTop();
                //noinspection deprecation
                insetBottom = insets.getSystemWindowInsetBottom();
            }
            applySystemInsets();
            return insets;
        });

        buildMainShell();
        buildAuthView();

        callOverlay = new CallOverlayView(this, api, localStore, sound, inCall -> {
            if (tiktokTab != null && selectedTab == 2) {
                tiktokTab.setTabActive(!inCall);
            }
        });
        callOverlay.setScreenShareHost(new CallOverlayView.ScreenShareHost() {
            @Override
            public void requestScreenShare() {
                launchScreenShareConsent();
            }

            @Override
            public void stopScreenShareService() {
                ScreenShareService.stop(MainActivity.this);
            }
        });
        rootContainer.addView(callOverlay, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));

        syncAuthGate();
        requestEssentialPermissions();
        mainHandler.postDelayed(callPoller, 1800);
        handleIncomingCallIntent(getIntent());
    }

    @Override
    protected void onNewIntent(Intent intent) {
        super.onNewIntent(intent);
        setIntent(intent);
        handleIncomingCallIntent(intent);
    }

    private void handleIncomingCallIntent(Intent intent) {
        if (intent == null || callOverlay == null) return;
        String jsonStr = intent.getStringExtra(CallListenerService.EXTRA_INCOMING_JSON);
        String action = intent.getStringExtra(CallListenerService.EXTRA_CALL_ACTION);
        if (jsonStr == null || jsonStr.isEmpty()) return;

        // Xoá extra để không kích hoạt lại khi xoay màn hình
        intent.removeExtra(CallListenerService.EXTRA_INCOMING_JSON);
        intent.removeExtra(CallListenerService.EXTRA_CALL_ACTION);
        CallListenerService.clearIncomingAlert(this);

        try {
            Models.IncomingCallSignal sig = Models.IncomingCallSignal.fromJson(new JSONObject(jsonStr));
            if (sig != null) {
                handledIncomingCalls.add(sig.callId);
                if ("accept".equals(action)) {
                    callOverlay.acceptIncomingCallDirectly(sig);
                } else {
                    callOverlay.showIncomingCallPrompt(sig);
                }
            }
        } catch (Throwable ignored) {}
    }

    private void buildAuthView() {
        authView = new AuthView(this, api, () -> {
            syncAuthGate();
            refreshAllTabs();
        });
        rootContainer.addView(authView, new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT));
    }

    private void buildMainShell() {
        mainShell = new LinearLayout(this);
        mainShell.setOrientation(LinearLayout.VERTICAL);
        mainShell.setBackgroundColor(UiKit.BG_DARK);

        tabHost = new FrameLayout(this);
        mainShell.addView(tabHost, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, 0, 1f));

        ChatTabView.HostActions sharedHost = new ChatTabView.HostActions() {
            @Override
            public void pickImage(ChatTabView.ImageCallback cb) {
                launchImagePicker(cb);
            }

            @Override
            public void startCall(String chatId, String targetName, String calleeUserId, boolean video, boolean gaming) {
                callOverlay.startOutgoingCall(chatId, targetName, calleeUserId, video, gaming);
            }
        };

        chatTab = new ChatTabView(this, api, localStore, sound, sharedHost);
        feedTab = new FeedTabView(this, api, localStore, sound, sharedHost);
        tiktokTab = new TikTokTabView(this, api, localStore, sound);
        friendsTab = new FriendsTabView(this, api, localStore, new FriendsTabView.FriendActions() {
            @Override
            public void onOpenDmChat(String chatId) {
                selectTab(0);
                chatTab.openChatById(chatId);
            }

            @Override
            public void onStartCall(String chatId, String targetName, String peerUserId, boolean video) {
                callOverlay.startOutgoingCall(chatId, targetName, peerUserId, video, false);
            }

            @Override
            public void onIncomingCountChanged(int count) {
                if (navItems[3] != null) {
                    navItems[3].setText(count > 0 ? "👥\nBạn (" + count + ")" : "👥\nBạn bè");
                }
            }
        });
        profileTab = new ProfileTabView(this, api, localStore, new ProfileTabView.ProfileActions() {
            @Override public void pickImage(ChatTabView.ImageCallback cb) { launchImagePicker(cb); }
            @Override public void requestPermissions() { requestEssentialPermissions(); }
            @Override public void requestBatteryWhitelist() { requestIgnoreBatteryOptimizations(); }
            @Override public void simulateIncomingCall() { callOverlay.simulateIncomingCall(); }
            @Override public void onLogout() {
                if (tiktokTab != null) tiktokTab.setTabActive(false);
                CallListenerService.stop(MainActivity.this);
                api.logout();
                syncAuthGate();
            }
        });

        FrameLayout.LayoutParams match = new FrameLayout.LayoutParams(
                FrameLayout.LayoutParams.MATCH_PARENT, FrameLayout.LayoutParams.MATCH_PARENT);
        tabHost.addView(chatTab, match);
        tabHost.addView(feedTab, match);
        tabHost.addView(tiktokTab, match);
        tabHost.addView(friendsTab, match);
        tabHost.addView(profileTab, match);

        // Thanh điều hướng 5 tab đáy màn hình
        bottomNav = new LinearLayout(this);
        bottomNav.setOrientation(LinearLayout.HORIZONTAL);
        bottomNav.setBackgroundColor(UiKit.SURFACE);
        bottomNav.setPadding(0, UiKit.dp(this, 6), 0, UiKit.dp(this, 8));

        String[] labels = {"💬\nChat", "✨\nBảng tin", "▶\nTikTok", "👥\nBạn bè", "👤\nCá nhân"};
        for (int i = 0; i < 5; i++) {
            final int idx = i;
            TextView tv = UiKit.label(this, labels[i], 11, UiKit.TEXT_MUTED, true);
            tv.setGravity(Gravity.CENTER);
            tv.setPadding(0, UiKit.dp(this, 4), 0, UiKit.dp(this, 4));
            tv.setOnClickListener(v -> selectTab(idx));
            navItems[i] = tv;
            bottomNav.addView(tv, new LinearLayout.LayoutParams(0, LinearLayout.LayoutParams.WRAP_CONTENT, 1f));
        }
        mainShell.addView(bottomNav, new LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT, LinearLayout.LayoutParams.WRAP_CONTENT));

        rootContainer.addView(mainShell, match);
    }

    private void applySystemInsets() {
        if (authView != null) {
            authView.setPadding(0, insetTop, 0, insetBottom);
        }
        if (chatTab != null) chatTab.setPadding(0, insetTop, 0, 0);
        if (feedTab != null) feedTab.setPadding(0, insetTop, 0, 0);
        if (friendsTab != null) friendsTab.setPadding(0, insetTop, 0, 0);
        if (profileTab != null) profileTab.setPadding(0, insetTop, 0, 0);
        if (tiktokTab != null) tiktokTab.applyTopInset(insetTop);
        if (bottomNav != null) {
            bottomNav.setPadding(0, UiKit.dp(this, 6), 0, insetBottom + UiKit.dp(this, 8));
        }
    }

    private void syncAuthGate() {
        boolean signedIn = api.isSignedIn();
        authView.setVisibility(signedIn ? View.GONE : View.VISIBLE);
        mainShell.setVisibility(signedIn ? View.VISIBLE : View.GONE);
        if (signedIn) {
            selectTab(selectedTab);
            refreshAllTabs();
            if (api.authToken != null && !api.authToken.isEmpty()) {
                CallListenerService.start(this);
            }
        }
    }

    private void refreshAllTabs() {
        chatTab.refreshChats();
        feedTab.refreshFeed();
        friendsTab.refreshFriends();
        profileTab.refreshProfile();
        if (api.tiktokVideos.isEmpty()) {
            api.loadTikTokFeed("VN", null);
        }
    }

    private void selectTab(int index) {
        selectedTab = index;
        chatTab.setVisibility(index == 0 ? View.VISIBLE : View.GONE);
        feedTab.setVisibility(index == 1 ? View.VISIBLE : View.GONE);
        tiktokTab.setVisibility(index == 2 ? View.VISIBLE : View.GONE);
        friendsTab.setVisibility(index == 3 ? View.VISIBLE : View.GONE);
        profileTab.setVisibility(index == 4 ? View.VISIBLE : View.GONE);

        for (int i = 0; i < 5; i++) {
            navItems[i].setTextColor(i == index ? UiKit.ORANGE : UiKit.TEXT_MUTED);
        }

        tiktokTab.setTabActive(index == 2 && (callOverlay == null || !callOverlay.isInCall()));

        if (index == 0) chatTab.refreshChats();
        else if (index == 1) feedTab.refreshFeed();
        else if (index == 3) friendsTab.refreshFriends();
        else if (index == 4) profileTab.refreshProfile();
    }

    private void launchImagePicker(ChatTabView.ImageCallback cb) {
        this.pendingImageCallback = cb;
        Intent intent = new Intent(Intent.ACTION_GET_CONTENT);
        intent.setType("image/*");
        startActivityForResult(Intent.createChooser(intent, "Chọn ảnh từ Thư viện"), REQ_PICK_IMAGE);
    }

    private void launchScreenShareConsent() {
        try {
            MediaProjectionManager mpm = (MediaProjectionManager) getSystemService(Context.MEDIA_PROJECTION_SERVICE);
            if (mpm == null) {
                UiKit.toast(this, "Thiết bị không hỗ trợ MediaProjection.");
                return;
            }
            startActivityForResult(mpm.createScreenCaptureIntent(), REQ_SCREEN_SHARE);
        } catch (Throwable e) {
            UiKit.toast(this, "Không thể mở xin quyền chia sẻ màn hình: " + e.getMessage());
        }
    }

    private void requestIgnoreBatteryOptimizations() {
        try {
            PowerManager pm = (PowerManager) getSystemService(Context.POWER_SERVICE);
            if (pm != null && pm.isIgnoringBatteryOptimizations(getPackageName())) {
                CallListenerService.start(this);
                UiKit.toast(this, "✓ Đã bật chế độ nhận cuộc gọi 24/7 không bị tắt nền!");
                return;
            }
            Intent intent = new Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS);
            intent.setData(Uri.parse("package:" + getPackageName()));
            startActivity(intent);
        } catch (Throwable e) {
            UiKit.toast(this, "Mở Cài đặt Pin > Không giới hạn cho SuperApp VN để nhận cuộc gọi 24/7.");
        }
    }

    @Override
    protected void onActivityResult(int requestCode, int resultCode, Intent data) {
        super.onActivityResult(requestCode, resultCode, data);
        if (requestCode == REQ_PICK_IMAGE && resultCode == RESULT_OK && data != null) {
            Uri uri = data.getData();
            if (uri != null && pendingImageCallback != null) {
                ChatTabView.ImageCallback cb = pendingImageCallback;
                pendingImageCallback = null;
                cb.onImagePicked(uri);
            }
        } else if (requestCode == REQ_SCREEN_SHARE) {
            if (resultCode == RESULT_OK && data != null && callOverlay != null) {
                final Intent copy = new Intent(data);
                ScreenShareService.start(this, () -> {
                    if (callOverlay != null) {
                        callOverlay.onScreenShareGranted(resultCode, copy);
                    }
                });
            } else {
                UiKit.toast(this, "Đã huỷ chia sẻ màn hình.");
            }
        }
    }

    private void requestEssentialPermissions() {
        List<String> perms = new ArrayList<>();
        perms.add(Manifest.permission.CAMERA);
        perms.add(Manifest.permission.RECORD_AUDIO);
        if (Build.VERSION.SDK_INT >= 33) {
            perms.add(Manifest.permission.POST_NOTIFICATIONS);
            perms.add(Manifest.permission.READ_MEDIA_IMAGES);
        } else {
            perms.add(Manifest.permission.READ_EXTERNAL_STORAGE);
        }
        requestPermissions(perms.toArray(new String[0]), REQ_PERMS);
    }

    @Override
    public void onBackPressed() {
        if (selectedTab == 0 && chatTab != null && chatTab.handleBackPress()) {
            return;
        }
        if (selectedTab != 0 && api.isSignedIn()) {
            selectTab(0);
            return;
        }
        super.onBackPressed();
    }

    @Override
    protected void onPause() {
        super.onPause();
        CallListenerService.isAppInForeground = false;
        if (tiktokTab != null) tiktokTab.releasePlayer();
        if (callOverlay != null) callOverlay.closeCamera();
    }

    @Override
    protected void onResume() {
        super.onResume();
        CallListenerService.isAppInForeground = true;
        if (api != null && api.authToken != null && !api.authToken.isEmpty()) {
            CallListenerService.start(this);
        }
        if (api != null && api.isSignedIn() && selectedTab == 2 && tiktokTab != null
                && (callOverlay == null || !callOverlay.isInCall())) {
            tiktokTab.setTabActive(true);
        }
    }

    @Override
    protected void onDestroy() {
        CallListenerService.isAppInForeground = false;
        mainHandler.removeCallbacks(callPoller);
        if (tiktokTab != null) tiktokTab.releasePlayer();
        if (callOverlay != null) callOverlay.releaseAll();
        ScreenShareService.stop(this);
        if (sound != null) sound.stopLooping();
        super.onDestroy();
    }
}
