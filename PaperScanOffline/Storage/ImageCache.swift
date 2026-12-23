import SwiftUI
import UIKit

/// Cache ảnh thu nhỏ trong RAM (NSCache tự giải phóng khi máy thiếu bộ nhớ).
final class ImageCache {
    static let shared = ImageCache()
    private let cache = NSCache<NSString, UIImage>()

    init() {
        cache.totalCostLimit = 80 * 1024 * 1024
    }

    func image(url: URL, revision: Int, maxPixel: CGFloat) async -> UIImage? {
        let key = "\(url.path)#\(revision)#\(Int(maxPixel))" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let loaded: UIImage? = await Task.detached(priority: .utility) {
            guard let cg = ImageFiles.downsampledImage(at: url, maxPixelSize: maxPixel) else { return nil }
            return UIImage(cgImage: cg)
        }.value
        if let loaded {
            cache.setObject(loaded, forKey: key, cost: Int(loaded.size.width * loaded.size.height * 4))
        }
        return loaded
    }
}

/// Ảnh tải bất đồng bộ từ file cục bộ, đổi `revision` để tải lại sau khi trang được render lại.
struct LocalImage: View {
    let url: URL
    var revision: Int = 0
    var maxPixel: CGFloat = 600
    var contentMode: ContentMode = .fit

    @State private var image: UIImage?

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Rectangle()
                    .fill(Color(.secondarySystemFill))
                    .overlay(ProgressView())
            }
        }
        .task(id: "\(url.path)#\(revision)") {
            image = await ImageCache.shared.image(url: url, revision: revision, maxPixel: maxPixel)
        }
    }
}
