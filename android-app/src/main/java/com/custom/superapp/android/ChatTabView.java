package com.custom.superapp.android;

import android.app.AlertDialog;
import android.content.Context;
import android.graphics.Color;
import android.net.Uri;
import android.os.Handler;
import android.os.Looper;
import android.view.Gravity;
import android.view.View;
import android.widget.CheckBox;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.ArrayList;
import java.util.Arrays;
import java.util.List;
import java.util.Map;

/**
 * Tab Nhắn tin 1-1 & Nhóm (đồng bộ realtime Android <-> iPhone, gửi ảnh, thả cảm xúc, gọi thoại/video/Gaming Voice).
 */
public final class ChatTabView extends FrameLayout {
    public interface HostActions {
        void pickImage(ImageCallback cb);
        void startCall(String chatId, String targetName, String calleeUserId, boolean video, boolean gaming);
    }

    public interface ImageCallback {
        void onImagePicked(Uri uri);
    }

    private final ApiClient api;
    private final LocalCacheStore localStore;
    private final SoundEngine sound;
    private final HostActions host;
    private final Handler mainHandler = new Handler(Looper.getMainLooper());

    // Danh sách phòng chat
    private final LinearLayout listScreen;
    private final LinearLayout chatsContainer;
    private final TextView emptyHint;

    // Phòng chat đang mở
    private final LinearLayout roomScreen;
    private final TextView roomTitleTv;
    private final TextView roomSubTv;
    private final TextView addMemberBtn;
    private final ScrollView msgScroll;
    private final LinearLayout msgContainer;
    private final EditText msgInput;
    private final TextView attachPreviewPill;

    private final List<Models.RemoteChat> chats = new ArrayList<>();
    private Models.RemoteChat activeChat = null;
    private int lastMsgCount = 0;
    private String pendingImageBase64 = null;

    private final Runnable roomPoller = new Runnable() {
        @Override
        public void run() {
            if (activeChat != null && roomScreen.getVisibility() == View.VISIBLE) {
                loadMessages(activeChat.id, false);
                mainHandler.postDelayed(this, 3200);
            }
        }
    };

    public ChatTabView(Context ctx, ApiClient api, LocalCacheStore localStore, SoundEngine sound, HostActions host) {
        super(ctx);
        this.api = api;
        this.localStore = localStore;
        this.sound = sound;
        this.host = host;
        setBackgroundColor(UiKit.BG_DARK);

        // ==================== 1. DANH SÁCH CHAT ====================
        listScreen = new LinearLayout(ctx);
        listScreen.setOrientation(LinearLayout.VERTICAL);

        LinearLayout header = new LinearLayout(ctx);
        header.setOrientation(LinearLayout.HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 14), UiKit.dp(ctx, 14), UiKit.dp(ctx, 12));
        header.setBackgroundColor(UiKit.SURFACE);

        TextView title = UiKit.label(ctx, "Tin nhắn", 22, UiKit.TEXT_PRIMARY, true);
        header.addView(title, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));

        TextView newGroupBtn = UiKit.secondaryButton(ctx, "+ Tạo nhóm", UiKit.ORANGE, Color.WHITE, v -> showCreateGroupDialog());
        header.addView(newGroupBtn, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, UiKit.dp(ctx, 8), 0));

        TextView reloadBtn = UiKit.secondaryButton(ctx, "↻", UiKit.CARD, UiKit.TEXT_PRIMARY, v -> refreshChats());
        header.addView(reloadBtn);
        listScreen.addView(header);

        ScrollView listScroll = new ScrollView(ctx);
        chatsContainer = new LinearLayout(ctx);
        chatsContainer.setOrientation(LinearLayout.VERTICAL);
        chatsContainer.setPadding(UiKit.dp(ctx, 12), UiKit.dp(ctx, 10), UiKit.dp(ctx, 12), UiKit.dp(ctx, 20));
        listScroll.addView(chatsContainer, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
        listScreen.addView(listScroll, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f));

        emptyHint = UiKit.label(ctx, "Chưa có cuộc trò chuyện nào.\nHãy sang tab Bạn bè tìm @username hoặc bấm + Tạo nhóm!", 14, UiKit.TEXT_SECONDARY, false);
        emptyHint.setGravity(Gravity.CENTER);
        emptyHint.setPadding(UiKit.dp(ctx, 20), UiKit.dp(ctx, 40), UiKit.dp(ctx, 20), UiKit.dp(ctx, 20));
        chatsContainer.addView(emptyHint);

        addView(listScreen, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        // ==================== 2. PHÒNG CHAT CHI TIẾT ====================
        roomScreen = new LinearLayout(ctx);
        roomScreen.setOrientation(LinearLayout.VERTICAL);
        roomScreen.setBackgroundColor(UiKit.BG_DARK);
        roomScreen.setVisibility(View.GONE);

        LinearLayout roomHeader = new LinearLayout(ctx);
        roomHeader.setOrientation(LinearLayout.HORIZONTAL);
        roomHeader.setGravity(Gravity.CENTER_VERTICAL);
        roomHeader.setBackgroundColor(UiKit.SURFACE);
        roomHeader.setPadding(UiKit.dp(ctx, 10), UiKit.dp(ctx, 12), UiKit.dp(ctx, 10), UiKit.dp(ctx, 12));

        TextView backBtn = UiKit.secondaryButton(ctx, "←", UiKit.CARD, Color.WHITE, v -> closeRoom());
        roomHeader.addView(backBtn, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, UiKit.dp(ctx, 8), 0));

        LinearLayout titleCol = new LinearLayout(ctx);
        titleCol.setOrientation(LinearLayout.VERTICAL);
        roomTitleTv = UiKit.label(ctx, "Phòng chat", 16, Color.WHITE, true);
        roomTitleTv.setSingleLine(true);
        roomSubTv = UiKit.label(ctx, "Online", 11, UiKit.GREEN, false);
        titleCol.addView(roomTitleTv);
        titleCol.addView(roomSubTv);
        roomHeader.addView(titleCol, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));

        addMemberBtn = UiKit.secondaryButton(ctx, "+@", UiKit.CARD, UiKit.ORANGE, v -> showAddMemberDialog());
        roomHeader.addView(addMemberBtn, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 4), 0, 0, 0));

        TextView callVoice = UiKit.secondaryButton(ctx, "📞", UiKit.CARD, UiKit.GREEN, v -> {
            if (activeChat != null) host.startCall(activeChat.id, activeChat.name, activeChat.peerUserId, false, false);
        });
        roomHeader.addView(callVoice, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 4), 0, 0, 0));

        TextView callVideo = UiKit.secondaryButton(ctx, "📹", UiKit.CARD, UiKit.BLUE, v -> {
            if (activeChat != null) host.startCall(activeChat.id, activeChat.name, activeChat.peerUserId, true, false);
        });
        roomHeader.addView(callVideo, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 4), 0, 0, 0));

        TextView callGame = UiKit.secondaryButton(ctx, "🎮", UiKit.CARD, UiKit.ORANGE, v -> {
            if (activeChat != null) host.startCall(activeChat.id, activeChat.name, activeChat.peerUserId, false, true);
        });
        roomHeader.addView(callGame, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 4), 0, 0, 0));

        roomScreen.addView(roomHeader);

        msgScroll = new ScrollView(ctx);
        msgContainer = new LinearLayout(ctx);
        msgContainer.setOrientation(LinearLayout.VERTICAL);
        msgContainer.setPadding(UiKit.dp(ctx, 12), UiKit.dp(ctx, 10), UiKit.dp(ctx, 12), UiKit.dp(ctx, 14));
        msgScroll.addView(msgContainer, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
        roomScreen.addView(msgScroll, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f));

        attachPreviewPill = UiKit.pillBadge(ctx, "📎 Đã chọn 1 ảnh (bấm để bỏ)", UiKit.CARD_LIGHT, UiKit.ORANGE);
        attachPreviewPill.setVisibility(View.GONE);
        attachPreviewPill.setOnClickListener(v -> {
            pendingImageBase64 = null;
            attachPreviewPill.setVisibility(View.GONE);
        });
        roomScreen.addView(attachPreviewPill, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 12), UiKit.dp(ctx, 4), 0, UiKit.dp(ctx, 4)));

        LinearLayout composer = new LinearLayout(ctx);
        composer.setOrientation(LinearLayout.HORIZONTAL);
        composer.setGravity(Gravity.CENTER_VERTICAL);
        composer.setBackgroundColor(UiKit.SURFACE);
        composer.setPadding(UiKit.dp(ctx, 10), UiKit.dp(ctx, 8), UiKit.dp(ctx, 10), UiKit.dp(ctx, 10));

        TextView imgBtn = UiKit.secondaryButton(ctx, "🖼", UiKit.CARD, Color.WHITE, v -> host.pickImage(uri -> {
            String b64 = UiKit.encodeUriToBase64Jpeg(ctx, uri, 1080, 78);
            if (b64 != null) {
                pendingImageBase64 = b64;
                attachPreviewPill.setVisibility(View.VISIBLE);
            } else {
                UiKit.toast(ctx, "Không thể đọc ảnh này!");
            }
        }));
        composer.addView(imgBtn, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, UiKit.dp(ctx, 8), 0));

        msgInput = UiKit.inputField(ctx, "Nhắn tin...", false);
        composer.addView(msgInput, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));

        TextView sendBtn = UiKit.secondaryButton(ctx, "Gửi", UiKit.ORANGE, Color.WHITE, v -> sendCurrentMessage());
        composer.addView(sendBtn, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 8), 0, 0, 0));

        roomScreen.addView(composer);
        addView(roomScreen, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));
    }

    public boolean handleBackPress() {
        if (roomScreen.getVisibility() == View.VISIBLE) {
            closeRoom();
            return true;
        }
        return false;
    }

    public void refreshChats() {
        api.fetchChats(new ApiClient.Callback<List<Models.RemoteChat>>() {
            @Override
            public void onSuccess(List<Models.RemoteChat> data) {
                chats.clear();
                chats.addAll(data);
                renderChatList();
            }
            @Override
            public void onError(String message) {
                renderChatList();
            }
        });
    }

    public void openChatById(String chatId) {
        api.fetchChats(new ApiClient.Callback<List<Models.RemoteChat>>() {
            @Override
            public void onSuccess(List<Models.RemoteChat> data) {
                chats.clear();
                chats.addAll(data);
                renderChatList();
                for (Models.RemoteChat c : chats) {
                    if (c.id.equals(chatId)) {
                        openRoom(c);
                        return;
                    }
                }
            }
            @Override public void onError(String message) {}
        });
    }

    private void renderChatList() {
        Context ctx = getContext();
        chatsContainer.removeAllViews();
        if (chats.isEmpty()) {
            chatsContainer.addView(emptyHint);
            return;
        }
        for (Models.RemoteChat c : chats) {
            LinearLayout card = new LinearLayout(ctx);
            card.setOrientation(LinearLayout.HORIZONTAL);
            card.setGravity(Gravity.CENTER_VERTICAL);
            card.setBackground(UiKit.rounded(UiKit.SURFACE, 16, ctx));
            card.setPadding(UiKit.dp(ctx, 12), UiKit.dp(ctx, 12), UiKit.dp(ctx, 12), UiKit.dp(ctx, 12));

            card.addView(UiKit.createAvatarView(ctx, localStore, c.avatarUrl, c.name, 48, c.isOnline),
                    UiKit.lpMargin(UiKit.dp(ctx, 48), UiKit.dp(ctx, 48), 0, 0, UiKit.dp(ctx, 12), 0));

            LinearLayout col = new LinearLayout(ctx);
            col.setOrientation(LinearLayout.VERTICAL);

            LinearLayout top = new LinearLayout(ctx);
            top.setOrientation(LinearLayout.HORIZONTAL);
            String prefix = c.isVoiceSquad ? "🎮 " : (c.isGroup ? "👥 " : "");
            TextView nameTv = UiKit.label(ctx, prefix + c.name, 15, UiKit.TEXT_PRIMARY, true);
            nameTv.setSingleLine(true);
            top.addView(nameTv, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
            top.addView(UiKit.label(ctx, Models.formatRelativeTime(c.lastTimestamp), 11, UiKit.TEXT_MUTED, false));
            col.addView(top);

            TextView lastTv = UiKit.label(ctx, c.lastMessage, 13, UiKit.TEXT_SECONDARY, false);
            lastTv.setMaxLines(1);
            col.addView(lastTv, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 3), 0, 0));

            card.addView(col, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
            card.setOnClickListener(v -> openRoom(c));
            chatsContainer.addView(card, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 9)));
        }
    }

    private void openRoom(Models.RemoteChat chat) {
        activeChat = chat;
        lastMsgCount = 0;
        pendingImageBase64 = null;
        attachPreviewPill.setVisibility(View.GONE);
        roomTitleTv.setText(chat.name);
        roomSubTv.setText(chat.isGroup
                ? (chat.memberCount + " thành viên" + (chat.isVoiceSquad ? " · Voice Squad" : ""))
                : (chat.peerUsername.isEmpty() ? "Trò chuyện trực tiếp" : "@" + chat.peerUsername));
        addMemberBtn.setVisibility(chat.isGroup && !api.authToken.isEmpty() ? View.VISIBLE : View.GONE);
        listScreen.setVisibility(View.GONE);
        roomScreen.setVisibility(View.VISIBLE);
        loadMessages(chat.id, true);
        mainHandler.removeCallbacks(roomPoller);
        mainHandler.postDelayed(roomPoller, 3200);
    }

    public void closeRoom() {
        mainHandler.removeCallbacks(roomPoller);
        activeChat = null;
        roomScreen.setVisibility(View.GONE);
        listScreen.setVisibility(View.VISIBLE);
        refreshChats();
    }

    private void loadMessages(String chatId, boolean scrollDown) {
        api.fetchMessages(chatId, new ApiClient.Callback<List<Models.RemoteMessage>>() {
            @Override
            public void onSuccess(List<Models.RemoteMessage> list) {
                if (activeChat == null || !activeChat.id.equals(chatId)) return;
                boolean hasNew = lastMsgCount > 0 && list.size() > lastMsgCount;
                if (hasNew) {
                    Models.RemoteMessage last = list.get(list.size() - 1);
                    String myId = api.currentUser != null ? api.currentUser.id : "me";
                    if (!myId.equals(last.senderId)) sound.playMessageReceived();
                }
                lastMsgCount = list.size();
                renderMessages(list, scrollDown || hasNew);
            }
            @Override public void onError(String message) {}
        });
    }

    private void renderMessages(List<Models.RemoteMessage> list, boolean scrollToBottom) {
        Context ctx = getContext();
        msgContainer.removeAllViews();
        String myId = api.currentUser != null ? api.currentUser.id : "me";

        for (Models.RemoteMessage m : list) {
            boolean isMine = myId.equals(m.senderId) || "me".equals(m.senderId);
            LinearLayout row = new LinearLayout(ctx);
            row.setOrientation(LinearLayout.VERTICAL);
            row.setGravity(isMine ? Gravity.END : Gravity.START);

            if (!isMine) {
                row.addView(UiKit.label(ctx, m.senderName, 11, UiKit.TEXT_SECONDARY, true),
                        UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 4), 0, 0, UiKit.dp(ctx, 2)));
            }

            LinearLayout bubble = new LinearLayout(ctx);
            bubble.setOrientation(LinearLayout.VERTICAL);
            bubble.setBackground(UiKit.rounded(isMine ? UiKit.ORANGE : UiKit.CARD, 16, ctx));
            bubble.setPadding(UiKit.dp(ctx, 12), UiKit.dp(ctx, 9), UiKit.dp(ctx, 12), UiKit.dp(ctx, 9));

            if (!m.imageUrl.isEmpty()) {
                ImageView iv = new ImageView(ctx);
                iv.setScaleType(ImageView.ScaleType.CENTER_CROP);
                iv.setBackgroundColor(UiKit.CARD_LIGHT);
                LinearLayout.LayoutParams ilp = UiKit.lpMargin(UiKit.dp(ctx, 210), UiKit.dp(ctx, 170), 0, 0, 0, UiKit.dp(ctx, 6));
                bubble.addView(iv, ilp);
                localStore.loadImage(m.imageUrl, 640, bmp -> {
                    if (bmp != null) iv.setImageBitmap(bmp);
                });
            }

            if (!m.content.isEmpty()) {
                TextView txt = UiKit.label(ctx, m.content, 15, Color.WHITE, false);
                txt.setMaxWidth(UiKit.dp(ctx, 265));
                bubble.addView(txt);
            }

            TextView timeTv = UiKit.label(ctx, Models.formatRelativeTime(m.timestamp), 10, isMine ? 0xDDFFFFFF : UiKit.TEXT_MUTED, false);
            timeTv.setGravity(Gravity.END);
            bubble.addView(timeTv, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 3), 0, 0));

            bubble.setOnClickListener(v -> showReactionPicker(m));
            row.addView(bubble, UiKit.lp(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT));

            if (!m.reactions.isEmpty()) {
                StringBuilder rx = new StringBuilder();
                for (Map.Entry<String, Integer> e : m.reactions.entrySet()) {
                    if (rx.length() > 0) rx.append(" ");
                    rx.append(e.getKey()).append(e.getValue() > 1 ? e.getValue() : "");
                }
                row.addView(UiKit.pillBadge(ctx, rx.toString(), UiKit.SURFACE, Color.WHITE),
                        UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 2), 0, 0));
            }

            msgContainer.addView(row, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 9)));
        }

        if (scrollToBottom) {
            msgScroll.post(() -> msgScroll.fullScroll(View.FOCUS_DOWN));
        }
    }

    private void sendCurrentMessage() {
        if (activeChat == null) return;
        String text = msgInput.getText().toString().trim();
        String img = pendingImageBase64;
        if (text.isEmpty() && img == null) return;

        msgInput.setText("");
        pendingImageBase64 = null;
        attachPreviewPill.setVisibility(View.GONE);
        String cid = activeChat.id;

        api.sendMessage(cid, text, img, new ApiClient.Callback<Models.RemoteMessage>() {
            @Override
            public void onSuccess(Models.RemoteMessage data) {
                sound.playMessageSent();
                loadMessages(cid, true);
            }
            @Override
            public void onError(String message) {
                UiKit.toast(getContext(), message);
            }
        });
    }

    private void showReactionPicker(Models.RemoteMessage m) {
        if (api.authToken.isEmpty() || activeChat == null) return;
        String[] emojis = {"❤️", "😂", "👍", "🔥", "😮"};
        new AlertDialog.Builder(getContext())
                .setTitle("Thả cảm xúc tin nhắn")
                .setItems(emojis, (d, which) -> api.reactToMessage(m.id, emojis[which], new ApiClient.Callback<Boolean>() {
                    @Override
                    public void onSuccess(Boolean ok) {
                        if (activeChat != null) loadMessages(activeChat.id, false);
                    }
                    @Override public void onError(String message) {}
                }))
                .show();
    }

    private void showCreateGroupDialog() {
        Context ctx = getContext();
        if (api.authToken.isEmpty()) {
            UiKit.toast(ctx, "Đăng nhập tài khoản để tạo nhóm đồng bộ giữa Android & iPhone!");
            return;
        }
        LinearLayout box = new LinearLayout(ctx);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 12), UiKit.dp(ctx, 16), UiKit.dp(ctx, 8));

        EditText nameEt = UiKit.inputField(ctx, "Tên nhóm (vd: Squad Leo Rank)", false);
        EditText membersEt = UiKit.inputField(ctx, "Mời @username cách nhau dấu phẩy", false);
        CheckBox voiceChk = new CheckBox(ctx);
        voiceChk.setText("Bật nhóm Gaming Voice Squad 20kbps");
        voiceChk.setTextColor(UiKit.TEXT_PRIMARY);

        box.addView(nameEt, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 10)));
        box.addView(membersEt, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 10)));
        box.addView(voiceChk);

        new AlertDialog.Builder(ctx)
                .setTitle("Tạo nhóm Chat mới")
                .setView(box)
                .setPositiveButton("Tạo nhóm", (d, w) -> {
                    String gname = nameEt.getText().toString().trim();
                    if (gname.isEmpty()) return;
                    List<String> refs = new ArrayList<>();
                    for (String part : Arrays.asList(membersEt.getText().toString().split(","))) {
                        String p = part.trim().replace("@", "");
                        if (!p.isEmpty()) refs.add(p);
                    }
                    api.createGroup(gname, "Nhóm đồng bộ Android & iPhone", voiceChk.isChecked(), refs, new ApiClient.Callback<String>() {
                        @Override
                        public void onSuccess(String chatId) {
                            UiKit.toast(ctx, "Đã tạo nhóm " + gname + "!");
                            openChatById(chatId);
                        }
                        @Override
                        public void onError(String message) {
                            UiKit.toast(ctx, message);
                        }
                    });
                })
                .setNegativeButton("Huỷ", null)
                .show();
    }

    private void showAddMemberDialog() {
        if (activeChat == null) return;
        Context ctx = getContext();
        EditText et = UiKit.inputField(ctx, "Nhập @username thành viên muốn thêm", false);
        new AlertDialog.Builder(ctx)
                .setTitle("Thêm thành viên vào nhóm")
                .setView(et)
                .setPositiveButton("Thêm", (d, w) -> {
                    String u = et.getText().toString().trim().replace("@", "");
                    if (u.isEmpty()) return;
                    api.addMemberToGroup(activeChat.id, u, new ApiClient.Callback<Boolean>() {
                        @Override
                        public void onSuccess(Boolean ok) {
                            UiKit.toast(ctx, "Đã thêm @" + u + " vào nhóm!");
                            loadMessages(activeChat.id, true);
                        }
                        @Override
                        public void onError(String message) {
                            UiKit.toast(ctx, message);
                        }
                    });
                })
                .setNegativeButton("Huỷ", null)
                .show();
    }
}
