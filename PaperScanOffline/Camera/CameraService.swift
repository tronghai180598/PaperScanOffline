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

    /// Ưu tiên camera ảo (triple/dual-wide) để iPhone Pro tự chuyển sang ống siêu rộng khi chụp sát (macro).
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

    private func configureDevice(_ device: AVCaptureDevice) {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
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

    /// Chạm để lấy nét: `devicePoint` theo hệ tọa độ thiết bị (0...1).
    func focus(at devicePoint: CGPoint) {
        sessionQueue.async { [weak self] in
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
