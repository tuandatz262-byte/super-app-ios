package com.custom.superapp.android;

import android.Manifest;
import android.content.Context;
import android.content.pm.PackageManager;
import android.graphics.Bitmap;
import android.graphics.PixelFormat;
import android.hardware.display.DisplayManager;
import android.hardware.display.VirtualDisplay;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioRecord;
import android.media.AudioTrack;
import android.media.Image;
import android.media.ImageReader;
import android.media.MediaRecorder;
import android.media.audiofx.AcousticEchoCanceler;
import android.media.audiofx.NoiseSuppressor;
import android.media.projection.MediaProjection;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;

import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;

/**
 * Động cơ truyền thông Thời Gian Thực cho Android (v2.7.0 Official):
 * - Thu & phát thoại 2 chiều chuẩn ITU-T G.711 μ-law 8kHz (khớp 100% bit-for-bit với iPhone RealTimeCallMediaEngine.swift)
 * - Lọc vọng (AcousticEchoCanceler) + Lọc ồn (NoiseSuppressor)
 * - Chia sẻ toàn màn hình Android bằng MediaProjection + VirtualDisplay + ImageReader (hoạt động ngay cả ngoài app!).
 */
public final class CallMediaEngine {
    public static final class FramePacket {
        public final String kind;
        public final byte[] jpeg;

        public FramePacket(String kind, byte[] jpeg) {
            this.kind = kind;
            this.jpeg = jpeg;
        }
    }

    private final Object mediaLock = new Object();
    private final ByteArrayOutputStream outboundAudio = new ByteArrayOutputStream(4096);
    private FramePacket latestOutboundFrame = null;

    private volatile boolean audioRunning = false;
    private volatile boolean micMuted = false;
    private volatile boolean screenSharing = false;

    private AudioRecord audioRecord;
    private AcousticEchoCanceler echoCanceler;
    private NoiseSuppressor noiseSuppressor;
    private AudioTrack audioTrack;
    private Thread captureThread;

    private MediaProjection mediaProjection;
    private MediaProjection.Callback projectionCallback;
    private VirtualDisplay virtualDisplay;
    private ImageReader screenReader;
    private HandlerThread screenThread;
    private long lastScreenCaptureMs = 0L;

    // ==================== ITU-T G.711 μ-law 8kHz Codec ====================

    public static byte linearToMuLaw(short sample) {
        final int bias = 0x84;
        final int clip = 32635;
        int pcm = sample;
        int sign = 0;
        if (pcm < 0) {
            sign = 0x80;
            pcm = -pcm;
        }
        if (pcm > clip) pcm = clip;
        pcm += bias;

        int exponent = 7;
        int expMask = 0x4000;
        while (exponent > 0 && (pcm & expMask) == 0) {
            exponent--;
            expMask >>= 1;
        }
        int mantissa = (pcm >> (exponent + 3)) & 0x0F;
        return (byte) (~(sign | (exponent << 4) | mantissa) & 0xFF);
    }

    public static short muLawToLinear(byte ulawByte) {
        int u = (~(ulawByte & 0xFF)) & 0xFF;
        int sign = u & 0x80;
        int exponent = (u >> 4) & 0x07;
        int mantissa = u & 0x0F;
        int sample = ((mantissa << 3) + 0x84) << exponent;
        sample -= 0x84;
        int signed = (sign != 0) ? -sample : sample;
        if (signed < -32768) signed = -32768;
        if (signed > 32767) signed = 32767;
        return (short) signed;
    }

    // ==================== 2-Way Live Voice (AudioRecord + AudioTrack) ====================

    public void setMicMuted(boolean muted) {
        micMuted = muted;
        if (muted) {
            synchronized (mediaLock) {
                outboundAudio.reset();
            }
        }
    }

    public boolean isScreenSharing() {
        return screenSharing;
    }

    public void startAudio(Context ctx) {
        stopAudio();
        audioRunning = true;

        // 1. Khởi tạo loa phát thoại 8000Hz mono PCM 16-bit
        try {
            int minOut = AudioTrack.getMinBufferSize(
                    8000,
                    AudioFormat.CHANNEL_OUT_MONO,
                    AudioFormat.ENCODING_PCM_16BIT
            );
            int trackBuf = Math.max(minOut * 2, 4096);
            audioTrack = new AudioTrack.Builder()
                    .setAudioAttributes(new AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build())
                    .setAudioFormat(new AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(8000)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build())
                    .setBufferSizeInBytes(trackBuf)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .build();
            audioTrack.play();
        } catch (Throwable ignored) {
            audioTrack = null;
        }

        // 2. Khởi tạo Micro thu âm thoại 8000Hz mono có lọc vọng AEC + lọc ồn NS
        if (ctx.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            return;
        }
        try {
            int minIn = AudioRecord.getMinBufferSize(
                    8000,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT
            );
            int recBuf = Math.max(minIn * 2, 4096);
            audioRecord = new AudioRecord(
                    MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                    8000,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    recBuf
            );
            if (audioRecord.getState() != AudioRecord.STATE_INITIALIZED) {
                audioRecord.release();
                audioRecord = null;
                return;
            }
            int sid = audioRecord.getAudioSessionId();
            try {
                if (AcousticEchoCanceler.isAvailable()) {
                    echoCanceler = AcousticEchoCanceler.create(sid);
                    if (echoCanceler != null) echoCanceler.setEnabled(true);
                }
            } catch (Throwable ignored) {}
            try {
                if (NoiseSuppressor.isAvailable()) {
                    noiseSuppressor = NoiseSuppressor.create(sid);
                    if (noiseSuppressor != null) noiseSuppressor.setEnabled(true);
                }
            } catch (Throwable ignored) {}

            audioRecord.startRecording();
            final AudioRecord rec = audioRecord;
            captureThread = new Thread(() -> {
                short[] pcm = new short[640]; // 80ms @ 8kHz
                byte[] encoded = new byte[640];
                while (audioRunning) {
                    int n;
                    try {
                        n = rec.read(pcm, 0, pcm.length);
                    } catch (Throwable e) {
                        break;
                    }
                    if (n <= 0) continue;
                    if (micMuted) continue;

                    for (int i = 0; i < n; i++) {
                        encoded[i] = linearToMuLaw(pcm[i]);
                    }
                    synchronized (mediaLock) {
                        if (outboundAudio.size() > 14000) {
                            outboundAudio.reset();
                        }
                        outboundAudio.write(encoded, 0, n);
                    }
                }
            }, "SuperApp-VoiceCapture");
            captureThread.setDaemon(true);
            captureThread.start();
        } catch (Throwable ignored) {
            audioRecord = null;
        }
    }

    public byte[] drainOutboundAudio() {
        synchronized (mediaLock) {
            if (outboundAudio.size() == 0) return null;
            byte[] out = outboundAudio.toByteArray();
            outboundAudio.reset();
            return out;
        }
    }

    public void enqueueRemoteAudio(byte[] ulawData) {
        AudioTrack track = audioTrack;
        if (!audioRunning || track == null || ulawData == null || ulawData.length == 0) return;
        short[] pcm = new short[ulawData.length];
        for (int i = 0; i < ulawData.length; i++) {
            pcm[i] = muLawToLinear(ulawData[i]);
        }
        try {
            track.write(pcm, 0, pcm.length);
        } catch (Throwable ignored) {}
    }

    public void stopAudio() {
        audioRunning = false;
        if (captureThread != null) {
            captureThread.interrupt();
            captureThread = null;
        }
        try {
            if (echoCanceler != null) {
                echoCanceler.release();
                echoCanceler = null;
            }
        } catch (Throwable ignored) {}
        try {
            if (noiseSuppressor != null) {
                noiseSuppressor.release();
                noiseSuppressor = null;
            }
        } catch (Throwable ignored) {}
        try {
            if (audioRecord != null) {
                audioRecord.stop();
                audioRecord.release();
                audioRecord = null;
            }
        } catch (Throwable ignored) {
            audioRecord = null;
        }
        try {
            if (audioTrack != null) {
                audioTrack.pause();
                audioTrack.flush();
                audioTrack.stop();
                audioTrack.release();
                audioTrack = null;
            }
        } catch (Throwable ignored) {
            audioTrack = null;
        }
        synchronized (mediaLock) {
            outboundAudio.reset();
        }
    }

    // ==================== Camera & Full-Device MediaProjection Screen Share ====================

    public void pushCameraJpeg(byte[] jpeg) {
        if (jpeg == null || jpeg.length == 0 || screenSharing) return;
        synchronized (mediaLock) {
            if (!screenSharing) {
                latestOutboundFrame = new FramePacket("camera", jpeg);
            }
        }
    }

    public FramePacket drainOutboundFrame() {
        synchronized (mediaLock) {
            FramePacket out = latestOutboundFrame;
            latestOutboundFrame = null;
            return out;
        }
    }

    public boolean startScreenShare(
            MediaProjection projection,
            int displayWidth,
            int displayHeight,
            int densityDpi,
            Runnable onSystemStopped
    ) {
        stopScreenShare();
        if (projection == null) return false;

        try {
            int maxDim = 540;
            float scale = Math.min(1.0f, (float) maxDim / Math.max(displayWidth, displayHeight));
            int capW = Math.max(180, (Math.round(displayWidth * scale) / 2) * 2);
            int capH = Math.max(180, (Math.round(displayHeight * scale) / 2) * 2);

            screenThread = new HandlerThread("SuperApp-ScreenShare");
            screenThread.start();
            Handler bgHandler = new Handler(screenThread.getLooper());
            Handler mainHandler = new Handler(Looper.getMainLooper());

            mediaProjection = projection;
            projectionCallback = new MediaProjection.Callback() {
                @Override
                public void onStop() {
                    stopScreenShare();
                    if (onSystemStopped != null) {
                        mainHandler.post(onSystemStopped);
                    }
                }
            };
            // Bắt buộc đăng ký Callback trước createVirtualDisplay trên Android 14/15!
            mediaProjection.registerCallback(projectionCallback, bgHandler);

            screenReader = ImageReader.newInstance(capW, capH, PixelFormat.RGBA_8888, 2);
            screenSharing = true;
            lastScreenCaptureMs = 0L;

            screenReader.setOnImageAvailableListener(reader -> {
                Image img = null;
                try {
                    img = reader.acquireLatestImage();
                    if (img == null || !screenSharing) return;
                    long now = System.currentTimeMillis();
                    if (now - lastScreenCaptureMs < 220L) return;
                    lastScreenCaptureMs = now;

                    Image.Plane plane = img.getPlanes()[0];
                    ByteBuffer buf = plane.getBuffer();
                    int pixelStride = plane.getPixelStride();
                    int rowStride = plane.getRowStride();
                    int rowPadding = rowStride - pixelStride * capW;
                    int bmpWidth = capW + (pixelStride > 0 ? rowPadding / pixelStride : 0);

                    Bitmap raw = Bitmap.createBitmap(bmpWidth, capH, Bitmap.Config.ARGB_8888);
                    raw.copyPixelsFromBuffer(buf);

                    Bitmap clean = (bmpWidth != capW)
                            ? Bitmap.createBitmap(raw, 0, 0, capW, capH)
                            : raw;

                    ByteArrayOutputStream baos = new ByteArrayOutputStream(24576);
                    clean.compress(Bitmap.CompressFormat.JPEG, 52, baos);
                    byte[] jpeg = baos.toByteArray();

                    if (clean != raw) clean.recycle();
                    raw.recycle();

                    if (jpeg.length > 0 && screenSharing) {
                        synchronized (mediaLock) {
                            latestOutboundFrame = new FramePacket("screen", jpeg);
                        }
                    }
                } catch (Throwable ignored) {
                } finally {
                    if (img != null) {
                        try { img.close(); } catch (Throwable ignored) {}
                    }
                }
            }, bgHandler);

            virtualDisplay = mediaProjection.createVirtualDisplay(
                    "SuperAppScreenShare",
                    capW,
                    capH,
                    Math.max(120, densityDpi),
                    DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR,
                    screenReader.getSurface(),
                    null,
                    bgHandler
            );
            return true;
        } catch (Throwable e) {
            stopScreenShare();
            return false;
        }
    }

    public void stopScreenShare() {
        screenSharing = false;
        synchronized (mediaLock) {
            if (latestOutboundFrame != null && "screen".equals(latestOutboundFrame.kind)) {
                latestOutboundFrame = null;
            }
        }
        try {
            if (virtualDisplay != null) {
                virtualDisplay.release();
                virtualDisplay = null;
            }
        } catch (Throwable ignored) {
            virtualDisplay = null;
        }
        try {
            if (screenReader != null) {
                screenReader.setOnImageAvailableListener(null, null);
                screenReader.close();
                screenReader = null;
            }
        } catch (Throwable ignored) {
            screenReader = null;
        }
        try {
            if (mediaProjection != null) {
                if (projectionCallback != null) {
                    mediaProjection.unregisterCallback(projectionCallback);
                }
                mediaProjection.stop();
                mediaProjection = null;
            }
        } catch (Throwable ignored) {
            mediaProjection = null;
        }
        projectionCallback = null;
        try {
            if (screenThread != null) {
                screenThread.quitSafely();
                screenThread = null;
            }
        } catch (Throwable ignored) {
            screenThread = null;
        }
    }

    public void stopAll() {
        stopScreenShare();
        stopAudio();
        synchronized (mediaLock) {
            latestOutboundFrame = null;
        }
    }
}
