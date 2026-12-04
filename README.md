# SuperApp VN iOS v2.0 — Rust Core (UniFFI) + SwiftUI + CallKit + TikTok + PHP 8 Backend

Siêu ứng dụng iOS Native kết hợp **Messenger + Telegram + Zalo + Discord + Facebook + TikTok**, vận hành bằng lõi **Rust Core (`super_app_core`)**, giao diện **SwiftUI + Apple CallKit**, cùng Backend **PHP 8 + SQLite WAL** chạy trực tiếp trên x10Hosting (`https://nexusaivn.site/superapp-api/`).

## Tính năng nổi bật v2.0
1. **Cuộc gọi CallKit thật + Hiệu ứng âm thanh + Camera HD + Gaming Voice Mode**
   - Tích hợp **Apple CallKit (`CXProvider`)**: hiện cuộc gọi thật trên màn hình khoá iPhone, thanh xanh trạng thái / Dynamic Island, đồng bộ Mute & Cúp máy với hệ thống iOS.
   - **Bộ tổng hợp âm thanh thật (PCM WAV)**: chuông chờ `tút... tút...`, nhạc chuông cuộc gọi đến + rung, âm thanh kết nối / cúp máy kiểu Discord, âm thanh Gaming Mode và gửi/nhận tin nhắn.
   - **Camera thật (`AVCaptureSession`)** hỗ trợ lật Camera Trước/Sau khi gọi Video Call + **đo sóng giọng nói Micro thật** theo thời gian thực.
   - **Gaming Voice Mode (`10ms`, `mixWithOthers`, `20kbps`)**: vừa chơi game vừa gọi thoại không mất tiếng game, tự dừng tải video nền chống nhảy Ping.
2. **Video ngắn đấu trực tiếp từ TikTok + Bộ đệm đĩa Rust 0ms**
   - Luồng **TikTok Đề xuất VN**, **Tìm kiếm TikTok theo từ khoá / `#hashtag`**, và **Dán link TikTok phát HD không logo**.
   - Tích hợp lõi Rust Disk Pre-Fetcher tự lưu đệm video vào bộ nhớ máy để vuốt 0ms.
3. **Tài khoản Gmail + Xác thực OTP 6 số qua Gmail + Trang cá nhân**
   - Đăng ký bằng **Gmail, mật khẩu, tên hiển thị, `@username`**, nhận **mã OTP 6 chữ số gửi thẳng tới Gmail** (hỗ trợ Gmail SMTP SSL/STARTTLS và Google Apps Script HTTPS Relay).
   - **Trang cá nhân đầy đủ**: đổi **Ảnh đại diện**, **Ảnh bìa** từ Thư viện ảnh iPhone, tiểu sử (Bio), trạng thái hoạt động (Đang rảnh / Đang leo Rank 🎮 / Không làm phiền).
4. **Mạng xã hội hợp nhất (5 Tab)**
   - **Chat**: Bạn bè Online, tạo **Nhóm Chat / Squad Voice**, gửi ảnh từ iPhone, thả cảm xúc Emoji (`❤️ 🔥 😂 👍 🎮`), mời thêm thành viên bằng `@username`, gọi CallKit 1 chạm.
   - **Bảng tin**: Đăng trạng thái + ảnh thật, thả tim & bình luận trực tiếp.
   - **TikTok**: Xem & tìm video trực tiếp từ TikTok.
   - **Bạn bè & `@User`**: Tìm toàn hệ thống theo `@username`, gửi/chấp nhận lời mời kết bạn.
   - **Cá nhân & Lõi Rust**: Chỉnh sửa hồ sơ, Test cuộc gọi đến CallKit toàn màn hình, cấp đủ 5 quyền iPhone (Micro, Camera, Thông báo, Ảnh, Danh bạ), chẩn đoán SQLite WAL & dọn cache LRU.

## Triển khai Backend lên x10Hosting (`nexusaivn.site/superapp-api/`)
Thêm các **GitHub Repository Secrets** trong repo `tuandatzdemo-cyber/super-app-ios` → *Settings → Secrets and variables → Actions*:
- `FTP_SERVER`, `FTP_USERNAME`, `FTP_PASSWORD`: Thông tin FTPS x10Hosting (giống web `nexusaivn.site`).
- `SMTP_USER`: Địa chỉ Gmail gửi OTP (VD: `tenban@gmail.com`).
- `SMTP_PASS`: **Mật khẩu ứng dụng (App Password) 16 ký tự** của Google Account (tạo tại *Tài khoản Google → Bảo mật → Xác minh 2 bước → Mật khẩu ứng dụng*).
- `APP_SECRET`: Chuỗi bí mật bất kỳ (tối thiểu 32 ký tự) để ký phiên đăng nhập.
- *(Tuỳ chọn nếu x10Hosting chặn cổng SMTP 465/587)*: `GMAIL_SCRIPT_URL` & `GMAIL_SCRIPT_KEY` từ file `server-php/google-apps-script-gmail-relay.gs`.

Sau khi lưu Secrets, vào tab **Actions → Deploy SuperApp PHP Backend to x10Hosting → Run workflow** để tự động đẩy API lên `public_html/superapp-api/` (không đụng chạm trang chủ `nexusaivn.site`).
