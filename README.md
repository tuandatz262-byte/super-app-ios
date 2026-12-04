# SuperApp VN v2.2.0 — iOS (Rust Core + SwiftUI) & Android (Native APK) + PHP 8 SQLite WAL Backend

Siêu ứng dụng đa nền tảng **iPhone + Android dùng chung 1 tài khoản & hệ sinh thái** (kết hợp **Messenger + Telegram + Zalo + Discord + Facebook + TikTok**), kết nối trực tiếp Backend **PHP 8 + SQLite WAL** tại **`https://nexusaivn.site/superapp-api/`**.

## Kiến trúc đa nền tảng (iPhone ↔ Android dùng chung 100%)
- **iOS (`ios-app/` + `rust-core/`)**: Lõi **Rust Core (`super_app_core` + UniFFI 0.28)**, **SwiftUI**, **Apple CallKit**, trình cuộn dọc **`UIPageViewController`** tràn 100% 4 cạnh + chỉ giữ 1 `AVPlayer` hoạt động (chống văng app OOM).
- **Android (`android-app/`)**: Ứng dụng Native thuần **Android SDK 35** (siêu nhẹ ~90 KB, chạy mượt từ Android 8.0 → Android 15), trình phát **TikTok `TextureView` center-crop tràn 100% 4 cạnh** + chỉ giữ 1 `MediaPlayer` chống văng app, **SQLite WAL**, **Camera2 HD**, bộ tổng hợp âm thanh **PCM 44.1kHz**, đồng bộ realtime 100% tài khoản, chat, bảng tin, bạn bè và cuộc gọi với iPhone!
- **Backend & Admin (`server-php/`)**: PHP 8 + SQLite WAL tại `https://nexusaivn.site/`.

## Tính năng nổi bật v2.2.0
1. **Android ↔ iPhone dùng chung 1 hệ sinh thái**
   - Đăng nhập cùng 1 tài khoản Gmail/OTP (`@username`), nhắn tin 1-1 & nhóm chat kèm gửi ảnh, thả cảm xúc Emoji (`❤️ 😂 👍 🔥 😮`), đăng bài & bình luận trên Bảng tin, tìm `@username` kết bạn, và **gọi thoại / Video Call HD / Gaming Voice 20kbps** đổ chuông qua lại giữa máy Android và iPhone.
2. **TikTok VN Tràn viền 100% + Hàng đợi Trượt 20 / +20 / 50 (Chống văng app)**
   - Mở trước **20 video** → tự tải ngầm gối đầu **+20 video** (`1/40`) → khi xem xong 20 video đầu tự động **xoá 20 video cũ khỏi RAM & dọn cache đĩa `<= 50 MB`** rồi tải tiếp **+20 video** mới không trùng lặp, giữ trần an toàn **tối đa 50 video**.
   - Hỗ trợ **Bình luận TikTok thật + gửi bình luận mới**, **Chia sẻ**, **Tìm theo `#hashtag`**, và **Dán link TikTok phát không logo**.
3. **Đóng gói nhanh**
   - **Android APK (chạy được trên mọi Linux/macOS có Android SDK)**:
     ```bash
     ./android-app/build-apk.sh
     # Đầu ra: build/SuperApp-VN-Android-v2.2.0.apk (đã ký v1+v2+v3 sẵn cài đặt)
     ```
   - **iOS IPA**: Workflow `.github/workflows/build-ipa.yml` (chạy thủ công `workflow_dispatch` hoặc tag `v*`).
