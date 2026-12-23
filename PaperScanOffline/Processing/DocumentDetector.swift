import CoreGraphics
import CoreVideo
import ImageIO
import Vision

/// Nhận diện 4 góc tài liệu bằng Vision (chạy hoàn toàn trên máy).
///
/// Ưu tiên `VNDetectDocumentSegmentationRequest` (mạng nơ-ron chuyên cho giấy tờ, iOS 15+);
/// nếu không có kết quả tin cậy thì dùng `VNDetectRectanglesRequest`.
final class DocumentDetector {
    struct Detection: Equatable {
        var quad: Quad
        var confidence: Float
    }

    var useDocumentSegmentation = true
    var minimumArea: CGFloat = 0.04

    func detect(pixelBuffer: CVPixelBuffer, orientation: CGImagePropertyOrientation) -> Detection? {
        perform(VNImageRequestHandler(cvPixelBuffer: pixelBuffer, orientation: orientation, options: [:]))
    }

    func detect(cgImage: CGImage) -> Detection? {
        perform(VNImageRequestHandler(cgImage: cgImage, orientation: .up, options: [:]))
    }

    private func perform(_ handler: VNImageRequestHandler) -> Detection? {
        if useDocumentSegmentation {
            let request = VNDetectDocumentSegmentationRequest()
            if (try? handler.perform([request])) != nil,
               let obs = request.results?.first, obs.confidence >= 0.6,
               let d = makeDetection(obs) {
                return d
            }
        }
        let rect = VNDetectRectanglesRequest()
        rect.minimumAspectRatio = 0.2
        rect.maximumAspectRatio = 1.0
        rect.minimumSize = 0.2
        rect.quadratureTolerance = 30
        rect.minimumConfidence = 0.5
        rect.maximumObservations = 1
        if (try? handler.perform([rect])) != nil, let obs = rect.results?.first {
            return makeDetection(obs)
        }
        return nil
    }

    private func makeDetection(_ o: VNRectangleObservation) -> Detection? {
        let q = Quad.fromVision(topLeft: o.topLeft, topRight: o.topRight,
                                bottomRight: o.bottomRight, bottomLeft: o.bottomLeft)
        guard let ordered = Quad.ordered(q.points)?.clamped(),
              ordered.isConvex, ordered.area >= minimumArea else { return nil }
        return Detection(quad: ordered, confidence: o.confidence)
    }
}
