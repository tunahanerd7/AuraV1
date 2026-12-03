import SwiftUI
import Combine
import FirebaseFirestore

// MARK: - ÖNE ÇIKARMA TALEBİ + CANLILIK
// Mekân ekibi ya da sanatçı "öne çıkar" talebi gönderir; admin onaylar (ödeme uygulama dışında konuşulur).
// Ücretli öne çıkanlar mor ✦ ile, haftanın canlıları turuncu-pembe hale (🔥 / ✨) ile görünür: ikisi karışmaz.

struct FeatureRequest: Codable, Identifiable, Hashable {
    var id: String = UUID().uuidString
    var kind: String            // event / venue / artist
    var venueId: String? = nil
    var eventId: String? = nil
    var creatorId: String? = nil
    var title: String
    var days: Int
    var note: String? = nil
    var requesterId: String
    var requesterName: String
    var status: String = "pending"
    var createdAt: Date = Date()
    var targetKey: String { [kind, venueId ?? "", eventId ?? "", creatorId ?? ""].joined(separator: "|") }
}

/// Öne çıkarılabilecek bir şey (mekân, etkinlik ya da sanatçı)
struct FeatureOption: Identifiable, Hashable {
    let kind: String
    let title: String
    let subtitle: String
    var venueId: String? = nil
    var eventId: String? = nil
    var creatorId: String? = nil
    var id: String { [kind, venueId ?? "", eventId ?? "", creatorId ?? ""].joined(separator: "|") }
}

/// Canlılık görünümü
enum NoctHeat {
    static let warm = LinearGradient(colors: [Color(red: 1, green: 0.62, blue: 0.2), Color(red: 1, green: 0.3, blue: 0.5)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
    static let warmColor = Color(red: 1, green: 0.45, blue: 0.35)
    static func label(_ h: Int) -> String? {
        h >= 2 ? String(localized: "🔥 On fire this week") : (h == 1 ? String(localized: "✨ Lively this week") : nil)
    }
}

extension NoctManager {
    private var fdb: Firestore { Firestore.firestore() }

    func submitFeatureRequest(_ o: FeatureOption, days: Int, note: String) async -> String? {
        guard let me = currentUser else { return String(localized: "Please sign in first.") }
        var r = FeatureRequest(kind: o.kind, venueId: o.venueId, eventId: o.eventId, creatorId: o.creatorId,
                               title: String(o.title.prefix(80)), days: days, requesterId: me.id, requesterName: me.username)
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        r.note = n.isEmpty ? nil : String(n.prefix(300))
        do {
            try fdb.collection("featureRequests").document(r.id).setData(from: r)
            notify("featureRequest", ref: ["id": r.id])
            myFeatureRequests.insert(r, at: 0)
            return nil
        } catch { return String(localized: "Request not sent: \(error.localizedDescription)") }
    }

    func loadMyFeatureRequests() async {
        guard let me = currentUser?.id,
              let s = try? await fdb.collection("featureRequests").whereField("requesterId", isEqualTo: me).limit(to: 30).getDocuments() else { return }
        myFeatureRequests = s.documents.compactMap { try? $0.data(as: FeatureRequest.self) }.sorted { $0.createdAt > $1.createdAt }
    }

    func loadAdminFeatureRequests() async {
        guard isAdmin, let s = try? await fdb.collection("featureRequests").whereField("status", isEqualTo: "pending").getDocuments() else { return }
        adminFeatureRequests = s.documents.compactMap { try? $0.data(as: FeatureRequest.self) }.sorted { $0.createdAt < $1.createdAt }
    }

    func decideFeatureRequest(_ r: FeatureRequest, approve: Bool) async {
        guard isAdmin else { return }
        if approve {
            switch r.kind {
            case "event": if let v = r.venueId, let e = r.eventId { setEventFeatured(venueId: v, eventId: e, days: r.days) }
            case "venue": if let v = r.venueId { setVenueFeatured(venueId: v, days: r.days) }
            default: if let c = r.creatorId { setCreatorFeatured(creatorId: c, days: r.days) }
            }
        }
        try? await fdb.collection("featureRequests").document(r.id).updateData(["status": approve ? "approved" : "rejected", "decidedAt": FieldValue.serverTimestamp()])
        adminFeatureRequests.removeAll { $0.id == r.id }
        notify("featureResult", ref: ["id": r.id])
    }
}

// MARK: - Talep sayfası (mekân paneli / sanatçı paneli)
struct FeatureRequestSheet: View {
    @ObservedObject var manager: NoctManager
    let options: [FeatureOption]
    @Environment(\.dismiss) private var dismiss
    @State private var picked: FeatureOption?
    @State private var days = 3
    @State private var note = ""
    @State private var sending = false
    @State private var error: String?
    @State private var sent = false

    private func pending(_ o: FeatureOption) -> Bool {
        manager.myFeatureRequests.contains { $0.targetKey == o.id && $0.status == "pending" }
    }

    var body: some View {
        if sent {
            VStack(spacing: 14) {
                Spacer()
                Image(systemName: "sparkles").font(.system(size: 54)).foregroundStyle(TonightStyle.grad)
                Text("Request sent").font(.title3).bold().foregroundColor(NoctTheme.text)
                Text("Noct will contact you about the details. Once approved, it stands out with a glowing frame for the days you picked.")
                    .font(.subheadline).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center).padding(.horizontal, 30)
                Button("Done") { dismiss() }.font(.noct(16, .bold)).foregroundColor(.white)
                    .frame(width: 200, height: 48).background(TonightStyle.grad, in: Capsule()).padding(.top, 8)
                Spacer()
            }.frame(maxWidth: .infinity).background(NoctTheme.bg.ignoresSafeArea())
        } else {
            NoctPage(title: "Get featured", subtitle: String(localized: "Show up first where people decide where to go."), onClose: { dismiss() }) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("WHERE IT SHOWS").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Events: first in “For you” on Today and in the strip on the map", systemImage: "calendar")
                        Label("Venues: a bigger, purple marker on the map and first in “Places to discover”", systemImage: "building.2.fill")
                        Label("Artists: first in “Artists to follow” and the artist list", systemImage: "music.mic")
                    }
                    .font(.caption).foregroundColor(NoctTheme.text)
                    .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                NoctListSection(title: "WHAT TO FEATURE") {
                    ForEach(Array(options.enumerated()), id: \.element.id) { i, o in
                        if i > 0 { NoctRowDivider(inset: 54) }
                        Button(action: { if !pending(o) { picked = o } }) {
                            HStack(spacing: 12) {
                                Image(systemName: o.kind == "event" ? "calendar" : (o.kind == "venue" ? "building.2.fill" : "music.mic"))
                                    .font(.noct(14, .bold)).foregroundColor(.white)
                                    .frame(width: 32, height: 32).background(TonightStyle.grad, in: Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(o.title).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                    Text(pending(o) ? String(localized: "Request waiting") : o.subtitle).font(.caption)
                                        .foregroundColor(pending(o) ? .orange : NoctTheme.secondaryText).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: picked?.id == o.id ? "checkmark.circle.fill" : "circle")
                                    .foregroundColor(picked?.id == o.id ? TonightStyle.lilac : NoctTheme.secondaryText)
                            }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                        }.buttonStyle(.plain).opacity(pending(o) ? 0.5 : 1)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Text("HOW LONG").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                    HStack(spacing: 8) {
                        ForEach([1, 3, 7], id: \.self) { d in
                            NoctChip(text: d == 1 ? String(localized: "1 day") : String(localized: "\(d) days"), on: days == d) { days = d }
                        }
                    }
                }
                NoctField(prompt: "A note for Noct (optional)", text: $note, multiline: true, icon: "text.bubble")
                if let e = error { Text(e).font(.caption).foregroundColor(.red) }
            }
            .safeAreaInset(edge: .bottom) {
                Button(action: send) {
                    HStack(spacing: 8) {
                        if sending { ProgressView().tint(.white) } else { Image(systemName: "sparkles") }
                        Text("Send request").font(.noct(16, .heavy))
                    }
                    .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 52)
                    .background(picked != nil ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
                }.buttonStyle(.plain).disabled(picked == nil || sending).padding(.horizontal).padding(.bottom, 8)
            }
            .task { await manager.loadMyFeatureRequests() }
        }
    }

    private func send() {
        guard let o = picked else { return }
        sending = true; error = nil
        Task {
            error = await manager.submitFeatureRequest(o, days: days, note: note)
            sending = false
            if error == nil { withAnimation { sent = true } }
        }
    }
}

// MARK: - Admin: gelen talepler
struct AdminFeatureRequestsList: View {
    @ObservedObject var manager: NoctManager
    var body: some View {
        if !manager.adminFeatureRequests.isEmpty {
            NoctListSection(title: "REQUESTS", trailing: "\(manager.adminFeatureRequests.count)") {
                ForEach(Array(manager.adminFeatureRequests.enumerated()), id: \.element.id) { i, r in
                    if i > 0 { NoctRowDivider(inset: 12) }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(r.title).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                            Spacer()
                            Text(r.days == 1 ? String(localized: "1 day") : String(localized: "\(r.days) days"))
                                .font(.caption).bold().foregroundColor(TonightStyle.lilac)
                        }
                        Text("@\(r.requesterName) · \(r.kind == "event" ? String(localized: "Event") : (r.kind == "venue" ? String(localized: "Venue") : String(localized: "Artist"))) · \(r.createdAt.formatted(.relative(presentation: .named)))")
                            .font(.caption).foregroundColor(NoctTheme.secondaryText)
                        if let n = r.note { Text(n).font(.caption).foregroundColor(NoctTheme.text) }
                        HStack(spacing: 10) {
                            Button(action: { Task { await manager.decideFeatureRequest(r, approve: false) } }) {
                                Text("Decline").font(.noct(14, .bold)).foregroundColor(NoctTheme.text)
                                    .frame(maxWidth: .infinity).frame(height: 38).background(Color.white.opacity(0.08), in: Capsule())
                            }.buttonStyle(.plain)
                            Button(action: { Task { await manager.decideFeatureRequest(r, approve: true) } }) {
                                Text("Feature it").font(.noct(14, .bold)).foregroundColor(.white)
                                    .frame(maxWidth: .infinity).frame(height: 38).background(TonightStyle.grad, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }.padding(12)
                }
            }
        }
    }
}

// MARK: - ÖNE ÇIKAN EFEKTİ: dönen ışık çerçeve + yükselen ışıltılar + holografik parlama
enum NoctFX {
    // Çoğunlukla sakin mor; tek bir açık ışık çerçevede yavaşça dolaşır
    static let border: [Color] = [
        Color(red: 0.55, green: 0.38, blue: 0.95), Color(red: 0.55, green: 0.38, blue: 0.95), Color(red: 0.85, green: 0.5, blue: 1),
        Color(red: 1, green: 0.92, blue: 1), Color(red: 0.85, green: 0.5, blue: 1), Color(red: 0.55, green: 0.38, blue: 0.95)
    ]
    static let sparkle: [Color] = [.white, Color(red: 0.9, green: 0.84, blue: 1), .white]
    static let warm: [Color] = [Color(red: 1, green: 0.85, blue: 0.55), Color(red: 1, green: 0.62, blue: 0.35), Color(red: 1, green: 0.45, blue: 0.55)]
}

/// Yükselen, yanıp sönen, ışık saçan yıldızlar (4 köşeli parıltı + hale + bazılarında ışık çizgisi)
struct NoctSparkles: View {
    var count: Int = 22
    var color: Color = .white            // .white = karışık parlak renkler; başka renk = sıcak kıvılcımlar
    var maxSize: CGFloat = 11
    var rising: Bool = true
    @State private var visible = false   // ekranda değilken çizim durur (pil ve ısınma)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Düşük güç modunda ya da "Hareketi azalt" açıkken ışıltı hiç çizilmez
    private var off: Bool { reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled }

    private func r(_ i: Int, _ k: Int) -> Double {
        let x = sin(Double(i) * 12.9898 + Double(k) * 78.233) * 43758.5453
        return x - floor(x)
    }
    private static func star(_ c: CGPoint, _ s: CGFloat, _ rot: Double) -> Path {
        var p = Path()
        let pts = (0..<4).map { i -> CGPoint in
            let a = rot + Double(i) * .pi / 2
            return CGPoint(x: c.x + CGFloat(cos(a)) * s, y: c.y + CGFloat(sin(a)) * s)
        }
        p.move(to: pts[0])
        for i in 1...4 {
            let a = pts[i - 1], b = pts[i % 4]
            let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
            let ctrl = CGPoint(x: c.x + (mid.x - c.x) * 0.18, y: c.y + (mid.y - c.y) * 0.18)
            p.addQuadCurve(to: b, control: ctrl)
        }
        p.closeSubpath()
        return p
    }

    var body: some View {
        let palette = color == .white ? NoctFX.sparkle : NoctFX.warm
        TimelineView(.animation(minimumInterval: 1.0 / 15, paused: !visible || off)) { tl in
            Canvas { ctx, size in
                let t = tl.date.timeIntervalSinceReferenceDate
                if off { return }
                ctx.blendMode = .plusLighter
                let h = size.height + 24
                for i in 0..<count {
                    var y = r(i, 2) * Double(h)
                    if rising {
                        y = (y - t * (3 + r(i, 6) * 6)).truncatingRemainder(dividingBy: Double(h))
                        if y < 0 { y += Double(h) }
                    }
                    let x = r(i, 1) * Double(size.width) + sin(t * 0.7 + r(i, 7) * 6) * 5
                    let p = CGPoint(x: x, y: y - 12)
                    let tw = sin(t * (0.6 + r(i, 3) * 1.0) + r(i, 4) * 6.28)
                    let a = pow(max(0, tw), 1.5)
                    guard a > 0.03 else { continue }
                    let big = false
                    let s = CGFloat(3 + r(i, 5) * Double(maxSize - 3)) * (big ? 1.5 : 1) * CGFloat(0.45 + 0.55 * a)
                    let col = palette[Int(r(i, 8) * Double(palette.count)) % palette.count]
                    // hale
                    let halo = CGRect(x: p.x - s * 2.4, y: p.y - s * 2.4, width: s * 4.8, height: s * 4.8)
                    ctx.fill(Path(ellipseIn: halo), with: .radialGradient(Gradient(colors: [col.opacity(0.25 * a), col.opacity(0)]),
                                                                         center: p, startRadius: 0, endRadius: s * 2.4))
                    // ışık çizgileri (büyüklerde)
                    if big {
                        let len = s * 4.5
                        var ray = Path()
                        ray.move(to: CGPoint(x: p.x - len, y: p.y)); ray.addLine(to: CGPoint(x: p.x + len, y: p.y))
                        ray.move(to: CGPoint(x: p.x, y: p.y - len * 0.7)); ray.addLine(to: CGPoint(x: p.x, y: p.y + len * 0.7))
                        ctx.stroke(ray, with: .radialGradient(Gradient(colors: [col.opacity(0.8 * a), col.opacity(0)]),
                                                              center: p, startRadius: 0, endRadius: len), lineWidth: 1)
                    }
                    // yıldız
                    ctx.fill(Self.star(p, s, t * (r(i, 9) - 0.5) * 1.2), with: .color(col.opacity(min(1, a * 1.2))))
                    ctx.fill(Path(ellipseIn: CGRect(x: p.x - s * 0.18, y: p.y - s * 0.18, width: s * 0.36, height: s * 0.36)), with: .color(.white.opacity(a)))
                }
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear { visible = true }
        .onDisappear { visible = false }
    }
}

/// Öne çıkanların çerçevesi: dönen renkli ışık + parlama + ışıltılar
struct NoctFeaturedFrame<S: Shape>: ViewModifier {
    let shape: S
    var active: Bool
    var lineWidth: CGFloat = 2.5
    var sparkles: Int = 26
    var sheen: Bool = true
    var label: Bool = true        // köşedeki "Reklam" etiketi (satırlarda etiket satır içinde gösterilir)

    /// Tamamen sabit: hiçbir animasyon ya da sürekli çizim yok (pil ve ısınma sıfır).
    /// Öne çıkan; mor-pembe degrade çerçeve, hafif dış ışık ve birkaç sabit parıltı ile belli olur.
    @ViewBuilder func body(content: Content) -> some View {
        if active {
            let g = AngularGradient(colors: NoctFX.border, center: .center, angle: .degrees(-40))
            content
                .overlay {
                    ZStack {
                        shape.stroke(g, lineWidth: lineWidth * 2).blur(radius: lineWidth * 2.5).opacity(0.35)
                        shape.stroke(g, lineWidth: lineWidth * 0.7)
                    }
                    .compositingGroup()
                    .allowsHitTesting(false)
                }
                .overlay(alignment: .bottomTrailing) {
                    // Para verilen öne çıkarma açıkça "Reklam" olarak etiketlenir (yuvarlak avatar ve harita işaretleri hariç;
                    // onlara dokununca açılan kart / sayfa etiketi taşır). Profil biletleri (TicketShape) de etiketlenir.
                    if label && !(shape is Circle) {
                        Text("Promoted").font(.noct(9, .heavy)).kerning(0.6).textCase(.uppercase)
                            .foregroundColor(.white).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.black.opacity(0.55), in: Capsule())
                            .padding(8).allowsHitTesting(false)
                            .accessibilityLabel(Text("Promoted"))
                    }
                }
                .overlay(alignment: .topTrailing) {
                    if sparkles > 0 {
                        Image(systemName: "sparkles").font(.system(size: 13, weight: .bold))
                            .foregroundStyle(LinearGradient(colors: [.white, Color(red: 0.9, green: 0.8, blue: 1)], startPoint: .top, endPoint: .bottom))
                            .shadow(color: Color(red: 0.8, green: 0.5, blue: 1).opacity(0.8), radius: 4)
                            .padding(10).allowsHitTesting(false)
                    }
                }
        } else {
            content
        }
    }
}

extension View {
    /// Öne çıkan efekti (etiket yerine): dönen ışık çerçeve, holografik parlama, yükselen ışıltılar
    func noctFeatured<S: Shape>(_ shape: S, active: Bool = true, lineWidth: CGFloat = 2.5, sparkles: Int = 26, sheen: Bool = true, label: Bool = true) -> some View {
        modifier(NoctFeaturedFrame(shape: shape, active: active, lineWidth: lineWidth, sparkles: sparkles, sheen: sheen, label: label))
    }
}
