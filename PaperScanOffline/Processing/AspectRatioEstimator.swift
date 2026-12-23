import CoreGraphics
import simd

/// Ước lượng tỷ lệ rộng/cao **thực** của tờ giấy từ 4 góc trong ảnh chụp nghiêng.
///
/// Khi chụp nghiêng, cạnh xa camera bị co lại nên tỷ lệ tính bằng độ dài cạnh trong ảnh bị sai
/// (giấy A4 có thể bị "lùn" đi). Ta dùng mô hình camera pinhole (Zhang & He, 2007 –
/// "Whiteboard scanning and image enhancement") để khôi phục tỷ lệ thật; nếu hình học suy biến
/// (giấy gần như song song với cảm biến) thì tỷ lệ cạnh đã đủ chính xác.
enum AspectRatioEstimator {
    /// - Returns: tỷ lệ width / height của tài liệu thật.
    static func estimate(quad: Quad, imageSize: CGSize) -> CGFloat {
        let w = Double(imageSize.width), h = Double(imageSize.height)
        guard w > 0, h > 0 else { return 1 }
        let p = quad.points.map { SIMD2<Double>(Double($0.x) * w, Double($0.y) * h) }
        let tl = p[0], tr = p[1], br = p[2], bl = p[3]

        let top = simd_distance(tl, tr), bottom = simd_distance(bl, br)
        let left = simd_distance(tl, bl), right = simd_distance(tr, br)
        guard left + right > 1, top + bottom > 1 else { return 1 }
        let edgeRatio = (top + bottom) / (left + right)

        let assumedFocal = 0.6 * (w * w + h * h).squareRoot() // ≈ camera chính iPhone (26 mm tương đương)
        guard let r = projectiveRatio(tl: tl, tr: tr, bl: bl, br: br,
                                      center: SIMD2(w / 2, h / 2), assumedFocal: assumedFocal),
              r.isFinite, r > edgeRatio * 0.6, r < edgeRatio * 1.7
        else { return CGFloat(edgeRatio) }
        return CGFloat(r)
    }

    /// Công thức Zhang–He. m1=TL, m2=TR, m3=BL, m4=BR, tọa độ lấy tâm ảnh làm gốc.
    static func projectiveRatio(tl: SIMD2<Double>, tr: SIMD2<Double>,
                                bl: SIMD2<Double>, br: SIMD2<Double>,
                                center: SIMD2<Double>, assumedFocal: Double) -> Double? {
        func h(_ q: SIMD2<Double>) -> SIMD3<Double> { SIMD3(q.x - center.x, q.y - center.y, 1) }
        let m1 = h(tl), m2 = h(tr), m3 = h(bl), m4 = h(br)

        let d2 = simd_dot(simd_cross(m2, m4), m3)
        let d3 = simd_dot(simd_cross(m3, m4), m2)
        guard abs(d2) > 1e-9, abs(d3) > 1e-9 else { return nil }
        let k2 = simd_dot(simd_cross(m1, m4), m3) / d2
        let k3 = simd_dot(simd_cross(m1, m4), m2) / d3
        let n2 = k2 * m2 - m1
        let n3 = k3 * m3 - m1

        // Mặt giấy song song cảm biến → tỷ lệ cạnh là chính xác.
        if abs(n2.z) < 1e-4 && abs(n3.z) < 1e-4 { return nil }

        // Tiêu cự ước lượng từ chính ảnh; nếu không ổn định thì dùng tiêu cự giả định.
        var f2 = -(n2.x * n3.x + n2.y * n3.y) / (n2.z * n3.z)
        if !f2.isFinite || f2 <= 0 || abs(n2.z) < 0.02 || abs(n3.z) < 0.02 {
            f2 = assumedFocal * assumedFocal
        }
        let num = n2.x * n2.x + n2.y * n2.y + f2 * n2.z * n2.z
        let den = n3.x * n3.x + n3.y * n3.y + f2 * n3.z * n3.z
        guard num > 0, den > 0 else { return nil }
        return (num / den).squareRoot()
    }
}
