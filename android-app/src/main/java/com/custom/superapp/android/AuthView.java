package com.custom.superapp.android;

import android.content.Context;
import android.graphics.Color;
import android.text.InputType;
import android.view.Gravity;
import android.view.View;
import android.widget.EditText;
import android.widget.LinearLayout;
import android.widget.ScrollView;
import android.widget.TextView;

/**
 * Màn hình Đăng nhập / Tạo tài khoản tức thì bằng Số điện thoại + Họ tên + @username (KHÔNG OTP, ẩn hoàn toàn API).
 */
public final class AuthView extends ScrollView {
    private final ApiClient api;
    private final Runnable onSignedIn;

    private boolean isRegisterMode = false;

    private final TextView healthBadge;
    private final TextView tabLogin;
    private final TextView tabRegister;
    private final EditText displayNameInput;
    private final EditText usernameInput;
    private final EditText phoneOrUserInput;
    private final EditText passwordInput;
    private final TextView statusText;
    private final TextView submitBtn;

    public AuthView(Context ctx, ApiClient api, Runnable onSignedIn) {
        super(ctx);
        this.api = api;
        this.onSignedIn = onSignedIn;
        setBackgroundColor(UiKit.BG_DARK);
        setFillViewport(true);

        LinearLayout root = new LinearLayout(ctx);
        root.setOrientation(LinearLayout.VERTICAL);
        root.setPadding(UiKit.dp(ctx, 22), UiKit.dp(ctx, 44), UiKit.dp(ctx, 22), UiKit.dp(ctx, 32));
        addView(root, new LayoutParams(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        // Logo + tiêu đề
        TextView logo = UiKit.label(ctx, "⚡", 34, Color.WHITE, true);
        logo.setGravity(Gravity.CENTER);
        logo.setBackground(UiKit.gradientButton(UiKit.ORANGE, UiKit.PINK, 24, ctx));
        LinearLayout.LayoutParams logoLp = UiKit.lpMargin(UiKit.dp(ctx, 72), UiKit.dp(ctx, 72), 0, 0, 0, UiKit.dp(ctx, 14));
        logoLp.gravity = Gravity.CENTER_HORIZONTAL;
        root.addView(logo, logoLp);

        TextView title = UiKit.label(ctx, "SuperApp VN", 28, UiKit.TEXT_PRIMARY, true);
        title.setGravity(Gravity.CENTER);
        root.addView(title, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        TextView sub = UiKit.label(ctx, "Đồng bộ 100% Android & iPhone · Lõi Rust Core v2.3", 13, UiKit.TEXT_SECONDARY, false);
        sub.setGravity(Gravity.CENTER);
        root.addView(sub, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 6), 0, UiKit.dp(ctx, 14)));

        healthBadge = UiKit.pillBadge(ctx, "● SuperApp Cloud · Đang kết nối...", UiKit.CARD, UiKit.GREEN);
        LinearLayout.LayoutParams hbLp = UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 20));
        hbLp.gravity = Gravity.CENTER_HORIZONTAL;
        root.addView(healthBadge, hbLp);

        // Thanh chuyển Đăng nhập / Tạo tài khoản nhanh
        LinearLayout switcher = new LinearLayout(ctx);
        switcher.setOrientation(LinearLayout.HORIZONTAL);
        switcher.setBackground(UiKit.rounded(UiKit.SURFACE, 14, ctx));
        switcher.setPadding(UiKit.dp(ctx, 4), UiKit.dp(ctx, 4), UiKit.dp(ctx, 4), UiKit.dp(ctx, 4));
        root.addView(switcher, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 18)));

        tabLogin = UiKit.label(ctx, "Đăng nhập", 14, Color.WHITE, true);
        tabLogin.setGravity(Gravity.CENTER);
        tabLogin.setPadding(0, UiKit.dp(ctx, 11), 0, UiKit.dp(ctx, 11));
        tabLogin.setOnClickListener(v -> {
            isRegisterMode = false;
            setStatus("", UiKit.ORANGE);
            updateFormState();
        });
        switcher.addView(tabLogin, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));

        tabRegister = UiKit.label(ctx, "Tạo tài khoản nhanh", 14, UiKit.TEXT_SECONDARY, true);
        tabRegister.setGravity(Gravity.CENTER);
        tabRegister.setPadding(0, UiKit.dp(ctx, 11), 0, UiKit.dp(ctx, 11));
        tabRegister.setOnClickListener(v -> {
            isRegisterMode = true;
            setStatus("", UiKit.ORANGE);
            updateFormState();
        });
        switcher.addView(tabRegister, new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f));

        // Thẻ biểu mẫu
        LinearLayout card = new LinearLayout(ctx);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackground(UiKit.roundedStroke(UiKit.SURFACE, UiKit.STROKE, 18, ctx));
        card.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 18), UiKit.dp(ctx, 16), UiKit.dp(ctx, 18));
        root.addView(card, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 16)));

        displayNameInput = UiKit.inputField(ctx, "Họ và tên hiển thị (VD: Tuấn Đạt)", false);
        card.addView(displayNameInput, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 11)));

        usernameInput = UiKit.inputField(ctx, "Tên tài khoản @username (VD: tuandat_vn)", false);
        card.addView(usernameInput, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 11)));

        phoneOrUserInput = UiKit.inputField(ctx, "Số điện thoại hoặc @username", false);
        card.addView(phoneOrUserInput, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 11)));

        passwordInput = UiKit.inputField(ctx, "Mật khẩu (tối thiểu 6 ký tự)", true);
        card.addView(passwordInput, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 11)));

        statusText = UiKit.label(ctx, "", 13, UiKit.ORANGE, false);
        statusText.setVisibility(View.GONE);
        card.addView(statusText, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 11)));

        submitBtn = UiKit.primaryButton(ctx, "Đăng nhập ngay", v -> handleSubmit());
        card.addView(submitBtn, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        // Chế độ Khách Local-First
        TextView guestBtn = UiKit.secondaryButton(ctx, "⚡ Vào nhanh Local-First · TikTok · Gọi thoại", UiKit.CARD, UiKit.TEXT_PRIMARY, v -> {
            api.enterGuestLocalMode();
            onSignedIn.run();
        });
        root.addView(guestBtn, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        updateFormState();
        refreshHealth();
    }

    private void refreshHealth() {
        healthBadge.setText("● SuperApp Cloud · Đang kết nối...");
        api.checkHealth(new ApiClient.Callback<String>() {
            @Override
            public void onSuccess(String data) {
                healthBadge.setText("● " + data);
                healthBadge.setTextColor(UiKit.GREEN);
            }

            @Override
            public void onError(String message) {
                healthBadge.setText("● Đang ngoại tuyến · Chế độ Local-First");
                healthBadge.setTextColor(UiKit.ORANGE);
            }
        });
    }

    private void updateFormState() {
        Context ctx = getContext();
        if (!isRegisterMode) {
            tabLogin.setBackground(UiKit.rounded(UiKit.ORANGE, 11, ctx));
            tabLogin.setTextColor(Color.WHITE);
            tabRegister.setBackground(null);
            tabRegister.setTextColor(UiKit.TEXT_SECONDARY);
            displayNameInput.setVisibility(View.GONE);
            usernameInput.setVisibility(View.GONE);
            phoneOrUserInput.setHint("Số điện thoại hoặc @username");
            phoneOrUserInput.setInputType(InputType.TYPE_CLASS_TEXT);
            submitBtn.setText("Đăng nhập SuperApp");
        } else {
            tabRegister.setBackground(UiKit.rounded(UiKit.ORANGE, 11, ctx));
            tabRegister.setTextColor(Color.WHITE);
            tabLogin.setBackground(null);
            tabLogin.setTextColor(UiKit.TEXT_SECONDARY);
            displayNameInput.setVisibility(View.VISIBLE);
            usernameInput.setVisibility(View.VISIBLE);
            phoneOrUserInput.setHint("Số điện thoại (VD: 0912345678 · không cần OTP)");
            phoneOrUserInput.setInputType(InputType.TYPE_CLASS_PHONE);
            submitBtn.setText("Tạo tài khoản & Vào App ngay");
        }
    }

    private void setStatus(String msg, int color) {
        statusText.setText(msg);
        statusText.setTextColor(color);
        statusText.setVisibility(msg == null || msg.isEmpty() ? View.GONE : View.VISIBLE);
    }

    private void handleSubmit() {
        String phoneOrId = phoneOrUserInput.getText().toString().trim();
        String pass = passwordInput.getText().toString();
        if (phoneOrId.isEmpty()) {
            setStatus("Vui lòng nhập Số điện thoại hoặc @username!", UiKit.RED);
            return;
        }
        submitBtn.setEnabled(false);

        if (!isRegisterMode) {
            setStatus("Đang đăng nhập...", UiKit.TEXT_SECONDARY);
            api.login(phoneOrId, pass, new ApiClient.Callback<Models.UserProfile>() {
                @Override
                public void onSuccess(Models.UserProfile data) {
                    submitBtn.setEnabled(true);
                    onSignedIn.run();
                }

                @Override
                public void onError(String message) {
                    submitBtn.setEnabled(true);
                    setStatus(message, UiKit.RED);
                }
            });
        } else {
            String dname = displayNameInput.getText().toString().trim();
            String uname = usernameInput.getText().toString().trim().replace("@", "");
            if (uname.length() < 3 || pass.length() < 6) {
                submitBtn.setEnabled(true);
                setStatus("Vui lòng nhập @username (từ 3 ký tự) và mật khẩu (từ 6 ký tự)!", UiKit.RED);
                return;
            }
            setStatus("Đang tạo tài khoản tức thì...", UiKit.TEXT_SECONDARY);
            api.registerInstant(phoneOrId, uname, dname.isEmpty() ? uname : dname, pass, new ApiClient.Callback<Models.UserProfile>() {
                @Override
                public void onSuccess(Models.UserProfile data) {
                    submitBtn.setEnabled(true);
                    onSignedIn.run();
                }

                @Override
                public void onError(String message) {
                    submitBtn.setEnabled(true);
                    setStatus(message, UiKit.RED);
                }
            });
        }
    }
}
