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
import android.media.AudioManager;
import android.media.AudioRecord;
import android.media.AudioTrack;
import android.media.Image;
import android.media.ImageReader;
import android.media.MediaRecorder;
import android.media.audiofx.AcousticEchoCanceler;
import android.media.audiofx.AutomaticGainControl;
import android.media.audiofx.NoiseSuppressor;
import android.media.projection.MediaProjection;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.os.Process;

import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;
import java.util.concurrent.ArrayBlockingQueue;
import java.util.concurrent.TimeUnit;

/**
 * Động cơ truyền thông Thời Gian Thực cho Android (v2.8.0 Official — Wideband 16kHz Studio Voice):
 * - Thu & phát thoại 2 chiều chuẩn ITU-T G.711 μ-law 16kHz Wideband (khớp 100% với iPhone RealTimeCallMediaEngine.swift)
 * - Tự động khuếch đại Micro AGC (phần cứng + phần mềm tanh) chống nhỏ tiếng, lọc vọng AEC + lọc ồn NS
 * - Luồng phát AudioTrack tách riêng qua hàng đợi không chặn mạng -> hết hoàn toàn chập chờn / rớt tiếng!
 * - Chia sẻ toàn màn hình Android bằng MediaProjection + VirtualDisplay + ImageReader.
 */
public final class CallMediaEngine {
    public static final int VOICE_SAMPLE_RATE = 16000;

    public static final class FramePacket {
        public final String kind;
        public final byte[] jpeg;

        public FramePacket(String kind, byte[] jpeg) {
            this.kind = kind;
            this.jpeg = jpeg;
        }
    }

    private final Object mediaLock = new Object();
    private final ByteArrayOutputStream outboundAudio = new ByteArrayOutputStream(8192);
    private final ArrayBlockingQueue<short[]> playbackQueue = new ArrayBlockingQueue<>(16);
    private FramePacket latestOutboundFrame = null;

    private volatile boolean audioRunning = false;
    private volatile boolean micMuted = false;
    private volatile boolean screenSharing = false;
    private float agcGain = 4.2f;

    private AudioRecord audioRecord;
    private AcousticEchoCanceler echoCanceler;
    private NoiseSuppressor noiseSuppressor;
    private AutomaticGainControl hwAgc;
    private AudioTrack audioTrack;
    private Thread captureThread;
    private Thread playbackThread;

    private MediaProjection mediaProjection;
    private MediaProjection.Callback projectionCallback;
    private VirtualDisplay virtualDisplay;
    private ImageReader screenReader;
    private HandlerThread screenThread;
    private long lastScreenCaptureMs = 0L;

    // ==================== ITU-T G.711 μ-law 16kHz Wideband Codec ====================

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

    // ==================== 2-Way Wideband 16kHz Live Voice ====================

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

    public void startAudio(Context ctx, boolean speakerOn) {
        stopAudio();
        audioRunning = true;
        agcGain = 4.2f;
        playbackQueue.clear();

        // 1. Khởi tạo loa phát thoại Wideband 16kHz + luồng phát độc lập không bao giờ chặn mạng!
        try {
            int minOut = AudioTrack.getMinBufferSize(
                    VOICE_SAMPLE_RATE,
                    AudioFormat.CHANNEL_OUT_MONO,
                    AudioFormat.ENCODING_PCM_16BIT
            );
            int trackBuf = Math.max(minOut * 2, 8192);
            audioTrack = new AudioTrack.Builder()
                    .setAudioAttributes(new AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_VOICE_COMMUNICATION)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SPEECH)
                            .build())
                    .setAudioFormat(new AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(VOICE_SAMPLE_RATE)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build())
                    .setBufferSizeInBytes(trackBuf)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .build();
            audioTrack.setVolume(AudioTrack.getMaxVolume());
            audioTrack.play();

            // Khẳng định lại cổng loa ngoài sau khi AudioTrack chạy để đảm bảo tiếng phát to rõ!
            try {
                AudioManager am = (AudioManager) ctx.getSystemService(Context.AUDIO_SERVICE);
                if (am != null) {
                    am.setMode(AudioManager.MODE_IN_COMMUNICATION);
                    am.setSpeakerphoneOn(speakerOn);
                }
            } catch (Throwable ignored) {}

            final AudioTrack track = audioTrack;
            playbackThread = new Thread(() -> {
                try {
                    Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO);
                } catch (Throwable ignored) {}
                while (audioRunning) {
                    try {
                        short[] pcm = playbackQueue.poll(120, TimeUnit.MILLISECONDS);
                        if (pcm != null && pcm.length > 0 && audioRunning) {
                            track.write(pcm, 0, pcm.length);
                        }
                    } catch (InterruptedException e) {
                        break;
                    } catch (Throwable ignored) {}
                }
            }, "SuperApp-VoicePlayback");
            playbackThread.setDaemon(true);
            playbackThread.start();
        } catch (Throwable ignored) {
            audioTrack = null;
        }

        // 2. Khởi tạo Micro thu âm thoại 16kHz có Hardware AEC + NS + AGC + Software Adaptive AGC!
        if (ctx.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            return;
        }
        try {
            int minIn = AudioRecord.getMinBufferSize(
                    VOICE_SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT
            );
            int recBuf = Math.max(minIn * 2, 8192);
            audioRecord = new AudioRecord(
                    MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                    VOICE_SAMPLE_RATE,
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
            try {
                if (AutomaticGainControl.isAvailable()) {
                    hwAgc = AutomaticGainControl.create(sid);
                    if (hwAgc != null) hwAgc.setEnabled(true);
                }
            } catch (Throwable ignored) {}

            audioRecord.startRecording();
            final AudioRecord rec = audioRecord;
            captureThread = new Thread(() -> {
                try {
                    Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO);
                } catch (Throwable ignored) {}
                short[] pcm = new short[640]; // 40ms @ 16kHz
                byte[] encoded = new byte[640];
                while (audioRunning) {
                    int n;
                    try {
                        n = rec.read(pcm, 0, pcm.length);
                    } catch (Throwable e) {
                        break;
                    }
                    if (n <= 0 || micMuted) continue;

                    // Tính RMS của khung 40ms để điều khiển bộ khuếch đại tự động AGC (giọng to rõ, không bị nhỏ!)
                    double sumSq = 0.0;
                    for (int i = 0; i < n; i++) {
                        double f = pcm[i] / 32768.0;
                        sumSq += f * f;
                    }
                    float rms = (float) Math.sqrt(sumSq / n);
                    if (rms > 0.0045f) {
                        float desired = Math.min(8.5f, Math.max(2.4f, 0.28f / rms));
                        float alpha = (desired < agcGain) ? 0.28f : 0.07f;
                        agcGain = agcGain + (desired - agcGain) * alpha;
                    } else {
                        agcGain = agcGain + (2.5f - agcGain) * 0.04f;
                    }

                    final float g = agcGain;
                    for (int i = 0; i < n; i++) {
                        double boosted = Math.tanh((pcm[i] / 32768.0) * g);
                        int scaled = (int) Math.round(boosted * 32767.0);
                        if (scaled > 32767) scaled = 32767;
                        if (scaled < -32768) scaled = -32768;
                        encoded[i] = linearToMuLaw((short) scaled);
                    }

                    synchronized (mediaLock) {
                        outboundAudio.write(encoded, 0, n);
                        // Nếu quá 1.5s (24KB @ 16kHz) chỉ cắt bỏ phần cũ đầu hàng, KHÔNG xoá trắng bộ đệm!
                        if (outboundAudio.size() > 24000) {
                            byte[] all = outboundAudio.toByteArray();
                            outboundAudio.reset();
                            outboundAudio.write(all, all.length - 16000, 16000);
                        }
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

    /**
     * Giải mã gói âm thanh μ-law 16kHz từ đầu dây bên kia, khuếch đại mềm 1.75x + mượt mép 4ms
     * và đẩy không chặn vào hàng đợi phát liên tục!
     */
    public void enqueueRemoteAudio(byte[] ulawData) {
        if (!audioRunning || audioTrack == null || ulawData == null || ulawData.length == 0) return;
        int len = ulawData.length;
        short[] pcm = new short[len];
        int fadeLen = Math.min(64, len / 4); // 4ms mượt ở 16kHz
        for (int i = 0; i < len; i++) {
            short raw = muLawToLinear(ulawData[i]);
            double boosted = Math.tanh((raw / 32768.0) * 1.75);
            if (fadeLen > 0) {
                if (i < fadeLen) {
                    boosted *= (double) i / fadeLen;
                } else if (i >= len - fadeLen) {
                    boosted *= (double) (len - 1 - i) / fadeLen;
                }
            }
            int s = (int) Math.round(boosted * 32767.0);
            if (s > 32767) s = 32767;
            if (s < -32768) s = -32768;
            pcm[i] = (short) s;
        }
        // Nếu hàng đợi quá 6 gói (~800ms) -> bỏ gói cũ nhất để tiếng luôn bám sát thời gian thực!
        while (playbackQueue.size() >= 6) {
            playbackQueue.poll();
        }
        playbackQueue.offer(pcm);
    }

    public void stopAudio() {
        audioRunning = false;
        playbackQueue.clear();
        if (captureThread != null) {
            captureThread.interrupt();
            captureThread = null;
        }
        if (playbackThread != null) {
            playbackThread.interrupt();
            playbackThread = null;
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
            if (hwAgc != null) {
                hwAgc.release();
                hwAgc = null;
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
                    if (now - lastScreenCaptureMs < 240L) return;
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
