import CoreGraphics
import Foundation

// MARK: - Bộ lọc màu

enum FilterMode: String, Codable, CaseIterable, Identifiable {
    case original
    case enhanced
    case grayscale
    case blackWhite
    case vivid

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "Màu gốc"
        case .enhanced: return "Màu nâng cao"
        case .grayscale: return "Ảnh xám"
        case .blackWhite: return "Trắng đen"
        case .vivid: return "Sống động"
        }
    }

    var subtitle: String {
        switch self {
        case .original: return "Giữ nguyên màu giấy, dấu, chữ ký, ảnh"
        case .enhanced: return "Nền sáng, chữ rõ, giảm bóng – vẫn giữ màu"
        case .grayscale: return "Thang xám, giữ các mức sáng tối"
        case .blackWhite: return "Nền trắng, chữ đen sắc nét"
        case .vivid: return "Màu tươi hơn nhưng tự nhiên"
        }
    }

    var symbol: String {
        switch self {
        case .original: return "photo"
        case .enhanced: return "wand.and.stars"
        case .grayscale: return "circle.lefthalf.filled"
        case .blackWhite: return "doc.plaintext"
        case .vivid: return "paintpalette"
        }
    }

    /// Chế độ có giữ thông tin màu hay không.
    var preservesColor: Bool {
        switch self {
        case .original, .enhanced, .vivid: return true
        case .grayscale, .blackWhite: return false
        }
    }
}

// MARK: - Điều chỉnh ảnh

struct ImageAdjustments: Codable, Equatable {
    /// -0.5...0.5
    var brightness: Double = 0
    /// 0.5...1.8
    var contrast: Double = 1
    /// -2...2 EV
    var exposure: Double = 0
    /// 0...2
    var saturation: Double = 1
    /// 0...1
    var sharpness: Double = 0
    /// 0...1 – trộn với ảnh đã cân bằng chiếu sáng
    var shadowReduction: Double = 0
    /// 0...1 – nâng vùng tối
    var shadows: Double = 0
    /// 0...1 – 1 = giữ nguyên, nhỏ hơn = kéo lại vùng sáng
    var highlights: Double = 1

    static let neutral = ImageAdjustments()
    var isNeutral: Bool { self == .neutral }
}

// MARK: - Trang & tài liệu

struct ScanPage: Codable, Identifiable, Equatable {
    let id: UUID
    /// Vùng giấy trong ảnh gốc (chuẩn hóa).
    var quad: Quad
    /// Góc xoay theo chiều kim đồng hồ, bội số của 90.
    var rotation: Int
    var filter: FilterMode
    var adjustments: ImageAdjustments
    /// Kích thước pixel của ảnh gốc (đã xoay đứng).
    var originalPixelSize: CGSize
    /// Tăng mỗi lần trang được render lại – dùng làm khóa cache.
    var revision: Int
    var createdAt: Date

    init(id: UUID = UUID(), quad: Quad, rotation: Int = 0, filter: FilterMode,
         adjustments: ImageAdjustments = .neutral, originalPixelSize: CGSize,
         revision: Int = 0, createdAt: Date = Date()) {
        self.id = id
        self.quad = quad
        self.rotation = rotation
        self.filter = filter
        self.adjustments = adjustments
        self.originalPixelSize = originalPixelSize
        self.revision = revision
        self.createdAt = createdAt
    }

    /// Bỏ mọi chỉnh sửa, quay về ảnh gốc nguyên vẹn.
    mutating func restoreOriginal() {
        quad = .full
        rotation = 0
        filter = .original
        adjustments = .neutral
    }
}

struct ScanDocument: Codable, Identifiable, Equatable {
    static let maxPages = 100

    let id: UUID
    var name: String
    var createdAt: Date
    var modifiedAt: Date
    var pages: [ScanPage]

    init(id: UUID = UUID(), name: String, createdAt: Date = Date(), pages: [ScanPage] = []) {
        self.id = id
        self.name = name
        self.createdAt = createdAt
        self.modifiedAt = createdAt
        self.pages = pages
    }

    var pageCount: Int { pages.count }

    static func defaultName(for date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "vi_VN")
        f.dateFormat = "dd-MM-yyyy HH'h'mm"
        return "Scan \(f.string(from: date))"
    }
}

/// Trang vừa chụp/nhập, chưa thuộc tài liệu nào (nằm trong thư mục tạm).
struct CapturedPage: Identifiable {
    let id: UUID
    let imageURL: URL
    var quad: Quad
    let pixelSize: CGSize
    var thumbnail: CGImage?
}

// MARK: - PDF

enum PDFPageSize: String, Codable, CaseIterable, Identifiable {
    case original, a4, a5, letter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .original: return "Gốc"
        case .a4: return "A4"
        case .a5: return "A5"
        case .letter: return "Letter"
        }
    }

    /// Kích thước trang (point, 1/72 inch). Tự xoay ngang nếu ảnh nằm ngang.
    func pageSize(forImagePixelSize s: CGSize) -> CGSize {
        let landscape = s.width > s.height
        let base: CGSize
        switch self {
        case .a4: base = CGSize(width: 595.28, height: 841.89)
        case .a5: base = CGSize(width: 419.53, height: 595.28)
        case .letter: base = CGSize(width: 612, height: 792)
        case .original:
            guard s.width > 0, s.height > 0 else { return CGSize(width: 595.28, height: 841.89) }
            // Cạnh dài bằng cạnh dài A4, giữ nguyên tỷ lệ ảnh (hợp với hóa đơn dài).
            let scale = 841.89 / max(s.width, s.height)
            return CGSize(width: (s.width * scale).rounded(), height: (s.height * scale).rounded())
        }
        return landscape ? CGSize(width: base.height, height: base.width) : base
    }
}

enum PDFColorMode: String, CaseIterable, Identifiable {
    /// Giữ nguyên bộ lọc từng trang – không bao giờ tự chuyển ảnh màu thành trắng đen.
    case asScanned
    case blackWhite

    var id: String { rawValue }
    var title: String {
        switch self {
        case .asScanned: return "Như bản scan (giữ màu)"
        case .blackWhite: return "Trắng đen"
        }
    }
}

enum ExportQuality: String, Codable, CaseIterable, Identifiable {
    case high, balanced, small

    var id: String { rawValue }

    var title: String {
        switch self {
        case .high: return "Cao"
        case .balanced: return "Cân bằng"
        case .small: return "Nhỏ gọn"
        }
    }

    var detail: String {
        switch self {
        case .high: return "Giữ độ phân giải đầy đủ – tốt nhất để in và lưu trữ."
        case .balanced: return "Khoảng 200 dpi trên A4 – đẹp, dung lượng vừa phải."
        case .small: return "Khoảng 140 dpi – nhẹ, phù hợp gửi qua tin nhắn/email."
        }
    }

    var maxPixelDimension: CGFloat {
        switch self {
        case .high: return 4200
        case .balanced: return 2400
        case .small: return 1650
        }
    }

    var jpegQuality: CGFloat {
        switch self {
        case .high: return 0.9
        case .balanced: return 0.78
        case .small: return 0.62
        }
    }
}

struct PDFExportOptions: Equatable {
    var pageSize: PDFPageSize = .a4
    var colorMode: PDFColorMode = .asScanned
    var quality: ExportQuality = .high
}

// MARK: - Lỗi

enum ScanError: LocalizedError, Equatable {
    case invalidImage
    case encodingFailed
    case pageLimitReached
    case emptyDocument
    case documentNotFound
    case cameraUnavailable
    case cameraBusy
    case photoLibraryDenied

    var errorDescription: String? {
        switch self {
        case .invalidImage: return "Không đọc được ảnh."
        case .encodingFailed: return "Không thể lưu ảnh đã xử lý."
        case .pageLimitReached: return "Tài liệu đã đạt tối đa \(ScanDocument.maxPages) trang."
        case .emptyDocument: return "Tài liệu chưa có trang nào."
        case .documentNotFound: return "Không tìm thấy tài liệu."
        case .cameraUnavailable: return "Không tìm thấy camera sau."
        case .cameraBusy: return "Camera đang bận, hãy thử lại."
        case .photoLibraryDenied: return "Chưa được cấp quyền lưu vào Thư viện Ảnh."
        }
    }
}
