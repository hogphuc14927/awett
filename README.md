# Awe TikTok

Ứng dụng TikTok quốc tế bên thứ ba cho iOS (yêu cầu **iOS 26+**), được chuyển đổi từ mã nguồn mở [Awe](https://github.com/huami1314/Awe) (GPL-3.0).

## Tính năng chính

- **Xem video**: Đề xuất (For You), Đang follow, Khám phá (Explore), TikTok LIVE, hỗ trợ ảnh bộ (Photo Mode), chọn chất lượng, tốc độ phát, lưu video/ảnh về máy, Picture-in-Picture, nghe nền.
- **Tương tác**: Thích, lưu yêu thích, không quan tâm, follow/huỷ follow, xem & viết/trả lời/thích/xoá bình luận.
- **Đăng nhập TikTok**: Đăng nhập trực tiếp qua trang chính thức của TikTok (QR, SĐT/Email, Google, Apple, Facebook, xử lý captcha trực tiếp), hỗ trợ xuất/nhập phiên đăng nhập.
- **Tin nhắn & Thông báo**: Nhắn tin trực tiếp đầy đủ tính năng (chat 1-1, gửi ảnh/sticker/video, reaction, tin nhắn chờ) và xem thông báo tương tác (thích, bình luận, nhắc đến, follower).
- **Tìm kiếm**: Tìm video, tìm người dùng, gợi ý tìm kiếm và xu hướng.

## Build tệp `.ipa` bằng GitHub Actions

1. Tạo một repository mới trên GitHub của bạn (có thể để Private hoặc Public).
2. Đẩy mã nguồn thư mục này lên nhánh `main`:
   ```bash
   git remote set-url origin https://github.com/<ten-cua-ban>/<ten-repo>.git
   git add -A
   git commit -m "Port Awe to international TikTok"
   git push -u origin main
   ```
3. Mở tab **Actions** trên GitHub → chọn workflow **Build TikTok IPA** → chờ chạy xong rồi tải Artifact **AweTikTok-IPA** (`AweTikTok.ipa`).
4. Ký và cài lên iPhone bằng chứng chỉ của bạn (AltStore, SideStore, TrollStore, ESign, Sideloadly...).

## Lưu ý

- Ứng dụng hoạt động dựa trên giao diện và API web của TikTok quốc tế. Nếu TikTok yêu cầu xác minh (captcha), mở **Cài đặt › Mở trang TikTok (xác minh / captcha)** để xác minh một lần.
- Phát hành theo giấy phép [GPL-3.0](LICENSE).
