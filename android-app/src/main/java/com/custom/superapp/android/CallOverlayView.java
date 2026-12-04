package com.custom.superapp.android;

import android.Manifest;
import android.app.AlertDialog;
import android.content.Context;
import android.content.pm.PackageManager;
import android.graphics.Color;
import android.graphics.SurfaceTexture;
import android.hardware.camera2.CameraCaptureSession;
import android.hardware.camera2.CameraCharacteristics;
import android.hardware.camera2.CameraDevice;
import android.hardware.camera2.CameraManager;
import android.hardware.camera2.CaptureRequest;
import android.media.AudioManager;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.Surface;
import android.view.TextureView;
import android.view.View;
import android.widget.FrameLayout;
import android.widget.LinearLayout;
import android.widget.TextView;

import java.util.Collections;
import java.util.Locale;
import java.util.UUID;

/**
 * Hệ thống Gọi thoại / Video Call HD (Camera2 thật) / Gaming Voice Mode 20kbps đồng bộ tín hiệu Android <-> iPhone.
 */
public final class CallOverlayView extends FrameLayout {
    private final ApiClient api;
    private final LocalCacheStore localStore;
    private final SoundEngine sound;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    public interface CallStateListener {
        void onCallActiveChanged(boolean inCall);
    }

    private final CallStateListener listener;
    private final LinearLayout floatingBar;
    private final TextView floatingTitle;
    private final TextView floatingSub;
    private final FrameLayout fullDashboard;
    private final TextureView cameraTexture;
    private final View darkBackdrop;
    private final TextView modeBadge;
    private final TextView targetTitle;
    private final TextView timerText;
    private final TextView btnMic;
    private final TextView btnGame;
    private final TextView btnCam;
    private final TextView btnSpeaker;
    private final TextView btnFlipCam;

    private boolean isInCall = false;
    private boolean isVideo = false;
    private boolean isGaming = false;
    private boolean isMicMuted = false;
    private boolean isSpeakerOn = true;
    private boolean isFrontCamera = true;
    private String activeCallId = "";
    private String activeTargetName = "";
    private int elapsedSec = 0;

    private CameraDevice cameraDevice;
    private CameraCaptureSession captureSession;
    private AlertDialog incomingDialog;

    private final Runnable timerTick = new Runnable() {
        @Override
        public void run() {
            if (!isInCall) return;
            elapsedSec++;
            updateCallLabels();
            mainHandler.postDelayed(this, 1000);
        }
    };

    public CallOverlayView(Context ctx, ApiClient api, LocalCacheStore localStore, SoundEngine sound, CallStateListener listener) {
        super(ctx);
        this.api = api;
        this.localStore = localStore;
        this.sound = sound;
        this.listener = listener;
        setVisibility(View.GONE);

        // 1. Thanh nổi cuộc gọi phía trên cùng (xuyên suốt 5 tab khi thu nhỏ)
        floatingBar = new LinearLayout(ctx);
        floatingBar.setOrientation(LinearLayout.HORIZONTAL);
        floatingBar.setGravity(Gravity.CENTER_VERTICAL);
        floatingBar.setBackground(UiKit.roundedStroke(0xEE10141F, UiKit.ORANGE, 16, ctx));
        floatingBar.setPadding(UiKit.dp(ctx, 14), UiKit.dp(ctx, 10), UiKit.dp(ctx, 12), UiKit.dp(ctx, 10));
        floatingBar.setVisibility(View.GONE);

        LinearLayout infoCol = new LinearLayout(ctx);
        infoCol.setOrientation(LinearLayout.VERTICAL);
        floatingTitle = UiKit.label(ctx, "Cuộc gọi", 13, Color.WHITE, true);
        floatingSub = UiKit.label(ctx, "00:00", 11, UiKit.GREEN, false);
        infoCol.addView(floatingTitle);
        infoCol.addView(floatingSub);
        infoCol.setOnClickListener(v -> showDashboard());
        floatingBar.addView(infoCol, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));

        TextView miniEnd = UiKit.secondaryButton(ctx, "Tắt", UiKit.RED, Color.WHITE, v -> hangUp());
        floatingBar.addView(miniEnd);

        FrameLayout.LayoutParams fbLp = new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP);
        fbLp.setMargins(UiKit.dp(ctx, 12), UiKit.dp(ctx, 44), UiKit.dp(ctx, 12), 0);
        addView(floatingBar, fbLp);

        // 2. Màn hình cuộc gọi toàn màn hình
        fullDashboard = new FrameLayout(ctx);
        fullDashboard.setBackgroundColor(0xFF0A0C12);
        fullDashboard.setVisibility(View.GONE);
        fullDashboard.setClickable(true);
        addView(fullDashboard, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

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
        content.setPadding(UiKit.dp(ctx, 20), UiKit.dp(ctx, 48), UiKit.dp(ctx, 20), UiKit.dp(ctx, 36));
        fullDashboard.addView(content, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        // Header
        LinearLayout header = new LinearLayout(ctx);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        TextView minimizeBtn = UiKit.secondaryButton(ctx, "▾ Thu nhỏ", 0x77000000, Color.WHITE, v -> minimizeDashboard());
        header.addView(minimizeBtn);

        View sp1 = new View(ctx);
        header.addView(sp1, new LinearLayout.LayoutParams(0, 1, 1f));

        modeBadge = UiKit.pillBadge(ctx, "HD VOICE", 0x4422C55E, UiKit.GREEN);
        header.addView(modeBadge);

        btnFlipCam = UiKit.secondaryButton(ctx, "↻", 0x77000000, Color.WHITE, v -> {
            isFrontCamera = !isFrontCamera;
            closeCamera();
            openCamera();
        });
        LinearLayout.LayoutParams flipLp = UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 8), 0, 0, 0);
        header.addView(btnFlipCam, flipLp);
        content.addView(header);

        // Center info
        LinearLayout center = new LinearLayout(ctx);
        center.setOrientation(LinearLayout.VERTICAL);
        center.setGravity(Gravity.CENTER);
        targetTitle = UiKit.label(ctx, "Squad Voice", 24, Color.WHITE, true);
        targetTitle.setGravity(Gravity.CENTER);
        timerText = UiKit.label(ctx, "Đang kết nối...", 15, 0xCCFFFFFF, false);
        timerText.setGravity(Gravity.CENTER);
        center.addView(targetTitle);
        center.addView(timerText, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 8), 0, 0));
        content.addView(center, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f));

        // Control row
        LinearLayout controls = new LinearLayout(ctx);
        controls.setOrientation(LinearLayout.HORIZONTAL);
        controls.setGravity(Gravity.CENTER);

        btnMic = makeControlBtn(ctx, "Mic Bật", v -> toggleMic());
        btnGame = makeControlBtn(ctx, "Game Mode", v -> toggleGamingMode());
        btnCam = makeControlBtn(ctx, "Camera", v -> toggleCamera());
        btnSpeaker = makeControlBtn(ctx, "Loa ngoài", v -> toggleSpeaker());

        controls.addView(btnMic, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        controls.addView(btnGame, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        controls.addView(btnCam, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        controls.addView(btnSpeaker, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        content.addView(controls, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 18)));

        TextView hangupBtn = UiKit.secondaryButton(ctx, "☎ Kết thúc cuộc gọi", UiKit.RED, Color.WHITE, v -> hangUp());
        hangupBtn.setTextSize(16);
        hangupBtn.setPadding(0, UiKit.dp(ctx, 15), 0, UiKit.dp(ctx, 15));
        content.addView(hangupBtn, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
    }

    private TextView makeControlBtn(Context ctx, String text, OnClickListener listener) {
        TextView tv = UiKit.label(ctx, text, 12, Color.WHITE, true);
        tv.setGravity(Gravity.CENTER);
        tv.setBackground(UiKit.rounded(0x66000000, 14, ctx));
        tv.setPadding(UiKit.dp(ctx, 6), UiKit.dp(ctx, 13), UiKit.dp(ctx, 6), UiKit.dp(ctx, 13));
        tv.setOnClickListener(listener);
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f);
        p.setMargins(UiKit.dp(ctx, 4), 0, UiKit.dp(ctx, 4), 0);
        tv.setLayoutParams(p);
        return tv;
    }

    public boolean isInCall() {
        return isInCall;
    }

    public void startOutgoingCall(String chatId, String targetName, String calleeUserId, boolean video, boolean gaming) {
        isInCall = true;
        isVideo = video && !gaming;
        isGaming = gaming;
        isMicMuted = false;
        isSpeakerOn = true;
        activeTargetName = targetName;
        activeCallId = "call_" + UUID.randomUUID().toString().substring(0, 8);
        elapsedSec = 0;

        localStore.setPrefetchPaused(true);
        configureAudio(true);
        if (gaming) sound.playGamingMode();
        sound.startRingback();

        if (calleeUserId != null && !calleeUserId.isEmpty()) {
            api.sendCallSignal("ring", activeCallId, calleeUserId, chatId, isVideo, isGaming);
        }

        setVisibility(View.VISIBLE);
        showDashboard();
        updateCallLabels();
        if (listener != null) listener.onCallActiveChanged(true);

        String cid = activeCallId;
        mainHandler.postDelayed(() -> {
            if (isInCall && cid.equals(activeCallId)) {
                sound.playCallConnected();
                mainHandler.removeCallbacks(timerTick);
                mainHandler.postDelayed(timerTick, 1000);
                updateCallLabels();
            }
        }, 2000);
    }

    public void showIncomingCallPrompt(Models.IncomingCallSignal sig) {
        if (isInCall || (incomingDialog != null && incomingDialog.isShowing())) return;
        sound.startIncomingRingtone();
        String title = (sig.isVideo ? "📹 Cuộc gọi Video đến" : "📞 Cuộc gọi Thoại đến");
        String caller = sig.callerName + (sig.callerUsername.isEmpty() ? "" : " (@" + sig.callerUsername + ")");

        incomingDialog = new AlertDialog.Builder(getContext())
                .setTitle(title)
                .setMessage(caller + " đang gọi cho bạn từ SuperApp VN")
                .setCancelable(false)
                .setPositiveButton("Nghe máy", (d, w) -> {
                    isInCall = true;
                    isVideo = sig.isVideo && !sig.isGamingMode;
                    isGaming = sig.isGamingMode;
                    isMicMuted = false;
                    isSpeakerOn = true;
                    activeCallId = sig.callId;
                    activeTargetName = caller;
                    elapsedSec = 0;
                    localStore.setPrefetchPaused(true);
                    configureAudio(true);
                    sound.playCallConnected();
                    api.sendCallSignal("accepted", sig.callId, "", "", isVideo, isGaming);
                    setVisibility(View.VISIBLE);
                    showDashboard();
                    updateCallLabels();
                    mainHandler.removeCallbacks(timerTick);
                    mainHandler.postDelayed(timerTick, 1000);
                    if (listener != null) listener.onCallActiveChanged(true);
                })
                .setNegativeButton("Từ chối", (d, w) -> {
                    sound.playCallEnded();
                    api.sendCallSignal("ended", sig.callId, "", "", false, false);
                })
                .create();
        incomingDialog.show();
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

    public void hangUp() {
        if (!isInCall) return;
        String cid = activeCallId;
        isInCall = false;
        mainHandler.removeCallbacks(timerTick);
        closeCamera();
        sound.playCallEnded();
        configureAudio(false);
        localStore.setPrefetchPaused(false);
        if (cid != null && !cid.isEmpty()) {
            api.sendCallSignal("ended", cid, "", "", false, false);
        }
        fullDashboard.setVisibility(View.GONE);
        floatingBar.setVisibility(View.GONE);
        setVisibility(View.GONE);
        if (listener != null) listener.onCallActiveChanged(false);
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
        updateCallLabels();
    }

    private void toggleSpeaker() {
        isSpeakerOn = !isSpeakerOn;
        AudioManager am = (AudioManager) getContext().getSystemService(Context.AUDIO_SERVICE);
        if (am != null) am.setSpeakerphoneOn(isSpeakerOn);
        updateCallLabels();
    }

    private void syncCameraVisibility() {
        boolean showCam = isInCall && isVideo && !isGaming && fullDashboard.getVisibility() == View.VISIBLE;
        cameraTexture.setVisibility(showCam ? View.VISIBLE : View.GONE);
        btnFlipCam.setVisibility(showCam ? View.VISIBLE : View.GONE);
        darkBackdrop.setBackgroundColor(showCam ? 0x55000000 : 0xFF0A0C12);
        if (showCam && cameraTexture.isAvailable()) openCamera();
        else if (!showCam) closeCamera();
    }

    private void updateCallLabels() {
        String dur = String.format(Locale.US, "%02d:%02d", elapsedSec / 60, elapsedSec % 60);
        targetTitle.setText(activeTargetName);
        timerText.setText(elapsedSec == 0 ? "Đang đổ chuông..." : "Đã kết nối · " + dur);
        floatingTitle.setText((isGaming ? "🎮 " : (isVideo ? "📹 " : "📞 ")) + activeTargetName);
        floatingSub.setText((isGaming ? "Gaming 20kbps · " : "SuperApp Call · ") + dur);

        modeBadge.setText(isGaming ? "GAMING · 20KBPS" : (isVideo ? "HD VIDEO" : "HD VOICE"));
        modeBadge.setTextColor(isGaming ? UiKit.ORANGE : UiKit.GREEN);

        btnMic.setText(isMicMuted ? "Mic Tắt" : "Mic Bật");
        btnMic.setBackground(UiKit.rounded(isMicMuted ? UiKit.RED : 0x66000000, 14, getContext()));

        btnGame.setText(isGaming ? "Game ON" : "Game Mode");
        btnGame.setBackground(UiKit.rounded(isGaming ? UiKit.ORANGE : 0x66000000, 14, getContext()));

        btnCam.setText(isVideo ? "Cam Bật" : "Cam Tắt");
        btnCam.setBackground(UiKit.rounded(isVideo ? UiKit.BLUE : 0x66000000, 14, getContext()));

        btnSpeaker.setText(isSpeakerOn ? "Loa ngoài" : "Loa trong");
        btnSpeaker.setBackground(UiKit.rounded(isSpeakerOn ? UiKit.GREEN : 0x66000000, 14, getContext()));
    }

    private void configureAudio(boolean active) {
        try {
            AudioManager am = (AudioManager) getContext().getSystemService(Context.AUDIO_SERVICE);
            if (am == null) return;
            if (active) {
                am.setMode(AudioManager.MODE_IN_COMMUNICATION);
                am.setSpeakerphoneOn(isSpeakerOn);
                am.setMicrophoneMute(false);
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
}
