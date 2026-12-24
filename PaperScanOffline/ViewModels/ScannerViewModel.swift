import AVFoundation
import QuartzCore
import SwiftUI

/// Phân tích khung hình camera trên hàng đợi video (không chạm vào UI).
final class FrameAnalyzer {
    struct Result {
        let detection: DocumentDetector.Detection?
        /// Kích thước khung hình sau khi xoay dọc.
        let imageSize: CGSize
        let settled: Bool
    }

    private let detector = DocumentDetector()
    private var lastAnalysis: CFTimeInterval = 0
    /// ~12 lần/giây: đủ mượt, tiết kiệm pin.
    var minimumInterval: CFTimeInterval = 1.0 / 12.0
    var isPaused = false

    func analyze(_ sample: CMSampleBuffer, settled: Bool) -> Result? {
        guard !isPaused else { return nil }
        let now = CACurrentMediaTime()
        guard now - lastAnalysis >= minimumInterval,
              let buffer = CMSampleBufferGetImageBuffer(sample) else { return nil }
        lastAnalysis = now
        let w = CVPixelBufferGetWidth(buffer), h = CVPixelBufferGetHeight(buffer)
        // Cảm biến trả khung ngang; điện thoại cầm dọc → hướng `.right`.
        let detection = detector.detect(pixelBuffer: buffer, orientation: .right)
        return Result(detection: detection, imageSize: CGSize(width: h, height: w), settled: settled)
    }
}

@MainActor
final class ScannerViewModel: ObservableObject {
    @Published private(set) var detectedQuad: Quad?
    @Published private(set) var frameSize = CGSize(width: 3, height: 4)
    @Published private(set) var captureProgress: Double = 0
    @Published private(set) var pages: [CapturedPage] = []
    @Published private(set) var isCapturing = false
    @Published private(set) var hint = "Đưa tài liệu vào khung hình"
    @Published private(set) var shutterFlash = 0
    @Published var errorMessage: String?
    @Published var autoCapture: Bool {
        didSet {
            AppSettings.autoCaptureEnabled = autoCapture
            autoController.reset()
            captureProgress = 0
        }
    }

    let maxPages: Int
    let camera = CameraService()
    private let analyzer = FrameAnalyzer()
    private var autoController = AutoCaptureController()
    private var missedFrames = 0

    var canCaptureMore: Bool { pages.count < maxPages }
    static let tooFarHint = "Đưa máy lại gần hơn để chữ nét hơn"

    init(maxPages: Int = ScanDocument.maxPages) {
        self.maxPages = maxPages
        self.autoCapture = AppSettings.autoCaptureEnabled
        let analyzer = self.analyzer
        let camera = self.camera
        camera.frameHandler = { [weak self] sample in
            guard let result = analyzer.analyze(sample, settled: camera.isSettled) else { return }
            Task { @MainActor [weak self] in self?.handle(result) }
        }
    }

    // MARK: - Khung hình

    private func handle(_ result: FrameAnalyzer.Result) {
        frameSize = result.imageSize
        if let q = result.detection?.quad {
            missedFrames = 0
            camera.trackDocument(center: q.center)
            // Làm mượt khung viền; nhảy thẳng nếu giấy di chuyển xa.
            if let current = detectedQuad, current.maxCornerDistance(to: q) < 0.15 {
                detectedQuad = current.interpolated(to: q, factor: 0.55)
            } else {
                detectedQuad = q
            }
        } else {
            missedFrames += 1
            if missedFrames > 3 { detectedQuad = nil }
        }

        guard canCaptureMore else {
            captureProgress = 0
            hint = "Đã đạt tối đa \(maxPages) trang"
            return
        }
        guard autoCapture, !isCapturing else {
            captureProgress = 0
            if let q = result.detection?.quad {
                hint = q.area < autoController.preferredArea ? Self.tooFarHint : "Nhấn nút để chụp"
            } else {
                hint = "Đưa tài liệu vào khung hình"
            }
            return
        }

        switch autoController.update(quad: result.detection?.quad, cameraSettled: result.settled, now: Date()) {
        case .searching:
            captureProgress = 0
            hint = "Đưa tài liệu vào khung hình"
        case .holding(let p):
            captureProgress = p
            hint = p > 0 ? "Giữ yên…" : "Đã nhận diện tài liệu"
        case .waitingForNewPage:
            captureProgress = 0
            hint = "Đã chụp – đặt trang tiếp theo"
        case .tooFar:
            captureProgress = 0
            hint = Self.tooFarHint
        case .capture:
            captureProgress = 1
            Task { await capture(auto: true) }
        }
    }

    // MARK: - Chụp

    /// - Parameter auto: chụp do bộ tự chụp kích hoạt (camera đã ổn định nét/sáng ≥ 0.9 s).
    func capture(auto: Bool = false) async {
        guard !isCapturing, canCaptureMore else { return }
        isCapturing = true
        analyzer.isPaused = true
        defer {
            isCapturing = false
            analyzer.isPaused = false
        }
        let liveQuad = detectedQuad
        do {
            // Chụp tay (hoặc ống kính vẫn đang chỉnh): lấy nét một lần vào giữa trang rồi mới bấm.
            if !auto || !camera.isSettled {
                hint = "Đang lấy nét…"
                await camera.focusForCapture(at: liveQuad?.center ?? CGPoint(x: 0.5, y: 0.5))
            }
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            shutterFlash += 1
            hint = "Đang chụp…"
            let data = try await camera.capturePhoto()
            let page = try await CaptureProcessor.prepare(imageData: data, fallbackQuad: liveQuad)
            pages.append(page)
            autoController.didCapture(quad: liveQuad, at: Date())
            captureProgress = 0
            hint = autoCapture ? "Đã chụp – đặt trang tiếp theo" : "Đã chụp trang \(pages.count)"
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    // MARK: - Quản lý trang vừa chụp

    func remove(_ id: UUID) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        try? FileManager.default.removeItem(at: pages[i].imageURL)
        pages.remove(at: i)
    }

    func updateQuad(_ quad: Quad, for id: UUID) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        pages[i].quad = quad
        let url = pages[i].imageURL
        Task {
            let thumb = await Task.detached(priority: .userInitiated) {
                CaptureProcessor.makeThumbnail(url: url, quad: quad)
            }.value
            if let j = pages.firstIndex(where: { $0.id == id }) { pages[j].thumbnail = thumb }
        }
    }

    /// Hủy phiên chụp: xóa các ảnh tạm.
    func discardAll() {
        for p in pages { try? FileManager.default.removeItem(at: p.imageURL) }
        pages.removeAll()
    }
}
