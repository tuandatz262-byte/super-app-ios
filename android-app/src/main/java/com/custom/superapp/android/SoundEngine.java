package com.custom.superapp.android;

import android.content.Context;
import android.media.AudioAttributes;
import android.media.AudioFormat;
import android.media.AudioTrack;
import android.os.Build;
import android.os.VibrationEffect;
import android.os.Vibrator;

import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Bộ tổng hợp âm thanh chuẩn PCM 16-bit chạy trực tiếp trong RAM + rung Android
 * (Đồng bộ hiệu ứng với SoundEffectEngine.swift bên iPhone, không cần file MP3 rời).
 */
public final class SoundEngine {
    private static final int SAMPLE_RATE = 44100;
    private final Context appContext;
    private final ExecutorService audioExec = Executors.newSingleThreadExecutor();
    private final AtomicBoolean looping = new AtomicBoolean(false);
    private Thread loopThread;

    public SoundEngine(Context ctx) {
        this.appContext = ctx.getApplicationContext();
    }

    public void startRingback() {
        stopLooping();
        startToneLoop(new double[][]{
                {440, 480, 0.9, 0.22},
                {0, 0, 1.6, 0.0}
        }, false);
    }

    public void startIncomingRingtone() {
        stopLooping();
        startToneLoop(new double[][]{
                {587.33, 880.0, 0.16, 0.30},
                {739.99, 1108.73, 0.16, 0.30},
                {880.0, 1318.51, 0.22, 0.32},
                {1174.66, 0, 0.26, 0.28},
                {0, 0, 0.95, 0.0}
        }, true);
    }

    public void stopLooping() {
        looping.set(false);
        if (loopThread != null) {
            loopThread.interrupt();
            loopThread = null;
        }
    }

    public void playCallConnected() {
        stopLooping();
        playOneShot(new double[][]{
                {523.25, 0, 0.09, 0.28},
                {783.99, 1046.5, 0.16, 0.30}
        });
        vibrateMs(40);
    }

    public void playCallEnded() {
        stopLooping();
        playOneShot(new double[][]{
                {587.33, 0, 0.09, 0.25},
                {392.0, 0, 0.18, 0.25}
        });
        vibrateMs(60);
    }

    public void playGamingMode() {
        playOneShot(new double[][]{
                {440.0, 0, 0.07, 0.26},
                {659.25, 0, 0.07, 0.28},
                {880.0, 1318.5, 0.14, 0.30}
        });
        vibrateMs(35);
    }

    public void playMessageSent() {
        playOneShot(new double[][]{{820.0, 0, 0.055, 0.16}});
    }

    public void playMessageReceived() {
        playOneShot(new double[][]{
                {660.0, 0, 0.06, 0.18},
                {990.0, 0, 0.09, 0.18}
        });
    }

    private void startToneLoop(double[][] segments, boolean vibrate) {
        looping.set(true);
        short[] pcm = synthesize(segments);
        loopThread = new Thread(() -> {
            while (looping.get()) {
                if (vibrate) vibrateMs(350);
                writePcmBlocking(pcm);
            }
        }, "SuperApp-ToneLoop");
        loopThread.start();
    }

    private void playOneShot(double[][] segments) {
        short[] pcm = synthesize(segments);
        audioExec.execute(() -> writePcmBlocking(pcm));
    }

    private short[] synthesize(double[][] segments) {
        int totalSamples = 0;
        for (double[] s : segments) totalSamples += (int) (SAMPLE_RATE * s[2]);
        short[] out = new short[Math.max(1, totalSamples)];
        int pos = 0;
        for (double[] s : segments) {
            double f1 = s[0], f2 = s[1], dur = s[2], vol = s[3];
            int count = (int) (SAMPLE_RATE * dur);
            int fade = Math.max(1, Math.min(count / 8, (int) (SAMPLE_RATE * 0.012)));
            for (int i = 0; i < count && pos < out.length; i++, pos++) {
                double t = i / (double) SAMPLE_RATE;
                double sample = 0;
                if (f1 > 0 && f2 > 0) {
                    sample = 0.5 * (Math.sin(2.0 * Math.PI * f1 * t) + Math.sin(2.0 * Math.PI * f2 * t));
                } else if (f1 > 0) {
                    sample = Math.sin(2.0 * Math.PI * f1 * t);
                }
                double env = 1.0;
                if (i < fade) env = i / (double) fade;
                else if (i > count - fade) env = (count - i) / (double) fade;
                double v = Math.max(-1.0, Math.min(1.0, sample * vol * env));
                out[pos] = (short) (v * 32767.0);
            }
        }
        return out;
    }

    private void writePcmBlocking(short[] pcm) {
        AudioTrack track = null;
        try {
            int minBuf = AudioTrack.getMinBufferSize(
                    SAMPLE_RATE, AudioFormat.CHANNEL_OUT_MONO, AudioFormat.ENCODING_PCM_16BIT);
            int bufBytes = Math.max(minBuf, pcm.length * 2);
            track = new AudioTrack.Builder()
                    .setAudioAttributes(new AudioAttributes.Builder()
                            .setUsage(AudioAttributes.USAGE_NOTIFICATION_COMMUNICATION_INSTANT)
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build())
                    .setAudioFormat(new AudioFormat.Builder()
                            .setEncoding(AudioFormat.ENCODING_PCM_16BIT)
                            .setSampleRate(SAMPLE_RATE)
                            .setChannelMask(AudioFormat.CHANNEL_OUT_MONO)
                            .build())
                    .setBufferSizeInBytes(bufBytes)
                    .setTransferMode(AudioTrack.MODE_STREAM)
                    .build();
            track.play();
            track.write(pcm, 0, pcm.length);
            track.stop();
        } catch (Throwable ignored) {
        } finally {
            if (track != null) {
                try {
                    track.release();
                } catch (Throwable ignored) {}
            }
        }
    }

    public void vibrateMs(long ms) {
        try {
            Vibrator v = (Vibrator) appContext.getSystemService(Context.VIBRATOR_SERVICE);
            if (v == null || !v.hasVibrator()) return;
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                v.vibrate(VibrationEffect.createOneShot(ms, VibrationEffect.DEFAULT_AMPLITUDE));
            } else {
                //noinspection deprecation
                v.vibrate(ms);
            }
        } catch (Throwable ignored) {}
    }
}
