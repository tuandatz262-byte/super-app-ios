<?php
// Copy file này thành config.php (hoặc cấu hình GitHub Secrets để tự động tạo khi deploy)
return [
    // Bí mật ký token phiên đăng nhập (đổi chuỗi ngẫu nhiên dài)
    'APP_SECRET' => 'CHANGE_ME_TO_A_LONG_RANDOM_SECRET_KEY_2026',

    // Cấu hình Gmail SMTP thật (dùng Mật khẩu ứng dụng 16 ký tự của Google Account)
    'SMTP_HOST' => 'smtp.gmail.com',
    'SMTP_USER' => '', // Ví dụ: yourname@gmail.com
    'SMTP_PASS' => '', // App Password 16 ký tự (không khoảng trắng)
    'SMTP_FROM_NAME' => 'SuperApp VN',

    // Tuỳ chọn: Nếu hosting miễn phí chặn cổng 465/587, dán URL Google Apps Script Web App tại đây (gửi Gmail qua HTTPS 443)
    'GMAIL_SCRIPT_URL' => '',
    'GMAIL_SCRIPT_KEY' => '',

    // URL công khai của API (dùng để tạo link ảnh đại diện/bài đăng)
    'PUBLIC_BASE_URL' => 'https://nexusaivn.site/superapp-api',
];
