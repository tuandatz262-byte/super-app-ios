package com.custom.superapp.android;

import android.app.AlertDialog;
import android.content.Context;
import android.graphics.Color;
import android.view.Gravity;
import android.view.View;
import android.widget.EditText;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

import org.json.JSONObject;

import java.util.List;

/**
 * Tab Bảng tin Mạng xã hội (đăng bài kèm ảnh, thả tim, bình luận đồng bộ tức thì giữa Android và iPhone).
 */
public final class FeedTabView extends LinearLayout {
    private final ApiClient api;
    private final LocalCacheStore localStore;
    private final SoundEngine sound;
    private final ChatTabView.HostActions host;

    private final EditText composerEt;
    private final TextView photoBadge;
    private final LinearLayout feedContainer;
    private String pendingPhotoBase64 = null;

    public FeedTabView(Context ctx, ApiClient api, LocalCacheStore localStore, SoundEngine sound, ChatTabView.HostActions host) {
        super(ctx);
        this.api = api;
        this.localStore = localStore;
        this.sound = sound;
        this.host = host;
        setOrientation(VERTICAL);
        setBackgroundColor(UiKit.BG_DARK);

        // Header
        LinearLayout header = new LinearLayout(ctx);
        header.setOrientation(HORIZONTAL);
        header.setGravity(Gravity.CENTER_VERTICAL);
        header.setBackgroundColor(UiKit.SURFACE);
        header.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 14), UiKit.dp(ctx, 14), UiKit.dp(ctx, 12));
        header.addView(UiKit.label(ctx, "Bảng tin SuperApp", 22, UiKit.TEXT_PRIMARY, true),
                new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        header.addView(UiKit.secondaryButton(ctx, "↻", UiKit.CARD, UiKit.TEXT_PRIMARY, v -> refreshFeed()));
        addView(header);

        ScrollView scroll = new ScrollView(ctx);
        LinearLayout body = new LinearLayout(ctx);
        body.setOrientation(VERTICAL);
        body.setPadding(UiKit.dp(ctx, 12), UiKit.dp(ctx, 12), UiKit.dp(ctx, 12), UiKit.dp(ctx, 24));
        scroll.addView(body, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
        addView(scroll, new LayoutParams(LayoutParams.MATCH_PARENT, 0, 1f));

        // Composer card
        LinearLayout composer = new LinearLayout(ctx);
        composer.setOrientation(VERTICAL);
        composer.setBackground(UiKit.roundedStroke(UiKit.SURFACE, UiKit.STROKE, 16, ctx));
        composer.setPadding(UiKit.dp(ctx, 12), UiKit.dp(ctx, 12), UiKit.dp(ctx, 12), UiKit.dp(ctx, 12));

        composerEt = UiKit.inputField(ctx, "Bạn đang nghĩ gì? Chia sẻ lên Android & iPhone...", false);
        composerEt.setMinLines(2);
        composer.addView(composerEt, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 8)));

        photoBadge = UiKit.pillBadge(ctx, "🖼 Đã đính kèm 1 ảnh (bấm để bỏ)", UiKit.CARD_LIGHT, UiKit.ORANGE);
        photoBadge.setVisibility(View.GONE);
        photoBadge.setOnClickListener(v -> {
            pendingPhotoBase64 = null;
            photoBadge.setVisibility(View.GONE);
        });
        composer.addView(photoBadge, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 8)));

        LinearLayout actionRow = new LinearLayout(ctx);
        actionRow.setOrientation(HORIZONTAL);
        TextView addImg = UiKit.secondaryButton(ctx, "🖼 Thêm ảnh", UiKit.CARD, UiKit.TEXT_PRIMARY, v -> host.pickImage(uri -> {
            String b64 = UiKit.encodeUriToBase64Jpeg(ctx, uri, 1200, 80);
            if (b64 != null) {
                pendingPhotoBase64 = b64;
                photoBadge.setVisibility(View.VISIBLE);
            }
        }));
        actionRow.addView(addImg);
        actionRow.addView(new View(ctx), new LayoutParams(0, 1, 1f));
        TextView postBtn = UiKit.secondaryButton(ctx, "Đăng bài", UiKit.ORANGE, Color.WHITE, v -> submitPost());
        actionRow.addView(postBtn);
        composer.addView(actionRow);
        body.addView(composer, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 14)));

        feedContainer = new LinearLayout(ctx);
        feedContainer.setOrientation(VERTICAL);
        body.addView(feedContainer, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
    }

    public void refreshFeed() {
        api.fetchFeed(new ApiClient.Callback<List<Models.FeedPost>>() {
            @Override
            public void onSuccess(List<Models.FeedPost> posts) {
                renderPosts(posts);
            }
            @Override
            public void onError(String message) {
                renderPosts(null);
            }
        });
    }

    private void submitPost() {
        Context ctx = getContext();
        if (api.authToken.isEmpty()) {
            UiKit.toast(ctx, "Đăng nhập tài khoản để đăng bài lên mạng xã hội chung!");
            return;
        }
        String txt = composerEt.getText().toString().trim();
        if (txt.isEmpty() && pendingPhotoBase64 == null) return;
        String img = pendingPhotoBase64;
        composerEt.setText("");
        pendingPhotoBase64 = null;
        photoBadge.setVisibility(View.GONE);

        api.createPost(txt, img, new ApiClient.Callback<Boolean>() {
            @Override
            public void onSuccess(Boolean ok) {
                sound.playMessageSent();
                refreshFeed();
            }
            @Override
            public void onError(String message) {
                UiKit.toast(ctx, message);
            }
        });
    }

    private void renderPosts(List<Models.FeedPost> posts) {
        Context ctx = getContext();
        feedContainer.removeAllViews();
        if (posts == null || posts.isEmpty()) {
            TextView empty = UiKit.label(ctx,
                    api.authToken.isEmpty()
                            ? "Đăng nhập tài khoản để xem và đăng bài trên Bảng tin chung giữa Android & iPhone."
                            : "Chưa có bài viết nào. Hãy là người đầu tiên đăng khoảnh khắc!",
                    14, UiKit.TEXT_SECONDARY, false);
            empty.setGravity(Gravity.CENTER);
            empty.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 30), UiKit.dp(ctx, 16), UiKit.dp(ctx, 20));
            feedContainer.addView(empty);
            return;
        }

        for (Models.FeedPost p : posts) {
            LinearLayout card = new LinearLayout(ctx);
            card.setOrientation(VERTICAL);
            card.setBackground(UiKit.rounded(UiKit.SURFACE, 16, ctx));
            card.setPadding(UiKit.dp(ctx, 14), UiKit.dp(ctx, 14), UiKit.dp(ctx, 14), UiKit.dp(ctx, 12));

            LinearLayout head = new LinearLayout(ctx);
            head.setOrientation(HORIZONTAL);
            head.setGravity(Gravity.CENTER_VERTICAL);
            head.addView(UiKit.createAvatarView(ctx, localStore, p.authorAvatar, p.authorName, 40, false),
                    UiKit.lpMargin(UiKit.dp(ctx, 40), UiKit.dp(ctx, 40), 0, 0, UiKit.dp(ctx, 10), 0));

            LinearLayout authorCol = new LinearLayout(ctx);
            authorCol.setOrientation(VERTICAL);
            authorCol.addView(UiKit.label(ctx, p.authorName, 15, UiKit.TEXT_PRIMARY, true));
            authorCol.addView(UiKit.label(ctx, "@" + p.authorUsername + " · " + Models.formatRelativeTime(p.timestamp), 11, UiKit.TEXT_MUTED, false));
            head.addView(authorCol);
            card.addView(head, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 10)));

            if (!p.content.isEmpty()) {
                card.addView(UiKit.label(ctx, p.content, 15, UiKit.TEXT_PRIMARY, false),
                        UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 10)));
            }

            if (!p.imageUrl.isEmpty()) {
                ImageView iv = new ImageView(ctx);
                iv.setScaleType(ImageView.ScaleType.CENTER_CROP);
                iv.setBackgroundColor(UiKit.CARD);
                card.addView(iv, UiKit.lpMargin(LayoutParams.MATCH_PARENT, UiKit.dp(ctx, 220), 0, 0, 0, UiKit.dp(ctx, 10)));
                localStore.loadImage(p.imageUrl, 960, bmp -> {
                    if (bmp != null) iv.setImageBitmap(bmp);
                });
            }

            LinearLayout foot = new LinearLayout(ctx);
            foot.setOrientation(HORIZONTAL);
            TextView likeBtn = UiKit.secondaryButton(ctx,
                    (p.isLiked ? "❤️ " : "🤍 ") + p.likesCount + " Thích",
                    UiKit.CARD, p.isLiked ? UiKit.RED : UiKit.TEXT_PRIMARY, v -> api.togglePostLike(p.id, new ApiClient.Callback<JSONObject>() {
                        @Override
                        public void onSuccess(JSONObject data) {
                            p.isLiked = data.optBoolean("is_liked", !p.isLiked);
                            p.likesCount = data.optInt("likes_count", p.likesCount);
                            refreshFeed();
                        }
                        @Override public void onError(String message) {}
                    }));
            foot.addView(likeBtn, new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));

            TextView cmtBtn = UiKit.secondaryButton(ctx, "💬 " + p.commentsCount + " Bình luận",
                    UiKit.CARD, UiKit.TEXT_PRIMARY, v -> showPostCommentsDialog(p));
            LinearLayout.LayoutParams clp = new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f);
            clp.setMargins(UiKit.dp(ctx, 8), 0, 0, 0);
            foot.addView(cmtBtn, clp);

            card.addView(foot);
            feedContainer.addView(card, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 12)));
        }
    }

    private void showPostCommentsDialog(Models.FeedPost p) {
        Context ctx = getContext();
        LinearLayout box = new LinearLayout(ctx);
        box.setOrientation(VERTICAL);
        box.setPadding(UiKit.dp(ctx, 14), UiKit.dp(ctx, 12), UiKit.dp(ctx, 14), UiKit.dp(ctx, 12));

        ScrollView scroll = new ScrollView(ctx);
        LinearLayout list = new LinearLayout(ctx);
        list.setOrientation(VERTICAL);
        scroll.addView(list);
        list.addView(UiKit.label(ctx, "Đang tải bình luận...", 13, UiKit.TEXT_SECONDARY, false));
        box.addView(scroll, new LayoutParams(LayoutParams.MATCH_PARENT, UiKit.dp(ctx, 260)));

        LinearLayout row = new LinearLayout(ctx);
        row.setOrientation(HORIZONTAL);
        EditText et = UiKit.inputField(ctx, "Viết bình luận...", false);
        row.addView(et, new LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        row.addView(UiKit.secondaryButton(ctx, "Gửi", UiKit.ORANGE, Color.WHITE, v -> {
            String txt = et.getText().toString().trim();
            if (txt.isEmpty()) return;
            et.setText("");
            api.addPostComment(p.id, txt, new ApiClient.Callback<Boolean>() {
                @Override
                public void onSuccess(Boolean ok) {
                    refreshFeed();
                    api.fetchPostComments(p.id, new ApiClient.Callback<List<Models.PostComment>>() {
                        @Override public void onSuccess(List<Models.PostComment> cs) { fillComments(ctx, list, cs); }
                        @Override public void onError(String message) {}
                    });
                }
                @Override public void onError(String message) {}
            });
        }), UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 8), 0, 0, 0));
        box.addView(row, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 10), 0, 0));

        api.fetchPostComments(p.id, new ApiClient.Callback<List<Models.PostComment>>() {
            @Override public void onSuccess(List<Models.PostComment> cs) { fillComments(ctx, list, cs); }
            @Override public void onError(String message) {}
        });

        new AlertDialog.Builder(ctx)
                .setTitle("Bình luận bài viết")
                .setView(box)
                .setNegativeButton("Đóng", null)
                .show();
    }

    private void fillComments(Context ctx, LinearLayout list, List<Models.PostComment> cs) {
        list.removeAllViews();
        if (cs.isEmpty()) {
            list.addView(UiKit.label(ctx, "Chưa có bình luận nào.", 13, UiKit.TEXT_SECONDARY, false));
            return;
        }
        for (Models.PostComment c : cs) {
            LinearLayout item = new LinearLayout(ctx);
            item.setOrientation(VERTICAL);
            item.setPadding(0, UiKit.dp(ctx, 6), 0, UiKit.dp(ctx, 6));
            item.addView(UiKit.label(ctx, c.authorName + " · " + Models.formatRelativeTime(c.timestamp), 12, UiKit.ORANGE, true));
            item.addView(UiKit.label(ctx, c.content, 14, UiKit.TEXT_PRIMARY, false));
            list.addView(item);
        }
    }
}
