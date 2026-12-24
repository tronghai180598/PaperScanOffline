import CoreGraphics
import Foundation

/// Logic tự động chụp (thuần, không phụ thuộc camera → kiểm thử được).
///
/// Chụp khi: có tài liệu đủ lớn, 4 góc đứng yên trong `stableDuration`, camera đã lấy nét/đo sáng xong.
/// Chống chụp lặp: sau mỗi lần chụp, phải **mất dấu tài liệu** (ví dụ tay lật trang) hoặc tài liệu
/// **di chuyển đáng kể** thì mới được chụp tiếp; thêm thời gian nghỉ `cooldown`.
struct AutoCaptureController {
    enum Decision: Equatable {
        case searching
        case holding(Double)
        case waitingForNewPage
        /// Có tài liệu nhưng chiếm quá ít khung hình → ảnh trang sẽ thiếu điểm ảnh (mờ). Không tự chụp.
        case tooFar
        case capture
    }

    var stableDuration: TimeInterval = 0.9
    var movementTolerance: CGFloat = 0.02
    var minimumArea: CGFloat = 0.10
    /// Tờ giấy phải chiếm ≥ 30% khung hình (cạnh dài ≈ 2300 px trên ảnh 12 MP) thì mới tự chụp.
    var preferredArea: CGFloat = 0.30
    var cooldown: TimeInterval = 1.5
    var rearmDistance: CGFloat = 0.12
    var rearmAfterLoss: TimeInterval = 0.35

    private var anchor: Quad?
    private var stableSince: Date?
    private var lastCaptureAt: Date?
    private var lastCaptureQuad: Quad?
    private var armed = true
    private var lostSince: Date?

    mutating func update(quad: Quad?, cameraSettled: Bool, now: Date) -> Decision {
        guard let quad, quad.area >= minimumArea, quad.isConvex else {
            anchor = nil
            stableSince = nil
            if lostSince == nil { lostSince = now }
            if !armed, let lost = lostSince, now.timeIntervalSince(lost) >= rearmAfterLoss {
                armed = true
                lastCaptureQuad = nil
            }
            return armed ? .searching : .waitingForNewPage
        }
        lostSince = nil

        if !armed, let last = lastCaptureQuad, quad.maxCornerDistance(to: last) >= rearmDistance {
            armed = true
            lastCaptureQuad = nil
        }

        // So với "mốc" đầu cửa sổ ổn định (không phải khung trước) để không bị trôi chậm.
        if let a = anchor, quad.maxCornerDistance(to: a) <= movementTolerance {
            // vẫn ổn định
        } else {
            anchor = quad
            stableSince = now
        }

        guard armed else { return .waitingForNewPage }
        guard quad.area >= preferredArea else {
            stableSince = now
            return .tooFar
        }
        if let t = lastCaptureAt, now.timeIntervalSince(t) < cooldown { return .holding(0) }

        let elapsed = now.timeIntervalSince(stableSince ?? now)
        let progress = min(1, elapsed / stableDuration)
        if progress >= 1 && cameraSettled { return .capture }
        return .holding(progress)
    }

    mutating func didCapture(quad: Quad?, at now: Date) {
        lastCaptureAt = now
        lastCaptureQuad = quad
        anchor = nil
        stableSince = nil
        // Không biết vị trí giấy → chỉ dựa vào cooldown.
        armed = (quad == nil)
    }

    mutating func reset() {
        anchor = nil
        stableSince = nil
        lastCaptureAt = nil
        lastCaptureQuad = nil
        armed = true
        lostSince = nil
    }
}
