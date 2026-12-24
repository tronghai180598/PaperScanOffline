import AVFoundation
import CoreImage
import XCTest
@testable import PaperScanOffline

final class DocumentDetectorTests: XCTestCase {
    func testFindsFourCornersOfTiltedPaper() throws {
        let scene = TestImages.scene(quad: TestImages.standardQuad)
        let cg = try XCTUnwrap(ImageProcessor.shared.cgImage(from: scene))
        let detection = try XCTUnwrap(DocumentDetector().detect(cgImage: cg), "Phải nhận diện được tờ giấy")
        let error = detection.quad.maxCornerDistance(to: TestImages.standardQuad)
        XCTAssertLessThan(error, 0.03, "Sai số góc lớn nhất \(error)")
    }

    func testFindsPaperUnderShadowAndLowLight() throws {
        let scene = TestImages.scene(quad: TestImages.standardQuad, shadow: true, brightness: 0.6)
        let cg = try XCTUnwrap(ImageProcessor.shared.cgImage(from: scene))
        let detection = try XCTUnwrap(DocumentDetector().detect(cgImage: cg))
        XCTAssertLessThan(detection.quad.maxCornerDistance(to: TestImages.standardQuad), 0.04)
    }

    func testRectangleFallbackPath() throws {
        let detector = DocumentDetector()
        detector.useDocumentSegmentation = false
        let cg = try XCTUnwrap(ImageProcessor.shared.cgImage(from: TestImages.scene(quad: TestImages.standardQuad)))
        let detection = try XCTUnwrap(detector.detect(cgImage: cg))
        XCTAssertLessThan(detection.quad.maxCornerDistance(to: TestImages.standardQuad), 0.03)
    }

    func testRejectsSegmentationResultHuggingImageBorder() {
        // Đúng kết quả rác mà Simulator trả về cho ảnh trống.
        let junk = Quad(topLeft: CGPoint(x: 0.007, y: 0.746), topRight: CGPoint(x: 1.0, y: 0.75),
                        bottomRight: CGPoint(x: 1.0, y: 0.996), bottomLeft: CGPoint(x: 0.014, y: 0.996))
        XCTAssertTrue(DocumentDetector.hugsImageBorder(junk))
        XCTAssertFalse(DocumentDetector.hugsImageBorder(TestImages.standardQuad))
        XCTAssertFalse(DocumentDetector.hugsImageBorder(.inset(by: 0.05)))
    }

    func testPrefersA4ShapedCandidates() {
        let size = CGSize(width: 1200, height: 1600)
        // Tờ A4 nghiêng (phối cảnh thật) gần như đúng √2.
        XCTAssertGreaterThan(DocumentDetector.a4Likeness(TestImages.standardQuad, imageSize: size), 0.85)
        // Dải hẹp kiểu hóa đơn: không giống A4.
        let strip = Quad(topLeft: CGPoint(x: 0.4, y: 0.1), topRight: CGPoint(x: 0.6, y: 0.1),
                         bottomRight: CGPoint(x: 0.6, y: 0.9), bottomLeft: CGPoint(x: 0.4, y: 0.9))
        XCTAssertLessThan(DocumentDetector.a4Likeness(strip, imageSize: size), 0.2)
        // Hai ứng viên cùng diện tích: hình A4 thắng.
        let a4 = Quad(topLeft: CGPoint(x: 0.2, y: 0.2), topRight: CGPoint(x: 0.8, y: 0.2),
                      bottomRight: CGPoint(x: 0.8, y: 0.2 + 0.6 * 1.414 * 1200 / 1600),
                      bottomLeft: CGPoint(x: 0.2, y: 0.2 + 0.6 * 1.414 * 1200 / 1600))
        // Hình vuông hơi lớn hơn tờ A4.
        let square = Quad(topLeft: CGPoint(x: 0.14, y: 0.2), topRight: CGPoint(x: 0.86, y: 0.2),
                          bottomRight: CGPoint(x: 0.86, y: 0.2 + 0.72 * 1200 / 1600),
                          bottomLeft: CGPoint(x: 0.14, y: 0.2 + 0.72 * 1200 / 1600))
        XCTAssertGreaterThan(square.area, a4.area)
        XCTAssertGreaterThan(DocumentDetector.a4Likeness(a4, imageSize: size), 0.9)
        XCTAssertGreaterThan(DocumentDetector.score(a4, imageSize: size), DocumentDetector.score(square, imageSize: size))
    }

    func testNoDocumentInEmptyScene() throws {
        let empty = CIImage(color: CIColor(red: 0.3, green: 0.3, blue: 0.3)).cropped(to: CGRect(x: 0, y: 0, width: 600, height: 800))
        let cg = try XCTUnwrap(ImageProcessor.shared.cgImage(from: empty))
        XCTAssertNil(DocumentDetector().detect(cgImage: cg))
    }

    func testCaptureProcessorStoresUprightOriginalAndDetectsQuad() throws {
        let data = TestImages.jpegData(TestImages.scene(quad: TestImages.standardQuad))
        let page = try CaptureProcessor.prepareSync(imageData: data, fallbackQuad: nil)
        defer { try? FileManager.default.removeItem(at: page.imageURL) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: page.imageURL.path))
        XCTAssertEqual(page.pixelSize, CGSize(width: 1200, height: 1600))
        XCTAssertLessThan(page.quad.maxCornerDistance(to: TestImages.standardQuad), 0.03)
        XCTAssertNotNil(page.thumbnail)
    }

    func testCaptureProcessorFallsBackWhenNothingDetected() throws {
        let empty = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 400, height: 600))
        let page = try CaptureProcessor.prepareSync(imageData: TestImages.jpegData(empty), fallbackQuad: .inset(by: 0.1))
        defer { try? FileManager.default.removeItem(at: page.imageURL) }
        XCTAssertEqual(page.quad, .inset(by: 0.1))
    }

    func testInvalidImageDataThrows() {
        XCTAssertThrowsError(try CaptureProcessor.prepareSync(imageData: Data([1, 2, 3]), fallbackQuad: nil)) {
            XCTAssertEqual($0 as? ScanError, .invalidImage)
        }
    }
}

final class AutoCaptureTests: XCTestCase {
    let quad = Quad.inset(by: 0.15)
    let t0 = Date(timeIntervalSince1970: 1_000)

    func testCapturesOnlyAfterStableAndSettled() {
        var c = AutoCaptureController()
        XCTAssertEqual(c.update(quad: quad, cameraSettled: true, now: t0), .holding(0))
        if case .holding(let p) = c.update(quad: quad, cameraSettled: true, now: t0 + 0.45) {
            XCTAssertEqual(p, 0.5, accuracy: 0.01)
        } else { XCTFail("Phải đang giữ") }
        // Đủ thời gian nhưng camera chưa lấy nét xong → chưa chụp
        XCTAssertNotEqual(c.update(quad: quad, cameraSettled: false, now: t0 + 1.0), .capture)
        XCTAssertEqual(c.update(quad: quad, cameraSettled: true, now: t0 + 1.1), .capture)
    }

    func testMovementResetsStability() {
        var c = AutoCaptureController()
        _ = c.update(quad: quad, cameraSettled: true, now: t0)
        let moved = Quad.inset(by: 0.2)
        XCTAssertEqual(c.update(quad: moved, cameraSettled: true, now: t0 + 0.8), .holding(0))
        XCTAssertNotEqual(c.update(quad: moved, cameraSettled: true, now: t0 + 1.0), .capture)
        XCTAssertEqual(c.update(quad: moved, cameraSettled: true, now: t0 + 1.75), .capture)
    }

    func testSmallJitterIsTolerated() {
        var c = AutoCaptureController()
        _ = c.update(quad: quad, cameraSettled: true, now: t0)
        let jitter = quad.interpolated(to: .inset(by: 0.16), factor: 1) // dịch 0.014 < 0.02
        _ = c.update(quad: jitter, cameraSettled: true, now: t0 + 0.5)
        XCTAssertEqual(c.update(quad: quad, cameraSettled: true, now: t0 + 0.95), .capture)
    }

    func testNoDuplicateCaptureOfSamePage() {
        var c = AutoCaptureController()
        _ = c.update(quad: quad, cameraSettled: true, now: t0)
        XCTAssertEqual(c.update(quad: quad, cameraSettled: true, now: t0 + 1), .capture)
        c.didCapture(quad: quad, at: t0 + 1)
        // Cùng tờ giấy, cùng vị trí, rất lâu sau vẫn KHÔNG chụp lại
        for dt in stride(from: 1.1, through: 6, by: 0.5) {
            XCTAssertEqual(c.update(quad: quad, cameraSettled: true, now: t0 + dt), .waitingForNewPage)
        }
    }

    func testRearmsAfterPageIsSwapped() {
        var c = AutoCaptureController()
        _ = c.update(quad: quad, cameraSettled: true, now: t0)
        _ = c.update(quad: quad, cameraSettled: true, now: t0 + 1)
        c.didCapture(quad: quad, at: t0 + 1)
        // Tay che/lật trang → mất dấu 0.4s → sẵn sàng lại
        _ = c.update(quad: nil, cameraSettled: true, now: t0 + 1.2)
        XCTAssertEqual(c.update(quad: nil, cameraSettled: true, now: t0 + 1.6), .searching)
        _ = c.update(quad: quad, cameraSettled: true, now: t0 + 2.0)
        XCTAssertEqual(c.update(quad: quad, cameraSettled: true, now: t0 + 3.0), .capture)
    }

    func testRearmsWhenPaperMovesFar() {
        var c = AutoCaptureController()
        _ = c.update(quad: quad, cameraSettled: true, now: t0)
        _ = c.update(quad: quad, cameraSettled: true, now: t0 + 1)
        c.didCapture(quad: quad, at: t0 + 1)
        // Cùng cỡ (đủ gần), dịch sang phải 0.13 > rearmDistance
        let far = Quad(points: quad.points.map { CGPoint(x: $0.x + 0.13, y: $0.y) })
        _ = c.update(quad: far, cameraSettled: true, now: t0 + 2)
        XCTAssertEqual(c.update(quad: far, cameraSettled: true, now: t0 + 3), .capture)
    }

    func testIgnoresTinyOrInvalidQuads() {
        var c = AutoCaptureController()
        let tiny = Quad.inset(by: 0.42)
        for i in 0..<20 {
            XCTAssertEqual(c.update(quad: tiny, cameraSettled: true, now: t0 + Double(i) * 0.2), .searching)
        }
    }

    /// Giấy chiếm 25% khung hình (chụp xa → trang chỉ ~150 dpi): không tự chụp, nhắc lại gần;
    /// đưa lại gần thì đếm giữ yên lại từ đầu rồi mới chụp.
    func testWaitsUntilPaperIsCloseEnough() {
        var c = AutoCaptureController()
        let far = Quad.inset(by: 0.25)
        XCTAssertLessThan(far.area, c.preferredArea)
        for i in 0..<15 {
            XCTAssertEqual(c.update(quad: far, cameraSettled: true, now: t0 + Double(i) * 0.2), .tooFar)
        }
        let near = Quad.inset(by: 0.15)
        XCTAssertEqual(c.update(quad: near, cameraSettled: true, now: t0 + 3.0), .holding(0))
        XCTAssertNotEqual(c.update(quad: near, cameraSettled: true, now: t0 + 3.5), .capture)
        XCTAssertEqual(c.update(quad: near, cameraSettled: true, now: t0 + 4.0), .capture)
    }

    func testShrunkPullsCornersTowardCenter() {
        let q = Quad.inset(by: 0.1).shrunk(by: 0.025)
        XCTAssertEqual(q.topLeft.x, 0.1 + 0.4 * 0.025, accuracy: 1e-9)
        XCTAssertEqual(q.bottomRight.y, 0.9 - 0.4 * 0.025, accuracy: 1e-9)
        XCTAssertEqual(q.center.x, 0.5, accuracy: 1e-9)
    }
}

final class CameraTests: XCTestCase {
    func testPrefersLargestPhotoUpTo12MP() {
        let options = [CMVideoDimensions(width: 1920, height: 1440),
                       CMVideoDimensions(width: 4032, height: 3024),
                       CMVideoDimensions(width: 8064, height: 6048)]
        let pick = CameraService.preferredPhotoDimensions(from: options)
        XCTAssertEqual(pick?.width, 4032)
        XCTAssertEqual(pick?.height, 3024)
    }

    func testFallsBackToSmallestWhenAllAreHuge() {
        let options = [CMVideoDimensions(width: 8064, height: 6048), CMVideoDimensions(width: 5712, height: 4284)]
        XCTAssertEqual(CameraService.preferredPhotoDimensions(from: options)?.width, 5712)
        XCTAssertNil(CameraService.preferredPhotoDimensions(from: []))
    }

    func testFlashCycles() {
        XCTAssertEqual(CameraService.Flash.off.next, .auto)
        XCTAssertEqual(CameraService.Flash.auto.next, .on)
        XCTAssertEqual(CameraService.Flash.on.next, .off)
        XCTAssertEqual(CameraService.Flash.on.avMode, .on)
    }

    func testVirtualCameraStartsOnWideLensNotUltraWide() {
        // Triple (iPhone 12 Pro…): ống siêu rộng ở zoom 1.0, ống rộng ở điểm chuyển đầu tiên.
        XCTAssertEqual(CameraService.wideLensZoomFactor(
            constituents: [.builtInUltraWideCamera, .builtInWideAngleCamera, .builtInTelephotoCamera],
            switchOverFactors: [2, 6]), 2)
        XCTAssertEqual(CameraService.wideLensZoomFactor(
            constituents: [.builtInUltraWideCamera, .builtInWideAngleCamera], switchOverFactors: [2]), 2)
        // Dual (rộng + tele) hoặc camera đơn: zoom 1.0 đã là ống rộng.
        XCTAssertEqual(CameraService.wideLensZoomFactor(
            constituents: [.builtInWideAngleCamera, .builtInTelephotoCamera], switchOverFactors: [2]), 1)
        XCTAssertEqual(CameraService.wideLensZoomFactor(constituents: [], switchOverFactors: []), 1)
    }

    func testPortraitPointMapsToSensorPoint() {
        // Ảnh dọc = cảm biến xoay 90° theo chiều kim đồng hồ.
        XCTAssertEqual(CameraService.devicePoint(fromPortraitImagePoint: CGPoint(x: 0.5, y: 0.5)), CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(CameraService.devicePoint(fromPortraitImagePoint: CGPoint(x: 0, y: 0)), CGPoint(x: 0, y: 1))
        XCTAssertEqual(CameraService.devicePoint(fromPortraitImagePoint: CGPoint(x: 1, y: 0)), CGPoint(x: 0, y: 0))
        XCTAssertEqual(CameraService.devicePoint(fromPortraitImagePoint: CGPoint(x: 0.25, y: 0.9)), CGPoint(x: 0.9, y: 0.75))
        XCTAssertEqual(Quad.inset(by: 0.1).center, CGPoint(x: 0.5, y: 0.5))
    }

    func testCaptureWithoutConfiguredCameraFailsGracefully() async {
        let camera = CameraService()
        XCTAssertEqual(camera.status, .idle)
        do {
            _ = try await camera.capturePhoto()
            XCTFail("Không được chụp khi camera chưa cấu hình")
        } catch {
            XCTAssertEqual(error as? ScanError, .cameraUnavailable)
        }
    }

    func testCameraIsAvailableOnRealDevice() throws {
        #if targetEnvironment(simulator)
        throw XCTSkip("Simulator không có camera – kiểm tra này chỉ chạy trên iPhone thật.")
        #else
        XCTAssertNotNil(CameraService.bestBackCamera(), "iPhone phải có camera sau")
        #endif
    }
}
