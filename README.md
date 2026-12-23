# PaperScan Offline

Ứng dụng scan tài liệu cho iPhone: **miễn phí, không quảng cáo, không tài khoản, không Internet, không cloud, không tracking.**
Mọi ảnh và PDF được xử lý và lưu trực tiếp trên iPhone.

> ⚠️ **Trạng thái hiện tại:** toàn bộ source code, project Xcode và bộ test đã được viết, nhưng **chưa được build hay chạy**
> vì dự án được tạo trên máy Windows (Xcode chỉ chạy trên macOS). Không có Mac: workflow `.github/workflows/ios.yml`
> build + chạy test trên Mac cloud của GitHub và xuất file IPA để cài từ Windows —
> xem [INSTALLATION_GUIDE.md](INSTALLATION_GUIDE.md) (Cách A) và [TEST_REPORT.md](TEST_REPORT.md).

## Tính năng

| Nhóm | Chi tiết |
|---|---|
| Camera | Camera sau toàn màn hình, tự lấy nét (ưu tiên lấy nét gần), tự đo sáng, cân bằng trắng tự động, tăng sáng khi thiếu sáng, chạm để lấy nét, flash Tắt/Tự động/Bật, đèn pin |
| Nhận diện | Vision `VNDetectDocumentSegmentationRequest` realtime ~12 lần/giây, dự phòng `VNDetectRectanglesRequest`; khung viền 4 góc mượt; nhận diện lại trên ảnh tĩnh độ phân giải cao sau khi chụp |
| Tự động chụp | Chụp khi 4 góc đứng yên 0,9 s **và** camera đã lấy nét/đo sáng xong; chống chụp lặp (phải lật trang/di chuyển giấy mới chụp tiếp) |
| Nắn phối cảnh | `CIPerspectiveCorrection` + **ước lượng tỷ lệ giấy thật** bằng mô hình camera pinhole (Zhang–He) → A4 ra đúng A4 dù chụp nghiêng 40° |
| 5 chế độ màu | Màu gốc · Màu nâng cao · Ảnh xám · Trắng đen (ngưỡng thích nghi) · Sống động |
| Chỉnh sửa | Độ sáng, tương phản, phơi sáng, bão hòa, sắc nét, giảm bóng, vùng tối, vùng sáng, xoay, cắt/kéo 4 góc (có kính lúp), khôi phục ảnh gốc, nhấn giữ để so sánh |
| Nhiều trang | Tối đa 100 trang/tài liệu, thumbnail, sắp xếp, xóa, xoay, chỉnh & lọc từng trang riêng |
| PDF | A4/A5/Letter/kích thước gốc, giữ màu hoặc trắng đen, 3 mức chất lượng, đặt tên, xem trước (PDFKit), lưu vào app Tệp, chia sẻ, lưu ảnh vào Thư viện Ảnh |
| Thư viện | Tìm kiếm, sắp xếp (ngày/tên/dung lượng), đổi tên, xóa, số trang, dung lượng, lưu bền vững |
| Giao diện | SwiftUI, Light/Dark, nút chính ở phía dưới để thao tác một tay, tiếng Việt |

## Kiến trúc (MVVM)

```
PaperScanOffline/
├── App/            PaperScanApp, AppSettings (UserDefaults – chỉ tùy chọn)
├── Models/         Quad (4 góc chuẩn hóa), CoordinateMapper, ScanModels (trang, tài liệu, bộ lọc, PDF, lỗi)
├── Processing/     ImageProcessor (Core Image), AspectRatioEstimator, DocumentDetector (Vision),
│                   CaptureProcessor, PDFExporter, ImageFiles (ImageIO tiết kiệm RAM)
├── Camera/         CameraService (AVFoundation), CameraPreview, AutoCaptureController (logic thuần)
├── Storage/        DocumentStore (nguồn dữ liệu duy nhất), DocumentFiles (FileManager), ImageCache
├── ViewModels/     ScannerViewModel, EditorViewModel
├── Views/          Home, Scanner, Crop, Editor, DocumentDetail, PageViewer, Export, Library, Settings
└── Resources/      Assets (icon, màu nhấn), PrivacyInfo.xcprivacy
PaperScanOfflineTests/  62 XCTest (hình học, nhận diện, màu, chỉnh sửa, tự động chụp, lưu trữ, PDF)
```

### Pipeline ảnh

```
Ảnh gốc (HEIC→JPEG 0.95, giữ Display P3, KHÔNG BAO GIỜ bị ghi đè)
  → nắn phối cảnh theo Quad (tỷ lệ thật)
  → xoay
  → bộ lọc màu
  → điều chỉnh thủ công
  → processed.jpg (sRGB, 0.9)  → thumbnail
```
Mọi thay đổi đều render lại **từ ảnh gốc**, nên không bao giờ tích lũy suy giảm chất lượng và luôn khôi phục được.

### Xử lý màu – điểm cốt lõi
"Màu nâng cao", "Xám", "Trắng đen", "Sống động" đều dựa trên **cân bằng chiếu sáng**:
1. Ước lượng ánh sáng chiếu lên giấy: cực đại cục bộ (xóa chữ) + làm mịn, trên ảnh thu nhỏ 512 px.
2. **Chia** ảnh cho bản đồ ánh sáng → nền thành trắng, bóng đổ biến mất. Phép chia giữ tỷ lệ giữa các kênh,
   nên **dấu đỏ vẫn đỏ, chữ ký xanh vẫn xanh**.
3. Giới hạn: ánh sáng tối thiểu = 50% mức giấy toàn cục (tránh làm cháy ảnh/khối màu lớn; vẫn cứu được trang thiếu sáng);
   chỉ khử 60% sắc của ánh sáng (khử ám vàng đèn nhưng không đổi sắc ảnh màu).
4. Trắng đen: ngưỡng thích nghi theo trung bình cục bộ + ngưỡng tuyệt đối (khối chữ đậm không bị rỗng),
   biên được làm mềm để giữ nét mảnh 1 px.

## Yêu cầu
- macOS + **Xcode 16** trở lên (project dùng định dạng thư mục đồng bộ – objectVersion 77). Xcode cũ hơn: dùng `project.yml` với XcodeGen.
- iPhone chạy **iOS 17+**.
- Apple ID miễn phí là đủ để cài lên iPhone của chính bạn (hết hạn sau 7 ngày, cài lại được).

## Tài liệu
- [INSTALLATION_GUIDE.md](INSTALLATION_GUIDE.md) – build & cài lên iPhone
- [USER_GUIDE.md](USER_GUIDE.md) – hướng dẫn sử dụng
- [TEST_REPORT.md](TEST_REPORT.md) – kế hoạch & trạng thái kiểm thử
- [PRIVACY_AUDIT.md](PRIVACY_AUDIT.md) – kiểm tra quyền riêng tư / offline
