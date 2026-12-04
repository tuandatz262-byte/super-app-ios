<?php
declare(strict_types=1);

/**
 * Pure PHP 8 Gmail SMTP + HTTPS Relay OTP Mailer (zero Composer dependencies).
 * Thứ tự ưu tiên:
 * 1. Google Apps Script HTTPS Relay (nếu cấu hình GMAIL_SCRIPT_URL — không bao giờ bị hosting chặn cổng SMTP)
 * 2. Gmail SMTP SSL cổng 465 (smtp.gmail.com)
 * 3. Gmail SMTP STARTTLS cổng 587 (smtp.gmail.com)
 */
function superapp_send_otp_email(array $cfg, string $toEmail, string $displayName, string $otpCode): array {
    $fromName = $cfg['SMTP_FROM_NAME'] ?? 'SuperApp VN';
    $subject = "[SuperApp] Mã xác thực OTP của bạn: {$otpCode}";
    $safeName = htmlspecialchars($displayName ?: 'bạn', ENT_QUOTES, 'UTF-8');

    $html = <<<HTML
<!DOCTYPE html>
<html lang="vi">
<head><meta charset="UTF-8"></head>
<body style="margin:0;padding:24px;background:#0b0c10;font-family:-apple-system,BlinkMacSystemFont,'Segoe UI',Roboto,sans-serif;color:#f5f6fa;">
  <div style="max-width:460px;margin:0 auto;background:#14161f;border:1px solid #262a3a;border-radius:18px;padding:28px;">
    <div style="font-size:13px;letter-spacing:1.4px;color:#ff7a29;font-weight:700;text-transform:uppercase;">SUPERAPP · XÁC THỰC GMAIL</div>
    <h2 style="margin:10px 0 8px;font-size:22px;color:#ffffff;">Xin chào {$safeName}!</h2>
    <p style="margin:0 0 20px;font-size:14px;line-height:1.6;color:#b8bfd4;">
      Dùng mã OTP gồm 6 chữ số bên dưới để hoàn tất tạo tài khoản trên <b>SuperApp iOS</b>. Mã có hiệu lực trong <b>5 phút</b>.
    </p>
    <div style="text-align:center;background:#0c0e14;border:1px solid #ff7a29;border-radius:14px;padding:18px;margin:18px 0;">
      <span style="font-family:ui-monospace,SFMono-Regular,Menlo,monospace;font-size:34px;font-weight:800;letter-spacing:10px;color:#ff8a3d;">{$otpCode}</span>
    </div>
    <p style="margin:16px 0 0;font-size:12px;color:#7e869f;line-height:1.5;">
      Tuyệt đối không chia sẻ mã này cho bất kỳ ai. Nếu bạn không yêu cầu đăng ký SuperApp, hãy bỏ qua email này.
    </p>
  </div>
</body>
</html>
HTML;

    // 1. Ưu tiên HTTPS Google Apps Script Gmail Relay nếu đã cấu hình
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
                return ['ok' => true, 'transport' => 'gmail-https-relay'];
            }
        }
        // Nếu relay lỗi thì tiếp tục thử SMTP trực tiếp bên dưới
        $relayErr = $err ?: "HTTP {$code}";
    }

    // 2. Gmail SMTP trực tiếp (465 SSL -> 587 STARTTLS)
    $user = trim((string)($cfg['SMTP_USER'] ?? ''));
    $pass = preg_replace('/\s+/', '', (string)($cfg['SMTP_PASS'] ?? ''));
    $host = trim((string)($cfg['SMTP_HOST'] ?? 'smtp.gmail.com'));

    if ($user === '' || $pass === '') {
        return [
            'ok' => false,
            'error' => 'Server chưa cấu hình SMTP_USER / SMTP_PASS (Gmail App Password) trong config.php hoặc GitHub Secrets.',
        ];
    }

    $res465 = superapp_smtp_send($host, 465, 'ssl', $user, $pass, $fromName, $toEmail, $subject, $html);
    if ($res465['ok']) {
        return ['ok' => true, 'transport' => 'gmail-smtp-465'];
    }

    $res587 = superapp_smtp_send($host, 587, 'starttls', $user, $pass, $fromName, $toEmail, $subject, $html);
    if ($res587['ok']) {
        return ['ok' => true, 'transport' => 'gmail-smtp-587'];
    }

    $detail = $res465['error'] . ' | ' . $res587['error'];
    if (!empty($relayErr)) {
        $detail = "Relay({$relayErr}) | " . $detail;
    }
    return [
        'ok' => false,
        'error' => 'Không gửi được Gmail OTP (' . $detail . '). Nếu x10Hosting chặn cổng SMTP 465/587, hãy điền GMAIL_SCRIPT_URL (gửi qua HTTPS 443).',
    ];
}

function superapp_smtp_read($sock): string {
    $data = '';
    while (!feof($sock)) {
        $line = fgets($sock, 515);
        if ($line === false) {
            break;
        }
        $data .= $line;
        if (strlen($line) >= 4 && $line[3] === ' ') {
            break;
        }
    }
    return $data;
}

function superapp_smtp_cmd($sock, string $cmd, array $expectCodes): array {
    if ($cmd !== '') {
        fwrite($sock, $cmd . "\r\n");
    }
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
            'verify_peer' => true,
            'verify_peer_name' => true,
            'allow_self_signed' => false,
        ],
    ]);

    $remote = ($mode === 'ssl' ? 'ssl://' : 'tcp://') . $host . ':' . $port;
    $sock = @stream_socket_client($remote, $errno, $errstr, 12, STREAM_CLIENT_CONNECT, $ctx);
    if (!$sock) {
        return ['ok' => false, 'error' => "Port {$port}: {$errstr} ({$errno})"];
    }
    stream_set_timeout($sock, 12);

    $step = superapp_smtp_cmd($sock, '', [220]);
    if (!$step['ok']) { fclose($sock); return $step; }

    $step = superapp_smtp_cmd($sock, 'EHLO nexusaivn.site', [250]);
    if (!$step['ok']) { fclose($sock); return $step; }

    if ($mode === 'starttls') {
        $step = superapp_smtp_cmd($sock, 'STARTTLS', [220]);
        if (!$step['ok']) { fclose($sock); return $step; }
        if (!@stream_socket_enable_crypto($sock, true, STREAM_CRYPTO_METHOD_TLS_CLIENT)) {
            fclose($sock);
            return ['ok' => false, 'error' => 'STARTTLS handshake failed'];
        }
        $step = superapp_smtp_cmd($sock, 'EHLO nexusaivn.site', [250]);
        if (!$step['ok']) { fclose($sock); return $step; }
    }

    $step = superapp_smtp_cmd($sock, 'AUTH LOGIN', [334]);
    if (!$step['ok']) { fclose($sock); return $step; }
    $step = superapp_smtp_cmd($sock, base64_encode($user), [334]);
    if (!$step['ok']) { fclose($sock); return $step; }
    $step = superapp_smtp_cmd($sock, base64_encode($pass), [235]);
    if (!$step['ok']) { fclose($sock); return ['ok' => false, 'error' => 'Sai Gmail hoặc App Password: ' . $step['error']]; }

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
