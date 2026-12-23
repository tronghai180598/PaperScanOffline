import SwiftUI

/// Xem từng trang toàn màn hình (vuốt ngang, chụm/nhấn đúp để phóng to).
struct PageViewerView: View {
    let documentID: UUID
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss
    @State private var index: Int
    @State private var editing: ScanPage?
    @State private var confirmDelete = false

    init(documentID: UUID, startIndex: Int) {
        self.documentID = documentID
        _index = State(initialValue: startIndex)
    }

    private var pages: [ScanPage] { store.document(id: documentID)?.pages ?? [] }
    private var current: ScanPage? { pages.indices.contains(index) ? pages[index] : nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(pages.enumerated()), id: \.element.id) { i, page in
                    ZoomablePage(url: store.processedURL(page, in: documentID), revision: page.revision)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()

            VStack {
                HStack {
                    CircleIconButton(symbol: "xmark") { dismiss() }
                    Spacer()
                    Text("Trang \(min(index + 1, pages.count))/\(pages.count)")
                        .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.4), in: Capsule())
                    Spacer()
                    Color.clear.frame(width: 44, height: 44)
                }
                .padding(.horizontal)
                Spacer()
                HStack {
                    tool("Chỉnh sửa", "slider.horizontal.3") { editing = current }
                    tool("Xoay trái", "rotate.left") { rotate(false) }
                    tool("Xoay phải", "rotate.right") { rotate(true) }
                    tool("Xóa", "trash") { confirmDelete = true }
                }
                .padding(.vertical, 10)
                .background(.black.opacity(0.5))
            }
            if let current, store.renderingPageIDs.contains(current.id) {
                ProgressView().tint(.white).controlSize(.large)
            }
        }
        .preferredColorScheme(.dark)
        .statusBarHidden()
        .fullScreenCover(item: $editing) { page in
            PageEditorView(documentID: documentID, page: page, originalURL: store.originalURL(page, in: documentID))
                .environmentObject(store)
        }
        .confirmationDialog("Xóa trang này?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Xóa trang", role: .destructive) { deleteCurrent() }
        }
        .onChange(of: pages.count) { _, count in
            if count == 0 { dismiss() } else if index >= count { index = count - 1 }
        }
    }

    private func tool(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(title).font(.caption2)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .disabled(current == nil)
    }

    private func rotate(_ clockwise: Bool) {
        guard let id = current?.id else { return }
        Task { await store.rotatePage(id, in: documentID, clockwise: clockwise) }
    }

    private func deleteCurrent() {
        guard let id = current?.id else { return }
        store.deletePage(id, in: documentID)
    }
}

private struct ZoomablePage: View {
    let url: URL
    let revision: Int
    @State private var image: UIImage?

    var body: some View {
        ZoomableImageView(image: image)
            .task(id: revision) {
                image = await ImageCache.shared.image(url: url, revision: revision, maxPixel: 2600)
            }
    }
}
