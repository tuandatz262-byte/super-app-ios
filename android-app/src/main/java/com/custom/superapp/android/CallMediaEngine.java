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
import android.media.audiofx.LoudnessEnhancer;
import android.media.audiofx.NoiseSuppressor;
import android.media.projection.MediaProjection;
import android.os.Handler;
import android.os.HandlerThread;
import android.os.Looper;
import android.os.Process;

import java.io.ByteArrayOutputStream;
import java.nio.ByteBuffer;

public final class CallMediaEngine {
    public static final int VOICE_SAMPLE_RATE = 16000;
    private static final int BUFFER_CAP = 64000;
    private static final int PREBUF_LEN = 2880;
    private static final int MAX_DELAY_LEN = 16800;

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
    private FramePacket latestOutboundFrame = null;

    private final Object pcmLock = new Object();
    private final short[] pcmCircle = new short[BUFFER_CAP];
    private int readIdx = 0;
    private int writeIdx = 0;
    private int storedCount = 0;
    private boolean bufferReady = false;
    private short prevSample = 0;

    private volatile boolean audioRunning = false;
    private volatile boolean micMuted = false;
    private volatile boolean screenSharing = false;
    private float agcGain = 6.0f;

    private AudioRecord audioRecord;
    private AcousticEchoCanceler echoCanceler;
    private NoiseSuppressor noiseSuppressor;
    private LoudnessEnhancer loudnessEnhancer;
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

    private static double clampSoft(double x) {
        double ax = Math.abs(x);
        if (ax <= 0.65) return x;
        double sign = x >= 0.0 ? 1.0 : -1.0;
        return sign * (0.65 + 0.34 * Math.tanh((ax - 0.65) * 2.2));
    }

    private void readPcmFrame(short[] dst) {
        synchronized (pcmLock) {
            if (!bufferReady) {
                if (storedCount >= PREBUF_LEN) {
                    bufferReady = true;
                } else {
                    for (int i = 0; i < dst.length; i++) {
                        prevSample = (short) (prevSample * 0.92f);
                        dst[i] = prevSample;
                    }
                    return;
                }
            }
            for (int i = 0; i < dst.length; i++) {
                if (storedCount > 0) {
                    short s = pcmCircle[readIdx];
                    readIdx = (readIdx + 1) % BUFFER_CAP;
                    storedCount--;
                    prevSample = s;
                    dst[i] = s;
                } else {
                    bufferReady = false;
                    prevSample = (short) (prevSample * 0.94f);
                    dst[i] = prevSample;
                }
            }
        }
    }

    public void startAudio(Context ctx, boolean speakerOn) {
        stopAudio();
        audioRunning = true;
        agcGain = 6.0f;
        synchronized (pcmLock) {
            readIdx = 0;
            writeIdx = 0;
            storedCount = 0;
            bufferReady = false;
            prevSample = 0;
        }

        try {
            AudioManager am = (AudioManager) ctx.getSystemService(Context.AUDIO_SERVICE);
            if (am != null) {
                am.setMode(AudioManager.MODE_IN_COMMUNICATION);
                am.setSpeakerphoneOn(speakerOn);
                int maxVol = am.getStreamMaxVolume(AudioManager.STREAM_VOICE_CALL);
                int curVol = am.getStreamVolume(AudioManager.STREAM_VOICE_CALL);
                int targetVol = Math.max(1, (int) Math.ceil(maxVol * 0.85));
                if (curVol < targetVol) {
                    am.setStreamVolume(AudioManager.STREAM_VOICE_CALL, targetVol, 0);
                }
            }
        } catch (Throwable ignored) {}

        try {
            int minOut = AudioTrack.getMinBufferSize(
                    VOICE_SAMPLE_RATE,
                    AudioFormat.CHANNEL_OUT_MONO,
                    AudioFormat.ENCODING_PCM_16BIT
            );
            int trackBuf = Math.max(minOut * 2, 9600);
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
            try {
                loudnessEnhancer = new LoudnessEnhancer(audioTrack.getAudioSessionId());
                loudnessEnhancer.setTargetGain(900);
                loudnessEnhancer.setEnabled(true);
            } catch (Throwable ignored) {
                loudnessEnhancer = null;
            }
            audioTrack.play();

            final AudioTrack track = audioTrack;
            playbackThread = new Thread(() -> {
                try {
                    Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO);
                } catch (Throwable ignored) {}
                short[] frame = new short[320];
                while (audioRunning) {
                    try {
                        readPcmFrame(frame);
                        if (audioRunning) {
                            track.write(frame, 0, frame.length);
                        }
                    } catch (Throwable ignored) {
                        break;
                    }
                }
            }, "SuperApp-VoiceOut");
            playbackThread.setDaemon(true);
            playbackThread.start();
        } catch (Throwable ignored) {
            audioTrack = null;
        }

        if (ctx.checkSelfPermission(Manifest.permission.RECORD_AUDIO) != PackageManager.PERMISSION_GRANTED) {
            return;
        }
        try {
            int minIn = AudioRecord.getMinBufferSize(
                    VOICE_SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT
            );
            int recBuf = Math.max(minIn * 2, 9600);
            audioRecord = new AudioRecord(
                    MediaRecorder.AudioSource.MIC,
                    VOICE_SAMPLE_RATE,
                    AudioFormat.CHANNEL_IN_MONO,
                    AudioFormat.ENCODING_PCM_16BIT,
                    recBuf
            );
            if (audioRecord.getState() != AudioRecord.STATE_INITIALIZED) {
                audioRecord.release();
                audioRecord = new AudioRecord(
                        MediaRecorder.AudioSource.VOICE_COMMUNICATION,
                        VOICE_SAMPLE_RATE,
                        AudioFormat.CHANNEL_IN_MONO,
                        AudioFormat.ENCODING_PCM_16BIT,
                        recBuf
                );
            }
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
                try {
                    Process.setThreadPriority(Process.THREAD_PRIORITY_URGENT_AUDIO);
                } catch (Throwable ignored) {}
                short[] pcm = new short[640];
                byte[] encoded = new byte[640];
                while (audioRunning) {
                    int n;
                    try {
                        n = rec.read(pcm, 0, pcm.length);
                    } catch (Throwable e) {
                        break;
                    }
                    if (n <= 0 || micMuted) continue;

                    double sumSq = 0.0;
                    for (int i = 0; i < n; i++) {
                        double f = pcm[i] / 32768.0;
                        sumSq += f * f;
                    }
                    float rms = (float) Math.sqrt(sumSq / n);
                    if (rms > 0.0020f) {
                        float desired = Math.min(15.0f, Math.max(3.5f, 0.44f / rms));
                        float alpha = (desired < agcGain) ? 0.30f : 0.10f;
                        agcGain = agcGain + (desired - agcGain) * alpha;
                    } else {
                        agcGain = agcGain + (4.0f - agcGain) * 0.05f;
                    }

                    final float g = agcGain;
                    for (int i = 0; i < n; i++) {
                        double boosted = clampSoft((pcm[i] / 32768.0) * g);
                        int scaled = (int) Math.round(boosted * 32767.0);
                        if (scaled > 32767) scaled = 32767;
                        if (scaled < -32768) scaled = -32768;
                        encoded[i] = linearToMuLaw((short) scaled);
                    }

                    synchronized (mediaLock) {
                        outboundAudio.write(encoded, 0, n);
                        if (outboundAudio.size() > 32000) {
                            byte[] all = outboundAudio.toByteArray();
                            outboundAudio.reset();
                            outboundAudio.write(all, all.length - 24000, 24000);
                        }
                    }
                }
            }, "SuperApp-VoiceIn");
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
        if (!audioRunning || audioTrack == null || ulawData == null || ulawData.length == 0) return;
        int len = ulawData.length;
        double[] decoded = new double[len];
        double sumSq = 0.0;
        for (int i = 0; i < len; i++) {
            double v = muLawToLinear(ulawData[i]) / 32768.0;
            decoded[i] = v;
            sumSq += v * v;
        }
        double rms = Math.sqrt(sumSq / len);
        double rxGain = (rms > 0.003) ? Math.min(4.2, Math.max(2.2, 0.46 / rms)) : 2.4;

        short[] pcm = new short[len];
        for (int i = 0; i < len; i++) {
            double boosted = clampSoft(decoded[i] * rxGain);
            int s = (int) Math.round(boosted * 32767.0);
            if (s > 32767) s = 32767;
            if (s < -32768) s = -32768;
            pcm[i] = (short) s;
        }

        synchronized (pcmLock) {
            for (int i = 0; i < len; i++) {
                if (storedCount >= BUFFER_CAP) {
                    readIdx = (readIdx + 1) % BUFFER_CAP;
                    storedCount--;
                }
                pcmCircle[writeIdx] = pcm[i];
                writeIdx = (writeIdx + 1) % BUFFER_CAP;
                storedCount++;
            }
            if (storedCount > MAX_DELAY_LEN) {
                int trim = storedCount - (PREBUF_LEN * 3);
                if (trim > 0) {
                    readIdx = (readIdx + trim) % BUFFER_CAP;
                    storedCount -= trim;
                }
            }
            if (storedCount >= PREBUF_LEN) {
                bufferReady = true;
            }
        }
    }

    public void stopAudio() {
        audioRunning = false;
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
            if (loudnessEnhancer != null) {
                loudnessEnhancer.release();
                loudnessEnhancer = null;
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
        synchronized (pcmLock) {
            readIdx = 0;
            writeIdx = 0;
            storedCount = 0;
            bufferReady = false;
            prevSample = 0;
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
            int maxDim = 960;
            float scale = Math.min(1.0f, (float) maxDim / Math.max(displayWidth, displayHeight));
            int capW = Math.max(240, (Math.round(displayWidth * scale) / 2) * 2);
            int capH = Math.max(240, (Math.round(displayHeight * scale) / 2) * 2);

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

                    ByteArrayOutputStream baos = new ByteArrayOutputStream(49152);
                    clean.compress(Bitmap.CompressFormat.JPEG, 72, baos);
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
