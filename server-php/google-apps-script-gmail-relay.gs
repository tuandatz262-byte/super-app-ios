// TÙY CHỌN DỰ PHÒNG NẾU HOSTING MIỄN PHÍ CHẶN CỔNG SMTP 465/587
// 1. Vào https://script.google.com -> Dự án mới -> dán đoạn code này.
// 2. Đặt SECRET_KEY giống GMAIL_SCRIPT_KEY trên hosting.
// 3. Bấm Triển khai (Deploy) -> Ứng dụng web (Web App) -> Ai có quyền truy cập: Bất kỳ ai -> Copy URL dán vào GMAIL_SCRIPT_URL.

const SECRET_KEY = "SUPERAPP_GMAIL_RELAY_KEY";

function doPost(e) {
  try {
    const data = JSON.parse(e.postData.contents);
    if (data.key !== SECRET_KEY) {
      return ContentService.createTextOutput(JSON.stringify({ ok: false, error: "Unauthorized" }))
        .setMimeType(ContentService.MimeType.JSON);
    }
    MailApp.sendEmail({
      to: data.to,
      subject: data.subject,
      htmlBody: data.html,
      name: data.from_name || "SuperApp VN"
    });
    return ContentService.createTextOutput(JSON.stringify({ ok: true }))
      .setMimeType(ContentService.MimeType.JSON);
  } catch (err) {
    return ContentService.createTextOutput(JSON.stringify({ ok: false, error: String(err) }))
      .setMimeType(ContentService.MimeType.JSON);
  }
}
