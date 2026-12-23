import PhotosUI
import SwiftUI

/// Màn hình 5 – Xem trước tài liệu: lưới trang, sắp xếp, xoay, xóa, thêm trang, xuất PDF.
struct DocumentDetailView: View {
    let documentID: UUID
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss

    @State private var showScanner = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var isReordering = false
    @State private var editing: ScanPage?
    @State private var viewer: ViewerSelection?
    @State private var showExport = false
    @State private var showRename = false
    @State private var newName = ""
    @State private var confirmDelete = false
    @State private var pageToDelete: ScanPage?

    struct ViewerSelection: Identifiable { let id: Int }

    private var document: ScanDocument? { store.document(id: documentID) }

    var body: some View {
        Group {
            if let doc = document {
                if isReordering { reorderList(doc) } else { grid(doc) }
            } else {
                ContentUnavailableView("Không tìm thấy tài liệu", systemImage: "doc.questionmark")
            }
        }
        .navigationTitle(document?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { toolbarContent }
        .safeAreaInset(edge: .bottom) { if document != nil && !isReordering { bottomBar } }
        .overlay { ProcessingOverlay(job: store.job) }
        .animation(.default, value: store.job)
        .fullScreenCover(isPresented: $showScanner) {
            ScannerView(existingPageCount: document?.pageCount ?? 0) { pages in add(pages) }
        }
        .fullScreenCover(item: $editing) { page in
            PageEditorView(documentID: documentID, page: page,
                           originalURL: store.originalURL(page, in: documentID))
                .environmentObject(store)
        }
        .fullScreenCover(item: $viewer) { sel in
            PageViewerView(documentID: documentID, startIndex: sel.id)
                .environmentObject(store)
        }
        .sheet(isPresented: $showExport) {
            ExportView(documentID: documentID).environmentObject(store)
        }
        .onChange(of: photoItems) { _, items in importPhotos(items) }
        .alert("Đổi tên tài liệu", isPresented: $showRename) {
            TextField("Tên", text: $newName)
            Button("Hủy", role: .cancel) {}
            Button("Lưu") { store.rename(documentID, to: newName) }
        }
        .confirmationDialog("Xóa toàn bộ tài liệu?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Xóa vĩnh viễn", role: .destructive) {
                store.delete(documentID)
                dismiss()
            }
        } message: {
            Text("Mọi trang và ảnh gốc sẽ bị xóa khỏi iPhone. Không thể hoàn tác.")
        }
        .confirmationDialog("Xóa trang này?", isPresented: Binding(get: { pageToDelete != nil },
                                                                   set: { if !$0 { pageToDelete = nil } }),
                            titleVisibility: .visible) {
            Button("Xóa trang", role: .destructive) {
                if let p = pageToDelete { store.deletePage(p.id, in: documentID) }
            }
        }
    }

    // MARK: - Lưới trang

    private func grid(_ doc: ScanDocument) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 6) {
                    Text("\(doc.pageCount) trang")
                    Text("·")
                    Text(Format.bytes(store.size(of: doc.id)))
                    Text("·")
                    Text(Format.date(doc.createdAt))
                }
                .font(.footnote)
                .foregroundStyle(.secondary)

                if doc.pages.isEmpty {
                    ContentUnavailableView("Chưa có trang", systemImage: "doc",
                                           description: Text("Nhấn \"Thêm trang\" để scan."))
                        .padding(.top, 40)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 20) {
                    ForEach(Array(doc.pages.enumerated()), id: \.element.id) { index, page in
                        PageCell(documentID: doc.id, page: page, index: index,
                                 isRendering: store.renderingPageIDs.contains(page.id))
                            .onTapGesture { viewer = ViewerSelection(id: index) }
                            .contextMenu { pageMenu(page) }
                    }
                }
            }
            .padding()
        }
        .background(Color(.systemGroupedBackground))
    }

    @ViewBuilder
    private func pageMenu(_ page: ScanPage) -> some View {
        Button { editing = page } label: { Label("Chỉnh sửa", systemImage: "slider.horizontal.3") }
        Button { Task { await store.rotatePage(page.id, in: documentID, clockwise: true) } } label: {
            Label("Xoay phải", systemImage: "rotate.right")
        }
        Button { Task { await store.rotatePage(page.id, in: documentID, clockwise: false) } } label: {
            Label("Xoay trái", systemImage: "rotate.left")
        }
        Divider()
        Button(role: .destructive) { pageToDelete = page } label: { Label("Xóa trang", systemImage: "trash") }
    }

    private func reorderList(_ doc: ScanDocument) -> some View {
        List {
            Section {
                ForEach(Array(doc.pages.enumerated()), id: \.element.id) { index, page in
                    HStack(spacing: 14) {
                        LocalImage(url: store.thumbnailURL(page, in: doc.id), revision: page.revision,
                                   maxPixel: 160, contentMode: .fit)
                            .frame(width: 44, height: 58)
                        Text("Trang \(index + 1)")
                    }
                }
                .onMove { store.movePages(in: doc.id, from: $0, to: $1) }
                .onDelete { offsets in
                    for i in offsets { store.deletePage(doc.pages[i].id, in: doc.id) }
                }
            } footer: {
                Text("Kéo ☰ để đổi thứ tự, vuốt sang trái để xóa.")
            }
        }
        .environment(\.editMode, .constant(.active))
    }

    // MARK: - Thanh công cụ

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: .primaryAction) {
            if isReordering {
                Button("Xong") { isReordering = false }.fontWeight(.semibold)
            } else {
                Menu {
                    Button { newName = document?.name ?? ""; showRename = true } label: {
                        Label("Đổi tên", systemImage: "pencil")
                    }
                    Button { isReordering = true } label: {
                        Label("Sắp xếp / xóa trang", systemImage: "arrow.up.arrow.down")
                    }
                    .disabled((document?.pageCount ?? 0) < 1)
                    Divider()
                    Button(role: .destructive) { confirmDelete = true } label: {
                        Label("Xóa tài liệu", systemImage: "trash")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
    }

    private var bottomBar: some View {
        let full = (document?.pageCount ?? 0) >= ScanDocument.maxPages
        return HStack(spacing: 10) {
            Button { showScanner = true } label: {
                Label("Thêm trang", systemImage: "camera.viewfinder").frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.bordered)
            .disabled(full)

            PhotosPicker(selection: $photoItems, maxSelectionCount: 30, matching: .images) {
                Image(systemName: "photo.on.rectangle").frame(width: 50, height: 50)
            }
            .buttonStyle(.bordered)
            .disabled(full)
            .accessibilityLabel("Nhập ảnh từ Thư viện")

            Button { showExport = true } label: {
                Label("Xuất PDF", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity, minHeight: 50)
            }
            .buttonStyle(.borderedProminent)
            .disabled((document?.pageCount ?? 0) == 0)
        }
        .font(.headline)
        .padding(.horizontal)
        .padding(.top, 10)
        .padding(.bottom, 6)
        .background(.bar)
    }

    // MARK: - Hành động

    private func add(_ pages: [CapturedPage]) {
        guard !pages.isEmpty else { return }
        Task {
            do { try await store.addPages(pages, to: documentID) } catch { store.lastError = error.localizedDescription }
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        photoItems = []
        Task {
            var captured: [CapturedPage] = []
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let page = try? await CaptureProcessor.prepare(imageData: data, fallbackQuad: nil)
                else { continue }
                captured.append(page)
            }
            add(captured)
        }
    }
}

private struct PageCell: View {
    @EnvironmentObject private var store: DocumentStore
    let documentID: UUID
    let page: ScanPage
    let index: Int
    let isRendering: Bool

    var body: some View {
        VStack(spacing: 8) {
            LocalImage(url: store.thumbnailURL(page, in: documentID), revision: page.revision,
                       maxPixel: 480, contentMode: .fit)
                .frame(height: 200)
                .frame(maxWidth: .infinity)
                .overlay { if isRendering { ProgressView().padding(8).background(.regularMaterial, in: Circle()) } }
                .shadow(color: .black.opacity(0.12), radius: 6, y: 3)
            HStack(spacing: 4) {
                Text("\(index + 1)").font(.caption.weight(.semibold)).monospacedDigit()
                Image(systemName: page.filter.symbol).font(.caption2)
                Text(page.filter.title).font(.caption2)
            }
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Trang \(index + 1), \(page.filter.title)")
    }
}
