package com.custom.superapp.android;

import android.app.AlertDialog;
import android.content.Context;
import android.content.Intent;
import android.graphics.Color;
import android.graphics.Matrix;
import android.graphics.SurfaceTexture;
import android.graphics.drawable.GradientDrawable;
import android.media.AudioAttributes;
import android.media.MediaPlayer;
import android.view.GestureDetector;
import android.view.Gravity;
import android.view.MotionEvent;
import android.view.Surface;
import android.view.TextureView;
import android.view.View;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.ProgressBar;
import android.widget.ScrollView;
import android.widget.TextView;

import java.util.HashSet;
import java.util.List;
import java.util.Set;

/**
 * Trình phát TikTok tràn viền 100% 4 cạnh chuẩn Android (TextureView center-crop + chỉ 1 MediaPlayer chống văng app)
 * kết hợp cơ chế xem 20 -> tự tải +20 -> xoá 20 cũ giữ tối đa 50 video & <= 50MB cache đĩa.
 */
public final class TikTokTabView extends FrameLayout {
    private final ApiClient api;
    private final LocalCacheStore localStore;
    private final SoundEngine sound;

    private final TextureView textureView;
    private final ImageView coverImage;
    private final ProgressBar loadingSpinner;
    private final TextView pauseIcon;
    private final TextView heartBurst;

    // Top bar
    private final LinearLayout topBar;
    private final TextView sourceCounterPill;
    private final TextView cachePill;

    // Bottom info & action rail
    private final TextView cacheStateTag;
    private final FrameLayout authorAvatarSlot;
    private final TextView authorNameTv;
    private final TextView authorHandleTv;
    private final TextView captionTv;
    private final TextView musicTv;
    private final TextView likeIconTv;
    private final TextView likeCountTv;
    private final TextView commentCountTv;
    private final TextView bookmarkIconTv;
    private final TextView shareCountTv;
    private final TextView muteLabelTv;

    private MediaPlayer mediaPlayer;
    private Surface videoSurface;
    private int currentIndex = 0;
    private String activeVideoId = "";
    private int playbackGeneration = 0;
    private boolean isTabActive = false;
    private boolean isPausedByUser = false;
    private boolean isMuted = false;
    private int videoW = 0, videoH = 0;

    private final Set<String> likedIds = new HashSet<>();
    private final Set<String> bookmarkedIds = new HashSet<>();

    public TikTokTabView(Context ctx, ApiClient api, LocalCacheStore localStore, SoundEngine sound) {
        super(ctx);
        this.api = api;
        this.localStore = localStore;
        this.sound = sound;
        setBackgroundColor(Color.BLACK);

        // 1. Khung video TextureView tràn 100% 4 cạnh
        textureView = new TextureView(ctx);
        textureView.setSurfaceTextureListener(new TextureView.SurfaceTextureListener() {
            @Override
            public void onSurfaceTextureAvailable(SurfaceTexture st, int width, int height) {
                videoSurface = new Surface(st);
                if (isTabActive) playCurrentVideo();
            }
            @Override
            public void onSurfaceTextureSizeChanged(SurfaceTexture st, int width, int height) {
                applyCenterCrop();
            }
            @Override
            public boolean onSurfaceTextureDestroyed(SurfaceTexture st) {
                releasePlayer();
                if (videoSurface != null) {
                    videoSurface.release();
                    videoSurface = null;
                }
                return true;
            }
            @Override public void onSurfaceTextureUpdated(SurfaceTexture st) {}
        });
        addView(textureView, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        // Ảnh bìa trong lúc đợi khung hình đầu tiên
        coverImage = new ImageView(ctx);
        coverImage.setScaleType(ImageView.ScaleType.CENTER_CROP);
        addView(coverImage, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        // Lớp phủ bóng nhẹ đỉnh và chân giúp chữ luôn rõ nét
        View topShade = new View(ctx);
        topShade.setBackground(new GradientDrawable(GradientDrawable.Orientation.TOP_BOTTOM, new int[]{0x88000000, 0x00000000}));
        addView(topShade, new LayoutParams(LayoutParams.MATCH_PARENT, UiKit.dp(ctx, 120), Gravity.TOP));

        View bottomShade = new View(ctx);
        bottomShade.setBackground(new GradientDrawable(GradientDrawable.Orientation.BOTTOM_TOP, new int[]{0xDD000000, 0x55000000, 0x00000000}));
        addView(bottomShade, new LayoutParams(LayoutParams.MATCH_PARENT, UiKit.dp(ctx, 270), Gravity.BOTTOM));

        // Loading + Play + Double-Tap Heart
        loadingSpinner = new ProgressBar(ctx);
        loadingSpinner.setVisibility(View.GONE);
        addView(loadingSpinner, new LayoutParams(UiKit.dp(ctx, 42), UiKit.dp(ctx, 42), Gravity.CENTER));

        pauseIcon = UiKit.label(ctx, "▶", 56, 0xDDFFFFFF, true);
        pauseIcon.setVisibility(View.GONE);
        addView(pauseIcon, new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER));

        heartBurst = UiKit.label(ctx, "❤", 92, UiKit.RED, true);
        heartBurst.setVisibility(View.GONE);
        addView(heartBurst, new LayoutParams(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, Gravity.CENTER));

        // Vùng cử chỉ vuốt dọc / chạm dừng / chạm đúp thả tim
        GestureDetector gd = new GestureDetector(ctx, new GestureDetector.SimpleOnGestureListener() {
            @Override
            public boolean onDown(MotionEvent e) {
                return true;
            }

            @Override
            public boolean onSingleTapConfirmed(MotionEvent e) {
                togglePlayPause();
                return true;
            }

            @Override
            public boolean onDoubleTap(MotionEvent e) {
                triggerDoubleTapLike();
                return true;
            }

            @Override
            public boolean onFling(MotionEvent e1, MotionEvent e2, float vx, float vy) {
                if (e1 == null || e2 == null) return false;
                float dy = e2.getY() - e1.getY();
                if (Math.abs(dy) > UiKit.dp(ctx, 48) && Math.abs(vy) > 250) {
                    if (dy < 0) goToNextVideo();
                    else goToPrevVideo();
                    return true;
                }
                return false;
            }
        });
        View gestureLayer = new View(ctx);
        gestureLayer.setOnTouchListener((v, ev) -> gd.onTouchEvent(ev));
        addView(gestureLayer, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.MATCH_PARENT));

        // 2. Thanh điều khiển trên cùng
        topBar = new LinearLayout(ctx);
        topBar.setOrientation(LinearLayout.HORIZONTAL);
        topBar.setGravity(Gravity.CENTER_VERTICAL);
        topBar.setPadding(UiKit.dp(ctx, 14), UiKit.dp(ctx, 12), UiKit.dp(ctx, 14), UiKit.dp(ctx, 8));

        sourceCounterPill = UiKit.pillBadge(ctx, "♫ TikTok VN · 0/0", 0x99000000, Color.WHITE);
        topBar.addView(sourceCounterPill);

        View topSpacer = new View(ctx);
        topBar.addView(topSpacer, new LinearLayout.LayoutParams(0, 1, 1f));

        cachePill = UiKit.pillBadge(ctx, "● 0.0 MB", 0x99000000, UiKit.GREEN);
        topBar.addView(cachePill, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, UiKit.dp(ctx, 6), 0));

        TextView searchBtn = UiKit.pillBadge(ctx, "🔍", 0x99000000, Color.WHITE);
        searchBtn.setOnClickListener(v -> showSearchAndLinkDialog());
        topBar.addView(searchBtn, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, UiKit.dp(ctx, 6), 0));

        TextView reloadBtn = UiKit.pillBadge(ctx, "↻", 0x99000000, Color.WHITE);
        reloadBtn.setOnClickListener(v -> {
            UiKit.toast(ctx, "Đang tải mới 20 video TikTok VN...");
            api.loadTikTokFeed("VN", true, () -> {
                currentIndex = 0;
                bindCurrentVideo(true);
            }, this::refreshCounters);
        });
        topBar.addView(reloadBtn);
        addView(topBar, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.TOP));

        // 3. Thông tin tác giả góc dưới trái + Cột nút bên phải
        LinearLayout bottomRow = new LinearLayout(ctx);
        bottomRow.setOrientation(LinearLayout.HORIZONTAL);
        bottomRow.setGravity(Gravity.BOTTOM);
        bottomRow.setPadding(UiKit.dp(ctx, 16), 0, UiKit.dp(ctx, 12), UiKit.dp(ctx, 18));

        LinearLayout metaCol = new LinearLayout(ctx);
        metaCol.setOrientation(LinearLayout.VERTICAL);

        cacheStateTag = UiKit.pillBadge(ctx, "TIKTOK LIVE", UiKit.PINK, Color.WHITE);
        metaCol.addView(cacheStateTag, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 8)));

        LinearLayout authorRow = new LinearLayout(ctx);
        authorRow.setOrientation(LinearLayout.HORIZONTAL);
        authorRow.setGravity(Gravity.CENTER_VERTICAL);
        authorAvatarSlot = new FrameLayout(ctx);
        authorRow.addView(authorAvatarSlot, UiKit.lpMargin(UiKit.dp(ctx, 38), UiKit.dp(ctx, 38), 0, 0, UiKit.dp(ctx, 8), 0));

        LinearLayout authorTextCol = new LinearLayout(ctx);
        authorTextCol.setOrientation(LinearLayout.VERTICAL);
        authorNameTv = UiKit.label(ctx, "Đang tải TikTok VN...", 15, Color.WHITE, true);
        authorHandleTv = UiKit.label(ctx, "@tiktok_vn", 12, 0xDDFFFFFF, false);
        authorTextCol.addView(authorNameTv);
        authorTextCol.addView(authorHandleTv);
        authorRow.addView(authorTextCol);
        metaCol.addView(authorRow, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 7)));

        captionTv = UiKit.label(ctx, "Vuốt lên để xem video tiếp theo (20 -> +20 -> xoá 20 cũ, tối đa 50)", 14, 0xF5FFFFFF, false);
        captionTv.setMaxLines(3);
        metaCol.addView(captionTv, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 6)));

        musicTv = UiKit.label(ctx, "♫ Âm thanh gốc", 12, 0xDDFFFFFF, false);
        musicTv.setSingleLine(true);
        metaCol.addView(musicTv);

        bottomRow.addView(metaCol, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));

        // Cột nút bên phải
        LinearLayout rail = new LinearLayout(ctx);
        rail.setOrientation(LinearLayout.VERTICAL);
        rail.setGravity(Gravity.CENTER_HORIZONTAL);
        rail.setPadding(UiKit.dp(ctx, 8), 0, 0, 0);

        likeIconTv = UiKit.label(ctx, "❤", 28, Color.WHITE, true);
        likeCountTv = UiKit.label(ctx, "0", 11, Color.WHITE, true);
        rail.addView(wrapRailItem(ctx, likeIconTv, likeCountTv, v -> toggleLikeCurrent()));

        TextView cmtIcon = UiKit.label(ctx, "💬", 26, Color.WHITE, true);
        commentCountTv = UiKit.label(ctx, "0", 11, Color.WHITE, true);
        rail.addView(wrapRailItem(ctx, cmtIcon, commentCountTv, v -> showCommentsDialog()));

        bookmarkIconTv = UiKit.label(ctx, "★", 28, Color.WHITE, true);
        shareCountTv = UiKit.label(ctx, "0", 11, Color.WHITE, true);
        rail.addView(wrapRailItem(ctx, bookmarkIconTv, shareCountTv, v -> toggleBookmarkCurrent()));

        TextView shareIcon = UiKit.label(ctx, "↗", 26, Color.WHITE, true);
        TextView shareLbl = UiKit.label(ctx, "Chia sẻ", 11, Color.WHITE, true);
        rail.addView(wrapRailItem(ctx, shareIcon, shareLbl, v -> shareCurrentVideo()));

        TextView muteIcon = UiKit.label(ctx, "🔊", 24, Color.WHITE, true);
        muteLabelTv = UiKit.label(ctx, "Loa", 11, Color.WHITE, true);
        rail.addView(wrapRailItem(ctx, muteIcon, muteLabelTv, v -> {
            isMuted = !isMuted;
            muteIcon.setText(isMuted ? "🔇" : "🔊");
            muteLabelTv.setText(isMuted ? "Tắt" : "Loa");
            if (mediaPlayer != null) {
                try {
                    float vol = isMuted ? 0f : 1f;
                    mediaPlayer.setVolume(vol, vol);
                } catch (Throwable ignored) {}
            }
        }));

        bottomRow.addView(rail, new LinearLayout.LayoutParams(UiKit.dp(ctx, 64), LayoutParams.WRAP_CONTENT));
        addView(bottomRow, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, Gravity.BOTTOM));
    }

    public void applyTopInset(int topPx) {
        topBar.setPadding(UiKit.dp(getContext(), 14), topPx + UiKit.dp(getContext(), 8), UiKit.dp(getContext(), 14), UiKit.dp(getContext(), 8));
    }

    private LinearLayout wrapRailItem(Context ctx, TextView icon, TextView lbl, OnClickListener click) {
        LinearLayout item = new LinearLayout(ctx);
        item.setOrientation(LinearLayout.VERTICAL);
        item.setGravity(Gravity.CENTER_HORIZONTAL);
        item.setPadding(UiKit.dp(ctx, 4), UiKit.dp(ctx, 7), UiKit.dp(ctx, 4), UiKit.dp(ctx, 7));
        icon.setGravity(Gravity.CENTER);
        lbl.setGravity(Gravity.CENTER);
        item.addView(icon);
        item.addView(lbl);
        item.setOnClickListener(click);
        return item;
    }

    public void setTabActive(boolean active) {
        this.isTabActive = active;
        if (active) {
            if (api.tiktokVideos.isEmpty()) {
                api.loadTikTokFeed("VN", false, () -> {
                    currentIndex = 0;
                    bindCurrentVideo(true);
                }, this::refreshCounters);
            } else {
                bindCurrentVideo(true);
            }
        } else {
            // Rời tab TikTok -> giải phóng triệt để MediaPlayer ngay để 0% tốn RAM nền!
            releasePlayer();
        }
    }

    private Models.TikTokVideo currentVideo() {
        if (api.tiktokVideos.isEmpty()) return null;
        if (currentIndex < 0) currentIndex = 0;
        if (currentIndex >= api.tiktokVideos.size()) currentIndex = api.tiktokVideos.size() - 1;
        return api.tiktokVideos.get(currentIndex);
    }

    private void goToNextVideo() {
        if (api.tiktokVideos.isEmpty()) return;
        if (currentIndex + 1 < api.tiktokVideos.size()) {
            currentIndex++;
            animateSwipeTransition(true);
            bindCurrentVideo(true);
        } else {
            UiKit.toast(getContext(), "Đang tải thêm video mới...");
            api.appendNextTikTokBatch("VN", true, () -> {
                refreshCounters();
                if (currentIndex + 1 < api.tiktokVideos.size()) {
                    currentIndex++;
                    animateSwipeTransition(true);
                    bindCurrentVideo(true);
                }
            });
        }
    }

    private void goToPrevVideo() {
        if (currentIndex > 0) {
            currentIndex--;
            animateSwipeTransition(false);
            bindCurrentVideo(true);
        }
    }

    private void animateSwipeTransition(boolean up) {
        textureView.setTranslationY(up ? 96f : -96f);
        textureView.animate()
                .translationY(0f)
                .setDuration(180)
                .setInterpolator(new android.view.animation.DecelerateInterpolator(1.6f))
                .start();
    }

    private void bindCurrentVideo(boolean startPlayback) {
        Models.TikTokVideo v = currentVideo();
        if (v == null) return;
        activeVideoId = v.id;
        isPausedByUser = false;
        pauseIcon.setVisibility(View.GONE);

        // Kích hoạt hàng đợi mượt v2.6.0 (tải trước kế tiếp, không dịch chỉ mục sớm, <= 50MB đĩa)
        int adjustedIdx = api.handleTikTokViewed(v.id, this::refreshCounters);
        if (adjustedIdx >= 0) currentIndex = adjustedIdx;

        refreshCounters();

        boolean cached = localStore.isVideoCached(v.id);
        cacheStateTag.setText(cached ? "LRU CACHE · 0MS" : "TIKTOK LIVE");
        cacheStateTag.setBackground(UiKit.rounded(cached ? UiKit.GREEN : UiKit.PINK, 6, getContext()));

        authorAvatarSlot.removeAllViews();
        authorAvatarSlot.addView(UiKit.createAvatarView(getContext(), localStore, v.authorAvatar, v.authorName, 38, false));
        authorNameTv.setText(v.authorName);
        authorHandleTv.setText(v.authorUsername);
        captionTv.setText(v.title);
        musicTv.setText("♫ " + v.musicTitle);

        boolean liked = likedIds.contains(v.id);
        likeIconTv.setTextColor(liked ? UiKit.RED : Color.WHITE);
        likeCountTv.setText(Models.formatCompactNumber(v.likesCount + (liked ? 1 : 0)));
        commentCountTv.setText(Models.formatCompactNumber(v.commentsCount));
        bookmarkIconTv.setTextColor(bookmarkedIds.contains(v.id) ? 0xFFFACC15 : Color.WHITE);
        shareCountTv.setText(Models.formatCompactNumber(v.sharesCount));

        coverImage.animate().cancel();
        coverImage.setAlpha(1f);
        coverImage.setVisibility(View.VISIBLE);
        coverImage.setImageDrawable(null);
        if (!v.coverUrl.isEmpty()) {
            String targetId = v.id;
            localStore.loadImage(v.coverUrl, 720, bmp -> {
                if (bmp != null && targetId.equals(activeVideoId)) {
                    coverImage.setImageBitmap(bmp);
                }
            });
        }

        if (startPlayback && isTabActive) {
            playCurrentVideo();
        }
    }

    private void refreshCounters() {
        if (!activeVideoId.isEmpty()) {
            int found = api.findVideoIndex(activeVideoId);
            if (found >= 0) currentIndex = found;
        }
        int total = api.tiktokVideos.size();
        int shown = total == 0 ? 0 : (currentIndex + 1);
        sourceCounterPill.setText("♫ " + api.tiktokSourceLabel + " · " + shown + "/" + total);
        cachePill.setText(localStore.isPrefetchPaused() ? "● Tạm dừng" : "● " + localStore.getFormattedCacheMb());
        cachePill.setTextColor(localStore.isPrefetchPaused() ? UiKit.ORANGE : UiKit.GREEN);
    }

    private void playCurrentVideo() {
        playCurrentVideoInternal(false);
    }

    private void playCurrentVideoInternal(boolean forceRemote) {
        Models.TikTokVideo v = currentVideo();
        if (v == null || videoSurface == null || !isTabActive) return;

        releasePlayer();
        final int gen = ++playbackGeneration;
        loadingSpinner.setVisibility(View.VISIBLE);
        String source = forceRemote ? v.playUrl : localStore.resolveVideoSource(v.id, v.playUrl);
        final boolean usingLocalFile = !source.startsWith("http://") && !source.startsWith("https://");

        try {
            MediaPlayer mp = new MediaPlayer();
            mediaPlayer = mp;
            mp.setAudioAttributes(new AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_MEDIA)
                    .setContentType(AudioAttributes.CONTENT_TYPE_MOVIE)
                    .build());
            mp.setSurface(videoSurface);
            mp.setLooping(true);
            float vol = isMuted ? 0f : 1f;
            mp.setVolume(vol, vol);
            if (usingLocalFile) {
                mp.setDataSource(source);
            } else {
                java.util.Map<String, String> headers = new java.util.HashMap<>();
                headers.put("User-Agent", "Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Mobile Safari/537.36");
                headers.put("Referer", "https://www.tiktok.com/");
                mp.setDataSource(getContext(), android.net.Uri.parse(source), headers);
            }
            mp.setOnVideoSizeChangedListener((p, w, h) -> {
                if (gen != playbackGeneration) return;
                videoW = w;
                videoH = h;
                applyCenterCrop();
            });
            mp.setOnPreparedListener(p -> {
                if (gen != playbackGeneration || !isTabActive) {
                    try { p.release(); } catch (Throwable ignored) {}
                    return;
                }
                loadingSpinner.setVisibility(View.GONE);
                applyCenterCrop();
                if (!isPausedByUser) p.start();
                coverImage.animate().alpha(0f).setDuration(140)
                        .withEndAction(() -> coverImage.setVisibility(View.GONE)).start();
            });
            mp.setOnErrorListener((p, what, extra) -> {
                loadingSpinner.setVisibility(View.GONE);
                if (gen == playbackGeneration && usingLocalFile && !forceRemote) {
                    localStore.evictVideoIds(java.util.Collections.singleton(v.id));
                    playCurrentVideoInternal(true);
                }
                return true;
            });
            mp.prepareAsync();
        } catch (Throwable ignored) {
            loadingSpinner.setVisibility(View.GONE);
        }
    }

    private void applyCenterCrop() {
        int vw = textureView.getWidth();
        int vh = textureView.getHeight();
        if (vw <= 0 || vh <= 0 || videoW <= 0 || videoH <= 0) return;

        float videoRatio = (float) videoW / (float) videoH;
        float viewRatio = (float) vw / (float) vh;
        float scaleX = 1f, scaleY = 1f;
        if (videoRatio > viewRatio) {
            scaleX = videoRatio / viewRatio;
        } else {
            scaleY = viewRatio / videoRatio;
        }
        Matrix m = new Matrix();
        m.setScale(scaleX, scaleY, vw / 2f, vh / 2f);
        textureView.setTransform(m);
    }

    public void releasePlayer() {
        playbackGeneration++;
        if (mediaPlayer != null) {
            try {
                mediaPlayer.stop();
            } catch (Throwable ignored) {}
            try {
                mediaPlayer.reset();
                mediaPlayer.release();
            } catch (Throwable ignored) {}
            mediaPlayer = null;
        }
    }

    private void togglePlayPause() {
        if (mediaPlayer == null) return;
        try {
            isPausedByUser = !isPausedByUser;
            if (isPausedByUser) {
                mediaPlayer.pause();
                pauseIcon.setScaleX(0.7f);
                pauseIcon.setScaleY(0.7f);
                pauseIcon.setAlpha(0f);
                pauseIcon.setVisibility(View.VISIBLE);
                pauseIcon.animate().scaleX(1f).scaleY(1f).alpha(1f).setDuration(150).start();
            } else {
                mediaPlayer.start();
                pauseIcon.setVisibility(View.GONE);
            }
        } catch (Throwable ignored) {}
    }

    private void toggleLikeCurrent() {
        Models.TikTokVideo v = currentVideo();
        if (v == null) return;
        if (likedIds.contains(v.id)) likedIds.remove(v.id);
        else {
            likedIds.add(v.id);
            sound.playMessageSent();
        }
        boolean liked = likedIds.contains(v.id);
        likeIconTv.setTextColor(liked ? UiKit.RED : Color.WHITE);
        likeIconTv.setScaleX(0.75f);
        likeIconTv.setScaleY(0.75f);
        likeIconTv.animate().scaleX(1f).scaleY(1f).setDuration(220)
                .setInterpolator(new android.view.animation.OvershootInterpolator(2.2f)).start();
        likeCountTv.setText(Models.formatCompactNumber(v.likesCount + (liked ? 1 : 0)));
    }

    private void triggerDoubleTapLike() {
        Models.TikTokVideo v = currentVideo();
        if (v == null) return;
        likedIds.add(v.id);
        sound.playMessageSent();
        likeIconTv.setTextColor(UiKit.RED);
        likeCountTv.setText(Models.formatCompactNumber(v.likesCount + 1));

        heartBurst.setVisibility(View.VISIBLE);
        heartBurst.setScaleX(0.35f);
        heartBurst.setScaleY(0.35f);
        heartBurst.setAlpha(1f);
        heartBurst.animate().scaleX(1.2f).scaleY(1.2f).alpha(0f).setDuration(520)
                .setInterpolator(new android.view.animation.OvershootInterpolator(1.8f))
                .withEndAction(() -> heartBurst.setVisibility(View.GONE)).start();
    }

    private void toggleBookmarkCurrent() {
        Models.TikTokVideo v = currentVideo();
        if (v == null) return;
        if (bookmarkedIds.contains(v.id)) bookmarkedIds.remove(v.id);
        else bookmarkedIds.add(v.id);
        bookmarkIconTv.setTextColor(bookmarkedIds.contains(v.id) ? 0xFFFACC15 : Color.WHITE);
    }

    private void shareCurrentVideo() {
        Models.TikTokVideo v = currentVideo();
        if (v == null) return;
        Intent i = new Intent(Intent.ACTION_SEND);
        i.setType("text/plain");
        i.putExtra(Intent.EXTRA_TEXT, v.title + " — " + v.authorUsername + "\n" + v.playUrl);
        getContext().startActivity(Intent.createChooser(i, "Chia sẻ video TikTok"));
    }

    private void showCommentsDialog() {
        Models.TikTokVideo v = currentVideo();
        if (v == null) return;
        Context ctx = getContext();

        LinearLayout box = new LinearLayout(ctx);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setBackgroundColor(UiKit.SURFACE);
        box.setPadding(UiKit.dp(ctx, 14), UiKit.dp(ctx, 14), UiKit.dp(ctx, 14), UiKit.dp(ctx, 14));

        ScrollView scroll = new ScrollView(ctx);
        LinearLayout list = new LinearLayout(ctx);
        list.setOrientation(LinearLayout.VERTICAL);
        scroll.addView(list);
        list.addView(UiKit.label(ctx, "Đang tải bình luận TikTok...", 13, UiKit.TEXT_SECONDARY, false));
        box.addView(scroll, new LinearLayout.LayoutParams(LayoutParams.MATCH_PARENT, UiKit.dp(ctx, 320)));

        LinearLayout inputRow = new LinearLayout(ctx);
        inputRow.setOrientation(LinearLayout.HORIZONTAL);
        inputRow.setGravity(Gravity.CENTER_VERTICAL);
        EditText et = UiKit.inputField(ctx, "Viết bình luận mới...", false);
        inputRow.addView(et, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        TextView sendBtn = UiKit.secondaryButton(ctx, "Gửi", UiKit.ORANGE, Color.WHITE, btn -> {
            String txt = et.getText().toString().trim();
            if (txt.isEmpty()) return;
            et.setText("");
            api.postTikTokComment(v.id, txt, new ApiClient.Callback<Models.TikTokComment>() {
                @Override
                public void onSuccess(Models.TikTokComment cm) {
                    if (cm != null) {
                        sound.playMessageSent();
                        list.addView(makeCommentRow(ctx, cm), 0);
                    }
                }
                @Override public void onError(String message) {}
            });
        });
        inputRow.addView(sendBtn, UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, UiKit.dp(ctx, 8), 0, 0, 0));
        box.addView(inputRow, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 10), 0, 0));

        api.fetchTikTokComments(v.id, new ApiClient.Callback<List<Models.TikTokComment>>() {
            @Override
            public void onSuccess(List<Models.TikTokComment> comments) {
                list.removeAllViews();
                if (comments.isEmpty()) {
                    list.addView(UiKit.label(ctx, "Chưa có bình luận nào — hãy là người đầu tiên!", 13, UiKit.TEXT_SECONDARY, false));
                } else {
                    for (Models.TikTokComment cm : comments) list.addView(makeCommentRow(ctx, cm));
                }
            }
            @Override public void onError(String message) {}
        });

        new AlertDialog.Builder(ctx)
                .setTitle("Bình luận (" + Models.formatCompactNumber(v.commentsCount) + ")")
                .setView(box)
                .setNegativeButton("Đóng", null)
                .show();
    }

    private LinearLayout makeCommentRow(Context ctx, Models.TikTokComment c) {
        LinearLayout row = new LinearLayout(ctx);
        row.setOrientation(LinearLayout.HORIZONTAL);
        row.setPadding(0, UiKit.dp(ctx, 8), 0, UiKit.dp(ctx, 8));
        row.addView(UiKit.createAvatarView(ctx, localStore, c.authorAvatar, c.authorName, 32, false),
                UiKit.lpMargin(UiKit.dp(ctx, 32), UiKit.dp(ctx, 32), 0, 0, UiKit.dp(ctx, 10), 0));

        LinearLayout col = new LinearLayout(ctx);
        col.setOrientation(LinearLayout.VERTICAL);
        String badge = "superapp".equals(c.source) ? " · SuperApp" : "";
        col.addView(UiKit.label(ctx, c.authorName + badge + " · " + Models.formatRelativeTime(c.timestamp), 12, UiKit.ORANGE, true));
        col.addView(UiKit.label(ctx, c.content, 14, UiKit.TEXT_PRIMARY, false));
        row.addView(col, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));
        return row;
    }

    private void showSearchAndLinkDialog() {
        Context ctx = getContext();
        LinearLayout box = new LinearLayout(ctx);
        box.setOrientation(LinearLayout.VERTICAL);
        box.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 14), UiKit.dp(ctx, 16), UiKit.dp(ctx, 10));

        EditText searchEt = UiKit.inputField(ctx, "Tìm theo từ khoá / #hashtag (vd: remix, gaming)...", false);
        box.addView(searchEt, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 10)));

        EditText linkEt = UiKit.inputField(ctx, "Hoặc dán link TikTok phát không logo...", false);
        box.addView(linkEt, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        new AlertDialog.Builder(ctx)
                .setTitle("Tìm kiếm & Dán Link TikTok")
                .setView(box)
                .setPositiveButton("Thực hiện", (d, w) -> {
                    String link = linkEt.getText().toString().trim();
                    String query = searchEt.getText().toString().trim();
                    if (!link.isEmpty()) {
                        UiKit.toast(ctx, "Đang giải mã link TikTok HD...");
                        api.resolveTikTokUrl(link, new ApiClient.Callback<Models.TikTokVideo>() {
                            @Override
                            public void onSuccess(Models.TikTokVideo vid) {
                                currentIndex = 0;
                                bindCurrentVideo(true);
                            }
                            @Override
                            public void onError(String message) {
                                UiKit.toast(ctx, message);
                            }
                        });
                    } else if (!query.isEmpty()) {
                        api.searchTikTok(query, () -> {
                            currentIndex = 0;
                            bindCurrentVideo(true);
                        });
                    }
                })
                .setNeutralButton("Đề xuất VN", (d, w) -> api.loadTikTokFeed("VN", true, () -> {
                    currentIndex = 0;
                    bindCurrentVideo(true);
                }, this::refreshCounters))
                .setNegativeButton("Huỷ", null)
                .show();
    }
}
