import PhotosUI
import SwiftUI

/// Màn hình 1 – Trang chủ: nút scan lớn (dễ bấm bằng ngón cái), nhập ảnh, tài liệu gần đây.
struct HomeView: View {
    @EnvironmentObject private var store: DocumentStore
    @Binding var path: [Route]

    @State private var showScanner = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var isImporting = false

    private var recent: [ScanDocument] { Array(store.documents.prefix(6)) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                if store.documents.isEmpty {
                    emptyState
                } else {
                    recentSection
                }
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 120)
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("PaperScan")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                NavigationLink(value: Route.settings) {
                    Image(systemName: "gearshape")
                }
                .accessibilityLabel("Cài đặt")
            }
        }
        .safeAreaInset(edge: .bottom) { bottomBar }
        .fullScreenCover(isPresented: $showScanner) {
            ScannerView { pages in addPages(pages) }
        }
        .onChange(of: photoItems) { _, items in importPhotos(items) }
        .overlay { ProcessingOverlay(job: store.job) }
        .overlay { if isImporting && store.job == nil { ProgressView().controlSize(.large) } }
        .animation(.default, value: store.job)
    }

    // MARK: - Thành phần

    private var header: some View {
        HStack(spacing: 10) {
            Label("Offline", systemImage: "wifi.slash")
            Label("Không quảng cáo", systemImage: "hand.raised.fill")
            Label("Riêng tư", systemImage: "lock.fill")
        }
        .font(.caption.weight(.medium))
        .labelStyle(CompactLabelStyle())
        .foregroundStyle(.secondary)
        .padding(.top, 4)
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.viewfinder")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(.tint)
            Text("Chưa có tài liệu nào")
                .font(.title3.weight(.semibold))
            Text("Nhấn **Scan** để chụp tài liệu. Ứng dụng tự nhận diện 4 góc giấy, nắn thẳng và làm rõ – tất cả ngay trên iPhone, không cần Internet.")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
    }

    private var recentSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Gần đây").font(.title3.weight(.semibold))
                Spacer()
                NavigationLink(value: Route.library) {
                    Text("Tất cả (\(store.documents.count))").font(.subheadline.weight(.medium))
                }
            }
            VStack(spacing: 0) {
                ForEach(recent) { doc in
                    NavigationLink(value: Route.document(doc.id)) {
                        DocumentRow(document: doc)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.plain)
                    if doc.id != recent.last?.id {
                        Divider().padding(.leading, 86)
                    }
                }
            }
            .background(Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            PhotosPicker(selection: $photoItems, maxSelectionCount: 30, matching: .images) {
                Label("Nhập ảnh", systemImage: "photo.on.rectangle")
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color(.secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .frame(maxWidth: 140)

            Button { showScanner = true } label: {
                Label("Scan", systemImage: "camera.viewfinder")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .shadow(color: Color.accentColor.opacity(0.35), radius: 12, y: 6)
            }
            .accessibilityHint("Mở camera để scan tài liệu mới")
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(.bar)
    }

    // MARK: - Hành động

    private func addPages(_ pages: [CapturedPage]) {
        guard !pages.isEmpty else { return }
        Task {
            do {
                let id = try await store.addPages(pages, to: nil)
                path.append(.document(id))
            } catch {
                store.lastError = error.localizedDescription
            }
        }
    }

    private func importPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        photoItems = []
        isImporting = true
        Task {
            defer { isImporting = false }
            var captured: [CapturedPage] = []
            for item in items {
                guard let data = try? await item.loadTransferable(type: Data.self),
                      let page = try? await CaptureProcessor.prepare(imageData: data, fallbackQuad: nil)
                else { continue }
                captured.append(page)
            }
            addPages(captured)
        }
    }
}

struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color(.secondarySystemGroupedBackground), in: Capsule())
    }
}

/// Dòng tài liệu: thumbnail trang đầu, tên, ngày, số trang, dung lượng.
struct DocumentRow: View {
    @EnvironmentObject private var store: DocumentStore
    let document: ScanDocument

    var body: some View {
        HStack(spacing: 14) {
            Group {
                if let first = document.pages.first {
                    LocalImage(url: store.thumbnailURL(first, in: document.id), revision: first.revision,
                               maxPixel: 200, contentMode: .fill)
                } else {
                    Image(systemName: "doc").font(.title2).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Color(.tertiarySystemFill))
                }
            }
            .frame(width: 56, height: 72)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color(.separator), lineWidth: 0.5))

            VStack(alignment: .leading, spacing: 4) {
                Text(document.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                Text(Format.date(document.modifiedAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text("\(document.pageCount) trang · \(Format.bytes(store.size(of: document.id)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}
