# LG Kids Guard (Flutter Mobile App)

Ứng dụng điện thoại kết nối Tivi LG webOS qua Wi-Fi nội bộ (giao thức SSAP WebSocket), tự động tính giờ khi trẻ mở YouTube (`youtube.leanback.v4`), gửi thông báo cảnh báo lên màn hình Tivi trước 5 phút và 1 phút, tự động đóng & khóa YouTube khi hết 60 phút, và yêu cầu mật khẩu phụ huynh để mở lại.

## 1. Bật kết nối trên Tivi LG
1. Trên Tivi LG, vào **Cài đặt → Mạng** (hoặc **Cài đặt → Cài đặt chung → Thiết bị → Thiết bị bên ngoài → LG Connect Apps**) và bật **LG Connect Apps**.
2. Xem địa chỉ IP của Tivi trong **Cài đặt → Mạng → Kết nối Wi-Fi** (ví dụ: `192.168.1.105`).
3. Đảm bảo điện thoại và Tivi dùng chung một mạng Wi-Fi.

## 2. Biên dịch file cài đặt APK cho Android
Yêu cầu máy tính đã cài [Flutter SDK](https://docs.flutter.dev/get-started/install):

```bash
flutter pub get
flutter build apk --release
```

File cài đặt nằm tại `build/app/outputs/flutter-apk/app-release.apk`. Chép file này vào điện thoại Android để cài đặt.

## 3. Ghép đôi & Sử dụng
- Mở app **LG Kids Guard**, nhập IP Tivi LG (bật tùy chọn **WSS 3001** nếu Tivi đời 2023 trở về sau) và nhấn **Kết nối**.
- Chọn **Chấp nhận (Accept)** trên màn hình Tivi LG ở lần kết nối đầu tiên (khóa ghép đôi sẽ tự lưu cho các lần sau).
- Mật khẩu phụ huynh mặc định: **`1234`** (có thể đổi ngay trong tab **Cài đặt**).
