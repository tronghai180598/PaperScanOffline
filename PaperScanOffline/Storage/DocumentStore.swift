import Photos
import SwiftUI

/// Nguồn dữ liệu duy nhất của thư viện tài liệu. Mọi thứ nằm trên máy.
@MainActor
final class DocumentStore: ObservableObject {
    struct Job: Equatable {
        var title: String
        var completed: Int
        var total: Int
        var fraction: Double { total > 0 ? Double(completed) / Double(total) : 0 }
    }

    @Published private(set) var documents: [ScanDocument] = []
    @Published private(set) var renderingPageIDs: Set<UUID> = []
    @Published var job: Job?
    @Published var lastError: String?

    let files: DocumentFiles
    private var sizeCache: [UUID: Int64] = [:]

    init(root: URL? = nil, exportsDirectory: URL? = nil) {
        files = DocumentFiles(root: root ?? DocumentFiles.defaultRoot,
                              exportsDirectory: exportsDirectory ?? DocumentFiles.defaultExportsDirectory)
        try? FileManager.default.createDirectory(at: files.root, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: files.exportsDirectory, withIntermediateDirectories: true)
        files.applyBackupPolicy(includeInBackup: AppSettings.includeInDeviceBackup)
        reload()
    }

    func reload() {
        documents = files.readAll().sorted { $0.modifiedAt > $1.modifiedAt }
        sizeCache.removeAll()
    }

    func document(id: UUID) -> ScanDocument? {
        documents.first { $0.id == id }
    }

    // MARK: - Đường dẫn

    func originalURL(_ page: ScanPage, in documentID: UUID) -> URL { files.originalURL(documentID, page.id) }
    func processedURL(_ page: ScanPage, in documentID: UUID) -> URL { files.processedURL(documentID, page.id) }
    func thumbnailURL(_ page: ScanPage, in documentID: UUID) -> URL { files.thumbnailURL(documentID, page.id) }

    // MARK: - Tạo / thêm trang

    @discardableResult
    func createDocument(name: String? = nil) throws -> ScanDocument {
        let doc = ScanDocument(name: name ?? ScanDocument.defaultName())
        try save(doc)
        return doc
    }

    /// Thêm các trang vừa chụp vào tài liệu (tạo mới nếu `documentID == nil`).
    /// Mỗi trang được xử lý ở nền và lưu ngay, nên nếu app bị đóng giữa chừng cũng không mất trang đã xong.
    @discardableResult
    func addPages(_ captured: [CapturedPage], to documentID: UUID?,
                  filter: FilterMode = AppSettings.defaultFilter) async throws -> UUID {
        guard !captured.isEmpty else { throw ScanError.emptyDocument }
        var doc: ScanDocument
        if let documentID {
            guard let existing = document(id: documentID) else { throw ScanError.documentNotFound }
            doc = existing
        } else {
            doc = try createDocument()
        }
        let remaining = ScanDocument.maxPages - doc.pages.count
        guard remaining > 0 else { throw ScanError.pageLimitReached }
        let accepted = Array(captured.prefix(remaining))

        job = Job(title: "Đang xử lý trang", completed: 0, total: accepted.count)
        defer { job = nil }

        let files = self.files
        let docID = doc.id
        for (i, cap) in accepted.enumerated() {
            let page = ScanPage(quad: cap.quad, filter: filter, originalPixelSize: cap.pixelSize)
            let source = cap.imageURL
            try await Task.detached(priority: .userInitiated) {
                try files.installOriginal(from: source, documentID: docID, pageID: page.id)
                try PageRenderer.render(page: page, documentID: docID, files: files)
            }.value
            // Đọc lại bản mới nhất phòng trường hợp tài liệu thay đổi trong lúc chờ.
            doc = document(id: docID) ?? doc
            doc.pages.append(page)
            doc.modifiedAt = Date()
            try save(doc)
            job?.completed = i + 1
        }
        if captured.count > accepted.count {
            lastError = ScanError.pageLimitReached.errorDescription
        }
        return docID
    }

    // MARK: - Sửa trang

    /// Lưu thay đổi (góc, bộ lọc, điều chỉnh, xoay) và render lại ở nền từ **ảnh gốc**.
    func updatePage(_ page: ScanPage, in documentID: UUID) async throws {
        guard document(id: documentID)?.pages.contains(where: { $0.id == page.id }) == true else {
            throw ScanError.documentNotFound
        }
        var updated = page
        updated.revision += 1
        let rendered = updated
        let files = self.files
        renderingPageIDs.insert(page.id)
        defer { renderingPageIDs.remove(page.id) }
        try await Task.detached(priority: .userInitiated) {
            try PageRenderer.render(page: rendered, documentID: documentID, files: files)
        }.value
        guard var latest = document(id: documentID),
              let index = latest.pages.firstIndex(where: { $0.id == page.id }) else { return }
        latest.pages[index] = rendered
        latest.modifiedAt = Date()
        try save(latest)
    }

    func rotatePage(_ pageID: UUID, in documentID: UUID, clockwise: Bool) async {
        guard var page = document(id: documentID)?.pages.first(where: { $0.id == pageID }) else { return }
        page.rotation = ((page.rotation + (clockwise ? 90 : -90)) % 360 + 360) % 360
        do { try await updatePage(page, in: documentID) } catch { report(error) }
    }

    func deletePage(_ pageID: UUID, in documentID: UUID) {
        guard var doc = document(id: documentID) else { return }
        doc.pages.removeAll { $0.id == pageID }
        doc.modifiedAt = Date()
        do {
            try save(doc)
            files.removePage(documentID, pageID)
        } catch { report(error) }
    }

    func movePages(in documentID: UUID, from source: IndexSet, to destination: Int) {
        guard var doc = document(id: documentID) else { return }
        doc.pages.move(fromOffsets: source, toOffset: destination)
        doc.modifiedAt = Date()
        do { try save(doc) } catch { report(error) }
    }

    // MARK: - Tài liệu

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, var doc = document(id: id) else { return }
        doc.name = String(trimmed.prefix(120))
        doc.modifiedAt = Date()
        do { try save(doc) } catch { report(error) }
    }

    func delete(_ id: UUID) {
        do {
            try files.removeDocument(id)
            documents.removeAll { $0.id == id }
            sizeCache[id] = nil
        } catch { report(error) }
    }

    func deleteAll() {
        for doc in documents { try? files.removeDocument(doc.id) }
        documents.removeAll()
        sizeCache.removeAll()
    }

    func size(of id: UUID) -> Int64 {
        if let cached = sizeCache[id] { return cached }
        let size = DocumentFiles.directorySize(files.documentDirectory(id))
        sizeCache[id] = size
        return size
    }

    var totalSize: Int64 { documents.reduce(0) { $0 + size(of: $1.id) } }

    func setIncludedInBackup(_ include: Bool) {
        files.applyBackupPolicy(includeInBackup: include)
    }

    // MARK: - Xuất

    func exportPDF(documentID: UUID, fileName: String, options: PDFExportOptions) async throws -> URL {
        guard let doc = document(id: documentID) else { throw ScanError.documentNotFound }
        guard !doc.pages.isEmpty else { throw ScanError.emptyDocument }
        let urls = doc.pages.map { files.processedURL(doc.id, $0.id) }
        let destination = files.exportURL(fileName: fileName.isEmpty ? doc.name : fileName)
        let title = doc.name
        job = Job(title: "Đang tạo PDF", completed: 0, total: urls.count)
        defer { job = nil }
        try await Task.detached(priority: .userInitiated) { [weak self] in
            try PDFExporter.export(imageURLs: urls, title: title, options: options, to: destination) { done in
                Task { @MainActor in self?.job?.completed = done }
            }
        }.value
        return destination
    }

    func saveImagesToPhotos(documentID: UUID) async throws {
        guard let doc = document(id: documentID), !doc.pages.isEmpty else { throw ScanError.emptyDocument }
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else { throw ScanError.photoLibraryDenied }
        let urls = doc.pages.map { files.processedURL(doc.id, $0.id) }
        try await PHPhotoLibrary.shared().performChanges {
            for url in urls {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, fileURL: url, options: nil)
            }
        }
    }

    // MARK: - Nội bộ

    func save(_ doc: ScanDocument) throws {
        try files.write(doc)
        if let i = documents.firstIndex(where: { $0.id == doc.id }) {
            documents[i] = doc
        } else {
            documents.insert(doc, at: 0)
        }
        documents.sort { $0.modifiedAt > $1.modifiedAt }
        sizeCache[doc.id] = nil
    }

    private func report(_ error: Error) {
        lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}
