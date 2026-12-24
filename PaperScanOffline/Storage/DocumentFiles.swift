import CoreImage
import Foundation

/// Bố cục thư mục lưu trữ (hoàn toàn trong sandbox của app):
///
///     Application Support/PaperScan/Library/
///       <documentID>/document.json
///       <documentID>/pages/<pageID>/original.jpg   ← ảnh gốc, không bao giờ bị sửa
///       <documentID>/pages/<pageID>/processed.jpg  ← ảnh đã cắt/lọc
///       <documentID>/pages/<pageID>/thumb.jpg
///     Documents/<tên>.pdf                           ← PDF đã xuất, hiện trong app Tệp
struct DocumentFiles {
    let root: URL
    let exportsDirectory: URL

    static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("PaperScan/Library", isDirectory: true)
    }

    static var defaultExportsDirectory: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    init(root: URL, exportsDirectory: URL) {
        self.root = root
        self.exportsDirectory = exportsDirectory
    }

    func documentDirectory(_ id: UUID) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func metadataURL(_ id: UUID) -> URL {
        documentDirectory(id).appendingPathComponent("document.json")
    }

    func pageDirectory(_ documentID: UUID, _ pageID: UUID) -> URL {
        documentDirectory(documentID).appendingPathComponent("pages", isDirectory: true)
            .appendingPathComponent(pageID.uuidString, isDirectory: true)
    }

    func originalURL(_ documentID: UUID, _ pageID: UUID) -> URL {
        pageDirectory(documentID, pageID).appendingPathComponent("original.jpg")
    }

    func processedURL(_ documentID: UUID, _ pageID: UUID) -> URL {
        pageDirectory(documentID, pageID).appendingPathComponent("processed.jpg")
    }

    func thumbnailURL(_ documentID: UUID, _ pageID: UUID) -> URL {
        pageDirectory(documentID, pageID).appendingPathComponent("thumb.jpg")
    }

    func exportURL(fileName: String) -> URL {
        exportsDirectory.appendingPathComponent(PDFExporter.sanitizedFileName(fileName))
            .appendingPathExtension("pdf")
    }

    // MARK: - Ghi / đọc

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    func write(_ document: ScanDocument) throws {
        let dir = documentDirectory(document.id)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try Self.encoder.encode(document)
        try data.write(to: metadataURL(document.id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func readAll() -> [ScanDocument] {
        let fm = FileManager.default
        guard let dirs = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return [] }
        let decoder = JSONDecoder()
        return dirs.compactMap { dir in
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("document.json")) else { return nil }
            return try? decoder.decode(ScanDocument.self, from: data) // file hỏng → bỏ qua, không làm sập app
        }
    }

    /// Chuyển ảnh gốc từ thư mục tạm vào thư mục của trang.
    func installOriginal(from source: URL, documentID: UUID, pageID: UUID) throws {
        let fm = FileManager.default
        let dir = pageDirectory(documentID, pageID)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let dest = originalURL(documentID, pageID)
        if fm.fileExists(atPath: dest.path) { try fm.removeItem(at: dest) }
        do {
            try fm.moveItem(at: source, to: dest)
        } catch {
            try fm.copyItem(at: source, to: dest)
        }
    }

    func removeDocument(_ id: UUID) throws {
        let dir = documentDirectory(id)
        if FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.removeItem(at: dir)
        }
    }

    func removePage(_ documentID: UUID, _ pageID: UUID) {
        try? FileManager.default.removeItem(at: pageDirectory(documentID, pageID))
    }

    static func directorySize(_ url: URL) -> Int64 {
        let keys: [URLResourceKey] = [.totalFileAllocatedSizeKey, .fileSizeKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: keys) else { return 0 }
        var total: Int64 = 0
        for case let file as URL in e {
            guard let v = try? file.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { continue }
            total += Int64(v.totalFileAllocatedSize ?? v.fileSize ?? 0)
        }
        return total
    }

    /// Mặc định loại thư viện khỏi bản sao lưu iCloud/máy tính để dữ liệu không rời khỏi máy.
    func applyBackupPolicy(includeInBackup: Bool) {
        var url = root
        var values = URLResourceValues()
        values.isExcludedFromBackup = !includeInBackup
        try? url.setResourceValues(values)
    }
}

/// Render ảnh đã xử lý + thumbnail cho một trang (chạy nền).
enum PageRenderer {
    static let processedQuality: CGFloat = 0.9
    static let thumbnailMaxPixel: CGFloat = 480
    /// Trang đã xử lý có cạnh dài ≥ 2600 px (~280 dpi trên A4) kể cả khi chụp hơi xa.
    static let minimumLongSide: CGFloat = 2600

    @discardableResult
    static func render(page: ScanPage, documentID: UUID, files: DocumentFiles) throws -> CGSize {
        try autoreleasepool {
            let source = files.originalURL(documentID, page.id)
            guard let original = CIImage(contentsOf: source) else { throw ScanError.invalidImage }
            let p = ImageProcessor.shared
            let output = p.process(original, page: page, minimumLongSide: minimumLongSide)
            guard let data = p.jpegData(from: output, quality: processedQuality) else { throw ScanError.encodingFailed }
            let processedURL = files.processedURL(documentID, page.id)
            try data.write(to: processedURL, options: .atomic)

            // Thumbnail sinh từ file đã ghi – rẻ hơn chạy lại cả pipeline.
            if let thumb = ImageFiles.downsampledImage(at: processedURL, maxPixelSize: thumbnailMaxPixel),
               let thumbData = p.jpegData(from: CIImage(cgImage: thumb), quality: 0.8) {
                try thumbData.write(to: files.thumbnailURL(documentID, page.id), options: .atomic)
            }
            return output.extent.size
        }
    }
}
