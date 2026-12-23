import SwiftUI

/// Xem lại các trang vừa chụp trong phiên: xóa trang chụp nhầm, chỉnh lại 4 góc.
struct CapturedReviewView: View {
    @ObservedObject var vm: ScannerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var cropping: CapturedPage?

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 14)], spacing: 18) {
                    ForEach(Array(vm.pages.enumerated()), id: \.element.id) { index, page in
                        VStack(spacing: 6) {
                            Group {
                                if let thumb = page.thumbnail {
                                    Image(decorative: thumb, scale: 1).resizable().aspectRatio(contentMode: .fit)
                                } else {
                                    Color(.secondarySystemFill)
                                }
                            }
                            .frame(height: 140)
                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .shadow(color: .black.opacity(0.15), radius: 4, y: 2)
                            Text("Trang \(index + 1)").font(.caption).foregroundStyle(.secondary)
                        }
                        .onTapGesture { cropping = page }
                        .contextMenu {
                            Button { cropping = page } label: { Label("Chỉnh 4 góc", systemImage: "crop") }
                            Button(role: .destructive) { vm.remove(page.id) } label: {
                                Label("Xóa trang", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding()
            }
            .navigationTitle("Đã chụp \(vm.pages.count) trang")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Xong") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Text("Chạm vào trang để chỉnh 4 góc · nhấn giữ để xóa")
                    .font(.footnote).foregroundStyle(.secondary).padding(.bottom, 8)
            }
            .fullScreenCover(item: $cropping) { page in
                CropView(imageURL: page.imageURL, initialQuad: page.quad,
                         onCancel: { cropping = nil },
                         onDone: { quad in
                             vm.updateQuad(quad, for: page.id)
                             cropping = nil
                         })
            }
            .onChange(of: vm.pages.count) { _, count in if count == 0 { dismiss() } }
        }
    }
}
