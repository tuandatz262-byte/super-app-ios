package com.custom.superapp.android;

import android.content.Context;
import android.graphics.Bitmap;
import android.graphics.BitmapFactory;
import android.graphics.Canvas;
import android.graphics.Color;
import android.graphics.Paint;
import android.graphics.PorterDuff;
import android.graphics.PorterDuffXfermode;
import android.graphics.Rect;
import android.graphics.Typeface;
import android.graphics.drawable.GradientDrawable;
import android.net.Uri;
import android.text.InputType;
import android.util.Base64;
import android.util.TypedValue;
import android.view.Gravity;
import android.view.View;
import android.view.ViewGroup;
import android.widget.EditText;
import android.widget.FrameLayout;
import android.widget.ImageView;
import android.widget.LinearLayout;
import android.widget.TextView;
import android.widget.Toast;

import java.io.ByteArrayOutputStream;
import java.io.InputStream;

/**
 * Hệ thống giao diện Obsidian Dark + Orange/Pink đồng bộ thẩm mỹ với SuperApp iPhone.
 */
public final class UiKit {
    private UiKit() {}

    public static final int BG_DARK = 0xFF0B0D13;
    public static final int SURFACE = 0xFF131722;
    public static final int CARD = 0xFF1A2030;
    public static final int CARD_LIGHT = 0xFF232B3E;
    public static final int STROKE = 0xFF2B354C;
    public static final int ORANGE = 0xFFFF7A1A;
    public static final int PINK = 0xFFFF3B7F;
    public static final int GREEN = 0xFF22C55E;
    public static final int BLUE = 0xFF3B82F6;
    public static final int RED = 0xFFEF4444;
    public static final int TEXT_PRIMARY = 0xFFF8FAFC;
    public static final int TEXT_SECONDARY = 0xFF94A3B8;
    public static final int TEXT_MUTED = 0xFF64748B;

    public static int dp(Context ctx, float dp) {
        return Math.round(TypedValue.applyDimension(
                TypedValue.COMPLEX_UNIT_DIP, dp, ctx.getResources().getDisplayMetrics()));
    }

    public static GradientDrawable rounded(int fillColor, float radiusDp, Context ctx) {
        GradientDrawable d = new GradientDrawable();
        d.setColor(fillColor);
        d.setCornerRadius(dp(ctx, radiusDp));
        return d;
    }

    public static GradientDrawable roundedStroke(int fillColor, int strokeColor, float radiusDp, Context ctx) {
        GradientDrawable d = rounded(fillColor, radiusDp, ctx);
        d.setStroke(Math.max(1, dp(ctx, 1)), strokeColor);
        return d;
    }

    public static GradientDrawable gradientButton(int startColor, int endColor, float radiusDp, Context ctx) {
        GradientDrawable d = new GradientDrawable(GradientDrawable.Orientation.LEFT_RIGHT, new int[]{startColor, endColor});
        d.setCornerRadius(dp(ctx, radiusDp));
        return d;
    }

    public static TextView label(Context ctx, String text, float sp, int color, boolean bold) {
        TextView tv = new TextView(ctx);
        tv.setText(text);
        tv.setTextSize(TypedValue.COMPLEX_UNIT_SP, sp);
        tv.setTextColor(color);
        if (bold) tv.setTypeface(Typeface.DEFAULT_BOLD);
        return tv;
    }

    public static TextView pillBadge(Context ctx, String text, int bgColor, int fgColor) {
        TextView tv = label(ctx, text, 11, fgColor, true);
        tv.setBackground(rounded(bgColor, 10, ctx));
        tv.setPadding(dp(ctx, 9), dp(ctx, 4), dp(ctx, 9), dp(ctx, 4));
        return tv;
    }

    public static TextView primaryButton(Context ctx, String text, View.OnClickListener onClick) {
        TextView btn = label(ctx, text, 15, Color.WHITE, true);
        btn.setGravity(Gravity.CENTER);
        btn.setBackground(gradientButton(ORANGE, PINK, 14, ctx));
        btn.setPadding(dp(ctx, 16), dp(ctx, 13), dp(ctx, 16), dp(ctx, 13));
        btn.setOnClickListener(onClick);
        return btn;
    }

    public static TextView secondaryButton(Context ctx, String text, int bgColor, int textColor, View.OnClickListener onClick) {
        TextView btn = label(ctx, text, 13, textColor, true);
        btn.setGravity(Gravity.CENTER);
        btn.setBackground(rounded(bgColor, 12, ctx));
        btn.setPadding(dp(ctx, 13), dp(ctx, 10), dp(ctx, 13), dp(ctx, 10));
        btn.setOnClickListener(onClick);
        return btn;
    }

    public static EditText inputField(Context ctx, String hint, boolean password) {
        EditText et = new EditText(ctx);
        et.setHint(hint);
        et.setHintTextColor(TEXT_MUTED);
        et.setTextColor(TEXT_PRIMARY);
        et.setTextSize(TypedValue.COMPLEX_UNIT_SP, 15);
        et.setBackground(roundedStroke(CARD, STROKE, 12, ctx));
        et.setPadding(dp(ctx, 14), dp(ctx, 12), dp(ctx, 14), dp(ctx, 12));
        if (password) {
            et.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_PASSWORD);
        } else {
            et.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_FLAG_CAP_SENTENCES);
        }
        return et;
    }

    public static LinearLayout.LayoutParams lp(int w, int h) {
        return new LinearLayout.LayoutParams(w, h);
    }

    public static LinearLayout.LayoutParams lpMargin(int w, int h, int l, int t, int r, int b) {
        LinearLayout.LayoutParams p = new LinearLayout.LayoutParams(w, h);
        p.setMargins(l, t, r, b);
        return p;
    }

    public static void toast(Context ctx, String msg) {
        Toast.makeText(ctx, msg, Toast.LENGTH_SHORT).show();
    }

    /**
     * Ảnh đại diện tròn có chấm Online màu xanh lá, tự tải ảnh thật hoặc hiển thị chữ cái đầu trên nền cam/hồng.
     */
    public static FrameLayout createAvatarView(Context ctx, LocalCacheStore store, String url, String name, int sizeDp, boolean isOnline) {
        int px = dp(ctx, sizeDp);
        FrameLayout box = new FrameLayout(ctx);
        box.setLayoutParams(new ViewGroup.LayoutParams(px, px));

        TextView fallback = label(ctx, initials(name), Math.max(12, sizeDp * 0.34f), Color.WHITE, true);
        fallback.setGravity(Gravity.CENTER);
        fallback.setBackground(gradientButton(ORANGE, PINK, sizeDp / 2f, ctx));
        box.addView(fallback, new FrameLayout.LayoutParams(px, px));

        ImageView img = new ImageView(ctx);
        img.setScaleType(ImageView.ScaleType.CENTER_CROP);
        img.setVisibility(View.GONE);
        box.addView(img, new FrameLayout.LayoutParams(px, px));

        if (url != null && !url.trim().isEmpty()) {
            store.loadImage(url, px * 2, bmp -> {
                if (bmp != null) {
                    img.setImageBitmap(cropCircle(bmp));
                    img.setVisibility(View.VISIBLE);
                }
            });
        }

        if (isOnline) {
            int dotPx = Math.max(dp(ctx, 10), Math.round(px * 0.25f));
            View dot = new View(ctx);
            GradientDrawable gd = new GradientDrawable();
            gd.setShape(GradientDrawable.OVAL);
            gd.setColor(GREEN);
            gd.setStroke(dp(ctx, 2), BG_DARK);
            dot.setBackground(gd);
            FrameLayout.LayoutParams dlp = new FrameLayout.LayoutParams(dotPx, dotPx, Gravity.BOTTOM | Gravity.END);
            box.addView(dot, dlp);
        }
        return box;
    }

    public static Bitmap cropCircle(Bitmap src) {
        int size = Math.min(src.getWidth(), src.getHeight());
        if (size <= 0) return src;
        Bitmap out = Bitmap.createBitmap(size, size, Bitmap.Config.ARGB_8888);
        Canvas c = new Canvas(out);
        Paint p = new Paint(Paint.ANTI_ALIAS_FLAG);
        float r = size / 2f;
        c.drawCircle(r, r, r, p);
        p.setXfermode(new PorterDuffXfermode(PorterDuff.Mode.SRC_IN));
        int left = (src.getWidth() - size) / 2;
        int top = (src.getHeight() - size) / 2;
        c.drawBitmap(src, new Rect(left, top, left + size, top + size), new Rect(0, 0, size, size), p);
        return out;
    }

    private static String initials(String name) {
        if (name == null) return "S";
        String t = name.trim();
        if (t.isEmpty()) return "S";
        String[] parts = t.split("\\s+");
        if (parts.length >= 2 && !parts[0].isEmpty() && !parts[parts.length - 1].isEmpty()) {
            return ("" + parts[0].charAt(0) + parts[parts.length - 1].charAt(0)).toUpperCase();
        }
        return t.substring(0, Math.min(2, t.length())).toUpperCase();
    }

    /**
     * Nén ảnh từ Thư viện Android thành Base64 JPEG (maxDim px) để gửi lên nexusaivn.site đồng bộ với iPhone.
     */
    public static String encodeUriToBase64Jpeg(Context ctx, Uri uri, int maxDim, int quality) {
        try {
            BitmapFactory.Options bounds = new BitmapFactory.Options();
            bounds.inJustDecodeBounds = true;
            try (InputStream is = ctx.getContentResolver().openInputStream(uri)) {
                BitmapFactory.decodeStream(is, null, bounds);
            }
            int sample = 1;
            int maxSide = Math.max(bounds.outWidth, bounds.outHeight);
            while (maxSide / sample > maxDim * 2) sample *= 2;

            BitmapFactory.Options opts = new BitmapFactory.Options();
            opts.inSampleSize = sample;
            Bitmap decoded;
            try (InputStream is = ctx.getContentResolver().openInputStream(uri)) {
                decoded = BitmapFactory.decodeStream(is, null, opts);
            }
            if (decoded == null) return null;

            float scale = Math.min(1f, (float) maxDim / Math.max(decoded.getWidth(), decoded.getHeight()));
            Bitmap finalBmp = decoded;
            if (scale < 0.99f) {
                finalBmp = Bitmap.createScaledBitmap(
                        decoded,
                        Math.max(1, Math.round(decoded.getWidth() * scale)),
                        Math.max(1, Math.round(decoded.getHeight() * scale)),
                        true
                );
                decoded.recycle();
            }
            ByteArrayOutputStream bos = new ByteArrayOutputStream();
            finalBmp.compress(Bitmap.CompressFormat.JPEG, quality, bos);
            finalBmp.recycle();
            return Base64.encodeToString(bos.toByteArray(), Base64.NO_WRAP);
        } catch (Throwable ignored) {
            return null;
        }
    }
}
