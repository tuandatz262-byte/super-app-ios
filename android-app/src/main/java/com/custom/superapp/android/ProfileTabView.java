package com.custom.superapp.android;

import android.app.AlertDialog;
import android.content.Context;
import android.graphics.Color;
import android.view.Gravity;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/**
 * Tab Cá nhân & Lõi Rust Core v2.3.0 (Đổi Avatar/Ảnh bìa, Test cuộc gọi, Test mã hoá E2E Rust, Dọn Cache 50MB · Ẩn hoàn toàn API Endpoint).
 */
public final class ProfileTabView extends ScrollView {
    public interface ProfileActions {
        void pickImage(ChatTabView.ImageCallback cb);
        void requestPermissions();
        void requestBatteryWhitelist();
        void simulateIncomingCall();
        void onLogout();
    }

    private final ApiClient api;
    private final LocalCacheStore localStore;
    private final ProfileActions actions;

    private final ImageView coverImg;
    private final FrameLayout avatarSlot;
    private final TextView nameTv;
    private final TextView handleTv;
    private final TextView phoneTv;
    private final TextView bioTv;
    private final TextView statsTv;
    private final TextView engineTv;
    private final TextView cacheInfoTv;
    private final TextView healthTv;

    public ProfileTabView(Context ctx, ApiClient api, LocalCacheStore localStore, ProfileActions actions) {
        super(ctx);
        this.api = api;
        this.localStore = localStore;
        this.actions = actions;
        setBackgroundColor(UiKit.BG_DARK);
        setFillViewport(true);

        LinearLayout root = new LinearLayout(ctx);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(UiKit.dp(ctx, 14), UiKit.dp(ctx, 14), UiKit.dp(ctx, 14), UiKit.dp(ctx, 28));
        addView(root, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        // Cover + Avatar Header Card
        LinearLayout profileCard = new LinearLayout(ctx);
        profileCard.setOrientation(LinearLayout.VERTICAL);
        profileCard.setClipChildren(false);
        profileCard.setClipToPadding(false);
        profileCard.setBackground(UiKit.rounded(UiKit.SURFACE, 18, ctx));

        FrameLayout coverBox = new FrameLayout(ctx);
        coverImg = new ImageView(ctx);
        coverImg.setScaleType(ImageView.ScaleType.CENTER_CROP);
        coverImg.setBackground(UiKit.gradientButton(0xFF1F2937, 0xFF3B1D2E, 14, ctx));
        coverBox.addView(coverImg, new FrameLayout.LayoutParams(LayoutParams.MATCH_PARENT, UiKit.dp(ctx, 130)));

        TextView editCoverBtn = UiKit.pillBadge(ctx, "📷 Đổi ảnh bìa", 0x99000000, Color.WHITE);
        editCoverBtn.setOnClickListener(v -> uploadCover());
        FrameLayout.LayoutParams ecLp = new FrameLayout.LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.TOP | Gravity.END);
        ecLp.setMargins(0, UiKit.dp(ctx, 10), UiKit.dp(ctx, 10), 0);
        coverBox.addView(editCoverBtn, ecLp);
        profileCard.addView(coverBox);

        LinearLayout infoPad = new LinearLayout(ctx);
        infoPad.setOrientation(LinearLayout.VERTICAL);
        infoPad.setClipChildren(false);
        infoPad.setClipToPadding(false);
        infoPad.setGravity(Gravity.CENTER_HORIZONTAL);
        infoPad.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 12), UiKit.dp(ctx, 16), UiKit.dp(ctx, 16));

        avatarSlot = new FrameLayout(ctx);
        avatarSlot.setOnClickListener(v -> uploadAvatar());
        infoPad.addView(avatarSlot, UiKit.lpMargin(UiKit.dp(ctx, 76), UiKit.dp(ctx, 76), 0, -UiKit.dp(ctx, 44), 0, UiKit.dp(ctx, 8)));

        nameTv = UiKit.label(ctx, "Người dùng", 20, UiKit.TEXT_PRIMARY, true);
        handleTv = UiKit.label(ctx, "@username", 13, UiKit.ORANGE, true);
        phoneTv = UiKit.label(ctx, "", 12, UiKit.GREEN, true);
        bioTv = UiKit.label(ctx, "", 13, UiKit.TEXT_SECONDARY, false);
        bioTv.setGravity(Gravity.CENTER);
        statsTv = UiKit.label(ctx, "0 Bạn bè · 0 Nhóm · 0 Bài viết", 12, UiKit.TEXT_MUTED, true);

        infoPad.addView(nameTv);
        infoPad.addView(handleTv, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 2), 0, UiKit.dp(ctx, 3)));
        infoPad.addView(phoneTv, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 5)));
        infoPad.addView(bioTv, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 8)));
        infoPad.addView(statsTv, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 12)));

        LinearLayout profBtns = new LinearLayout(ctx);
        profBtns.setOrientation(LinearLayout.HORIZONTAL);
        profBtns.addView(UiKit.secondaryButton(ctx, "✏ Sửa hồ sơ", UiKit.CARD, Color.WHITE, v -> showEditProfileDialog()),
                new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        LinearLayout.LayoutParams avBtnLp = new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f);
        avBtnLp.setMargins(UiKit.dp(ctx, 8), 0, 0, 0);
        profBtns.addView(UiKit.secondaryButton(ctx, "🖼 Đổi Avatar", UiKit.ORANGE, Color.WHITE, v -> uploadAvatar()), avBtnLp);
        infoPad.addView(profBtns, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        profileCard.addView(infoPad);
        root.addView(profileCard, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 14)));

        // Rust Core v2.9.0 & System Diagnostics Card
        LinearLayout sysCard = new LinearLayout(ctx);
        sysCard.setOrientation(LinearLayout.VERTICAL);
        sysCard.setBackground(UiKit.rounded(UiKit.SURFACE, 18, ctx));
        sysCard.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 14), UiKit.dp(ctx, 16), UiKit.dp(ctx, 16));

        sysCard.addView(UiKit.label(ctx, "⚡ Lõi Rust Core v2.9.0 · Thoại +22dB HD & Nhận cuộc gọi 24/7", 15, UiKit.TEXT_PRIMARY, true),
                UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 8)));

        engineTv = UiKit.label(ctx, "Động cơ: " + RustCoreBridge.getEngineVersion(), 12, UiKit.ORANGE, true);
        sysCard.addView(engineTv, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 5)));

        healthTv = UiKit.label(ctx, "● SuperApp Cloud · Đang kết nối...", 12, UiKit.GREEN, false);
        sysCard.addView(healthTv, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 5)));

        cacheInfoTv = UiKit.label(ctx, "Bộ nhớ đệm Video LRU: 0.0 MB / 50 MB (0 tệp)", 12, UiKit.TEXT_SECONDARY, false);
        sysCard.addView(cacheInfoTv, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 12)));

        sysCard.addView(UiKit.secondaryButton(ctx, "🔋 Bật nhận cuộc gọi 24/7 khi tắt app (Bỏ giới hạn pin)", UiKit.CARD, UiKit.ORANGE, v -> actions.requestBatteryWhitelist()),
                UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 8)));

        sysCard.addView(UiKit.secondaryButton(ctx, "🔔 Kiểm thử cuộc gọi đến (Chuông + Rung)", UiKit.CARD, UiKit.GREEN, v -> actions.simulateIncomingCall()),
                UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 8)));

        sysCard.addView(UiKit.secondaryButton(ctx, "🔒 Kiểm thử két mã hoá Rust E2E (FNV-1a)", UiKit.CARD, UiKit.GREEN, v -> {
            String sample = "SuperApp-VN-E2E-OK";
            String sealed = RustCoreBridge.encryptLocalNote(sample, "android_key");
            String opened = RustCoreBridge.decryptLocalNote(sealed, "android_key");
            UiKit.toast(ctx, sample.equals(opened)
                    ? "✓ Két mã hoá Rust E2E chuẩn (" + sealed.substring(0, Math.min(14, sealed.length())) + "...)"
                    : "Lỗi kiểm thử mã hoá");
        }), UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 8)));

        sysCard.addView(UiKit.secondaryButton(ctx, "🧹 Dọn sạch bộ nhớ đệm Video 50MB", UiKit.CARD, UiKit.ORANGE, v -> {
            long freed = localStore.enforceDiskLimitMb(0);
            UiKit.toast(ctx, "Đã giải phóng " + String.format("%.1f MB", freed / (1024.0 * 1024.0)) + " bộ nhớ đệm!");
            refreshProfile();
        }), UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 8)));

        sysCard.addView(UiKit.secondaryButton(ctx, "🛡 Cấp quyền Camera / Micro / Ảnh / Thông báo", UiKit.CARD, UiKit.BLUE, v -> actions.requestPermissions()),
                UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 8)));

        sysCard.addView(UiKit.secondaryButton(ctx, "🚪 Đăng xuất tài khoản", 0x33EF4444, UiKit.RED, v -> actions.onLogout()),
                UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        root.addView(sysCard);
    }

    public void refreshProfile() {
        api.refreshMe(new ApiClient.Callback<Models.UserProfile>() {
            @Override public void onSuccess(Models.UserProfile data) { bindUser(); }
            @Override public void onError(String message) { bindUser(); }
        });
        api.checkHealth(new ApiClient.Callback<String>() {
            @Override public void onSuccess(String data) { healthTv.setText("● " + data); }
            @Override public void onError(String message) { healthTv.setText("● Đang ngoại tuyến · Chế độ Local-First"); }
        });
        bindUser();
    }

    private void bindUser() {
        Context ctx = getContext();
        Models.UserProfile u = api.currentUser;
        if (u != null) {
            nameTv.setText(u.displayName);
            handleTv.setText("@" + u.username);
            phoneTv.setText(u.phone.isEmpty() ? "" : ("📱 " + u.phone));
            bioTv.setText(u.bio.isEmpty() ? "Thành viên SuperApp VN (Android & iOS)" : u.bio);
            statsTv.setText(u.friendsCount + " Bạn bè · " + u.groupsCount + " Nhóm · " + u.postsCount + " Bài viết");

            avatarSlot.removeAllViews();
            avatarSlot.addView(UiKit.createAvatarView(ctx, localStore, u.avatarUrl, u.displayName, 76, true));

            if (!u.coverUrl.isEmpty()) {
                localStore.loadImage(u.coverUrl, 1080, bmp -> {
                    if (bmp != null) coverImg.setImageBitmap(bmp);
                });
            }
        }
        engineTv.setText("Động cơ: " + RustCoreBridge.getEngineVersion());
        cacheInfoTv.setText("Bộ nhớ đệm Video LRU: " + localStore.getFormattedCacheMb()
                + " / 50 MB (" + localStore.getCacheFileCount() + " tệp · Hàng đợi 20/+20/50)");
    }

    private void uploadAvatar() {
        Context ctx = getContext();
        if (api.authToken.isEmpty()) {
            UiKit.toast(ctx, "Đăng nhập tài khoản để đổi ảnh đại diện đồng bộ!");
            return;
        }
        actions.pickImage(uri -> {
            String b64 = UiKit.encodeUriToBase64Jpeg(ctx, uri, 640, 80);
            if (b64 == null) return;
            UiKit.toast(ctx, "Đang tải ảnh đại diện...");
            api.uploadAvatarBase64(b64, new ApiClient.Callback<Models.UserProfile>() {
                @Override
                public void onSuccess(Models.UserProfile data) {
                    UiKit.toast(ctx, "Đã cập nhật Avatar mới!");
                    bindUser();
                }
                @Override public void onError(String message) { UiKit.toast(ctx, message); }
            });
        });
    }

    private void uploadCover() {
        Context ctx = getContext();
        if (api.authToken.isEmpty()) {
            UiKit.toast(ctx, "Đăng nhập tài khoản để đổi ảnh bìa!");
            return;
        }
        actions.pickImage(uri -> {
            String b64 = UiKit.encodeUriToBase64Jpeg(ctx, uri, 1200, 78);
            if (b64 == null) return;
            UiKit.toast(ctx, "Đang tải ảnh bìa...");
            api.uploadCoverBase64(b64, new ApiClient.Callback<Models.UserProfile>() {
                @Override
                public void onSuccess(Models.UserProfile data) {
                    UiKit.toast(ctx, "Đã cập nhật ảnh bìa mới!");
                    bindUser();
                }
                @Override public void onError(String message) { UiKit.toast(ctx, message); }
            });
        });
    }

    private void showEditProfileDialog() {
        Context ctx = getContext();
        Models.UserProfile u = api.currentUser;
        if (u == null) return;

        LinearLayout box = new LinearLayout(ctx);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 12), UiKit.dp(ctx, 16), UiKit.dp(ctx, 8));

        EditText dnEt = UiKit.inputField(ctx, "Tên hiển thị", false);
        dnEt.setText(u.displayName);
        EditText unEt = UiKit.inputField(ctx, "Username", false);
        unEt.setText(u.username);
        EditText bioEt = UiKit.inputField(ctx, "Tiểu sử ngắn", false);
        bioEt.setText(u.bio);

        box.addView(dnEt, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 10)));
        box.addView(unEt, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 10)));
        box.addView(bioEt);

        new AlertDialog.Builder(ctx)
                .setTitle("Chỉnh sửa hồ sơ cá nhân")
                .setView(box)
                .setPositiveButton("Lưu", (d, w) -> api.updateProfile(
                        dnEt.getText().toString().trim(),
                        unEt.getText().toString().trim(),
                        bioEt.getText().toString().trim(),
                        u.statusText,
                        new ApiClient.Callback<Models.UserProfile>() {
                            @Override
                            public void onSuccess(Models.UserProfile data) {
                                UiKit.toast(ctx, "Đã lưu hồ sơ!");
                                bindUser();
                            }
                            @Override public void onError(String message) { UiKit.toast(ctx, message); }
                        }))
                .setNegativeButton("Huỷ", null)
                .show();
    }
}
