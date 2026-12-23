import SwiftUI
import UniformTypeIdentifiers

/// Xuất PDF: khổ giấy, chế độ màu, chất lượng/dung lượng, đặt tên, xem trước, chia sẻ, lưu vào Tệp.
struct ExportView: View {
    let documentID: UUID
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss

    @AppStorage(SettingsKey.defaultPageSize) private var pageSize: PDFPageSize = .a4
    @AppStorage(SettingsKey.exportQuality) private var quality: ExportQuality = .high
    @State private var colorMode: PDFColorMode = .asScanned
    @State private var fileName = ""
    @State private var isWorking = false
    @State private var previewURL: URL?
    @State private var shared: SharedFile?
    @State private var fileDocument: PDFFileDocument?
    @State private var showFileExporter = false
    @State private var notice: String?

    private enum Action { case preview, share, saveToFiles, saveOnDevice }

    private var options: PDFExportOptions {
        PDFExportOptions(pageSize: pageSize, colorMode: colorMode, quality: quality)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Tên file") {
                    HStack {
                        TextField("Tên tài liệu", text: $fileName)
                            .textInputAutocapitalization(.sentences)
                        Text(".pdf").foregroundStyle(.secondary)
                    }
                }
                Section("Khổ giấy") {
                    Picker("Khổ giấy", selection: $pageSize) {
                        ForEach(PDFPageSize.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section {
                    Picker("Màu", selection: $colorMode) {
                        ForEach(PDFColorMode.allCases) { Text($0.title).tag($0) }
                    }
                } header: {
                    Text("Màu sắc")
                } footer: {
                    Text(colorMode == .asScanned
                         ? "Mỗi trang giữ đúng bộ lọc bạn đã chọn. Trang màu luôn được xuất màu."
                         : "Tất cả trang được chuyển sang trắng đen khi xuất. Ảnh trong thư viện không bị thay đổi.")
                }
                Section {
                    Picker("Chất lượng", selection: $quality) {
                        ForEach(ExportQuality.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } header: {
                    Text("Chất lượng ảnh")
                } footer: {
                    Text(quality.detail)
                }
                Section {
                    actionButton("Xem trước PDF", "doc.text.magnifyingglass", .preview)
                    actionButton("Chia sẻ…", "square.and.arrow.up", .share)
                    actionButton("Lưu vào Tệp…", "folder", .saveToFiles)
                    actionButton("Lưu trong iPhone (Tệp › PaperScan)", "iphone", .saveOnDevice)
                    Button {
                        Task { await saveToPhotos() }
                    } label: {
                        Label("Lưu ảnh các trang vào Thư viện Ảnh", systemImage: "photo.on.rectangle")
                    }
                    .disabled(isWorking)
                }
            }
            .navigationTitle("Xuất PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Đóng") { dismiss() } }
            }
            .navigationDestination(item: $previewURL) { url in PDFPreviewView(url: url) }
            .sheet(item: $shared) { file in
                ShareSheet(items: [file.url]).presentationDetents([.medium, .large])
            }
            .fileExporter(isPresented: $showFileExporter, document: fileDocument, contentType: .pdf,
                          defaultFilename: PDFExporter.sanitizedFileName(fileName)) { result in
                if case .failure(let error) = result { store.lastError = error.localizedDescription }
                else { notice = "Đã lưu PDF." }
            }
            .overlay { ProcessingOverlay(job: store.job) }
            .alert("Xong", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(notice ?? "")
            }
            .onAppear {
                if fileName.isEmpty { fileName = store.document(id: documentID)?.name ?? "Scan" }
            }
        }
    }

    private func actionButton(_ title: String, _ symbol: String, _ action: Action) -> some View {
        Button {
            Task { await run(action) }
        } label: {
            Label(title, systemImage: symbol)
        }
        .disabled(isWorking)
    }

    private func run(_ action: Action) async {
        isWorking = true
        defer { isWorking = false }
        do {
            let url = try await store.exportPDF(documentID: documentID, fileName: fileName, options: options)
            switch action {
            case .preview: previewURL = url
            case .share: shared = SharedFile(url: url)
            case .saveToFiles:
                fileDocument = try PDFFileDocument(url: url)
                showFileExporter = true
            case .saveOnDevice:
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                notice = "Đã lưu \"\(url.lastPathComponent)\" (\(Format.bytes(Int64(size)))) vào Tệp › Trên iPhone › PaperScan."
            }
        } catch {
            store.lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    private func saveToPhotos() async {
        isWorking = true
        defer { isWorking = false }
        do {
            try await store.saveImagesToPhotos(documentID: documentID)
            notice = "Đã lưu ảnh các trang vào Thư viện Ảnh."
        } catch {
            store.lastError = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }
}
