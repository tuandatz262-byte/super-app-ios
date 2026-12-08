package com.custom.superapp.android;

import android.Manifest;
import android.app.Notification;
import android.app.NotificationChannel;
import android.app.NotificationManager;
import android.app.PendingIntent;
import android.content.Context;
import android.content.Intent;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Color;
import android.graphics.SurfaceTexture;
import android.hardware.camera2.CameraCaptureSession;
import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraDevice;
import android.hardware.camera2.CameraManager;
import android.hardware.camera2.CaptureRequest;
import android.media.AudioManager;
import android.media.projection.MediaProjection;
import android.media.projection.MediaProjectionManager;
import android.os.Build;
import android.os.Handler;
import android.os.Looper;
import android.os.Process;
import android.util.Base64;
import android.util.DisplayMetrics;
import android.view.Gravity;
import android.view.Surface;
import android.view.TextureView;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.io.ByteArrayOutputStream;
import java.util.Collections;
import java.util.Locale;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Hệ thống Cuộc gọi Thời Gian Thực & Chia Sẻ Màn Hình Android <-> iPhone (v2.9.0 Official):
 * - KHÔNG gọi ảo: chỉ chuyển sang Đã kết nối & chạy đồng hồ khi người nhận thực sự bấm Chấp nhận
 * - Thoại 16kHz Jitter Ring-Buffer +22dB + Video HD 720p / Share MH 960p mượt sắc nét 100%
 * - Kết nối chặt với CallListenerService 24/7 để nhận cuộc gọi cả khi đóng app / khoá màn hình.
 */
public final class CallOverlayView extends FrameLayout {
    private static final String INCOMING_CHANNEL_ID = CallListenerService.CHANNEL_INCOMING_ID;
    private static final int INCOMING_NOTIF_ID = CallListenerService.NOTIF_INCOMING_ID;
    private static final int CYAN = 0xFF06B6D4;

    public interface CallStateListener {
        void onCallActiveChanged(boolean inCall);
    }

    public interface ScreenShareHost {
        void requestScreenShare();
        void stopScreenShareService();
    }

    private final ApiClient api;
    private final LocalCacheStore localStore;
    private final SoundEngine sound;
    private final CallMediaEngine mediaEngine = new CallMediaEngine();
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final CallStateListener listener;
    private ScreenShareHost screenShareHost;

    // 1. Thanh nổi cuộc gọi (khi thu nhỏ)
    private final LinearLayout floatingBar;
    private final TextView floatingTitle;
    private final TextView floatingSub;
    private final TextView floatingActionBtn;

    // 2. Màn hình Cuộc Gọi Đến toàn màn hình (Chấp nhận / Từ chối)
    private final FrameLayout incomingOverlay;
    private final TextView incomingTypePill;
    private final TextView incomingAvatarText;
    private final TextView incomingNameText;
    private final TextView incomingSubText;
    private volatile Models.IncomingCallSignal pendingIncoming = null;
    private volatile Thread incomingWatcherThread;

    // 3. Màn hình Đàm Thoại / Video / Share Màn Hình toàn màn hình
    private final FrameLayout fullDashboard;
    private final ImageView remoteStreamView;
    private final TextureView cameraTexture;
    private final View darkBackdrop;
    private final TextView modeBadge;
    private final TextView streamBanner;
    private final LinearLayout centerInfoBox;
    private final TextView targetTitle;
    private final TextView statusText;
    private final TextView subStatusText;
    private final TextView btnMic;
    private final TextView btnCam;
    private final TextView btnShare;
    private final TextView btnSpeaker;
    private final TextView btnGame;
    private final TextView btnFlipCam;
    private final TextView hangupBtn;

    private volatile boolean isInCall = false;
    private volatile boolean isCallConnected = false;
    private volatile boolean isVideo = false;
    private volatile boolean isGaming = false;
    private volatile boolean isMicMuted = false;
    private volatile boolean isSpeakerOn = true;
    private volatile boolean isFrontCamera = true;
    private volatile boolean isLocalSimulation = false;
    private volatile String activeCallId = "";
    private volatile String activeTargetName = "";
    private volatile int elapsedSec = 0;
    private volatile boolean hasRemoteVisual = false;
    private volatile String remoteFrameKind = "none";

    private volatile Thread ringWaitThread;
    private volatile Thread audioSyncThread;
    private volatile Thread videoSyncThread;
    private volatile int lastRemoteAudioSeq = 0;
    private volatile int lastRemoteFrameSeq = 0;
    private volatile boolean peerVisualActive = false;
    private final ExecutorService camEncodeExec = Executors.newSingleThreadExecutor(r -> {
        Thread t = new Thread(r, "SuperApp-CamEnc");
        t.setDaemon(true);
        return t;
    });

    private CameraDevice cameraDevice;
    private CameraCaptureSession captureSession;

    private final Runnable timerTick = new Runnable() {
        @Override
        public void run() {
            if (!isInCall || !isCallConnected) return;
            elapsedSec++;
            updateCallLabels();
            mainHandler.postDelayed(this, 1000);
        }
    };

    private final Runnable cameraFrameTick = new Runnable() {
        @Override
        public void run() {
            if (!isInCall || !isCallConnected || !isVideo || isGaming || mediaEngine.isScreenSharing()) {
                return;
            }
            if (fullDashboard.getVisibility() == View.VISIBLE && cameraTexture.isAvailable()) {
                try {
                    Bitmap bmp = cameraTexture.getBitmap(540, 720);
                    if (bmp != null) {
                        camEncodeExec.execute(() -> {
                            try {
                                ByteArrayOutputStream baos = new ByteArrayOutputStream(36864);
                                bmp.compress(Bitmap.CompressFormat.JPEG, 68, baos);
                                mediaEngine.pushCameraJpeg(baos.toByteArray());
                            } catch (Throwable ignored) {
                            } finally {
                                bmp.recycle();
                            }
                        });
                    }
                } catch (Throwable ignored) {}
            }
            mainHandler.postDelayed(this, 220);
        }
    };

    public CallOverlayView(
            Context ctx,
            ApiClient api,
            LocalCacheStore localStore,
            SoundEngine sound,
            CallStateListener listener
    ) {
        super(ctx);
        this.api = api;
        this.localStore = localStore;
        this.sound = sound;
        this.listener = listener;
        setVisibility(View.GONE);

        // ========== 1. THANH NỔI CUỘC GỌI ==========
        floatingBar = new LinearLayout(ctx);
        floatingBar.setOrientation(LinearLayout.HORIZONTAL);
        floatingBar.setGravity(Gravity.CENTER_VERTICAL);
        floatingBar.setBackground(UiKit.roundedStroke(0xEE10141F, UiKit.ORANGE, 16, ctx));
        floatingBar.setPadding(UiKit.dp(ctx, 14), UiKit.dp(ctx, 10), UiKit.dp(ctx, 10), UiKit.dp(ctx, 10));
        floatingBar.setVisibility(View.GONE);

        LinearLayout infoCol = new LinearLayout(ctx);
        infoCol.setOrientation(LinearLayout.VERTICAL);
        floatingTitle = UiKit.label(ctx, "Cuộc gọi", 13, Color.WHITE, true);
        floatingSub = UiKit.label(ctx, "Đang đổ chuông...", 11, UiKit.ORANGE, false);
        infoCol.addView(floatingTitle);
        infoCol.addView(floatingSub);
        infoCol.setOnClickListener(v -> showDashboard());
        floatingBar.addView(infoCol, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));

        floatingActionBtn = UiKit.secondaryButton(ctx, "Mở gọi", UiKit.GREEN, Color.WHITE, v -> {
            if (mediaEngine.isScreenSharing()) {
                stopScreenShare();
            } else {
                showDashboard();
            }
        });
        floatingBar.addView(floatingActionBtn, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, UiKit.dp(ctx, 6), 0));

        TextView miniEnd = UiKit.secondaryButton(ctx, "Tắt", UiKit.RED, Color.WHITE, v -> hangUp());
        floatingBar.addView(miniEnd);

        FrameLayout.LayoutParams fbLp = new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP);
        fbLp.setMargins(UiKit.dp(ctx, 12), UiKit.dp(ctx, 44), UiKit.dp(ctx, 12), 0);
        addView(floatingBar, fbLp);

        // ========== 2. MÀN HÌNH ĐÀM THOẠI TOÀN MÀN HÌNH ==========
        fullDashboard = new FrameLayout(ctx);
        fullDashboard.setBackgroundColor(0xFF0A0C12);
        fullDashboard.setVisibility(View.GONE);
        fullDashboard.setClickable(true);
        addView(fullDashboard, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        remoteStreamView = new ImageView(ctx);
        remoteStreamView.setBackgroundColor(Color.BLACK);
        remoteStreamView.setScaleType(ImageView.ScaleType.FIT_CENTER);
        remoteStreamView.setVisibility(View.GONE);
        fullDashboard.addView(remoteStreamView, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        cameraTexture = new TextureView(ctx);
        cameraTexture.setVisibility(View.GONE);
        cameraTexture.setSurfaceTextureListener(new TextureView.SurfaceTextureListener() {
            @Override
            public void onSurfaceTextureAvailable(SurfaceTexture surface, int width, int height) {
                if (isInCall && isVideo && !isGaming) openCamera();
            }
            @Override public void onSurfaceTextureSizeChanged(SurfaceTexture s, int w, int h) {}
            @Override public boolean onSurfaceTextureDestroyed(SurfaceTexture s) { closeCamera(); return true; }
            @Override public void onSurfaceTextureUpdated(SurfaceTexture s) {}
        });
        fullDashboard.addView(cameraTexture, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        darkBackdrop = new View(ctx);
        darkBackdrop.setBackgroundColor(0x88080A10);
        fullDashboard.addView(darkBackdrop, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        LinearLayout content = new LinearLayout(ctx);
        content.setOrientation(LinearLayout.VERTICAL);
        content.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 46), UiKit.dp(ctx, 16), UiKit.dp(ctx, 30));
        fullDashboard.addView(content, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        // Header
        LinearLayout header = new LinearLayout(ctx);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        TextView minimizeBtn = UiKit.secondaryButton(ctx, "▾ Thu nhỏ", 0x88000000, Color.WHITE, v -> minimizeDashboard());
        header.addView(minimizeBtn);

        View sp1 = new View(ctx);
        header.addView(sp1, new LinearLayout.LayoutParams(0, 1, 1f));

        modeBadge = UiKit.pillBadge(ctx, "ĐANG ĐỔ CHUÔNG...", 0x44FF7A1A, UiKit.ORANGE);
        header.addView(modeBadge);

        btnFlipCam = UiKit.secondaryButton(ctx, "↻", 0x88000000, Color.WHITE, v -> {
            isFrontCamera = !isFrontCamera;
            closeCamera();
            openCamera();
        });
        header.addView(btnFlipCam, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 8), 0, 0, 0));
        content.addView(header);

        streamBanner = UiKit.pillBadge(ctx, "", 0x5506B6D4, Color.WHITE);
        streamBanner.setGravity(Gravity.CENTER);
        streamBanner.setVisibility(View.GONE);
        content.addView(streamBanner, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 10), 0, 0));

        // Center info
        centerInfoBox = new LinearLayout(ctx);
        centerInfoBox.setOrientation(LinearLayout.VERTICAL);
        centerInfoBox.setGravity(Gravity.CENTER);
        targetTitle = UiKit.label(ctx, "Cuộc gọi SuperApp", 24, Color.WHITE, true);
        targetTitle.setGravity(Gravity.CENTER);
        statusText = UiKit.label(ctx, "Đang đổ chuông...", 16, UiKit.ORANGE, true);
        statusText.setGravity(Gravity.CENTER);
        subStatusText = UiKit.label(ctx, "Chờ người nhận bấm Chấp nhận (không gọi ảo)", 12, 0xBBFFFFFF, false);
        subStatusText.setGravity(Gravity.CENTER);
        centerInfoBox.addView(targetTitle);
        centerInfoBox.addView(statusText, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 8), 0, 0));
        centerInfoBox.addView(subStatusText, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 6), 0, 0));
        content.addView(centerInfoBox, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f));

        // 5 nút điều khiển: Mic · Cam · Share MH · Loa · Game
        LinearLayout controls = new LinearLayout(ctx);
        controls.setOrientation(LinearLayout.HORIZONTAL);
        controls.setGravity(Gravity.CENTER);

        btnMic = makeControlBtn(ctx, "Mic", v -> toggleMic());
        btnCam = makeControlBtn(ctx, "Cam", v -> toggleCamera());
        btnShare = makeControlBtn(ctx, "Share MH", v -> toggleScreenShare());
        btnSpeaker = makeControlBtn(ctx, "Loa", v -> toggleSpeaker());
        btnGame = makeControlBtn(ctx, "Game", v -> toggleGamingMode());

        controls.addView(btnMic);
        controls.addView(btnCam);
        controls.addView(btnShare);
        controls.addView(btnSpeaker);
        controls.addView(btnGame);
        content.addView(controls, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 16)));

        hangupBtn = UiKit.secondaryButton(ctx, "☎ Huỷ cuộc gọi", UiKit.RED, Color.WHITE, v -> hangUp());
        hangupBtn.setTextSize(16);
        hangupBtn.setPadding(0, UiKit.dp(ctx, 15), 0, UiKit.dp(ctx, 15));
        content.addView(hangupBtn, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        // ========== 3. MÀN HÌNH CUỘC GỌI ĐẾN TOÀN MÀN HÌNH ==========
        incomingOverlay = new FrameLayout(ctx);
        incomingOverlay.setBackgroundColor(0xF5080D14);
        incomingOverlay.setVisibility(View.GONE);
        incomingOverlay.setClickable(true);
        addView(incomingOverlay, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        LinearLayout inCol = new LinearLayout(ctx);
        inCol.setOrientation(LinearLayout.VERTICAL);
        inCol.setGravity(Gravity.CENTER_HORIZONTAL);
        inCol.setPadding(UiKit.dp(ctx, 24), UiKit.dp(ctx, 72), UiKit.dp(ctx, 24), UiKit.dp(ctx, 56));
        incomingOverlay.addView(inCol, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        incomingTypePill = UiKit.pillBadge(ctx, "📞 CUỘC GỌI ĐẾN", 0x3322C55E, UiKit.GREEN);
        inCol.addView(incomingTypePill);

        View inSp1 = new View(ctx);
        inCol.addView(inSp1, new LinearLayout.LayoutParams(1, 0, 1f));

        incomingAvatarText = UiKit.label(ctx, "SA", 36, Color.WHITE, true);
        incomingAvatarText.setGravity(Gravity.CENTER);
        incomingAvatarText.setBackground(UiKit.gradientButton(UiKit.ORANGE, UiKit.PINK, 54, ctx));
        inCol.addView(incomingAvatarText, new LinearLayout.LayoutParams(UiKit.dp(ctx, 108), UiKit.dp(ctx, 108)));

        incomingNameText = UiKit.label(ctx, "Bạn bè", 26, Color.WHITE, true);
        incomingNameText.setGravity(Gravity.CENTER);
        inCol.addView(incomingNameText, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 20), 0, 0));

        incomingSubText = UiKit.label(ctx, "Đang đổ chuông · Chạm Chấp nhận để nghe gọi", 13, 0xCCFFFFFF, false);
        incomingSubText.setGravity(Gravity.CENTER);
        inCol.addView(incomingSubText, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 8), 0, 0));

        View inSp2 = new View(ctx);
        inCol.addView(inSp2, new LinearLayout.LayoutParams(1, 0, 1f));

        LinearLayout inBtnRow = new LinearLayout(ctx);
        inBtnRow.setOrientation(LinearLayout.HORIZONTAL);
        inBtnRow.setGravity(Gravity.CENTER);

        TextView declineBtn = UiKit.label(ctx, "✕  Từ chối", 16, Color.WHITE, true);
        declineBtn.setGravity(Gravity.CENTER);
        declineBtn.setBackground(UiKit.rounded(UiKit.RED, 28, ctx));
        declineBtn.setPadding(UiKit.dp(ctx, 24), UiKit.dp(ctx, 16), UiKit.dp(ctx, 24), UiKit.dp(ctx, 16));
        declineBtn.setOnClickListener(v -> declinePendingIncomingCall());

        TextView acceptBtn = UiKit.label(ctx, "✓  Chấp nhận", 16, Color.WHITE, true);
        acceptBtn.setGravity(Gravity.CENTER);
        acceptBtn.setBackground(UiKit.rounded(UiKit.GREEN, 28, ctx));
        acceptBtn.setPadding(UiKit.dp(ctx, 24), UiKit.dp(ctx, 16), UiKit.dp(ctx, 24), UiKit.dp(ctx, 16));
        acceptBtn.setOnClickListener(v -> acceptPendingIncomingCall());

        LinearLayout.LayoutParams bLp1 = new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f);
        bLp1.setMargins(0, 0, UiKit.dp(ctx, 10), 0);
        LinearLayout.LayoutParams bLp2 = new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f);
        bLp2.setMargins(UiKit.dp(ctx, 10), 0, 0, 0);
        inBtnRow.addView(declineBtn, bLp1);
        inBtnRow.addView(acceptBtn, bLp2);
        inCol.addView(inBtnRow, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
    }

    public void setScreenShareHost(ScreenShareHost host) {
        this.screenShareHost = host;
    }

    private TextView makeControlBtn(Context ctx, String text, OnClickListener listener) {
        TextView tv = UiKit.label(ctx, text, 11, Color.WHITE, true);
        tv.setGravity(Gravity.CENTER);
        tv.setBackground(UiKit.rounded(0x77000000, 14, ctx));
        tv.setPadding(UiKit.dp(ctx, 4), UiKit.dp(ctx, 13), UiKit.dp(ctx, 4), UiKit.dp(ctx, 13));
        tv.setOnClickListener(listener);
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f);
        p.setMargins(UiKit.dp(ctx, 3), 0, UiKit.dp(ctx, 3), 0);
        tv.setLayoutParams(p);
        return tv;
    }

    public boolean isInCall() {
        return isInCall;
    }

    public boolean hasPendingIncomingCall() {
        return pendingIncoming != null;
    }

    // ==================== GỌI ĐI THẬT (KHÔNG GỌI ẢO) ====================

    public void startOutgoingCall(String chatId, String targetName, String calleeUserId, boolean video, boolean gaming) {
        if (api.authToken == null || api.authToken.isEmpty()) {
            UiKit.toast(getContext(), "Đăng nhập tài khoản để gọi thật với bạn bè trên iPhone & Android!");
            return;
        }
        String safeCallee = calleeUserId == null ? "" : calleeUserId.trim();
        String safeChat = chatId == null ? "" : chatId.trim();
        if (safeCallee.isEmpty() && safeChat.isEmpty()) {
            UiKit.toast(getContext(), "Không xác định được người nhận cuộc gọi.");
            return;
        }
        if (isInCall) {
            showDashboard();
            return;
        }

        stopWorkers();
        mediaEngine.stopAll();
        CallListenerService.clearIncomingAlert(getContext());
        CallListenerService.isCallActiveInUi = true;

        isLocalSimulation = false;
        isInCall = true;
        isCallConnected = false;
        isVideo = video && !gaming;
        isGaming = gaming;
        isMicMuted = false;
        isSpeakerOn = true;
        hasRemoteVisual = false;
        remoteFrameKind = "none";
        lastRemoteAudioSeq = 0;
        lastRemoteFrameSeq = 0;
        activeTargetName = targetName;
        activeCallId = "call_" + UUID.randomUUID().toString().replace("-", "").substring(0, 12);
        elapsedSec = 0;

        remoteStreamView.setImageDrawable(null);
        remoteStreamView.setVisibility(View.GONE);

        localStore.setPrefetchPaused(true);
        configureAudio(true);
        if (gaming) sound.playGamingMode();
        sound.startRingback();

        setVisibility(View.VISIBLE);
        incomingOverlay.setVisibility(View.GONE);
        showDashboard();
        updateCallLabels();
        if (listener != null) listener.onCallActiveChanged(true);

        final String cid = activeCallId;
        final boolean sendVideo = isVideo;
        final boolean sendGaming = isGaming;

        ringWaitThread = new Thread(() -> {
            boolean sent = api.sendCallSignalSync("ring", cid, safeCallee, safeChat, sendVideo, sendGaming);
            if (!sent) {
                mainHandler.post(() -> {
                    UiKit.toast(getContext(), "Không thể gửi tín hiệu cuộc gọi. Kiểm tra mạng!");
                    finishLocalCleanup(false);
                });
                return;
            }
            runRingingWaitLoop(cid);
        }, "SuperApp-RingWait");
        ringWaitThread.setDaemon(true);
        ringWaitThread.start();
    }

    // ==================== CUỘC GỌI ĐẾN (FULL OVERLAY + NOTIFICATION + LOCK SCREEN) ====================

    public void showIncomingCallPrompt(Models.IncomingCallSignal sig) {
        if (sig == null || isInCall) return;
        if (pendingIncoming != null && sig.callId.equals(pendingIncoming.callId)) return;
        pendingIncoming = sig;
        CallListenerService.clearIncomingAlert(getContext());
        CallListenerService.lastAlertedCallId = sig.callId;
        CallListenerService.isCallActiveInUi = true;

        String typeLabel = sig.isGamingMode
                ? "🎮 GAMING VOICE SQUAD ĐẾN"
                : (sig.isVideo ? "📹 CUỘC GỌI VIDEO HD ĐẾN" : "📞 CUỘC GỌI THOẠI ĐẾN");
        String display = sig.callerName == null || sig.callerName.isEmpty() ? "Bạn bè" : sig.callerName;
        String sub = (sig.callerUsername.isEmpty() ? "" : "@" + sig.callerUsername)
                + (sig.chatName.isEmpty() ? "" : " · " + sig.chatName);
        if (sub.isEmpty()) sub = "Đang đổ chuông · Chạm Chấp nhận để nghe gọi";

        incomingTypePill.setText(typeLabel);
        incomingAvatarText.setText(extractInitials(display));
        incomingNameText.setText(display);
        incomingSubText.setText(sub);

        setVisibility(View.VISIBLE);
        floatingBar.setVisibility(View.GONE);
        fullDashboard.setVisibility(View.GONE);
        incomingOverlay.setVisibility(View.VISIBLE);

        configureAudio(true);
        sound.startIncomingRingtone();
        postIncomingNotification(sig, display);

        if (!sig.callId.startsWith("sim_")) {
            final String cid = sig.callId;
            incomingWatcherThread = new Thread(() -> {
                while (pendingIncoming != null && cid.equals(pendingIncoming.callId)) {
                    try {
                        Thread.sleep(1200);
                    } catch (InterruptedException e) {
                        return;
                    }
                    if (pendingIncoming == null || !cid.equals(pendingIncoming.callId)) return;
                    Models.CallSyncResult res = api.syncCallSync(cid, 0, 0, null, null, "none", sig.isVideo, false, sig.isGamingMode, "audio");
                    if (res != null && !"ringing".equals(res.status)) {
                        mainHandler.post(() -> {
                            if (pendingIncoming != null && cid.equals(pendingIncoming.callId)) {
                                pendingIncoming = null;
                                CallListenerService.isCallActiveInUi = false;
                                sound.stopLooping();
                                cancelIncomingNotification();
                                incomingOverlay.setVisibility(View.GONE);
                                if (!isInCall) setVisibility(View.GONE);
                                UiKit.toast(getContext(), "Cuộc gọi nhỡ từ " + display);
                            }
                        });
                        return;
                    }
                }
            }, "SuperApp-IncomingWatch");
            incomingWatcherThread.setDaemon(true);
            incomingWatcherThread.start();
        }
    }

    /** Chấp nhận ngay lập tức khi người dùng bấm nút "✓ Chấp nhận" từ thông báo / màn hình khoá! */
    public void acceptIncomingCallDirectly(Models.IncomingCallSignal sig) {
        if (sig == null || isInCall) return;
        pendingIncoming = sig;
        CallListenerService.lastAlertedCallId = sig.callId;
        acceptPendingIncomingCall();
    }

    private void acceptPendingIncomingCall() {
        Models.IncomingCallSignal sig = pendingIncoming;
        if (sig == null) return;
        pendingIncoming = null;
        if (incomingWatcherThread != null) {
            incomingWatcherThread.interrupt();
            incomingWatcherThread = null;
        }
        sound.stopLooping();
        CallListenerService.clearIncomingAlert(getContext());
        CallListenerService.isCallActiveInUi = true;
        cancelIncomingNotification();
        incomingOverlay.setVisibility(View.GONE);

        isInCall = true;
        isCallConnected = false;
        isVideo = sig.isVideo && !sig.isGamingMode;
        isGaming = sig.isGamingMode;
        isMicMuted = false;
        isSpeakerOn = true;
        hasRemoteVisual = false;
        remoteFrameKind = "none";
        lastRemoteAudioSeq = 0;
        lastRemoteFrameSeq = 0;
        activeCallId = sig.callId;
        activeTargetName = sig.chatName.isEmpty() ? sig.callerName : (sig.callerName + " · " + sig.chatName);
        elapsedSec = 0;

        remoteStreamView.setImageDrawable(null);
        remoteStreamView.setVisibility(View.GONE);

        localStore.setPrefetchPaused(true);
        configureAudio(true);
        setVisibility(View.VISIBLE);
        showDashboard();
        updateCallLabels();
        if (listener != null) listener.onCallActiveChanged(true);

        if (sig.callId.startsWith("sim_")) {
            isLocalSimulation = true;
            enterRealConnectedState(System.currentTimeMillis() / 1000L);
            return;
        }

        isLocalSimulation = false;
        final String cid = sig.callId;
        final boolean acceptVideo = isVideo;
        final boolean acceptGaming = isGaming;
        ringWaitThread = new Thread(() -> {
            boolean accepted = api.sendCallSignalSync("accepted", cid, "", "", acceptVideo, acceptGaming);
            if (!accepted) {
                mainHandler.post(() -> {
                    UiKit.toast(getContext(), "Người gọi đã ngắt máy trước đó.");
                    finishLocalCleanup(false);
                });
                return;
            }
            mainHandler.post(() -> {
                enterRealConnectedState(System.currentTimeMillis() / 1000L);
                startConnectedMediaPipelines(cid);
            });
        }, "SuperApp-AcceptCall");
        ringWaitThread.setDaemon(true);
        ringWaitThread.start();
    }

    private void declinePendingIncomingCall() {
        Models.IncomingCallSignal sig = pendingIncoming;
        if (sig == null) return;
        pendingIncoming = null;
        CallListenerService.isCallActiveInUi = false;
        if (incomingWatcherThread != null) {
            incomingWatcherThread.interrupt();
            incomingWatcherThread = null;
        }
        sound.playCallEnded();
        CallListenerService.clearIncomingAlert(getContext());
        cancelIncomingNotification();
        configureAudio(false);
        incomingOverlay.setVisibility(View.GONE);
        if (!isInCall) setVisibility(View.GONE);

        if (!sig.callId.startsWith("sim_")) {
            api.sendCallSignal("declined", sig.callId, "", "", false, false);
        }
    }

    public void simulateIncomingCall() {
        Models.IncomingCallSignal demo = new Models.IncomingCallSignal();
        demo.callId = "sim_" + UUID.randomUUID().toString().substring(0, 6);
        demo.callerName = "Minh Carry (iPhone)";
        demo.callerUsername = "minh_carry";
        demo.isVideo = true;
        demo.isGamingMode = false;
        showIncomingCallPrompt(demo);
    }

    private void postIncomingNotification(Models.IncomingCallSignal sig, String callerDisplay) {
        try {
            NotificationManager nm = (NotificationManager) getContext().getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm == null) return;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && nm.getNotificationChannel(INCOMING_CHANNEL_ID) == null) {
                NotificationChannel ch = new NotificationChannel(
                        INCOMING_CHANNEL_ID,
                        "Cuộc gọi đến SuperApp VN",
                        NotificationManager.IMPORTANCE_HIGH
                );
                ch.enableVibration(true);
                ch.setLockscreenVisibility(Notification.VISIBILITY_PUBLIC);
                nm.createNotificationChannel(ch);
            }
            Intent open = new Intent(getContext(), MainActivity.class);
            open.setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP | Intent.FLAG_ACTIVITY_CLEAR_TOP);
            int flags = Build.VERSION.SDK_INT >= Build.VERSION_CODES.M
                    ? PendingIntent.FLAG_IMMUTABLE | PendingIntent.FLAG_UPDATE_CURRENT
                    : PendingIntent.FLAG_UPDATE_CURRENT;
            PendingIntent pi = PendingIntent.getActivity(getContext(), INCOMING_NOTIF_ID, open, flags);

            Notification notif = new Notification.Builder(getContext(), INCOMING_CHANNEL_ID)
                    .setContentTitle("📞 Cuộc gọi đến: " + callerDisplay)
                    .setContentText(sig.isVideo ? "Cuộc gọi Video HD · Chạm để Chấp nhận hoặc Từ chối" : "Cuộc gọi Thoại · Chạm để Chấp nhận hoặc Từ chối")
                    .setSmallIcon(android.R.drawable.sym_call_incoming)
                    .setCategory(Notification.CATEGORY_CALL)
                    .setOngoing(true)
                    .setAutoCancel(true)
                    .setContentIntent(pi)
                    .build();
            nm.notify(INCOMING_NOTIF_ID, notif);
        } catch (Throwable ignored) {}
    }

    private void cancelIncomingNotification() {
        try {
            NotificationManager nm = (NotificationManager) getContext().getSystemService(Context.NOTIFICATION_SERVICE);
            if (nm != null) nm.cancel(INCOMING_NOTIF_ID);
        } catch (Throwable ignored) {}
    }

    // ==================== LUỒNG ĐỒNG BỘ TÁCH BIỆT: THOẠI 135MS & HÌNH ẢNH 320MS ====================

    private void enterRealConnectedState(long answeredAtSec) {
        if (!isInCall || isCallConnected) return;
        isCallConnected = true;
        long nowSec = System.currentTimeMillis() / 1000L;
        elapsedSec = (answeredAtSec > 0 && nowSec >= answeredAtSec) ? (int) (nowSec - answeredAtSec) : 0;

        // Dừng chuông chờ hoàn toàn trước khi khởi chạy Wideband 16kHz AudioEngine để không tranh AudioTrack!
        sound.stopLooping();
        sound.vibrateMs(40);
        configureAudio(true);
        mediaEngine.startAudio(getContext(), isSpeakerOn);
        mediaEngine.setMicMuted(isMicMuted);

        mainHandler.removeCallbacks(timerTick);
        mainHandler.postDelayed(timerTick, 1000);
        mainHandler.removeCallbacks(cameraFrameTick);
        if (isVideo && !isGaming) {
            mainHandler.postDelayed(cameraFrameTick, 300);
        }
        updateCallLabels();
    }

    private void runRingingWaitLoop(String cid) {
        long ringStartMs = System.currentTimeMillis();
        while (isInCall && !isCallConnected && cid.equals(activeCallId) && !Thread.currentThread().isInterrupted()) {
            if (System.currentTimeMillis() - ringStartMs >= 45_000L) {
                api.sendCallSignalSync("missed", cid, "", "", false, false);
                mainHandler.post(() -> {
                    UiKit.toast(getContext(), "Không có phản hồi sau 45 giây.");
                    finishLocalCleanup(false);
                });
                return;
            }

            Models.CallSyncResult res = api.syncCallSync(cid, 0, 0, null, null, "none", isVideo, false, isGaming, "audio");
            if (res != null) {
                if ("accepted".equals(res.status)) {
                    final long ansAt = res.answeredAt;
                    mainHandler.post(() -> {
                        enterRealConnectedState(ansAt);
                        startConnectedMediaPipelines(cid);
                    });
                    return;
                } else if ("declined".equals(res.status)) {
                    mainHandler.post(() -> {
                        UiKit.toast(getContext(), "Người nhận đã từ chối cuộc gọi.");
                        finishLocalCleanup(false);
                    });
                    return;
                } else if ("missed".equals(res.status)) {
                    mainHandler.post(() -> {
                        UiKit.toast(getContext(), "Người nhận không bắt máy.");
                        finishLocalCleanup(false);
                    });
                    return;
                } else if ("ended".equals(res.status)) {
                    mainHandler.post(() -> {
                        UiKit.toast(getContext(), "Cuộc gọi đã kết thúc.");
                        finishLocalCleanup(false);
                    });
                    return;
                }
            }
            try {
                Thread.sleep(750);
            } catch (InterruptedException e) {
                return;
            }
        }
    }

    private void startConnectedMediaPipelines(String cid) {
        if (audioSyncThread != null) audioSyncThread.interrupt();
        if (videoSyncThread != null) videoSyncThread.interrupt();
        peerVisualActive = false;

        audioSyncThread = new Thread(() -> {
            try {
                Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO);
            } catch (Throwable ignored) {}
            int consecutiveErrors = 0;

            while (isInCall && isCallConnected && cid.equals(activeCallId) && !Thread.currentThread().isInterrupted()) {
                long cycleStart = System.currentTimeMillis();

                byte[] audioBytes = mediaEngine.drainOutboundAudio();
                String audioB64 = (audioBytes != null && audioBytes.length > 0)
                        ? Base64.encodeToString(audioBytes, Base64.NO_WRAP)
                        : null;
                boolean sharing = mediaEngine.isScreenSharing();
                boolean camOn = isVideo && !isGaming;

                Models.CallSyncResult res = api.syncCallSync(
                        cid,
                        lastRemoteAudioSeq,
                        lastRemoteFrameSeq,
                        audioB64,
                        null,
                        sharing ? "screen" : (camOn ? "camera" : "none"),
                        camOn,
                        sharing,
                        isGaming,
                        "audio"
                );

                if (res != null) {
                    consecutiveErrors = 0;
                    if ("ended".equals(res.status) || "declined".equals(res.status) || "missed".equals(res.status)) {
                        mainHandler.post(() -> {
                            UiKit.toast(getContext(), "Đầu dây bên kia đã kết thúc cuộc gọi.");
                            finishLocalCleanup(false);
                        });
                        return;
                    }

                    peerVisualActive = res.peerVideo || res.peerScreenSharing;

                    if (res.answeredAt > 0 && res.serverTime >= res.answeredAt) {
                        int serverElapsed = (int) (res.serverTime - res.answeredAt);
                        if (serverElapsed > elapsedSec) elapsedSec = serverElapsed;
                    }

                    if (res.maxAudioSeq > lastRemoteAudioSeq) {
                        lastRemoteAudioSeq = res.maxAudioSeq;
                    }
                    for (byte[] chunk : res.audioChunks) {
                        mediaEngine.enqueueRemoteAudio(chunk);
                    }
                } else {
                    consecutiveErrors++;
                    if (consecutiveErrors >= 50) {
                        mainHandler.post(() -> {
                            UiKit.toast(getContext(), "Mất kết nối mạng với cuộc gọi.");
                            finishLocalCleanup(false);
                        });
                        return;
                    }
                }

                long elapsed = System.currentTimeMillis() - cycleStart;
                long sleepMs = Math.max(15L, 115L - elapsed);
                try {
                    Thread.sleep(sleepMs);
                } catch (InterruptedException e) {
                    return;
                }
            }
        }, "SuperApp-AudioSync");
        audioSyncThread.setDaemon(true);
        audioSyncThread.start();

        videoSyncThread = new Thread(() -> {
            String lastSentKind = "none";
            BitmapFactory.Options decodeOpts = new BitmapFactory.Options();
            decodeOpts.inPreferredConfig = Bitmap.Config.ARGB_8888;

            while (isInCall && isCallConnected && cid.equals(activeCallId) && !Thread.currentThread().isInterrupted()) {
                long cycleStart = System.currentTimeMillis();

                CallMediaEngine.FramePacket framePkt = mediaEngine.drainOutboundFrame();
                boolean sharing = mediaEngine.isScreenSharing();
                boolean camOn = isVideo && !isGaming;

                if (!camOn && !sharing && !peerVisualActive && !hasRemoteVisual && framePkt == null && "none".equals(lastSentKind)) {
                    try {
                        Thread.sleep(650L);
                    } catch (InterruptedException e) {
                        return;
                    }
                    continue;
                }

                String frameKind = framePkt != null
                        ? framePkt.kind
                        : (sharing ? "screen" : (camOn ? "camera" : "none"));
                String frameB64 = (framePkt != null && framePkt.jpeg != null && framePkt.jpeg.length > 0)
                        ? Base64.encodeToString(framePkt.jpeg, Base64.NO_WRAP)
                        : null;
                lastSentKind = frameKind;

                Models.CallSyncResult res = api.syncCallSync(
                        cid,
                        lastRemoteAudioSeq,
                        lastRemoteFrameSeq,
                        null,
                        frameB64,
                        frameKind,
                        camOn,
                        sharing,
                        isGaming,
                        "video"
                );

                if (res != null) {
                    if ("ended".equals(res.status) || "declined".equals(res.status) || "missed".equals(res.status)) {
                        return;
                    }
                    peerVisualActive = res.peerVideo || res.peerScreenSharing;

                    if (res.frameSeq > lastRemoteFrameSeq) {
                        lastRemoteFrameSeq = res.frameSeq;
                        if ("none".equals(res.frameKind) || res.frameJpeg == null || res.frameJpeg.length == 0) {
                            mainHandler.post(() -> applyRemoteFrame(null, "none"));
                        } else {
                            Bitmap bmp = BitmapFactory.decodeByteArray(res.frameJpeg, 0, res.frameJpeg.length, decodeOpts);
                            final String rk = res.frameKind;
                            if (bmp != null) {
                                mainHandler.post(() -> applyRemoteFrame(bmp, rk));
                            }
                        }
                    } else if (!res.peerVideo && !res.peerScreenSharing && hasRemoteVisual) {
                        mainHandler.post(() -> applyRemoteFrame(null, "none"));
                    }
                }

                long elapsed = System.currentTimeMillis() - cycleStart;
                long sleepMs = Math.max(35L, 230L - elapsed);
                try {
                    Thread.sleep(sleepMs);
                } catch (InterruptedException e) {
                    return;
                }
            }
        }, "SuperApp-VideoSync");
        videoSyncThread.setDaemon(true);
        videoSyncThread.start();
    }

    private void applyRemoteFrame(Bitmap bmp, String kind) {
        if (!isInCall) return;
        if (bmp == null || "none".equals(kind)) {
            hasRemoteVisual = false;
            remoteFrameKind = "none";
            remoteStreamView.setImageDrawable(null);
            remoteStreamView.setVisibility(View.GONE);
        } else {
            hasRemoteVisual = true;
            remoteFrameKind = kind;
            remoteStreamView.setScaleType("screen".equals(kind)
                    ? ImageView.ScaleType.FIT_CENTER
                    : ImageView.ScaleType.CENTER_CROP);
            remoteStreamView.setImageBitmap(bmp);
            if (remoteStreamView.getDrawable() != null) {
                remoteStreamView.getDrawable().setFilterBitmap(true);
            }
            remoteStreamView.setVisibility(View.VISIBLE);
        }
        syncCameraVisibility();
        updateCallLabels();
    }

    // ==================== CHIA SẺ MÀN HÌNH ANDROID (MEDIAPROJECTION) ====================

    private void toggleScreenShare() {
        if (!isCallConnected) {
            UiKit.toast(getContext(), "Chờ người nhận bắt máy để bắt đầu chia sẻ màn hình.");
            return;
        }
        if (mediaEngine.isScreenSharing()) {
            stopScreenShare();
        } else if (screenShareHost != null) {
            screenShareHost.requestScreenShare();
        } else {
            UiKit.toast(getContext(), "Thiết bị chưa hỗ trợ chia sẻ màn hình.");
        }
    }

    public void onScreenShareGranted(int resultCode, Intent data) {
        if (!isInCall || !isCallConnected) {
            if (screenShareHost != null) screenShareHost.stopScreenShareService();
            return;
        }
        try {
            MediaProjectionManager mpm = (MediaProjectionManager) getContext().getSystemService(Context.MEDIA_PROJECTION_SERVICE);
            if (mpm == null) return;
            MediaProjection proj = mpm.getMediaProjection(resultCode, data);
            DisplayMetrics dm = getResources().getDisplayMetrics();
            boolean started = mediaEngine.startScreenShare(
                    proj,
                    dm.widthPixels,
                    dm.heightPixels,
                    dm.densityDpi,
                    () -> {
                        if (screenShareHost != null) screenShareHost.stopScreenShareService();
                        updateCallLabels();
                    }
            );
            if (started) {
                UiKit.toast(getContext(), "🖥 Đang chia sẻ toàn màn hình Android! Có thể chuyển sang app khác.");
                updateCallLabels();
            } else {
                if (screenShareHost != null) screenShareHost.stopScreenShareService();
                UiKit.toast(getContext(), "Không thể khởi động chia sẻ màn hình.");
            }
        } catch (Throwable e) {
            if (screenShareHost != null) screenShareHost.stopScreenShareService();
            UiKit.toast(getContext(), "Lỗi chia sẻ màn hình: " + e.getMessage());
        }
    }

    public void stopScreenShare() {
        mediaEngine.stopScreenShare();
        if (screenShareHost != null) screenShareHost.stopScreenShareService();
        if (isInCall && isCallConnected && isVideo && !isGaming) {
            mainHandler.removeCallbacks(cameraFrameTick);
            mainHandler.postDelayed(cameraFrameTick, 300);
        }
        updateCallLabels();
    }

    // ==================== ĐIỀU KHIỂN TRONG CUỘC GỌI ====================

    public void hangUp() {
        finishLocalCleanup(!isLocalSimulation);
    }

    private void finishLocalCleanup(boolean sendEndedSignal) {
        String cid = activeCallId;
        isInCall = false;
        isCallConnected = false;
        isLocalSimulation = false;
        hasRemoteVisual = false;
        remoteFrameKind = "none";
        activeCallId = "";
        CallListenerService.isCallActiveInUi = false;

        stopWorkers();
        mainHandler.removeCallbacks(timerTick);
        mainHandler.removeCallbacks(cameraFrameTick);
        mediaEngine.stopAll();
        if (screenShareHost != null) screenShareHost.stopScreenShareService();
        closeCamera();
        CallListenerService.clearIncomingAlert(getContext());
        cancelIncomingNotification();
        sound.playCallEnded();
        configureAudio(false);
        localStore.setPrefetchPaused(false);

        if (sendEndedSignal && cid != null && !cid.isEmpty() && !cid.startsWith("sim_")) {
            api.sendCallSignal("ended", cid, "", "", false, false);
        }

        remoteStreamView.setImageDrawable(null);
        remoteStreamView.setVisibility(View.GONE);
        incomingOverlay.setVisibility(View.GONE);
        fullDashboard.setVisibility(View.GONE);
        floatingBar.setVisibility(View.GONE);
        setVisibility(View.GONE);
        if (listener != null) listener.onCallActiveChanged(false);
    }

    private void stopWorkers() {
        if (ringWaitThread != null) {
            ringWaitThread.interrupt();
            ringWaitThread = null;
        }
        if (audioSyncThread != null) {
            audioSyncThread.interrupt();
            audioSyncThread = null;
        }
        if (videoSyncThread != null) {
            videoSyncThread.interrupt();
            videoSyncThread = null;
        }
        if (incomingWatcherThread != null) {
            incomingWatcherThread.interrupt();
            incomingWatcherThread = null;
        }
    }

    private void showDashboard() {
        floatingBar.setVisibility(View.GONE);
        fullDashboard.setVisibility(View.VISIBLE);
        syncCameraVisibility();
    }

    private void minimizeDashboard() {
        fullDashboard.setVisibility(View.GONE);
        floatingBar.setVisibility(View.VISIBLE);
        closeCamera();
    }

    private void toggleMic() {
        isMicMuted = !isMicMuted;
        mediaEngine.setMicMuted(isMicMuted);
        AudioManager am = (AudioManager) getContext().getSystemService(Context.AUDIO_SERVICE);
        if (am != null) am.setMicrophoneMute(isMicMuted);
        updateCallLabels();
    }

    private void toggleGamingMode() {
        isGaming = !isGaming;
        if (isGaming) {
            isVideo = false;
            closeCamera();
            sound.playGamingMode();
        }
        syncCameraVisibility();
        updateCallLabels();
    }

    private void toggleCamera() {
        if (isGaming) {
            UiKit.toast(getContext(), "Tắt Gaming Mode trước để mở Camera HD!");
            return;
        }
        isVideo = !isVideo;
        syncCameraVisibility();
        if (isVideo && isCallConnected && !mediaEngine.isScreenSharing()) {
            mainHandler.removeCallbacks(cameraFrameTick);
            mainHandler.postDelayed(cameraFrameTick, 300);
        }
        updateCallLabels();
    }

    private void toggleSpeaker() {
        isSpeakerOn = !isSpeakerOn;
        AudioManager am = (AudioManager) getContext().getSystemService(Context.AUDIO_SERVICE);
        if (am != null) {
            am.setMode(AudioManager.MODE_IN_COMMUNICATION);
            am.setSpeakerphoneOn(isSpeakerOn);
        }
        updateCallLabels();
    }

    private void syncCameraVisibility() {
        boolean showCam = isInCall && isVideo && !isGaming && fullDashboard.getVisibility() == View.VISIBLE;
        cameraTexture.setVisibility(showCam ? View.VISIBLE : View.GONE);
        btnFlipCam.setVisibility(showCam ? View.VISIBLE : View.GONE);

        if (showCam) {
            FrameLayout.LayoutParams lp;
            if (hasRemoteVisual) {
                lp = new FrameLayout.LayoutParams(UiKit.dp(getContext(), 102), UiKit.dp(getContext(), 146), Gravity.TOP | Gravity.END);
                lp.setMargins(0, UiKit.dp(getContext(), 106), UiKit.dp(getContext(), 16), 0);
            } else {
                lp = new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT);
            }
            cameraTexture.setLayoutParams(lp);
        }

        if (hasRemoteVisual) {
            darkBackdrop.setBackgroundColor(0x22000000);
            centerInfoBox.setVisibility(View.INVISIBLE);
        } else {
            darkBackdrop.setBackgroundColor(showCam ? 0x55000000 : 0xFF0A0C12);
            centerInfoBox.setVisibility(View.VISIBLE);
        }

        if (showCam && cameraTexture.isAvailable()) openCamera();
        else if (!showCam) closeCamera();
    }

    private void updateCallLabels() {
        String dur = String.format(Locale.US, "%02d:%02d", elapsedSec / 60, elapsedSec % 60);
        boolean sharing = mediaEngine.isScreenSharing();
        targetTitle.setText(activeTargetName);

        if (!isCallConnected) {
            statusText.setText("Đang đổ chuông...");
            statusText.setTextColor(UiKit.ORANGE);
            subStatusText.setText("Chờ người nhận bấm Chấp nhận (tự huỷ sau 45s)");
            modeBadge.setText("ĐANG ĐỔ CHUÔNG...");
            modeBadge.setTextColor(UiKit.ORANGE);
            floatingSub.setText("Đang đổ chuông... Chờ bắt máy");
            floatingSub.setTextColor(UiKit.ORANGE);
            hangupBtn.setText("☎ Huỷ cuộc gọi");
        } else {
            statusText.setText((isLocalSimulation ? "Kiểm thử cục bộ · " : "Đã kết nối · ") + dur);
            statusText.setTextColor(UiKit.GREEN);
            subStatusText.setText(sharing
                    ? "🖥 Đang chia sẻ toàn màn hình Android"
                    : "Thoại HD 16kHz + AGC to rõ · Luồng tiếng tách riêng");
            if (sharing) {
                modeBadge.setText("🖥 SHARE MH · " + dur);
                modeBadge.setTextColor(CYAN);
            } else if ("screen".equals(remoteFrameKind)) {
                modeBadge.setText("🖥 XEM MH · " + dur);
                modeBadge.setTextColor(CYAN);
            } else {
                modeBadge.setText((isGaming ? "GAMING · " : (isVideo ? "VIDEO · " : "HD 16KHZ · ")) + dur);
                modeBadge.setTextColor(UiKit.GREEN);
            }
            floatingSub.setText(sharing ? ("🖥 Đang Share MH · " + dur) : ("Đã kết nối · " + dur));
            floatingSub.setTextColor(sharing ? CYAN : UiKit.GREEN);
            hangupBtn.setText("☎ Kết thúc cuộc gọi");
        }

        floatingTitle.setText((sharing ? "🖥 " : (isGaming ? "🎮 " : (isVideo ? "📹 " : "📞 "))) + activeTargetName);
        floatingActionBtn.setText(sharing ? "Dừng Share" : "Mở gọi");
        floatingActionBtn.setBackground(UiKit.rounded(sharing ? CYAN : UiKit.GREEN, 12, getContext()));

        if ("screen".equals(remoteFrameKind)) {
            streamBanner.setText("🖥 Đang xem màn hình của " + activeTargetName);
            streamBanner.setVisibility(View.VISIBLE);
        } else if (sharing) {
            streamBanner.setText("🖥 Đang chia sẻ màn hình · Bấm Thu nhỏ hoặc Home để chia sẻ app khác");
            streamBanner.setVisibility(View.VISIBLE);
        } else {
            streamBanner.setVisibility(View.GONE);
        }

        btnMic.setText(isMicMuted ? "Tắt Mic" : "Micro");
        btnMic.setBackground(UiKit.rounded(isMicMuted ? UiKit.RED : 0x77000000, 14, getContext()));

        btnCam.setText(isVideo ? "Cam Bật" : "Camera");
        btnCam.setBackground(UiKit.rounded(isVideo ? UiKit.BLUE : 0x77000000, 14, getContext()));

        btnShare.setText(sharing ? "Dừng MH" : "Share MH");
        btnShare.setBackground(UiKit.rounded(sharing ? CYAN : 0x77000000, 14, getContext()));
        btnShare.setAlpha(isCallConnected ? 1.0f : 0.48f);

        btnSpeaker.setText(isSpeakerOn ? "Loa ngoài" : "Loa trong");
        btnSpeaker.setBackground(UiKit.rounded(isSpeakerOn ? UiKit.GREEN : 0x77000000, 14, getContext()));

        btnGame.setText(isGaming ? "Game ON" : "Game");
        btnGame.setBackground(UiKit.rounded(isGaming ? UiKit.ORANGE : 0x77000000, 14, getContext()));
    }

    private void configureAudio(boolean active) {
        try {
            AudioManager am = (AudioManager) getContext().getSystemService(Context.AUDIO_SERVICE);
            if (am == null) return;
            if (active) {
                am.setMode(AudioManager.MODE_IN_COMMUNICATION);
                am.setSpeakerphoneOn(isSpeakerOn);
                am.setMicrophoneMute(false);
                int maxVol = am.getStreamMaxVolume(AudioManager.STREAM_VOICE_CALL);
                int curVol = am.getStreamVolume(AudioManager.STREAM_VOICE_CALL);
                int targetVol = Math.max(1, (int) Math.ceil(maxVol * 0.85));
                if (curVol < targetVol) {
                    am.setStreamVolume(AudioManager.STREAM_VOICE_CALL, targetVol, 0);
                }
            } else {
                am.setSpeakerphoneOn(false);
                am.setMicrophoneMute(false);
                am.setMode(AudioManager.MODE_NORMAL);
            }
        } catch (Throwable ignored) {}
    }

    private void openCamera() {
        if (getContext().checkSelfPermission(Manifest.permission.CAMERA) != PackageManager.PERMISSION_GRANTED) {
            return;
        }
        closeCamera();
        try {
            CameraManager cm = (CameraManager) getContext().getSystemService(Context.CAMERA_SERVICE);
            if (cm == null) return;
            String chosenId = null;
            int wantFacing = isFrontCamera ? CameraCharacteristics.LENS_FACING_FRONT : CameraCharacteristics.LENS_FACING_BACK;
            for (String id : cm.getCameraIdList()) {
                Integer facing = cm.getCameraCharacteristics(id).get(CameraCharacteristics.LENS_FACING);
                if (facing != null && facing == wantFacing) {
                    chosenId = id;
                    break;
                }
            }
            if (chosenId == null && cm.getCameraIdList().length > 0) chosenId = cm.getCameraIdList()[0];
            if (chosenId == null) return;

            cm.openCamera(chosenId, new CameraDevice.StateCallback() {
                @Override
                public void onOpened(CameraDevice camera) {
                    cameraDevice = camera;
                    startCameraPreview();
                }
                @Override public void onDisconnected(CameraDevice camera) { closeCamera(); }
                @Override public void onError(CameraDevice camera, int error) { closeCamera(); }
            }, mainHandler);
        } catch (Throwable ignored) {}
    }

    private void startCameraPreview() {
        if (cameraDevice == null || !cameraTexture.isAvailable()) return;
        try {
            SurfaceTexture st = cameraTexture.getSurfaceTexture();
            if (st == null) return;
            st.setDefaultBufferSize(720, 1280);
            Surface surface = new Surface(st);
            CaptureRequest.Builder req = cameraDevice.createCaptureRequest(CameraDevice.TEMPLATE_PREVIEW);
            req.addTarget(surface);
            //noinspection deprecation
            cameraDevice.createCaptureSession(Collections.singletonList(surface), new CameraCaptureSession.StateCallback() {
                @Override
                public void onConfigured(CameraCaptureSession session) {
                    if (cameraDevice == null) return;
                    captureSession = session;
                    try {
                        session.setRepeatingRequest(req.build(), null, mainHandler);
                    } catch (Throwable ignored) {}
                }
                @Override public void onConfigureFailed(CameraCaptureSession session) {}
            }, mainHandler);
        } catch (Throwable ignored) {}
    }

    public void closeCamera() {
        try {
            if (captureSession != null) {
                captureSession.close();
                captureSession = null;
            }
            if (cameraDevice != null) {
                cameraDevice.close();
                cameraDevice = null;
            }
        } catch (Throwable ignored) {}
    }

    public void releaseAll() {
        CallListenerService.isCallActiveInUi = false;
        stopWorkers();
        mainHandler.removeCallbacks(timerTick);
        mainHandler.removeCallbacks(cameraFrameTick);
        mediaEngine.stopAll();
        closeCamera();
        cancelIncomingNotification();
    }

    private static String extractInitials(String name) {
        if (name == null) return "SA";
        String trimmed = name.trim();
        if (trimmed.isEmpty()) return "SA";
        String[] parts = trimmed.split("\\s+");
        if (parts.length >= 2) {
            return ("" + parts[0].charAt(0) + parts[parts.length - 1].charAt(0)).toUpperCase(Locale.ROOT);
        }
        return trimmed.substring(0, Math.min(2, trimmed.length())).toUpperCase(Locale.ROOT);
    }
}
