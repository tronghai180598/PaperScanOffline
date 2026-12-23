import SwiftUI

/// Màn hình 4 – Chỉnh sửa ảnh: 5 bộ lọc màu (xem trước trực tiếp), thanh điều chỉnh, xoay, cắt.
struct PageEditorView: View {
    let documentID: UUID
    @EnvironmentObject private var store: DocumentStore
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm: EditorViewModel

    enum Tab: String, CaseIterable { case filters = "Bộ lọc", adjust = "Điều chỉnh" }
    @State private var tab: Tab = .filters
    @State private var showCrop = false
    @State private var isSaving = false
    @State private var confirmRestore = false

    init(documentID: UUID, page: ScanPage, originalURL: URL) {
        self.documentID = documentID
        _vm = StateObject(wrappedValue: EditorViewModel(page: page, originalURL: originalURL))
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                previewArea
                Picker("", selection: $tab) {
                    ForEach(Tab.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 10)

                Group {
                    switch tab {
                    case .filters: filterStrip
                    case .adjust: adjustmentList
                    }
                }
                .frame(height: 190)

                toolBar
            }
            .background(Color(.systemBackground))
            .navigationTitle("Chỉnh sửa")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Hủy") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") { save() }
                        .fontWeight(.semibold)
                        .disabled(isSaving)
                }
            }
            .fullScreenCover(isPresented: $showCrop) {
                CropView(imageURL: vm.originalURL, initialQuad: vm.page.quad,
                         onCancel: { showCrop = false },
                         onDone: { q in vm.setQuad(q); showCrop = false })
            }
            .confirmationDialog("Khôi phục ảnh gốc?", isPresented: $confirmRestore, titleVisibility: .visible) {
                Button("Khôi phục ảnh gốc", role: .destructive) { vm.restoreOriginal() }
            } message: {
                Text("Bỏ cắt, xoay, bộ lọc và mọi điều chỉnh của trang này. Ảnh gốc luôn được giữ nên bạn có thể chỉnh lại bất cứ lúc nào.")
            }
            .task { await vm.load() }
        }
    }

    // MARK: - Xem trước

    private var previewArea: some View {
        ZStack {
            Color(.secondarySystemBackground)
            if let img = vm.showOriginal ? vm.originalPreview : vm.preview {
                Image(uiImage: img)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .padding(16)
                    .shadow(color: .black.opacity(0.15), radius: 8, y: 4)
            } else {
                ProgressView()
            }
            if isSaving {
                Color.black.opacity(0.25)
                ProgressView("Đang lưu…").padding().background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            }
            VStack {
                Spacer()
                HStack {
                    Spacer()
                    Text(vm.showOriginal ? "Ảnh gốc" : "Giữ để so sánh")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                        .padding(12)
                }
            }
        }
        .frame(maxHeight: .infinity)
        .onLongPressGesture(minimumDuration: 0.15, maximumDistance: 50, perform: {}, onPressingChanged: { pressing in
            vm.showOriginal = pressing
        })
        .accessibilityHint("Nhấn giữ để xem ảnh gốc")
    }

    // MARK: - Bộ lọc

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(FilterMode.allCases) { mode in
                    Button { vm.setFilter(mode) } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                if let t = vm.filterThumbnails[mode] {
                                    Image(uiImage: t).resizable().aspectRatio(contentMode: .fill)
                                } else {
                                    Color(.tertiarySystemFill)
                                    Image(systemName: mode.symbol).foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 76, height: 100)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(vm.page.filter == mode ? Color.accentColor : Color.clear, lineWidth: 3)
                            )
                            Text(mode.title)
                                .font(.caption.weight(vm.page.filter == mode ? .semibold : .regular))
                                .foregroundStyle(vm.page.filter == mode ? Color.accentColor : Color.primary)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(mode.title)
                    .accessibilityHint(mode.subtitle)
                }
            }
            .padding(.horizontal)
        }
        .overlay(alignment: .bottom) {
            Text(vm.page.filter.subtitle)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
        }
    }

    // MARK: - Điều chỉnh

    private var adjustmentList: some View {
        ScrollView {
            VStack(spacing: 10) {
                ForEach(AdjustmentSpec.all) { spec in
                    HStack(spacing: 12) {
                        Image(systemName: spec.symbol).frame(width: 22).foregroundStyle(.secondary)
                        Text(spec.title).font(.subheadline).frame(width: 96, alignment: .leading)
                        Slider(value: Binding(
                            get: { vm.page.adjustments[keyPath: spec.keyPath] },
                            set: { vm.setAdjustment(spec.keyPath, $0) }
                        ), in: spec.range)
                    }
                }
                Button("Đặt lại điều chỉnh") { vm.resetAdjustments() }
                    .font(.subheadline)
                    .disabled(vm.page.adjustments.isNeutral)
                    .padding(.top, 4)
            }
            .padding(.horizontal)
        }
    }

    // MARK: - Công cụ

    private var toolBar: some View {
        HStack {
            toolButton("Xoay trái", "rotate.left") { vm.rotate(clockwise: false) }
            toolButton("Xoay phải", "rotate.right") { vm.rotate(clockwise: true) }
            toolButton("Cắt / 4 góc", "crop") { showCrop = true }
            toolButton("Ảnh gốc", "arrow.uturn.backward.circle") { confirmRestore = true }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func toolButton(_ title: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol).font(.system(size: 20))
                Text(title).font(.caption2)
            }
            .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.plain)
    }

    private func save() {
        guard vm.hasChanges else { dismiss(); return }
        isSaving = true
        let page = vm.page
        Task {
            do {
                try await store.updatePage(page, in: documentID)
                dismiss()
            } catch {
                store.lastError = error.localizedDescription
                isSaving = false
            }
        }
    }
}
