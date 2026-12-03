import SwiftUI
import UIKit
import WebKit
import PDFKit
import UniformTypeIdentifiers
import PhotosUI

// MARK: - LOGO İÇE AKTARMA
// SVG, PDF, PNG, JPG, HEIC, WEBP, GIF, TIFF, BMP… → oranı korunmuş, kenar boşlukları kırpılmış şeffaf PNG (base64, ≤160 KB).
// Admin panelindeki logo işleme ile aynı kurallar.
enum NoctLogoImport {
    static let types: [UTType] = [.svg, .pdf, .png, .jpeg, .heic, .webP, .gif, .tiff, .bmp, .image]

    struct Result { let base64: String; let aspect: CGFloat; let opaqueWhite: Bool }

    enum Failure: LocalizedError {
        case unreadable, empty, tooComplex
        var errorDescription: String? {
            switch self {
            case .unreadable: return String(localized: "This file couldn't be opened. Try SVG, PDF or PNG.")
            case .empty: return String(localized: "The logo looks empty.")
            case .tooComplex: return String(localized: "The logo is too detailed. Try a simpler file.")
            }
        }
    }

    /// Dosyadan (Dosyalar uygulaması)
    static func load(url: URL) async throws -> Result {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.lowercased()
        return try await load(data: data, hint: ext)
    }

    /// Veriden (Fotoğraflar ya da dosya)
    static func load(data: Data, hint: String = "") async throws -> Result {
        let image: UIImage?
        let head = String(decoding: data.prefix(600), as: UTF8.self).lowercased()
        if hint == "pdf" || data.starts(with: [0x25, 0x50, 0x44, 0x46]) {
            image = renderPDF(data)
        } else if hint == "svg" || head.contains("<svg") {
            image = await renderSVG(data)
        } else {
            image = UIImage(data: data)
        }
        guard let img = image, let cg = normalized(img) else { throw Failure.unreadable }
        guard let trimmed = trim(cg) else { throw Failure.empty }
        for side in [640, 512, 400, 320, 256] as [CGFloat] {
            let k = min(1, side / CGFloat(max(trimmed.width, trimmed.height)))
            let size = CGSize(width: max(1, (CGFloat(trimmed.width) * k).rounded()), height: max(1, (CGFloat(trimmed.height) * k).rounded()))
            let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
            let out = UIGraphicsImageRenderer(size: size, format: f).image { ctx in
                ctx.cgContext.interpolationQuality = .high
                UIImage(cgImage: trimmed).draw(in: CGRect(origin: .zero, size: size))
            }
            if let png = out.pngData() {
                let b64 = png.base64EncodedString()
                if b64.count <= 160_000 {
                    return Result(base64: b64, aspect: size.width / size.height, opaqueWhite: false)
                }
            }
        }
        throw Failure.tooComplex
    }

    // PDF: ilk sayfa, şeffaf zeminde, en uzun kenar 1400 px
    private static func renderPDF(_ data: Data) -> UIImage? {
        guard let doc = PDFDocument(data: data), let page = doc.page(at: 0) else { return nil }
        let b = page.bounds(for: .mediaBox)
        guard b.width > 0, b.height > 0 else { return nil }
        let k = 1400 / max(b.width, b.height)
        let size = CGSize(width: b.width * k, height: b.height * k)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
        return UIGraphicsImageRenderer(size: size, format: f).image { ctx in
            let c = ctx.cgContext
            c.translateBy(x: 0, y: size.height); c.scaleBy(x: k, y: -k)
            c.translateBy(x: -b.minX, y: -b.minY)
            page.draw(with: .mediaBox, to: c)
        }
    }

    // SVG: ekran dışı bir web görünümünde çizilir, şeffaf zeminle fotoğrafı alınır
    @MainActor private static func renderSVG(_ data: Data) async -> UIImage? {
        guard let svg = String(data: data, encoding: .utf8) else { return nil }
        var w: CGFloat = 0, h: CGFloat = 0
        func attr(_ name: String) -> String? {
            guard let r = svg.range(of: "<svg[^>]*\\s\(name)\\s*=\\s*[\"']([^\"']+)[\"']", options: [.regularExpression, .caseInsensitive]) else { return nil }
            let m = String(svg[r])
            guard let q = m.range(of: "\(name)\\s*=\\s*[\"']([^\"']+)", options: .regularExpression) else { return nil }
            return String(m[q]).components(separatedBy: CharacterSet(charactersIn: "\"'")).dropFirst().first
        }
        if let vb = attr("viewBox") {
            let p = vb.split(whereSeparator: { $0 == " " || $0 == "," }).compactMap { Double($0) }
            if p.count == 4 { w = p[2]; h = p[3] }
        }
        if w <= 0 || h <= 0 { w = CGFloat(Double(attr("width")?.filter { "0123456789.".contains($0) } ?? "") ?? 1000); h = CGFloat(Double(attr("height")?.filter { "0123456789.".contains($0) } ?? "") ?? 1000) }
        guard w > 0, h > 0 else { return nil }
        let k = 1000 / max(w, h)
        let size = CGSize(width: (w * k).rounded(), height: (h * k).rounded())
        let html = """
        <html><head><meta name="viewport" content="width=\(Int(size.width)),initial-scale=1"><style>html,body{margin:0;padding:0;background:transparent}img{display:block;width:\(Int(size.width))px;height:\(Int(size.height))px}</style></head>
        <body><img src="data:image/svg+xml;base64,\(data.base64EncodedString())"></body></html>
        """
        let cfg = WKWebViewConfiguration()
        let web = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: cfg)
        web.isOpaque = false; web.backgroundColor = .clear; web.scrollView.backgroundColor = .clear
        web.alpha = 0.011
        let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        window?.insertSubview(web, at: 0)
        defer { web.removeFromSuperview() }
        let loader = NoctWebLoad()
        web.navigationDelegate = loader
        web.loadHTMLString(html, baseURL: nil)
        await loader.wait()
        try? await Task.sleep(nanoseconds: 250_000_000)
        let snap = WKSnapshotConfiguration(); snap.rect = CGRect(origin: .zero, size: size); snap.afterScreenUpdates = true
        return try? await web.takeSnapshot(configuration: snap)
    }

    private static func normalized(_ img: UIImage) -> CGImage? {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
        var size = img.size
        let k = min(1, 1000 / max(size.width, size.height)); size = CGSize(width: size.width * k, height: size.height * k)
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }.cgImage
    }

    /// Logonun etrafındaki boşluğu kırp (şeffaf ya da düz beyaz zemin)
    private static func trim(_ cg: CGImage) -> CGImage? {
        let W = cg.width, H = cg.height
        guard let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: W * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let raw = ctx.data else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: W, height: H))
        let px = raw.bindMemory(to: UInt8.self, capacity: W * H * 4)
        let opaqueWhite = px[3] > 250 && px[0] > 240 && px[1] > 240 && px[2] > 240
        func empty(_ i: Int) -> Bool { px[i + 3] < 12 || (opaqueWhite && px[i] > 245 && px[i + 1] > 245 && px[i + 2] > 245) }
        var x0 = W, y0 = H, x1 = -1, y1 = -1
        for y in 0..<H { for x in 0..<W where !empty((y * W + x) * 4) { if x < x0 { x0 = x }; if x > x1 { x1 = x }; if y < y0 { y0 = y }; if y > y1 { y1 = y } } }
        guard x1 >= 0 else { return nil }
        let pad = Int(Double(max(x1 - x0, y1 - y0)) * 0.02)
        x0 = max(0, x0 - pad); y0 = max(0, y0 - pad); x1 = min(W - 1, x1 + pad); y1 = min(H - 1, y1 + pad)
        return ctx.makeImage()?.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1))
    }
}

/// Web görünümü yüklenince devam etmek için
private final class NoctWebLoad: NSObject, WKNavigationDelegate {
    private var cont: CheckedContinuation<Void, Never>?
    private var done = false
    func wait() async {
        if done { return }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 6_000_000_000)
            self?.finish()
        }
        await withCheckedContinuation { c in cont = c }
    }
    private func finish() { guard !done else { return }; done = true; cont?.resume(); cont = nil }
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish() }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish() }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish() }
}

// MARK: - LOGO DÜZENLEYİCİ: dosya yükle, zemin seç, damga şekli seç (canlı önizleme)
/// Başvuruda ve marka yönetiminde aynı ekran.
struct BrandLogoEditor: View {
    let name: String
    @Binding var logo: String
    @Binding var logoBg: String
    @Binding var logoShape: String
    @State private var showFiles = false
    @State private var photo: PhotosPickerItem?
    @State private var busy = false
    @State private var error: String?

    private var preview: NoctBrand {
        NoctBrand(id: "preview", data: ["name": name, "logo": logo, "logoBg": logoBg, "logoShape": logoShape, "verified": true])
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Yükleme
            HStack(spacing: 10) {
                uploadButton("doc.badge.plus", logo.isEmpty ? "Upload logo file" : "Change logo file") { showFiles = true }
                PhotosPicker(selection: $photo, matching: .images) {
                    Label("Photos", systemImage: "photo").font(.noct(14, .bold)).foregroundColor(NoctTheme.text)
                        .frame(height: 44).padding(.horizontal, 14)
                        .background(NoctTheme.surface, in: Capsule())
                }
            }
            Text("SVG, PDF, PNG, JPG, HEIC or WEBP. Use the original logo file with a transparent background if you have it. Empty edges are trimmed automatically.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
            if busy { ProgressView().tint(.white) }
            if let e = error { Text(verbatim: e).font(.caption).foregroundColor(.orange) }

            if !logo.isEmpty {
                // Zemin
                Text("LOGO BACKGROUND").font(.noct(11, .heavy)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                HStack(spacing: 8) {
                    NoctChip(text: String(localized: "Light"), on: logoBg != "dark") { logoBg = "light" }
                    NoctChip(text: String(localized: "Dark"), on: logoBg == "dark") { logoBg = "dark" }
                }
                // Damga şekli
                Text("SEAL SHAPE").font(.noct(11, .heavy)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                HStack(spacing: 10) {
                    shapeCard("round", "Round", "For square or round logos")
                    shapeCard("wide", "Rectangular", "For wide or written logos")
                }
                // Gerçek boyutlarda önizleme (kart ve sayfa)
                Text("HOW IT LOOKS").font(.noct(11, .heavy)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                HStack(alignment: .center, spacing: 18) {
                    NoctBrandSeal(brand: preview, size: .small)
                    NoctBrandSeal(brand: preview, size: .medium)
                    NoctBrandSeal(brand: preview, size: .large)
                    Spacer(minLength: 0)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: [Color(red: 0.16, green: 0.07, blue: 0.24), Color(red: 0.06, green: 0.03, blue: 0.10)], startPoint: .top, endPoint: .bottom),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: NoctLogoImport.types) { r in
            if case .success(let url) = r { run { try await NoctLogoImport.load(url: url) } }
        }
        .onChange(of: photo) { _, it in
            guard let it = it else { return }
            run {
                guard let d = try await it.loadTransferable(type: Data.self) else { throw NoctLogoImport.Failure.unreadable }
                return try await NoctLogoImport.load(data: d)
            }
            photo = nil
        }
    }

    private func run(_ work: @escaping () async throws -> NoctLogoImport.Result) {
        busy = true; error = nil
        Task {
            do {
                let r = try await work()
                logo = r.base64
                // Geniş logolara dikdörtgen pul önerilir
                logoShape = r.aspect >= 1.6 ? "wide" : "round"
                HapticManager.shared.lightImpact()
            } catch { self.error = error.localizedDescription }
            busy = false
        }
    }

    private func uploadButton(_ icon: String, _ t: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(t, systemImage: icon).font(.noct(14, .bold)).foregroundColor(.white)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(TonightStyle.grad, in: Capsule())
        }.buttonStyle(.plain)
    }

    private func shapeCard(_ key: String, _ title: LocalizedStringKey, _ sub: LocalizedStringKey) -> some View {
        let on = logoShape == key
        return Button(action: { logoShape = key; HapticManager.shared.lightImpact() }) {
            VStack(spacing: 8) {
                NoctBrandSeal(brand: preview, size: .medium, shape: key).frame(height: 50)
                Text(title).font(.noct(14, .bold)).foregroundColor(NoctTheme.text)
                Text(sub).font(.caption2).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
            }
            .padding(12).frame(maxWidth: .infinity)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.06)), lineWidth: on ? 2 : 1))
        }.buttonStyle(.plain)
    }
}
