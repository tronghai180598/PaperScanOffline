# Báo cáo kiểm thử – PaperScan Offline

## Tóm tắt trung thực
| Hạng mục | Trạng thái |
|---|---|
| Build ứng dụng (Debug + Release iphoneos) | ✅ **BUILD SUCCEEDED** – GitHub Actions `macos-15`, Xcode 16.4 (23/12/2026) |
| Chạy XCTest trên iOS Simulator | ✅ **77 test: 76 đạt, 0 lỗi, 1 bỏ qua** (test camera – simulator không có camera) |
| Thử trên iPhone thật | 🟡 **Một phần** – cài qua Sideloadly, người dùng đã scan thử nhiều lần (phản hồi ở mục Lịch sử) |
| Kiểm chứng toán học của thuật toán ước lượng tỷ lệ giấy | ✅ **Đã chạy** (bản port C# 1:1, xem mục 3) |
| Kiểm tra tham số của các test tỷ lệ/phối cảnh | ✅ **Đã chạy** (C#) |
| Audit quyền riêng tư/offline trên mã nguồn | ✅ **Đã chạy** (xem PRIVACY_AUDIT.md) |
| Kiểm tra cân bằng ngoặc `{}`/`()` toàn bộ 36 file Swift | ✅ Đã chạy, không lỗi |

### Lịch sử chạy CI
1. Lần 1: build không lỗi biên dịch; test **55 đạt / 7 lỗi / 1 bỏ qua**. Cả 7 lỗi cùng một nguyên nhân:
   `VNDetectDocumentSegmentationRequest` trên Simulator trả về một dải sát mép dưới ảnh với độ tin cậy cao (kể cả ảnh trống),
   nên `CaptureProcessor` cắt sai vùng (kéo theo 3 lỗi ở `DocumentStoreTests`). Nhánh dự phòng `VNDetectRectanglesRequest` đúng.
2. Sửa: loại kết quả phân đoạn có ≥ 3 góc dính viền ảnh → dùng nhánh dự phòng; thêm test
   `testRejectsSegmentationResultHuggingImageBorder`.
3. Lần 2: **63 test, 0 lỗi, 1 bỏ qua.**
4. Phản hồi từ iPhone thật: ảnh kém nét. Nguyên nhân: camera ảo mặc định ở ống siêu rộng (lấy nét cố định trên iPhone 12).
   Sửa: dùng ống rộng 1x, lấy nét theo trang, lấy nét lại trước khi chụp tay, nội suy Lanczos, làm nét 2 tầng; thêm 4 test.
   CI chuyển sang `macos-15-intel` (runner arm64 không được cấp). Lần 3: **67 test, 0 lỗi, 1 bỏ qua.**
5. Phản hồi từ iPhone thật: bóng điện thoại còn trên bản scan. Sửa: hai bản đồ chiếu sáng (mịn bám mép bóng + thô cho khối tối),
   đóng hình thái; bộ nhận diện chọn ứng viên lớn và giống A4 nhất. Thêm 2 test. Lần 4: **69 test, 0 lỗi, 1 bỏ qua.**
6. **Lần 5** (sau bản scan thử thứ 2: ~150 dpi, mực bút bi nhạt, viền bàn ở mép): chặn tự chụp khi giấy chiếm < 30% khung hình,
   phóng trang lên ≥ 2600 px trước khi làm nét, kernel tăng đậm mực + đường cong tông, nhận diện góc ở 2048 px và thu khung ~1.2%.
   Thêm 5 test. **74 test, 0 lỗi, 1 bỏ qua.** Chưa kiểm chứng trên iPhone thật.
7. Phản hồi từ iPhone thật (lần 5): quầng bẩn quanh dòng chữ, kém hơn bản trước. Nguyên nhân: kernel mực coi viền màu JPEG
   quanh chữ đen là mực màu và làm đậm. Sửa: chỉ tăng mực có bão hòa ≥ 0.22 và tối < 0.8, đẩy điểm sáng gần trung tính về trắng.
   Thêm 1 test kernel. Lần 6: **75 test, 0 lỗi, 1 bỏ qua.**
8. Phản hồi từ iPhone thật (lần 6): nền sạch, chữ đen nét; còn 3 lỗi: con dấu đỏ ngả nâu sẫm, số viết bút bi bị lấm tấm,
   một đường mảnh 1–2 px ở mép trên/phải. Sửa: không làm tối pixel đã xác định là mực màu, bảo vệ nét nhạt xanh/đỏ khỏi bị tẩy
   trắng, tẩy viền ~0.3% cạnh dài trang ở các chế độ đã xử lý. Thêm 2 test. Lần 7: **77 test, 0 lỗi, 1 bỏ qua.**
   Chưa kiểm chứng trên iPhone thật.

Giao diện, camera, tự chụp thật, Neural Engine, lưu vào Photos/Files và hiệu năng trên máy thật **chưa được kiểm chứng** –
cần chạy checklist ở mục 4 trên iPhone.

## 1. Cách chạy
```bash
xcodebuild test -project PaperScanOffline.xcodeproj -scheme PaperScanOffline \
  -destination 'platform=iOS Simulator,name=iPhone 16'
```
Chạy thêm một lần trên iPhone thật (camera + Neural Engine cho nhận diện tài liệu).

## 2. Danh mục test (77 test, 5 file)
Ảnh kiểm thử được **sinh tổng hợp** (`TestSupport.swift`): tờ A4 có 14 dòng chữ 11pt, nét mảnh 1 px, khối chữ đậm, khối ảnh màu
gradient, chữ ký xanh, con dấu đỏ; được chiếu qua **camera pinhole thật** (nghiêng 24°/14°) lên mặt bàn tối, tùy chọn bóng đổ
(tối 45%) và thiếu sáng (40% độ sáng). Vì nội dung đã biết, test đo màu tại từng vị trí thay vì chỉ "chạy không lỗi".

| Nhóm (file) | Kiểm tra | Yêu cầu tương ứng |
|---|---|---|
| `GeometryTests` – Quad | Lật trục Vision, sắp 4 góc từ mọi hoán vị, diện tích, lồi/tự cắt/suy biến, clamp, nội suy, đổi sang tọa độ Core Image, Codable | Nhận diện 4 góc, chuyển đổi tọa độ |
| `GeometryTests` – CoordinateMapper | Aspect fit/fill (đúng như camera preview), chuyển đổi khứ hồi view↔ảnh, Vision→màn hình | Chuyển đổi tọa độ |
| `GeometryTests` – AspectRatio | Giấy chính diện; A4 chụp nghiêng 4 góc khác nhau → tỷ lệ 0,707 ±2%; đầu vào suy biến | Giữ đúng tỷ lệ |
| `ImageProcessingTests` – Perspective | Giấy nghiêng → hình chữ nhật đúng tỷ lệ, không giảm độ phân giải, dấu đỏ/chữ ký đúng vị trí; 4 mép là giấy (không mất mép, không dính nền bàn); xoay 90°; Quad toàn ảnh = không đổi | Căn chỉnh phối cảnh, giấy nghiêng |
| `ImageProcessingTests` – ColorMode | **Màu gốc** giữ nguyên màu (sai khác < 1%); **Màu nâng cao** nền > 0,93, bóng gần biến mất, **dấu đỏ còn đỏ, chữ ký còn xanh, ảnh còn màu**, chữ đậm; **Xám** không còn sắc, giữ mức trung gian; **Trắng đen** nền trắng cả vùng bóng, chữ đậm không rỗng, **nét 1 px được giữ**; **Sống động** màu ≥ nâng cao, không mất dấu/chữ ký; **thiếu sáng** được cứu; màu sống sót sau nén JPEG | Các chế độ màu, giữ màu, dấu đỏ, chữ ký xanh, ảnh màu, chữ nhỏ, bóng, thiếu sáng |
| `ImageProcessingTests` – Adjustment | Trung tính = không đổi; sáng/phơi sáng/bão hòa đúng chiều; giảm bóng làm phẳng ánh sáng; giữ kích thước | Chỉnh sửa ảnh |
| `CaptureTests` – Detector | Tìm 4 góc giấy nghiêng (sai số < 3%), có bóng + thiếu sáng, đường dự phòng Rectangles, cảnh trống → không nhận nhầm; CaptureProcessor lưu ảnh đứng + Quad + thumbnail; dữ liệu hỏng → lỗi rõ ràng | Nhận diện, xử lý lỗi |
| `CaptureTests` – AutoCapture | Chỉ chụp khi ổn định **và** camera đã lấy nét; di chuyển → đếm lại; rung nhẹ được bỏ qua; **không chụp lặp** cùng trang; sẵn sàng lại khi lật trang hoặc dời giấy; bỏ qua khung quá nhỏ | Tự động chụp, chống chụp nhầm/lặp |
| `CaptureTests` – Camera | Chọn độ phân giải ≤ 12 MP; vòng flash; chụp khi chưa cấu hình → lỗi, không crash; có camera trên máy thật (bỏ qua trên simulator) | Camera |
| `StorageAndPDFTests` – Store | Tạo/đổi tên/xóa + **mở lại app vẫn còn**; thêm trang ghi đủ gốc/đã xử lý/thumbnail, ảnh xử lý đúng A4 và còn màu; **chỉnh sửa không bao giờ đụng ảnh gốc**; xoay; khôi phục gốc; sắp xếp & xóa trang được lưu; **giới hạn 100 trang**; lỗi (rỗng, không tìm thấy); metadata hỏng bị bỏ qua; xuất PDF + tên file an toàn | Scan nhiều trang, lưu tài liệu, xóa & đổi tên, xử lý lỗi |
| `StorageAndPDFTests` – PDF | 5 trang A4, **PDF giữ dấu đỏ & chữ ký xanh**; chế độ trắng đen; trang ngang tự xoay; khổ gốc giữ tỷ lệ hóa đơn dài; chất lượng thấp → file nhỏ hơn; danh sách rỗng/ảnh thiếu → lỗi và không để lại PDF hỏng | Tạo PDF |

## 3. Kiểm chứng đã thực hiện (trên Windows)
Thuật toán ước lượng tỷ lệ giấy (`AspectRatioEstimator`) được port sang C# và chạy với tờ A4 chiếu qua camera pinhole:

| Góc nghiêng (x, y, z) | Sai số nếu chỉ dùng độ dài cạnh | Sai số của PaperScan |
|---|---|---|
| 25°, 0°, 0° | +10,1% | −0,1% |
| 40°, 0°, 0° | +29,5% | −0,3% |
| 30°, 20°, 5° | +6,3% | 0,0% |
| 15°, −25°, −10° (f khác) | −6,4% | 0,0% |
| 0°, 30°, 0° | −12,8% | +0,2% |
| 30°, 0°, 0° + giấy lệch tâm | +9,6% | −0,2% |

Toàn bộ tham số dùng trong `AspectRatioTests`/`PerspectiveTests` cũng đã được tính trước: tiêu cự được khôi phục đúng
(4032 px và 1600 px) và sai số tỷ lệ 0,00%.

Trong quá trình phân tích test thiếu sáng đã phát hiện và **sửa một điểm yếu thật**: giới hạn khuếch đại cố định khiến trang
chụp tối chỉ sáng lên ~0,90; nay ngưỡng được tính theo mức sáng giấy toàn cục của chính ảnh.

## 4. Kiểm thử thủ công cần làm trên iPhone (checklist)
- [ ] Mở camera < 1 s, khung viền bám giấy mượt, không giật.
- [ ] Tự động chụp 10 trang liên tiếp bằng cách lật trang: không trang nào bị chụp trùng/thiếu.
- [ ] A4, A5, hóa đơn dài, danh thiếp, giấy trên nền sáng (khó).
- [ ] Văn bản có **dấu đỏ**, **chữ ký bút bi xanh**, **ảnh thẻ màu**: kiểm tra từng chế độ màu và PDF.
- [ ] Chữ 6–8pt (điều khoản hợp đồng) đọc được ở chế độ Trắng đen và Màu nâng cao.
- [ ] Phòng thiếu sáng, có/không flash, đèn pin.
- [ ] Giấy bị bóng tay/điện thoại che một nửa.
- [ ] Tài liệu 100 trang: xuất PDF không bị thoát app (theo dõi RAM trong Xcode › Debug Navigator).
- [ ] Đóng hẳn app, mở lại: tài liệu, thứ tự trang, bộ lọc còn nguyên.
- [ ] Chế độ máy bay: mọi chức năng vẫn chạy.
- [ ] Dark Mode / Light Mode, cỡ chữ lớn (Dynamic Type), VoiceOver đọc được các nút chính.

## 5. Giới hạn đã biết
- Chưa chạy trên iPhone thật (xem trên).
- Kernel Core Image viết bằng CIKL (`CIColorKernel(source:)`) – đã bị Apple đánh dấu deprecated nhưng vẫn chạy trên iOS 17/18;
  sau này nên chuyển sang Metal kernel.
- `VNDetectDocumentSegmentationRequest` trả kết quả sai trên simulator (xem lịch sử CI); app loại kết quả dính viền và
  chuyển sang `VNDetectRectanglesRequest`. Chưa biết trên iPhone thật mạng phân đoạn có tốt hơn không.
- Chế độ "Màu nâng cao" làm trắng cả giấy màu (ví dụ giấy vàng) – đó là chủ đích; dùng "Màu gốc" để giữ màu giấy.
- Chưa có OCR (nhận dạng chữ) – có thể thêm bằng Vision `VNRecognizeTextRequest` (vẫn offline).
- Chỉ hỗ trợ iPhone, hướng dọc.
