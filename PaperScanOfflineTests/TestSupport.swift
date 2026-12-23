import CoreImage
import CoreImage.CIFilterBuiltins
import UIKit
import XCTest
@testable import PaperScanOffline

/// Sinh ảnh tài liệu tổng hợp có nội dung đã biết để kiểm thử định lượng:
/// dấu đỏ, chữ ký xanh, ảnh màu, chữ nhỏ, nét mảnh 1px, khối chữ đậm.
enum TestImages {
    static let paperSize = CGSize(width: 840, height: 1188) // tỷ lệ A4
    static let paperColor = UIColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 1)
    static let stampRed = UIColor(red: 0.85, green: 0.10, blue: 0.12, alpha: 1)
    static let signatureBlue = UIColor(red: 0.10, green: 0.20, blue: 0.75, alpha: 1)

    // Mốc (tọa độ chuẩn hóa trên tờ giấy phẳng, gốc trên-trái)
    static let stampCenter = CGPoint(x: 620.0 / 840, y: 930.0 / 1188)
    static let blueBar = CGPoint(x: 210.0 / 840, y: 962.0 / 1188)
    static let emptyPaper = CGPoint(x: 300.0 / 840, y: 740.0 / 1188)
    static let emptyPaperRight = CGPoint(x: 760.0 / 840, y: 760.0 / 1188)
    static let emptyPaperLeft = CGPoint(x: 80.0 / 840, y: 760.0 / 1188)
    static let boldBlock = CGPoint(x: 160.0 / 840, y: 490.0 / 1188)
    static let photoBlock = CGPoint(x: 630.0 / 840, y: 570.0 / 1188)
    static let thinLineY: CGFloat = 420

    static func flatPaper() -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return UIGraphicsImageRenderer(size: paperSize, format: format).image { ctx in
            let c = ctx.cgContext
            paperColor.setFill()
            c.fill(CGRect(origin: .zero, size: paperSize))

            let attrs: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11),
                                                        .foregroundColor: UIColor.black]
            for i in 0..<14 {
                ("Dòng chữ nhỏ \(i) – Hợp đồng mua bán, điều khoản 1.2.3, số tiền 1.250.000 đ" as NSString)
                    .draw(at: CGPoint(x: 60, y: 80 + CGFloat(i) * 20), withAttributes: attrs)
            }
            UIColor.black.setFill()
            c.fill(CGRect(x: 60, y: thinLineY, width: 720, height: 1))   // nét mảnh 1px
            c.fill(CGRect(x: 60, y: 460, width: 200, height: 60))       // khối chữ đậm

            let colors = [UIColor(red: 0.95, green: 0.8, blue: 0.1, alpha: 1).cgColor,
                          UIColor(red: 0.2, green: 0.7, blue: 0.3, alpha: 1).cgColor,
                          UIColor(red: 0.5, green: 0.2, blue: 0.7, alpha: 1).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: nil)!
            c.saveGState()
            c.clip(to: CGRect(x: 480, y: 460, width: 300, height: 220))
            c.drawLinearGradient(gradient, start: CGPoint(x: 480, y: 460), end: CGPoint(x: 780, y: 680), options: [])
            c.restoreGState()

            let sig = UIBezierPath()
            sig.move(to: CGPoint(x: 80, y: 900))
            sig.addCurve(to: CGPoint(x: 380, y: 880), controlPoint1: CGPoint(x: 160, y: 820),
                         controlPoint2: CGPoint(x: 260, y: 960))
            sig.lineWidth = 5
            signatureBlue.setStroke()
            sig.stroke()
            signatureBlue.setFill()
            c.fill(CGRect(x: 80, y: 955, width: 260, height: 14))

            stampRed.setStroke()
            let ring = UIBezierPath(ovalIn: CGRect(x: 530, y: 840, width: 180, height: 180))
            ring.lineWidth = 16
            ring.stroke()
            stampRed.setFill()
            UIBezierPath(ovalIn: CGRect(x: 590, y: 900, width: 60, height: 60)).fill()
        }
    }

    static var flatPaperCI: CIImage { CIImage(cgImage: flatPaper().cgImage!) }

    /// Chiếu tờ A4 qua camera pinhole (tâm quang học ở giữa ảnh) → 4 góc trong ảnh.
    static func projectedQuad(canvas: CGSize, tiltXDegrees: Double, tiltYDegrees: Double,
                              distance: Double = 520) -> Quad {
        let w = Double(canvas.width), h = Double(canvas.height)
        let f = 0.8 * (w * w + h * h).squareRoot()
        let ax = tiltXDegrees * .pi / 180, ay = tiltYDegrees * .pi / 180
        let corners: [(Double, Double)] = [(-105, -148.5), (105, -148.5), (105, 148.5), (-105, 148.5)]
        let pts = corners.map { (x0, y0) -> CGPoint in
            var x = x0, y = y0, z = 0.0
            let y1 = y * cos(ax) - z * sin(ax), z1 = y * sin(ax) + z * cos(ax)
            y = y1; z = z1
            let x2 = x * cos(ay) + z * sin(ay), z2 = -x * sin(ay) + z * cos(ay)
            x = x2; z = z2
            z += distance
            return CGPoint(x: (f * x / z + w / 2) / w, y: (f * y / z + h / 2) / h)
        }
        return Quad(points: pts)
    }

    /// Cảnh chụp: tờ giấy nằm nghiêng trên bàn tối, tùy chọn bóng đổ và thiếu sáng.
    static func scene(canvas: CGSize = CGSize(width: 1200, height: 1600), quad: Quad,
                      shadow: Bool = false, brightness: CGFloat = 1) -> CIImage {
        let ext = CGRect(origin: .zero, size: canvas)
        let p = quad.ciPoints(in: ext)
        let warp = CIFilter.perspectiveTransform()
        warp.inputImage = flatPaperCI
        warp.topLeft = p[0]
        warp.topRight = p[1]
        warp.bottomRight = p[2]
        warp.bottomLeft = p[3]
        let desk = CIImage(color: CIColor(red: 0.18, green: 0.17, blue: 0.16)).cropped(to: ext)
        var image = warp.outputImage!.composited(over: desk).cropped(to: ext)

        if shadow {
            // Bóng đổ phủ nửa trái: tối đi ~45%.
            let g = CIFilter.linearGradient()
            g.point0 = CGPoint(x: 0, y: 0)
            g.point1 = CGPoint(x: canvas.width * 0.6, y: 0)
            g.color0 = CIColor(red: 0.55, green: 0.55, blue: 0.55)
            g.color1 = CIColor(red: 1, green: 1, blue: 1)
            let mul = CIFilter.multiplyCompositing()
            mul.inputImage = g.outputImage!.cropped(to: ext)
            mul.backgroundImage = image
            image = mul.outputImage!.cropped(to: ext)
        }
        if brightness != 1 {
            let m = CIFilter.colorMatrix()
            m.inputImage = image
            m.rVector = CIVector(x: brightness, y: 0, z: 0, w: 0)
            m.gVector = CIVector(x: 0, y: brightness, z: 0, w: 0)
            m.bVector = CIVector(x: 0, y: 0, z: brightness, w: 0)
            image = m.outputImage!.cropped(to: ext)
        }
        return image
    }

    static let standardQuad = projectedQuad(canvas: CGSize(width: 1200, height: 1600),
                                            tiltXDegrees: 24, tiltYDegrees: 14)

    static func jpegData(_ image: CIImage, quality: CGFloat = 0.95) -> Data {
        ImageProcessor.shared.jpegData(from: image, quality: quality)!
    }
}

/// Đọc màu trung bình (sRGB 0...1) quanh một điểm chuẩn hóa (gốc trên-trái).
enum Pixel {
    static func sample(_ image: CIImage, at p: CGPoint, radius: Int = 2) -> SIMD3<Double> {
        let ext = image.extent
        let cx = ext.minX + p.x * ext.width
        let cy = ext.minY + (1 - p.y) * ext.height
        let size = radius * 2 + 1
        let rect = CGRect(x: floor(cx) - CGFloat(radius), y: floor(cy) - CGFloat(radius),
                          width: CGFloat(size), height: CGFloat(size))
        var buffer = [UInt8](repeating: 0, count: size * size * 4)
        ImageProcessor.shared.context.render(image, toBitmap: &buffer, rowBytes: size * 4, bounds: rect,
                                             format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
        var sum = SIMD3<Double>(0, 0, 0)
        for i in 0..<(size * size) {
            sum += SIMD3(Double(buffer[i * 4]), Double(buffer[i * 4 + 1]), Double(buffer[i * 4 + 2]))
        }
        return sum / Double(size * size) / 255
    }

    static func luminance(_ c: SIMD3<Double>) -> Double { 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z }

    /// Độ "đỏ": kênh đỏ trội hơn kênh lớn nhất còn lại bao nhiêu.
    static func redness(_ c: SIMD3<Double>) -> Double { c.x - max(c.y, c.z) }
    static func blueness(_ c: SIMD3<Double>) -> Double { c.z - max(c.x, c.y) }
    static func chroma(_ c: SIMD3<Double>) -> Double { max(c.x, c.y, c.z) - min(c.x, c.y, c.z) }
}

func makeTemporaryDirectory(_ name: String = UUID().uuidString) -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("PaperScanTests/\(name)", isDirectory: true)
    try? FileManager.default.removeItem(at: url)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}
