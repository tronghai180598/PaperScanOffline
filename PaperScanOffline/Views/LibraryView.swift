import SwiftUI

enum LibrarySort: String, CaseIterable, Identifiable {
    case newest, oldest, name, size
    var id: String { rawValue }
    var title: String {
        switch self {
        case .newest: return "Mới nhất"
        case .oldest: return "Cũ nhất"
        case .name: return "Tên (A–Z)"
        case .size: return "Dung lượng"
        }
    }
}

/// Màn hình 6 – Quản lý tài liệu: tìm kiếm, sắp xếp, đổi tên, xóa, chia sẻ.
struct LibraryView: View {
    @EnvironmentObject private var store: DocumentStore
    @State private var query = ""
    @State private var sort: LibrarySort = .newest
    @State private var renaming: ScanDocument?
    @State private var newName = ""
    @State private var deleting: ScanDocument?
    @State private var shared: SharedFile?

    private var results: [ScanDocument] {
        let q = query.trimmingCharacters(in: .whitespaces)
        let filtered = q.isEmpty ? store.documents : store.documents.filter {
            $0.name.localizedStandardContains(q)
        }
        switch sort {
        case .newest: return filtered.sorted { $0.modifiedAt > $1.modifiedAt }
        case .oldest: return filtered.sorted { $0.modifiedAt < $1.modifiedAt }
        case .name: return filtered.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size: return filtered.sorted { store.size(of: $0.id) > store.size(of: $1.id) }
        }
    }

    var body: some View {
        List {
            ForEach(results) { doc in
                NavigationLink(value: Route.document(doc.id)) {
                    DocumentRow(document: doc)
                }
                .swipeActions(edge: .trailing) {
                    Button(role: .destructive) { deleting = doc } label: { Label("Xóa", systemImage: "trash") }
                    Button { startRename(doc) } label: { Label("Đổi tên", systemImage: "pencil") }
                        .tint(.orange)
                }
                .contextMenu {
                    Button { startRename(doc) } label: { Label("Đổi tên", systemImage: "pencil") }
                    Button { share(doc) } label: { Label("Chia sẻ PDF", systemImage: "square.and.arrow.up") }
                    Divider()
                    Button(role: .destructive) { deleting = doc } label: { Label("Xóa", systemImage: "trash") }
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("Tài liệu")
        .searchable(text: $query, prompt: "Tìm theo tên")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Picker("Sắp xếp", selection: $sort) {
                        ForEach(LibrarySort.allCases) { Text($0.title).tag($0) }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down.circle")
                }
                .accessibilityLabel("Sắp xếp")
            }
        }
        .overlay {
            if store.documents.isEmpty {
                ContentUnavailableView("Chưa có tài liệu", systemImage: "doc.viewfinder",
                                       description: Text("Tài liệu bạn scan sẽ xuất hiện ở đây."))
            } else if results.isEmpty {
                ContentUnavailableView.search(text: query)
            }
        }
        .overlay { ProcessingOverlay(job: store.job) }
        .alert("Đổi tên tài liệu", isPresented: Binding(get: { renaming != nil },
                                                       set: { if !$0 { renaming = nil } })) {
            TextField("Tên", text: $newName)
            Button("Hủy", role: .cancel) {}
            Button("Lưu") { if let d = renaming { store.rename(d.id, to: newName) } }
        }
        .confirmationDialog("Xóa tài liệu này?", isPresented: Binding(get: { deleting != nil },
                                                                      set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible) {
            Button("Xóa vĩnh viễn", role: .destructive) { if let d = deleting { store.delete(d.id) } }
        } message: {
            Text("Ảnh gốc và mọi trang của \"\(deleting?.name ?? "")\" sẽ bị xóa khỏi iPhone. Không thể hoàn tác.")
        }
        .sheet(item: $shared) { file in
            ShareSheet(items: [file.url]).presentationDetents([.medium, .large])
        }
    }

    private func startRename(_ doc: ScanDocument) {
        newName = doc.name
        renaming = doc
    }

    private func share(_ doc: ScanDocument) {
        Task {
            do {
                var options = PDFExportOptions()
                options.pageSize = PDFPageSize(rawValue: UserDefaults.standard.string(forKey: SettingsKey.defaultPageSize) ?? "") ?? .a4
                options.quality = ExportQuality(rawValue: UserDefaults.standard.string(forKey: SettingsKey.exportQuality) ?? "") ?? .high
                let url = try await store.exportPDF(documentID: doc.id, fileName: doc.name, options: options)
                shared = SharedFile(url: url)
            } catch {
                store.lastError = error.localizedDescription
            }
        }
    }
}
