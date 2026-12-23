import SwiftUI

/// Màn hình 2 – Camera scan toàn màn hình.
struct ScannerView: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var vm: ScannerViewModel
    @State private var confirmDiscard = false
    @State private var showReview = false
    @State private var focusPoint: CGPoint?
    @State private var flashOpacity: Double = 0

    private let onFinish: ([CapturedPage]) -> Void

    init(existingPageCount: Int = 0, onFinish: @escaping ([CapturedPage]) -> Void) {
        _vm = StateObject(wrappedValue: ScannerViewModel(maxPages: max(0, ScanDocument.maxPages - existingPageCount)))
        self.onFinish = onFinish
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            ZStack {
                CameraPreview(session: vm.camera.session) { devicePoint, viewPoint in
                    vm.camera.focus(at: devicePoint)
                    showFocus(at: viewPoint)
                }
                GeometryReader { geo in
                    DetectionOverlay(quad: vm.detectedQuad, frameSize: vm.frameSize,
                                     viewSize: geo.size, progress: vm.captureProgress)
                    if let focusPoint {
                        RoundedRectangle(cornerRadius: 6)
                            .stroke(Color.yellow, lineWidth: 1.5)
                            .frame(width: 70, height: 70)
                            .position(focusPoint)
                            .transition(.opacity)
                    }
                }
                .allowsHitTesting(false)
            }
            .ignoresSafeArea()

            Color.white.opacity(flashOpacity).ignoresSafeArea().allowsHitTesting(false)

            VStack(spacing: 0) {
                CameraTopBar(camera: vm.camera, autoCapture: $vm.autoCapture) {
                    if vm.pages.isEmpty { dismiss() } else { confirmDiscard = true }
                }
                Spacer()
                Text(vm.hint)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.45), in: Capsule())
                    .padding(.bottom, 14)
                    .animation(.easeInOut(duration: 0.2), value: vm.hint)
                bottomBar
            }

            CameraStatusOverlay(camera: vm.camera) { dismiss() }
        }
        .statusBarHidden()
        .preferredColorScheme(.dark)
        .task { await vm.camera.start() }
        .onDisappear { vm.camera.stop() }
        .onChange(of: vm.shutterFlash) { _, _ in
            flashOpacity = 0.85
            withAnimation(.easeOut(duration: 0.35)) { flashOpacity = 0 }
        }
        .confirmationDialog("Bỏ \(vm.pages.count) trang đã chụp?", isPresented: $confirmDiscard,
                            titleVisibility: .visible) {
            Button("Bỏ các trang", role: .destructive) {
                vm.discardAll()
                dismiss()
            }
            Button("Tiếp tục chụp", role: .cancel) {}
        }
        .sheet(isPresented: $showReview) {
            CapturedReviewView(vm: vm)
        }
        .alert("Không chụp được", isPresented: Binding(get: { vm.errorMessage != nil },
                                                       set: { if !$0 { vm.errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(vm.errorMessage ?? "")
        }
    }

    private var bottomBar: some View {
        HStack(alignment: .center) {
            Button { showReview = true } label: {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let thumb = vm.pages.last?.thumbnail {
                            Image(decorative: thumb, scale: 1).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Color.white.opacity(0.12)
                        }
                    }
                    .frame(width: 54, height: 70)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(.white.opacity(0.8), lineWidth: 1.5))

                    if !vm.pages.isEmpty {
                        Text("\(vm.pages.count)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(5)
                            .background(Color.accentColor, in: Circle())
                            .offset(x: 8, y: -8)
                    }
                }
            }
            .disabled(vm.pages.isEmpty)
            .frame(width: 80, alignment: .leading)
            .accessibilityLabel("Xem các trang đã chụp")

            Spacer()

            ShutterButton(progress: vm.captureProgress, isBusy: vm.isCapturing) {
                Task { await vm.capture() }
            }
            .disabled(!vm.canCaptureMore)

            Spacer()

            Button {
                let pages = vm.pages
                onFinish(pages)
                dismiss()
            } label: {
                Text("Xong")
                    .font(.headline)
                    .foregroundStyle(vm.pages.isEmpty ? Color.white.opacity(0.4) : Color.white)
                    .frame(width: 80, height: 44)
                    .background(vm.pages.isEmpty ? Color.white.opacity(0.1) : Color.accentColor, in: Capsule())
            }
            .disabled(vm.pages.isEmpty || vm.isCapturing)
        }
        .padding(.horizontal, 22)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
            .ignoresSafeArea())
    }

    private func showFocus(at point: CGPoint) {
        withAnimation(.easeOut(duration: 0.15)) { focusPoint = point }
        Task {
            try? await Task.sleep(nanoseconds: 900_000_000)
            withAnimation(.easeIn(duration: 0.3)) { if focusPoint == point { focusPoint = nil } }
        }
    }
}

// MARK: - Thanh trên

private struct CameraTopBar: View {
    @ObservedObject var camera: CameraService
    @Binding var autoCapture: Bool
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            CircleIconButton(symbol: "xmark", action: onClose)
                .accessibilityLabel("Đóng")
            Spacer()
            if camera.hasFlash {
                CircleIconButton(symbol: camera.flash.symbol, isActive: camera.flash != .off) {
                    camera.cycleFlash()
                }
                .accessibilityLabel("Đèn flash")
                CircleIconButton(symbol: camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                                 isActive: camera.torchOn) {
                    camera.toggleTorch()
                }
                .accessibilityLabel("Đèn pin")
            }
            Button {
                autoCapture.toggle()
            } label: {
                Text(autoCapture ? "Tự động" : "Thủ công")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(autoCapture ? Color.black : Color.white)
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(autoCapture ? Color.yellow : Color.black.opacity(0.35), in: Capsule())
            }
            .accessibilityLabel("Chế độ chụp: \(autoCapture ? "tự động" : "thủ công")")
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}

// MARK: - Trạng thái camera

private struct CameraStatusOverlay: View {
    @ObservedObject var camera: CameraService
    let onClose: () -> Void

    var body: some View {
        switch camera.status {
        case .unauthorized:
            message(icon: "camera.fill", title: "Chưa có quyền dùng camera",
                    text: "Vào Cài đặt › PaperScan › bật Camera. Ảnh chỉ được xử lý trên iPhone của bạn.",
                    showSettings: true)
        case .unavailable, .failed:
            message(icon: "exclamationmark.triangle", title: "Không mở được camera",
                    text: "Thiết bị này không có camera sau khả dụng. Bạn vẫn có thể nhập ảnh từ Thư viện.",
                    showSettings: false)
        case .idle, .running:
            EmptyView()
        }
    }

    private func message(icon: String, title: String, text: String, showSettings: Bool) -> some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: icon).font(.system(size: 44)).foregroundStyle(.white)
                Text(title).font(.title3.weight(.semibold)).foregroundStyle(.white)
                Text(text).font(.subheadline).foregroundStyle(.white.opacity(0.7)).multilineTextAlignment(.center)
                if showSettings {
                    Button("Mở Cài đặt") {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("Đóng", action: onClose).foregroundStyle(.white)
            }
            .padding(32)
        }
    }
}

// MARK: - Nút chụp

struct ShutterButton: View {
    var progress: Double
    var isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().stroke(.white.opacity(0.35), lineWidth: 4).frame(width: 80, height: 80)
                Circle()
                    .trim(from: 0, to: progress)
                    .stroke(progress >= 0.99 ? Color.green : Color.yellow,
                            style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .frame(width: 80, height: 80)
                Circle().fill(.white).frame(width: 66, height: 66).scaleEffect(isBusy ? 0.86 : 1)
                if isBusy { ProgressView().tint(.black) }
            }
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
        .animation(.easeOut(duration: 0.15), value: progress)
        .animation(.spring(duration: 0.2), value: isBusy)
        .accessibilityLabel("Chụp")
    }
}

// MARK: - Khung viền tài liệu

struct DetectionOverlay: View {
    let quad: Quad?
    let frameSize: CGSize
    let viewSize: CGSize
    let progress: Double

    var body: some View {
        if let quad {
            let rect = CoordinateMapper.aspectFillRect(contentSize: frameSize, in: viewSize)
            let pts = quad.points.map { CoordinateMapper.viewPoint(fromNormalized: $0, in: rect) }
            let color: Color = progress >= 0.99 ? .green : .accentColor
            ZStack {
                QuadShape(points: pts).fill(color.opacity(0.18))
                QuadShape(points: pts).stroke(color, style: StrokeStyle(lineWidth: 3, lineJoin: .round))
                ForEach(0..<4, id: \.self) { i in
                    Circle().fill(.white).frame(width: 12, height: 12)
                        .overlay(Circle().stroke(color, lineWidth: 2))
                        .position(pts[i])
                }
            }
        }
    }
}
