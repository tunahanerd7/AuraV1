import SwiftUI
import AVFoundation
import Combine
import PhotosUI

// MARK: - NOCT KAMERASI (sohbet fotoğrafları, 9:16)
// Kendi kamera ekranımız: dikey 9:16 vizör, deklanşör, ön/arka kamera, flaş, galeriden seçme.
// Çekimden sonra aynı ekranda önizleme: yazı ekle, "tek görümlük" aç/kapat, gönder.

/// Fotoğrafı ortadan 9:16'ya kırpar (en fazla 1080x1920)
func noctCrop916(_ image: UIImage) -> UIImage {
    let src = image.noctNormalized()
    let w = src.size.width, h = src.size.height
    let target: CGFloat = 9.0 / 16.0
    var crop = CGRect(x: 0, y: 0, width: w, height: h)
    if w / h > target { let nw = h * target; crop = CGRect(x: (w - nw) / 2, y: 0, width: nw, height: h) }
    else { let nh = w / target; crop = CGRect(x: 0, y: (h - nh) / 2, width: w, height: nh) }
    let outW = min(1080, crop.width), outH = outW / target
    let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
    return UIGraphicsImageRenderer(size: CGSize(width: outW, height: outH), format: fmt).image { _ in
        src.draw(in: CGRect(x: -crop.minX * (outW / crop.width), y: -crop.minY * (outH / crop.height),
                            width: w * (outW / crop.width), height: h * (outH / crop.height)))
    }
}

extension UIImage {
    /// Yönü "yukarı" olan düz bir kopya
    func noctNormalized() -> UIImage {
        if imageOrientation == .up { return self }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = scale
        return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in draw(in: CGRect(origin: .zero, size: size)) }
    }
}

final class NoctCameraModel: NSObject, ObservableObject, AVCapturePhotoCaptureDelegate {
    @Published var position: AVCaptureDevice.Position = .back
    @Published var flashOn = false
    @Published var denied = false
    @Published var captured: UIImage?
    let session = AVCaptureSession()
    private let output = AVCapturePhotoOutput()
    private let queue = DispatchQueue(label: "noct.camera")
    private var input: AVCaptureDeviceInput?

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: configure()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { ok in
                DispatchQueue.main.async { if ok { self.configure() } else { self.denied = true } }
            }
        default: denied = true
        }
    }

    func stop() {
        let s = session
        queue.async { if s.isRunning { s.stopRunning() } }
    }

    private func configure() {
        let s = session, out = output, pos = position
        queue.async { [weak self] in
            s.beginConfiguration()
            s.sessionPreset = .photo
            if let old = self?.input { s.removeInput(old) }
            if let dev = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: pos),
               let inp = try? AVCaptureDeviceInput(device: dev), s.canAddInput(inp) {
                s.addInput(inp)
                DispatchQueue.main.async { self?.input = inp }
            }
            if !s.outputs.contains(out), s.canAddOutput(out) { s.addOutput(out) }
            s.commitConfiguration()
            if !s.isRunning { s.startRunning() }
        }
    }

    func flip() {
        position = position == .back ? .front : .back
        configure()
    }

    func capture() {
        let settings = AVCapturePhotoSettings()
        if output.supportedFlashModes.contains(.on) && flashOn && position == .back { settings.flashMode = .on }
        output.capturePhoto(with: settings, delegate: self)
    }

    nonisolated func photoOutput(_ output: AVCapturePhotoOutput, didFinishProcessingPhoto photo: AVCapturePhoto, error: Error?) {
        guard let data = photo.fileDataRepresentation(), let img = UIImage(data: data) else { return }
        DispatchQueue.main.async {
            var final = img.noctNormalized()
            // Ön kamera: aynadaki gibi görünsün
            if self.position == .front, let cg = final.cgImage {
                final = UIImage(cgImage: cg, scale: final.scale, orientation: .upMirrored).noctNormalized()
            }
            self.captured = noctCrop916(final)
        }
    }
}

struct NoctCameraPreview: UIViewRepresentable {
    let session: AVCaptureSession
    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var preview: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        v.preview.session = session
        v.preview.videoGravity = .resizeAspectFill
        v.backgroundColor = .black
        return v
    }
    func updateUIView(_ uiView: PreviewView, context: Context) {}
}

struct NoctCameraView: View {
    var initialImage: UIImage? = nil
    var recipient: String? = nil
    /// true: çekince önizleme adımı olmadan fotoğrafı hemen döndürür (anı düzenleyicisi kendi adımına geçer)
    var captureOnly: Bool = false
    /// Galeriden seçmeye izin (anılarda kişiler o anı kamerayla bırakır)
    var allowLibrary: Bool = true
    /// Başka bir ekranın içinde (anı düzenleyicisi): çekince ekranı kapatmaz
    var embedded: Bool = false
    let onSend: (UIImage, String, Bool) -> Void
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @StateObject private var cam = NoctCameraModel()
    @State private var photo: UIImage?
    @State private var caption = ""
    @State private var viewOnce = true
    @State private var flash = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var sentToSettings = false
    @FocusState private var typing: Bool

    var body: some View {
        GeometryReader { geo in
            // Vizör her zaman tam 9:16: ekrana sığan en büyük boy
            // (İlk çizimde ekran boyutu 0 gelebilir: ölçüler hiçbir zaman negatif olmasın)
            let availH = max(200, geo.size.height - 60 - 120)
            let w = max(1, min(geo.size.width - 16, availH * 9 / 16))
            let h = w * 16 / 9
            VStack(spacing: 0) {
                topBar
                Spacer(minLength: 8)
                ZStack {
                    Color(white: 0.07)
                    if let p = photo {
                        Image(uiImage: p).resizable().scaledToFill().frame(width: w, height: h).clipped()
                    } else if cam.denied {
                        permissionView
                    } else {
                        NoctCameraPreview(session: cam.session)
                    }
                    if flash { Color.white.transition(.opacity) }
                    if photo != nil { captionField }
                }
                .frame(width: w, height: h)
                .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
                Spacer(minLength: 8)
                bottomBar
                    .padding(.bottom, 10)
            }
            .frame(width: max(1, geo.size.width), height: max(1, geo.size.height))
        }
        .background(Color.black.ignoresSafeArea())
        .statusBarHidden()
        .onAppear {
            if let i = initialImage { photo = noctCrop916(i) } else { cam.start() }
        }
        .onDisappear { cam.stop() }
        .onChange(of: cam.denied) { _, d in if d && !sentToSettings { sentToSettings = true; openSettings() } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            if cam.denied && AVCaptureDevice.authorizationStatus(for: .video) == .authorized { cam.denied = false; cam.start() }
        }
        .onChange(of: cam.captured) { _, img in
            guard let img else { return }
            cam.stop()
            if captureOnly { onSend(img, "", false); if !embedded { dismiss() }; return }
            withAnimation(.easeOut(duration: 0.2)) { photo = img }
        }
        .onChange(of: libraryItem) { _, item in
            guard let item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d) {
                    cam.stop()
                    if captureOnly { onSend(noctCrop916(ui), "", false); if !embedded { dismiss() } }
                    else { withAnimation { photo = noctCrop916(ui) } }
                }
                libraryItem = nil
            }
        }
    }

    /// Kamera izni kapalı: doğrudan Noct'un ayar sayfasına götürür
    private var permissionView: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.fill").font(.system(size: 40)).foregroundStyle(TonightStyle.grad)
            Text("Noct needs your camera").font(.noct(21, .heavy)).foregroundColor(.white)
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Text("Turn on Camera for Noct in Settings, then come back.").font(.subheadline).foregroundColor(.white.opacity(0.75))
                .multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            Button(action: openSettings) {
                Label("Allow camera", systemImage: "gearshape.fill").font(.noct(16, .heavy)).foregroundColor(.white)
                    .fixedSize().padding(.horizontal, 24).frame(height: 50).background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain).padding(.top, 4)
        }
        .padding(.horizontal, 28)
    }

    private func openSettings() {
        if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) }
    }

    private var topBar: some View {
        HStack {
            circle("xmark") { dismiss() }
            Spacer()
            if let r = recipient {
                Text(r).font(.noct(15, .bold)).foregroundColor(.white)
                    .padding(.horizontal, 14).frame(height: 36).background(.ultraThinMaterial, in: Capsule())
            }
            Spacer()
            if photo == nil && !cam.denied {
                circle(cam.flashOn ? "bolt.fill" : "bolt.slash.fill", tint: cam.flashOn ? .yellow : .white) { cam.flashOn.toggle() }
                    .opacity(cam.position == .back ? 1 : 0.3).disabled(cam.position != .back)
            } else {
                Color.clear.frame(width: 40, height: 40)
            }
        }
        .padding(.horizontal, 16).padding(.top, 6)
    }

    @ViewBuilder private var bottomBar: some View {
        if photo == nil && cam.denied {
            // İzin yokken deklanşör yerine kısa not
            Text("Your photos stay on your phone until you share them.")
                .font(.caption).foregroundColor(.white.opacity(0.55)).frame(height: 78)
        } else if photo == nil {
            HStack {
                if allowLibrary {
                    PhotosPicker(selection: $libraryItem, matching: .images) {
                        Image(systemName: "photo.on.rectangle").font(.system(size: 20, weight: .semibold)).foregroundColor(.white)
                            .frame(width: 52, height: 52).background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                } else {
                    Color.clear.frame(width: 52, height: 52)
                }
                Spacer()
                Button(action: shoot) {
                    ZStack {
                        Circle().stroke(Color.white, lineWidth: 5).frame(width: 78, height: 78)
                        Circle().fill(Color.white).frame(width: 64, height: 64)
                    }
                }.buttonStyle(.plain).disabled(cam.denied)
                Spacer()
                Button(action: { withAnimation(.spring()) { cam.flip() } }) {
                    Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: 20, weight: .semibold)).foregroundColor(.white)
                        .frame(width: 52, height: 52).background(.ultraThinMaterial, in: Circle())
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 30)
        } else {
            HStack(spacing: 12) {
                Button(action: retake) {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                        .frame(width: 50, height: 50).background(.ultraThinMaterial, in: Circle())
                }.buttonStyle(.plain)
                Button(action: { withAnimation(.spring(response: 0.25)) { viewOnce.toggle() } }) {
                    HStack(spacing: 7) {
                        Image(systemName: viewOnce ? "eye.circle.fill" : "infinity.circle.fill").font(.system(size: 18))
                        Text(viewOnce ? "View once" : "Keep in chat").font(.noct(14, .bold))
                    }
                    .foregroundColor(.white).padding(.horizontal, 16).frame(height: 50)
                    .background(viewOnce ? AnyShapeStyle(Color.white.opacity(0.18)) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
                    .overlay(Capsule().stroke(viewOnce ? Color.white.opacity(0.5) : Color.clear, lineWidth: 1))
                }.buttonStyle(.plain)
                Spacer()
                Button(action: send) {
                    HStack(spacing: 6) {
                        Text("Send").font(.noct(16, .heavy))
                        Image(systemName: "arrow.up").font(.system(size: 14, weight: .heavy))
                    }
                    .foregroundColor(.white).padding(.horizontal, 20).frame(height: 50).background(TonightStyle.grad, in: Capsule())
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
        }
    }

    private var captionField: some View {
        VStack {
            Spacer()
            TextField("Add a caption…", text: $caption, axis: .vertical)
                .lineLimit(1...3).focused($typing)
                .font(.noct(17, .semibold)).foregroundColor(.white).multilineTextAlignment(.center)
                .padding(.horizontal, 14).padding(.vertical, 10)
                .background(Color.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .padding(.horizontal, 20).padding(.bottom, 22)
        }
    }

    private func circle(_ icon: String, tint: Color = .white, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .bold)).foregroundColor(tint)
                .frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
        }.buttonStyle(.plain)
    }

    private func shoot() {
        HapticManager.shared.lightImpact()
        withAnimation(.easeIn(duration: 0.06)) { flash = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { withAnimation(.easeOut(duration: 0.2)) { flash = false } }
        cam.capture()
    }

    private func retake() {
        caption = ""; cam.captured = nil
        withAnimation { photo = nil }
        cam.start()
    }

    private func send() {
        guard let p = photo else { return }
        onSend(p, caption.trimmingCharacters(in: .whitespacesAndNewlines), viewOnce)
        HapticManager.shared.simpleSuccess()
        dismiss()
    }
}
