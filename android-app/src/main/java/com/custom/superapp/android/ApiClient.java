package com.custom.superapp.android;

import android.content.Context;
import android.content.SharedPreferences;
import android.os.Handler;
import android.os.Looper;

import org.json.JSONArray;
import org.json.JSONObject;

import java.io.BufferedReader;
import java.io.InputStream;
import java.io.InputStreamReader;
import java.io.OutputStream;
import java.net.HttpURLConnection;
import java.net.URL;
import java.net.URLEncoder;
import java.nio.charset.StandardCharsets;
import java.util.ArrayList;
import java.util.Collections;
import java.util.HashMap;
import java.util.HashSet;
import java.util.List;
import java.util.Map;
import java.util.Set;
import java.util.UUID;
import java.util.concurrent.ExecutorService;
import java.util.concurrent.Executors;

/**
 * Khách hàng API dùng chung 100% với SuperApp iPhone (địa chỉ máy chủ ẩn hoàn toàn trong RustCoreBridge).
 * Đồng bộ Tài khoản SĐT/@user (không OTP), Chat 1-1/Nhóm, Ảnh, Bảng tin, Bạn bè, Gọi điện Android <-> iOS,
 * và hàng đợi TikTok Sliding Window (20 -> +20 -> Xoá 20 cũ, tối đa 50 video).
 */
public final class ApiClient {
    private static final String PREFS = "superapp_vn_prefs";

    private final SharedPreferences prefs;
    private final LocalCacheStore localStore;
    private final ExecutorService netExec = Executors.newFixedThreadPool(4);
    private final Handler mainHandler = new Handler(Looper.getMainLooper());
    private final String hiddenApiBaseUrl;

    public String authToken;
    public Models.UserProfile currentUser;
    public boolean isGuestLocalMode = false;
    public String serverHealthLabel = "SuperApp Cloud · Đang kết nối...";

    // Dữ liệu TikTok Sliding Window (20 -> +20 -> Xoá 20 cũ, tối đa 50)
    public final List<Models.TikTokVideo> tiktokVideos = new ArrayList<>();
    public String tiktokSourceLabel = "TikTok VN";
    private final List<String> recentSeenTikTokIds = new ArrayList<>();
    private final Map<String, String> cachedChallengeIds = new HashMap<>();
    private final int tikTokBatchSize = 22;
    private final int tikTokMaxWindowSize = 140;
    private static final String[] VN_CHALLENGE_IDS = {
            "1604496473403393", "84329426", "57577487", "1592807407865858",
            "1629672722739202", "1608116289805313", "34162206", "1607911407427585", "198118"
    };
    private int tikTokFeedRound = 0;
    private volatile boolean isFetchingMoreTikTok = false;

    public interface Callback<T> {
        void onSuccess(T data);
        void onError(String message);
    }

    public ApiClient(Context ctx, LocalCacheStore localStore) {
        this.prefs = ctx.getApplicationContext().getSharedPreferences(PREFS, Context.MODE_PRIVATE);
        this.localStore = localStore;
        this.hiddenApiBaseUrl = RustCoreBridge.getApiBaseUrl();
        this.authToken = prefs.getString("auth_token", "");
        String userJson = prefs.getString("cached_user", "");
        if (!userJson.isEmpty()) {
            try {
                this.currentUser = Models.UserProfile.fromJson(new JSONObject(userJson));
            } catch (Exception ignored) {}
        }
    }

    public boolean isSignedIn() {
        return (!authToken.isEmpty() && currentUser != null) || isGuestLocalMode;
    }

    public void persistSession(String token, Models.UserProfile user) {
        this.authToken = token == null ? "" : token;
        this.currentUser = user;
        this.isGuestLocalMode = false;
        SharedPreferences.Editor ed = prefs.edit().putString("auth_token", this.authToken);
        if (user != null) ed.putString("cached_user", user.toJson().toString());
        else ed.remove("cached_user");
        ed.apply();
    }

    public void enterGuestLocalMode() {
        this.isGuestLocalMode = true;
        if (this.currentUser == null) {
            Models.UserProfile g = new Models.UserProfile();
            g.id = "local_guest";
            g.phone = "Chế độ Khách";
            g.email = "";
            g.username = "android_guest";
            g.displayName = "Khách Local-First";
            g.bio = "Chế độ Local-First SQLite WAL · Rust Core v2.9 Official";
            g.statusText = "Đang trải nghiệm";
            g.groupsCount = 3;
            this.currentUser = g;
        }
    }

    public void logout() {
        this.authToken = "";
        this.currentUser = null;
        this.isGuestLocalMode = false;
        prefs.edit().remove("auth_token").remove("cached_user").apply();
    }

    // ==================== LOW-LEVEL HTTP (ENDPOINT ẨN TRONG RUST CORE + KEEP-ALIVE POOL) ====================

    private JSONObject requestSync(String method, String route, Map<String, String> query, JSONObject body, boolean auth) throws Exception {
        return requestSync(method, route, query, body, auth, 20000);
    }

    private JSONObject requestSync(String method, String route, Map<String, String> query, JSONObject body, boolean auth, int timeoutMs) throws Exception {
        String base = hiddenApiBaseUrl.replaceAll("[/ ]+$", "");
        String cleanRoute = route.startsWith("/") ? route : "/" + route;
        StringBuilder sb = new StringBuilder(base).append("/index.php?route=")
                .append(URLEncoder.encode(cleanRoute, "UTF-8"));
        if (query != null) {
            for (Map.Entry<String, String> e : query.entrySet()) {
                sb.append("&").append(URLEncoder.encode(e.getKey(), "UTF-8"))
                        .append("=").append(URLEncoder.encode(e.getValue(), "UTF-8"));
            }
        }
        HttpURLConnection conn = (HttpURLConnection) new URL(sb.toString()).openConnection();
        conn.setRequestMethod(method);
        conn.setUseCaches(false);
        conn.setConnectTimeout(Math.min(8000, timeoutMs));
        conn.setReadTimeout(timeoutMs);
        conn.setRequestProperty("Accept", "application/json");
        conn.setRequestProperty("Connection", "keep-alive");
        if (auth && !authToken.isEmpty()) {
            conn.setRequestProperty("Authorization", "Bearer " + authToken);
        }
        if (body != null) {
            conn.setDoOutput(true);
            conn.setRequestProperty("Content-Type", "application/json; charset=utf-8");
            byte[] payload = body.toString().getBytes(StandardCharsets.UTF_8);
            conn.setFixedLengthStreamingMode(payload.length);
            try (OutputStream os = conn.getOutputStream()) {
                os.write(payload);
            }
        }
        int code = conn.getResponseCode();
        InputStream stream = (code >= 200 && code < 400) ? conn.getInputStream() : conn.getErrorStream();
        String raw = readStream(stream);

        JSONObject json = null;
        try {
            json = new JSONObject(raw);
        } catch (Exception ignored) {}

        if (code >= 200 && code < 300 && json != null && json.optBoolean("ok", true)) {
            return json;
        }
        if (json != null && !json.optString("error", "").isEmpty()) {
            throw new Exception(json.optString("error"));
        }
        throw new Exception("Máy chủ tạm thời không phản hồi (HTTP " + code + "). Vui lòng thử lại.");
    }

    private static String readStream(InputStream is) {
        if (is == null) return "";
        try (BufferedReader br = new BufferedReader(new InputStreamReader(is, StandardCharsets.UTF_8))) {
            StringBuilder sb = new StringBuilder();
            String line;
            while ((line = br.readLine()) != null) sb.append(line);
            return sb.toString();
        } catch (Exception e) {
            return "";
        }
    }

    private static String normalizePhoneVn(String raw) {
        if (raw == null) return "";
        String digits = raw.replaceAll("\\D+", "");
        if (digits.startsWith("84") && digits.length() >= 10 && digits.length() <= 12) {
            digits = "0" + digits.substring(2);
        }
        return digits;
    }

    private void runAsync(Runnable task) {
        netExec.execute(task);
    }

    private <T> void ok(Callback<T> cb, T data) {
        if (cb != null) mainHandler.post(() -> cb.onSuccess(data));
    }

    private <T> void err(Callback<T> cb, String msg) {
        if (cb != null) mainHandler.post(() -> cb.onError(msg == null ? "Lỗi kết nối mạng" : msg));
    }

    // ==================== INSTANT PHONE AUTH & HEALTH (NO OTP) ====================

    public void checkHealth(Callback<String> cb) {
        runAsync(() -> {
            try {
                JSONObject j = requestSync("GET", "/health", null, null, false);
                int users = j.optInt("users", 0);
                serverHealthLabel = "SuperApp Cloud · Sẵn sàng (" + users + " thành viên)";
                ok(cb, serverHealthLabel);
            } catch (Exception e) {
                serverHealthLabel = "Đang ngoại tuyến · Chế độ Local-First";
                err(cb, e.getMessage());
            }
        });
    }

    public void registerInstant(String phone, String username, String displayName, String password, Callback<Models.UserProfile> cb) {
        runAsync(() -> {
            try {
                String cleanPhone = normalizePhoneVn(phone);
                String cleanUser = username == null ? "" : username.trim().toLowerCase().replace("@", "");
                String cleanName = (displayName == null || displayName.trim().isEmpty()) ? cleanUser : displayName.trim();
                if (cleanPhone.length() < 9 || cleanPhone.length() > 12) {
                    throw new Exception("Số điện thoại không hợp lệ (nhập đủ 9–11 số, VD: 0912345678).");
                }
                if (password == null || password.length() < 6) {
                    throw new Exception("Mật khẩu phải có ít nhất 6 ký tự.");
                }

                JSONObject body = new JSONObject();
                body.put("phone", cleanPhone);
                body.put("username", cleanUser);
                body.put("display_name", cleanName);
                body.put("password", password);

                JSONObject j;
                try {
                    j = requestSync("POST", "/auth/register", null, body, false);
                } catch (Exception firstErr) {
                    String em = firstErr.getMessage() == null ? "" : firstErr.getMessage();
                    boolean isLegacyMiss = em.contains("Route not found")
                            || em.contains("HTTP 404")
                            || em.contains("Vui lòng đăng nhập")
                            || em.contains("HTTP 401");
                    if (!isLegacyMiss) {
                        throw firstErr;
                    }
                    // Dự phòng tương thích ngược nếu hosting còn bản cũ chưa có /auth/register
                    String synthEmail = cleanPhone + "@phone.superapp.vn";
                    JSONObject reqBody = new JSONObject();
                    reqBody.put("email", synthEmail);
                    reqBody.put("username", cleanUser);
                    reqBody.put("display_name", cleanName);
                    reqBody.put("password", password);
                    JSONObject reqRes = requestSync("POST", "/auth/request-otp", null, reqBody, false);
                    String msg = reqRes.optString("message", "");
                    java.util.regex.Matcher m = java.util.regex.Pattern.compile("\\b\\d{6}\\b").matcher(msg);
                    if (!m.find()) {
                        throw new Exception("Máy chủ đang đồng bộ đăng ký nhanh bằng SĐT. Hãy cập nhật hosting index.php v2.4!");
                    }
                    JSONObject verBody = new JSONObject();
                    verBody.put("email", synthEmail);
                    verBody.put("otp", m.group());
                    j = requestSync("POST", "/auth/verify-otp", null, verBody, false);
                }

                String tok = j.optString("token", "");
                Models.UserProfile u = Models.UserProfile.fromJson(j.optJSONObject("user"));
                if (tok.isEmpty() || u == null) throw new Exception("Phản hồi tạo tài khoản không hợp lệ.");
                if (u.phone.isEmpty()) u.phone = cleanPhone;
                persistSession(tok, u);
                ok(cb, u);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void login(String identifier, String password, Callback<Models.UserProfile> cb) {
        runAsync(() -> {
            try {
                String trimmed = identifier == null ? "" : identifier.trim();
                JSONObject body = new JSONObject();
                body.put("identifier", trimmed);
                body.put("password", password);

                JSONObject j;
                try {
                    j = requestSync("POST", "/auth/login", null, body, false);
                } catch (Exception firstErr) {
                    String phoneNorm = normalizePhoneVn(trimmed);
                    if (phoneNorm.length() >= 9 && !trimmed.contains("@")) {
                        JSONObject alt = new JSONObject();
                        alt.put("identifier", phoneNorm + "@phone.superapp.vn");
                        alt.put("password", password);
                        j = requestSync("POST", "/auth/login", null, alt, false);
                    } else {
                        throw firstErr;
                    }
                }
                String tok = j.optString("token", "");
                Models.UserProfile u = Models.UserProfile.fromJson(j.optJSONObject("user"));
                if (tok.isEmpty() || u == null) throw new Exception("Phản hồi đăng nhập không hợp lệ.");
                persistSession(tok, u);
                ok(cb, u);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void refreshMe(Callback<Models.UserProfile> cb) {
        if (authToken.isEmpty()) {
            ok(cb, currentUser);
            return;
        }
        runAsync(() -> {
            try {
                JSONObject j = requestSync("GET", "/me", null, null, true);
                Models.UserProfile u = Models.UserProfile.fromJson(j.optJSONObject("user"));
                if (u != null) persistSession(authToken, u);
                ok(cb, u);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void updateProfile(String displayName, String username, String bio, String statusText, Callback<Models.UserProfile> cb) {
        if (authToken.isEmpty()) {
            if (currentUser != null) {
                currentUser.displayName = displayName;
                currentUser.username = username;
                currentUser.bio = bio;
                currentUser.statusText = statusText;
            }
            ok(cb, currentUser);
            return;
        }
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("display_name", displayName);
                b.put("username", username);
                b.put("bio", bio);
                b.put("status_text", statusText);
                JSONObject j = requestSync("POST", "/me/profile", null, b, true);
                Models.UserProfile u = Models.UserProfile.fromJson(j.optJSONObject("user"));
                if (u != null) persistSession(authToken, u);
                ok(cb, u);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void uploadAvatarBase64(String base64Jpeg, Callback<Models.UserProfile> cb) {
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("image_base64", base64Jpeg);
                JSONObject j = requestSync("POST", "/me/avatar", null, b, true);
                Models.UserProfile u = Models.UserProfile.fromJson(j.optJSONObject("user"));
                if (u != null) persistSession(authToken, u);
                ok(cb, u);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void uploadCoverBase64(String base64Jpeg, Callback<Models.UserProfile> cb) {
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("image_base64", base64Jpeg);
                JSONObject j = requestSync("POST", "/me/cover", null, b, true);
                Models.UserProfile u = Models.UserProfile.fromJson(j.optJSONObject("user"));
                if (u != null) persistSession(authToken, u);
                ok(cb, u);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    // ==================== FRIENDS & SEARCH ====================

    public static final class FriendsBundle {
        public List<Models.PublicUser> friends = new ArrayList<>();
        public List<Models.PublicUser> incoming = new ArrayList<>();
        public List<Models.PublicUser> outgoing = new ArrayList<>();
    }

    public void fetchFriends(Callback<FriendsBundle> cb) {
        if (authToken.isEmpty()) {
            ok(cb, new FriendsBundle());
            return;
        }
        runAsync(() -> {
            try {
                JSONObject j = requestSync("GET", "/friends", null, null, true);
                FriendsBundle fb = new FriendsBundle();
                fb.friends = Models.PublicUser.listFromJson(j.optJSONArray("friends"));
                fb.incoming = Models.PublicUser.listFromJson(j.optJSONArray("incoming"));
                fb.outgoing = Models.PublicUser.listFromJson(j.optJSONArray("outgoing"));
                ok(cb, fb);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void searchUsers(String query, Callback<List<Models.PublicUser>> cb) {
        if (authToken.isEmpty()) {
            ok(cb, Collections.emptyList());
            return;
        }
        runAsync(() -> {
            try {
                Map<String, String> q = new HashMap<>();
                q.put("q", query);
                JSONObject j = requestSync("GET", "/users/search", q, null, true);
                ok(cb, Models.PublicUser.listFromJson(j.optJSONArray("users")));
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void sendFriendRequest(String targetUserId, String username, Callback<String> cb) {
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("target_user_id", targetUserId == null ? "" : targetUserId);
                b.put("username", username == null ? "" : username);
                JSONObject j = requestSync("POST", "/friends/request", null, b, true);
                ok(cb, j.optString("message", "Đã gửi lời mời kết bạn!"));
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void respondFriendRequest(String requesterId, boolean accept, Callback<Boolean> cb) {
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("requester_id", requesterId);
                b.put("accept", accept);
                requestSync("POST", "/friends/respond", null, b, true);
                ok(cb, true);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    // ==================== CHATS & GROUPS ====================

    public void fetchChats(Callback<List<Models.RemoteChat>> cb) {
        if (authToken.isEmpty()) {
            ok(cb, localStore.getLocalRooms());
            return;
        }
        runAsync(() -> {
            try {
                JSONObject j = requestSync("GET", "/chats", null, null, true);
                ok(cb, Models.RemoteChat.listFromJson(j.optJSONArray("chats")));
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void openDm(String targetUserId, Callback<String> cb) {
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("target_user_id", targetUserId);
                JSONObject j = requestSync("POST", "/chats/dm", null, b, true);
                ok(cb, j.optString("chat_id", ""));
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void createGroup(String name, String description, boolean isVoiceSquad, List<String> members, Callback<String> cb) {
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("name", name);
                b.put("description", description);
                b.put("is_voice_squad", isVoiceSquad);
                b.put("avatar_symbol", isVoiceSquad ? "gamecontroller.fill" : "person.3.fill");
                JSONArray arr = new JSONArray();
                for (String m : members) arr.put(m);
                b.put("members", arr);
                JSONObject j = requestSync("POST", "/chats/group", null, b, true);
                ok(cb, j.optString("chat_id", ""));
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void addMemberToGroup(String chatId, String username, Callback<Boolean> cb) {
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("chat_id", chatId);
                b.put("username", username);
                requestSync("POST", "/chats/add-member", null, b, true);
                ok(cb, true);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void fetchMessages(String chatId, Callback<List<Models.RemoteMessage>> cb) {
        if (authToken.isEmpty()) {
            ok(cb, localStore.getLocalMessages(chatId));
            return;
        }
        runAsync(() -> {
            try {
                Map<String, String> q = new HashMap<>();
                q.put("chat_id", chatId);
                JSONObject j = requestSync("GET", "/chats/messages", q, null, true);
                ok(cb, Models.RemoteMessage.listFromJson(j.optJSONArray("messages")));
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void sendMessage(String chatId, String content, String imageBase64, Callback<Models.RemoteMessage> cb) {
        if (authToken.isEmpty()) {
            Models.RemoteMessage m = localStore.addLocalMessage(chatId, "me", "Bạn", content);
            ok(cb, m);
            return;
        }
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("chat_id", chatId);
                b.put("content", content == null ? "" : content);
                if (imageBase64 != null && !imageBase64.isEmpty()) {
                    b.put("image_base64", imageBase64);
                }
                JSONObject j = requestSync("POST", "/chats/messages", null, b, true);
                ok(cb, Models.RemoteMessage.fromJson(j.optJSONObject("message")));
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void reactToMessage(String messageId, String emoji, Callback<Boolean> cb) {
        if (authToken.isEmpty()) return;
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("message_id", messageId);
                b.put("emoji", emoji);
                requestSync("POST", "/chats/react", null, b, true);
                ok(cb, true);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    // ==================== SOCIAL FEED ====================

    public void fetchFeed(Callback<List<Models.FeedPost>> cb) {
        if (authToken.isEmpty()) {
            ok(cb, Collections.emptyList());
            return;
        }
        runAsync(() -> {
            try {
                JSONObject j = requestSync("GET", "/feed/posts", null, null, true);
                ok(cb, Models.FeedPost.listFromJson(j.optJSONArray("posts")));
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void createPost(String content, String imageBase64, Callback<Boolean> cb) {
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("content", content);
                if (imageBase64 != null && !imageBase64.isEmpty()) {
                    b.put("image_base64", imageBase64);
                }
                requestSync("POST", "/feed/posts", null, b, true);
                ok(cb, true);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void togglePostLike(String postId, Callback<JSONObject> cb) {
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("post_id", postId);
                JSONObject j = requestSync("POST", "/feed/like", null, b, true);
                ok(cb, j);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void fetchPostComments(String postId, Callback<List<Models.PostComment>> cb) {
        runAsync(() -> {
            try {
                Map<String, String> q = new HashMap<>();
                q.put("post_id", postId);
                JSONObject j = requestSync("GET", "/feed/comments", q, null, true);
                ok(cb, Models.PostComment.listFromJson(j.optJSONArray("comments")));
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    public void addPostComment(String postId, String content, Callback<Boolean> cb) {
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("post_id", postId);
                b.put("content", content);
                requestSync("POST", "/feed/comment", null, b, true);
                ok(cb, true);
            } catch (Exception e) {
                err(cb, e.getMessage());
            }
        });
    }

    // ==================== CALL SIGNALING & REAL-TIME MEDIA SYNC (ANDROID <-> IPHONE) ====================

    public boolean sendCallSignalSync(String action, String callId, String calleeId, String chatId, boolean isVideo, boolean isGaming) {
        if (authToken == null || authToken.isEmpty()) return false;
        try {
            JSONObject b = new JSONObject();
            b.put("action", action);
            b.put("call_id", callId == null ? "" : callId);
            b.put("callee_id", calleeId == null ? "" : calleeId);
            b.put("chat_id", chatId == null ? "" : chatId);
            b.put("is_video", isVideo);
            b.put("is_gaming_mode", isGaming);
            requestSync("POST", "/calls/signal", null, b, true, 10000);
            return true;
        } catch (Exception ignored) {
            return false;
        }
    }

    public void sendCallSignal(String action, String callId, String calleeId, String chatId, boolean isVideo, boolean isGaming) {
        if (authToken == null || authToken.isEmpty()) return;
        runAsync(() -> sendCallSignalSync(action, callId, calleeId, chatId, isVideo, isGaming));
    }

    public Models.CallSyncResult syncCallSync(
            String callId,
            int lastAudioSeq,
            int lastFrameSeq,
            String audioB64,
            String frameB64,
            String frameKind,
            boolean isVideo,
            boolean isScreenSharing,
            boolean isGaming
    ) {
        return syncCallSync(callId, lastAudioSeq, lastFrameSeq, audioB64, frameB64, frameKind, isVideo, isScreenSharing, isGaming, "all");
    }

    public Models.CallSyncResult syncCallSync(
            String callId,
            int lastAudioSeq,
            int lastFrameSeq,
            String audioB64,
            String frameB64,
            String frameKind,
            boolean isVideo,
            boolean isScreenSharing,
            boolean isGaming,
            String syncMode
    ) {
        if (authToken == null || authToken.isEmpty() || callId == null || callId.isEmpty()) return null;
        try {
            JSONObject b = new JSONObject();
            b.put("call_id", callId);
            b.put("sync_mode", syncMode == null ? "all" : syncMode);
            b.put("last_audio_seq", lastAudioSeq);
            b.put("last_frame_seq", lastFrameSeq);
            b.put("frame_kind", frameKind == null ? "none" : frameKind);
            b.put("is_video", isVideo);
            b.put("is_screen_sharing", isScreenSharing);
            b.put("is_gaming_mode", isGaming);
            if (audioB64 != null && !audioB64.isEmpty()) {
                b.put("audio_ulaw_b64", audioB64);
            }
            if (frameB64 != null && !frameB64.isEmpty()) {
                b.put("frame_jpeg_b64", frameB64);
            }
            JSONObject j = requestSync("POST", "/calls/sync", null, b, true, 4500);
            return Models.CallSyncResult.fromJson(j);
        } catch (Exception ignored) {
            return null;
        }
    }

    public void pollIncomingCall(Callback<Models.IncomingCallSignal> cb) {
        if (authToken == null || authToken.isEmpty()) return;
        runAsync(() -> {
            try {
                JSONObject j = requestSync("GET", "/calls/poll", null, null, true, 8000);
                Models.IncomingCallSignal sig = Models.IncomingCallSignal.fromJson(j.optJSONObject("incoming_call"));
                if (sig != null) ok(cb, sig);
            } catch (Exception ignored) {}
        });
    }

    // ==================== TIKTOK SLIDING WINDOW (20 -> +20 -> XOÁ 20, MAX 50) ====================

    private void rememberSeenIds(List<String> ids) {
        for (String id : ids) {
            if (!recentSeenTikTokIds.contains(id)) recentSeenTikTokIds.add(id);
        }
        while (recentSeenTikTokIds.size() > 200) {
            recentSeenTikTokIds.remove(0);
        }
    }

    private volatile boolean isLoadingTikTok = false;

    public void loadTikTokFeed(String region, Runnable onInitialLoaded) {
        loadTikTokFeed(region, false, onInitialLoaded, null);
    }

    public void loadTikTokFeed(String region, boolean force, Runnable onInitialLoaded, Runnable onMetaUpdated) {
        if (isLoadingTikTok) return;
        if (!force && !tiktokVideos.isEmpty()) {
            if (onInitialLoaded != null) mainHandler.post(onInitialLoaded);
            return;
        }
        isLoadingTikTok = true;
        runAsync(() -> {
            try {
                tikTokFeedRound = 0;
                recentSeenTikTokIds.clear();
                List<Models.TikTokVideo> rawBatch = fetchTikTokBatchSync(region, tikTokBatchSize);
                List<Models.TikTokVideo> unique = new ArrayList<>();
                Set<String> seen = new HashSet<>();
                for (Models.TikTokVideo v : rawBatch) {
                    if (seen.add(v.id)) unique.add(v);
                }
                if (unique.size() < 16) {
                    try { Thread.sleep(1150); } catch (InterruptedException ignored) {}
                    List<Models.TikTokVideo> extra = fetchDirectTikWmChallengePostsSync(VN_CHALLENGE_IDS[0], 25, 0);
                    for (Models.TikTokVideo v : extra) {
                        if (seen.add(v.id)) {
                            unique.add(v);
                            if (unique.size() >= tikTokBatchSize) break;
                        }
                    }
                }
                final List<Models.TikTokVideo> finalBatch = unique;
                mainHandler.post(() -> {
                    isLoadingTikTok = false;
                    if (!finalBatch.isEmpty()) {
                        tiktokVideos.clear();
                        List<Models.TikTokVideo> firstBatch = finalBatch.subList(0, Math.min(tikTokBatchSize, finalBatch.size()));
                        tiktokVideos.addAll(firstBatch);
                        List<String> ids = new ArrayList<>();
                        for (Models.TikTokVideo v : firstBatch) ids.add(v.id);
                        rememberSeenIds(ids);
                        tiktokSourceLabel = "TikTok VN";
                        if (onInitialLoaded != null) onInitialLoaded.run();
                        // Chỉ cập nhật bộ đếm nền — KHÔNG BAO GIỜ gọi lại onInitialLoaded làm reset về video đầu!
                        prefetchAround(0, onMetaUpdated);
                        mainHandler.postDelayed(() -> appendNextTikTokBatch(region, onMetaUpdated), 1350);
                    } else if (tiktokVideos.isEmpty()) {
                        Models.TikTokVideo demo = new Models.TikTokVideo();
                        demo.id = "reel_demo_01";
                        demo.playUrl = "https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerBlazes.mp4";
                        demo.authorName = "SuperApp VN";
                        demo.authorUsername = "@superapp.vn";
                        demo.title = "Video Demo Offline — Bấm nút tải lại khi có mạng!";
                        demo.musicTitle = "Âm thanh gốc · SuperApp VN";
                        demo.likesCount = 1280;
                        tiktokVideos.add(demo);
                        tiktokSourceLabel = "Offline Demo";
                        if (onInitialLoaded != null) onInitialLoaded.run();
                    }
                });
            } catch (Throwable ignored) {
                isLoadingTikTok = false;
            }
        });
    }

    /**
     * Điều phối hàng đợi mượt vô tận trực tiếp bằng lõi RustCoreBridge.planVideoWindow.
     */
    public int handleTikTokViewed(String videoId, Runnable onUpdated) {
        int idx = findVideoIndex(videoId);
        if (idx < 0) return -1;

        RustCoreBridge.WindowPlan plan = RustCoreBridge.planVideoWindow(tiktokVideos.size(), idx);

        if (plan.evictFirstCount > 0 && plan.evictFirstCount < tiktokVideos.size()) {
            Set<String> evicted = new HashSet<>();
            List<String> seenAdd = new ArrayList<>();
            for (int i = 0; i < plan.evictFirstCount; i++) {
                String id = tiktokVideos.get(0).id;
                evicted.add(id);
                seenAdd.add(id);
                tiktokVideos.remove(0);
            }
            rememberSeenIds(seenAdd);
            localStore.evictVideoIds(evicted);
            localStore.enforceDiskLimitMb(50);
            idx = findVideoIndex(videoId);
            if (onUpdated != null) onUpdated.run();
        }

        int start = Math.min(tiktokVideos.size(), plan.prefetchStart);
        int end = Math.min(tiktokVideos.size(), plan.prefetchEnd);
        if (start < end) {
            localStore.prefetchUpcoming(new ArrayList<>(tiktokVideos.subList(start, end)), onUpdated);
        }

        if (plan.shouldFetchMore || idx >= tiktokVideos.size() - 10) {
            appendNextTikTokBatch("VN", tiktokVideos.size() >= tikTokMaxWindowSize - 8, onUpdated);
        }
        return idx;
    }

    public void appendNextTikTokBatch(String region, Runnable onUpdated) {
        appendNextTikTokBatch(region, false, onUpdated);
    }

    public void appendNextTikTokBatch(String region, boolean forceRoom, Runnable onUpdated) {
        if (isFetchingMoreTikTok) return;
        // Chỉ dọn 40 mục cũ khi vượt 130 video để không bao giờ dịch chỉ mục sớm
        if ((forceRoom || tiktokVideos.size() >= tikTokMaxWindowSize - 8) && tiktokVideos.size() > 60) {
            Set<String> evicted = new HashSet<>();
            List<String> seenAdd = new ArrayList<>();
            for (int i = 0; i < 40; i++) {
                String id = tiktokVideos.remove(0).id;
                evicted.add(id);
                seenAdd.add(id);
            }
            rememberSeenIds(seenAdd);
            localStore.evictVideoIds(evicted);
        }
        int roomLeft = tikTokMaxWindowSize - tiktokVideos.size();
        if (roomLeft <= 0) return;

        isFetchingMoreTikTok = true;
        final Set<String> knownSnapshot = new HashSet<>(recentSeenTikTokIds);
        for (Models.TikTokVideo v : tiktokVideos) knownSnapshot.add(v.id);
        final int round = ++tikTokFeedRound;

        runAsync(() -> {
            try {
                List<Models.TikTokVideo> incoming = fetchTikTokBatchSync(region, 25, round);
                int freshCount = 0;
                for (Models.TikTokVideo v : incoming) {
                    if (!knownSnapshot.contains(v.id)) freshCount++;
                }
                if (freshCount < Math.min(8, roomLeft)) {
                    String cid = VN_CHALLENGE_IDS[round % VN_CHALLENGE_IDS.length];
                    int pageCursor = (round / VN_CHALLENGE_IDS.length) * 25;
                    try { Thread.sleep(1150); } catch (InterruptedException ignored) {}
                    List<Models.TikTokVideo> extra = fetchDirectTikWmChallengePostsSync(cid, 25, pageCursor);
                    if (extra.isEmpty()) {
                        try { Thread.sleep(1150); } catch (InterruptedException ignored) {}
                        extra = fetchDirectTikWmFeedSync(region, 30);
                    }
                    incoming.addAll(extra);
                }

                mainHandler.post(() -> {
                    isFetchingMoreTikTok = false;
                    int actualRoom = Math.max(0, tikTokMaxWindowSize - tiktokVideos.size());
                    int target = Math.min(tikTokBatchSize, actualRoom);
                    if (target <= 0) return;

                    Set<String> seen = new HashSet<>(recentSeenTikTokIds);
                    for (Models.TikTokVideo v : tiktokVideos) seen.add(v.id);

                    List<Models.TikTokVideo> appended = new ArrayList<>();
                    for (Models.TikTokVideo v : incoming) {
                        if (!seen.contains(v.id)) {
                            seen.add(v.id);
                            appended.add(v);
                            if (appended.size() >= target) break;
                        }
                    }
                    if (appended.isEmpty()) {
                        Set<String> curIds = new HashSet<>();
                        for (Models.TikTokVideo v : tiktokVideos) curIds.add(v.id);
                        for (Models.TikTokVideo v : incoming) {
                            if (!curIds.contains(v.id)) {
                                curIds.add(v.id);
                                appended.add(v);
                                if (appended.size() >= target) break;
                            }
                        }
                    }
                    if (!appended.isEmpty()) {
                        tiktokVideos.addAll(appended);
                        List<String> ids = new ArrayList<>();
                        for (Models.TikTokVideo v : appended) ids.add(v.id);
                        rememberSeenIds(ids);
                    }
                    if (onUpdated != null) onUpdated.run();
                });
            } catch (Throwable t) {
                mainHandler.post(() -> isFetchingMoreTikTok = false);
            }
        });
    }

    public void searchTikTok(String keyword, Runnable onUpdated) {
        String trimmed = keyword == null ? "" : keyword.trim();
        if (trimmed.isEmpty()) {
            loadTikTokFeed("VN", onUpdated);
            return;
        }
        runAsync(() -> {
            List<Models.TikTokVideo> found = new ArrayList<>();
            try {
                Map<String, String> q = new HashMap<>();
                q.put("q", trimmed);
                q.put("count", "22");
                JSONObject j = requestSync("GET", "/tiktok/search", q, null, false);
                found = Models.TikTokVideo.listFromJson(j.optJSONArray("videos"));
            } catch (Exception ignored) {}
            if (found.isEmpty()) {
                found = searchDirectTikWmChallengeSync(trimmed, 25, 0);
            }
            final List<Models.TikTokVideo> result = found;
            mainHandler.post(() -> {
                if (!result.isEmpty()) {
                    tiktokVideos.clear();
                    tiktokVideos.addAll(result);
                    tiktokSourceLabel = "#" + trimmed.replace("#", "");
                    prefetchAround(0, onUpdated);
                    if (onUpdated != null) onUpdated.run();
                }
            });
        });
    }

    public void resolveTikTokUrl(String rawUrl, Callback<Models.TikTokVideo> cb) {
        runAsync(() -> {
            String clean = rawUrl == null ? "" : rawUrl.trim();
            Models.TikTokVideo resolved = null;
            try {
                JSONObject b = new JSONObject();
                b.put("url", clean);
                JSONObject j = requestSync("POST", "/tiktok/resolve", null, b, false);
                JSONObject vo = j.optJSONObject("video");
                if (vo != null) resolved = Models.TikTokVideo.fromJson(vo);
            } catch (Exception ignored) {}

            if (resolved == null) {
                try {
                    String api = "https://www.tikwm.com/api/?url=" + URLEncoder.encode(clean, "UTF-8") + "&hd=1";
                    String raw = httpGetSimple(api);
                    JSONObject root = new JSONObject(raw);
                    resolved = Models.TikTokVideo.fromDirectTikWm(root.optJSONObject("data"), true);
                } catch (Exception ignored) {}
            }

            if (resolved != null) {
                final Models.TikTokVideo vid = resolved;
                mainHandler.post(() -> {
                    tiktokVideos.add(0, vid);
                    tiktokSourceLabel = "TikTok HD";
                    prefetchAround(0, null);
                    cb.onSuccess(vid);
                });
            } else {
                err(cb, "Không đọc được link TikTok này. Hãy kiểm tra link công khai!");
            }
        });
    }

    public void fetchTikTokComments(String videoId, Callback<List<Models.TikTokComment>> cb) {
        runAsync(() -> {
            try {
                Map<String, String> q = new HashMap<>();
                q.put("video_id", videoId);
                JSONObject j = requestSync("GET", "/tiktok/comments", q, null, false);
                List<Models.TikTokComment> list = Models.TikTokComment.listFromJson(j.optJSONArray("comments"));
                if (!list.isEmpty()) {
                    ok(cb, list);
                    return;
                }
            } catch (Exception ignored) {}

            // Dự phòng gọi trực tiếp TikWM Comments
            List<Models.TikTokComment> direct = new ArrayList<>();
            try {
                String rawId = videoId.replace("tt_", "");
                String raw = httpGetSimple("https://www.tikwm.com/api/comment/list?url=" + URLEncoder.encode(rawId, "UTF-8") + "&count=25");
                JSONObject root = new JSONObject(raw);
                JSONObject data = root.optJSONObject("data");
                JSONArray arr = data != null ? data.optJSONArray("comments") : null;
                if (arr != null) {
                    for (int i = 0; i < arr.length(); i++) {
                        JSONObject c = arr.optJSONObject(i);
                        if (c == null) continue;
                        String text = c.optString("text", "");
                        if (text.isEmpty()) continue;
                        JSONObject u = c.optJSONObject("user");
                        String av = u != null ? u.optString("avatar", "") : "";
                        if (av.startsWith("/")) av = "https://www.tikwm.com" + av;
                        Models.TikTokComment cm = new Models.TikTokComment();
                        cm.id = "ttc_" + c.optString("id", UUID.randomUUID().toString());
                        cm.authorName = u != null ? u.optString("nickname", "Người dùng TikTok") : "Người dùng TikTok";
                        cm.authorUsername = u != null ? u.optString("unique_id", "tiktok") : "tiktok";
                        cm.authorAvatar = av;
                        cm.content = text;
                        cm.likesCount = c.optInt("digg_count", 0);
                        cm.timestamp = c.optLong("create_time", System.currentTimeMillis() / 1000L);
                        cm.source = "tiktok";
                        direct.add(cm);
                    }
                }
            } catch (Exception ignored) {}
            ok(cb, direct);
        });
    }

    public void postTikTokComment(String videoId, String content, Callback<Models.TikTokComment> cb) {
        String clean = content == null ? "" : content.trim();
        if (clean.isEmpty()) return;
        String authorName = currentUser != null ? currentUser.displayName : "Bạn";
        runAsync(() -> {
            try {
                JSONObject b = new JSONObject();
                b.put("video_id", videoId);
                b.put("content", clean);
                b.put("author_name", authorName);
                JSONObject j = requestSync("POST", "/tiktok/comments", null, b, !authToken.isEmpty());
                Models.TikTokComment cm = Models.TikTokComment.fromJson(j.optJSONObject("comment"));
                ok(cb, cm);
                return;
            } catch (Exception ignored) {}
            Models.TikTokComment local = new Models.TikTokComment();
            local.id = "local_" + UUID.randomUUID().toString().substring(0, 8);
            local.authorName = authorName;
            local.authorUsername = currentUser != null ? currentUser.username : "android_user";
            local.authorAvatar = currentUser != null ? currentUser.avatarUrl : "";
            local.content = clean;
            local.likesCount = 1;
            local.timestamp = System.currentTimeMillis() / 1000L;
            local.source = "superapp";
            ok(cb, local);
        });
    }

    private void prefetchAround(int idx, Runnable onStats) {
        // Chỉ tải trước video KẾ TIẾP để nhường 100% băng thông cho video đang phát
        int start = Math.min(tiktokVideos.size(), Math.max(0, idx + 1));
        int end = Math.min(tiktokVideos.size(), start + 2);
        if (start >= end) return;
        localStore.prefetchUpcoming(new ArrayList<>(tiktokVideos.subList(start, end)), onStats);
    }

    public int findVideoIndex(String videoId) {
        for (int i = 0; i < tiktokVideos.size(); i++) {
            if (tiktokVideos.get(i).id.equals(videoId)) return i;
        }
        return -1;
    }

    private List<Models.TikTokVideo> fetchTikTokBatchSync(String region, int count) {
        return fetchTikTokBatchSync(region, count, 0);
    }

    private List<Models.TikTokVideo> fetchTikTokBatchSync(String region, int count, int cursor) {
        try {
            Map<String, String> q = new HashMap<>();
            q.put("region", region);
            q.put("count", String.valueOf(count));
            q.put("cursor", String.valueOf(cursor));
            JSONObject j = requestSync("GET", "/tiktok/feed", q, null, false);
            if (!"fallback".equals(j.optString("source", ""))) {
                List<Models.TikTokVideo> list = Models.TikTokVideo.listFromJson(j.optJSONArray("videos"));
                if (!list.isEmpty()) return list;
            }
        } catch (Exception ignored) {}
        if (cursor > 0) {
            String cid = VN_CHALLENGE_IDS[(cursor - 1) % VN_CHALLENGE_IDS.length];
            int offset = ((cursor - 1) / VN_CHALLENGE_IDS.length) * 25;
            List<Models.TikTokVideo> ch = fetchDirectTikWmChallengePostsSync(cid, 25, offset);
            if (!ch.isEmpty()) return ch;
            try { Thread.sleep(1150); } catch (InterruptedException ignored) {}
        }
        return fetchDirectTikWmFeedSync(region, 30);
    }

    private List<Models.TikTokVideo> fetchDirectTikWmFeedSync(String region, int count) {
        List<Models.TikTokVideo> out = new ArrayList<>();
        try {
            String raw = httpGetSimple("https://www.tikwm.com/api/feed/list?region=" + region + "&count=" + count);
            JSONObject root = new JSONObject(raw);
            JSONArray arr = root.optJSONArray("data");
            if (arr != null) {
                for (int i = 0; i < arr.length(); i++) {
                    Models.TikTokVideo v = Models.TikTokVideo.fromDirectTikWm(arr.optJSONObject(i));
                    if (v != null) out.add(v);
                }
            }
        } catch (Exception ignored) {}
        return out;
    }

    private List<Models.TikTokVideo> fetchDirectTikWmChallengePostsSync(String challengeId, int count, int cursor) {
        List<Models.TikTokVideo> out = new ArrayList<>();
        try {
            String raw = httpGetSimple("https://www.tikwm.com/api/challenge/posts?challenge_id="
                    + URLEncoder.encode(challengeId, "UTF-8") + "&count=" + count + "&cursor=" + Math.max(0, cursor));
            JSONObject root = new JSONObject(raw);
            JSONObject data = root.optJSONObject("data");
            JSONArray arr = data != null ? data.optJSONArray("videos") : null;
            if (arr != null) {
                for (int i = 0; i < arr.length(); i++) {
                    Models.TikTokVideo v = Models.TikTokVideo.fromDirectTikWm(arr.optJSONObject(i));
                    if (v != null) out.add(v);
                }
            }
        } catch (Exception ignored) {}
        return out;
    }

    private List<Models.TikTokVideo> searchDirectTikWmChallengeSync(String keyword, int count, int cursor) {
        String clean = keyword == null ? "" : keyword.replace("#", "").replace(" ", "").toLowerCase();
        if (clean.isEmpty()) return fetchDirectTikWmFeedSync("VN", count);
        String cid = cachedChallengeIds.get(clean);
        if (cid == null || cid.isEmpty()) {
            try {
                String raw = httpGetSimple("https://www.tikwm.com/api/challenge/search?keywords="
                        + URLEncoder.encode(clean, "UTF-8") + "&count=3");
                JSONObject root = new JSONObject(raw);
                JSONObject data = root.optJSONObject("data");
                JSONArray ch = data != null ? data.optJSONArray("challenge_list") : null;
                if (ch != null && ch.length() > 0) {
                    JSONObject first = ch.optJSONObject(0);
                    if (first != null) {
                        cid = first.optString("id", "");
                        if (!cid.isEmpty()) cachedChallengeIds.put(clean, cid);
                    }
                }
            } catch (Exception ignored) {}
            try { Thread.sleep(1150); } catch (InterruptedException ignored) {}
        }
        if (cid != null && !cid.isEmpty()) {
            List<Models.TikTokVideo> out = fetchDirectTikWmChallengePostsSync(cid, count, cursor);
            if (!out.isEmpty()) return out;
        }
        return fetchDirectTikWmFeedSync("VN", count);
    }

    private String httpGetSimple(String urlStr) throws Exception {
        HttpURLConnection conn = (HttpURLConnection) new URL(urlStr).openConnection();
        conn.setConnectTimeout(10000);
        conn.setReadTimeout(15000);
        conn.setRequestProperty("User-Agent", "Mozilla/5.0 (Linux; Android 14) SuperAppVN/2.2.0");
        try {
            return readStream(conn.getInputStream());
        } finally {
            conn.disconnect();
        }
    }
}
