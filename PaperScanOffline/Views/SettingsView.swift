import SwiftUI

/// Màn hình 7 – Cài đặt.
struct SettingsView: View {
    @EnvironmentObject private var store: DocumentStore
    @AppStorage(SettingsKey.appearance) private var appearance: AppAppearance = .system
    @AppStorage(SettingsKey.defaultFilter) private var defaultFilter: FilterMode = .enhanced
    @AppStorage(SettingsKey.autoCapture) private var autoCapture = true
    @AppStorage(SettingsKey.defaultPageSize) private var pageSize: PDFPageSize = .a4
    @AppStorage(SettingsKey.exportQuality) private var quality: ExportQuality = .high
    @AppStorage(SettingsKey.includeInDeviceBackup) private var includeInBackup = false
    @State private var confirmDeleteAll = false

    var body: some View {
        Form {
            Section("Scan") {
                Toggle("Tự động chụp khi giấy ổn định", isOn: $autoCapture)
                Picker("Bộ lọc mặc định", selection: $defaultFilter) {
                    ForEach(FilterMode.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
            }

            Section("Xuất PDF") {
                Picker("Khổ giấy mặc định", selection: $pageSize) {
                    ForEach(PDFPageSize.allCases) { Text($0.title).tag($0) }
                }
                Picker("Chất lượng mặc định", selection: $quality) {
                    ForEach(ExportQuality.allCases) { Text($0.title).tag($0) }
                }
            }

            Section("Giao diện") {
                Picker("Chế độ", selection: $appearance) {
                    ForEach(AppAppearance.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
            }

            Section {
                LabeledContent("Số tài liệu", value: "\(store.documents.count)")
                LabeledContent("Dung lượng đang dùng", value: Format.bytes(store.totalSize))
                Toggle("Cho phép sao lưu của hệ thống", isOn: $includeInBackup)
                    .onChange(of: includeInBackup) { _, v in store.setIncludedInBackup(v) }
                Button("Xóa tất cả tài liệu", role: .destructive) { confirmDeleteAll = true }
                    .disabled(store.documents.isEmpty)
            } header: {
                Text("Lưu trữ")
            } footer: {
                Text("Mặc định tài liệu không nằm trong bản sao lưu iCloud/máy tính để dữ liệu không rời khỏi iPhone. Bật nếu bạn muốn chuyển tài liệu sang máy mới qua sao lưu.")
            }

            Section("Quyền riêng tư") {
                privacyRow("wifi.slash", "Hoạt động hoàn toàn offline", "Không có bất kỳ kết nối mạng nào.")
                privacyRow("server.rack", "Không máy chủ, không cloud", "Ảnh và PDF chỉ nằm trên iPhone này.")
                privacyRow("eye.slash", "Không tracking, không analytics", "Không thu thập dữ liệu sử dụng.")
                privacyRow("person.crop.circle.badge.xmark", "Không cần tài khoản", "Không đăng ký, không đăng nhập.")
                privacyRow("hand.raised", "Không quảng cáo, không thu phí", "Miễn phí hoàn toàn.")
            }

            Section("Thông tin") {
                LabeledContent("Phiên bản", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0")
                LabeledContent("Tối đa mỗi tài liệu", value: "\(ScanDocument.maxPages) trang")
            }
        }
        .navigationTitle("Cài đặt")
        .confirmationDialog("Xóa tất cả \(store.documents.count) tài liệu?", isPresented: $confirmDeleteAll,
                            titleVisibility: .visible) {
            Button("Xóa tất cả", role: .destructive) { store.deleteAll() }
        } message: {
            Text("Mọi ảnh gốc và trang đã scan sẽ bị xóa vĩnh viễn khỏi iPhone. PDF đã xuất trong app Tệp vẫn được giữ.")
        }
    }

    private func privacyRow(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(detail).font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
