import CoreImage
import PDFKit
import XCTest
@testable import PaperScanOffline

final class DocumentStoreTests: XCTestCase {
    var root: URL!
    var exports: URL!

    override func setUpWithError() throws {
        root = makeTemporaryDirectory("lib-\(UUID().uuidString)")
        exports = makeTemporaryDirectory("exp-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try? FileManager.default.removeItem(at: exports)
    }

    @MainActor private func makeStore() -> DocumentStore { DocumentStore(root: root, exportsDirectory: exports) }

    private func capturedPage(shadow: Bool = false) throws -> CapturedPage {
        let data = TestImages.jpegData(TestImages.scene(quad: TestImages.standardQuad, shadow: shadow))
        return try CaptureProcessor.prepareSync(imageData: data, fallbackQuad: nil)
    }

    @MainActor
    func testCreateRenamePersistAndDelete() throws {
        let store = makeStore()
        let doc = try store.createDocument(name: "Hợp đồng")
        store.rename(doc.id, to: "  Hợp đồng thuê nhà  ")

        let reopened = makeStore() // giả lập đóng rồi mở lại app
        XCTAssertEqual(reopened.document(id: doc.id)?.name, "Hợp đồng thuê nhà")

        store.rename(doc.id, to: "   ") // tên rỗng bị bỏ qua
        XCTAssertEqual(store.document(id: doc.id)?.name, "Hợp đồng thuê nhà")

        store.delete(doc.id)
        XCTAssertNil(store.document(id: doc.id))
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.files.documentDirectory(doc.id).path))
        XCTAssertTrue(makeStore().documents.isEmpty)
    }

    @MainActor
    func testAddPagesWritesOriginalProcessedAndThumbnail() async throws {
        let store = makeStore()
        let id = try await store.addPages([try capturedPage(), try capturedPage(shadow: true)], to: nil, filter: .enhanced)
        let doc = try XCTUnwrap(store.document(id: id))
        XCTAssertEqual(doc.pageCount, 2)
        for page in doc.pages {
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.originalURL(page, in: id).path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.processedURL(page, in: id).path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: store.thumbnailURL(page, in: id).path))
            XCTAssertEqual(page.filter, .enhanced)
        }
        // Ảnh đã xử lý là trang đã nắn, có màu, đúng tỷ lệ A4
        let processed = try XCTUnwrap(CIImage(contentsOf: store.processedURL(doc.pages[0], in: id)))
        XCTAssertEqual(Double(processed.extent.width / processed.extent.height), 0.707, accuracy: 0.02)
        XCTAssertGreaterThan(Pixel.redness(Pixel.sample(processed, at: TestImages.stampCenter)), 0.4)
        XCTAssertGreaterThan(store.size(of: id), 0)
    }

    @MainActor
    func testEditingNeverTouchesOriginal() async throws {
        let store = makeStore()
        let id = try await store.addPages([try capturedPage()], to: nil, filter: .original)
        var page = try XCTUnwrap(store.document(id: id)?.pages.first)
        let originalBytes = try Data(contentsOf: store.originalURL(page, in: id))

        page.filter = .blackWhite
        page.adjustments.contrast = 1.4
        try await store.updatePage(page, in: id)
        await store.rotatePage(page.id, in: id, clockwise: true)

        let updated = try XCTUnwrap(store.document(id: id)?.pages.first)
        XCTAssertEqual(updated.filter, .blackWhite)
        XCTAssertEqual(updated.rotation, 90)
        XCTAssertEqual(updated.revision, 2)
        XCTAssertEqual(try Data(contentsOf: store.originalURL(page, in: id)), originalBytes, "Ảnh gốc phải giữ nguyên")

        let processed = try XCTUnwrap(CIImage(contentsOf: store.processedURL(updated, in: id)))
        XCTAssertGreaterThan(processed.extent.width, processed.extent.height, "Đã xoay ngang")

        // Khôi phục ảnh gốc
        var restored = updated
        restored.restoreOriginal()
        try await store.updatePage(restored, in: id)
        let back = try XCTUnwrap(CIImage(contentsOf: store.processedURL(restored, in: id)))
        XCTAssertEqual(back.extent.size, CGSize(width: 1200, height: 1600))
    }

    @MainActor
    func testReorderAndDeletePages() async throws {
        let store = makeStore()
        let id = try await store.addPages([try capturedPage(), try capturedPage(), try capturedPage()], to: nil)
        let ids = try XCTUnwrap(store.document(id: id)).pages.map(\.id)

        store.movePages(in: id, from: IndexSet(integer: 2), to: 0)
        XCTAssertEqual(store.document(id: id)?.pages.map(\.id), [ids[2], ids[0], ids[1]])

        store.deletePage(ids[0], in: id)
        XCTAssertEqual(store.document(id: id)?.pages.map(\.id), [ids[2], ids[1]])
        XCTAssertFalse(FileManager.default.fileExists(atPath: store.files.pageDirectory(id, ids[0]).path))

        XCTAssertEqual(makeStore().document(id: id)?.pages.map(\.id), [ids[2], ids[1]], "Thứ tự phải được lưu")
    }

    @MainActor
    func testPageLimitIsEnforced() async throws {
        let store = makeStore()
        var doc = try store.createDocument()
        doc.pages = (0..<ScanDocument.maxPages).map { _ in
            ScanPage(quad: .full, filter: .original, originalPixelSize: CGSize(width: 10, height: 10))
        }
        try store.save(doc)
        do {
            _ = try await store.addPages([try capturedPage()], to: doc.id)
            XCTFail("Phải từ chối trang thứ 101")
        } catch {
            XCTAssertEqual(error as? ScanError, .pageLimitReached)
        }
    }

    @MainActor
    func testErrorHandling() async throws {
        let store = makeStore()
        do { _ = try await store.addPages([], to: nil); XCTFail() } catch {
            XCTAssertEqual(error as? ScanError, .emptyDocument)
        }
        do { _ = try await store.addPages([try capturedPage()], to: UUID()); XCTFail() } catch {
            XCTAssertEqual(error as? ScanError, .documentNotFound)
        }
        let empty = try store.createDocument()
        do { _ = try await store.exportPDF(documentID: empty.id, fileName: "x", options: .init()); XCTFail() } catch {
            XCTAssertEqual(error as? ScanError, .emptyDocument)
        }
    }

    @MainActor
    func testCorruptMetadataIsSkipped() throws {
        let store = makeStore()
        _ = try store.createDocument(name: "Tốt")
        let bad = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: bad, withIntermediateDirectories: true)
        try Data("không phải json".utf8).write(to: bad.appendingPathComponent("document.json"))
        let reopened = makeStore()
        XCTAssertEqual(reopened.documents.map(\.name), ["Tốt"])
    }

    @MainActor
    func testExportPDFFromStore() async throws {
        let store = makeStore()
        let id = try await store.addPages([try capturedPage(), try capturedPage()], to: nil, filter: .enhanced)
        let url = try await store.exportPDF(documentID: id, fileName: "Hóa đơn: tháng 12/2026", options: .init())
        XCTAssertEqual(url.deletingLastPathComponent().path, exports.path)
        XCTAssertEqual(url.lastPathComponent, "Hóa đơn- tháng 12-2026.pdf")
        XCTAssertEqual(PDFDocument(url: url)?.pageCount, 2)
    }
}

final class PDFExporterTests: XCTestCase {
    var dir: URL!

    override func setUpWithError() throws { dir = makeTemporaryDirectory("pdf-\(UUID().uuidString)") }
    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: dir) }

    private func writePages(_ count: Int, landscape: Bool = false) throws -> [URL] {
        var img = TestImages.flatPaperCI
        if landscape { img = ImageProcessor.shared.rotated(img, degrees: 90) }
        let data = TestImages.jpegData(img, quality: 0.9)
        return try (0..<count).map { i in
            let url = dir.appendingPathComponent("page\(i).jpg")
            try data.write(to: url)
            return url
        }
    }

    private func render(_ page: PDFPage) throws -> CIImage {
        let bounds = page.bounds(for: .mediaBox)
        let thumb = page.thumbnail(of: CGSize(width: bounds.width * 1.5, height: bounds.height * 1.5), for: .mediaBox)
        return CIImage(cgImage: try XCTUnwrap(thumb.cgImage))
    }

    func testMultiPageColorPDF() throws {
        let out = dir.appendingPathComponent("color.pdf")
        try PDFExporter.export(imageURLs: try writePages(5), title: "Test", options: PDFExportOptions(pageSize: .a4), to: out)
        let pdf = try XCTUnwrap(PDFDocument(url: out))
        XCTAssertEqual(pdf.pageCount, 5)
        let page = try XCTUnwrap(pdf.page(at: 0))
        let box = page.bounds(for: .mediaBox)
        XCTAssertEqual(box.width, 595.28, accuracy: 0.5)
        XCTAssertEqual(box.height, 841.89, accuracy: 0.5)

        let image = try render(page)
        XCTAssertGreaterThan(Pixel.redness(Pixel.sample(image, at: TestImages.stampCenter)), 0.4, "PDF phải giữ dấu đỏ")
        XCTAssertGreaterThan(Pixel.blueness(Pixel.sample(image, at: TestImages.blueBar, radius: 1)), 0.25, "PDF phải giữ chữ ký xanh")
    }

    func testBlackWhitePDF() throws {
        let out = dir.appendingPathComponent("bw.pdf")
        try PDFExporter.export(imageURLs: try writePages(1), title: "BW",
                               options: PDFExportOptions(pageSize: .a4, colorMode: .blackWhite), to: out)
        let image = try render(try XCTUnwrap(PDFDocument(url: out)?.page(at: 0)))
        XCTAssertLessThan(Pixel.chroma(Pixel.sample(image, at: TestImages.stampCenter)), 0.05)
        XCTAssertGreaterThan(Pixel.luminance(Pixel.sample(image, at: TestImages.emptyPaper)), 0.9)
    }

    func testPageSizesAndOrientation() throws {
        let out = dir.appendingPathComponent("land.pdf")
        try PDFExporter.export(imageURLs: try writePages(1, landscape: true), title: "L",
                               options: PDFExportOptions(pageSize: .a5), to: out)
        let box = try XCTUnwrap(PDFDocument(url: out)?.page(at: 0)).bounds(for: .mediaBox)
        XCTAssertGreaterThan(box.width, box.height, "Ảnh ngang → trang ngang")
        XCTAssertEqual(box.width, 595.28, accuracy: 0.5)

        let original = PDFPageSize.original.pageSize(forImagePixelSize: CGSize(width: 800, height: 2400))
        XCTAssertEqual(original.height, 842, accuracy: 1)
        XCTAssertEqual(original.width / original.height, 1.0 / 3.0, accuracy: 0.01, "Hóa đơn dài giữ tỷ lệ")
        XCTAssertEqual(PDFPageSize.letter.pageSize(forImagePixelSize: CGSize(width: 1, height: 2)), CGSize(width: 612, height: 792))
    }

    func testQualityControlsFileSize() throws {
        let pages = try writePages(3)
        let high = dir.appendingPathComponent("high.pdf"), small = dir.appendingPathComponent("small.pdf")
        try PDFExporter.export(imageURLs: pages, title: "H", options: PDFExportOptions(quality: .high), to: high)
        try PDFExporter.export(imageURLs: pages, title: "S", options: PDFExportOptions(quality: .small), to: small)
        let hs = try XCTUnwrap(try high.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        let ss = try XCTUnwrap(try small.resourceValues(forKeys: [.fileSizeKey]).fileSize)
        XCTAssertLessThan(ss, hs, "Chất lượng thấp phải cho file nhỏ hơn")
    }

    func testErrorsAndFileNames() {
        XCTAssertThrowsError(try PDFExporter.export(imageURLs: [], title: "", options: .init(),
                                                    to: dir.appendingPathComponent("e.pdf"))) {
            XCTAssertEqual($0 as? ScanError, .emptyDocument)
        }
        let missing = dir.appendingPathComponent("missing.jpg")
        let out = dir.appendingPathComponent("m.pdf")
        XCTAssertThrowsError(try PDFExporter.export(imageURLs: [missing], title: "", options: .init(), to: out))
        XCTAssertFalse(FileManager.default.fileExists(atPath: out.path), "Không để lại PDF hỏng")

        XCTAssertEqual(PDFExporter.sanitizedFileName("  a/b:c  "), "a-b-c")
        XCTAssertEqual(PDFExporter.sanitizedFileName(""), "Scan")
        XCTAssertEqual(PDFExporter.sanitizedFileName("Báo cáo.pdf"), "Báo cáo")
    }
}
