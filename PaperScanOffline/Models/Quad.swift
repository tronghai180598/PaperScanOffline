import CoreGraphics
import Foundation

/// Bốn góc tài liệu trong hệ tọa độ ảnh **chuẩn hóa** (0...1), gốc ở **góc trên-trái**.
///
/// Dùng tọa độ chuẩn hóa giúp cùng một Quad áp dụng được cho ảnh gốc độ phân giải cao,
/// ảnh xem trước thu nhỏ và khung hình camera.
struct Quad: Codable, Equatable {
    var topLeft: CGPoint
    var topRight: CGPoint
    var bottomRight: CGPoint
    var bottomLeft: CGPoint

    init(topLeft: CGPoint, topRight: CGPoint, bottomRight: CGPoint, bottomLeft: CGPoint) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    /// Thứ tự: TL, TR, BR, BL.
    init(points p: [CGPoint]) {
        precondition(p.count == 4, "Quad cần đúng 4 điểm")
        self.init(topLeft: p[0], topRight: p[1], bottomRight: p[2], bottomLeft: p[3])
    }

    static let full = Quad(points: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 0),
                                    CGPoint(x: 1, y: 1), CGPoint(x: 0, y: 1)])

    static func inset(by d: CGFloat) -> Quad {
        Quad(points: [CGPoint(x: d, y: d), CGPoint(x: 1 - d, y: d),
                      CGPoint(x: 1 - d, y: 1 - d), CGPoint(x: d, y: 1 - d)])
    }

    var points: [CGPoint] { [topLeft, topRight, bottomRight, bottomLeft] }

    /// Trọng tâm 4 góc.
    var center: CGPoint {
        CGPoint(x: (topLeft.x + topRight.x + bottomRight.x + bottomLeft.x) / 4,
                y: (topLeft.y + topRight.y + bottomRight.y + bottomLeft.y) / 4)
    }

    subscript(index: Int) -> CGPoint {
        get { points[index] }
        set {
            switch index {
            case 0: topLeft = newValue
            case 1: topRight = newValue
            case 2: bottomRight = newValue
            default: bottomLeft = newValue
            }
        }
    }

    var isFullImage: Bool { maxCornerDistance(to: .full) < 0.0005 }

    // MARK: - Chuyển đổi hệ tọa độ

    /// Vision trả về tọa độ chuẩn hóa với gốc ở **góc dưới-trái** → lật trục Y.
    static func fromVision(topLeft: CGPoint, topRight: CGPoint,
                           bottomRight: CGPoint, bottomLeft: CGPoint) -> Quad {
        func flip(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: 1 - p.y) }
        return Quad(topLeft: flip(topLeft), topRight: flip(topRight),
                    bottomRight: flip(bottomRight), bottomLeft: flip(bottomLeft))
    }

    /// Tọa độ pixel (gốc trên-trái) trong ảnh có kích thước `size`.
    func denormalized(in size: CGSize) -> [CGPoint] {
        points.map { CGPoint(x: $0.x * size.width, y: $0.y * size.height) }
    }

    /// Tọa độ Core Image (pixel, gốc dưới-trái) theo thứ tự TL, TR, BR, BL.
    func ciPoints(in extent: CGRect) -> [CGPoint] {
        points.map { CoordinateMapper.ciPoint(fromNormalized: $0, extent: extent) }
    }

    // MARK: - Hình học

    /// Sắp xếp 4 điểm bất kỳ thành TL, TR, BR, BL (theo chiều kim đồng hồ trên màn hình).
    static func ordered(_ pts: [CGPoint]) -> Quad? {
        guard pts.count == 4 else { return nil }
        let cx = pts.reduce(0) { $0 + $1.x } / 4
        let cy = pts.reduce(0) { $0 + $1.y } / 4
        // Trục Y hướng xuống → góc atan2 tăng dần = chiều kim đồng hồ trên màn hình.
        let sorted = pts.sorted { atan2($0.y - cy, $0.x - cx) < atan2($1.y - cy, $1.x - cx) }
        guard let start = sorted.indices.min(by: { sorted[$0].x + sorted[$0].y < sorted[$1].x + sorted[$1].y })
        else { return nil }
        return Quad(points: (0..<4).map { sorted[(start + $0) % 4] })
    }

    /// Diện tích (công thức shoelace), đơn vị chuẩn hóa: 1 = toàn ảnh.
    var area: CGFloat {
        let p = points
        var s: CGFloat = 0
        for i in 0..<4 {
            let a = p[i], b = p[(i + 1) % 4]
            s += a.x * b.y - b.x * a.y
        }
        return abs(s) / 2
    }

    /// Tứ giác lồi (không tự cắt) thì mới nắn phối cảnh được.
    var isConvex: Bool {
        let p = points
        var sign: CGFloat = 0
        for i in 0..<4 {
            let a = p[i], b = p[(i + 1) % 4], c = p[(i + 2) % 4]
            let cross = (b.x - a.x) * (c.y - b.y) - (b.y - a.y) * (c.x - b.x)
            if abs(cross) < 1e-9 { return false }
            if sign == 0 { sign = cross } else if sign * cross < 0 { return false }
        }
        return true
    }

    func clamped() -> Quad {
        Quad(points: points.map { CGPoint(x: min(max($0.x, 0), 1), y: min(max($0.y, 0), 1)) })
    }

    func maxCornerDistance(to other: Quad) -> CGFloat {
        zip(points, other.points).map { hypot($0.x - $1.x, $0.y - $1.y) }.max() ?? 0
    }

    /// Kéo 4 góc vào trong về phía tâm theo tỷ lệ `k` (0.025 ≈ cắt bớt ~1.2% mỗi cạnh).
    /// Dùng cho khung tự nhận diện: thà mất 1% lề trắng còn hơn lẹm dải mặt bàn tối ở mép trang.
    func shrunk(by k: CGFloat) -> Quad {
        let c = center
        return Quad(points: points.map { CGPoint(x: $0.x + (c.x - $0.x) * k, y: $0.y + (c.y - $0.y) * k) })
    }

    func interpolated(to other: Quad, factor t: CGFloat) -> Quad {
        Quad(points: zip(points, other.points).map {
            CGPoint(x: $0.x + ($1.x - $0.x) * t, y: $0.y + ($1.y - $0.y) * t)
        })
    }
}
