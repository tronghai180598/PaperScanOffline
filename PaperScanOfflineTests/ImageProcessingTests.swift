import CoreImage
import CoreImage.CIFilterBuiltins
import simd
import XCTest
@testable import PaperScanOffline

/// Nắn phối cảnh + các chế độ màu, đo định lượng trên ảnh tổng hợp.
final class PerspectiveTests: XCTestCase {
    let p = ImageProcessor.shared

    func testTiltedPaperBecomesUprightRectangleWithTrueRatio() {
        let scene = TestImages.scene(quad: TestImages.standardQuad)
        let out = p.perspectiveCorrected(scene, quad: TestImages.standardQuad)
        let ratio = out.extent.width / out.extent.height
        XCTAssertEqual(Double(ratio), 840.0 / 1188.0, accuracy: 0.707 * 0.02, "Phải giữ đúng tỷ lệ A4")
        XCTAssertEqual(out.extent.origin, .zero)
        XCTAssertGreaterThan(out.extent.height, 900, "Không được làm giảm độ phân giải")

        // Nội dung nằm đúng vị trí sau khi nắn
        XCTAssertGreaterThan(Pixel.redness(Pixel.sample(out, at: TestImages.stampCenter)), 0.4)
        XCTAssertGreaterThan(Pixel.blueness(Pixel.sample(out, at: TestImages.blueBar)), 0.3)
        XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(out, at: TestImages.emptyPaper)), 0.85)
    }

    func testEdgesContainPaperNotDesk() {
        let scene = TestImages.scene(quad: TestImages.standardQuad)
        let out = p.perspectiveCorrected(scene, quad: TestImages.standardQuad)
        // Gần 4 mép (2%) phải là giấy sáng, không phải mặt bàn tối → cắt đúng, không mất mép
        for pt in [CGPoint(x: 0.5, y: 0.02), CGPoint(x: 0.02, y: 0.6), CGPoint(x: 0.98, y: 0.6), CGPoint(x: 0.5, y: 0.98)] {
            XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(out, at: pt, radius: 1)), 0.75, "Mép \(pt)")
        }
    }

    func testFullQuadIsIdentity() {
        let img = TestImages.flatPaperCI
        XCTAssertEqual(p.perspectiveCorrected(img, quad: .full).extent, img.extent)
    }

    func testRotationSwapsDimensionsAndKeepsContent() {
        let img = TestImages.flatPaperCI
        let r = p.rotated(img, degrees: 90)
        XCTAssertEqual(r.extent.size, CGSize(width: img.extent.height, height: img.extent.width))
        XCTAssertEqual(r.extent.origin, .zero)
        XCTAssertEqual(p.rotated(img, degrees: 360).extent, img.extent)
        // Sau khi xoay phải 90°, điểm (x, y) chuyển thành (1 - y, x)
        let s = TestImages.stampCenter
        XCTAssertGreaterThan(Pixel.redness(Pixel.sample(r, at: CGPoint(x: 1 - s.y, y: s.x))), 0.4)
    }

    func testRenderingIsAtFullResolution() {
        let img = TestImages.flatPaperCI
        let out = p.process(img, quad: .full, rotation: 0, filter: .enhanced, adjustments: .neutral)
        XCTAssertEqual(out.extent, img.extent)
    }
}

final class ColorModeTests: XCTestCase {
    let p = ImageProcessor.shared
    lazy var shadowed: CIImage = {
        let scene = TestImages.scene(quad: TestImages.standardQuad, shadow: true)
        return self.p.perspectiveCorrected(scene, quad: TestImages.standardQuad)
    }()

    // A. Màu gốc
    func testOriginalKeepsColorsExactly() {
        let out = p.applyFilter(.original, to: shadowed)
        for pt in [TestImages.stampCenter, TestImages.blueBar, TestImages.photoBlock, TestImages.emptyPaper] {
            let a = Pixel.sample(shadowed, at: pt), b = Pixel.sample(out, at: pt)
            XCTAssertLessThan(simd_length(a - b), 0.01, "Màu gốc không được thay đổi tại \(pt)")
        }
    }

    // B. Màu nâng cao
    func testEnhancedWhitensPaperRemovesShadowAndKeepsStampAndSignature() {
        let out = p.applyFilter(.enhanced, to: shadowed)
        let litBefore = Pixel.luminance(Pixel.sample(shadowed, at: TestImages.emptyPaperRight))
        let shadowBefore = Pixel.luminance(Pixel.sample(shadowed, at: TestImages.emptyPaperLeft))
        let lit = Pixel.luminance(Pixel.sample(out, at: TestImages.emptyPaperRight))
        let shade = Pixel.luminance(Pixel.sample(out, at: TestImages.emptyPaperLeft))

        XCTAssertGreaterThan(litBefore - shadowBefore, 0.12, "Ảnh test phải có bóng đổ rõ")
        XCTAssertGreaterThan(lit, 0.93, "Nền giấy phải sáng")
        XCTAssertGreaterThan(shade, 0.90, "Vùng bị bóng cũng phải sáng")
        XCTAssertLessThan(abs(lit - shade), 0.05, "Bóng đổ phải gần như biến mất")

        XCTAssertGreaterThan(Pixel.redness(Pixel.sample(out, at: TestImages.stampCenter)), 0.45, "Dấu đỏ phải còn đỏ")
        XCTAssertGreaterThan(Pixel.blueness(Pixel.sample(out, at: TestImages.blueBar)), 0.30, "Chữ ký xanh phải còn xanh")
        XCTAssertGreaterThan(Pixel.chroma(Pixel.sample(out, at: TestImages.photoBlock)), 0.25, "Ảnh màu phải còn màu")
        XCTAssertLessThan(Pixel.luminance(Pixel.sample(out, at: TestImages.boldBlock)), 0.2, "Chữ phải đậm rõ")
    }

    // C. Ảnh xám
    func testGrayscaleIsNeutralAndKeepsTonalLevels() {
        let out = p.applyFilter(.grayscale, to: shadowed)
        let stamp = Pixel.sample(out, at: TestImages.stampCenter)
        XCTAssertLessThan(Pixel.chroma(stamp), 0.02, "Ảnh xám không còn màu")
        let paper = Pixel.luminance(Pixel.sample(out, at: TestImages.emptyPaper))
        let ink = Pixel.luminance(Pixel.sample(out, at: TestImages.boldBlock))
        let stampL = Pixel.luminance(stamp)
        XCTAssertGreaterThan(paper, 0.9)
        XCTAssertLessThan(ink, 0.2)
        XCTAssertTrue(stampL > ink + 0.1 && stampL < paper - 0.1, "Dấu đỏ phải thành mức xám trung gian")
    }

    // D. Trắng đen
    func testBlackWhiteGivesWhitePaperAndSolidBlackText() {
        let out = p.applyFilter(.blackWhite, to: shadowed)
        XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(out, at: TestImages.emptyPaperLeft)), 0.95, "Nền trắng cả trong vùng bóng")
        XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(out, at: TestImages.emptyPaperRight)), 0.95)
        XCTAssertLessThan(Pixel.luminance(Pixel.sample(out, at: TestImages.boldBlock)), 0.1, "Khối chữ đậm không bị rỗng ruột")
        XCTAssertLessThan(Pixel.luminance(Pixel.sample(out, at: TestImages.blueBar, radius: 1)), 0.3, "Chữ ký thành nét đen")
        XCTAssertLessThan(Pixel.chroma(Pixel.sample(out, at: TestImages.stampCenter)), 0.02)
    }

    func testBlackWhiteKeepsOnePixelLines() {
        let flat = TestImages.flatPaperCI
        let out = p.applyFilter(.blackWhite, to: flat)
        let y = TestImages.thinLineY + 0.5
        let onLine = Pixel.sample(out, at: CGPoint(x: 0.5, y: y / 1188), radius: 0)
        let beside = Pixel.sample(out, at: CGPoint(x: 0.5, y: (y + 6) / 1188), radius: 0)
        XCTAssertLessThan(Pixel.luminance(onLine), 0.5, "Nét mảnh 1px phải được giữ")
        XCTAssertGreaterThan(Pixel.luminance(beside), 0.9)
    }

    // E. Màu sống động
    func testVividIsMoreColorfulButNotClipped() {
        let enhanced = p.applyFilter(.enhanced, to: shadowed)
        let vivid = p.applyFilter(.vivid, to: shadowed)
        let ce = Pixel.chroma(Pixel.sample(enhanced, at: TestImages.photoBlock))
        let cv = Pixel.chroma(Pixel.sample(vivid, at: TestImages.photoBlock))
        XCTAssertGreaterThanOrEqual(cv, ce - 0.01)
        XCTAssertGreaterThan(Pixel.redness(Pixel.sample(vivid, at: TestImages.stampCenter)), 0.45)
        XCTAssertGreaterThan(Pixel.blueness(Pixel.sample(vivid, at: TestImages.blueBar)), 0.30)
        XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(vivid, at: TestImages.emptyPaper)), 0.9)
    }

    // Thiếu sáng
    func testLowLightPageIsRecovered() {
        let dark = TestImages.scene(quad: TestImages.standardQuad, brightness: 0.4)
        let corrected = p.perspectiveCorrected(dark, quad: TestImages.standardQuad)
        XCTAssertLessThan(Pixel.luminance(Pixel.sample(corrected, at: TestImages.emptyPaper)), 0.5)
        let out = p.applyFilter(.enhanced, to: corrected)
        XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(out, at: TestImages.emptyPaper)), 0.9)
        XCTAssertGreaterThan(Pixel.redness(Pixel.sample(out, at: TestImages.stampCenter)), 0.35)
    }

    // Màu không bị mất khi lưu file (JPEG) và đọc lại
    /// Bóng điện thoại: mép sắc, tối còn 40% – loại bóng mà bản đồ chiếu sáng cũ (làm mịn rộng, sàn 50%) để lại.
    func testHardPhoneShadowIsRemovedWithoutEdgeBand() {
        let page = TestImages.flatPaperCI
        let h = page.extent.height
        // Vùng bóng: x 0…450, y (từ trên) 600…1188 → trong tọa độ Core Image: y 0…588.
        let shadowRect = CGRect(x: -50, y: -50, width: 500, height: h - 600 + 50)
        let dark = CIImage(color: CIColor(red: 0.4, green: 0.4, blue: 0.4)).cropped(to: shadowRect)
        let mask = dark.composited(over: CIImage(color: .white)).cropped(to: page.extent.insetBy(dx: -20, dy: -20))
        let soften = CIFilter.gaussianBlur()
        soften.inputImage = mask
        soften.radius = 3
        let mul = CIFilter.multiplyCompositing()
        mul.inputImage = (soften.outputImage ?? mask).cropped(to: page.extent)
        mul.backgroundImage = page
        let shadowed = (mul.outputImage ?? page).cropped(to: page.extent)

        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x / 840, y: y / 1188) }
        let insideBefore = Pixel.luminance(Pixel.sample(shadowed, at: at(300, 740)))
        XCTAssertLessThan(insideBefore, 0.45, "Ảnh test phải có bóng đậm")

        let out = p.applyFilter(.enhanced, to: shadowed)
        let inside = Pixel.luminance(Pixel.sample(out, at: at(300, 740)))
        let outside = Pixel.luminance(Pixel.sample(out, at: at(760, 760)))
        XCTAssertGreaterThan(inside, 0.9, "Giấy trong bóng phải trắng lại")
        XCTAssertGreaterThan(outside, 0.9)
        // Sát mép bóng (±20 px) không được còn dải tối/sáng.
        let nearIn = Pixel.luminance(Pixel.sample(out, at: at(430, 740), radius: 1))
        let nearOut = Pixel.luminance(Pixel.sample(out, at: at(470, 740), radius: 1))
        XCTAssertGreaterThan(nearIn, 0.88, "Không còn viền bóng phía trong")
        XCTAssertGreaterThan(nearOut, 0.88, "Không còn viền bóng phía ngoài")
        // Chữ ký xanh nằm trong bóng vẫn xanh và đậm; khối chữ đậm (ngoài bóng) vẫn đen.
        XCTAssertGreaterThan(Pixel.blueness(Pixel.sample(out, at: TestImages.blueBar)), 0.25)
        XCTAssertLessThan(Pixel.luminance(Pixel.sample(out, at: TestImages.boldBlock)), 0.2)
        XCTAssertGreaterThan(Pixel.redness(Pixel.sample(out, at: TestImages.stampCenter)), 0.45)
    }

    func testSharpeningRestoresSoftTextStroke() {
        // Nét chữ 3 px bị mờ (mô phỏng ảnh hơi out nét) trên giấy trắng.
        let paper = CIImage(color: CIColor(red: 0.95, green: 0.95, blue: 0.95)).cropped(to: CGRect(x: 0, y: 0, width: 240, height: 240))
        let stroke = CIImage(color: CIColor(red: 0.1, green: 0.1, blue: 0.1)).cropped(to: CGRect(x: 119, y: 0, width: 3, height: 240))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = stroke.composited(over: paper).clampedToExtent()
        blur.radius = 1.6
        let soft = (blur.outputImage ?? paper).cropped(to: paper.extent)

        let onStroke = CGPoint(x: 120.5 / 240, y: 0.5)
        let besideStroke = CGPoint(x: 132.5 / 240, y: 0.5)
        // So với cùng ảnh chỉ cân bằng sáng (chưa làm nét).
        for (mode, gain) in [(FilterMode.enhanced, Float(1.05)), (.grayscale, Float(1.03))] {
            let base = p.normalizeIllumination(soft, gain: gain)
            let before = Pixel.luminance(Pixel.sample(base, at: onStroke, radius: 0))
            let out = p.applyFilter(mode, to: soft)
            XCTAssertEqual(out.extent, soft.extent)
            let after = Pixel.luminance(Pixel.sample(out, at: onStroke, radius: 0))
            XCTAssertLessThan(after, before - 0.025, "\(mode): nét chữ phải đậm/sắc hơn sau làm nét")
            XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(out, at: besideStroke, radius: 1)), 0.9,
                                 "\(mode): nền cạnh chữ phải vẫn trắng, không viền xám")
        }
    }

    /// Mực bút bi nhạt (như số ngày viết tay) phải xanh đậm hơn so với chỉ cân bằng sáng; nền vẫn trắng.
    func testFaintBallpointInkBecomesDeeperAndMoreSaturated() {
        let rect = CGRect(x: 0, y: 0, width: 240, height: 240)
        let paper = CIImage(color: CIColor(red: 0.93, green: 0.93, blue: 0.92)).cropped(to: rect)
        let ink = CIImage(color: CIColor(red: 0.55, green: 0.62, blue: 0.88)).cropped(to: CGRect(x: 116, y: 60, width: 8, height: 120))
        let img = ink.composited(over: paper)
        let c = CGPoint(x: 0.5, y: 0.5), bg = CGPoint(x: 0.12, y: 0.12)

        let base = Pixel.sample(p.normalizeIllumination(img, gain: 1.05), at: c)
        let out = p.applyFilter(.enhanced, to: img)
        let inkOut = Pixel.sample(out, at: c)
        XCTAssertGreaterThan(Pixel.blueness(inkOut), Pixel.blueness(base) + 0.08, "Mực xanh phải đậm màu hơn")
        XCTAssertLessThan(Pixel.luminance(inkOut), Pixel.luminance(base) - 0.05, "Mực phải tối hơn")
        XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(out, at: bg)), 0.93, "Nền giấy vẫn trắng")
        XCTAssertLessThan(Pixel.chroma(Pixel.sample(out, at: bg)), 0.03, "Nền giấy không bị ám màu")
    }

    /// Nét chữ xám (chữ in mảnh, khử răng cưa) được kéo về gần đen ở cả màu nâng cao và ảnh xám.
    func testGrayTextIsPushedTowardBlack() {
        let rect = CGRect(x: 0, y: 0, width: 240, height: 240)
        let paper = CIImage(color: CIColor(red: 0.94, green: 0.94, blue: 0.94)).cropped(to: rect)
        let text = CIImage(color: CIColor(red: 0.42, green: 0.42, blue: 0.42)).cropped(to: CGRect(x: 116, y: 60, width: 8, height: 120))
        let img = text.composited(over: paper)
        let c = CGPoint(x: 0.5, y: 0.5), bg = CGPoint(x: 0.12, y: 0.12)
        for (mode, gain) in [(FilterMode.enhanced, Float(1.05)), (.grayscale, Float(1.03))] {
            let base = Pixel.luminance(Pixel.sample(p.normalizeIllumination(img, gain: gain), at: c))
            let out = p.applyFilter(mode, to: img)
            XCTAssertLessThan(Pixel.luminance(Pixel.sample(out, at: c)), base - 0.08, "\(mode): chữ xám phải đậm hơn")
            XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(out, at: bg)), 0.93, "\(mode): nền vẫn trắng")
        }
    }

    /// Kernel mực, đo trực tiếp từng loại điểm ảnh (sau cân bằng sáng).
    /// Lỗi bản 1.5 trên máy thật: quầng màu nhạt do JPEG quanh chữ đen bị làm đậm thành vệt bẩn quanh dòng chữ.
    func testInkKernelCleansJPEGHalosAndOnlyBoostsRealInk() {
        func run(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, boost: Float = 1.0) -> SIMD3<Double> {
            let img = CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
            return Pixel.sample(p.inkEnhanced(img, saturationBoost: boost, tone: 0.3), at: CGPoint(x: 0.5, y: 0.5), radius: 0)
        }
        // Quầng be quanh chữ (bão hòa ~0.17, sáng ~0.86) và nền giấy hơi ám vàng → trắng.
        for halo in [(0.95, 0.86, 0.79), (0.88, 0.86, 0.80), (0.97, 0.95, 0.90)] {
            let out = run(halo.0, halo.1, halo.2)
            XCTAssertGreaterThan(Pixel.luminance(out), 0.95, "Quầng \(halo) phải thành trắng")
            XCTAssertLessThan(Pixel.chroma(out), 0.05, "Quầng \(halo) không được còn màu")
        }
        let white = run(1, 1, 1)
        XCTAssertGreaterThan(Pixel.luminance(white), 0.99)
        // Mực bút bi xanh nhạt → xanh đậm hơn và tối hơn.
        let pen = run(0.62, 0.70, 0.99)
        XCTAssertGreaterThan(Pixel.blueness(pen), (0.99 - 0.70) + 0.08)
        XCTAssertLessThan(Pixel.luminance(pen), 0.62)
        // Chữ xám → gần đen hơn; dấu đỏ vẫn đỏ.
        XCTAssertLessThan(Pixel.luminance(run(0.45, 0.45, 0.45, boost: 0)), 0.45 - 0.08)
        XCTAssertGreaterThan(Pixel.redness(run(0.85, 0.25, 0.25)), 0.5)
    }

    /// Bản 1.6 trên máy thật: dấu đỏ ngả nâu, nét bút bi mảnh lốm đốm.
    func testInkKernelKeepsStampBrightAndFaintStrokes() {
        func run(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> SIMD3<Double> {
            let img = CIImage(color: CIColor(red: r, green: g, blue: b)).cropped(to: CGRect(x: 0, y: 0, width: 8, height: 8))
            return Pixel.sample(p.inkEnhanced(img, saturationBoost: 1.0, tone: 0.3), at: CGPoint(x: 0.5, y: 0.5), radius: 0)
        }
        // Dấu đỏ: kênh đỏ không bị làm tối (đỏ tươi, không nâu).
        let stamp = run(0.85, 0.30, 0.30)
        XCTAssertGreaterThan(stamp.x, 0.83, "Dấu đỏ phải giữ độ tươi")
        XCTAssertGreaterThan(Pixel.redness(stamp), 0.5)
        // Nét dấu đỏ nhạt và nét bút bi xanh nhạt (mép nét mảnh) không bị xóa trắng.
        let faintRed = run(0.95, 0.74, 0.74)
        XCTAssertGreaterThan(Pixel.redness(faintRed), 0.15, "Nét dấu nhạt phải còn")
        let faintPen = run(0.74, 0.79, 0.93)
        XCTAssertGreaterThan(Pixel.blueness(faintPen), 0.10, "Mép nét bút bi phải còn")
        XCTAssertLessThan(Pixel.luminance(faintPen), 0.9)
    }

    /// Đường tối mảnh sát mép (mép giấy/mặt bàn) được phủ trắng; nội dung bên trong giữ nguyên, kích thước không đổi.
    func testThinDarkLineAtPageEdgeIsCleaned() {
        let page = TestImages.flatPaperCI
        let ext = page.extent
        let line = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2))
            .cropped(to: CGRect(x: 0, y: ext.height - 2, width: ext.width, height: 2))
        let img = line.composited(over: page).cropped(to: ext)
        let out = p.process(img, quad: .full, rotation: 0, filter: .enhanced, adjustments: .neutral)
        XCTAssertEqual(out.extent, ext)
        XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(out, at: CGPoint(x: 0.5, y: 0.5 / ext.height), radius: 0)), 0.97,
                             "Mép trên phải trắng")
        XCTAssertLessThan(Pixel.luminance(Pixel.sample(out, at: TestImages.boldBlock)), 0.2, "Nội dung giữ nguyên")
        let orig = p.process(img, quad: .full, rotation: 0, filter: .original, adjustments: .neutral)
        XCTAssertLessThan(Pixel.luminance(Pixel.sample(orig, at: CGPoint(x: 0.5, y: 0.5 / ext.height), radius: 0)), 0.5,
                          "Màu gốc không bị can thiệp")
    }

    /// Trang chụp xa (840×1188 ≈ 100 dpi) được phóng ×2 trước khi làm nét; "Màu gốc" giữ nguyên điểm ảnh.
    func testSmallPagesAreUpscaledBeforeSharpening() {
        let img = TestImages.flatPaperCI
        let up = p.process(img, quad: .full, rotation: 0, filter: .enhanced, adjustments: .neutral, minimumLongSide: 2600)
        XCTAssertEqual(up.extent, CGRect(x: 0, y: 0, width: 1680, height: 2376), "Phóng tối đa ×2")
        XCTAssertGreaterThan(Pixel.redness(Pixel.sample(up, at: TestImages.stampCenter)), 0.45, "Nội dung giữ đúng vị trí")
        XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(up, at: CGPoint(x: 0.999, y: 0.5), radius: 0)), 0.5, "Mép không trong suốt")
        let orig = p.process(img, quad: .full, rotation: 0, filter: .original, adjustments: .neutral, minimumLongSide: 2600)
        XCTAssertEqual(orig.extent, img.extent)
        let big = p.upscaled(CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 2000, height: 2700)), toLongSide: 2600)
        XCTAssertEqual(big.extent.size, CGSize(width: 2000, height: 2700), "Ảnh đã đủ lớn thì không phóng")
    }

    func testAspectStretchUsesFullTargetSizeWithoutTransparentEdges() {
        let img = TestImages.scene(quad: TestImages.standardQuad)
        let out = p.perspectiveCorrected(img, quad: TestImages.standardQuad)
        XCTAssertEqual(out.extent.origin, .zero)
        for pt in [CGPoint(x: 0.002, y: 0.5), CGPoint(x: 0.998, y: 0.5), CGPoint(x: 0.5, y: 0.002), CGPoint(x: 0.5, y: 0.998)] {
            XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(out, at: pt, radius: 0)), 0.3, "Mép \(pt) không được trong suốt/đen")
        }
    }

    func testColorSurvivesJPEGRoundTrip() throws {
        let out = p.applyFilter(.enhanced, to: shadowed)
        let data = try XCTUnwrap(p.jpegData(from: out, quality: 0.9))
        let back = try XCTUnwrap(CIImage(data: data))
        XCTAssertGreaterThan(Pixel.redness(Pixel.sample(back, at: TestImages.stampCenter)), 0.45)
        XCTAssertGreaterThan(Pixel.blueness(Pixel.sample(back, at: TestImages.blueBar)), 0.28)
    }
}

final class AdjustmentTests: XCTestCase {
    let p = ImageProcessor.shared
    let gray = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
    let red = CIImage(color: CIColor(red: 0.8, green: 0.1, blue: 0.1)).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
    let center = CGPoint(x: 0.5, y: 0.5)

    func testNeutralAdjustmentsChangeNothing() {
        let out = p.applyAdjustments(.neutral, to: red)
        XCTAssertLessThan(simd_length(Pixel.sample(out, at: center) - Pixel.sample(red, at: center)), 0.005)
    }

    func testBrightnessExposureContrastSaturation() {
        func lum(_ a: ImageAdjustments, _ img: CIImage) -> Double { Pixel.luminance(Pixel.sample(p.applyAdjustments(a, to: img), at: center)) }
        let base = lum(.neutral, gray)
        XCTAssertGreaterThan(lum(ImageAdjustments(brightness: 0.2), gray), base + 0.1)
        XCTAssertLessThan(lum(ImageAdjustments(brightness: -0.2), gray), base - 0.1)
        XCTAssertGreaterThan(lum(ImageAdjustments(exposure: 1), gray), base + 0.1)

        let desaturated = Pixel.sample(p.applyAdjustments(ImageAdjustments(saturation: 0), to: red), at: center)
        XCTAssertLessThan(Pixel.chroma(desaturated), 0.02)
        let boosted = Pixel.sample(p.applyAdjustments(ImageAdjustments(saturation: 1.5), to: red), at: center)
        XCTAssertGreaterThanOrEqual(Pixel.chroma(boosted), Pixel.chroma(Pixel.sample(red, at: center)) - 0.01)
    }

    func testShadowReductionFlattensLighting() {
        let scene = TestImages.scene(quad: TestImages.standardQuad, shadow: true)
        let doc = p.perspectiveCorrected(scene, quad: TestImages.standardQuad)
        let out = p.applyAdjustments(ImageAdjustments(shadowReduction: 1), to: doc)
        let diffBefore = abs(Pixel.luminance(Pixel.sample(doc, at: TestImages.emptyPaperRight))
                             - Pixel.luminance(Pixel.sample(doc, at: TestImages.emptyPaperLeft)))
        let diffAfter = abs(Pixel.luminance(Pixel.sample(out, at: TestImages.emptyPaperRight))
                            - Pixel.luminance(Pixel.sample(out, at: TestImages.emptyPaperLeft)))
        XCTAssertLessThan(diffAfter, diffBefore * 0.4)
    }

    func testAdjustmentsKeepExtent() {
        let a = ImageAdjustments(brightness: 0.1, contrast: 1.3, exposure: 0.4, saturation: 1.2,
                                 sharpness: 0.6, shadowReduction: 0.5, shadows: 0.4, highlights: 0.7)
        XCTAssertEqual(p.applyAdjustments(a, to: TestImages.flatPaperCI).extent, TestImages.flatPaperCI.extent)
    }
}
