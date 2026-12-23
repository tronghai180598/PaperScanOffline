# Kiểm tra quyền riêng tư & hoạt động offline

Ngày kiểm tra: 23-12-2026 · Phạm vi: toàn bộ source code, cấu hình project, Info.plist, Privacy Manifest.
Phương pháp: tìm kiếm tĩnh (ripgrep) trên toàn bộ thư mục dự án + rà soát thủ công từng framework được import.
Kiểm tra này **đã được thực hiện** trên mã nguồn (không cần Mac).

## 1. Kết nối mạng
Tìm: `URLSession`, `URLRequest`, `http://`, `https://`, `NWConnection`, `import Network`, `Socket`, `WebKit`, `WKWebView`.

| Kết quả | Vị trí | Đánh giá |
|---|---|---|
| `http://www.apple.com/DTDs/PropertyList-1.0.dtd` | `Config/Info.plist`, `PrivacyInfo.xcprivacy` | Khai báo DTD chuẩn của file plist, chỉ là chuỗi định danh, **không** tạo kết nối |
| Không có kết quả nào khác | – | ✅ Không có mã kết nối mạng |

## 2. Quảng cáo, tracking, analytics, thanh toán
Tìm: `Firebase`, `Analytics`, `AdMob`, `GoogleMobileAds`, `ASIdentifierManager`, `advertisingIdentifier`,
`AppTrackingTransparency`, `StoreKit`, `SKProduct`. → **Không có kết quả.** ✅
Project không có Swift Package / CocoaPods / thư viện bên thứ ba nào (`packageProductDependencies` rỗng).

## 3. Cloud
Tìm: `CloudKit`, `iCloud`, `ubiquity`. → Chỉ xuất hiện trong **chú thích/văn bản giải thích** rằng dữ liệu bị loại khỏi sao lưu iCloud. ✅
- Không có entitlement iCloud/CloudKit.
- Thư viện tài liệu được đánh dấu `isExcludedFromBackup = true` theo mặc định (người dùng có thể tự bật trong Cài đặt).

## 4. Framework được sử dụng (toàn bộ là framework hệ thống của Apple, xử lý trên máy)
SwiftUI, UIKit, Foundation, AVFoundation, Vision, Core Image, CoreGraphics, CoreVideo, ImageIO, PDFKit,
Photos, PhotosUI, UniformTypeIdentifiers, QuartzCore, simd.

## 5. Mở URL
Chỉ một chỗ: `UIApplication.shared.open(UIApplication.openSettingsURLString)` trong `ScannerView.swift`
– mở **app Cài đặt của iOS** để người dùng cấp quyền camera. Không mở trình duyệt hay địa chỉ web.

## 6. Quyền hệ thống
| Quyền | Lý do | Khi nào hỏi |
|---|---|---|
| Camera (`NSCameraUsageDescription`) | Scan tài liệu | Lần đầu mở màn hình scan |
| Thêm vào Thư viện Ảnh (`NSPhotoLibraryAddUsageDescription`, quyền **chỉ ghi**) | Lưu trang vào Ảnh khi người dùng chọn | Chỉ khi bấm "Lưu ảnh vào Thư viện Ảnh" |
| Đọc ảnh | **Không xin quyền** – dùng `PhotosPicker`, chỉ nhận đúng ảnh người dùng chọn | – |

## 7. Lưu trữ
| Dữ liệu | Vị trí | Ghi chú |
|---|---|---|
| Ảnh gốc, ảnh đã xử lý, thumbnail, metadata JSON | `Application Support/PaperScan/Library` (sandbox) | File protection: `completeUntilFirstUserAuthentication` cho metadata |
| PDF đã xuất | `Documents/` của app (hiện trong app Tệp) | Chỉ khi người dùng xuất |
| Ảnh tạm khi chụp | `tmp/PaperScanCapture` | Tự dọn khi khởi động app và khi hủy phiên chụp |
| Tùy chọn | `UserDefaults` | Chỉ cài đặt giao diện/thao tác; không có thông tin cá nhân |

## 8. Privacy Manifest (`PrivacyInfo.xcprivacy`)
- `NSPrivacyTracking = false`, không có tracking domain, `NSPrivacyCollectedDataTypes` rỗng.
- API cần khai báo lý do: `UserDefaults` – lý do `CA92.1` (dữ liệu chỉ app tự dùng).

## 9. Xuất khẩu mã hóa
`ITSAppUsesNonExemptEncryption = false` – app không dùng mã hóa riêng.

## Kết luận
✅ Không có kết nối Internet, API bên ngoài, quảng cáo, tracking, analytics, cloud storage hay thu thập dữ liệu cá nhân.
Ảnh và PDF chỉ rời khỏi app khi **người dùng chủ động** chia sẻ/lưu ra ngoài.

**Kiểm tra bổ sung nên làm trên iPhone thật:** bật Chế độ máy bay và dùng đủ mọi chức năng (scan, chỉnh, xuất, chia sẻ qua AirDrop) –
mọi thứ phải hoạt động bình thường. Có thể dùng *Cài đặt › Quyền riêng tư › Báo cáo quyền riêng tư của ứng dụng*
để xác nhận app không có hoạt động mạng nào.
