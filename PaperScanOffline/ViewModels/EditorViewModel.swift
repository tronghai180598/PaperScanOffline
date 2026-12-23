import CoreImage
import SwiftUI

struct AdjustmentSpec: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let keyPath: WritableKeyPath<ImageAdjustments, Double>
    let range: ClosedRange<Double>

    static let all: [AdjustmentSpec] = [
        .init(id: "brightness", title: "Độ sáng", symbol: "sun.max", keyPath: \.brightness, range: -0.4...0.4),
        .init(id: "contrast", title: "Tương phản", symbol: "circle.righthalf.filled", keyPath: \.contrast, range: 0.6...1.6),
        .init(id: "exposure", title: "Phơi sáng", symbol: "plusminus.circle", keyPath: \.exposure, range: -1.5...1.5),
        .init(id: "saturation", title: "Bão hòa màu", symbol: "drop", keyPath: \.saturation, range: 0...2),
        .init(id: "sharpness", title: "Độ sắc nét", symbol: "triangle", keyPath: \.sharpness, range: 0...1),
        .init(id: "shadowReduction", title: "Giảm bóng", symbol: "shadow", keyPath: \.shadowReduction, range: 0...1),
        .init(id: "shadows", title: "Vùng tối", symbol: "moon", keyPath: \.shadows, range: 0...1),
        .init(id: "highlights", title: "Vùng sáng", symbol: "sun.haze", keyPath: \.highlights, range: 0...1)
    ]
}

/// Xem trước realtime trên ảnh thu nhỏ (~1600px); khi bấm Xong mới render bản đầy đủ từ ảnh gốc.
@MainActor
final class EditorViewModel: ObservableObject {
    @Published var page: ScanPage
    @Published private(set) var preview: UIImage?
    @Published private(set) var filterThumbnails: [FilterMode: UIImage] = [:]
    @Published private(set) var originalPreview: UIImage?
    @Published var showOriginal = false

    let originalURL: URL
    let initialPage: ScanPage
    private var source: CIImage?
    private var renderTask: Task<Void, Never>?
    private var thumbsQuad: Quad?
    private var thumbsRotation: Int?

    init(page: ScanPage, originalURL: URL) {
        self.page = page
        self.initialPage = page
        self.originalURL = originalURL
    }

    var hasChanges: Bool { page != initialPage }

    func load() async {
        let url = originalURL
        let cg = await Task.detached(priority: .userInitiated) {
            ImageFiles.downsampledImage(at: url, maxPixelSize: 2400)
        }.value
        guard let cg else { return }
        source = CIImage(cgImage: cg)
        originalPreview = UIImage(cgImage: cg)
        scheduleRender(debounce: false)
    }

    // MARK: - Thay đổi

    func setFilter(_ f: FilterMode) {
        guard page.filter != f else { return }
        page.filter = f
        scheduleRender(debounce: false)
    }

    func setAdjustment(_ keyPath: WritableKeyPath<ImageAdjustments, Double>, _ value: Double) {
        page.adjustments[keyPath: keyPath] = value
        scheduleRender(debounce: true)
    }

    func resetAdjustments() {
        page.adjustments = .neutral
        scheduleRender(debounce: false)
    }

    func rotate(clockwise: Bool) {
        page.rotation = ((page.rotation + (clockwise ? 90 : -90)) % 360 + 360) % 360
        scheduleRender(debounce: false)
    }

    func setQuad(_ quad: Quad) {
        page.quad = quad
        scheduleRender(debounce: false)
    }

    /// "Khôi phục ảnh gốc": bỏ cắt, xoay, lọc, điều chỉnh.
    func restoreOriginal() {
        page.restoreOriginal()
        scheduleRender(debounce: false)
    }

    // MARK: - Render

    private func scheduleRender(debounce: Bool) {
        renderTask?.cancel()
        guard let source else { return }
        let snapshot = page
        let needThumbs = thumbsQuad != snapshot.quad || thumbsRotation != snapshot.rotation || filterThumbnails.isEmpty
        renderTask = Task { [weak self] in
            if debounce { try? await Task.sleep(nanoseconds: 40_000_000) }
            guard !Task.isCancelled else { return }
            let image = await Task.detached(priority: .userInitiated) { () -> UIImage? in
                let p = ImageProcessor.shared
                guard let cg = p.cgImage(from: p.process(source, page: snapshot)) else { return nil }
                return UIImage(cgImage: cg)
            }.value
            guard !Task.isCancelled, let self else { return }
            if let image { self.preview = image }
            if needThumbs { await self.renderThumbnails(source: source, page: snapshot) }
        }
    }

    private func renderThumbnails(source: CIImage, page: ScanPage) async {
        let thumbs = await Task.detached(priority: .utility) { () -> [FilterMode: UIImage] in
            let p = ImageProcessor.shared
            var base = p.perspectiveCorrected(source, quad: page.quad)
            base = p.rotated(base, degrees: page.rotation)
            base = p.scaled(base, maxDimension: 260)
            var out: [FilterMode: UIImage] = [:]
            for mode in FilterMode.allCases {
                if let cg = p.cgImage(from: p.applyFilter(mode, to: base)) { out[mode] = UIImage(cgImage: cg) }
            }
            return out
        }.value
        filterThumbnails = thumbs
        thumbsQuad = page.quad
        thumbsRotation = page.rotation
    }
}
