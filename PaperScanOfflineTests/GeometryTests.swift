import CoreGraphics
import XCTest
@testable import PaperScanOffline

final class QuadTests: XCTestCase {
    func testVisionCoordinatesAreFlipped() {
        let q = Quad.fromVision(topLeft: CGPoint(x: 0.1, y: 0.9), topRight: CGPoint(x: 0.9, y: 0.9),
                                bottomRight: CGPoint(x: 0.9, y: 0.1), bottomLeft: CGPoint(x: 0.1, y: 0.1))
        XCTAssertEqual(q.topLeft.x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(q.topLeft.y, 0.1, accuracy: 1e-9)
        XCTAssertEqual(q.bottomRight.x, 0.9, accuracy: 1e-9)
        XCTAssertEqual(q.bottomRight.y, 0.9, accuracy: 1e-9)
    }

    func testOrderingFromAnyPermutation() {
        let truth = Quad(points: [CGPoint(x: 0.2, y: 0.15), CGPoint(x: 0.85, y: 0.2),
                                  CGPoint(x: 0.8, y: 0.9), CGPoint(x: 0.1, y: 0.8)])
        let pts = truth.points
        let permutations = [[0, 1, 2, 3], [3, 2, 1, 0], [2, 0, 3, 1], [1, 3, 0, 2], [3, 0, 2, 1]]
        for perm in permutations {
            let ordered = Quad.ordered(perm.map { pts[$0] })
            XCTAssertEqual(ordered, truth, "Hoán vị \(perm) phải sắp lại đúng TL, TR, BR, BL")
        }
    }

    func testAreaAndConvexity() {
        XCTAssertEqual(Quad.full.area, 1, accuracy: 1e-9)
        XCTAssertEqual(Quad.inset(by: 0.25).area, 0.25, accuracy: 1e-9)
        XCTAssertTrue(Quad.full.isConvex)
        // Hình nơ (tự cắt) không hợp lệ
        let bowtie = Quad(points: [CGPoint(x: 0, y: 0), CGPoint(x: 1, y: 1), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)])
        XCTAssertFalse(bowtie.isConvex)
        // Ba điểm thẳng hàng → suy biến
        let degenerate = Quad(points: [CGPoint(x: 0, y: 0), CGPoint(x: 0.5, y: 0), CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1)])
        XCTAssertFalse(degenerate.isConvex)
    }

    func testClampAndInterpolation() {
        let outside = Quad(points: [CGPoint(x: -0.2, y: -0.1), CGPoint(x: 1.3, y: 0), CGPoint(x: 1, y: 1.5), CGPoint(x: 0, y: 1)])
        XCTAssertEqual(outside.clamped(), .full)
        let mid = Quad.full.interpolated(to: .inset(by: 0.2), factor: 0.5)
        XCTAssertEqual(mid.topLeft.x, 0.1, accuracy: 1e-9)
        XCTAssertEqual(Quad.full.maxCornerDistance(to: .inset(by: 0.1)), hypot(0.1, 0.1), accuracy: 1e-9)
    }

    func testCorePointConversion() {
        let extent = CGRect(x: 0, y: 0, width: 100, height: 200)
        let p = Quad.full.ciPoints(in: extent)
        XCTAssertEqual(p[0], CGPoint(x: 0, y: 200))   // TL → trên cùng trong hệ CI
        XCTAssertEqual(p[2], CGPoint(x: 100, y: 0))   // BR → gốc dưới
        let shifted = Quad.full.ciPoints(in: CGRect(x: 10, y: 20, width: 100, height: 200))
        XCTAssertEqual(shifted[3], CGPoint(x: 10, y: 20))
    }

    func testCodableRoundTrip() throws {
        let page = ScanPage(quad: .inset(by: 0.07), rotation: 90, filter: .vivid,
                            adjustments: ImageAdjustments(brightness: 0.1, contrast: 1.2),
                            originalPixelSize: CGSize(width: 3024, height: 4032))
        let data = try JSONEncoder().encode(page)
        XCTAssertEqual(try JSONDecoder().decode(ScanPage.self, from: data), page)
    }
}

final class CoordinateMapperTests: XCTestCase {
    func testAspectFit() {
        let r = CoordinateMapper.aspectFitRect(contentSize: CGSize(width: 300, height: 400), in: CGSize(width: 600, height: 600))
        XCTAssertEqual(r, CGRect(x: 75, y: 0, width: 450, height: 600))
    }

    func testAspectFillMatchesCameraPreview() {
        // Khung camera 3:4 trên màn hình 390×844 (iPhone 14) – bị cắt hai bên.
        let r = CoordinateMapper.aspectFillRect(contentSize: CGSize(width: 3, height: 4), in: CGSize(width: 390, height: 844))
        XCTAssertEqual(r.height, 844, accuracy: 1e-6)
        XCTAssertEqual(r.width, 633, accuracy: 1e-6)
        XCTAssertEqual(r.minX, -121.5, accuracy: 1e-6)
    }

    func testViewRoundTrip() {
        let rect = CGRect(x: 20, y: 40, width: 300, height: 400)
        let p = CGPoint(x: 0.25, y: 0.8)
        let v = CoordinateMapper.viewPoint(fromNormalized: p, in: rect)
        XCTAssertEqual(v, CGPoint(x: 95, y: 360))
        let back = CoordinateMapper.normalizedPoint(fromView: v, in: rect)
        XCTAssertEqual(back.x, p.x, accuracy: 1e-9)
        XCTAssertEqual(back.y, p.y, accuracy: 1e-9)
        XCTAssertEqual(CoordinateMapper.normalizedPoint(fromView: CGPoint(x: -50, y: 900), in: rect), CGPoint(x: 0, y: 1))
    }

    func testVisionToScreenPipeline() {
        // Vision (gốc dưới-trái) → Quad (gốc trên-trái) → màn hình
        let q = Quad.fromVision(topLeft: CGPoint(x: 0.5, y: 0.75), topRight: CGPoint(x: 0.9, y: 0.75),
                                bottomRight: CGPoint(x: 0.9, y: 0.25), bottomLeft: CGPoint(x: 0.5, y: 0.25))
        let rect = CGRect(x: 0, y: 0, width: 300, height: 400)
        let tl = CoordinateMapper.viewPoint(fromNormalized: q.topLeft, in: rect)
        XCTAssertEqual(tl.x, 150, accuracy: 1e-9)
        XCTAssertEqual(tl.y, 100, accuracy: 1e-9) // phía trên màn hình
    }
}

final class AspectRatioTests: XCTestCase {
    func testFrontalRectangleUsesEdgeRatio() {
        let q = Quad(points: [CGPoint(x: 0.2, y: 0.1), CGPoint(x: 0.8, y: 0.1), CGPoint(x: 0.8, y: 0.9), CGPoint(x: 0.2, y: 0.9)])
        let r = AspectRatioEstimator.estimate(quad: q, imageSize: CGSize(width: 1000, height: 1000))
        XCTAssertEqual(r, 0.6 / 0.8, accuracy: 1e-6)
    }

    func testRecoversTrueA4RatioFromTiltedPhoto() {
        let canvas = CGSize(width: 3024, height: 4032)
        for (tx, ty) in [(24.0, 14.0), (35.0, -10.0), (15.0, 25.0), (30.0, 20.0)] {
            let q = TestImages.projectedQuad(canvas: canvas, tiltXDegrees: tx, tiltYDegrees: ty, distance: 700)
            let r = AspectRatioEstimator.estimate(quad: q, imageSize: canvas)
            XCTAssertEqual(Double(r), 210.0 / 297.0, accuracy: 0.707 * 0.02, "Nghiêng (\(tx)°, \(ty)°)")
        }
    }

    func testDegenerateInputIsFinite() {
        let line = Quad(points: [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.5, y: 0.5)])
        XCTAssertTrue(AspectRatioEstimator.estimate(quad: line, imageSize: CGSize(width: 10, height: 10)).isFinite)
    }
}
