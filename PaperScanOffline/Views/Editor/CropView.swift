import SwiftUI

/// Màn hình 3 – Căn chỉnh bốn góc thủ công, có kính lúp để đặt góc chính xác.
struct CropView: View {
    let imageURL: URL
    let onCancel: () -> Void
    let onDone: (Quad) -> Void

    @State private var quad: Quad
    @State private var image: UIImage?
    @State private var activeCorner: Int?
    @State private var isDetecting = false

    init(imageURL: URL, initialQuad: Quad, onCancel: @escaping () -> Void, onDone: @escaping (Quad) -> Void) {
        self.imageURL = imageURL
        self.onCancel = onCancel
        self.onDone = onDone
        _quad = State(initialValue: initialQuad)
    }

    private let handleSize: CGFloat = 30
    private let inset: CGFloat = 28

    var body: some View {
        NavigationStack {
            GeometryReader { geo in
                ZStack {
                    Color.black.ignoresSafeArea()
                    if let image {
                        let rect = CoordinateMapper
                            .aspectFitRect(contentSize: image.size,
                                           in: CGSize(width: geo.size.width - inset * 2,
                                                      height: geo.size.height - inset * 2))
                            .offsetBy(dx: inset, dy: inset)
                        let pts = quad.points.map { CoordinateMapper.viewPoint(fromNormalized: $0, in: rect) }

                        Image(uiImage: image)
                            .resizable()
                            .frame(width: rect.width, height: rect.height)
                            .position(x: rect.midX, y: rect.midY)

                        // Làm tối phần ngoài giấy
                        Path { p in
                            p.addRect(rect)
                            p.addLines(pts)
                            p.closeSubpath()
                        }
                        .fill(Color.black.opacity(0.5), style: FillStyle(eoFill: true))
                        .allowsHitTesting(false)

                        QuadShape(points: pts)
                            .stroke(quad.isConvex ? Color.accentColor : Color.red, lineWidth: 2.5)
                            .allowsHitTesting(false)

                        ForEach(0..<4, id: \.self) { i in
                            Circle()
                                .fill(Color.white.opacity(0.25))
                                .overlay(Circle().stroke(Color.accentColor, lineWidth: 3))
                                .frame(width: handleSize, height: handleSize)
                                .contentShape(Circle().inset(by: -14)) // vùng chạm rộng hơn
                                .position(pts[i])
                                .gesture(
                                    DragGesture(minimumDistance: 0, coordinateSpace: .named("crop"))
                                        .onChanged { value in
                                            activeCorner = i
                                            quad[i] = CoordinateMapper.normalizedPoint(fromView: value.location, in: rect)
                                        }
                                        .onEnded { _ in activeCorner = nil }
                                )
                                .accessibilityLabel(["Góc trên trái", "Góc trên phải", "Góc dưới phải", "Góc dưới trái"][i])
                        }

                        if let corner = activeCorner {
                            Loupe(image: image, imageRect: rect, point: quad[corner])
                                .position(x: pts[corner].x < geo.size.width / 2 ? geo.size.width - 80 : 80, y: 90)
                                .allowsHitTesting(false)
                        }
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .coordinateSpace(name: "crop")
            }
            .navigationTitle("Căn chỉnh 4 góc")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Hủy", action: onCancel) }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Xong") { onDone(quad) }
                        .fontWeight(.semibold)
                        .disabled(!quad.isConvex)
                }
            }
            .safeAreaInset(edge: .bottom) { bottomBar }
        }
        .preferredColorScheme(.dark)
        .task { await loadImage() }
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button {
                Task { await autoDetect() }
            } label: {
                Label(isDetecting ? "Đang tìm…" : "Tự động", systemImage: "viewfinder")
                    .frame(maxWidth: .infinity)
            }
            .disabled(isDetecting || image == nil)
            Button {
                withAnimation(.easeOut(duration: 0.2)) { quad = .full }
            } label: {
                Label("Toàn ảnh", systemImage: "arrow.up.left.and.arrow.down.right")
                    .frame(maxWidth: .infinity)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .padding()
        .background(.bar)
    }

    private func loadImage() async {
        let url = imageURL
        let cg = await Task.detached(priority: .userInitiated) {
            ImageFiles.downsampledImage(at: url, maxPixelSize: 2200)
        }.value
        if let cg { image = UIImage(cgImage: cg) }
    }

    private func autoDetect() async {
        guard let cg = image?.cgImage else { return }
        isDetecting = true
        defer { isDetecting = false }
        let found = await Task.detached(priority: .userInitiated) {
            DocumentDetector().detect(cgImage: cg)?.quad
        }.value
        withAnimation(.easeOut(duration: 0.25)) { quad = found ?? .inset(by: 0.04) }
    }
}

/// Kính lúp phóng to vùng quanh góc đang kéo.
private struct Loupe: View {
    let image: UIImage
    let imageRect: CGRect
    let point: CGPoint

    private let size: CGFloat = 120
    private let zoom: CGFloat = 2.5

    var body: some View {
        let w = imageRect.width * zoom, h = imageRect.height * zoom
        Image(uiImage: image)
            .resizable()
            .frame(width: w, height: h)
            .offset(x: size / 2 - point.x * w, y: size / 2 - point.y * h)
            .frame(width: size, height: size, alignment: .topLeading)
            .clipShape(Circle())
            .overlay(Circle().stroke(Color.white, lineWidth: 3))
            .overlay {
                Image(systemName: "plus").font(.system(size: 18, weight: .light)).foregroundStyle(Color.accentColor)
            }
            .shadow(radius: 8)
    }
}
