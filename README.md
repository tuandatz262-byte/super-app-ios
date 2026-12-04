# SuperApp iOS — Rust Core (UniFFI) + SwiftUI

Ứng dụng iOS Native hiệu năng cao kết hợp lõi **Rust Core (`super_app_core`)** và giao diện **SwiftUI**, tích hợp quy trình **GitHub Actions tự động đóng gói `SuperApp-Unsigned.ipa`** trên máy chủ macOS Xcode (`macos-15-intel` / `macos-26`) để tự ký (Sign) cài lên iPhone.

## Tính năng chính
1. **SuperChat (Local-First SQLite WAL + Async WebSocket TLS)**
   - Lưu tin nhắn trực tiếp vào SQLite chế độ `WAL` do Rust quản lý (`<1ms` phản hồi tức thì, chạy mượt cả khi offline).
   - Hỗ trợ kết nối WebSocket thật (`ws://` / `wss://` qua Apple `Security.framework`), tìm kiếm hội thoại, gợi ý nhắn nhanh 1 chạm.
2. **Video Call HD & Gaming Voice Mode (Chống nhảy Ping)**
   - `AudioSessionManager` cấu hình `AVAudioSession` chế độ `.voiceChat` + `.mixWithOthers` + bộ đệm `10ms` để **vừa chơi game vừa gọi thoại không bị mất tiếng game**.
   - Thanh gọi nổi xuyên suốt 3 Tab + bảng điều khiển Fullscreen hiển thị băng thông (`20 kbps Opus DTX`), Micro, Camera, Loa ngoài.
3. **Short Video Feed (Lướt dọc kiểu TikTok + Rust Disk Pre-fetcher)**
   - Lõi Rust tải ngầm sẵn 3MB đầu của video tiếp theo vào bộ nhớ đệm đĩa (ghi nguyên tử `.part` -> `.mp4`).
   - Tự động dừng tải video nền ngay khi phát hiện cuộc gọi hoặc bật **Gaming Mode** để nhường 100% băng thông cho game.
4. **Tab Lõi Rust & Cài đặt**
   - Theo dõi trực tiếp SQLite WAL, cấu hình WebSocket URL/Token, xem dung lượng bộ nhớ đệm Video & xoá cache LRU 1 chạm, đổi giao diện Tối/Sáng/Hệ thống.

## Cách tải file `.IPA` về ký lên iPhone
1. Vào tab **Actions** trên GitHub Repository này -> chọn workflow **Build Unsigned iOS IPA (Rust + SwiftUI)**.
2. Đợi tiến trình chạy xong hiện dấu tích xanh.
3. Kéo xuống mục **Artifacts** -> tải **`SuperApp-Unsigned-IPA.zip`** -> giải nén lấy **`SuperApp-Unsigned.ipa`**.
4. Dùng **Sideloadly, AltStore, SideStore, ESign hoặc Scarlet** ký chứng chỉ cá nhân và cài trực tiếp lên iPhone.
