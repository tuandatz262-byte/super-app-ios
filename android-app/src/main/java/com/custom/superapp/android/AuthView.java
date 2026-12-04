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
 * Màn hình Đăng nhập / Đăng ký Gmail OTP dùng chung tài khoản giữa Android và iPhone.
 */
public final class AuthView extends ScrollView {
    private final ApiClient api;
    private final Runnable onSignedIn;

    private boolean isRegisterMode = false;
    private boolean awaitingOtp = false;

    private final TextView healthBadge;
    private final TextView tabLogin;
    private final TextView tabRegister;
    private final EditText emailOrUserInput;
    private final EditText usernameInput;
    private final EditText displayNameInput;
    private final EditText passwordInput;
    private final EditText otpInput;
    private final TextView statusText;
    private final TextView submitBtn;
    private final EditText serverUrlInput;
    private final LinearLayout serverBox;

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

        TextView sub = UiKit.label(ctx, "Android & iPhone dùng chung 1 tài khoản · Chat · Gọi điện · TikTok VN", 13, UiKit.TEXT_SECONDARY, false);
        sub.setGravity(Gravity.CENTER);
        root.addView(sub, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 6), 0, UiKit.dp(ctx, 14)));

        healthBadge = UiKit.pillBadge(ctx, "Đang kết nối nexusaivn.site...", UiKit.CARD, UiKit.GREEN);
        LinearLayout.LayoutParams hbLp = UiKit.lpMargin(LayoutParams.WRAP_CONTENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 20));
        hbLp.gravity = Gravity.CENTER_HORIZONTAL;
        root.addView(healthBadge, hbLp);

        // Thanh chuyển Đăng nhập / Đăng ký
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
            awaitingOtp = false;
            updateFormState();
        });
        LinearLayout.LayoutParams t1 = new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f);
        switcher.addView(tabLogin, t1);

        tabRegister = UiKit.label(ctx, "Đăng ký Gmail OTP", 14, UiKit.TEXT_SECONDARY, true);
        tabRegister.setGravity(Gravity.CENTER);
        tabRegister.setPadding(0, UiKit.dp(ctx, 11), 0, UiKit.dp(ctx, 11));
        tabRegister.setOnClickListener(v -> {
            isRegisterMode = true;
            awaitingOtp = false;
            updateFormState();
        });
        LinearLayout.LayoutParams t2 = new LinearLayout.LayoutParams(0, LayoutParams.WRAP_CONTENT, 1f);
        switcher.addView(tabRegister, t2);

        // Form card
        LinearLayout card = new LinearLayout(ctx);
        card.setOrientation(LinearLayout.VERTICAL);
        card.setBackground(UiKit.roundedStroke(UiKit.SURFACE, UiKit.STROKE, 18, ctx));
        card.setPadding(UiKit.dp(ctx, 16), UiKit.dp(ctx, 18), UiKit.dp(ctx, 16), UiKit.dp(ctx, 18));
        root.addView(card, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 16)));

        emailOrUserInput = UiKit.inputField(ctx, "Gmail hoặc @username", false);
        emailOrUserInput.setInputType(InputType.TYPE_CLASS_TEXT | InputType.TYPE_TEXT_VARIATION_EMAIL_ADDRESS);
        card.addView(emailOrUserInput, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 11)));

        usernameInput = UiKit.inputField(ctx, "Tên định danh @username (vd: tuandat)", false);
        card.addView(usernameInput, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 11)));

        displayNameInput = UiKit.inputField(ctx, "Tên hiển thị (vd: Tuấn Đạt)", false);
        card.addView(displayNameInput, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 11)));

        passwordInput = UiKit.inputField(ctx, "Mật khẩu (tối thiểu 6 ký tự)", true);
        card.addView(passwordInput, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 11)));

        otpInput = UiKit.inputField(ctx, "Nhập mã OTP 6 số gửi về Gmail", false);
        otpInput.setInputType(InputType.TYPE_CLASS_NUMBER);
        card.addView(otpInput, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 11)));

        statusText = UiKit.label(ctx, "", 13, UiKit.ORANGE, false);
        statusText.setVisibility(View.GONE);
        card.addView(statusText, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 11)));

        submitBtn = UiKit.primaryButton(ctx, "Đăng nhập ngay", v -> handleSubmit());
        card.addView(submitBtn, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        // Chế độ Khách dùng thử nhanh
        TextView guestBtn = UiKit.secondaryButton(ctx, "Dùng thử nhanh (Chế độ Khách Local-First & TikTok)", UiKit.CARD, UiKit.TEXT_PRIMARY, v -> {
            api.enterGuestLocalMode();
            onSignedIn.run();
        });
        root.addView(guestBtn, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, 0, 0, UiKit.dp(ctx, 12)));

        // Tuỳ chỉnh máy chủ API
        TextView toggleServer = UiKit.label(ctx, "⚙ Tuỳ chỉnh máy chủ API hosting", 12, UiKit.TEXT_MUTED, true);
        toggleServer.setGravity(Gravity.CENTER);
        toggleServer.setPadding(0, UiKit.dp(ctx, 6), 0, UiKit.dp(ctx, 6));
        root.addView(toggleServer, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        serverBox = new LinearLayout(ctx);
        serverBox.setOrientation(LinearLayout.VERTICAL);
        serverBox.setVisibility(View.GONE);
        serverUrlInput = UiKit.inputField(ctx, ApiClient.DEFAULT_API_URL, false);
        serverUrlInput.setText(api.apiBaseUrl);
        serverBox.addView(serverUrlInput, UiKit.lpMargin(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT, 0, UiKit.dp(ctx, 8), 0, UiKit.dp(ctx, 8)));

        TextView saveServerBtn = UiKit.secondaryButton(ctx, "Lưu & Kiểm tra kết nối", UiKit.CARD_LIGHT, UiKit.ORANGE, v -> {
            api.setApiBaseUrl(serverUrlInput.getText().toString());
            refreshHealth();
        });
        serverBox.addView(saveServerBtn, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));
        root.addView(serverBox, UiKit.lp(LayoutParams.MATCH_PARENT, LayoutParams.WRAP_CONTENT));

        toggleServer.setOnClickListener(v -> serverBox.setVisibility(serverBox.getVisibility() == View.VISIBLE ? View.GONE : View.VISIBLE));

        updateFormState();
        refreshHealth();
    }

    private void refreshHealth() {
        healthBadge.setText("Đang kiểm tra hosting...");
        api.checkHealth(new ApiClient.Callback<String>() {
            @Override
            public void onSuccess(String data) {
                healthBadge.setText("● " + data);
                healthBadge.setTextColor(UiKit.GREEN);
            }

            @Override
            public void onError(String message) {
                healthBadge.setText("● Chưa kết nối được hosting");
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
            emailOrUserInput.setHint("Gmail hoặc @username");
            usernameInput.setVisibility(View.GONE);
            displayNameInput.setVisibility(View.GONE);
            otpInput.setVisibility(View.GONE);
            submitBtn.setText("Đăng nhập ngay");
        } else {
            tabRegister.setBackground(UiKit.rounded(UiKit.ORANGE, 11, ctx));
            tabRegister.setTextColor(Color.WHITE);
            tabLogin.setBackground(null);
            tabLogin.setTextColor(UiKit.TEXT_SECONDARY);
            emailOrUserInput.setHint("Địa chỉ Gmail của bạn");
            usernameInput.setVisibility(awaitingOtp ? View.GONE : View.VISIBLE);
            displayNameInput.setVisibility(awaitingOtp ? View.GONE : View.VISIBLE);
            passwordInput.setVisibility(awaitingOtp ? View.GONE : View.VISIBLE);
            otpInput.setVisibility(awaitingOtp ? View.VISIBLE : View.GONE);
            submitBtn.setText(awaitingOtp ? "Xác nhận mã OTP & Vào App" : "Gửi mã OTP tới Gmail");
        }
        if (!isRegisterMode) passwordInput.setVisibility(View.VISIBLE);
    }

    private void setStatus(String msg, int color) {
        statusText.setText(msg);
        statusText.setTextColor(color);
        statusText.setVisibility(msg == null || msg.isEmpty() ? View.GONE : View.VISIBLE);
    }

    private void handleSubmit() {
        String idOrEmail = emailOrUserInput.getText().toString().trim();
        String pass = passwordInput.getText().toString();
        if (idOrEmail.isEmpty()) {
            setStatus("Vui lòng nhập Gmail hoặc @username!", UiKit.RED);
            return;
        }
        submitBtn.setEnabled(false);

        if (!isRegisterMode) {
            setStatus("Đang đăng nhập...", UiKit.TEXT_SECONDARY);
            api.login(idOrEmail, pass, new ApiClient.Callback<Models.UserProfile>() {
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
        } else if (!awaitingOtp) {
            String uname = usernameInput.getText().toString().trim();
            String dname = displayNameInput.getText().toString().trim();
            if (uname.isEmpty() || pass.length() < 6) {
                submitBtn.setEnabled(true);
                setStatus("Vui lòng nhập @username và mật khẩu từ 6 ký tự!", UiKit.RED);
                return;
            }
            setStatus("Đang gửi mã OTP 6 số...", UiKit.TEXT_SECONDARY);
            api.requestRegisterOtp(idOrEmail, uname, dname.isEmpty() ? uname : dname, pass, new ApiClient.Callback<String>() {
                @Override
                public void onSuccess(String message) {
                    submitBtn.setEnabled(true);
                    awaitingOtp = true;
                    updateFormState();
                    setStatus(message, UiKit.GREEN);
                }

                @Override
                public void onError(String message) {
                    submitBtn.setEnabled(true);
                    setStatus(message, UiKit.RED);
                }
            });
        } else {
            String otp = otpInput.getText().toString().trim();
            if (otp.length() < 4) {
                submitBtn.setEnabled(true);
                setStatus("Hãy nhập đủ 6 chữ số mã OTP!", UiKit.RED);
                return;
            }
            setStatus("Đang xác thực mã OTP...", UiKit.TEXT_SECONDARY);
            api.verifyRegisterOtp(idOrEmail, otp, new ApiClient.Callback<Models.UserProfile>() {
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
