import CoreGraphics

/// Các phép chuyển đổi tọa độ giữa: ảnh chuẩn hóa ↔ khung nhìn (view) ↔ Core Image.
enum CoordinateMapper {
    /// Hình chữ nhật mà nội dung chiếm khi hiển thị kiểu *aspect fit* (vừa khung, có viền).
    static func aspectFitRect(contentSize c: CGSize, in bounds: CGSize) -> CGRect {
        guard c.width > 0, c.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let s = min(bounds.width / c.width, bounds.height / c.height)
        let w = c.width * s, h = c.height * s
        return CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    /// Hình chữ nhật mà nội dung chiếm khi hiển thị kiểu *aspect fill* (lấp đầy, bị cắt mép)
    /// – giống `AVLayerVideoGravity.resizeAspectFill` của camera preview.
    static func aspectFillRect(contentSize c: CGSize, in bounds: CGSize) -> CGRect {
        guard c.width > 0, c.height > 0, bounds.width > 0, bounds.height > 0 else { return .zero }
        let s = max(bounds.width / c.width, bounds.height / c.height)
        let w = c.width * s, h = c.height * s
        return CGRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
    }

    static func viewPoint(fromNormalized p: CGPoint, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + p.x * rect.width, y: rect.minY + p.y * rect.height)
    }

    static func normalizedPoint(fromView p: CGPoint, in rect: CGRect, clamp: Bool = true) -> CGPoint {
        guard rect.width > 0, rect.height > 0 else { return .zero }
        var x = (p.x - rect.minX) / rect.width
        var y = (p.y - rect.minY) / rect.height
        if clamp { x = min(max(x, 0), 1); y = min(max(y, 0), 1) }
        return CGPoint(x: x, y: y)
    }

    /// Điểm chuẩn hóa (gốc trên-trái) → pixel Core Image (gốc dưới-trái).
    static func ciPoint(fromNormalized p: CGPoint, extent: CGRect) -> CGPoint {
        CGPoint(x: extent.minX + p.x * extent.width, y: extent.minY + (1 - p.y) * extent.height)
    }
}
