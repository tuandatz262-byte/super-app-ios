<?php
declare(strict_types=1);

/**
 * SuperApp VN Mailer (Zero Composer dependencies):
 * Thứ tự ưu tiên tự động:
 * 1. Google Apps Script HTTPS Relay (nếu cấu hình GMAIL_SCRIPT_URL)
 * 2. SMTP xác thực SSL 465 / STARTTLS 587 (hỗ trợ cả smtp.gmail.com lẫn mail.nexusaivn.site)
 * 3. Mail tích hợp sẵn của Hosting x10Hosting (PHP mail() gửi từ noreply@nexusaivn.site — chạy ngay không cần nhập mật khẩu)
 */
function superapp_send_otp_email(array $cfg, string $toEmail, string $displayName, string $otpCode): array {
    $fromName = trim((string)($cfg['SMTP_FROM_NAME'] ?? 'SuperApp VN')) ?: 'SuperApp VN';
    $fromEmail = trim((string)($cfg['FROM_EMAIL'] ?? 'noreply@nexusaivn.site')) ?: 'noreply@nexusaivn.site';
    $subject = "[SuperApp] Mã xác thực OTP của bạn: {$otpCode}";
    $safeName = htmlspecialchars($displayName ?: 'bạn', ENT_QUOTES, 'UTF-8');

    $html = <<<HTML
<!DOCTYPE html>
<html lang="vi">
<head><meta charset="UTF-8"></head>
<body style="margin:0;padding:24px;background:#0b0c10;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;color:#f5f6fa;">
  <div style="max-width:460px;margin:0 auto;background:#14161f;border:1px solid #262a3a;border-radius:18px;padding:28px;">
    <div style="font-size:13px;letter-spacing:1.4px;color:#ff7a29;font-weight:700;text-transform:uppercase;">SUPERAPP VN · XÁC THỰC TÀI KHOẢN</div>
    <h2 style="margin:10px 0 8px;font-size:22px;color:#ffffff;">Xin chào {$safeName}!</h2>
    <p style="margin:0 0 20px;font-size:14px;line-height:1.6;color:#b8bfd4;">
      Dùng mã OTP gồm 6 chữ số bên dưới để hoàn tất tạo tài khoản trên <b>SuperApp iOS</b>. Mã có hiệu lực trong <b>5 phút</b>.
    </p>
    <div style="text-align:center;background:#0c0e14;border:1px solid #ff7a29;border-radius:14px;padding:18px;margin:18px 0;">
      <span style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:34px;font-weight:800;letter-spacing:10px;color:#ff8a3d;">{$otpCode}</span>
    </div>
    <p style="margin:16px 0 0;font-size:12px;color:#7e869f;line-height:1.5;">
      Gửi tự động từ hệ thống <b>nexusaivn.site</b>. Tuyệt đối không chia sẻ mã này cho bất kỳ ai.
    </p>
  </div>
</body>
</html>
HTML;

    $errors = [];

    // 1. Google Apps Script HTTPS Relay (nếu đã điền)
    $scriptUrl = trim((string)($cfg['GMAIL_SCRIPT_URL'] ?? ''));
    if ($scriptUrl !== '') {
        $payload = json_encode([
            'key' => (string)($cfg['GMAIL_SCRIPT_KEY'] ?? ''),
            'to' => $toEmail,
            'subject' => $subject,
            'html' => $html,
            'from_name' => $fromName,
        ], JSON_UNESCAPED_UNICODE);

        $ch = curl_init($scriptUrl);
        curl_setopt_array($ch, [
            CURLOPT_POST => true,
            CURLOPT_POSTFIELDS => $payload,
            CURLOPT_HTTPHEADER => ['Content-Type: application/json'],
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_FOLLOWLOCATION => true,
            CURLOPT_TIMEOUT => 15,
        ]);
        $resp = curl_exec($ch);
        $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
        $err = curl_error($ch);
        curl_close($ch);

        if ($resp !== false && $code >= 200 && $code < 300) {
            $json = json_decode($resp, true);
            if (is_array($json) && !empty($json['ok'])) {
                return ['ok' => true, 'transport' => 'gmail-https-relay', 'from' => $fromEmail];
            }
        }
        $errors[] = 'Relay: ' . ($err ?: "HTTP {$code}");
    }

    // 1b. Brevo HTTP API (cổng HTTPS 443 — 300 email miễn phí/ngày gửi tới mọi Gmail, không cần DNS!)
    $brevoKey = trim((string)($cfg['BREVO_API_KEY'] ?? ''));
    if ($brevoKey !== '') {
        $senderEmail = trim((string)($cfg['SMTP_USER'] ?? '')) ?: $fromEmail;
        $payload = json_encode([
            'sender' => ['name' => $fromName, 'email' => $senderEmail],
            'to' => [['email' => $toEmail, 'name' => $displayName ?: $toEmail]],
            'subject' => $subject,
            'htmlContent' => $html,
        ], JSON_UNESCAPED_UNICODE);

        $ch = curl_init('https://api.brevo.com/v3/smtp/email');
        curl_setopt_array($ch, [
            CURLOPT_POST => true,
            CURLOPT_POSTFIELDS => $payload,
            CURLOPT_HTTPHEADER => [
                'api-key: ' . $brevoKey,
                'Content-Type: application/json',
                'Accept: application/json',
            ],
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_TIMEOUT => 12,
        ]);
        $resp = curl_exec($ch);
        $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
        $err = curl_error($ch);
        curl_close($ch);

        if ($resp !== false && $code >= 200 && $code < 300) {
            return ['ok' => true, 'transport' => "brevo-https-443({$senderEmail})", 'from' => $senderEmail];
        }
        $errors[] = 'Brevo API: ' . ($err ?: "HTTP {$code} " . mb_substr((string)$resp, 0, 160));
    }

    // 1c. Resend HTTP API (cổng HTTPS 443 — 3,000 email miễn phí/tháng)
    $resendKey = trim((string)($cfg['RESEND_API_KEY'] ?? ''));
    if ($resendKey !== '') {
        $resendFrom = str_contains($fromEmail, '@nexusaivn.site') ? 'SuperApp VN <onboarding@resend.dev>' : "{$fromName} <{$fromEmail}>";
        $payload = json_encode([
            'from' => $resendFrom,
            'to' => [$toEmail],
            'subject' => $subject,
            'html' => $html,
        ], JSON_UNESCAPED_UNICODE);

        $ch = curl_init('https://api.resend.com/emails');
        curl_setopt_array($ch, [
            CURLOPT_POST => true,
            CURLOPT_POSTFIELDS => $payload,
            CURLOPT_HTTPHEADER => [
                'Authorization: Bearer ' . $resendKey,
                'Content-Type: application/json',
            ],
            CURLOPT_RETURNTRANSFER => true,
            CURLOPT_TIMEOUT => 12,
        ]);
        $resp = curl_exec($ch);
        $code = (int)curl_getinfo($ch, CURLINFO_HTTP_CODE);
        $err = curl_error($ch);
        curl_close($ch);

        if ($resp !== false && $code >= 200 && $code < 300) {
            return ['ok' => true, 'transport' => 'resend-https-443', 'from' => $resendFrom];
        }
        $errors[] = 'Resend API: ' . ($err ?: "HTTP {$code} " . mb_substr((string)$resp, 0, 160));
    }

    // 2. SMTP xác thực (smtp.gmail.com hoặc mail.nexusaivn.site) nếu đã cấu hình user/pass
    $user = trim((string)($cfg['SMTP_USER'] ?? ''));
    $pass = preg_replace('/\s+/', '', (string)($cfg['SMTP_PASS'] ?? ''));
    $host = trim((string)($cfg['SMTP_HOST'] ?? 'smtp.gmail.com')) ?: 'smtp.gmail.com';

    if ($user !== '' && $pass !== '') {
        $res465 = superapp_smtp_send($host, 465, 'ssl', $user, $pass, $fromName, $toEmail, $subject, $html);
        if ($res465['ok']) {
            return ['ok' => true, 'transport' => "smtp-ssl({$host}:465)", 'from' => $user];
        }
        $res587 = superapp_smtp_send($host, 587, 'starttls', $user, $pass, $fromName, $toEmail, $subject, $html);
        if ($res587['ok']) {
            return ['ok' => true, 'transport' => "smtp-tls({$host}:587)", 'from' => $user];
        }
        $errors[] = "SMTP({$host}): " . $res465['error'] . ' / ' . $res587['error'];
    }

    // 3. Mail tích hợp sẵn của Hosting x10Hosting (chỉ bật khi người dùng chọn thủ công, vì Gmail thường chặn thư chưa cấu hình SPF/DKIM)
    $useHostingMail = !empty($cfg['USE_HOSTING_MAIL']);
    if ($useHostingMail && function_exists('mail')) {
        $encodedSubject = '=?UTF-8?B?' . base64_encode($subject) . '?=';
        $encodedFrom = '=?UTF-8?B?' . base64_encode($fromName) . '?=';
        $headers = implode("\r\n", [
            "From: {$encodedFrom} <{$fromEmail}>",
            "Reply-To: {$fromEmail}",
            'MIME-Version: 1.0',
            'Content-Type: text/html; charset=UTF-8',
            'Content-Transfer-Encoding: base64',
            'X-Mailer: SuperApp-VN-Hosting',
        ]);
        $encodedBody = chunk_split(base64_encode($html));
        $sent = @mail($toEmail, $encodedSubject, $encodedBody, $headers, "-f {$fromEmail}");
        if (!$sent) {
            $sent = @mail($toEmail, $encodedSubject, $encodedBody, $headers);
        }
        if ($sent) {
            return ['ok' => true, 'transport' => "hosting-mail({$fromEmail})", 'from' => $fromEmail];
        }
        $errors[] = 'Hosting PHP mail() trả về false (có thể gói miễn phí giới hạn sendmail)';
    }

    return [
        'ok' => false,
        'error' => empty($errors)
            ? 'Chưa bật Mail Hosting hoặc SMTP.'
            : implode(' | ', $errors),
    ];
}

function superapp_smtp_read($sock): string {
    $data = '';
    while (!feof($sock)) {
        $line = fgets($sock, 515);
        if ($line === false) break;
        $data .= $line;
        if (strlen($line) >= 4 && $line[3] === ' ') break;
    }
    return $data;
}

function superapp_smtp_cmd($sock, string $cmd, array $expectCodes): array {
    if ($cmd !== '') fwrite($sock, $cmd . "\r\n");
    $resp = superapp_smtp_read($sock);
    $code = (int)substr($resp, 0, 3);
    if (!in_array($code, $expectCodes, true)) {
        return ['ok' => false, 'error' => trim($resp) ?: "SMTP code {$code}"];
    }
    return ['ok' => true, 'resp' => $resp];
}

function superapp_smtp_send(
    string $host,
    int $port,
    string $mode,
    string $user,
    string $pass,
    string $fromName,
    string $toEmail,
    string $subject,
    string $htmlBody
): array {
    $ctx = stream_context_create([
        'ssl' => [
            'verify_peer' => false,
            'verify_peer_name' => false,
            'allow_self_signed' => true,
        ],
    ]);

    $remote = ($mode === 'ssl' ? 'ssl://' : 'tcp://') . $host . ':' . $port;
    $sock = @stream_socket_client($remote, $errno, $errstr, 5, STREAM_CLIENT_CONNECT, $ctx);
    if (!$sock) return ['ok' => false, 'error' => "Cổng {$port} bị chặn hoặc timeout ({$errstr})"];
    stream_set_timeout($sock, 6);

    $step = superapp_smtp_cmd($sock, '', [220]);
    if (!$step['ok']) { fclose($sock); return $step; }

    $step = superapp_smtp_cmd($sock, 'EHLO nexusaivn.site', [250]);
    if (!$step['ok']) { fclose($sock); return $step; }

    if ($mode === 'starttls') {
        $step = superapp_smtp_cmd($sock, 'STARTTLS', [220]);
        if (!$step['ok']) { fclose($sock); return $step; }
        if (!@stream_socket_enable_crypto($sock, true, STREAM_CRYPTO_METHOD_TLS_CLIENT)) {
            fclose($sock);
            return ['ok' => false, 'error' => 'STARTTLS failed'];
        }
        $step = superapp_smtp_cmd($sock, 'EHLO nexusaivn.site', [250]);
        if (!$step['ok']) { fclose($sock); return $step; }
    }

    $step = superapp_smtp_cmd($sock, 'AUTH LOGIN', [334]);
    if (!$step['ok']) { fclose($sock); return $step; }
    $step = superapp_smtp_cmd($sock, base64_encode($user), [334]);
    if (!$step['ok']) { fclose($sock); return $step; }
    $step = superapp_smtp_cmd($sock, base64_encode($pass), [235]);
    if (!$step['ok']) { fclose($sock); return ['ok' => false, 'error' => 'Sai tài khoản/mật khẩu SMTP: ' . $step['error']]; }

    $step = superapp_smtp_cmd($sock, "MAIL FROM:<{$user}>", [250]);
    if (!$step['ok']) { fclose($sock); return $step; }
    $step = superapp_smtp_cmd($sock, "RCPT TO:<{$toEmail}>", [250, 251]);
    if (!$step['ok']) { fclose($sock); return $step; }
    $step = superapp_smtp_cmd($sock, 'DATA', [354]);
    if (!$step['ok']) { fclose($sock); return $step; }

    $encodedSubject = '=?UTF-8?B?' . base64_encode($subject) . '?=';
    $encodedFrom = '=?UTF-8?B?' . base64_encode($fromName) . '?=';
    $headers = [
        "From: {$encodedFrom} <{$user}>",
        "To: <{$toEmail}>",
        "Subject: {$encodedSubject}",
        'MIME-Version: 1.0',
        'Content-Type: text/html; charset=UTF-8',
        'Content-Transfer-Encoding: base64',
        'Date: ' . date(DATE_RFC2822),
    ];
    $message = implode("\r\n", $headers) . "\r\n\r\n" . chunk_split(base64_encode($htmlBody)) . "\r\n.";

    $step = superapp_smtp_cmd($sock, $message, [250]);
    superapp_smtp_cmd($sock, 'QUIT', [221, 250]);
    fclose($sock);

    return $step;
}
