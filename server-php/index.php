<?php
declare(strict_types=1);

header('Content-Type: application/json; charset=UTF-8');
header('Access-Control-Allow-Origin: *');
header('Access-Control-Allow-Methods: GET, POST, OPTIONS');
header('Access-Control-Allow-Headers: Content-Type, Authorization');

if ($_SERVER['REQUEST_METHOD'] === 'OPTIONS') {
    http_response_code(204);
    exit;
}

$cfgPath = __DIR__ . '/config.php';
$cfg = file_exists($cfgPath)
    ? require $cfgPath
    : require __DIR__ . '/config.sample.php';

$dataDir = __DIR__ . '/data';
$uploadDir = __DIR__ . '/uploads';
$cacheDir = __DIR__ . '/cache';
foreach ([$dataDir, "$uploadDir/avatars", "$uploadDir/covers", "$uploadDir/media", $cacheDir] as $dir) {
    if (!is_dir($dir)) {
        @mkdir($dir, 0755, true);
    }
}

$method = $_SERVER['REQUEST_METHOD'];
$route = resolve_route();
$body = json_decode(file_get_contents('php://input') ?: '{}', true);
if (!is_array($body)) {
    $body = [];
}

// ============================================================================
// ZERO-SQLITE FAST PATH FOR LIVE CALL MEDIA RELAY (/calls/sync) — ~0.4ms CPU!
// Khi cuộc gọi đã được chấp nhận (có meta.json trong RAM/cache), xác thực trực tiếp bằng HMAC
// mà KHÔNG mở PDO SQLite, KHÔNG chạy DDL init_db, KHÔNG ghi UPDATE users -> loại bỏ 100% nghẽn khoá DB!
// ============================================================================
if ($method === 'POST' && $route === '/calls/sync') {
    $fastUid = verify_token_uid_stateless($cfg);
    $fastCallId = trim((string)($body['call_id'] ?? ''));
    if ($fastUid !== null && $fastCallId !== '') {
        $fastDir = call_media_dir($cacheDir, $fastCallId);
        $fastMetaFile = "{$fastDir}/meta.json";
        if (file_exists($fastMetaFile)) {
            $fastMeta = json_decode((string)@file_get_contents($fastMetaFile), true);
            if (is_array($fastMeta) && ($fastMeta['status'] ?? '') === 'accepted') {
                handle_call_sync_fast($cacheDir, $fastUid, $fastCallId, $fastMeta, $body);
            }
        }
    }
}

$db = new PDO('sqlite:' . $dataDir . '/superapp.sqlite');
$db->setAttribute(PDO::ATTR_ERRMODE, PDO::ERRMODE_EXCEPTION);
$db->setAttribute(PDO::ATTR_DEFAULT_FETCH_MODE, PDO::FETCH_ASSOC);
$db->exec('PRAGMA journal_mode = WAL; PRAGMA synchronous = NORMAL; PRAGMA foreign_keys = ON;');

init_db($db);

try {
    // ========================================================================
    // PUBLIC HEALTH & AUTH ROUTES
    // ========================================================================
    if ($method === 'GET' && ($route === '/' || $route === '/health')) {
        $usersCount = (int)$db->query('SELECT COUNT(*) FROM users')->fetchColumn();
        $groupsCount = (int)$db->query('SELECT COUNT(*) FROM chats WHERE is_group = 1')->fetchColumn();
        $ctrl = get_app_controls($db);
        respond(200, array_merge([
            'ok' => true,
            'service' => 'SuperApp VN Cloud v2.9 Official (Zero-Lag Jitter Voice + HD Video + SQLite WAL)',
            'auth_mode' => 'instant-phone',
            'users' => $usersCount,
            'groups' => $groupsCount,
            'server_time' => time(),
        ], $ctrl));
    }

    if ($method === 'POST' && $route === '/auth/register') {
        handle_instant_register($db, $cfg, $body);
    }

    if ($method === 'POST' && $route === '/auth/login') {
        handle_login($db, $cfg, $body);
    }

    if (str_starts_with($route, '/auth/')) {
        respond(404, ['ok' => false, 'error' => 'Auth route not found']);
    }

    // ========================================================================
    // ADMIN WEB COMMAND CENTER ROUTES (https://nexusaivn.site/)
    // ========================================================================
    if ($method === 'GET' && $route === '/admin/status') {
        $adminHash = get_setting($db, 'admin_password_hash');
        $ctrl = get_app_controls($db);
        respond(200, array_merge([
            'ok' => true,
            'initialized' => $adminHash !== '',
            'auth_mode' => 'instant-phone',
            'users' => (int)$db->query('SELECT COUNT(*) FROM users')->fetchColumn(),
            'groups' => (int)$db->query('SELECT COUNT(*) FROM chats WHERE is_group = 1')->fetchColumn(),
            'messages' => (int)$db->query('SELECT COUNT(*) FROM messages')->fetchColumn(),
            'posts' => (int)$db->query('SELECT COUNT(*) FROM posts')->fetchColumn(),
        ], $ctrl));
    }

    if ($method === 'POST' && $route === '/admin/setup') {
        $existing = get_setting($db, 'admin_password_hash');
        if ($existing !== '') {
            respond(409, ['ok' => false, 'error' => 'Mật khẩu quản trị đã được thiết lập. Hãy đăng nhập!']);
        }
        $pass = (string)($body['password'] ?? '');
        if (strlen($pass) < 6) {
            respond(400, ['ok' => false, 'error' => 'Mật khẩu quản trị phải dài ít nhất 6 ký tự.']);
        }
        set_setting($db, 'admin_password_hash', password_hash($pass, PASSWORD_BCRYPT));
        respond(200, ['ok' => true, 'admin_token' => make_admin_token($cfg)]);
    }

    if ($method === 'POST' && $route === '/admin/login') {
        $existing = get_setting($db, 'admin_password_hash');
        if ($existing === '') {
            respond(400, ['ok' => false, 'error' => 'Chưa thiết lập mật khẩu quản trị lần đầu.']);
        }
        $pass = (string)($body['password'] ?? '');
        if (!password_verify($pass, $existing)) {
            respond(401, ['ok' => false, 'error' => 'Mật khẩu quản trị không đúng.']);
        }
        respond(200, ['ok' => true, 'admin_token' => make_admin_token($cfg)]);
    }

    if (str_starts_with($route, '/admin/')) {
        require_admin($cfg);

        if ($method === 'GET' && $route === '/admin/dashboard') {
            handle_admin_dashboard($db, $cfg, $dataDir, $uploadDir);
        }
        if ($method === 'POST' && $route === '/admin/settings') {
            handle_admin_save_settings($db, $cfg, $cfgPath, $body);
        }
        if ($method === 'POST' && $route === '/admin/users/create') {
            handle_admin_create_user($db, $body);
        }
        if ($method === 'POST' && $route === '/admin/users/edit') {
            handle_admin_edit_user($db, $body);
        }
        if ($method === 'POST' && $route === '/admin/users/reset-password') {
            handle_admin_reset_password($db, $body);
        }
        if ($method === 'POST' && $route === '/admin/users/toggle-ban') {
            handle_admin_toggle_ban($db, $body);
        }
        if ($method === 'POST' && $route === '/admin/broadcast') {
            handle_admin_broadcast($db, $body);
        }
        if ($method === 'POST' && $route === '/admin/groups/create') {
            handle_admin_create_group($db, $body);
        }
        if ($method === 'GET' && $route === '/admin/messages') {
            handle_admin_list_messages($db, $_GET);
        }
        if ($method === 'POST' && $route === '/admin/messages/delete') {
            $mid = trim((string)($body['message_id'] ?? ''));
            if ($mid === '') respond(400, ['ok' => false, 'error' => 'Thiếu message_id.']);
            $db->prepare('DELETE FROM messages WHERE id = ?')->execute([$mid]);
            respond(200, ['ok' => true, 'message' => 'Đã xoá tin nhắn!']);
        }
        if ($method === 'POST' && $route === '/admin/users/delete') {
            $uid = trim((string)($body['user_id'] ?? ''));
            if ($uid === '' || $uid === 'user_superbot' || $uid === 'user_squad_host') {
                respond(400, ['ok' => false, 'error' => 'Không thể xoá tài khoản hệ thống này.']);
            }
            $db->prepare('DELETE FROM users WHERE id = ?')->execute([$uid]);
            $db->prepare('DELETE FROM chat_members WHERE user_id = ?')->execute([$uid]);
            $db->prepare('DELETE FROM friendships WHERE requester_id = ? OR addressee_id = ?')->execute([$uid, $uid]);
            respond(200, ['ok' => true]);
        }
        if ($method === 'POST' && $route === '/admin/groups/delete') {
            $cid = trim((string)($body['chat_id'] ?? ''));
            if ($cid === '') respond(400, ['ok' => false, 'error' => 'Thiếu chat_id.']);
            $db->prepare('DELETE FROM chats WHERE id = ?')->execute([$cid]);
            $db->prepare('DELETE FROM chat_members WHERE chat_id = ?')->execute([$cid]);
            $db->prepare('DELETE FROM messages WHERE chat_id = ?')->execute([$cid]);
            respond(200, ['ok' => true]);
        }
        if ($method === 'POST' && $route === '/admin/posts/delete') {
            $pid = trim((string)($body['post_id'] ?? ''));
            if ($pid === '') respond(400, ['ok' => false, 'error' => 'Thiếu post_id.']);
            $db->prepare('DELETE FROM posts WHERE id = ?')->execute([$pid]);
            $db->prepare('DELETE FROM post_likes WHERE post_id = ?')->execute([$pid]);
            $db->prepare('DELETE FROM post_comments WHERE post_id = ?')->execute([$pid]);
            respond(200, ['ok' => true]);
        }
        if ($method === 'POST' && $route === '/admin/tiktok-comments/delete') {
            $cid = trim((string)($body['comment_id'] ?? ''));
            if ($cid === '') respond(400, ['ok' => false, 'error' => 'Thiếu comment_id.']);
            $db->prepare('DELETE FROM tiktok_comments WHERE id = ?')->execute([$cid]);
            respond(200, ['ok' => true]);
        }
        if ($method === 'POST' && $route === '/admin/clear-tiktok-cache') {
            foreach (glob($cacheDir . '/*.json') ?: [] as $f) {
                @unlink($f);
            }
            respond(200, ['ok' => true, 'message' => 'Đã xoá sạch bộ nhớ đệm TikTok trên server!']);
        }
        respond(404, ['ok' => false, 'error' => 'Admin route not found']);
    }

    // ========================================================================
    // TIKTOK LIVE FEED / SEARCH / RESOLVE / COMMENTS
    // ========================================================================
    if ($method === 'GET' && $route === '/tiktok/feed') {
        $region = preg_replace('/[^A-Z]/', '', strtoupper((string)($_GET['region'] ?? 'VN'))) ?: 'VN';
        $count = max(5, min(20, (int)($_GET['count'] ?? 20)));
        $cursor = max(0, (int)($_GET['cursor'] ?? 0));
        handle_tiktok_feed($cacheDir, $region, $count, $cursor);
    }

    if ($method === 'GET' && $route === '/tiktok/search') {
        $q = trim((string)($_GET['q'] ?? ''));
        $count = max(5, min(25, (int)($_GET['count'] ?? 20)));
        $cursor = max(0, (int)($_GET['cursor'] ?? 0));
        handle_tiktok_search($cacheDir, $q, $count, $cursor);
    }

    if ($method === 'POST' && $route === '/tiktok/resolve') {
        $url = trim((string)($body['url'] ?? ''));
        handle_tiktok_resolve($url);
    }

    if ($method === 'GET' && $route === '/tiktok/comments') {
        $videoId = trim((string)($_GET['video_id'] ?? ''));
        handle_get_tiktok_comments($db, $videoId);
    }

    if ($method === 'POST' && $route === '/tiktok/comments') {
        $optUser = try_auth($db, $cfg);
        handle_post_tiktok_comment($db, $optUser, $body);
    }

    // ========================================================================
    // AUTHENTICATED APP ROUTES
    // ========================================================================
    $user = require_auth($db, $cfg);

    if ($method === 'GET' && $route === '/me') {
        respond(200, ['ok' => true, 'user' => format_user($db, $user)]);
    }

    if ($method === 'POST' && $route === '/me/profile') {
        handle_update_profile($db, $user, $body);
    }

    if ($method === 'POST' && $route === '/me/avatar') {
        handle_upload_profile_image($db, $cfg, $uploadDir, $user, $body, 'avatar');
    }

    if ($method === 'POST' && $route === '/me/cover') {
        handle_upload_profile_image($db, $cfg, $uploadDir, $user, $body, 'cover');
    }

    if ($method === 'GET' && $route === '/users/search') {
        $q = trim((string)($_GET['q'] ?? ''));
        handle_search_users($db, $user, $q);
    }

    if ($method === 'GET' && $route === '/friends') {
        handle_get_friends($db, $user);
    }

    if ($method === 'POST' && $route === '/friends/request') {
        handle_friend_request($db, $user, $body);
    }

    if ($method === 'POST' && $route === '/friends/respond') {
        handle_friend_respond($db, $user, $body);
    }

    if ($method === 'GET' && $route === '/chats') {
        handle_list_chats($db, $user);
    }

    if ($method === 'POST' && $route === '/chats/dm') {
        handle_create_dm($db, $user, $body);
    }

    if ($method === 'POST' && $route === '/chats/group') {
        handle_create_group($db, $user, $body);
    }

    if ($method === 'POST' && $route === '/chats/add-member') {
        handle_add_group_member($db, $user, $body);
    }

    if ($method === 'GET' && $route === '/chats/messages') {
        $chatId = trim((string)($_GET['chat_id'] ?? ''));
        $since = (int)($_GET['since_ts'] ?? 0);
        handle_get_messages($db, $user, $chatId, $since);
    }

    if ($method === 'POST' && $route === '/chats/messages') {
        handle_send_message($db, $cfg, $uploadDir, $user, $body);
    }

    if ($method === 'POST' && $route === '/chats/react') {
        handle_react_message($db, $user, $body);
    }

    if ($method === 'GET' && $route === '/feed/posts') {
        handle_get_posts($db, $user);
    }

    if ($method === 'POST' && $route === '/feed/posts') {
        handle_create_post($db, $cfg, $uploadDir, $user, $body);
    }

    if ($method === 'POST' && $route === '/feed/like') {
        handle_toggle_post_like($db, $user, $body);
    }

    if ($method === 'GET' && $route === '/feed/comments') {
        $postId = trim((string)($_GET['post_id'] ?? ''));
        handle_get_post_comments($db, $postId);
    }

    if ($method === 'POST' && $route === '/feed/comment') {
        handle_add_post_comment($db, $user, $body);
    }

    if ($method === 'POST' && $route === '/calls/signal') {
        handle_call_signal($db, $cacheDir, $user, $body);
    }

    if ($method === 'GET' && $route === '/calls/poll') {
        handle_call_poll($db, $user);
    }

    if ($method === 'POST' && $route === '/calls/sync') {
        handle_call_sync($db, $cacheDir, $user, $body);
    }

    respond(404, ['ok' => false, 'error' => "Route not found: {$method} {$route}"]);
} catch (Throwable $e) {
    respond(500, ['ok' => false, 'error' => 'Lỗi máy chủ: ' . $e->getMessage()]);
}

// ============================================================================
// DATABASE INITIALIZATION
// ============================================================================

function init_db(PDO $db): void {
    global $dataDir;
    $baseDataDir = $dataDir ?? (__DIR__ . '/data');
    $stampFile = $baseDataDir . '/.schema_v29.stamp';
    if (file_exists($stampFile) && file_exists($baseDataDir . '/superapp.sqlite')) {
        return;
    }

    $db->exec("
        CREATE TABLE IF NOT EXISTS settings (
            key TEXT PRIMARY KEY,
            value TEXT NOT NULL
        );

        CREATE TABLE IF NOT EXISTS users (
            id TEXT PRIMARY KEY,
            phone TEXT NOT NULL DEFAULT '',
            email TEXT UNIQUE NOT NULL,
            username TEXT UNIQUE NOT NULL,
            display_name TEXT NOT NULL,
            password_hash TEXT NOT NULL,
            avatar_url TEXT NOT NULL DEFAULT '',
            cover_url TEXT NOT NULL DEFAULT '',
            bio TEXT NOT NULL DEFAULT 'Đang dùng SuperApp VN 🚀',
            status_text TEXT NOT NULL DEFAULT 'Đang rảnh',
            last_seen INTEGER NOT NULL,
            created_at INTEGER NOT NULL
        );

        CREATE TABLE IF NOT EXISTS friendships (
            id TEXT PRIMARY KEY,
            requester_id TEXT NOT NULL,
            addressee_id TEXT NOT NULL,
            status TEXT NOT NULL,
            created_at INTEGER NOT NULL,
            UNIQUE(requester_id, addressee_id)
        );

        CREATE TABLE IF NOT EXISTS chats (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            description TEXT NOT NULL DEFAULT '',
            avatar_url TEXT NOT NULL DEFAULT '',
            avatar_symbol TEXT NOT NULL DEFAULT 'person.2.fill',
            is_group INTEGER NOT NULL DEFAULT 0,
            is_voice_squad INTEGER NOT NULL DEFAULT 0,
            creator_id TEXT NOT NULL,
            created_at INTEGER NOT NULL
        );

        CREATE TABLE IF NOT EXISTS chat_members (
            chat_id TEXT NOT NULL,
            user_id TEXT NOT NULL,
            role TEXT NOT NULL DEFAULT 'member',
            joined_at INTEGER NOT NULL,
            PRIMARY KEY (chat_id, user_id)
        );

        CREATE TABLE IF NOT EXISTS messages (
            id TEXT PRIMARY KEY,
            chat_id TEXT NOT NULL,
            sender_id TEXT NOT NULL,
            content TEXT NOT NULL,
            image_url TEXT NOT NULL DEFAULT '',
            reactions_json TEXT NOT NULL DEFAULT '{}',
            created_at INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_msg_chat_ts ON messages(chat_id, created_at);

        CREATE TABLE IF NOT EXISTS posts (
            id TEXT PRIMARY KEY,
            author_id TEXT NOT NULL,
            content TEXT NOT NULL,
            image_url TEXT NOT NULL DEFAULT '',
            created_at INTEGER NOT NULL
        );

        CREATE TABLE IF NOT EXISTS post_likes (
            post_id TEXT NOT NULL,
            user_id TEXT NOT NULL,
            PRIMARY KEY (post_id, user_id)
        );

        CREATE TABLE IF NOT EXISTS post_comments (
            id TEXT PRIMARY KEY,
            post_id TEXT NOT NULL,
            author_id TEXT NOT NULL,
            content TEXT NOT NULL,
            created_at INTEGER NOT NULL
        );

        CREATE TABLE IF NOT EXISTS tiktok_comments (
            id TEXT PRIMARY KEY,
            video_id TEXT NOT NULL,
            author_name TEXT NOT NULL,
            author_username TEXT NOT NULL,
            author_avatar TEXT NOT NULL DEFAULT '',
            content TEXT NOT NULL,
            likes_count INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL
        );
        CREATE INDEX IF NOT EXISTS idx_tt_cmt_vid ON tiktok_comments(video_id, created_at);

        CREATE TABLE IF NOT EXISTS call_signals (
            id TEXT PRIMARY KEY,
            caller_id TEXT NOT NULL,
            callee_id TEXT NOT NULL,
            chat_id TEXT NOT NULL DEFAULT '',
            is_video INTEGER NOT NULL DEFAULT 0,
            is_gaming_mode INTEGER NOT NULL DEFAULT 0,
            status TEXT NOT NULL,
            answered_at INTEGER NOT NULL DEFAULT 0,
            answered_by TEXT NOT NULL DEFAULT '',
            updated_at INTEGER NOT NULL
        );
    ");

    // Di trú an toàn cột phone và is_banned cho cơ sở dữ liệu cũ trên hosting mà không mất dữ liệu
    $cols = $db->query('PRAGMA table_info(users)')->fetchAll();
    $hasPhoneCol = false;
    $hasBannedCol = false;
    foreach ($cols as $col) {
        $cname = (string)($col['name'] ?? '');
        if ($cname === 'phone') $hasPhoneCol = true;
        if ($cname === 'is_banned') $hasBannedCol = true;
    }
    if (!$hasPhoneCol) {
        $db->exec("ALTER TABLE users ADD COLUMN phone TEXT NOT NULL DEFAULT ''");
    }
    if (!$hasBannedCol) {
        $db->exec('ALTER TABLE users ADD COLUMN is_banned INTEGER NOT NULL DEFAULT 0');
    }
    $db->exec('CREATE INDEX IF NOT EXISTS idx_users_phone ON users(phone)');

    // Di trú an toàn cột answered_at & answered_by cho bảng call_signals
    $callCols = $db->query('PRAGMA table_info(call_signals)')->fetchAll();
    $hasAnsweredAt = false;
    $hasAnsweredBy = false;
    foreach ($callCols as $col) {
        $cname = (string)($col['name'] ?? '');
        if ($cname === 'answered_at') $hasAnsweredAt = true;
        if ($cname === 'answered_by') $hasAnsweredBy = true;
    }
    if (!$hasAnsweredAt) {
        $db->exec('ALTER TABLE call_signals ADD COLUMN answered_at INTEGER NOT NULL DEFAULT 0');
    }
    if (!$hasAnsweredBy) {
        $db->exec("ALTER TABLE call_signals ADD COLUMN answered_by TEXT NOT NULL DEFAULT ''");
    }

    $botCount = (int)$db->query("SELECT COUNT(*) FROM users WHERE id = 'user_superbot'")->fetchColumn();
    if ($botCount === 0) {
        $now = time();
        $stmt = $db->prepare('INSERT OR IGNORE INTO users (id, phone, email, username, display_name, password_hash, bio, status_text, last_seen, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)');
        $stmt->execute(['user_superbot', '0900000001', 'bot@superapp.vn', 'superapp_vn', 'SuperApp Official', password_hash(bin2hex(random_bytes(16)), PASSWORD_BCRYPT), 'Trợ lý cộng đồng SuperApp VN · Rust Core v2.4', 'Luôn trực tuyến', $now, $now]);
        $stmt->execute(['user_squad_host', '0900000002', 'squad@superapp.vn', 'minh_carry', 'Minh Carry 5v5', password_hash(bin2hex(random_bytes(16)), PASSWORD_BCRYPT), 'Chuyên leo rank Liên Quân / PUBG · Gaming Voice 20kbps', 'Đang leo Rank 🎮', $now, $now]);

        $db->prepare('INSERT OR IGNORE INTO chats (id, name, description, avatar_symbol, is_group, is_voice_squad, creator_id, created_at) VALUES (?, ?, ?, ?, 1, 1, ?, ?)')
            ->execute(['squad-global', 'Squad Leo Rank 5v5 (Cộng đồng)', 'Phòng Gaming Voice chống lag Android & iPhone', 'gamecontroller.fill', 'user_squad_host', $now]);
        $db->prepare('INSERT OR IGNORE INTO chat_members (chat_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)')
            ->execute(['squad-global', 'user_squad_host', 'admin', $now]);
        $db->prepare('INSERT OR IGNORE INTO chat_members (chat_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)')
            ->execute(['squad-global', 'user_superbot', 'member', $now]);

        $db->prepare('INSERT OR IGNORE INTO messages (id, chat_id, sender_id, content, created_at) VALUES (?, ?, ?, ?, ?)')
            ->execute(['welcome-msg-1', 'squad-global', 'user_squad_host', 'Chào mừng anh em vào Squad Leo Rank! Dùng chung Android & iPhone gọi Voice 20kbps cực mượt 🎮', $now - 120]);

        $db->prepare('INSERT OR IGNORE INTO posts (id, author_id, content, created_at) VALUES (?, ?, ?, ?)')
            ->execute(['post-welcome-1', 'user_superbot', 'Chào mừng đến với SuperApp VN v2.4! Đồng bộ 100% Android + iPhone, lõi Rust Core mạnh mẽ, tạo tài khoản ngay bằng SĐT không cần OTP 🚀🔥', $now - 300]);
    }
    @file_put_contents($stampFile, (string)time());
}

function get_setting(PDO $db, string $key): string {
    $stmt = $db->prepare('SELECT value FROM settings WHERE key = ?');
    $stmt->execute([$key]);
    $row = $stmt->fetch();
    return $row ? (string)$row['value'] : '';
}

function set_setting(PDO $db, string $key, string $val): void {
    $db->prepare('INSERT INTO settings (key, value) VALUES (?, ?) ON CONFLICT(key) DO UPDATE SET value = excluded.value')
        ->execute([$key, $val]);
}

function normalize_phone_vn(string $raw): string {
    $digits = preg_replace('/\D+/', '', trim($raw));
    if ($digits === null) return '';
    if (str_starts_with($digits, '84') && strlen($digits) >= 10 && strlen($digits) <= 12) {
        $digits = '0' . substr($digits, 2);
    }
    return $digits;
}

function get_app_controls(PDO $db): array {
    $ver = get_setting($db, 'app_version');
    $apk = get_setting($db, 'apk_url');
    $ipa = get_setting($db, 'ipa_url');
    $defaultApk = 'https://nexusaivn.site/downloads/SuperApp-VN-Android-v2.9.0.apk';
    $defaultIpa = 'https://nexusaivn.site/downloads/SuperApp-VN-v2.9.0.ipa';

    if (str_contains($apk, 'github.com/tuandatz262-byte/super-app-ios/releases/download/')
        || str_contains($apk, 'nexusaivn.site/downloads/SuperApp-VN-Android-v2.6.0.apk')
        || str_contains($apk, 'nexusaivn.site/downloads/SuperApp-VN-Android-v2.7.0.apk')
        || str_contains($apk, 'nexusaivn.site/downloads/SuperApp-VN-Android-v2.8.0.apk')) {
        $apk = $defaultApk;
        if (in_array($ver, ['2.4.0', '2.5.0', '2.6.0', '2.7.0', '2.8.0'], true)) $ver = '2.9.0';
    }
    if (str_contains($ipa, 'github.com/tuandatz262-byte/super-app-ios/releases/download/')
        || str_contains($ipa, 'nexusaivn.site/downloads/SuperApp-VN-v2.6.0.ipa')
        || str_contains($ipa, 'nexusaivn.site/downloads/SuperApp-VN-v2.7.0.ipa')
        || str_contains($ipa, 'nexusaivn.site/downloads/SuperApp-VN-v2.8.0.ipa')) {
        $ipa = $defaultIpa;
        if (in_array($ver, ['2.4.0', '2.5.0', '2.6.0', '2.7.0', '2.8.0'], true)) $ver = '2.9.0';
    }
    return [
        'maintenance_mode' => get_setting($db, 'maintenance_mode') === '1',
        'maintenance_message' => get_setting($db, 'maintenance_message') ?: 'Hệ thống đang bảo trì nâng cấp, vui lòng quay lại sau ít phút!',
        'allow_registration' => get_setting($db, 'allow_registration') !== '0',
        'app_version' => $ver ?: '2.9.0',
        'apk_url' => $apk ?: $defaultApk,
        'ipa_url' => $ipa ?: $defaultIpa,
    ];
}

// ============================================================================
// ADMIN HANDLERS (v2.4 FULL COMMAND CENTER)
// ============================================================================

function handle_admin_dashboard(PDO $db, array $cfg, string $dataDir, string $uploadDir): void {
    $cutoff = time() - 300;
    $users = $db->query('
        SELECT u.id, u.phone, u.email, u.username, u.display_name, u.avatar_url, u.bio, u.status_text, u.is_banned, u.last_seen, u.created_at,
               (SELECT COUNT(*) FROM posts p WHERE p.author_id = u.id) AS posts_count,
               (SELECT COUNT(*) FROM messages m WHERE m.sender_id = u.id) AS messages_count
        FROM users u ORDER BY u.created_at DESC LIMIT 200
    ')->fetchAll();
    $groups = $db->query('
        SELECT c.id, c.name, c.description, c.is_voice_squad, c.created_at,
               (SELECT COUNT(*) FROM chat_members cm WHERE cm.chat_id = c.id) AS member_count,
               (SELECT COUNT(*) FROM messages m WHERE m.chat_id = c.id) AS message_count
        FROM chats c WHERE c.is_group = 1 ORDER BY c.created_at DESC LIMIT 60
    ')->fetchAll();
    $posts = $db->query('
        SELECT p.id, p.content, p.image_url, p.created_at, u.display_name, u.username,
               (SELECT COUNT(*) FROM post_likes pl WHERE pl.post_id = p.id) AS likes_count,
               (SELECT COUNT(*) FROM post_comments pc WHERE pc.post_id = p.id) AS comments_count
        FROM posts p INNER JOIN users u ON u.id = p.author_id ORDER BY p.created_at DESC LIMIT 60
    ')->fetchAll();
    $tiktokComments = $db->query('
        SELECT id, video_id, author_name, author_username, content, likes_count, created_at
        FROM tiktok_comments ORDER BY created_at DESC LIMIT 60
    ')->fetchAll();
    $messages = $db->query('
        SELECT m.id, m.chat_id, m.content, m.image_url, m.created_at,
               COALESCE(c.name, m.chat_id) AS chat_name,
               COALESCE(u.display_name, m.sender_id) AS sender_name,
               COALESCE(u.username, "") AS sender_username
        FROM messages m
        LEFT JOIN chats c ON c.id = m.chat_id
        LEFT JOIN users u ON u.id = m.sender_id
        ORDER BY m.created_at DESC LIMIT 80
    ')->fetchAll();

    $dbFile = $dataDir . '/superapp.sqlite';
    $dbKb = file_exists($dbFile) ? (int)ceil(((int)filesize($dbFile)) / 1024) : 0;
    $uploadCount = 0;
    foreach (['avatars', 'covers', 'media'] as $sub) {
        $uploadCount += count(glob($uploadDir . '/' . $sub . '/*') ?: []);
    }

    $totalUsers = (int)$db->query('SELECT COUNT(*) FROM users')->fetchColumn();
    $onlineCnt = (int)$db->query("SELECT COUNT(*) FROM users WHERE is_banned = 0 AND last_seen >= {$cutoff}")->fetchColumn();
    $bannedCnt = (int)$db->query('SELECT COUNT(*) FROM users WHERE is_banned = 1')->fetchColumn();
    $groupsCnt = (int)$db->query('SELECT COUNT(*) FROM chats WHERE is_group = 1')->fetchColumn();
    $msgCnt = (int)$db->query('SELECT COUNT(*) FROM messages')->fetchColumn();
    $postsCnt = (int)$db->query('SELECT COUNT(*) FROM posts')->fetchColumn();
    $ttCmtCnt = (int)$db->query('SELECT COUNT(*) FROM tiktok_comments')->fetchColumn();

    respond(200, [
        'ok' => true,
        'stats' => [
            'users' => $totalUsers,
            'online' => $onlineCnt,
            'banned' => $bannedCnt,
            'groups' => $groupsCnt,
            'messages' => $msgCnt,
            'posts' => $postsCnt,
            'tiktok_comments' => $ttCmtCnt,
        ],
        'storage' => [
            'db_size_kb' => $dbKb,
            'uploads_count' => $uploadCount,
        ],
        'settings' => get_app_controls($db),
        'users' => $users,
        'groups' => $groups,
        'messages' => $messages,
        'posts' => $posts,
        'tiktok_comments' => $tiktokComments,
    ]);
}

function handle_admin_create_user(PDO $db, array $body): void {
    $phone = normalize_phone_vn((string)($body['phone'] ?? ''));
    $username = ltrim(strtolower(trim((string)($body['username'] ?? ''))), '@');
    $displayName = trim((string)($body['display_name'] ?? ''));
    $password = (string)($body['password'] ?? '');

    if (strlen($phone) < 9 || strlen($phone) > 12) {
        respond(400, ['ok' => false, 'error' => 'Số điện thoại phải từ 9–11 chữ số.']);
    }
    if (!preg_match('/^[a-z0-9_.]{3,24}$/', $username)) {
        respond(400, ['ok' => false, 'error' => 'Username @ chỉ gồm chữ thường, số, _ hoặc . (3–24 ký tự).']);
    }
    if (strlen($password) < 6) {
        respond(400, ['ok' => false, 'error' => 'Mật khẩu phải ít nhất 6 ký tự.']);
    }
    if (mb_strlen($displayName) < 2) {
        $displayName = $username;
    }

    $synthEmail = $phone . '@phone.superapp.vn';
    $chk = $db->prepare('SELECT id FROM users WHERE phone = ? OR email = ? OR username = ?');
    $chk->execute([$phone, $synthEmail, $username]);
    if ($chk->fetch()) {
        respond(409, ['ok' => false, 'error' => 'Số điện thoại hoặc @username này đã tồn tại trên hệ thống!']);
    }

    $uid = 'u_' . bin2hex(random_bytes(8));
    $now = time();
    $db->prepare('INSERT INTO users (id, phone, email, username, display_name, password_hash, last_seen, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?)')
        ->execute([$uid, $phone, $synthEmail, $username, $displayName, password_hash($password, PASSWORD_BCRYPT), $now, $now]);
    $db->prepare('INSERT OR IGNORE INTO chat_members (chat_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)')
        ->execute(['squad-global', $uid, 'member', $now]);
    $db->prepare('INSERT OR IGNORE INTO friendships (id, requester_id, addressee_id, status, created_at) VALUES (?, ?, ?, ?, ?)')
        ->execute(['fr_' . bin2hex(random_bytes(6)), 'user_superbot', $uid, 'accepted', $now]);

    $stmt = $db->prepare('SELECT * FROM users WHERE id = ?');
    $stmt->execute([$uid]);
    respond(200, ['ok' => true, 'message' => "Đã tạo tài khoản @{$username} thành công!", 'user' => format_user($db, $stmt->fetch())]);
}

function handle_admin_edit_user(PDO $db, array $body): void {
    $uid = trim((string)($body['user_id'] ?? ''));
    if ($uid === '') {
        respond(400, ['ok' => false, 'error' => 'Thiếu user_id.']);
    }
    $stmt = $db->prepare('SELECT * FROM users WHERE id = ?');
    $stmt->execute([$uid]);
    $existing = $stmt->fetch();
    if (!$existing) {
        respond(404, ['ok' => false, 'error' => 'Không tìm thấy tài khoản này.']);
    }

    $displayName = trim((string)($body['display_name'] ?? $existing['display_name']));
    $username = ltrim(strtolower(trim((string)($body['username'] ?? $existing['username']))), '@');
    $phone = isset($body['phone']) && trim((string)$body['phone']) !== ''
        ? normalize_phone_vn((string)$body['phone'])
        : (string)$existing['phone'];
    $bio = trim((string)($body['bio'] ?? $existing['bio']));
    $statusText = trim((string)($body['status_text'] ?? $existing['status_text']));

    if ($displayName === '') {
        respond(400, ['ok' => false, 'error' => 'Tên hiển thị không được để trống.']);
    }
    if (!preg_match('/^[a-z0-9_.]{3,24}$/', $username)) {
        respond(400, ['ok' => false, 'error' => 'Username @ chỉ gồm chữ thường, số, _ hoặc . (3–24 ký tự).']);
    }
    $chkU = $db->prepare('SELECT id FROM users WHERE username = ? AND id != ?');
    $chkU->execute([$username, $uid]);
    if ($chkU->fetch()) {
        respond(409, ['ok' => false, 'error' => "Username @{$username} đã có người dùng khác sở hữu."]);
    }
    if ($phone !== '') {
        if (strlen($phone) < 9 || strlen($phone) > 12) {
            respond(400, ['ok' => false, 'error' => 'Số điện thoại phải từ 9–11 chữ số.']);
        }
        $chkP = $db->prepare('SELECT id FROM users WHERE phone = ? AND id != ?');
        $chkP->execute([$phone, $uid]);
        if ($chkP->fetch()) {
            respond(409, ['ok' => false, 'error' => "Số điện thoại {$phone} đã thuộc tài khoản khác."]);
        }
    }

    $email = $phone !== '' ? ($phone . '@phone.superapp.vn') : (string)$existing['email'];
    $db->prepare('UPDATE users SET display_name = ?, username = ?, phone = ?, email = ?, bio = ?, status_text = ? WHERE id = ?')
        ->execute([$displayName, $username, $phone, $email, mb_substr($bio, 0, 200), mb_substr($statusText, 0, 60), $uid]);

    $stmt2 = $db->prepare('SELECT * FROM users WHERE id = ?');
    $stmt2->execute([$uid]);
    respond(200, ['ok' => true, 'message' => "Đã cập nhật hồ sơ @{$username} thành công!", 'user' => format_user($db, $stmt2->fetch())]);
}

function handle_admin_create_group(PDO $db, array $body): void {
    $name = trim((string)($body['name'] ?? ''));
    $desc = trim((string)($body['description'] ?? 'Nhóm chính thức từ Quản trị viên SuperApp VN'));
    $isVoice = !empty($body['is_voice_squad']) ? 1 : 0;
    if (mb_strlen($name) < 2) {
        respond(400, ['ok' => false, 'error' => 'Tên nhóm phải có ít nhất 2 ký tự.']);
    }
    $chatId = 'grp_adm_' . bin2hex(random_bytes(5));
    $now = time();
    $symbol = $isVoice ? 'gamecontroller.fill' : 'person.3.fill';

    $db->prepare('INSERT INTO chats (id, name, description, avatar_symbol, is_group, is_voice_squad, creator_id, created_at) VALUES (?, ?, ?, ?, 1, ?, ?, ?)')
        ->execute([$chatId, mb_substr($name, 0, 60), mb_substr($desc, 0, 180), $symbol, $isVoice, 'user_superbot', $now]);

    // Tự động mời toàn bộ thành viên đang hoạt động vào nhóm mới tạo từ Trung tâm Quản trị
    $allUsers = $db->query('SELECT id FROM users WHERE is_banned = 0 LIMIT 300')->fetchAll();
    $insMem = $db->prepare('INSERT OR IGNORE INTO chat_members (chat_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)');
    foreach ($allUsers as $u) {
        $insMem->execute([$chatId, (string)$u['id'], $u['id'] === 'user_superbot' ? 'admin' : 'member', $now]);
    }
    $db->prepare('INSERT INTO messages (id, chat_id, sender_id, content, created_at) VALUES (?, ?, ?, ?, ?)')
        ->execute(['msg_grp_' . bin2hex(random_bytes(5)), $chatId, 'user_superbot', "Chào mừng anh em đến với nhóm {$name}!", $now]);

    respond(200, [
        'ok' => true,
        'message' => "Đã tạo nhóm \"{$name}\" và thêm thành viên!",
        'group' => ['id' => $chatId, 'name' => $name, 'description' => $desc, 'is_voice_squad' => $isVoice],
    ]);
}

function handle_admin_list_messages(PDO $db, array $query): void {
    $chatId = trim((string)($query['chat_id'] ?? ''));
    if ($chatId !== '') {
        $stmt = $db->prepare('
            SELECT m.id, m.chat_id, m.content, m.image_url, m.created_at,
                   COALESCE(c.name, m.chat_id) AS chat_name,
                   COALESCE(u.display_name, m.sender_id) AS sender_name,
                   COALESCE(u.username, "") AS sender_username
            FROM messages m
            LEFT JOIN chats c ON c.id = m.chat_id
            LEFT JOIN users u ON u.id = m.sender_id
            WHERE m.chat_id = ?
            ORDER BY m.created_at DESC LIMIT 80
        ');
        $stmt->execute([$chatId]);
        $rows = $stmt->fetchAll();
    } else {
        $rows = $db->query('
            SELECT m.id, m.chat_id, m.content, m.image_url, m.created_at,
                   COALESCE(c.name, m.chat_id) AS chat_name,
                   COALESCE(u.display_name, m.sender_id) AS sender_name,
                   COALESCE(u.username, "") AS sender_username
            FROM messages m
            LEFT JOIN chats c ON c.id = m.chat_id
            LEFT JOIN users u ON u.id = m.sender_id
            ORDER BY m.created_at DESC LIMIT 80
        ')->fetchAll();
    }
    respond(200, ['ok' => true, 'messages' => $rows]);
}

function handle_admin_reset_password(PDO $db, array $body): void {
    $uid = trim((string)($body['user_id'] ?? ''));
    $newPass = (string)($body['new_password'] ?? '');
    if ($uid === '' || $uid === 'user_superbot') {
        respond(400, ['ok' => false, 'error' => 'Không thể đổi mật khẩu tài khoản hệ thống.']);
    }
    if (strlen($newPass) < 6) {
        respond(400, ['ok' => false, 'error' => 'Mật khẩu mới phải có ít nhất 6 ký tự.']);
    }
    $stmt = $db->prepare('UPDATE users SET password_hash = ? WHERE id = ?');
    $stmt->execute([password_hash($newPass, PASSWORD_BCRYPT), $uid]);
    if ($stmt->rowCount() === 0) {
        respond(404, ['ok' => false, 'error' => 'Không tìm thấy thành viên này.']);
    }
    respond(200, ['ok' => true, 'message' => 'Đã đặt lại mật khẩu mới thành công!']);
}

function handle_admin_toggle_ban(PDO $db, array $body): void {
    $uid = trim((string)($body['user_id'] ?? ''));
    if ($uid === '' || $uid === 'user_superbot' || $uid === 'user_squad_host') {
        respond(400, ['ok' => false, 'error' => 'Không thể khoá tài khoản hệ thống.']);
    }
    $stmt = $db->prepare('SELECT is_banned, username FROM users WHERE id = ?');
    $stmt->execute([$uid]);
    $row = $stmt->fetch();
    if (!$row) {
        respond(404, ['ok' => false, 'error' => 'Không tìm thấy thành viên.']);
    }
    $next = ((int)$row['is_banned'] === 1) ? 0 : 1;
    $db->prepare('UPDATE users SET is_banned = ?, status_text = ? WHERE id = ?')
        ->execute([$next, $next ? 'Đã bị khoá' : 'Đang rảnh', $uid]);
    respond(200, [
        'ok' => true,
        'is_banned' => $next === 1,
        'message' => $next ? "Đã khoá tài khoản @{$row['username']}." : "Đã mở khoá tài khoản @{$row['username']}.",
    ]);
}

function handle_admin_broadcast(PDO $db, array $body): void {
    $target = trim((string)($body['target'] ?? 'both'));
    $content = trim((string)($body['content'] ?? ''));
    if ($content === '') {
        respond(400, ['ok' => false, 'error' => 'Vui lòng nhập nội dung thông báo hệ thống.']);
    }
    $now = time();
    if ($target === 'chat' || $target === 'both') {
        $db->prepare('INSERT INTO messages (id, chat_id, sender_id, content, created_at) VALUES (?, ?, ?, ?, ?)')
            ->execute(['msg_sys_' . bin2hex(random_bytes(6)), 'squad-global', 'user_superbot', '📢 [THÔNG BÁO HỆ THỐNG] ' . $content, $now]);
    }
    if ($target === 'feed' || $target === 'both') {
        $db->prepare('INSERT INTO posts (id, author_id, content, created_at) VALUES (?, ?, ?, ?)')
            ->execute(['post_sys_' . bin2hex(random_bytes(6)), 'user_superbot', '📢 ' . $content, $now]);
    }
    respond(200, ['ok' => true, 'message' => 'Đã phát thông báo hệ thống tới toàn bộ máy Android & iPhone!']);
}

function handle_admin_save_settings(PDO $db, array $cfg, string $cfgPath, array $body): void {
    $newCfg = $cfg;
    if (empty($newCfg['APP_SECRET']) || str_contains((string)$newCfg['APP_SECRET'], 'CHANGE_ME')) {
        $newCfg['APP_SECRET'] = bin2hex(random_bytes(32));
        $phpCode = "<?php\nreturn " . var_export($newCfg, true) . ";\n";
        @file_put_contents($cfgPath, $phpCode);
    }

    if (array_key_exists('maintenance_mode', $body)) {
        set_setting($db, 'maintenance_mode', !empty($body['maintenance_mode']) ? '1' : '0');
    }
    if (array_key_exists('maintenance_message', $body)) {
        set_setting($db, 'maintenance_message', trim((string)$body['maintenance_message']));
    }
    if (array_key_exists('allow_registration', $body)) {
        set_setting($db, 'allow_registration', !empty($body['allow_registration']) ? '1' : '0');
    }
    if (array_key_exists('app_version', $body) && trim((string)$body['app_version']) !== '') {
        set_setting($db, 'app_version', trim((string)$body['app_version']));
    }
    if (array_key_exists('apk_url', $body) && trim((string)$body['apk_url']) !== '') {
        set_setting($db, 'apk_url', trim((string)$body['apk_url']));
    }
    if (array_key_exists('ipa_url', $body) && trim((string)$body['ipa_url']) !== '') {
        set_setting($db, 'ipa_url', trim((string)$body['ipa_url']));
    }

    if (!empty($body['new_admin_password'])) {
        $np = (string)$body['new_admin_password'];
        if (strlen($np) < 6) {
            respond(400, ['ok' => false, 'error' => 'Mật khẩu quản trị mới phải dài ít nhất 6 ký tự.']);
        }
        set_setting($db, 'admin_password_hash', password_hash($np, PASSWORD_BCRYPT));
    }

    respond(200, ['ok' => true, 'message' => 'Đã lưu toàn bộ cấu hình điều khiển SuperApp!', 'settings' => get_app_controls($db)]);
}

// ============================================================================
// INSTANT PHONE AUTH HANDLERS (NO OTP REQUIRED)
// ============================================================================

function handle_instant_register(PDO $db, array $cfg, array $body): void {
    $ctrl = get_app_controls($db);
    if ($ctrl['maintenance_mode']) {
        respond(503, ['ok' => false, 'error' => $ctrl['maintenance_message']]);
    }
    if (!$ctrl['allow_registration']) {
        respond(403, ['ok' => false, 'error' => 'Quản trị viên đang tạm đóng tính năng tự đăng ký tài khoản mới.']);
    }

    $phone = normalize_phone_vn((string)($body['phone'] ?? ''));
    $rawUser = strtolower(trim((string)($body['username'] ?? '')));
    $username = ltrim($rawUser, '@');
    $displayName = trim((string)($body['display_name'] ?? ''));
    $password = (string)($body['password'] ?? '');

    if (strlen($phone) < 9 || strlen($phone) > 12) {
        respond(400, ['ok' => false, 'error' => 'Số điện thoại không hợp lệ (nhập đủ 9–11 chữ số, VD: 0912345678).']);
    }
    if (!preg_match('/^[a-z0-9_.]{3,24}$/', $username)) {
        respond(400, ['ok' => false, 'error' => 'Username @ phải dài 3–24 ký tự (chữ thường, số, dấu _ hoặc .).']);
    }
    if (mb_strlen($displayName) < 2) {
        $displayName = $username;
    }
    if (strlen($password) < 6) {
        respond(400, ['ok' => false, 'error' => 'Mật khẩu phải có ít nhất 6 ký tự.']);
    }

    $chkPhone = $db->prepare('SELECT id FROM users WHERE phone = ? OR email = ?');
    $synthEmail = $phone . '@phone.superapp.vn';
    $chkPhone->execute([$phone, $synthEmail]);
    if ($chkPhone->fetch()) {
        respond(409, ['ok' => false, 'error' => 'Số điện thoại này đã được đăng ký. Hãy chuyển sang tab Đăng nhập!']);
    }

    $chkUser = $db->prepare('SELECT id FROM users WHERE username = ?');
    $chkUser->execute([$username]);
    if ($chkUser->fetch()) {
        respond(409, ['ok' => false, 'error' => "Username @{$username} đã có người dùng. Hãy chọn tên khác!"]);
    }

    $userId = 'u_' . bin2hex(random_bytes(8));
    $now = time();
    $passwordHash = password_hash($password, PASSWORD_BCRYPT);

    $db->prepare('
        INSERT INTO users (id, phone, email, username, display_name, password_hash, last_seen, created_at)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?)
    ')->execute([$userId, $phone, $synthEmail, $username, $displayName, $passwordHash, $now, $now]);

    $db->prepare('INSERT OR IGNORE INTO chat_members (chat_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)')
        ->execute(['squad-global', $userId, 'member', $now]);
    $db->prepare('INSERT OR IGNORE INTO friendships (id, requester_id, addressee_id, status, created_at) VALUES (?, ?, ?, ?, ?)')
        ->execute(['fr_' . bin2hex(random_bytes(6)), 'user_superbot', $userId, 'accepted', $now]);

    $userStmt = $db->prepare('SELECT * FROM users WHERE id = ?');
    $userStmt->execute([$userId]);
    $user = $userStmt->fetch();

    respond(200, [
        'ok' => true,
        'token' => make_token($cfg, $userId),
        'user' => format_user($db, $user),
    ]);
}

function handle_login(PDO $db, array $cfg, array $body): void {
    $ctrl = get_app_controls($db);
    if ($ctrl['maintenance_mode']) {
        respond(503, ['ok' => false, 'error' => $ctrl['maintenance_message']]);
    }

    $rawId = trim((string)($body['identifier'] ?? $body['phone'] ?? $body['email'] ?? ''));
    $identifier = strtolower($rawId);
    $identifierClean = ltrim($identifier, '@');
    $phoneNorm = normalize_phone_vn($rawId);
    $password = (string)($body['password'] ?? '');

    if ($identifierClean === '' || $password === '') {
        respond(400, ['ok' => false, 'error' => 'Vui lòng nhập Số điện thoại (hoặc @username) và mật khẩu.']);
    }

    $stmt = $db->prepare('SELECT * FROM users WHERE (phone != "" AND phone = ?) OR username = ? OR email = ? LIMIT 1');
    $stmt->execute([$phoneNorm !== '' ? $phoneNorm : '__none__', $identifierClean, $identifier]);
    $user = $stmt->fetch();

    if (!$user || !password_verify($password, (string)$user['password_hash'])) {
        respond(401, ['ok' => false, 'error' => 'Sai số điện thoại / @username hoặc mật khẩu.']);
    }
    if ((int)($user['is_banned'] ?? 0) === 1) {
        respond(403, ['ok' => false, 'error' => 'Tài khoản này đã bị Quản trị viên tạm khoá.']);
    }

    $db->prepare('UPDATE users SET last_seen = ? WHERE id = ?')->execute([time(), $user['id']]);
    $user['last_seen'] = time();

    respond(200, [
        'ok' => true,
        'token' => make_token($cfg, (string)$user['id']),
        'user' => format_user($db, $user),
    ]);
}

// ============================================================================
// PROFILE & AVATAR / COVER UPLOAD
// ============================================================================

function handle_update_profile(PDO $db, array $user, array $body): void {
    $displayName = trim((string)($body['display_name'] ?? $user['display_name']));
    $bio = trim((string)($body['bio'] ?? $user['bio']));
    $statusText = trim((string)($body['status_text'] ?? $user['status_text']));
    $newUsername = ltrim(strtolower(trim((string)($body['username'] ?? $user['username']))), '@');

    if ($displayName === '') {
        respond(400, ['ok' => false, 'error' => 'Tên hiển thị không được để trống.']);
    }
    if (!preg_match('/^[a-z0-9_.]{3,24}$/', $newUsername)) {
        respond(400, ['ok' => false, 'error' => 'Username @ chỉ gồm chữ thường, số, _ hoặc . (3-24 ký tự).']);
    }

    if ($newUsername !== $user['username']) {
        $chk = $db->prepare('SELECT id FROM users WHERE username = ? AND id != ?');
        $chk->execute([$newUsername, $user['id']]);
        if ($chk->fetch()) {
            respond(409, ['ok' => false, 'error' => "Username @{$newUsername} đã được sử dụng."]);
        }
    }

    $db->prepare('UPDATE users SET display_name = ?, username = ?, bio = ?, status_text = ?, last_seen = ? WHERE id = ?')
        ->execute([$displayName, $newUsername, mb_substr($bio, 0, 200), mb_substr($statusText, 0, 60), time(), $user['id']]);

    $stmt = $db->prepare('SELECT * FROM users WHERE id = ?');
    $stmt->execute([$user['id']]);
    respond(200, ['ok' => true, 'user' => format_user($db, $stmt->fetch())]);
}

function handle_upload_profile_image(PDO $db, array $cfg, string $uploadDir, array $user, array $body, string $kind): void {
    $b64 = (string)($body['image_base64'] ?? '');
    $url = save_base64_image($cfg, $uploadDir, $kind === 'avatar' ? 'avatars' : 'covers', $b64);
    if (!$url) {
        respond(400, ['ok' => false, 'error' => 'Ảnh tải lên không hợp lệ hoặc vượt quá 4MB.']);
    }

    $col = $kind === 'avatar' ? 'avatar_url' : 'cover_url';
    $db->prepare("UPDATE users SET {$col} = ?, last_seen = ? WHERE id = ?")->execute([$url, time(), $user['id']]);

    $stmt = $db->prepare('SELECT * FROM users WHERE id = ?');
    $stmt->execute([$user['id']]);
    respond(200, ['ok' => true, 'url' => $url, 'user' => format_user($db, $stmt->fetch())]);
}

// ============================================================================
// SEARCH @USERNAME & FRIENDSHIPS
// ============================================================================

function handle_search_users(PDO $db, array $user, string $q): void {
    $clean = ltrim(strtolower($q), '@');
    if ($clean === '') {
        $stmt = $db->prepare('SELECT * FROM users WHERE id != ? ORDER BY last_seen DESC LIMIT 20');
        $stmt->execute([$user['id']]);
    } else {
        $like = '%' . $clean . '%';
        $stmt = $db->prepare('
            SELECT * FROM users
            WHERE id != ? AND (LOWER(username) LIKE ? OR LOWER(display_name) LIKE ? OR LOWER(email) LIKE ?)
            ORDER BY CASE WHEN LOWER(username) = ? THEN 0 ELSE 1 END, last_seen DESC
            LIMIT 25
        ');
        $stmt->execute([$user['id'], $like, $like, $like, $clean]);
    }
    $results = [];
    foreach ($stmt->fetchAll() as $row) {
        $results[] = format_public_user($db, $row, (string)$user['id']);
    }
    respond(200, ['ok' => true, 'users' => $results]);
}

function handle_get_friends(PDO $db, array $user): void {
    $me = (string)$user['id'];
    $stmt = $db->prepare('SELECT * FROM friendships WHERE requester_id = ? OR addressee_id = ? ORDER BY created_at DESC');
    $stmt->execute([$me, $me]);

    $friends = [];
    $incoming = [];
    $outgoing = [];

    foreach ($stmt->fetchAll() as $r) {
        $otherId = $r['requester_id'] === $me ? $r['addressee_id'] : $r['requester_id'];
        $uStmt = $db->prepare('SELECT * FROM users WHERE id = ?');
        $uStmt->execute([$otherId]);
        $other = $uStmt->fetch();
        if (!$other) continue;
        $pub = format_public_user($db, $other, $me);

        if ($r['status'] === 'accepted') {
            $friends[] = $pub;
        } elseif ($r['addressee_id'] === $me) {
            $pub['request_id'] = $r['id'];
            $incoming[] = $pub;
        } else {
            $pub['request_id'] = $r['id'];
            $outgoing[] = $pub;
        }
    }

    respond(200, ['ok' => true, 'friends' => $friends, 'incoming' => $incoming, 'outgoing' => $outgoing]);
}

function handle_friend_request(PDO $db, array $user, array $body): void {
    $me = (string)$user['id'];
    $targetId = trim((string)($body['target_user_id'] ?? ''));
    $targetUsername = ltrim(strtolower(trim((string)($body['username'] ?? ''))), '@');

    if ($targetId === '' && $targetUsername !== '') {
        $u = $db->prepare('SELECT id FROM users WHERE username = ?');
        $u->execute([$targetUsername]);
        $row = $u->fetch();
        $targetId = $row ? (string)$row['id'] : '';
    }

    if ($targetId === '' || $targetId === $me) {
        respond(400, ['ok' => false, 'error' => 'Không tìm thấy người dùng để gửi lời mời kết bạn.']);
    }

    $chk = $db->prepare('SELECT * FROM friendships WHERE (requester_id = ? AND addressee_id = ?) OR (requester_id = ? AND addressee_id = ?)');
    $chk->execute([$me, $targetId, $targetId, $me]);
    $existing = $chk->fetch();
    if ($existing) {
        if ($existing['status'] === 'accepted') {
            respond(200, ['ok' => true, 'status' => 'friends', 'message' => 'Hai bạn đã là bạn bè!']);
        }
        if ($existing['addressee_id'] === $me) {
            $db->prepare("UPDATE friendships SET status = 'accepted' WHERE id = ?")->execute([$existing['id']]);
            ensure_dm_chat($db, $me, $targetId);
            respond(200, ['ok' => true, 'status' => 'friends', 'message' => 'Đã tự động chấp nhận lời mời kết bạn!']);
        }
        respond(200, ['ok' => true, 'status' => 'outgoing', 'message' => 'Đã gửi lời mời kết bạn trước đó.']);
    }

    $db->prepare('INSERT INTO friendships (id, requester_id, addressee_id, status, created_at) VALUES (?, ?, ?, ?, ?)')
        ->execute(['fr_' . bin2hex(random_bytes(6)), $me, $targetId, 'pending', time()]);

    respond(200, ['ok' => true, 'status' => 'outgoing', 'message' => 'Đã gửi lời mời kết bạn!']);
}

function handle_friend_respond(PDO $db, array $user, array $body): void {
    $me = (string)$user['id'];
    $requesterId = trim((string)($body['requester_id'] ?? ''));
    $accept = !empty($body['accept']);

    $stmt = $db->prepare("SELECT * FROM friendships WHERE requester_id = ? AND addressee_id = ? AND status = 'pending'");
    $stmt->execute([$requesterId, $me]);
    $row = $stmt->fetch();
    if (!$row) {
        respond(404, ['ok' => false, 'error' => 'Lời mời kết bạn không tồn tại.']);
    }

    if ($accept) {
        $db->prepare("UPDATE friendships SET status = 'accepted' WHERE id = ?")->execute([$row['id']]);
        $chatId = ensure_dm_chat($db, $me, $requesterId);
        respond(200, ['ok' => true, 'status' => 'friends', 'chat_id' => $chatId]);
    } else {
        $db->prepare('DELETE FROM friendships WHERE id = ?')->execute([$row['id']]);
        respond(200, ['ok' => true, 'status' => 'declined']);
    }
}

// ============================================================================
// CHATS, GROUPS, SQUADS & MESSAGES
// ============================================================================

function ensure_dm_chat(PDO $db, string $u1, string $u2): string {
    $pair = [$u1, $u2];
    sort($pair);
    $chatId = 'dm_' . substr(hash('sha256', $pair[0] . ':' . $pair[1]), 0, 16);

    $chk = $db->prepare('SELECT id FROM chats WHERE id = ?');
    $chk->execute([$chatId]);
    if (!$chk->fetch()) {
        $now = time();
        $db->prepare('INSERT INTO chats (id, name, avatar_symbol, is_group, is_voice_squad, creator_id, created_at) VALUES (?, ?, ?, 0, 0, ?, ?)')
            ->execute([$chatId, 'Direct Message', 'person.fill', $u1, $now]);
        $db->prepare('INSERT OR IGNORE INTO chat_members (chat_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)')
            ->execute([$chatId, $u1, 'member', $now]);
        $db->prepare('INSERT OR IGNORE INTO chat_members (chat_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)')
            ->execute([$chatId, $u2, 'member', $now]);
    }
    return $chatId;
}

function handle_create_dm(PDO $db, array $user, array $body): void {
    $me = (string)$user['id'];
    $targetId = trim((string)($body['target_user_id'] ?? ''));
    if ($targetId === '' || $targetId === $me) {
        respond(400, ['ok' => false, 'error' => 'Người nhận không hợp lệ.']);
    }
    respond(200, ['ok' => true, 'chat_id' => ensure_dm_chat($db, $me, $targetId)]);
}

function handle_create_group(PDO $db, array $user, array $body): void {
    $me = (string)$user['id'];
    $name = trim((string)($body['name'] ?? ''));
    $desc = trim((string)($body['description'] ?? ''));
    $isVoiceSquad = !empty($body['is_voice_squad']) ? 1 : 0;
    $symbol = trim((string)($body['avatar_symbol'] ?? ($isVoiceSquad ? 'gamecontroller.fill' : 'person.3.fill')));
    $members = is_array($body['members'] ?? null) ? $body['members'] : [];

    if (mb_strlen($name) < 2) {
        respond(400, ['ok' => false, 'error' => 'Tên nhóm phải dài ít nhất 2 ký tự.']);
    }

    $chatId = 'grp_' . bin2hex(random_bytes(6));
    $now = time();
    $db->prepare('INSERT INTO chats (id, name, description, avatar_symbol, is_group, is_voice_squad, creator_id, created_at) VALUES (?, ?, ?, ?, 1, ?, ?, ?)')
        ->execute([$chatId, mb_substr($name, 0, 60), mb_substr($desc, 0, 160), $symbol, $isVoiceSquad, $me, $now]);

    $db->prepare('INSERT OR IGNORE INTO chat_members (chat_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)')
        ->execute([$chatId, $me, 'admin', $now]);

    $added = 1;
    foreach ($members as $rawRef) {
        $ref = trim((string)$rawRef);
        if ($ref === '') continue;
        $uClean = ltrim(strtolower($ref), '@');
        $uStmt = $db->prepare('SELECT id FROM users WHERE id = ? OR LOWER(username) = ? LIMIT 1');
        $uStmt->execute([$ref, $uClean]);
        $found = $uStmt->fetch();
        if ($found && $found['id'] !== $me) {
            $db->prepare('INSERT OR IGNORE INTO chat_members (chat_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)')
                ->execute([$chatId, $found['id'], 'member', $now]);
            $added++;
        }
    }

    $intro = $isVoiceSquad
        ? "@{$user['username']} đã tạo Squad Voice \"{$name}\" ({$added} thành viên). Bấm Game Voice để đàm thoại 0 lag! 🎮"
        : "@{$user['username']} đã tạo nhóm chat \"{$name}\" ({$added} thành viên). Chào mừng mọi người! ✨";
    $db->prepare('INSERT INTO messages (id, chat_id, sender_id, content, created_at) VALUES (?, ?, ?, ?, ?)')
        ->execute(['m_' . bin2hex(random_bytes(8)), $chatId, $me, $intro, $now]);

    respond(200, ['ok' => true, 'chat_id' => $chatId, 'member_count' => $added]);
}

function handle_add_group_member(PDO $db, array $user, array $body): void {
    $me = (string)$user['id'];
    $chatId = trim((string)($body['chat_id'] ?? ''));
    $targetRef = ltrim(strtolower(trim((string)($body['username'] ?? ''))), '@');

    $mChk = $db->prepare('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?');
    $mChk->execute([$chatId, $me]);
    if (!$mChk->fetch()) {
        respond(403, ['ok' => false, 'error' => 'Bạn không ở trong nhóm này.']);
    }

    $uStmt = $db->prepare('SELECT id, username, display_name FROM users WHERE LOWER(username) = ? LIMIT 1');
    $uStmt->execute([$targetRef]);
    $target = $uStmt->fetch();
    if (!$target) {
        respond(404, ['ok' => false, 'error' => "Không tìm thấy người dùng @{$targetRef}."]);
    }

    $now = time();
    $db->prepare('INSERT OR IGNORE INTO chat_members (chat_id, user_id, role, joined_at) VALUES (?, ?, ?, ?)')
        ->execute([$chatId, $target['id'], 'member', $now]);
    $db->prepare('INSERT INTO messages (id, chat_id, sender_id, content, created_at) VALUES (?, ?, ?, ?, ?)')
        ->execute(['m_' . bin2hex(random_bytes(8)), $chatId, $me, "Đã thêm {$target['display_name']} (@{$target['username']}) vào nhóm 🎉", $now]);

    respond(200, ['ok' => true, 'added_username' => $target['username']]);
}

function handle_list_chats(PDO $db, array $user): void {
    $me = (string)$user['id'];
    $stmt = $db->prepare('SELECT c.* FROM chats c INNER JOIN chat_members cm ON cm.chat_id = c.id WHERE cm.user_id = ?');
    $stmt->execute([$me]);

    $chats = [];
    foreach ($stmt->fetchAll() as $c) {
        $lastStmt = $db->prepare('
            SELECT m.content, m.image_url, m.created_at, u.display_name AS sender_name
            FROM messages m LEFT JOIN users u ON u.id = m.sender_id
            WHERE m.chat_id = ? ORDER BY m.created_at DESC LIMIT 1
        ');
        $lastStmt->execute([$c['id']]);
        $last = $lastStmt->fetch();

        $memStmt = $db->prepare('SELECT COUNT(*) FROM chat_members WHERE chat_id = ?');
        $memStmt->execute([$c['id']]);
        $memberCount = (int)$memStmt->fetchColumn();

        $name = (string)$c['name'];
        $avatarUrl = (string)$c['avatar_url'];
        $peerUserId = '';
        $peerUsername = '';
        $isOnline = true;

        if ((int)$c['is_group'] === 0) {
            $pStmt = $db->prepare('SELECT u.* FROM chat_members cm INNER JOIN users u ON u.id = cm.user_id WHERE cm.chat_id = ? AND cm.user_id != ? LIMIT 1');
            $pStmt->execute([$c['id'], $me]);
            if ($peer = $pStmt->fetch()) {
                $name = (string)$peer['display_name'];
                $avatarUrl = (string)$peer['avatar_url'];
                $peerUserId = (string)$peer['id'];
                $peerUsername = (string)$peer['username'];
                $isOnline = (time() - (int)$peer['last_seen']) < 300;
            }
        }

        $lastMsg = 'Bắt đầu trò chuyện ngay...';
        $lastTs = (int)$c['created_at'];
        if ($last) {
            $lastTs = (int)$last['created_at'];
            $lastMsg = !empty($last['image_url']) && $last['content'] === ''
                ? ($last['sender_name'] . ': 📷 Đã gửi một ảnh')
                : (string)$last['content'];
        }

        $chats[] = [
            'id' => (string)$c['id'],
            'name' => $name,
            'description' => (string)$c['description'],
            'avatar_url' => $avatarUrl,
            'avatar_symbol' => (string)$c['avatar_symbol'],
            'is_group' => (int)$c['is_group'] === 1,
            'is_voice_squad' => (int)$c['is_voice_squad'] === 1,
            'member_count' => $memberCount,
            'peer_user_id' => $peerUserId,
            'peer_username' => $peerUsername,
            'is_online' => $isOnline,
            'last_message' => $lastMsg,
            'last_timestamp' => $lastTs,
        ];
    }

    usort($chats, static fn(array $a, array $b) => $b['last_timestamp'] <=> $a['last_timestamp']);
    respond(200, ['ok' => true, 'chats' => $chats]);
}

function handle_get_messages(PDO $db, array $user, string $chatId, int $since): void {
    $me = (string)$user['id'];
    $chk = $db->prepare('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?');
    $chk->execute([$chatId, $me]);
    if (!$chk->fetch()) {
        respond(403, ['ok' => false, 'error' => 'Bạn không có quyền xem hội thoại này.']);
    }

    $stmt = $db->prepare('
        SELECT m.id, m.chat_id, m.sender_id, m.content, m.image_url, m.reactions_json, m.created_at,
               u.display_name AS sender_name, u.username AS sender_username, u.avatar_url AS sender_avatar
        FROM messages m LEFT JOIN users u ON u.id = m.sender_id
        WHERE m.chat_id = ? AND m.created_at >= ?
        ORDER BY m.created_at ASC LIMIT 200
    ');
    $stmt->execute([$chatId, $since]);

    $msgs = [];
    foreach ($stmt->fetchAll() as $r) {
        $reactions = json_decode((string)$r['reactions_json'], true);
        if (!is_array($reactions)) $reactions = [];
        $msgs[] = [
            'id' => (string)$r['id'],
            'chat_id' => (string)$r['chat_id'],
            'sender_id' => (string)$r['sender_id'],
            'sender_name' => (string)($r['sender_name'] ?? 'Thành viên'),
            'sender_username' => (string)($r['sender_username'] ?? ''),
            'sender_avatar' => (string)($r['sender_avatar'] ?? ''),
            'content' => (string)$r['content'],
            'image_url' => (string)$r['image_url'],
            'reactions' => (object)$reactions,
            'timestamp' => (int)$r['created_at'],
        ];
    }

    respond(200, ['ok' => true, 'messages' => $msgs]);
}

function handle_send_message(PDO $db, array $cfg, string $uploadDir, array $user, array $body): void {
    $me = (string)$user['id'];
    $chatId = trim((string)($body['chat_id'] ?? ''));
    $content = trim((string)($body['content'] ?? ''));
    $imgB64 = (string)($body['image_base64'] ?? '');

    $chk = $db->prepare('SELECT 1 FROM chat_members WHERE chat_id = ? AND user_id = ?');
    $chk->execute([$chatId, $me]);
    if (!$chk->fetch()) {
        respond(403, ['ok' => false, 'error' => 'Bạn chưa tham gia cuộc trò chuyện này.']);
    }

    $imageUrl = '';
    if ($imgB64 !== '') {
        $saved = save_base64_image($cfg, $uploadDir, 'media', $imgB64);
        if ($saved) $imageUrl = $saved;
    }

    if ($content === '' && $imageUrl === '') {
        respond(400, ['ok' => false, 'error' => 'Tin nhắn trống.']);
    }

    $msgId = 'm_' . bin2hex(random_bytes(8));
    $now = time();
    $db->prepare('INSERT INTO messages (id, chat_id, sender_id, content, image_url, created_at) VALUES (?, ?, ?, ?, ?, ?)')
        ->execute([$msgId, $chatId, $me, mb_substr($content, 0, 2000), $imageUrl, $now]);
    $db->prepare('UPDATE users SET last_seen = ? WHERE id = ?')->execute([$now, $me]);

    respond(200, [
        'ok' => true,
        'message' => [
            'id' => $msgId,
            'chat_id' => $chatId,
            'sender_id' => $me,
            'sender_name' => (string)$user['display_name'],
            'sender_username' => (string)$user['username'],
            'sender_avatar' => (string)$user['avatar_url'],
            'content' => $content,
            'image_url' => $imageUrl,
            'reactions' => (object)[],
            'timestamp' => $now,
        ],
    ]);
}

function handle_react_message(PDO $db, array $user, array $body): void {
    $msgId = trim((string)($body['message_id'] ?? ''));
    $emoji = trim((string)($body['emoji'] ?? '❤️'));

    $stmt = $db->prepare('SELECT reactions_json FROM messages WHERE id = ?');
    $stmt->execute([$msgId]);
    $row = $stmt->fetch();
    if (!$row) respond(404, ['ok' => false, 'error' => 'Tin nhắn không tồn tại.']);

    $reactions = json_decode((string)$row['reactions_json'], true);
    if (!is_array($reactions)) $reactions = [];
    $reactions[$emoji] = ((int)($reactions[$emoji] ?? 0)) + 1;

    $db->prepare('UPDATE messages SET reactions_json = ? WHERE id = ?')
        ->execute([json_encode($reactions, JSON_UNESCAPED_UNICODE), $msgId]);
    respond(200, ['ok' => true, 'reactions' => (object)$reactions]);
}

// ============================================================================
// SOCIAL FEED / MOMENTS
// ============================================================================

function handle_get_posts(PDO $db, array $user): void {
    $me = (string)$user['id'];
    $rows = $db->query('
        SELECT p.*, u.display_name, u.username, u.avatar_url
        FROM posts p INNER JOIN users u ON u.id = p.author_id
        ORDER BY p.created_at DESC LIMIT 50
    ')->fetchAll();

    $posts = [];
    foreach ($rows as $r) {
        $likeCnt = (int)$db->query("SELECT COUNT(*) FROM post_likes WHERE post_id = " . $db->quote($r['id']))->fetchColumn();
        $isLikedStmt = $db->prepare('SELECT 1 FROM post_likes WHERE post_id = ? AND user_id = ?');
        $isLikedStmt->execute([$r['id'], $me]);
        $cmtCnt = (int)$db->query("SELECT COUNT(*) FROM post_comments WHERE post_id = " . $db->quote($r['id']))->fetchColumn();

        $posts[] = [
            'id' => (string)$r['id'],
            'author_id' => (string)$r['author_id'],
            'author_name' => (string)$r['display_name'],
            'author_username' => (string)$r['username'],
            'author_avatar' => (string)$r['avatar_url'],
            'content' => (string)$r['content'],
            'image_url' => (string)$r['image_url'],
            'likes_count' => $likeCnt,
            'is_liked' => (bool)$isLikedStmt->fetch(),
            'comments_count' => $cmtCnt,
            'timestamp' => (int)$r['created_at'],
        ];
    }

    respond(200, ['ok' => true, 'posts' => $posts]);
}

function handle_create_post(PDO $db, array $cfg, string $uploadDir, array $user, array $body): void {
    $content = trim((string)($body['content'] ?? ''));
    $imgB64 = (string)($body['image_base64'] ?? '');

    $imageUrl = '';
    if ($imgB64 !== '') {
        $saved = save_base64_image($cfg, $uploadDir, 'media', $imgB64);
        if ($saved) $imageUrl = $saved;
    }

    if ($content === '' && $imageUrl === '') {
        respond(400, ['ok' => false, 'error' => 'Hãy nhập nội dung hoặc chọn ảnh để đăng bài!']);
    }

    $id = 'post_' . bin2hex(random_bytes(7));
    $db->prepare('INSERT INTO posts (id, author_id, content, image_url, created_at) VALUES (?, ?, ?, ?, ?)')
        ->execute([$id, $user['id'], mb_substr($content, 0, 2000), $imageUrl, time()]);
    respond(200, ['ok' => true, 'post_id' => $id]);
}

function handle_toggle_post_like(PDO $db, array $user, array $body): void {
    $postId = trim((string)($body['post_id'] ?? ''));
    $me = (string)$user['id'];

    $chk = $db->prepare('SELECT 1 FROM post_likes WHERE post_id = ? AND user_id = ?');
    $chk->execute([$postId, $me]);
    if ($chk->fetch()) {
        $db->prepare('DELETE FROM post_likes WHERE post_id = ? AND user_id = ?')->execute([$postId, $me]);
        $liked = false;
    } else {
        $db->prepare('INSERT OR IGNORE INTO post_likes (post_id, user_id) VALUES (?, ?)')->execute([$postId, $me]);
        $liked = true;
    }
    $cnt = (int)$db->query("SELECT COUNT(*) FROM post_likes WHERE post_id = " . $db->quote($postId))->fetchColumn();
    respond(200, ['ok' => true, 'is_liked' => $liked, 'likes_count' => $cnt]);
}

function handle_get_post_comments(PDO $db, string $postId): void {
    $stmt = $db->prepare('SELECT c.*, u.display_name, u.username, u.avatar_url FROM post_comments c INNER JOIN users u ON u.id = c.author_id WHERE c.post_id = ? ORDER BY c.created_at ASC');
    $stmt->execute([$postId]);
    $list = [];
    foreach ($stmt->fetchAll() as $r) {
        $list[] = [
            'id' => (string)$r['id'],
            'author_name' => (string)$r['display_name'],
            'author_username' => (string)$r['username'],
            'author_avatar' => (string)$r['avatar_url'],
            'content' => (string)$r['content'],
            'timestamp' => (int)$r['created_at'],
        ];
    }
    respond(200, ['ok' => true, 'comments' => $list]);
}

function handle_add_post_comment(PDO $db, array $user, array $body): void {
    $postId = trim((string)($body['post_id'] ?? ''));
    $content = trim((string)($body['content'] ?? ''));
    if ($postId === '' || $content === '') respond(400, ['ok' => false, 'error' => 'Bình luận không được để trống.']);
    $id = 'cmt_' . bin2hex(random_bytes(6));
    $db->prepare('INSERT INTO post_comments (id, post_id, author_id, content, created_at) VALUES (?, ?, ?, ?, ?)')
        ->execute([$id, $postId, $user['id'], mb_substr($content, 0, 500), time()]);
    respond(200, ['ok' => true, 'comment_id' => $id]);
}

// ============================================================================
// REAL-TIME CALL SIGNALING & LIVE VOICE / VIDEO / SCREEN-SHARE RELAY (v2.7)
// ============================================================================

function call_media_dir(string $cacheDir, string $callId): string {
    $safe = preg_replace('/[^a-zA-Z0-9_-]/', '', $callId);
    if ($safe === '') $safe = 'unknown';
    return "{$cacheDir}/calls/{$safe}";
}

function cleanup_call_media_dir(string $dir): void {
    if (!is_dir($dir)) return;
    foreach (glob("{$dir}/*") ?: [] as $f) {
        @unlink($f);
    }
    @rmdir($dir);
}

function prune_stale_call_dirs(string $cacheDir): void {
    $root = "{$cacheDir}/calls";
    if (!is_dir($root)) return;
    $cutoff = time() - 180;
    foreach (glob("{$root}/*", GLOB_ONLYDIR) ?: [] as $dir) {
        if ((int)@filemtime($dir) < $cutoff) {
            cleanup_call_media_dir($dir);
        }
    }
}

function handle_call_signal(PDO $db, string $cacheDir, array $user, array $body): void {
    $me = (string)$user['id'];
    $action = trim((string)($body['action'] ?? 'ring'));
    $callId = trim((string)($body['call_id'] ?? ('call_' . bin2hex(random_bytes(6)))));
    $calleeId = trim((string)($body['callee_id'] ?? ''));
    $chatId = trim((string)($body['chat_id'] ?? ''));
    $isVideo = !empty($body['is_video']) ? 1 : 0;
    $isGaming = !empty($body['is_gaming_mode']) ? 1 : 0;
    $now = time();

    if ($action === 'ring') {
        if ($calleeId === '' && $chatId === '') {
            respond(400, ['ok' => false, 'error' => 'Thiếu người nhận cuộc gọi hoặc phòng chat.']);
        }
        // Tự động dọn cuộc gọi nhỡ quá hạn và thư mục media cũ
        $db->prepare("UPDATE call_signals SET status = 'missed' WHERE status = 'ringing' AND updated_at < ?")
            ->execute([$now - 45]);
        prune_stale_call_dirs($cacheDir);

        $db->prepare('
            INSERT INTO call_signals (id, caller_id, callee_id, chat_id, is_video, is_gaming_mode, status, answered_at, answered_by, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?, 0, "", ?)
            ON CONFLICT(id) DO UPDATE SET status = excluded.status, answered_at = 0, answered_by = "", updated_at = excluded.updated_at
        ')->execute([$callId, $me, $calleeId, $chatId, $isVideo, $isGaming, 'ringing', $now]);

        respond(200, ['ok' => true, 'call_id' => $callId, 'status' => 'ringing', 'answered_at' => 0]);
    } elseif ($action === 'accepted') {
        $stmt = $db->prepare('SELECT * FROM call_signals WHERE id = ? LIMIT 1');
        $stmt->execute([$callId]);
        $row = $stmt->fetch();
        if (!$row) {
            respond(404, ['ok' => false, 'error' => 'Cuộc gọi không còn tồn tại.']);
        }
        if (in_array((string)$row['status'], ['ended', 'declined', 'missed'], true)) {
            respond(409, ['ok' => false, 'error' => 'Cuộc gọi đã kết thúc trước đó.', 'status' => (string)$row['status']]);
        }
        $ansAt = ((int)($row['answered_at'] ?? 0) > 0) ? (int)$row['answered_at'] : $now;
        $ansBy = ((string)($row['answered_by'] ?? '') !== '') ? (string)$row['answered_by'] : $me;
        $calleeFinal = ((string)($row['callee_id'] ?? '') !== '') ? (string)$row['callee_id'] : $me;
        $db->prepare("
            UPDATE call_signals
            SET status = 'accepted',
                answered_at = ?,
                answered_by = ?,
                callee_id = ?,
                updated_at = ?
            WHERE id = ?
        ")->execute([$ansAt, $ansBy, $calleeFinal, $now, $callId]);

        // Ghi sẵn meta.json để toàn bộ luồng /calls/sync chạy thẳng qua Zero-SQLite Fast Path (<0.5ms CPU)!
        $dir = call_media_dir($cacheDir, $callId);
        if (!is_dir($dir)) {
            @mkdir($dir, 0755, true);
        }
        @file_put_contents("{$dir}/meta.json", json_encode([
            'call_id' => $callId,
            'status' => 'accepted',
            'caller_id' => (string)$row['caller_id'],
            'callee_id' => $ansBy ?: $calleeFinal,
            'answered_at' => $ansAt,
            'updated_at' => $now,
        ]));

        respond(200, ['ok' => true, 'call_id' => $callId, 'status' => 'accepted', 'answered_at' => $ansAt]);
    } elseif (in_array($action, ['declined', 'ended', 'missed'], true)) {
        $db->prepare('UPDATE call_signals SET status = ?, updated_at = ? WHERE id = ?')
            ->execute([$action, $now, $callId]);
        cleanup_call_media_dir(call_media_dir($cacheDir, $callId));
        respond(200, ['ok' => true, 'call_id' => $callId, 'status' => $action]);
    }

    respond(400, ['ok' => false, 'error' => 'Hành động tín hiệu cuộc gọi không hợp lệ.']);
}

function handle_call_poll(PDO $db, array $user): void {
    $me = (string)$user['id'];
    $cutoff = time() - 45;
    $stmt = $db->prepare("
        SELECT cs.*, u.display_name AS caller_name, u.username AS caller_username, u.avatar_url AS caller_avatar,
               COALESCE(c.name, '') AS chat_name
        FROM call_signals cs
        INNER JOIN users u ON u.id = cs.caller_id
        LEFT JOIN chats c ON c.id = cs.chat_id
        WHERE cs.status = 'ringing'
          AND cs.updated_at >= ?
          AND cs.caller_id != ?
          AND (
              cs.callee_id = ?
              OR (
                  cs.callee_id = ''
                  AND cs.chat_id != ''
                  AND cs.chat_id IN (SELECT chat_id FROM chat_members WHERE user_id = ?)
              )
          )
        ORDER BY cs.updated_at DESC LIMIT 1
    ");
    $stmt->execute([$cutoff, $me, $me, $me]);
    $incoming = $stmt->fetch();

    respond(200, [
        'ok' => true,
        'incoming_call' => $incoming ? [
            'call_id' => (string)$incoming['id'],
            'caller_id' => (string)$incoming['caller_id'],
            'caller_name' => (string)$incoming['caller_name'],
            'caller_username' => (string)$incoming['caller_username'],
            'caller_avatar' => (string)($incoming['caller_avatar'] ?? ''),
            'chat_name' => (string)($incoming['chat_name'] ?? ''),
            'is_video' => (int)$incoming['is_video'] === 1,
            'is_gaming_mode' => (int)$incoming['is_gaming_mode'] === 1,
        ] : null,
    ]);
}

function handle_call_sync(PDO $db, string $cacheDir, array $user, array $body): void {
    $me = (string)$user['id'];
    $callId = trim((string)($body['call_id'] ?? ''));
    if ($callId === '') {
        respond(400, ['ok' => false, 'error' => 'Thiếu call_id.']);
    }

    $stmt = $db->prepare('SELECT * FROM call_signals WHERE id = ? LIMIT 1');
    $stmt->execute([$callId]);
    $row = $stmt->fetch();
    $now = time();

    if (!$row) {
        respond(200, [
            'ok' => true,
            'call_id' => $callId,
            'status' => 'ended',
            'answered_at' => 0,
            'server_time' => $now,
            'peer_video' => false,
            'peer_screen_sharing' => false,
            'peer_gaming_mode' => false,
            'peer_frame_kind' => 'none',
            'audio_chunks' => [],
            'frame' => null,
        ]);
    }

    $status = (string)$row['status'];
    $answeredAt = (int)($row['answered_at'] ?? 0);
    if ($status === 'ringing' && ($now - (int)$row['updated_at']) > 45) {
        $status = 'missed';
        $db->prepare("UPDATE call_signals SET status = 'missed', updated_at = ? WHERE id = ?")->execute([$now, $callId]);
    }

    if ($status !== 'accepted') {
        respond(200, [
            'ok' => true,
            'call_id' => $callId,
            'status' => $status,
            'answered_at' => $answeredAt,
            'server_time' => $now,
            'peer_video' => false,
            'peer_screen_sharing' => false,
            'peer_gaming_mode' => false,
            'peer_frame_kind' => 'none',
            'audio_chunks' => [],
            'frame' => null,
        ]);
    }

    $callerId = (string)$row['caller_id'];
    $calleeId = (string)($row['answered_by'] ?: $row['callee_id']);
    $dir = call_media_dir($cacheDir, $callId);
    if (!is_dir($dir)) {
        @mkdir($dir, 0755, true);
    }
    $meta = [
        'call_id' => $callId,
        'status' => 'accepted',
        'caller_id' => $callerId,
        'callee_id' => $calleeId,
        'answered_at' => $answeredAt,
        'updated_at' => $now,
    ];
    if (!file_exists("{$dir}/meta.json")) {
        @file_put_contents("{$dir}/meta.json", json_encode($meta));
    }

    handle_call_sync_fast($cacheDir, $me, $callId, $meta, $body);
}

function handle_call_sync_fast(string $cacheDir, string $me, string $callId, array $meta, array $body): never {
    $now = time();
    $answeredAt = (int)($meta['answered_at'] ?? 0);
    $callerId = (string)($meta['caller_id'] ?? '');
    $calleeId = (string)($meta['callee_id'] ?? '');
    $peerId = ($me === $callerId) ? $calleeId : $callerId;

    $syncMode = trim((string)($body['sync_mode'] ?? 'all'));
    if (!in_array($syncMode, ['all', 'audio', 'video'], true)) {
        $syncMode = 'all';
    }
    $wantAudio = ($syncMode === 'all' || $syncMode === 'audio');
    $wantVideo = ($syncMode === 'all' || $syncMode === 'video');

    $dir = call_media_dir($cacheDir, $callId);
    if (!is_dir($dir)) {
        @mkdir($dir, 0755, true);
    }
    @touch($dir);

    $myTag = preg_replace('/[^a-zA-Z0-9_-]/', '', $me);
    $peerTag = preg_replace('/[^a-zA-Z0-9_-]/', '', $peerId);

    // 1. Khoá flock riêng theo từng người gửi — không bao giờ chặn nhau giữa 2 máy!
    $myStateFile = "{$dir}/state_{$myTag}.json";
    $myLockFile = "{$dir}/lock_{$myTag}.lck";
    $lockFp = @fopen($myLockFile, 'c+');
    if ($lockFp) {
        @flock($lockFp, LOCK_EX);
    }

    $prevState = file_exists($myStateFile) ? (json_decode((string)@file_get_contents($myStateFile), true) ?: []) : [];
    $isVideo = array_key_exists('is_video', $body) ? !empty($body['is_video']) : !empty($prevState['is_video']);
    $isScreen = array_key_exists('is_screen_sharing', $body) ? !empty($body['is_screen_sharing']) : !empty($prevState['is_screen_sharing']);
    $isGaming = array_key_exists('is_gaming_mode', $body) ? !empty($body['is_gaming_mode']) : !empty($prevState['is_gaming_mode']);
    $frameKind = array_key_exists('frame_kind', $body)
        ? trim((string)$body['frame_kind'])
        : (string)($prevState['frame_kind'] ?? ($isScreen ? 'screen' : ($isVideo ? 'camera' : 'none')));
    if (!in_array($frameKind, ['none', 'camera', 'screen'], true)) {
        $frameKind = 'none';
    }
    $audioSeq = (int)($prevState['audio_seq'] ?? 0);
    $frameSeq = (int)($prevState['frame_seq'] ?? 0);

    // 2. Lưu gói âm thanh Wideband 16kHz (tối đa 48 KB/gói, giữ 48 gói ~8.5 giây chống mất chữ khi mạng 4G giật!)
    if ($wantAudio) {
        $audioB64 = (string)($body['audio_ulaw_b64'] ?? '');
        if ($audioB64 !== '') {
            $rawAudio = base64_decode($audioB64, true);
            if (is_string($rawAudio) && strlen($rawAudio) > 0 && strlen($rawAudio) <= 49152) {
                $audioSeq++;
                @file_put_contents("{$dir}/a_{$myTag}_{$audioSeq}.bin", $rawAudio);
                if ($audioSeq > 48) {
                    @unlink("{$dir}/a_{$myTag}_" . ($audioSeq - 48) . '.bin');
                }
            }
        }
    }

    // 3. Lưu khung hình Camera HD 720p / Share Màn Hình sắc nét (tối đa 260 KB/khung JPEG)
    if ($wantVideo) {
        $frameB64 = (string)($body['frame_jpeg_b64'] ?? '');
        $myFrameMetaFile = "{$dir}/v_{$myTag}.json";
        $myFrameBinFile = "{$dir}/v_{$myTag}.jpg";
        if ($frameB64 !== '' && $frameKind !== 'none') {
            $rawFrame = base64_decode($frameB64, true);
            if (is_string($rawFrame) && strlen($rawFrame) > 0 && strlen($rawFrame) <= 266240) {
                $frameSeq++;
                $tmpBin = "{$myFrameBinFile}." . bin2hex(random_bytes(3));
                if (@file_put_contents($tmpBin, $rawFrame) !== false) {
                    @rename($tmpBin, $myFrameBinFile);
                    @file_put_contents($myFrameMetaFile, json_encode([
                        'seq' => $frameSeq,
                        'kind' => $frameKind,
                        'ts' => $now,
                    ]));
                } else {
                    @unlink($tmpBin);
                }
            }
        } elseif ($frameKind === 'none' && !empty($prevState['frame_kind']) && $prevState['frame_kind'] !== 'none') {
            $frameSeq++;
            @unlink($myFrameBinFile);
            @file_put_contents($myFrameMetaFile, json_encode([
                'seq' => $frameSeq,
                'kind' => 'none',
                'ts' => $now,
            ]));
        }
    }

    $tmpState = "{$myStateFile}." . bin2hex(random_bytes(3));
    if (@file_put_contents($tmpState, json_encode([
        'is_video' => $isVideo,
        'is_screen_sharing' => $isScreen,
        'is_gaming_mode' => $isGaming,
        'frame_kind' => $frameKind,
        'audio_seq' => $audioSeq,
        'frame_seq' => $frameSeq,
        'ts' => $now,
    ])) !== false) {
        @rename($tmpState, $myStateFile);
    } else {
        @unlink($tmpState);
    }

    if ($lockFp) {
        @flock($lockFp, LOCK_UN);
        @fclose($lockFp);
    }

    // 4. Đọc trạng thái, âm thanh (tối đa 14 gói mới nhất ~2.5s bắt kịp 100% không rớt từ!) & khung hình từ Peer
    $lastAudioSeq = max(0, (int)($body['last_audio_seq'] ?? 0));
    $lastFrameSeq = max(0, (int)($body['last_frame_seq'] ?? 0));
    $peerStateFile = "{$dir}/state_{$peerTag}.json";
    $peerState = ($peerTag !== '' && file_exists($peerStateFile))
        ? (json_decode((string)@file_get_contents($peerStateFile), true) ?: [])
        : [];

    $audioChunks = [];
    if ($wantAudio && $peerTag !== '') {
        $peerAudioSeq = (int)($peerState['audio_seq'] ?? 0);
        if ($peerAudioSeq > $lastAudioSeq) {
            $startSeq = max($lastAudioSeq + 1, $peerAudioSeq - 13);
            for ($s = $startSeq; $s <= $peerAudioSeq; $s++) {
                $chunkPath = "{$dir}/a_{$peerTag}_{$s}.bin";
                if (file_exists($chunkPath)) {
                    $bytes = @file_get_contents($chunkPath);
                    if (is_string($bytes) && $bytes !== '') {
                        $audioChunks[] = [
                            'seq' => $s,
                            'data_b64' => base64_encode($bytes),
                        ];
                    }
                }
            }
        }
    }

    $frameOut = null;
    if ($wantVideo && $peerTag !== '') {
        $peerFrameMetaFile = "{$dir}/v_{$peerTag}.json";
        $peerFrameBinFile = "{$dir}/v_{$peerTag}.jpg";
        if (file_exists($peerFrameMetaFile)) {
            $fmeta = json_decode((string)@file_get_contents($peerFrameMetaFile), true);
            if (is_array($fmeta)) {
                $fseq = (int)($fmeta['seq'] ?? 0);
                $fkind = (string)($fmeta['kind'] ?? 'none');
                $fts = (int)($fmeta['ts'] ?? 0);
                if ($fseq > $lastFrameSeq) {
                    if ($fkind === 'none' || ($now - $fts) > 15) {
                        $frameOut = ['seq' => $fseq, 'kind' => 'none', 'data_b64' => ''];
                    } elseif (file_exists($peerFrameBinFile)) {
                        $fbytes = @file_get_contents($peerFrameBinFile);
                        if (is_string($fbytes) && $fbytes !== '') {
                            $frameOut = [
                                'seq' => $fseq,
                                'kind' => $fkind,
                                'data_b64' => base64_encode($fbytes),
                            ];
                        }
                    }
                }
            }
        }
    }

    respond(200, [
        'ok' => true,
        'call_id' => $callId,
        'status' => 'accepted',
        'answered_at' => $answeredAt,
        'server_time' => $now,
        'peer_video' => !empty($peerState['is_video']),
        'peer_screen_sharing' => !empty($peerState['is_screen_sharing']),
        'peer_gaming_mode' => !empty($peerState['is_gaming_mode']),
        'peer_frame_kind' => (string)($peerState['frame_kind'] ?? 'none'),
        'audio_chunks' => $audioChunks,
        'frame' => $frameOut,
    ]);
}

// ============================================================================
// TIKTOK LIVE FEED / SEARCH / RESOLVE / COMMENTS
// ============================================================================

function handle_tiktok_feed(string $cacheDir, string $region, int $count, int $cursor = 0): void {
    $cacheFile = "{$cacheDir}/tiktok_feed_{$region}_v26.json";
    // Cache 45s chỉ cho trang đầu tiên (cursor == 0); khi lướt tiếp (cursor > 0) luôn tải trang mới 100%!
    if ($cursor === 0 && file_exists($cacheFile) && (time() - filemtime($cacheFile)) < 45) {
        $cached = json_decode((string)file_get_contents($cacheFile), true);
        if (is_array($cached) && ($cached['source'] ?? '') === 'tiktok_live' && !empty($cached['videos']) && count($cached['videos']) >= 15) {
            respond(200, $cached);
        }
    }

    // 9 kênh Hashtag xu hướng lớn nhất Việt Nam (từ 13 tỷ -> 6.300 tỷ lượt xem, 0% Cloudflare, phản hồi ~1.8s, phân trang vô tận!)
    $vnChallenges = [
        '1604496473403393', // #xuhuong
        '84329426',         // #tiktokvietnam
        '57577487',         // #haihuoc
        '1592807407865858', // #lienquanmobile
        '1629672722739202', // #nhacremix
        '1608116289805313', // #amthuc
        '34162206',         // #bongda
        '1607911407427585', // #congnghe
        '198118',           // #vietnam
    ];

    $seen = [];
    $videos = [];
    $appendList = function ($items) use (&$seen, &$videos): void {
        if (!is_array($items)) return;
        foreach ($items as $item) {
            if (!is_array($item)) continue;
            $v = normalize_tikwm_video($item);
            if ($v && !isset($seen[$v['id']])) {
                $seen[$v['id']] = true;
                $videos[] = $v;
            }
        }
    };

    if ($cursor === 0) {
        $raw = http_get_json("https://www.tikwm.com/api/feed/list?region={$region}&count=30");
        $appendList($raw['data'] ?? []);
        if (count($videos) < 16) {
            usleep(1_150_000);
            $cid = $vnChallenges[((int)(time() / 45)) % count($vnChallenges)];
            $extra = http_get_json("https://www.tikwm.com/api/challenge/posts?challenge_id={$cid}&count=25&cursor=0");
            $appendList($extra['data']['videos'] ?? []);
        }
    } else {
        $cidIdx = ($cursor - 1) % count($vnChallenges);
        $cid = $vnChallenges[$cidIdx];
        $pageCursor = (int)floor(($cursor - 1) / count($vnChallenges)) * 25;
        $raw = http_get_json("https://www.tikwm.com/api/challenge/posts?challenge_id={$cid}&count=25&cursor={$pageCursor}");
        $appendList($raw['data']['videos'] ?? []);

        // Nếu chạm giới hạn 1 req/giây của TikWM -> nghỉ 1.15s rồi kéo luồng ngẫu nhiên VN để không bao giờ đứt mạch!
        if (count($videos) < 8) {
            usleep(1_150_000);
            $fallbackList = http_get_json("https://www.tikwm.com/api/feed/list?region={$region}&count=30");
            $appendList($fallbackList['data'] ?? []);
        }
    }

    $source = 'tiktok_live';
    if (empty($videos)) {
        $source = 'fallback';
        $videos = fallback_tiktok_videos();
    }

    $payload = ['ok' => true, 'source' => $source, 'region' => $region, 'cursor' => $cursor, 'videos' => $videos];
    if ($cursor === 0 && $source === 'tiktok_live' && count($videos) >= 12) {
        @file_put_contents($cacheFile, json_encode($payload, JSON_UNESCAPED_UNICODE));
    }
    respond(200, $payload);
}

function handle_tiktok_search(string $cacheDir, string $q, int $count, int $cursor = 0): void {
    $cleanQ = ltrim(trim($q), '#');
    if ($cleanQ === '') respond(400, ['ok' => false, 'error' => 'Nhập từ khoá hoặc #hashtag để tìm video TikTok.']);

    $cidCache = "{$cacheDir}/cid_" . md5(mb_strtolower($cleanQ)) . '.txt';
    $cid = '';
    if (file_exists($cidCache) && (time() - filemtime($cidCache)) < 86400) {
        $cid = trim((string)file_get_contents($cidCache));
    }

    if ($cid === '') {
        $compactQ = preg_replace('/\s+/', '', $cleanQ) ?: $cleanQ;
        $chRes = http_get_json('https://www.tikwm.com/api/challenge/search?keywords=' . urlencode($compactQ) . '&count=5');
        $chList = $chRes['data']['challenge_list'] ?? [];
        if (is_array($chList) && !empty($chList[0]['id'])) {
            $cid = (string)$chList[0]['id'];
            @file_put_contents($cidCache, $cid);
        }
        usleep(1_150_000);
    }

    $videos = [];
    if ($cid !== '') {
        $raw = http_get_json("https://www.tikwm.com/api/challenge/posts?challenge_id={$cid}&count=" . max(20, $count) . "&cursor={$cursor}");
        $list = $raw['data']['videos'] ?? [];
        if (is_array($list)) {
            foreach ($list as $item) {
                $v = normalize_tikwm_video($item);
                if ($v) $videos[] = $v;
            }
        }
    }

    if (empty($videos)) {
        $rawList = http_get_json("https://www.tikwm.com/api/feed/list?region=VN&count=30");
        if (is_array($rawList['data'] ?? null)) {
            foreach ($rawList['data'] as $item) {
                $v = normalize_tikwm_video($item);
                if ($v) $videos[] = $v;
            }
        }
    }

    respond(200, ['ok' => true, 'source' => 'tiktok_search', 'query' => $q, 'cursor' => $cursor, 'videos' => $videos]);
}

function handle_tiktok_resolve(string $tiktokUrl): void {
    if ($tiktokUrl === '' || stripos($tiktokUrl, 'tiktok') === false) {
        respond(400, ['ok' => false, 'error' => 'Vui lòng dán link TikTok hợp lệ.']);
    }
    $raw = http_get_json('https://www.tikwm.com/api/?url=' . urlencode($tiktokUrl) . '&hd=1');
    $video = (is_array($raw) && isset($raw['data']) && is_array($raw['data'])) ? normalize_tikwm_video($raw['data'], true) : null;
    if (!$video) respond(404, ['ok' => false, 'error' => 'Không trích xuất được video từ link TikTok này.']);
    respond(200, ['ok' => true, 'video' => $video]);
}

function handle_get_tiktok_comments(PDO $db, string $videoId): void {
    if ($videoId === '') respond(200, ['ok' => true, 'comments' => []]);
    $rawId = preg_replace('/^tt_/', '', $videoId);

    // 1. Lấy bình luận từ thành viên SuperApp đã đăng trên server
    $stmt = $db->prepare('SELECT * FROM tiktok_comments WHERE video_id = ? OR video_id = ? ORDER BY created_at DESC LIMIT 50');
    $stmt->execute([$videoId, $rawId]);
    $merged = [];
    foreach ($stmt->fetchAll() as $r) {
        $merged[] = [
            'id' => (string)$r['id'],
            'author_name' => (string)$r['author_name'],
            'author_username' => (string)$r['author_username'],
            'author_avatar' => (string)$r['author_avatar'],
            'content' => (string)$r['content'],
            'likes_count' => (int)$r['likes_count'],
            'timestamp' => (int)$r['created_at'],
            'source' => 'superapp',
        ];
    }

    // 2. Lấy thêm bình luận thật từ TikTok (TikWM comment/list)
    if (ctype_digit($rawId)) {
        $raw = http_get_json("https://www.tikwm.com/api/comment/list?url={$rawId}&count=25");
        $list = $raw['data']['comments'] ?? [];
        if (is_array($list)) {
            foreach ($list as $c) {
                $u = is_array($c['user'] ?? null) ? $c['user'] : [];
                $avatar = (string)($u['avatar'] ?? '');
                if (str_starts_with($avatar, '/')) $avatar = 'https://www.tikwm.com' . $avatar;
                $merged[] = [
                    'id' => 'ttc_' . (string)($c['id'] ?? bin2hex(random_bytes(4))),
                    'author_name' => (string)($u['nickname'] ?? $u['unique_id'] ?? 'Người dùng TikTok'),
                    'author_username' => (string)($u['unique_id'] ?? 'tiktok'),
                    'author_avatar' => $avatar,
                    'content' => (string)($c['text'] ?? ''),
                    'likes_count' => (int)($c['digg_count'] ?? 0),
                    'timestamp' => (int)($c['create_time'] ?? time()),
                    'source' => 'tiktok',
                ];
            }
        }
    }

    respond(200, ['ok' => true, 'comments' => $merged]);
}

function handle_post_tiktok_comment(PDO $db, ?array $user, array $body): void {
    $videoId = trim((string)($body['video_id'] ?? ''));
    $content = trim((string)($body['content'] ?? ''));
    if ($videoId === '' || $content === '') {
        respond(400, ['ok' => false, 'error' => 'Nhập nội dung bình luận.']);
    }

    $authorName = $user ? (string)$user['display_name'] : trim((string)($body['author_name'] ?? 'Thành viên SuperApp'));
    $authorUser = $user ? (string)$user['username'] : 'superapp_guest';
    $authorAvatar = $user ? (string)$user['avatar_url'] : '';
    $id = 'ttsc_' . bin2hex(random_bytes(6));
    $now = time();

    $db->prepare('INSERT INTO tiktok_comments (id, video_id, author_name, author_username, author_avatar, content, likes_count, created_at) VALUES (?, ?, ?, ?, ?, ?, 1, ?)')
        ->execute([$id, $videoId, $authorName, $authorUser, $authorAvatar, mb_substr($content, 0, 500), $now]);

    respond(200, [
        'ok' => true,
        'comment' => [
            'id' => $id,
            'author_name' => $authorName,
            'author_username' => $authorUser,
            'author_avatar' => $authorAvatar,
            'content' => $content,
            'likes_count' => 1,
            'timestamp' => $now,
            'source' => 'superapp',
        ],
    ]);
}

function normalize_tikwm_video(array $item, bool $allowLarge = false): ?array {
    // Lọc bỏ các video dài >3 phút hoặc nặng >15MB trong luồng lướt nhanh (nguyên nhân chính gây khựng AVPlayer & vượt trần cache Rust!)
    $size = (int)($item['size'] ?? 0);
    $wmSize = (int)($item['wm_size'] ?? 0);
    $duration = (int)($item['duration'] ?? 0);
    $maxFastBytes = 14 * 1024 * 1024;

    if (!$allowLarge && $duration > 180) {
        return null;
    }

    $play = (string)($item['play'] ?? '');
    if (!$allowLarge && $size > $maxFastBytes) {
        if ($wmSize > 0 && $wmSize <= $maxFastBytes && !empty($item['wmplay'])) {
            $play = (string)$item['wmplay'];
        } else {
            return null;
        }
    }
    if ($play === '') {
        $play = (string)($item['wmplay'] ?? $item['hdplay'] ?? '');
    }
    if ($play === '') return null;
    if (str_starts_with($play, '/')) $play = 'https://www.tikwm.com' . $play;
    $cover = (string)($item['cover'] ?? $item['origin_cover'] ?? '');
    if (str_starts_with($cover, '/')) $cover = 'https://www.tikwm.com' . $cover;

    $authorObj = is_array($item['author'] ?? null) ? $item['author'] : [];
    $uniqueId = (string)($authorObj['unique_id'] ?? 'tiktok_creator');
    $nickname = (string)($authorObj['nickname'] ?? $uniqueId);
    $avatar = (string)($authorObj['avatar'] ?? '');
    if (str_starts_with($avatar, '/')) $avatar = 'https://www.tikwm.com' . $avatar;

    $musicInfo = is_array($item['music_info'] ?? null) ? $item['music_info'] : [];
    $musicTitle = (string)($musicInfo['title'] ?? 'Âm thanh gốc - ' . $nickname);

    return [
        'id' => 'tt_' . (string)($item['video_id'] ?? $item['id'] ?? substr(md5($play), 0, 12)),
        'play_url' => $play,
        'cover_url' => $cover,
        'author_username' => '@' . ltrim($uniqueId, '@'),
        'author_name' => $nickname,
        'author_avatar' => $avatar,
        'title' => (string)($item['title'] ?? 'Video thịnh hành TikTok VN'),
        'music_title' => $musicTitle,
        'likes_count' => (int)($item['digg_count'] ?? 0),
        'comments_count' => (int)($item['comment_count'] ?? 0),
        'shares_count' => (int)($item['share_count'] ?? 0),
    ];
}

function fallback_tiktok_videos(): array {
    return [
        [
            'id' => 'tt_fallback_01',
            'play_url' => 'https://commondatastorage.googleapis.com/gtv-videos-bucket/sample/ForBiggerBlazes.mp4',
            'cover_url' => '',
            'author_username' => '@tuandat.rust',
            'author_name' => 'SuperApp Rust Engine',
            'author_avatar' => '',
            'title' => 'Lõi Rust pre-fetch video vào đĩa — vuốt mượt 0ms!',
            'music_title' => 'Âm thanh gốc - SuperApp VN',
            'likes_count' => 1842,
            'comments_count' => 94,
            'shares_count' => 210,
        ],
    ];
}

function http_get_json(string $url): ?array {
    $ch = curl_init($url);
    curl_setopt_array($ch, [
        CURLOPT_RETURNTRANSFER => true,
        CURLOPT_FOLLOWLOCATION => true,
        CURLOPT_TIMEOUT => 12,
        CURLOPT_USERAGENT => 'Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148',
        CURLOPT_HTTPHEADER => ['Accept: application/json'],
    ]);
    $raw = curl_exec($ch);
    curl_close($ch);
    if (!is_string($raw) || $raw === '') return null;
    $json = json_decode($raw, true);
    return is_array($json) ? $json : null;
}

// ============================================================================
// HELPERS: AUTH TOKEN, ADMIN TOKEN, IMAGE UPLOAD, ROUTING, FORMATTERS
// ============================================================================

function resolve_route(): string {
    if (!empty($_GET['route'])) {
        return '/' . ltrim((string)$_GET['route'], '/');
    }
    $uriPath = (string)parse_url($_SERVER['REQUEST_URI'] ?? '/', PHP_URL_PATH);
    $scriptDir = rtrim(str_replace('\\', '/', dirname($_SERVER['SCRIPT_NAME'] ?? '')), '/');
    if ($scriptDir !== '' && $scriptDir !== '/' && str_starts_with($uriPath, $scriptDir)) {
        $uriPath = substr($uriPath, strlen($scriptDir));
    }
    $uriPath = preg_replace('#^/index\.php#', '', $uriPath);
    $uriPath = '/' . ltrim((string)$uriPath, '/');
    return rtrim($uriPath, '/') ?: '/';
}

function get_bearer_token(): string {
    $hdr = $_SERVER['HTTP_AUTHORIZATION'] ?? $_SERVER['REDIRECT_HTTP_AUTHORIZATION'] ?? '';
    if ($hdr === '' && function_exists('apache_request_headers')) {
        $all = apache_request_headers();
        $hdr = $all['Authorization'] ?? $all['authorization'] ?? '';
    }
    return preg_match('/Bearer\s+(\S+)/i', (string)$hdr, $m) ? $m[1] : '';
}

function make_token(array $cfg, string $userId): string {
    $secret = (string)($cfg['APP_SECRET'] ?? 'superapp_default_secret');
    $exp = time() + 86400 * 30;
    $payload = rtrim(strtr(base64_encode(json_encode(['uid' => $userId, 'exp' => $exp])), '+/', '-_'), '=');
    $sig = rtrim(strtr(base64_encode(hash_hmac('sha256', $payload, $secret, true)), '+/', '-_'), '=');
    return $payload . '.' . $sig;
}

function make_admin_token(array $cfg): string {
    $secret = (string)($cfg['APP_SECRET'] ?? 'superapp_default_secret');
    $exp = time() + 86400 * 7;
    $payload = rtrim(strtr(base64_encode(json_encode(['role' => 'admin', 'exp' => $exp])), '+/', '-_'), '=');
    $sig = rtrim(strtr(base64_encode(hash_hmac('sha256', $payload, $secret, true)), '+/', '-_'), '=');
    return $payload . '.' . $sig;
}

function require_admin(array $cfg): void {
    $token = get_bearer_token();
    $parts = explode('.', $token);
    if (count($parts) !== 2) respond(401, ['ok' => false, 'error' => 'Cần đăng nhập Quản trị viên.']);
    $secret = (string)($cfg['APP_SECRET'] ?? 'superapp_default_secret');
    $expected = rtrim(strtr(base64_encode(hash_hmac('sha256', $parts[0], $secret, true)), '+/', '-_'), '=');
    if (!hash_equals($expected, $parts[1])) respond(401, ['ok' => false, 'error' => 'Phiên quản trị không hợp lệ.']);
    $data = json_decode((string)base64_decode(strtr($parts[0], '-_', '+/')), true);
    if (!is_array($data) || ($data['role'] ?? '') !== 'admin' || ((int)($data['exp'] ?? 0)) < time()) {
        respond(401, ['ok' => false, 'error' => 'Phiên quản trị đã hết hạn. Hãy đăng nhập lại!']);
    }
}

function verify_token_uid_stateless(array $cfg): ?string {
    $token = get_bearer_token();
    $parts = explode('.', $token);
    if (count($parts) !== 2) return null;
    $secret = (string)($cfg['APP_SECRET'] ?? 'superapp_default_secret');
    $expected = rtrim(strtr(base64_encode(hash_hmac('sha256', $parts[0], $secret, true)), '+/', '-_'), '=');
    if (!hash_equals($expected, $parts[1])) return null;
    $data = json_decode((string)base64_decode(strtr($parts[0], '-_', '+/')), true);
    if (!is_array($data) || empty($data['uid']) || ((int)($data['exp'] ?? 0)) < time()) return null;
    return (string)$data['uid'];
}

function try_auth(PDO $db, array $cfg): ?array {
    $uid = verify_token_uid_stateless($cfg);
    if ($uid === null) return null;
    $stmt = $db->prepare('SELECT * FROM users WHERE id = ?');
    $stmt->execute([$uid]);
    $u = $stmt->fetch();
    if (!$u || (int)($u['is_banned'] ?? 0) === 1) return null;
    return $u;
}

function require_auth(PDO $db, array $cfg): array {
    $u = try_auth($db, $cfg);
    if (!$u) respond(401, ['ok' => false, 'error' => 'Phiên đăng nhập không hợp lệ hoặc tài khoản đã bị khoá.']);
    $now = time();
    // Chỉ cập nhật last_seen vào SQLite mỗi 30 giây để tránh khoá ghi WAL khi gọi điện / lướt nhanh!
    if ($now - (int)($u['last_seen'] ?? 0) >= 30) {
        $db->prepare('UPDATE users SET last_seen = ? WHERE id = ?')->execute([$now, $u['id']]);
        $u['last_seen'] = $now;
    }
    return $u;
}

function save_base64_image(array $cfg, string $uploadDir, string $folder, string $b64): ?string {
    $clean = preg_replace('#^data:image/\w+;base64,#i', '', trim($b64));
    $bin = base64_decode((string)$clean, true);
    if ($bin === false || strlen($bin) < 32 || strlen($bin) > 4 * 1024 * 1024) return null;
    $info = @getimagesizefromstring($bin);
    if (!$info) return null;
    $ext = match ($info['mime'] ?? '') {
        'image/png' => 'png',
        'image/webp' => 'webp',
        default => 'jpg',
    };
    $file = bin2hex(random_bytes(10)) . '.' . $ext;
    if (@file_put_contents("{$uploadDir}/{$folder}/{$file}", $bin) === false) return null;
    $baseUrl = rtrim((string)($cfg['PUBLIC_BASE_URL'] ?? 'https://nexusaivn.site/superapp-api'), '/');
    return "{$baseUrl}/uploads/{$folder}/{$file}";
}

function format_user(PDO $db, array $u): array {
    $id = (string)$u['id'];
    $friendsCnt = (int)$db->query("SELECT COUNT(*) FROM friendships WHERE status = 'accepted' AND (requester_id = " . $db->quote($id) . " OR addressee_id = " . $db->quote($id) . ")")->fetchColumn();
    $groupsCnt = (int)$db->query("SELECT COUNT(*) FROM chat_members cm INNER JOIN chats c ON c.id = cm.chat_id WHERE c.is_group = 1 AND cm.user_id = " . $db->quote($id))->fetchColumn();
    $postsCnt = (int)$db->query("SELECT COUNT(*) FROM posts WHERE author_id = " . $db->quote($id))->fetchColumn();

    $phone = (string)($u['phone'] ?? '');
    if ($phone === '' && str_ends_with((string)$u['email'], '@phone.superapp.vn')) {
        $phone = str_replace('@phone.superapp.vn', '', (string)$u['email']);
    }

    return [
        'id' => $id,
        'phone' => $phone,
        'email' => (string)$u['email'],
        'username' => (string)$u['username'],
        'display_name' => (string)$u['display_name'],
        'avatar_url' => (string)$u['avatar_url'],
        'cover_url' => (string)$u['cover_url'],
        'bio' => (string)$u['bio'],
        'status_text' => (string)$u['status_text'],
        'friends_count' => $friendsCnt,
        'groups_count' => $groupsCnt,
        'posts_count' => $postsCnt,
    ];
}

function format_public_user(PDO $db, array $u, string $viewerId): array {
    $otherId = (string)$u['id'];
    $stmt = $db->prepare('SELECT * FROM friendships WHERE (requester_id = ? AND addressee_id = ?) OR (requester_id = ? AND addressee_id = ?) LIMIT 1');
    $stmt->execute([$viewerId, $otherId, $otherId, $viewerId]);
    $rel = $stmt->fetch();
    $relStatus = 'none';
    if ($rel) {
        if ($rel['status'] === 'accepted') $relStatus = 'friends';
        elseif ($rel['requester_id'] === $viewerId) $relStatus = 'outgoing';
        else $relStatus = 'incoming';
    }

    return [
        'id' => $otherId,
        'username' => (string)$u['username'],
        'display_name' => (string)$u['display_name'],
        'avatar_url' => (string)$u['avatar_url'],
        'bio' => (string)$u['bio'],
        'status_text' => (string)$u['status_text'],
        'is_online' => (time() - (int)$u['last_seen']) < 300,
        'relation' => $relStatus,
    ];
}

function respond(int $status, array $payload): never {
    http_response_code($status);
    echo json_encode($payload, JSON_UNESCAPED_UNICODE | JSON_UNESCAPED_SLASHES);
    exit;
}
