import AVFoundation
import UIKit

/// Camera sau: preview, phân tích khung hình realtime, chụp ảnh tĩnh chất lượng cao.
final class CameraService: NSObject, ObservableObject {
    enum Status: Equatable {
        case idle, running, unauthorized, unavailable, failed
    }

    enum Flash: String, CaseIterable {
        case off, auto, on

        var symbol: String {
            switch self {
            case .off: return "bolt.slash.fill"
            case .auto: return "bolt.badge.automatic.fill"
            case .on: return "bolt.fill"
            }
        }

        var avMode: AVCaptureDevice.FlashMode {
            switch self {
            case .off: return .off
            case .auto: return .auto
            case .on: return .on
            }
        }

        var next: Flash {
            switch self {
            case .off: return .auto
            case .auto: return .on
            case .on: return .off
            }
        }
    }

    @Published private(set) var status: Status = .idle
    @Published private(set) var flash: Flash = .off
    @Published private(set) var torchOn = false
    @Published private(set) var hasFlash = false

    let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "paperscan.camera.session")
    private let videoQueue = DispatchQueue(label: "paperscan.camera.video", qos: .userInitiated)
    private let photoOutput = AVCapturePhotoOutput()
    private let videoOutput = AVCaptureVideoDataOutput()
    private var device: AVCaptureDevice?
    private var isConfigured = false

    // Chỉ truy cập trên sessionQueue.
    private var captureFlashMode: AVCaptureDevice.FlashMode = .off
    private var captureTorchOn = false

    private let lock = NSLock()
    private var pendingPhoto: CheckedContinuation<Data, Error>?

    /// Gọi trên hàng đợi video cho mỗi khung hình. Gán trước khi `start()`.
    var frameHandler: ((CMSampleBuffer) -> Void)?

    /// Camera đã lấy nét và đo sáng xong (an toàn để đọc từ hàng đợi video).
    var isSettled: Bool {
        guard let d = device else { return true }
        return !d.isAdjustingFocus && !d.isAdjustingExposure
    }

    // MARK: - Vòng đời

    func start() async {
        guard await Self.requestAuthorization() else {
            await MainActor.run { status = .unauthorized }
            return
        }
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if !self.isConfigured { self.configure() }
            guard self.isConfigured else { return }
            if !self.session.isRunning { self.session.startRunning() }
            DispatchQueue.main.async { self.status = .running }
        }
    }

    func stop() {
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.applyTorch(false)
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    static func requestAuthorization() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: .video)
        default: return false
        }
    }

    /// Ưu tiên camera ảo (triple/dual-wide) để iPhone có macro tự chuyển sang ống siêu rộng khi chụp sát.
    /// Lưu ý: camera ảo mặc định ở zoom 1.0 = ống **siêu rộng (0.5x)**; trên iPhone 12 trở về trước ống này
    /// lấy nét cố định → ảnh mờ. Vì vậy `configureDevice` luôn đặt zoom về ống góc rộng (xem `wideLensZoomFactor`).
    static func bestBackCamera() -> AVCaptureDevice? {
        let types: [AVCaptureDevice.DeviceType] = [.builtInTripleCamera, .builtInDualWideCamera,
                                                   .builtInDualCamera, .builtInWideAngleCamera]
        for t in types {
            if let d = AVCaptureDevice.default(t, for: .video, position: .back) { return d }
        }
        return nil
    }

    /// Chọn độ phân giải ảnh tĩnh lớn nhất nhưng ≤ ~12.6 MP: đủ nét cho chữ nhỏ,
    /// tránh ảnh 48 MP làm chậm xử lý và tốn RAM.
    static func preferredPhotoDimensions(from options: [CMVideoDimensions],
                                         maxPixels: Int64 = 12_600_000) -> CMVideoDimensions? {
        func area(_ d: CMVideoDimensions) -> Int64 { Int64(d.width) * Int64(d.height) }
        let fitting = options.filter { area($0) <= maxPixels }
        return fitting.max(by: { area($0) < area($1) }) ?? options.min(by: { area($0) < area($1) })
    }

    private func configure() {
        guard let device = Self.bestBackCamera() else {
            DispatchQueue.main.async { self.status = .unavailable }
            return
        }
        session.beginConfiguration()
        session.sessionPreset = .photo
        do {
            let input = try AVCaptureDeviceInput(device: device)
            guard session.canAddInput(input), session.canAddOutput(photoOutput), session.canAddOutput(videoOutput)
            else { throw ScanError.cameraUnavailable }
            session.addInput(input)
            session.addOutput(photoOutput)

            videoOutput.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String:
                                            kCVPixelFormatType_420YpCbCr8BiPlanarFullRange]
            videoOutput.alwaysDiscardsLateVideoFrames = true
            videoOutput.setSampleBufferDelegate(self, queue: videoQueue)
            session.addOutput(videoOutput)
        } catch {
            session.commitConfiguration()
            DispatchQueue.main.async { self.status = .failed }
            return
        }
        photoOutput.maxPhotoQualityPrioritization = .quality
        if let connection = photoOutput.connection(with: .video), connection.isVideoRotationAngleSupported(90) {
            connection.videoRotationAngle = 90 // ảnh chụp dọc
        }
        session.commitConfiguration()

        if let dims = Self.preferredPhotoDimensions(from: device.activeFormat.supportedMaxPhotoDimensions) {
            photoOutput.maxPhotoDimensions = dims
        }
        configureDevice(device)
        self.device = device
        isConfigured = true
        let flashAvailable = device.hasFlash || device.hasTorch
        DispatchQueue.main.async { self.hasFlash = flashAvailable }
    }

    /// Hệ số zoom ứng với ống góc rộng "1x" của camera ảo: điểm chuyển ống đầu tiên khi camera ảo có ống siêu rộng
    /// (dual-wide, triple), ngược lại 1.0.
    static func wideLensZoomFactor(constituents: [AVCaptureDevice.DeviceType], switchOverFactors: [CGFloat]) -> CGFloat {
        guard constituents.contains(.builtInUltraWideCamera), let first = switchOverFactors.first, first > 1 else { return 1 }
        return first
    }

    /// Đổi điểm trên ảnh dọc (chuẩn hóa, gốc trên-trái) sang tọa độ cảm biến (ngang) dùng cho lấy nét/đo sáng
    /// của camera sau – tương đương `captureDevicePointConverted` khi preview xoay 90°.
    static func devicePoint(fromPortraitImagePoint p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.y, 0), 1), y: min(max(1 - p.x, 0), 1))
    }

    private func configureDevice(_ device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            let zoom = Self.wideLensZoomFactor(constituents: device.constituentDevices.map(\.deviceType),
                                               switchOverFactors: device.virtualDeviceSwitchOverVideoZoomFactors.map {
                                                   CGFloat(truncating: $0)
                                               })
            if zoom > 1, zoom <= device.activeFormat.videoMaxZoomFactor { device.videoZoomFactor = zoom }
            if device.isFocusModeSupported(.continuousAutoFocus) { device.focusMode = .continuousAutoFocus }
            if device.isAutoFocusRangeRestrictionSupported { device.autoFocusRangeRestriction = .near }
            if device.isExposureModeSupported(.continuousAutoExposure) { device.exposureMode = .continuousAutoExposure }
            if device.isWhiteBalanceModeSupported(.continuousAutoWhiteBalance) {
                device.whiteBalanceMode = .continuousAutoWhiteBalance
            }
            if device.isLowLightBoostSupported { device.automaticallyEnablesLowLightBoostWhenAvailable = true }
            device.isSubjectAreaChangeMonitoringEnabled = true
        } catch {
            // Giữ cấu hình mặc định nếu không khóa được thiết bị.
        }
    }

    // MARK: - Điều khiển

    // Chỉ truy cập trên sessionQueue.
    private var lastTrackedFocus: CGPoint?
    private var lastTrackedFocusTime = Date.distantPast
    private var lastManualFocusTime = Date.distantPast

    /// Hướng lấy nét/đo sáng liên tục vào giữa tài liệu đang nhận diện (ảnh dọc, chuẩn hóa).
    /// Giới hạn tần suất để ống kính không bị giật; nhường cho thao tác chạm lấy nét của người dùng trong 4 giây.
    func trackDocument(center: CGPoint) {
        sessionQueue.async { [weak self] in
            guard let self, let d = self.device, d.isFocusPointOfInterestSupported else { return }
            let now = Date()
            guard now.timeIntervalSince(self.lastManualFocusTime) > 4,
                  now.timeIntervalSince(self.lastTrackedFocusTime) > 0.7 else { return }
            let p = Self.devicePoint(fromPortraitImagePoint: center)
            if let last = self.lastTrackedFocus, hypot(last.x - p.x, last.y - p.y) < 0.08 { return }
            do {
                try d.lockForConfiguration()
                defer { d.unlockForConfiguration() }
                d.focusPointOfInterest = p
                if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
                if d.isExposurePointOfInterestSupported {
                    d.exposurePointOfInterest = p
                    if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
                }
                self.lastTrackedFocus = p
                self.lastTrackedFocusTime = now
            } catch {}
        }
    }

    /// Lấy nét một lần vào giữa tài liệu ngay trước khi chụp rồi chờ ống kính dừng (tối đa `timeout`).
    /// Sau khi chụp, `finishPhoto` trả về chế độ lấy nét liên tục.
    func focusForCapture(at center: CGPoint?, timeout: TimeInterval = 0.8) async {
        guard let d = device, d.isFocusModeSupported(.autoFocus) else { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            sessionQueue.async {
                do {
                    try d.lockForConfiguration()
                    if let center, d.isFocusPointOfInterestSupported {
                        d.focusPointOfInterest = Self.devicePoint(fromPortraitImagePoint: center)
                    }
                    d.focusMode = .autoFocus
                    d.unlockForConfiguration()
                } catch {}
                cont.resume()
            }
        }
        try? await Task.sleep(nanoseconds: 100_000_000) // để ống kính bắt đầu quét
        let deadline = Date().addingTimeInterval(timeout)
        while d.isAdjustingFocus, Date() < deadline {
            try? await Task.sleep(nanoseconds: 30_000_000)
        }
    }

    private func resumeContinuousFocus() {
        sessionQueue.async { [weak self] in
            guard let d = self?.device, d.isFocusModeSupported(.continuousAutoFocus) else { return }
            do {
                try d.lockForConfiguration()
                d.focusMode = .continuousAutoFocus
                d.unlockForConfiguration()
            } catch {}
        }
    }

    /// Chạm để lấy nét: `devicePoint` theo hệ tọa độ thiết bị (0...1).
    func focus(at devicePoint: CGPoint) {
        sessionQueue.async { [weak self] in
            self?.lastManualFocusTime = Date()
            guard let d = self?.device else { return }
            do {
                try d.lockForConfiguration()
                defer { d.unlockForConfiguration() }
                if d.isFocusPointOfInterestSupported {
                    d.focusPointOfInterest = devicePoint
                    if d.isFocusModeSupported(.continuousAutoFocus) { d.focusMode = .continuousAutoFocus }
                }
                if d.isExposurePointOfInterestSupported {
                    d.exposurePointOfInterest = devicePoint
                    if d.isExposureModeSupported(.continuousAutoExposure) { d.exposureMode = .continuousAutoExposure }
                }
            } catch {}
        }
    }

    func cycleFlash() {
        let next = flash.next
        flash = next
        sessionQueue.async { self.captureFlashMode = next.avMode }
    }

    func toggleTorch() {
        let target = !torchOn
        sessionQueue.async { [weak self] in self?.applyTorch(target) }
    }

    private func applyTorch(_ on: Bool) {
        guard let d = device, d.hasTorch, d.isTorchAvailable else { return }
        do {
            try d.lockForConfiguration()
            d.torchMode = on ? .on : .off
            d.unlockForConfiguration()
            captureTorchOn = on
            DispatchQueue.main.async { self.torchOn = on }
        } catch {}
    }

    // MARK: - Chụp

    func capturePhoto() async throws -> Data {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Data, Error>) in
            sessionQueue.async { [weak self] in
                guard let self, self.isConfigured else {
                    cont.resume(throwing: ScanError.cameraUnavailable)
                    return
                }
                self.lock.lock()
                if self.pendingPhoto != nil {
                    self.lock.unlock()
                    cont.resume(throwing: ScanError.cameraBusy)
                    return
                }
                self.pendingPhoto = cont
                self.lock.unlock()

                let settings: AVCapturePhotoSettings
                if self.photoOutput.availablePhotoCodecTypes.contains(.hevc) {
                    settings = AVCapturePhotoSettings(format: [AVVideoCodecKey: AVVideoCodecType.hevc])
                } else {
                    settings = AVCapturePhotoSettings()
                }
                settings.photoQualityPrioritization = .quality
                let maxDims = self.photoOutput.maxPhotoDimensions
                if maxDims.width > 0, maxDims.height > 0 { settings.maxPhotoDimensions = maxDims }
                let mode: AVCaptureDevice.FlashMode = self.captureTorchOn ? .off : self.captureFlashMode
                if self.photoOutput.supportedFlashModes.contains(mode) { settings.flashMode = mode }
                self.photoOutput.capturePhoto(with: settings, delegate: self)
            }
        }
    }

    private func finishPhoto(_ result: Result<Data, Error>) {
        lock.lock()
        let cont = pendingPhoto
        pendingPhoto = nil
        lock.unlock()
        resumeContinuousFocus()
        cont?.resume(with: result)
    }
}

extension CameraService: AVCapturePhotoCaptureDelegate {
    func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        if let error {
            finishPhoto(.failure(error))
        } else if let data = photo.fileDataRepresentation() {
            finishPhoto(.success(data))
        } else {
            finishPhoto(.failure(ScanError.invalidImage))
        }
    }
}

extension CameraService: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        frameHandler?(sampleBuffer)
    }
}
