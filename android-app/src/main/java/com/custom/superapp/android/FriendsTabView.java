package com.custom.superapp.android;

import android.content.Context;
import android.graphics.Color;
import android.view.Gravity;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.List;

/**
 * Tab Bạn bè & Tìm kiếm @username (kết bạn, nhắn tin, gọi thoại/video thẳng sang iPhone & Android).
 */
public final class FriendsTabView extends LinearLayout {
    public interface FriendActions {
        void onOpenDmChat(String chatId);
        void onStartCall(String chatId, String targetName, String peerUserId, boolean video);
        void onIncomingCountChanged(int count);
    }

    private final ApiClient api;
    private final LocalCacheStore localStore;
    private final FriendActions actions;

    private final EditText searchInput;
    private final LinearLayout searchBox;
    private final LinearLayout incomingBox;
    private final LinearLayout friendsBox;

    public FriendsTabView(Context ctx, ApiClient api, LocalCacheStore localStore, FriendActions actions) {
        super(ctx);
        this.api = api;
        this.localStore = localStore;
        this.actions = actions;
        setOrientation(VERTICAL);
        setBackgroundColor(UiKit.BG_DARK);

        LinearLayout header = new LinearLayout(ctx);
        header.setOrientation(HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setBackgroundColor(UiKit.SURFACE);
        header.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 14), UiKit.dp(ctx, 14), UiKit.dp(ctx, 12));
        header.addView(UiKit.label(ctx, "Bạn bè & Tìm @user", 22, UiKit.TEXT_PRIMARY, true),
                new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        header.addView(UiKit.secondaryButton(ctx, "↻", UiKit.CARD, UiKit.TEXT_PRIMARY, v -> refreshFriends()));
        addView(header);

        ScrollView scroll = new ScrollView(ctx);
        LinearLayout body = new LinearLayout(ctx);
        body.setOrientation(VERTICAL);
        body.setPadding(UiKit.dp(ctx, 12), UiKit.dp(ctx, 12), UiKit.dp(ctx, 12), UiKit.dp(ctx, 24));
        scroll.addView(body, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
        addView(scroll, new LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f));

        // Thanh tìm kiếm @username
        LinearLayout searchRow = new LinearLayout(ctx);
        searchRow.setOrientation(HORIZONTAL);
        searchRow.setGravity(Gravity.CENTER_VERTICAL);
        searchInput = UiKit.inputField(ctx, "Tìm theo @username hoặc tên...", false);
        searchRow.addView(searchInput, new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        searchRow.addView(UiKit.secondaryButton(ctx, "Tìm", UiKit.ORANGE, Color.WHITE, v -> runSearch()),
                UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 8), 0, 0, 0));
        body.addView(searchRow, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 12)));

        searchBox = new LinearLayout(ctx);
        searchBox.setOrientation(VERTICAL);
        body.addView(searchBox);

        incomingBox = new LinearLayout(ctx);
        incomingBox.setOrientation(VERTICAL);
        body.addView(incomingBox);

        friendsBox = new LinearLayout(ctx);
        friendsBox.setOrientation(VERTICAL);
        body.addView(friendsBox);
    }

    public void refreshFriends() {
        api.fetchFriends(new ApiClient.Callback<ApiClient.FriendsBundle>() {
            @Override
            public void onSuccess(ApiClient.FriendsBundle fb) {
                if (actions != null) actions.onIncomingCountChanged(fb.incoming.size());
                renderBundle(fb);
            }
            @Override
            public void onError(String message) {
                renderBundle(new ApiClient.FriendsBundle());
            }
        });
    }

    private void runSearch() {
        String q = searchInput.getText().toString().trim();
        if (q.isEmpty()) return;
        api.searchUsers(q, new ApiClient.Callback<List<Models.PublicUser>>() {
            @Override
            public void onSuccess(List<Models.PublicUser> users) {
                renderSearchResults(users);
            }
            @Override public void onError(String message) {
                UiKit.toast(getContext(), message);
            }
        });
    }

    private void renderSearchResults(List<Models.PublicUser> users) {
        Context ctx = getContext();
        searchBox.removeAllViews();
        searchBox.addView(UiKit.label(ctx, "Kết quả tìm kiếm (" + users.size() + ")", 13, UiKit.ORANGE, true),
                UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 8)));
        if (users.isEmpty()) {
            searchBox.addView(UiKit.label(ctx, "Không tìm thấy tài khoản nào khớp.", 13, UiKit.TEXT_SECONDARY, false),
                    UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 12)));
            return;
        }
        for (Models.PublicUser u : users) {
            searchBox.addView(makeUserCard(ctx, u, false));
        }
    }

    private void renderBundle(ApiClient.FriendsBundle fb) {
        Context ctx = getContext();
        incomingBox.removeAllViews();
        friendsBox.removeAllViews();

        if (!fb.incoming.isEmpty()) {
            incomingBox.addView(UiKit.label(ctx, "Lời mời kết bạn đến (" + fb.incoming.size() + ")", 13, UiKit.PINK, true),
                    UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 6), 0, UiKit.dp(ctx, 8)));
            for (Models.PublicUser u : fb.incoming) {
                incomingBox.addView(makeUserCard(ctx, u, true));
            }
        }

        friendsBox.addView(UiKit.label(ctx, "Danh sách bạn bè (" + fb.friends.size() + ")", 13, UiKit.GREEN, true),
                UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 8), 0, UiKit.dp(ctx, 8)));

        if (fb.friends.isEmpty()) {
            String msg = api.authToken.isEmpty()
                    ? "Đăng nhập tài khoản để kết bạn & gọi điện giữa Android và iPhone."
                    : "Chưa có bạn bè nào. Hãy nhập @username ở trên để kết bạn ngay!";
            friendsBox.addView(UiKit.label(ctx, msg, 13, UiKit.TEXT_SECONDARY, false));
            return;
        }
        for (Models.PublicUser u : fb.friends) {
            u.relation = "friends";
            friendsBox.addView(makeUserCard(ctx, u, false));
        }
    }

    private LinearLayout makeUserCard(Context ctx, Models.PublicUser u, boolean isIncoming) {
        LinearLayout card = new LinearLayout(ctx);
        card.setOrientation(HORIZONTAL);
        card.setGravity(Gravity.CENTER_VERTICAL);
        card.setBackground(UiKit.rounded(UiKit.SURFACE, 15, ctx));
        card.setPadding(UiKit.dp(ctx, 12), UiKit.dp(ctx, 11), UiKit.dp(ctx, 12), UiKit.dp(ctx, 11));
        card.setLayoutParams(UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 9)));

        card.addView(UiKit.createAvatarView(ctx, localStore, u.avatarUrl, u.displayName, 44, u.isOnline),
                UiKit.lpMargin(UiKit.dp(ctx, 44), UiKit.dp(ctx, 44), 0, 0, UiKit.dp(ctx, 10), 0));

        LinearLayout info = new LinearLayout(ctx);
        info.setOrientation(VERTICAL);
        info.addView(UiKit.label(ctx, u.displayName, 15, UiKit.TEXT_PRIMARY, true));
        info.addView(UiKit.label(ctx, "@" + u.username + (u.isOnline ? " · Online" : ""), 12, u.isOnline ? UiKit.GREEN : UiKit.TEXT_MUTED, false));
        card.addView(info, new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));

        if (isIncoming || "incoming".equals(u.relation)) {
            card.addView(UiKit.secondaryButton(ctx, "Chấp nhận", UiKit.GREEN, Color.WHITE, v ->
                    api.respondFriendRequest(u.id, true, new ApiClient.Callback<Boolean>() {
                        @Override public void onSuccess(Boolean ok) { refreshFriends(); }
                        @Override public void onError(String message) {}
                    })));
            card.addView(UiKit.secondaryButton(ctx, "✕", UiKit.CARD, UiKit.RED, v ->
                    api.respondFriendRequest(u.id, false, new ApiClient.Callback<Boolean>() {
                        @Override public void onSuccess(Boolean ok) { refreshFriends(); }
                        @Override public void onError(String message) {}
                    })), UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 6), 0, 0, 0));
        } else if ("friends".equals(u.relation)) {
            card.addView(UiKit.secondaryButton(ctx, "💬", UiKit.CARD, UiKit.ORANGE, v ->
                    api.openDm(u.id, new ApiClient.Callback<String>() {
                        @Override public void onSuccess(String chatId) { if (actions != null) actions.onOpenDmChat(chatId); }
                        @Override public void onError(String message) {}
                    })));
            card.addView(UiKit.secondaryButton(ctx, "📞", UiKit.CARD, UiKit.GREEN, v -> {
                if (actions != null) actions.onStartCall("dm_" + u.id, u.displayName, u.id, false);
            }), UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 6), 0, 0, 0));
            card.addView(UiKit.secondaryButton(ctx, "📹", UiKit.CARD, UiKit.BLUE, v -> {
                if (actions != null) actions.onStartCall("dm_" + u.id, u.displayName, u.id, true);
            }), UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 6), 0, 0, 0));
        } else if ("outgoing".equals(u.relation)) {
            card.addView(UiKit.pillBadge(ctx, "Đã gửi", UiKit.CARD, UiKit.TEXT_SECONDARY));
        } else {
            card.addView(UiKit.secondaryButton(ctx, "+ Kết bạn", UiKit.ORANGE, Color.WHITE, v ->
                    api.sendFriendRequest(u.id, u.username, new ApiClient.Callback<String>() {
                        @Override
                        public void onSuccess(String msg) {
                            UiKit.toast(ctx, msg);
                            runSearch();
                            refreshFriends();
                        }
                        @Override public void onError(String message) {
                            UiKit.toast(ctx, message);
                        }
                    })));
        }
        return card;
    }
}
