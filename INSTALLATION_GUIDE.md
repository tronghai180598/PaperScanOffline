# Hướng dẫn cài đặt PaperScan Offline

Có hai cách:
- **Cách A – Chỉ có máy Windows** (khuyên dùng nếu không có Mac): GitHub build trên Mac cloud, cài lên iPhone từ Windows.
- **Cách B – Có máy Mac**: build trực tiếp bằng Xcode (mục 1–6 bên dưới).

## Cách A – Không có Mac (Windows + iPhone)

### A1. Build trên GitHub (miễn phí)
1. Tạo tài khoản tại github.com, tạo một repository (để **Public** thì phút build macOS miễn phí không giới hạn;
   Private cũng được nhưng chỉ có hạn mức phút miễn phí mỗi tháng, máy macOS tính gấp 10 lần).
2. Đưa toàn bộ thư mục `PaperScanOffline` lên repository (bằng `git push`, hoặc kéo-thả file trên web GitHub –
   nhớ giữ cả thư mục ẩn `.github`).
3. Mở tab **Actions** → workflow **iOS build & test** tự chạy (hoặc bấm **Run workflow**).
4. Sau ~10–20 phút, mở lần chạy đó:
   - Job **Chạy XCTest**: xanh = test đạt; đỏ = tải `test-results` để xem lỗi.
   - Mục **Artifacts** → tải **PaperScanOffline-ipa** (file zip chứa `PaperScanOffline-unsigned.ipa`).

### A2. Cài IPA lên iPhone từ Windows
Apple yêu cầu mọi app phải được ký. Công cụ **Sideloadly** hoặc **AltStore** (đều có bản Windows) ký IPA bằng Apple ID của bạn rồi cài qua cáp USB.
1. Cài **iTunes** và **iCloud** bản tải từ trang Apple (không dùng bản Microsoft Store) – cần cho kết nối iPhone.
2. Cài Sideloadly (sideloadly.io) hoặc AltServer (altstore.io).
3. Cắm iPhone, chọn **Tin cậy máy tính này**.
4. Kéo file `.ipa` vào Sideloadly, nhập Apple ID, bấm **Start**.
   *Khuyên dùng một Apple ID phụ*, vì bạn đang đưa thông tin đăng nhập cho công cụ bên thứ ba.
5. Trên iPhone: *Cài đặt › Cài đặt chung › Quản lý VPN & Thiết bị* → tin cậy Apple ID đó;
   *Cài đặt › Quyền riêng tư & Bảo mật › Chế độ nhà phát triển* → bật (iOS 16+).

**Giới hạn của Apple ID miễn phí:** app hết hạn sau **7 ngày** → cài lại bằng Sideloadly (dữ liệu trong app được giữ),
hoặc dùng AltStore để tự gia hạn qua Wi-Fi khi máy tính bật AltServer. Tối đa 3 app tự ký cùng lúc.
Tài khoản Apple Developer (99 USD/năm) thì app dùng được 1 năm.

---

## Cách B – Có máy Mac

Xcode chỉ chạy trên macOS (MacBook, iMac, Mac mini; Mac thuê trên cloud cũng được).

## 1. Chuẩn bị
1. Cài **Xcode 16** trở lên từ Mac App Store.
2. Mở Xcode một lần để cài thêm thành phần, đăng nhập Apple ID: *Xcode › Settings › Accounts › +*.
3. Chép cả thư mục `PaperScanOffline` sang Mac (USB, AirDrop, …).

## 2. Mở project
```bash
cd PaperScanOffline
open PaperScanOffline.xcodeproj
```
> Nếu Xcode báo không mở được project (Xcode < 16): `brew install xcodegen && xcodegen generate`, rồi mở lại file `.xcodeproj` vừa được tạo.

## 3. Ký ứng dụng (bắt buộc để cài lên iPhone)
1. Chọn project **PaperScanOffline** › target **PaperScanOffline** › tab **Signing & Capabilities**.
2. Tích **Automatically manage signing**, chọn **Team** = Apple ID của bạn.
3. Đổi **Bundle Identifier** thành tên duy nhất, ví dụ `com.tenban.paperscan` (giá trị mặc định `com.example.paperscanoffline` sẽ không đăng ký được).
4. Làm tương tự cho target **PaperScanOfflineTests** (bundle id: `com.tenban.paperscan.tests`).

## 4. Chạy kiểm thử (nên làm trước tiên)
- Trong Xcode: chọn simulator **iPhone 15/16** › nhấn **⌘U**.
- Hoặc dòng lệnh:
```bash
xcodebuild test -project PaperScanOffline.xcodeproj -scheme PaperScanOffline \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```
- Một số kiểm tra chỉ có ý nghĩa trên máy thật (camera). Chạy toàn bộ test trên iPhone thật: chọn iPhone làm đích rồi **⌘U**.

Nếu có lỗi build hoặc test đỏ, xem phần "Xử lý sự cố" bên dưới và ghi kết quả vào `TEST_REPORT.md`.

## 5. Cài lên iPhone
1. Cắm iPhone vào Mac bằng cáp, mở khóa, chọn **Tin cậy máy tính này**.
2. Trên iPhone (iOS 16+): *Cài đặt › Quyền riêng tư & Bảo mật › Chế độ nhà phát triển* → bật, khởi động lại.
3. Trong Xcode chọn iPhone của bạn ở thanh thiết bị, nhấn **▶ Run** (⌘R).
4. Lần đầu: trên iPhone vào *Cài đặt › Cài đặt chung › Quản lý VPN & Thiết bị* → tin cậy chứng chỉ nhà phát triển của bạn.

**Lưu ý Apple ID miễn phí:** app hết hạn sau 7 ngày; chỉ cần cắm máy và nhấn Run lại (dữ liệu trong app vẫn giữ nguyên).
Với tài khoản Apple Developer trả phí (99 USD/năm), app có hiệu lực 1 năm và có thể phân phối qua TestFlight.

## 6. Bản Release (tốc độ tối đa)
*Product › Scheme › Edit Scheme › Run › Build Configuration = Release*, rồi Run lại. Xử lý ảnh nhanh hơn rõ rệt so với Debug.

## Xử lý sự cố
| Hiện tượng | Cách xử lý |
|---|---|
| "Failed to register bundle identifier" | Đổi Bundle Identifier sang tên khác (bước 3). |
| "Untrusted Developer" khi mở app | Bước 5.4. |
| Màn hình camera đen, báo chưa có quyền | *Cài đặt › PaperScan › Camera* → bật. |
| Cảnh báo "CIColorKernel(source:) is deprecated" | Bình thường; kernel vẫn hoạt động trên iOS 17/18. |
| Lỗi biên dịch Swift | Project chưa từng được biên dịch (xem README). Gửi nguyên văn lỗi để sửa. |
