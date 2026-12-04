<?php
return [
    'APP_SECRET' => 'superapp_vn_secure_key_2026_x10hosting_default',
    // Mặc định TẮT PHP mail() chưa xác thực (vì Gmail chặn thư không có SPF/DKIM từ shared hosting)
    // Hãy dùng Google Apps Script HTTPS Relay (30 giây, miễn phí 100% vào Inbox Gmail) hoặc Gmail App Password!
    'USE_HOSTING_MAIL' => false,
    'FROM_EMAIL' => 'noreply@nexusaivn.site',
    'SMTP_HOST' => 'smtp.gmail.com',
    'SMTP_USER' => '',
    'SMTP_PASS' => '',
    'SMTP_FROM_NAME' => 'SuperApp VN',
    'GMAIL_SCRIPT_URL' => '',
    'GMAIL_SCRIPT_KEY' => 'SUPERAPP_GMAIL_RELAY_KEY',
    'BREVO_API_KEY' => '',
    'RESEND_API_KEY' => '',
    'DEV_OTP_FALLBACK' => true,
    'PUBLIC_BASE_URL' => 'https://nexusaivn.site/superapp-api',
];
