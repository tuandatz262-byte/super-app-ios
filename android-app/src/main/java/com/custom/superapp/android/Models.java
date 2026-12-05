package com.custom.superapp.android;

import org.json.JSONArray;
import org.json.JSONObject;

import java.text.SimpleDateFormat;
import java.util.ArrayList;
import java.util.Date;
import java.util.Iterator;
import java.util.LinkedHashMap;
import java.util.List;
import java.util.Locale;
import java.util.Map;

/**
 * Toàn bộ mô hình dữ liệu đồng bộ 1:1 với SuperApp iOS (SuperAppModels.swift)
 * và máy chủ PHP SQLite WAL tại https://nexusaivn.site/superapp-api/.
 */
public final class Models {
    private Models() {}

    public static final class UserProfile {
        public String id = "";
        public String phone = "";
        public String email = "";
        public String username = "";
        public String displayName = "";
        public String avatarUrl = "";
        public String coverUrl = "";
        public String bio = "";
        public String statusText = "";
        public int friendsCount;
        public int groupsCount;
        public int postsCount;

        public static UserProfile fromJson(JSONObject o) {
            if (o == null) return null;
            UserProfile u = new UserProfile();
            u.id = o.optString("id", "");
            u.email = o.optString("email", "");
            String p = o.optString("phone", "");
            if (!p.isEmpty()) {
                u.phone = p;
            } else if (u.email.endsWith("@phone.superapp.vn")) {
                u.phone = u.email.replace("@phone.superapp.vn", "");
            } else {
                u.phone = "";
            }
            u.username = o.optString("username", "");
            u.displayName = o.optString("display_name", u.username);
            u.avatarUrl = o.optString("avatar_url", "");
            u.coverUrl = o.optString("cover_url", "");
            u.bio = o.optString("bio", "");
            u.statusText = o.optString("status_text", "");
            u.friendsCount = o.optInt("friends_count", 0);
            u.groupsCount = o.optInt("groups_count", 0);
            u.postsCount = o.optInt("posts_count", 0);
            return u;
        }

        public JSONObject toJson() {
            JSONObject o = new JSONObject();
            try {
                o.put("id", id);
                o.put("phone", phone);
                o.put("email", email);
                o.put("username", username);
                o.put("display_name", displayName);
                o.put("avatar_url", avatarUrl);
                o.put("cover_url", coverUrl);
                o.put("bio", bio);
                o.put("status_text", statusText);
                o.put("friends_count", friendsCount);
                o.put("groups_count", groupsCount);
                o.put("posts_count", postsCount);
            } catch (Exception ignored) {}
            return o;
        }
    }

    public static final class PublicUser {
        public String id = "";
        public String username = "";
        public String displayName = "";
        public String avatarUrl = "";
        public String bio = "";
        public String statusText = "";
        public boolean isOnline;
        public String relation = "none"; // none | friends | outgoing | incoming

        public static PublicUser fromJson(JSONObject o) {
            PublicUser u = new PublicUser();
            u.id = o.optString("id", "");
            u.username = o.optString("username", "");
            u.displayName = o.optString("display_name", u.username);
            u.avatarUrl = o.optString("avatar_url", "");
            u.bio = o.optString("bio", "");
            u.statusText = o.optString("status_text", "");
            u.isOnline = o.optBoolean("is_online", false);
            u.relation = o.optString("relation", "none");
            return u;
        }

        public static List<PublicUser> listFromJson(JSONArray arr) {
            List<PublicUser> out = new ArrayList<>();
            if (arr == null) return out;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o != null) out.add(fromJson(o));
            }
            return out;
        }
    }

    public static final class RemoteChat {
        public String id = "";
        public String name = "";
        public String description = "";
        public String avatarUrl = "";
        public String avatarSymbol = "";
        public boolean isGroup;
        public boolean isVoiceSquad;
        public int memberCount;
        public String peerUserId = "";
        public String peerUsername = "";
        public boolean isOnline;
        public String lastMessage = "";
        public long lastTimestamp;

        public static RemoteChat fromJson(JSONObject o) {
            RemoteChat c = new RemoteChat();
            c.id = o.optString("id", "");
            c.name = o.optString("name", "Cuộc trò chuyện");
            c.description = o.optString("description", "");
            c.avatarUrl = o.optString("avatar_url", "");
            c.avatarSymbol = o.optString("avatar_symbol", "");
            c.isGroup = o.optBoolean("is_group", false);
            c.isVoiceSquad = o.optBoolean("is_voice_squad", false);
            c.memberCount = o.optInt("member_count", 2);
            c.peerUserId = o.optString("peer_user_id", "");
            c.peerUsername = o.optString("peer_username", "");
            c.isOnline = o.optBoolean("is_online", false);
            c.lastMessage = o.optString("last_message", "Chưa có tin nhắn");
            c.lastTimestamp = o.optLong("last_timestamp", 0L);
            return c;
        }

        public static List<RemoteChat> listFromJson(JSONArray arr) {
            List<RemoteChat> out = new ArrayList<>();
            if (arr == null) return out;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o != null) out.add(fromJson(o));
            }
            return out;
        }
    }

    public static final class RemoteMessage {
        public String id = "";
        public String chatId = "";
        public String senderId = "";
        public String senderName = "";
        public String senderUsername = "";
        public String senderAvatar = "";
        public String content = "";
        public String imageUrl = "";
        public Map<String, Integer> reactions = new LinkedHashMap<>();
        public long timestamp;

        public static RemoteMessage fromJson(JSONObject o) {
            RemoteMessage m = new RemoteMessage();
            m.id = o.optString("id", "");
            m.chatId = o.optString("chat_id", "");
            m.senderId = o.optString("sender_id", "");
            m.senderName = o.optString("sender_name", "Người dùng");
            m.senderUsername = o.optString("sender_username", "");
            m.senderAvatar = o.optString("sender_avatar", "");
            m.content = o.optString("content", "");
            m.imageUrl = o.optString("image_url", "");
            m.timestamp = o.optLong("timestamp", 0L);
            JSONObject rx = o.optJSONObject("reactions");
            if (rx != null) {
                Iterator<String> keys = rx.keys();
                while (keys.hasNext()) {
                    String k = keys.next();
                    m.reactions.put(k, rx.optInt(k, 1));
                }
            }
            return m;
        }

        public static List<RemoteMessage> listFromJson(JSONArray arr) {
            List<RemoteMessage> out = new ArrayList<>();
            if (arr == null) return out;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o != null) out.add(fromJson(o));
            }
            return out;
        }
    }

    public static final class FeedPost {
        public String id = "";
        public String authorId = "";
        public String authorName = "";
        public String authorUsername = "";
        public String authorAvatar = "";
        public String content = "";
        public String imageUrl = "";
        public int likesCount;
        public boolean isLiked;
        public int commentsCount;
        public long timestamp;

        public static FeedPost fromJson(JSONObject o) {
            FeedPost p = new FeedPost();
            p.id = o.optString("id", "");
            p.authorId = o.optString("author_id", "");
            p.authorName = o.optString("author_name", "Thành viên");
            p.authorUsername = o.optString("author_username", "");
            p.authorAvatar = o.optString("author_avatar", "");
            p.content = o.optString("content", "");
            p.imageUrl = o.optString("image_url", "");
            p.likesCount = o.optInt("likes_count", 0);
            p.isLiked = o.optBoolean("is_liked", false);
            p.commentsCount = o.optInt("comments_count", 0);
            p.timestamp = o.optLong("timestamp", 0L);
            return p;
        }

        public static List<FeedPost> listFromJson(JSONArray arr) {
            List<FeedPost> out = new ArrayList<>();
            if (arr == null) return out;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o != null) out.add(fromJson(o));
            }
            return out;
        }
    }

    public static final class PostComment {
        public String id = "";
        public String authorName = "";
        public String authorUsername = "";
        public String authorAvatar = "";
        public String content = "";
        public long timestamp;

        public static PostComment fromJson(JSONObject o) {
            PostComment c = new PostComment();
            c.id = o.optString("id", "");
            c.authorName = o.optString("author_name", "Thành viên");
            c.authorUsername = o.optString("author_username", "");
            c.authorAvatar = o.optString("author_avatar", "");
            c.content = o.optString("content", "");
            c.timestamp = o.optLong("timestamp", 0L);
            return c;
        }

        public static List<PostComment> listFromJson(JSONArray arr) {
            List<PostComment> out = new ArrayList<>();
            if (arr == null) return out;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o != null) out.add(fromJson(o));
            }
            return out;
        }
    }

    public static final class TikTokVideo {
        public String id = "";
        public String playUrl = "";
        public String coverUrl = "";
        public String authorUsername = "";
        public String authorName = "";
        public String authorAvatar = "";
        public String title = "";
        public String musicTitle = "";
        public int likesCount;
        public int commentsCount;
        public int sharesCount;

        public static TikTokVideo fromJson(JSONObject o) {
            TikTokVideo v = new TikTokVideo();
            v.id = o.optString("id", "");
            v.playUrl = o.optString("play_url", "");
            v.coverUrl = o.optString("cover_url", "");
            v.authorUsername = o.optString("author_username", "@tiktok_vn");
            v.authorName = o.optString("author_name", "TikTok VN");
            v.authorAvatar = o.optString("author_avatar", "");
            v.title = o.optString("title", "");
            v.musicTitle = o.optString("music_title", "Âm thanh gốc");
            v.likesCount = o.optInt("likes_count", 0);
            v.commentsCount = o.optInt("comments_count", 0);
            v.sharesCount = o.optInt("shares_count", 0);
            return v;
        }

        public static List<TikTokVideo> listFromJson(JSONArray arr) {
            List<TikTokVideo> out = new ArrayList<>();
            if (arr == null) return out;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o != null) {
                    TikTokVideo v = fromJson(o);
                    if (!v.playUrl.isEmpty()) out.add(v);
                }
            }
            return out;
        }

        public static TikTokVideo fromDirectTikWm(JSONObject item) {
            return fromDirectTikWm(item, false);
        }

        public static TikTokVideo fromDirectTikWm(JSONObject item, boolean allowLarge) {
            if (item == null) return null;
            int size = item.optInt("size", 0);
            int wmSize = item.optInt("wm_size", 0);
            int duration = item.optInt("duration", 0);
            int maxFastBytes = 14 * 1024 * 1024;

            if (!allowLarge && duration > 180) return null;

            String play = item.optString("play", "");
            if (!allowLarge && size > maxFastBytes) {
                if (wmSize > 0 && wmSize <= maxFastBytes && !item.optString("wmplay", "").isEmpty()) {
                    play = item.optString("wmplay", "");
                } else {
                    return null;
                }
            }
            if (play.isEmpty()) play = item.optString("wmplay", "");
            if (play.isEmpty()) play = item.optString("hdplay", "");
            if (play.isEmpty()) return null;
            if (play.startsWith("/")) play = "https://www.tikwm.com" + play;

            String cover = item.optString("cover", "");
            if (cover.isEmpty()) cover = item.optString("origin_cover", "");
            if (cover.startsWith("/")) cover = "https://www.tikwm.com" + cover;

            JSONObject author = item.optJSONObject("author");
            String uid = author != null ? author.optString("unique_id", "tiktok_vn") : "tiktok_vn";
            String nick = author != null ? author.optString("nickname", uid) : uid;
            String avatar = author != null ? author.optString("avatar", "") : "";
            if (avatar.startsWith("/")) avatar = "https://www.tikwm.com" + avatar;

            JSONObject music = item.optJSONObject("music_info");
            String musicTitle = music != null ? music.optString("title", "Âm thanh gốc - " + nick) : "Âm thanh gốc - " + nick;
            String rawId = item.optString("video_id", "");
            if (rawId.isEmpty()) rawId = item.optString("id", String.valueOf(Math.abs(play.hashCode())));

            TikTokVideo v = new TikTokVideo();
            v.id = "tt_" + rawId;
            v.playUrl = play;
            v.coverUrl = cover;
            v.authorUsername = "@" + uid.replace("@", "");
            v.authorName = nick;
            v.authorAvatar = avatar;
            v.title = item.optString("title", "Video thịnh hành TikTok VN");
            v.musicTitle = musicTitle;
            v.likesCount = item.optInt("digg_count", 0);
            v.commentsCount = item.optInt("comment_count", 0);
            v.sharesCount = item.optInt("share_count", 0);
            return v;
        }
    }

    public static final class TikTokComment {
        public String id = "";
        public String authorName = "";
        public String authorUsername = "";
        public String authorAvatar = "";
        public String content = "";
        public int likesCount;
        public long timestamp;
        public String source = "tiktok";

        public static TikTokComment fromJson(JSONObject o) {
            TikTokComment c = new TikTokComment();
            c.id = o.optString("id", "");
            c.authorName = o.optString("author_name", "Người dùng");
            c.authorUsername = o.optString("author_username", "tiktok");
            c.authorAvatar = o.optString("author_avatar", "");
            c.content = o.optString("content", "");
            c.likesCount = o.optInt("likes_count", 0);
            c.timestamp = o.optLong("timestamp", 0L);
            c.source = o.optString("source", "tiktok");
            return c;
        }

        public static List<TikTokComment> listFromJson(JSONArray arr) {
            List<TikTokComment> out = new ArrayList<>();
            if (arr == null) return out;
            for (int i = 0; i < arr.length(); i++) {
                JSONObject o = arr.optJSONObject(i);
                if (o != null) out.add(fromJson(o));
            }
            return out;
        }
    }

    public static final class IncomingCallSignal {
        public String callId = "";
        public String callerId = "";
        public String callerName = "";
        public String callerUsername = "";
        public String callerAvatar = "";
        public String chatName = "";
        public boolean isVideo;
        public boolean isGamingMode;

        public static IncomingCallSignal fromJson(JSONObject o) {
            if (o == null) return null;
            IncomingCallSignal s = new IncomingCallSignal();
            s.callId = o.optString("call_id", "");
            s.callerId = o.optString("caller_id", "");
            s.callerName = o.optString("caller_name", "Người gọi");
            s.callerUsername = o.optString("caller_username", "");
            s.callerAvatar = o.optString("caller_avatar", "");
            s.chatName = o.optString("chat_name", "");
            s.isVideo = o.optBoolean("is_video", false);
            s.isGamingMode = o.optBoolean("is_gaming_mode", false);
            return s.callId.isEmpty() ? null : s;
        }
    }

    public static final class CallSyncResult {
        public String callId = "";
        public String status = "ended";
        public long answeredAt;
        public long serverTime;
        public boolean peerVideo;
        public boolean peerScreenSharing;
        public boolean peerGamingMode;
        public String peerFrameKind = "none";
        public final List<byte[]> audioChunks = new ArrayList<>();
        public int maxAudioSeq;
        public byte[] frameJpeg;
        public String frameKind = "none";
        public int frameSeq;

        public static CallSyncResult fromJson(JSONObject o) {
            if (o == null) return null;
            CallSyncResult r = new CallSyncResult();
            r.callId = o.optString("call_id", "");
            r.status = o.optString("status", "ended");
            r.answeredAt = o.optLong("answered_at", 0L);
            r.serverTime = o.optLong("server_time", 0L);
            r.peerVideo = o.optBoolean("peer_video", false);
            r.peerScreenSharing = o.optBoolean("peer_screen_sharing", false);
            r.peerGamingMode = o.optBoolean("peer_gaming_mode", false);
            r.peerFrameKind = o.optString("peer_frame_kind", "none");

            JSONArray arr = o.optJSONArray("audio_chunks");
            if (arr != null) {
                for (int i = 0; i < arr.length(); i++) {
                    JSONObject c = arr.optJSONObject(i);
                    if (c == null) continue;
                    int seq = c.optInt("seq", 0);
                    String b64 = c.optString("data_b64", "");
                    if (seq > r.maxAudioSeq) r.maxAudioSeq = seq;
                    if (!b64.isEmpty()) {
                        try {
                            byte[] raw = android.util.Base64.decode(b64, android.util.Base64.DEFAULT);
                            if (raw != null && raw.length > 0) r.audioChunks.add(raw);
                        } catch (Throwable ignored) {}
                    }
                }
            }

            JSONObject f = o.optJSONObject("frame");
            if (f != null) {
                r.frameSeq = f.optInt("seq", 0);
                r.frameKind = f.optString("kind", "none");
                String b64 = f.optString("data_b64", "");
                if (!b64.isEmpty() && !"none".equals(r.frameKind)) {
                    try {
                        r.frameJpeg = android.util.Base64.decode(b64, android.util.Base64.DEFAULT);
                    } catch (Throwable ignored) {}
                }
            }
            return r;
        }
    }

    public static String formatCompactNumber(int n) {
        if (n >= 1_000_000) {
            return String.format(Locale.US, "%.1fM", n / 1_000_000.0);
        } else if (n >= 1_000) {
            return String.format(Locale.US, "%.1fK", n / 1_000.0);
        }
        return String.valueOf(Math.max(0, n));
    }

    public static String formatRelativeTime(long ts) {
        if (ts <= 0) return "";
        long now = System.currentTimeMillis() / 1000L;
        long diff = Math.max(0, now - ts);
        if (diff < 60) return "Vừa xong";
        if (diff < 3600) return (diff / 60) + "p";
        if (diff < 86400) return (diff / 3600) + "g";
        SimpleDateFormat fmt = new SimpleDateFormat("dd/MM HH:mm", Locale.getDefault());
        return fmt.format(new Date(ts * 1000L));
    }
}
