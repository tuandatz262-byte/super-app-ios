package com.custom.superapp.android;

import android.content.ContentValues;
import android.content.Context;
import android.database.Cursor;
import android.database.sqlite.SQLiteDatabase;
import android.database.sqlite.SQLiteOpenHelper;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.os.Handler;
import android.os.Looper;
import android.util.LruCache;

import java.io.BufferedInputStream;
import java.io.ByteArrayOutputStream;
import java.io.File;
import java.io.FileOutputStream;
import java.io.InputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.util.ArrayList;
import java.util.Arrays;
import java.util.Collections;
import java.util.Comparator;
import java.util.HashSet;
import java.util.List;
import java.util.Locale;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;
import java.util.concurrent.atomic.AtomicBoolean;

/**
 * Bộ lưu trữ Local-First SQLite WAL + Bộ nhớ đệm đĩa Video LRU (<= 50 MB) + ImageLoader chống tràn RAM.
 * Đồng bộ kiến trúc với lõi Rust bên iPhone: chỉ chạy 1 luồng tải nền, stream từng mảnh 32KB ra đĩa.
 */
public final class LocalCacheStore extends SQLiteOpenHelper {
    private static final String DB_NAME = "superapp_wal.sqlite";
    private static final int DB_VERSION = 1;
    private static final long MAX_VIDEO_BYTES = 8L * 1024L * 1024L; // 8 MB/video để cache nguyên vẹn

    private final File videoCacheDir;
    private final ExecutorService prefetchExecutor = Executors.newSingleThreadExecutor();
    private final ExecutorService imageExecutor = Executors.newFixedThreadPool(3);
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final AtomicBoolean prefetchRunning = new AtomicBoolean(false);
    private final AtomicBoolean prefetchPaused = new AtomicBoolean(false);
    private final Set<String> cachedVideoIds = Collections.synchronizedSet(new HashSet<>());
    private final LruCache<String, Bitmap> bitmapCache;

    public interface BitmapCallback {
        void onBitmap(Bitmap bmp);
    }

    public LocalCacheStore(Context ctx) {
        super(ctx.getApplicationContext(), DB_NAME, null, DB_VERSION);
        setWriteAheadLoggingEnabled(true);
        this.videoCacheDir = new File(ctx.getApplicationContext().getCacheDir(), "video_cache");
        if (!videoCacheDir.exists()) {
            //noinspection ResultOfMethodCallIgnored
            videoCacheDir.mkdirs();
        }
        scanExistingCachedVideos();

        int maxKb = (int) (Runtime.getRuntime().maxMemory() / 1024L);
        int cacheKb = Math.max(4096, Math.min(24576, maxKb / 8));
        this.bitmapCache = new LruCache<String, Bitmap>(cacheKb) {
            @Override
            protected int sizeOf(String key, Bitmap value) {
                return Math.max(1, value.getByteCount() / 1024);
            }
        };
    }

    @Override
    public void onConfigure(SQLiteDatabase db) {
        super.onConfigure(db);
        db.enableWriteAheadLogging();
    }

    @Override
    public void onCreate(SQLiteDatabase db) {
        db.execSQL("CREATE TABLE IF NOT EXISTS rooms (" +
                "id TEXT PRIMARY KEY, name TEXT NOT NULL, avatar_symbol TEXT NOT NULL, is_online INTEGER NOT NULL DEFAULT 1)");
        db.execSQL("CREATE TABLE IF NOT EXISTS messages (" +
                "id TEXT PRIMARY KEY, chat_id TEXT NOT NULL, sender_id TEXT NOT NULL, " +
                "sender_name TEXT NOT NULL DEFAULT 'Bạn', content TEXT NOT NULL, timestamp INTEGER NOT NULL)");
        db.execSQL("CREATE INDEX IF NOT EXISTS idx_msg_chat_ts ON messages(chat_id, timestamp)");

        long baseTs = (System.currentTimeMillis() / 1000L) - 3600L;
        insertRoom(db, "squad-gaming", "Squad Leo Rank 5v5", "game");
        insertRoom(db, "rust-lab", "SuperApp Cross-Platform Lab", "bolt");
        insertRoom(db, "general", "Hội Bạn Thân Android & iOS", "group");

        insertSeedMsg(db, "seed-1", "squad-gaming", "minh_carry", "Minh Carry",
                "Tối nay 21h bật Gaming Voice 20kbps leo rank Android + iPhone chung phòng nhé anh em!", baseTs + 60);
        insertSeedMsg(db, "seed-2", "rust-lab", "core_bot", "SuperApp Core",
                "SQLite WAL đã sẵn sàng! Đăng nhập tài khoản để chat & gọi điện trực tiếp giữa Android và iPhone.", baseTs + 180);
        insertSeedMsg(db, "seed-3", "general", "an_nguyen", "An Nguyễn",
                "Tab TikTok dùng cơ chế xem 20 -> tải +20 -> xoá 20 cũ, giữ tối đa 50 video & <= 50MB cực mượt!", baseTs + 300);
    }

    @Override
    public void onUpgrade(SQLiteDatabase db, int oldVersion, int newVersion) {}

    private void insertRoom(SQLiteDatabase db, String id, String name, String sym) {
        ContentValues cv = new ContentValues();
        cv.put("id", id);
        cv.put("name", name);
        cv.put("avatar_symbol", sym);
        cv.put("is_online", 1);
        db.insertWithOnConflict("rooms", null, cv, SQLiteDatabase.CONFLICT_IGNORE);
    }

    private void insertSeedMsg(SQLiteDatabase db, String id, String chatId, String senderId, String senderName, String content, long ts) {
        ContentValues cv = new ContentValues();
        cv.put("id", id);
        cv.put("chat_id", chatId);
        cv.put("sender_id", senderId);
        cv.put("sender_name", senderName);
        cv.put("content", content);
        cv.put("timestamp", ts);
        db.insertWithOnConflict("messages", null, cv, SQLiteDatabase.CONFLICT_IGNORE);
    }

    public List<Models.RemoteChat> getLocalRooms() {
        List<Models.RemoteChat> out = new ArrayList<>();
        SQLiteDatabase db = getReadableDatabase();
        String sql = "SELECT r.id, r.name, r.avatar_symbol, r.is_online, " +
                "COALESCE((SELECT content FROM messages m WHERE m.chat_id = r.id ORDER BY timestamp DESC LIMIT 1), 'Chưa có tin nhắn'), " +
                "COALESCE((SELECT timestamp FROM messages m WHERE m.chat_id = r.id ORDER BY timestamp DESC LIMIT 1), 0) " +
                "FROM rooms r ORDER BY 6 DESC, r.name ASC";
        try (Cursor c = db.rawQuery(sql, null)) {
            while (c.moveToNext()) {
                Models.RemoteChat room = new Models.RemoteChat();
                room.id = c.getString(0);
                room.name = c.getString(1);
                room.avatarSymbol = c.getString(2);
                room.isOnline = c.getInt(3) == 1;
                room.lastMessage = c.getString(4);
                room.lastTimestamp = c.getLong(5);
                room.isGroup = true;
                room.isVoiceSquad = "squad-gaming".equals(room.id);
                room.memberCount = 4;
                out.add(room);
            }
        }
        return out;
    }

    public List<Models.RemoteMessage> getLocalMessages(String chatId) {
        List<Models.RemoteMessage> out = new ArrayList<>();
        SQLiteDatabase db = getReadableDatabase();
        try (Cursor c = db.rawQuery(
                "SELECT id, chat_id, sender_id, sender_name, content, timestamp FROM messages WHERE chat_id=? ORDER BY timestamp ASC LIMIT 200",
                new String[]{chatId})) {
            while (c.moveToNext()) {
                Models.RemoteMessage m = new Models.RemoteMessage();
                m.id = c.getString(0);
                m.chatId = c.getString(1);
                m.senderId = c.getString(2);
                m.senderName = c.getString(3);
                m.content = c.getString(4);
                m.timestamp = c.getLong(5);
                out.add(m);
            }
        }
        return out;
    }

    public Models.RemoteMessage addLocalMessage(String chatId, String senderId, String senderName, String content) {
        Models.RemoteMessage m = new Models.RemoteMessage();
        m.id = "local_" + UUID.randomUUID().toString().substring(0, 8);
        m.chatId = chatId;
        m.senderId = senderId;
        m.senderName = senderName;
        m.content = content;
        m.timestamp = System.currentTimeMillis() / 1000L;

        ContentValues cv = new ContentValues();
        cv.put("id", m.id);
        cv.put("chat_id", m.chatId);
        cv.put("sender_id", m.senderId);
        cv.put("sender_name", m.senderName);
        cv.put("content", m.content);
        cv.put("timestamp", m.timestamp);
        getWritableDatabase().insert("messages", null, cv);
        return m;
    }

    // ==================== VIDEO LRU DISK CACHE (<= 50 MB) ====================

    public void setPrefetchPaused(boolean paused) {
        prefetchPaused.set(paused);
    }

    public boolean isPrefetchPaused() {
        return prefetchPaused.get();
    }

    public boolean isVideoCached(String videoId) {
        return cachedVideoIds.contains(videoId) || getCachedVideoFile(videoId) != null;
    }

    public File getCachedVideoFile(String videoId) {
        File f = new File(videoCacheDir, sanitize(videoId) + ".mp4");
        if (f.exists() && f.length() > 64 * 1024) {
            cachedVideoIds.add(videoId);
            return f;
        }
        return null;
    }

    public String resolveVideoSource(String videoId, String remoteUrl) {
        File local = getCachedVideoFile(videoId);
        return local != null ? local.getAbsolutePath() : remoteUrl;
    }

    public void evictVideoIds(Set<String> ids) {
        if (ids == null) return;
        for (String id : ids) {
            cachedVideoIds.remove(id);
            File f = new File(videoCacheDir, sanitize(id) + ".mp4");
            if (f.exists()) {
                //noinspection ResultOfMethodCallIgnored
                f.delete();
            }
        }
    }

    public void prefetchUpcoming(List<Models.TikTokVideo> slice, Runnable onStatsUpdated) {
        if (slice == null || slice.isEmpty() || prefetchPaused.get()) return;
        if (!prefetchRunning.compareAndSet(false, true)) return;

        final List<Models.TikTokVideo> copy = new ArrayList<>(slice.subList(0, Math.min(3, slice.size())));
        prefetchExecutor.execute(() -> {
            try {
                for (Models.TikTokVideo v : copy) {
                    if (prefetchPaused.get()) break;
                    if (getCachedVideoFile(v.id) != null) continue;
                    downloadSingleVideoToCache(v);
                }
                enforceDiskLimitMb(50);
                if (onStatsUpdated != null) mainHandler.post(onStatsUpdated);
            } finally {
                prefetchRunning.set(false);
            }
        });
    }

    private void downloadSingleVideoToCache(Models.TikTokVideo v) {
        String safe = sanitize(v.id);
        File target = new File(videoCacheDir, safe + ".mp4");
        File tmp = new File(videoCacheDir, safe + ".mp4.part");
        HttpURLConnection conn = null;
        try {
            conn = (HttpURLConnection) new URL(v.playUrl).openConnection();
            conn.setConnectTimeout(10000);
            conn.setReadTimeout(15000);
            conn.setInstanceFollowRedirects(true);
            conn.setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14) SuperAppVN/2.2.0");
            int code = conn.getResponseCode();
            if (code < 200 || code >= 300) return;

            long contentLen = conn.getContentLengthLong();
            if (contentLen > MAX_VIDEO_BYTES) return;

            long written = 0;
            boolean aborted = false;
            try (InputStream in = new BufferedInputStream(conn.getInputStream());
                 FileOutputStream out = new FileOutputStream(tmp)) {
                byte[] buf = new byte[32 * 1024];
                int n;
                while ((n = in.read(buf)) != -1) {
                    if (prefetchPaused.get()) {
                        aborted = true;
                        break;
                    }
                    written += n;
                    if (written > MAX_VIDEO_BYTES) {
                        aborted = true;
                        break;
                    }
                    out.write(buf, 0, n);
                }
                out.flush();
            }

            if (!aborted && written > 64 * 1024 && tmp.renameTo(target)) {
                cachedVideoIds.add(v.id);
                enforceDiskLimitMb(50);
            } else if (tmp.exists()) {
                //noinspection ResultOfMethodCallIgnored
                tmp.delete();
            }
        } catch (Throwable ignored) {
            if (tmp.exists()) {
                //noinspection ResultOfMethodCallIgnored
                tmp.delete();
            }
        } finally {
            if (conn != null) conn.disconnect();
        }
    }

    public long enforceDiskLimitMb(int maxMb) {
        long maxBytes = maxMb * 1024L * 1024L;
        File[] files = videoCacheDir.listFiles();
        if (files == null || files.length == 0) return 0;

        long total = 0;
        for (File f : files) {
            if (f.isFile()) total += f.length();
        }
        if (maxBytes > 0 && total <= maxBytes) return 0;

        Arrays.sort(files, Comparator.comparingLong(File::lastModified));
        long freed = 0;
        for (File f : files) {
            if (!f.isFile()) continue;
            if (maxBytes > 0 && (total - freed) <= maxBytes) break;
            long len = f.length();
            if (f.delete()) {
                freed += len;
                String name = f.getName();
                if (name.endsWith(".mp4")) {
                    cachedVideoIds.remove(name.substring(0, name.length() - 4));
                }
            }
        }
        return freed;
    }

    public long getCacheTotalBytes() {
        File[] files = videoCacheDir.listFiles();
        if (files == null) return 0;
        long total = 0;
        for (File f : files) {
            if (f.isFile() && f.getName().endsWith(".mp4")) total += f.length();
        }
        return total;
    }

    public int getCacheFileCount() {
        File[] files = videoCacheDir.listFiles();
        if (files == null) return 0;
        int c = 0;
        for (File f : files) {
            if (f.isFile() && f.getName().endsWith(".mp4")) c++;
        }
        return c;
    }

    public String getFormattedCacheMb() {
        double mb = getCacheTotalBytes() / (1024.0 * 1024.0);
        return String.format(Locale.US, "%.1f MB", mb);
    }

    private void scanExistingCachedVideos() {
        File[] files = videoCacheDir.listFiles();
        if (files == null) return;
        for (File f : files) {
            if (f.isFile() && f.getName().endsWith(".mp4") && f.length() > 64 * 1024) {
                cachedVideoIds.add(f.getName().substring(0, f.getName().length() - 4));
            }
        }
    }

    private static String sanitize(String raw) {
        if (raw == null) return "vid";
        return raw.replaceAll("[^a-zA-Z0-9_-]", "");
    }

    // ==================== OOM-SAFE IMAGE LOADER ====================

    public void loadImage(String urlStr, int maxDimPx, BitmapCallback cb) {
        if (urlStr == null || urlStr.trim().isEmpty()) {
            mainHandler.post(() -> cb.onBitmap(null));
            return;
        }
        String key = urlStr + "@" + maxDimPx;
        Bitmap cached = bitmapCache.get(key);
        if (cached != null && !cached.isRecycled()) {
            mainHandler.post(() -> cb.onBitmap(cached));
            return;
        }
        imageExecutor.execute(() -> {
            Bitmap bmp = fetchScaledBitmap(urlStr, maxDimPx);
            if (bmp != null) bitmapCache.put(key, bmp);
            mainHandler.post(() -> cb.onBitmap(bmp));
        });
    }

    private Bitmap fetchScaledBitmap(String urlStr, int maxDimPx) {
        HttpURLConnection conn = null;
        try {
            conn = (HttpURLConnection) new URL(urlStr).openConnection();
            conn.setConnectTimeout(8000);
            conn.setReadTimeout(12000);
            conn.setInstanceFollowRedirects(true);
            conn.setRequestProperty("User-Agent", "Mozilla/5.0 SuperAppVN/2.2.0");
            if (conn.getResponseCode() < 200 || conn.getResponseCode() >= 300) return null;

            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            try (InputStream in = conn.getInputStream()) {
                byte[] buf = new byte[16 * 1024];
                int n;
                int total = 0;
                while ((n = in.read(buf)) != -1) {
                    total += n;
                    if (total > 6 * 1024 * 1024) return null;
                    bos.write(buf, 0, n);
                }
            }
            byte[] data = bos.toByteArray();
            BitmapFactory.Options opts = new BitmapFactory.Options();
            opts.inJustDecodeBounds = true;
            BitmapFactory.decodeByteArray(data, 0, data.length, opts);

            int sample = 1;
            int maxSide = Math.max(opts.outWidth, opts.outHeight);
            while (maxDimPx > 0 && maxSide / sample > maxDimPx) {
                sample *= 2;
            }
            BitmapFactory.Options decodeOpts = new BitmapFactory.Options();
            decodeOpts.inSampleSize = sample;
            decodeOpts.inPreferredConfig = Bitmap.Config.RGB_565;
            return BitmapFactory.decodeByteArray(data, 0, data.length, decodeOpts);
        } catch (Throwable ignored) {
            return null;
        } finally {
            if (conn != null) conn.disconnect();
        }
    }
}
