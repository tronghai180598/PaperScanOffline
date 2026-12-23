import CoreImage
import ImageIO
import UIKit

/// Ghép các trang thành PDF, **ghi trực tiếp ra file từng trang một** (UIGraphicsPDFRenderer)
/// để 100 trang vẫn không phải giữ hết ảnh trong RAM. PDFKit dùng để xem trước và kiểm tra.
enum PDFExporter {
    static func export(imageURLs: [URL], title: String, options: PDFExportOptions,
                       to destination: URL, progress: ((Int) -> Void)? = nil) throws {
        guard !imageURLs.isEmpty else { throw ScanError.emptyDocument }

        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = [
            kCGPDFContextTitle as String: title,
            kCGPDFContextCreator as String: "PaperScan Offline"
        ]
        let defaultBounds = CGRect(origin: .zero, size: PDFPageSize.a4.pageSize(forImagePixelSize: CGSize(width: 1, height: 2)))
        let renderer = UIGraphicsPDFRenderer(bounds: defaultBounds, format: format)

        var failure: Error?
        try renderer.writePDF(to: destination) { ctx in
            for (index, url) in imageURLs.enumerated() {
                guard failure == nil else { break }
                autoreleasepool {
                    do {
                        let image = try preparedImage(at: url, options: options)
                        let pixelSize = CGSize(width: image.width, height: image.height)
                        let pageBounds = CGRect(origin: .zero,
                                                size: options.pageSize.pageSize(forImagePixelSize: pixelSize))
                        ctx.beginPage(withBounds: pageBounds, pageInfo: [:])
                        let drawRect = CoordinateMapper.aspectFitRect(contentSize: pixelSize, in: pageBounds.size)
                        UIImage(cgImage: image).draw(in: drawRect)
                    } catch {
                        failure = error
                    }
                }
                progress?(index + 1)
            }
        }
        if let failure {
            try? FileManager.default.removeItem(at: destination)
            throw failure
        }
    }

    /// Ảnh của một trang đã sẵn sàng để nhúng.
    /// - Nếu giữ màu và ảnh đã đủ nhỏ: dùng nguyên dữ liệu JPEG đã xử lý (không nén lại → không mất chất lượng).
    /// - Nếu chọn trắng đen hoặc cần giảm dung lượng: xử lý lại rồi nén JPEG theo mức chất lượng.
    static func preparedImage(at url: URL, options: PDFExportOptions) throws -> CGImage {
        let maxDim = options.quality.maxPixelDimension
        if options.colorMode == .asScanned, options.quality == .high,
           let size = ImageFiles.pixelSize(at: url), max(size.width, size.height) <= maxDim,
           let passthrough = ImageFiles.fullImage(at: url) {
            return passthrough
        }
        guard var image = CIImage(contentsOf: url) else { throw ScanError.invalidImage }
        let p = ImageProcessor.shared
        image = p.normalizedOrigin(image)
        if options.colorMode == .blackWhite {
            image = p.blackAndWhite(image)
        }
        image = p.scaled(image, maxDimension: maxDim)
        guard let data = p.jpegData(from: image, quality: options.quality.jpegQuality),
              let src = CGImageSourceCreateWithData(data as CFData, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil)
        else { throw ScanError.encodingFailed }
        return cg
    }

    static func sanitizedFileName(_ name: String) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>\n\r\t")
        let cleaned = name.components(separatedBy: invalid).joined(separator: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "Scan" : String(cleaned.prefix(120))
        return base.lowercased().hasSuffix(".pdf") ? String(base.dropLast(4)) : base
    }
}
