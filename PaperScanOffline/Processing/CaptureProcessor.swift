import CoreImage
import Foundation

/// Chuẩn bị một ảnh vừa chụp / nhập: xoay đứng, lưu bản gốc chất lượng cao,
/// nhận diện góc giấy trên ảnh tĩnh độ phân giải cao, tạo thumbnail.
enum CaptureProcessor {
    static var stagingDirectory: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("PaperScanCapture", isDirectory: true)
    }

    static func cleanStagingDirectory() {
        try? FileManager.default.removeItem(at: stagingDirectory)
    }

    static func prepare(imageData: Data, fallbackQuad: Quad?) async throws -> CapturedPage {
        try await Task.detached(priority: .userInitiated) {
            try prepareSync(imageData: imageData, fallbackQuad: fallbackQuad)
        }.value
    }

    static func prepareSync(imageData: Data, fallbackQuad: Quad?,
                            detector: DocumentDetector = DocumentDetector()) throws -> CapturedPage {
        try autoreleasepool {
            guard let decoded = CIImage(data: imageData, options: [.applyOrientationProperty: true]) else {
                throw ScanError.invalidImage
            }
            let processor = ImageProcessor.shared
            let upright = processor.normalizedOrigin(decoded)

            try FileManager.default.createDirectory(at: stagingDirectory, withIntermediateDirectories: true)
            let url = stagingDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("jpg")
            // Bản gốc: chất lượng 0.95, giữ nguyên không gian màu của camera (thường là Display P3).
            let space = decoded.colorSpace ?? processor.outputColorSpace
            guard let jpeg = processor.jpegData(from: upright, quality: 0.95, colorSpace: space) else {
                throw ScanError.encodingFailed
            }
            try jpeg.write(to: url, options: .atomic)

            var quad = fallbackQuad ?? .full
            if let small = ImageFiles.downsampledImage(at: url, maxPixelSize: 1280),
               let detection = detector.detect(cgImage: small) {
                quad = detection.quad
            }
            return CapturedPage(id: UUID(), imageURL: url, quad: quad,
                                pixelSize: upright.extent.size,
                                thumbnail: makeThumbnail(url: url, quad: quad))
        }
    }

    static func makeThumbnail(url: URL, quad: Quad, maxPixelSize: CGFloat = 480) -> CGImage? {
        guard let small = ImageFiles.downsampledImage(at: url, maxPixelSize: maxPixelSize * 1.4) else { return nil }
        let p = ImageProcessor.shared
        let corrected = p.perspectiveCorrected(CIImage(cgImage: small), quad: quad)
        return p.cgImage(from: p.scaled(corrected, maxDimension: maxPixelSize))
    }
}
