import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UIKit

/// Toàn bộ pipeline xử lý ảnh, 100% trên máy bằng Core Image (GPU).
///
/// Thứ tự: ảnh gốc → nắn phối cảnh theo Quad → xoay → bộ lọc màu → điều chỉnh thủ công.
/// Ảnh gốc **không bao giờ bị ghi đè**; mọi bước đều có thể làm lại.
final class ImageProcessor {
    static let shared = ImageProcessor()

    /// Không gian làm việc sRGB mở rộng (đã mã hóa gamma): ngưỡng trắng/đen mang tính cảm quan,
    /// còn dải "mở rộng" giữ được màu Display P3 của camera iPhone trong lúc xử lý.
    let context: CIContext
    let outputColorSpace: CGColorSpace = CGColorSpace(name: CGColorSpace.sRGB)!

    init() {
        context = CIContext(options: [
            .workingColorSpace: CGColorSpace(name: CGColorSpace.extendedSRGB)!,
            .workingFormat: CIFormat.RGBAh,
            .cacheIntermediates: false
        ])
    }

    // MARK: - Kernel tùy biến

    /// Chia ảnh cho bản đồ chiếu sáng: nền giấy → trắng, bóng đổ biến mất,
    /// **tỷ lệ giữa các kênh màu được giữ** nên dấu đỏ vẫn đỏ, chữ ký xanh vẫn xanh.
    ///
    /// Dùng hai bản đồ:
    /// - `f` (mịn, bán kính nhỏ): bám sát cả mép bóng đổ sắc như bóng điện thoại/bàn tay → không để lại viền bóng.
    /// - `c` (thô, bán kính lớn): dùng cho vùng tối rộng (khối chữ đậm, logo, ảnh) để chúng không bị "tẩy trắng".
    /// Chọn giữa hai bản đồ theo độ sáng tương đối của `f` so với giấy (`g`): giấy trong bóng vẫn còn ≥ ~35% độ sáng
    /// giấy ngoài bóng, còn mực/ảnh tối thì thấp hơn nhiều; và theo độ bão hòa của `f` (bóng gần như không màu,
    /// ảnh màu thì có màu).
    /// - `chroma`: giữ bao nhiêu phần màu của ánh sáng khi chia (1 = cân bằng trắng hoàn toàn, 0 = chỉ độ sáng).
    private static let divideKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 psDivide(__sample s, __sample f, __sample c, __sample g, float gain, float chroma) {
        float gm = max(max(max(g.r, g.g), g.b), 0.001);
        float mf = max(max(f.r, f.g), f.b);
        float nf = min(min(f.r, f.g), f.b);
        float sat = (mf - nf) / max(mf, 0.001);
        float t = smoothstep(0.22, 0.38, mf / gm) * (1.0 - smoothstep(0.2, 0.35, sat));
        vec3 coarse = max(c.rgb, vec3(0.5 * gm));
        vec3 light = mix(coarse, f.rgb, t);
        float m = max(max(light.r, light.g), light.b);
        vec3 illum = mix(vec3(m), light, chroma);
        illum = max(illum, vec3(max(0.12 * gm, 0.04)));
        vec3 r = clamp(s.rgb / illum * gain, 0.0, 1.0);
        return vec4(r, s.a);
    }
    """)

    /// Ngưỡng thích nghi (adaptive threshold) có làm mềm biên để giữ nét chữ mảnh:
    /// điểm là "mực" nếu tối hơn trung bình cục bộ một khoảng `offset`, hoặc tối hơn `floorLevel`
    /// (để vùng chữ đậm lớn không bị rỗng ruột).
    private static let adaptiveKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 psAdaptiveBW(__sample s, __sample m, float offset, float floorLevel, float softness) {
        float l = dot(s.rgb, vec3(0.2126, 0.7152, 0.0722));
        float lm = dot(m.rgb, vec3(0.2126, 0.7152, 0.0722));
        float t = min(lm - offset, 0.92);
        float a = clamp((l - t) * softness + 0.5, 0.0, 1.0);
        float b = clamp((l - floorLevel) * softness + 0.5, 0.0, 1.0);
        float v = min(a, b);
        return vec4(v, v, v, s.a);
    }
    """)

    /// Làm rõ mực sau khi cân bằng sáng:
    /// - **Mực màu** (bút bi xanh/tím, dấu đỏ): giãn khoảng cách các kênh phụ tới kênh mạnh nhất – kênh chủ đạo
    ///   giữ nguyên, kênh phụ giảm → mực vừa đậm màu vừa tối hơn, không bị cắt trần. Nét bút bi mỏng hay bị nhạt khi nền được làm trắng.
    /// - **Đường cong tông**: kéo vùng xám tối (nét chữ, viền chữ khử răng cưa) về gần đen, giữ nguyên vùng sáng ≥ 0.85
    ///   (chỉ vùng < 0.75) nên nền giấy không bị xám đi. Nhân cùng một hệ số cho 3 kênh → không đổi sắc màu.
    /// - **Làm trắng viền quanh chữ**: JPEG của camera để lại quầng màu nhạt (be/vàng, độ bão hòa ~0.1–0.2, sáng ~0.8–0.9)
    ///   bám quanh nét chữ đen. Bản 1.5 coi quầng này là "mực màu" và làm đậm thêm → vệt bẩn quanh dòng chữ.
    ///   Nay mực màu phải thật sự có màu (bão hòa ≥ 0.22) và đủ tối (< 0.8); điểm ảnh sáng, gần trung tính bị đẩy về trắng.
    /// - Bản 1.6 trên máy thật: dấu đỏ ngả nâu (đường cong tông vẫn làm tối mực màu) và nét bút bi mảnh lốm đốm
    ///   (phần mực nhạt bị làm trắng). Nay đường cong tông bỏ qua mực màu (kênh chủ đạo giữ nguyên → đỏ tươi);
    ///   nét nhạt **xanh/tím** (kênh lam trội) hoặc **đỏ** (r trội, g ≈ b) không bị làm trắng. Quầng JPEG có màu be
    ///   (r > g > b) nên vẫn được làm sạch.
    private static let inkKernel: CIColorKernel? = CIColorKernel(source: """
    kernel vec4 psInk(__sample s, float satBoost, float tone, float whiten) {
        vec3 c = clamp(s.rgb, 0.0, 1.0);
        float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
        float mx = max(max(c.r, c.g), c.b);
        float mn = min(min(c.r, c.g), c.b);
        float sat = (mx - mn) / max(mx, 0.001);
        float ink = smoothstep(0.22, 0.4, sat) * (1.0 - smoothstep(0.62, 0.82, l));
        vec3 col = clamp(vec3(mx) - (vec3(mx) - c) * (1.0 + satBoost * ink), 0.0, 1.0);
        float l2 = max(dot(col, vec3(0.2126, 0.7152, 0.0722)), 0.0001);
        float d = 1.0 - smoothstep(0.3, 0.75, l2);
        float k = tone * (1.0 - ink);
        col = clamp(col * (1.0 - k * d), 0.0, 1.0);
        float neutral = 1.0 - smoothstep(0.2, 0.35, sat);
        float cool = smoothstep(0.03, 0.08, c.b - max(c.r, c.g)) * smoothstep(0.1, 0.18, sat);
        float reddish = smoothstep(0.08, 0.15, c.r - c.g) * (1.0 - smoothstep(0.04, 0.1, abs(c.g - c.b)));
        float protect = max(cool, reddish);
        float w = smoothstep(0.74, 0.9, l2) * neutral * (1.0 - protect) * whiten;
        col = mix(col, vec3(1.0), w);
        return vec4(col, s.a);
    }
    """)

    func inkEnhanced(_ image: CIImage, saturationBoost: Float, tone: Float, whiten: Float = 1) -> CIImage {
        guard let k = Self.inkKernel else { return image }
        return k.apply(extent: image.extent,
                       arguments: [image, NSNumber(value: saturationBoost), NSNumber(value: tone),
                                   NSNumber(value: whiten)]) ?? image
    }

    /// Phóng ảnh trang lên tối thiểu `longSide` px (tối đa ×2) bằng Lanczos, **trước** khi làm nét:
    /// không tạo thêm chi tiết thật, nhưng mép chữ mượt và sắc hơn khi ảnh chụp từ xa chỉ còn ~150 dpi.
    func upscaled(_ image: CIImage, toLongSide longSide: CGFloat) -> CIImage {
        let ext = image.extent
        let current = max(ext.width, ext.height)
        guard longSide > 0, current > 0, current < longSide * 0.98 else { return image }
        let s = min(longSide / current, 2.0)
        let f = CIFilter.lanczosScaleTransform()
        f.inputImage = image.clampedToExtent().cropped(to: ext.insetBy(dx: -4, dy: -4))
        f.scale = Float(s)
        f.aspectRatio = 1
        guard let out = f.outputImage else { return image }
        return out.clampedToExtent().cropped(to: CGRect(x: 0, y: 0,
                                                        width: floor(ext.width * s), height: floor(ext.height * s)))
    }

    // MARK: - Pipeline đầy đủ

    func process(_ original: CIImage, page: ScanPage, minimumLongSide: CGFloat = 0) -> CIImage {
        process(original, quad: page.quad, rotation: page.rotation,
                filter: page.filter, adjustments: page.adjustments, minimumLongSide: minimumLongSide)
    }

    func process(_ original: CIImage, quad: Quad, rotation: Int,
                 filter: FilterMode, adjustments: ImageAdjustments,
                 minimumLongSide: CGFloat = 0) -> CIImage {
        var img = normalizedOrigin(original)
        img = perspectiveCorrected(img, quad: quad)
        img = rotated(img, degrees: rotation)
        // "Màu gốc" giữ nguyên điểm ảnh; các chế độ có làm nét mới cần phóng trước.
        if filter != .original { img = upscaled(img, toLongSide: minimumLongSide) }
        img = applyFilter(filter, to: img)
        if filter != .original { img = cleanedBorder(img) }
        img = applyAdjustments(adjustments, to: img)
        return img
    }

    /// Phủ trắng một khung rất mảnh (~0.3% cạnh dài, ~8 px ở 2600 px) quanh trang đã xử lý:
    /// xóa đường tối 1–2 px do mép giấy/mặt bàn sát khung cắt. Lề A4 rộng ≥ 2 cm nên không chạm nội dung.
    func cleanedBorder(_ image: CIImage) -> CIImage {
        let ext = image.extent
        let w = max(2, (max(ext.width, ext.height) * 0.003).rounded())
        guard ext.width > w * 8, ext.height > w * 8 else { return image }
        return image.cropped(to: ext.insetBy(dx: w, dy: w))
            .composited(over: CIImage(color: .white).cropped(to: ext))
    }

    // MARK: - Hình học

    func normalizedOrigin(_ image: CIImage) -> CIImage {
        let e = image.extent
        guard e.minX != 0 || e.minY != 0 else { return image }
        return image.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    }

    /// Cắt và nắn tứ giác thành hình chữ nhật với **tỷ lệ thật** của tờ giấy.
    func perspectiveCorrected(_ image: CIImage, quad: Quad, preserveAspect: Bool = true) -> CIImage {
        guard !quad.isFullImage, quad.isConvex else { return image }
        let ext = image.extent
        let p = quad.ciPoints(in: ext)

        let f = CIFilter.perspectiveCorrection()
        // Kẹp biên để góc nằm sát mép ảnh không sinh viền trong suốt.
        f.inputImage = image.clampedToExtent()
        f.topLeft = p[0]
        f.topRight = p[1]
        f.bottomRight = p[2]
        f.bottomLeft = p[3]
        f.crop = true
        guard var out = f.outputImage, !out.extent.isInfinite, out.extent.width >= 2, out.extent.height >= 2
        else { return image }
        out = normalizedOrigin(out)
        guard preserveAspect else { return out }

        let ratio = AspectRatioEstimator.estimate(quad: quad, imageSize: ext.size)
        let w = out.extent.width, h = out.extent.height
        var targetW = w, targetH = h
        // Giữ nguyên cạnh có nhiều pixel hơn để không mất độ phân giải.
        if w / h > ratio { targetH = w / ratio } else { targetW = h * ratio }
        let sx = targetW / w, sy = targetH / h
        if abs(sx - 1) < 0.005 && abs(sy - 1) < 0.005 { return out }
        // Lanczos thay vì phép biến đổi affine (song tuyến) để không làm mềm nét chữ khi kéo giãn.
        let lanczos = CIFilter.lanczosScaleTransform()
        lanczos.inputImage = out.clampedToExtent().cropped(to: out.extent.insetBy(dx: -4, dy: -4))
        lanczos.scale = Float(sy)
        lanczos.aspectRatio = Float(sx / sy)
        // Phép co giãn lấy gốc (0,0) làm tâm, nên viền đệm 4 px nằm ngoài khung cắt bên dưới.
        guard let scaled = lanczos.outputImage else { return out }
        return scaled.clampedToExtent().cropped(to: CGRect(x: 0, y: 0, width: floor(targetW), height: floor(targetH)))
    }

    /// Xoay theo chiều kim đồng hồ (bội số 90°), không nội suy nên không mất nét.
    func rotated(_ image: CIImage, degrees: Int) -> CIImage {
        let d = ((degrees % 360) + 360) % 360
        let orientation: CGImagePropertyOrientation
        switch d {
        case 90: orientation = .right
        case 180: orientation = .down
        case 270: orientation = .left
        default: return image
        }
        return normalizedOrigin(image.oriented(orientation))
    }

    func scaled(_ image: CIImage, maxDimension: CGFloat) -> CIImage {
        let longSide = max(image.extent.width, image.extent.height)
        guard longSide > maxDimension, longSide > 0 else { return image }
        let f = CIFilter.lanczosScaleTransform()
        f.inputImage = image
        f.scale = Float(maxDimension / longSide)
        f.aspectRatio = 1
        return normalizedOrigin(f.outputImage ?? image)
    }

    // MARK: - Cân bằng chiếu sáng (nền cho hầu hết bộ lọc)

    /// Ước lượng ánh sáng chiếu lên giấy: lấy cực đại cục bộ (loại bỏ chữ) rồi làm mịn.
    /// Tính trên ảnh thu nhỏ (cạnh dài 512 px) để nhanh và không phụ thuộc độ phân giải.
    /// - Returns: `fine` – bản đồ bám sát mép bóng (bán kính nhỏ); `coarse` – bản đồ bán kính lớn bỏ qua cả
    ///   khối tối rộng; `global` – ảnh hằng số (vô hạn) mang mức sáng giấy cao nhất. Hai bản đồ cùng kích thước ảnh.
    func illuminationMap(of image: CIImage) -> (fine: CIImage, coarse: CIImage, global: CIImage) {
        let ext = image.extent
        let longSide = max(ext.width, ext.height)
        guard longSide > 0 else { return (image, image, image) }
        let scale = min(1, 512 / longSide)
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let smallExtent = small.extent

        func background(maxRadius: Float, blurRadius: Float) -> CIImage {
            let maxFilter = CIFilter.morphologyMaximum()
            maxFilter.inputImage = small.clampedToExtent()
            maxFilter.radius = maxRadius
            // Đóng hình thái (max rồi min): xóa chữ tối nhỏ hơn bán kính nhưng trả mép bóng về đúng chỗ,
            // tránh dải tối dọc mép bóng mà riêng phép max để lại.
            let minFilter = CIFilter.morphologyMinimum()
            minFilter.inputImage = maxFilter.outputImage
            minFilter.radius = maxRadius
            let blur = CIFilter.gaussianBlur()
            blur.inputImage = minFilter.outputImage
            blur.radius = blurRadius
            return (blur.outputImage ?? small).cropped(to: smallExtent)
        }
        // Bán kính 5 px (trên 512) > nửa nét chữ thường → loại được chữ nhưng vẫn theo kịp mép bóng sắc.
        let fine = background(maxRadius: 5, blurRadius: 3)
        let coarse = background(maxRadius: 24, blurRadius: 18)

        let global = coarse.applyingFilter("CIAreaMaximum",
                                           parameters: [kCIInputExtentKey: CIVector(cgRect: smallExtent)])
            .clampedToExtent()
        func upscaled(_ m: CIImage) -> CIImage {
            m.transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale)).clampedToExtent().cropped(to: ext)
        }
        return (upscaled(fine), upscaled(coarse), global)
    }

    func normalizeIllumination(_ image: CIImage, gain: Float = 1.04, chroma: Float = 0.6) -> CIImage {
        guard let k = Self.divideKernel else { return image }
        let map = illuminationMap(of: image)
        return k.apply(extent: image.extent,
                       arguments: [image, map.fine, map.coarse, map.global,
                                   NSNumber(value: gain), NSNumber(value: chroma)])
            ?? image
    }

    // MARK: - Bộ lọc

    func applyFilter(_ mode: FilterMode, to image: CIImage) -> CIImage {
        switch mode {
        case .original: return image
        case .enhanced: return enhancedColor(image)
        case .grayscale: return grayscale(image)
        case .blackWhite: return blackAndWhite(image)
        case .vivid: return vividColor(image)
        }
    }

    /// Màu nâng cao: nền sáng đều, chữ đậm rõ hơn, màu giữ tự nhiên.
    func enhancedColor(_ image: CIImage) -> CIImage {
        let flat = normalizeIllumination(image, gain: 1.05)
        let cc = CIFilter.colorControls()
        cc.inputImage = flat
        cc.saturation = 1.08
        cc.contrast = 1.06
        cc.brightness = 0
        let inked = inkEnhanced(cc.outputImage ?? flat, saturationBoost: 1.0, tone: 0.3)
        let sharpen = CIFilter.unsharpMask()
        sharpen.inputImage = inked
        sharpen.radius = sharpenRadius(for: image)
        sharpen.intensity = 0.7
        return crispText(sharpen.outputImage ?? flat).cropped(to: image.extent)
    }

    func grayscale(_ image: CIImage) -> CIImage {
        let flat = normalizeIllumination(image, gain: 1.03)
        let cc = CIFilter.colorControls()
        cc.inputImage = flat
        cc.saturation = 0
        cc.contrast = 1.08
        let toned = inkEnhanced(cc.outputImage ?? flat, saturationBoost: 0, tone: 0.3)
        let sharpen = CIFilter.unsharpMask()
        sharpen.inputImage = toned
        sharpen.radius = sharpenRadius(for: image)
        sharpen.intensity = 0.7
        return crispText(sharpen.outputImage ?? flat).cropped(to: image.extent)
    }

    func blackAndWhite(_ image: CIImage) -> CIImage {
        guard let k = Self.adaptiveKernel else { return grayscale(image) }
        let flat = normalizeIllumination(image, gain: 1.0)
        let mono = CIFilter.colorControls()
        mono.inputImage = flat
        mono.saturation = 0
        let gray = mono.outputImage ?? flat

        let sharpen = CIFilter.unsharpMask()
        sharpen.inputImage = gray
        sharpen.radius = sharpenRadius(for: image)
        sharpen.intensity = 0.8
        let crisp = (sharpen.outputImage ?? gray).cropped(to: image.extent)

        let mean = localMean(gray)
        let out = k.apply(extent: image.extent,
                          arguments: [crisp, mean, NSNumber(value: 0.08 as Float),
                                      NSNumber(value: 0.42 as Float), NSNumber(value: 14 as Float)])
        return out ?? gray
    }

    func vividColor(_ image: CIImage) -> CIImage {
        let base = enhancedColor(image)
        let vib = CIFilter.vibrance()
        vib.inputImage = base
        vib.amount = 0.45 // vibrance tăng màu nhạt nhiều hơn màu đã đậm → không quá bão hòa
        let cc = CIFilter.colorControls()
        cc.inputImage = vib.outputImage ?? base
        cc.saturation = 1.05
        cc.contrast = 1.05
        return (cc.outputImage ?? base).cropped(to: image.extent)
    }

    /// Trung bình cục bộ (cho ngưỡng thích nghi), tính trên ảnh thu nhỏ.
    func localMean(_ image: CIImage) -> CIImage {
        let ext = image.extent
        let longSide = max(ext.width, ext.height)
        let scale = min(1, 800 / max(longSide, 1))
        let small = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let blur = CIFilter.gaussianBlur()
        blur.inputImage = small.clampedToExtent()
        blur.radius = 12
        let out = (blur.outputImage ?? small).cropped(to: small.extent)
        return out.transformed(by: CGAffineTransform(scaleX: 1 / scale, y: 1 / scale))
            .clampedToExtent().cropped(to: ext)
    }

    /// Làm sắc mép chữ ở tầm chi tiết nhỏ (1–1.5 px) sau unsharp mask bán kính lớn hơn – giống hai tầng làm nét
    /// của các app scan; chỉ tác động lên độ sáng nên không đổi màu dấu/chữ ký.
    func crispText(_ image: CIImage) -> CIImage {
        let f = CIFilter.sharpenLuminance()
        f.inputImage = image
        f.sharpness = 0.5
        f.radius = 1.2
        return f.outputImage ?? image
    }

    private func sharpenRadius(for image: CIImage) -> Float {
        // ~1px ở ảnh 1500px, ~2px ở ảnh 4000px
        let longSide = Float(max(image.extent.width, image.extent.height))
        return min(2.5, max(0.8, longSide / 1800))
    }

    // MARK: - Điều chỉnh thủ công

    func applyAdjustments(_ a: ImageAdjustments, to image: CIImage) -> CIImage {
        guard !a.isNeutral else { return image }
        var img = image

        if a.shadowReduction > 0.001 {
            let flat = normalizeIllumination(img, gain: 1.0)
            let mix = CIFilter.dissolveTransition()
            mix.inputImage = img
            mix.targetImage = flat
            mix.time = Float(min(max(a.shadowReduction, 0), 1))
            img = mix.outputImage ?? img
        }
        if abs(a.exposure) > 0.001 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = img
            f.ev = Float(a.exposure)
            img = f.outputImage ?? img
        }
        if a.shadows > 0.001 || a.highlights < 0.999 {
            let f = CIFilter.highlightShadowAdjust()
            f.inputImage = img
            f.shadowAmount = Float(a.shadows)
            f.highlightAmount = Float(a.highlights)
            img = f.outputImage ?? img
        }
        if abs(a.brightness) > 0.001 || abs(a.contrast - 1) > 0.001 || abs(a.saturation - 1) > 0.001 {
            let f = CIFilter.colorControls()
            f.inputImage = img
            f.brightness = Float(a.brightness)
            f.contrast = Float(a.contrast)
            f.saturation = Float(a.saturation)
            img = f.outputImage ?? img
        }
        if a.sharpness > 0.001 {
            let f = CIFilter.sharpenLuminance()
            f.inputImage = img
            f.sharpness = Float(a.sharpness * 1.2)
            f.radius = sharpenRadius(for: image) * 1.4
            img = f.outputImage ?? img
        }
        return img.cropped(to: image.extent)
    }

    // MARK: - Xuất ảnh

    func cgImage(from image: CIImage, colorSpace: CGColorSpace? = nil) -> CGImage? {
        context.createCGImage(image, from: image.extent, format: .RGBA8,
                              colorSpace: colorSpace ?? outputColorSpace)
    }

    func jpegData(from image: CIImage, quality: CGFloat, colorSpace: CGColorSpace? = nil) -> Data? {
        let opaque = image.settingAlphaOne(in: image.extent)
        let space = colorSpace ?? outputColorSpace
        let qualityKey = CIImageRepresentationOption(rawValue: kCGImageDestinationLossyCompressionQuality as String)
        return context.jpegRepresentation(of: opaque, colorSpace: space, options: [qualityKey: quality])
    }
}
