import CoreGraphics
import CoreVideo
import ImageIO
import Vision

/// Nhận diện 4 góc tài liệu bằng Vision (chạy hoàn toàn trên máy).
///
/// Kết hợp `VNDetectDocumentSegmentationRequest` (mạng nơ-ron chuyên cho giấy tờ) và
/// `VNDetectRectanglesRequest` (tới 6 hình chữ nhật), chọn ứng viên lớn và giống A4 nhất.
final class DocumentDetector {
    struct Detection: Equatable {
        var quad: Quad
        var confidence: Float
    }

    var useDocumentSegmentation = true
    var minimumArea: CGFloat = 0.04

    func detect(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> Detection? {
        let w = CGFloat(CVPixelBufferGetWidth(pixelBuffer)), h = CGFloat(CVPixelBufferGetHeight(pixelBuffer))
        let rotated: Set<CGImagePropertyOrientation> = [.left, .right, .leftMirrored, .rightMirrored]
        let size = rotated.contains(orientation) ? CGSize(width: h, height: w) : CGSize(width: w, height: h)
        return perform(VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:]),
                       imageSize: size)
    }

    func detect(cgImage: CGImage) -> Detection? {
        perform(VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:]),
                imageSize: CGSize(width: cgImage.width, height: cgImage.height))
    }

    /// Chạy cả mạng phân đoạn tài liệu lẫn dò hình chữ nhật trong một lượt, rồi chọn ứng viên tốt nhất
    /// theo `score`: lớn nhất và giống khổ giấy A4 nhất (sau khi bù phối cảnh).
    private func perform(_ handler: VNImageRequestHandler, imageSize: CGSize) -> Detection? {
        let rect = VNDetectRectanglesRequest()
        rect.minimumAspectRatio = 0.2
        rect.maximumAspectRatio = 1.0
        rect.minimumSize = 0.2
        rect.quadratureTolerance = 30
        rect.minimumConfidence = 0.5
        rect.maximumObservations = 6
        var requests: [VNRequest] = [rect]
        let segmentation = VNDetectDocumentSegmentationRequest()
        if useDocumentSegmentation { requests.append(segmentation) }
        guard (try? handler.perform(requests)) != nil else { return nil }

        var candidates: [Detection] = (rect.results ?? []).compactMap { makeDetection($0) }
        if useDocumentSegmentation, let obs = segmentation.results?.first, obs.confidence >= 0.6,
           let d = makeDetection(obs), !Self.hugsImageBorder(d.quad) {
            candidates.append(d)
        }
        return candidates.max { Self.score($0.quad, imageSize: imageSize) < Self.score($1.quad, imageSize: imageSize) }
    }

    /// Mức độ giống khổ A4 (1 = đúng √2, giảm dần khi lệch), tính trên tỷ lệ thật đã bù phối cảnh.
    static func a4Likeness(_ quad: Quad, imageSize: CGSize) -> CGFloat {
        let r = AspectRatioEstimator.estimate(quad: quad, imageSize: imageSize)
        guard r > 0 else { return 0 }
        let shortOverLong = min(r, 1 / r)
        let d = (shortOverLong - 1 / sqrt(2)) / 0.08
        return exp(-d * d)
    }

    /// Ưu tiên tứ giác lớn; tứ giác tỷ lệ A4 được cộng thêm tới 40% (vẫn nhận hóa đơn, danh thiếp…).
    static func score(_ quad: Quad, imageSize: CGSize) -> CGFloat {
        quad.area * (0.6 + 0.4 * a4Likeness(quad, imageSize: imageSize))
    }

    /// Kết quả của mạng phân đoạn có ≥3 góc dính sát viền ảnh thường là kết quả rác
    /// (đã gặp trên iOS Simulator: một dải ở mép dưới, kể cả với ảnh trống). Khi đó
    /// bỏ qua và dùng `VNDetectRectanglesRequest`, vốn chỉ trả về tứ giác có cạnh thật.
    static func hugsImageBorder(_ quad: Quad, margin: CGFloat = 0.02) -> Bool {
        quad.points.filter { min($0.x, 1 - $0.x, $0.y, 1 - $0.y) < margin }.count >= 3
    }

    private func makeDetection(_ o: VNRectangleObservation) -> Detection? {
        let q = Quad.fromVision(topLeft: o.topLeft, topRight: o.topRight,
                                bottomRight: o.bottomRight, bottomLeft: o.bottomLeft)
        guard let ordered = Quad.ordered(q.points)?.clamped(),
              ordered.isConvex, ordered.area >= minimumArea else { return nil }
        return Detection(quad: ordered, confidence: o.confidence)
    }
}
