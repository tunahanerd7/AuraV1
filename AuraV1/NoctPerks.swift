import SwiftUI
import FirebaseFirestore
import AVFoundation
import CoreImage.CIFilterBuiltins

// MARK: - NOCT FIRSATLARI (ücretsiz shot, indirim, sırasız giriş...) + KAPIDA QR
// Mekân fırsat ekler → kullanıcı "Al" der → kişiye özel QR → kapıdaki ekip okutur → kullanıldı.
// Her kişi bir fırsatı gecede bir kez alabilir.

struct NoctPerk: Codable, Identifiable, Hashable, Sendable {
    var id: String = UUID().uuidString
    var title: String
    var detail: String? = nil
    var kind: String = "drink"          // drink / discount / entry / other
    var validUntil: Date? = nil         // nil = sürekli
    var eventId: String? = nil          // sadece bu etkinlikte
    var active: Bool = true

    var icon: String {
        switch kind {
        case "drink": return "wineglass.fill"
        case "discount": return "percent"
        case "entry": return "door.left.hand.open"
        default: return "gift.fill"
        }
    }
    var isLive: Bool { active && (validUntil.map { $0 > Date() } ?? true) }
    static let kinds: [(String, LocalizedStringKey)] = [("drink", "Free soft drink or treat"), ("discount", "Discount"), ("entry", "Entry / skip the line"), ("other", "Other")]
}

struct PerkClaim: Codable, Identifiable {
    var id: String
    var venueId: String
    var venueName: String
    var perkId: String
    var perkTitle: String
    var userId: String
    var username: String
    var night: String
    var createdAt: Date
    var status: String              // active / redeemed
    var redeemedAt: Date? = nil
    var redeemedBy: String? = nil
    var isRedeemed: Bool { status == "redeemed" }

    static func docId(perkId: String, uid: String, night: String) -> String { "\(perkId)_\(uid)_\(night)" }
    var qrPayload: String { "noct:perk:\(venueId):\(id)" }
}

extension NoctSpot {
    /// Şu an geçerli fırsatlar (etkinliğe bağlı olanlar sadece etkinlik bu gece ise)
    func livePerks(tonightEventId: String?) -> [NoctPerk] {
        perks.filter { p in p.isLive && (p.eventId == nil || p.eventId == tonightEventId) }
    }
}

extension NoctManager {
    private var fs: Firestore { Firestore.firestore() }

    /// Kullanıcının bu fırsat için bu geceki kaydı (varsa)
    func fetchPerkClaim(spot: NoctSpot, perk: NoctPerk) async -> PerkClaim? {
        guard let uid = currentUser?.id else { return nil }
        let id = PerkClaim.docId(perkId: perk.id, uid: uid, night: PendingVibe.nightKey())
        guard let d = try? await fs.collection("businesses").document(spot.id).collection("perkClaims").document(id).getDocument(),
              d.exists else { return nil }
        return try? d.data(as: PerkClaim.self)
    }

    /// Fırsatı al → QR oluşur
    func claimPerk(spot: NoctSpot, perk: NoctPerk) async -> PerkClaim? {
        guard let u = currentUser else { return nil }
        let night = PendingVibe.nightKey()
        let c = PerkClaim(id: PerkClaim.docId(perkId: perk.id, uid: u.id, night: night), venueId: spot.id, venueName: spot.name,
                          perkId: perk.id, perkTitle: perk.title, userId: u.id, username: u.username, night: night,
                          createdAt: Date(), status: "active")
        do {
            try fs.collection("businesses").document(spot.id).collection("perkClaims").document(c.id).setData(from: c)
            HapticManager.shared.simpleSuccess()
            return c
        } catch { return nil }
    }

    /// Kapı: okutulan QR'ı çöz
    func lookupPerkClaim(payload: String, venueId: String) async -> (claim: PerkClaim?, error: String?) {
        let parts = payload.split(separator: ":").map(String.init)
        guard parts.count == 4, parts[0] == "noct", parts[1] == "perk" else { return (nil, String(localized: "This isn't a Noct perk code.")) }
        guard parts[2] == venueId else { return (nil, String(localized: "This perk belongs to another venue.")) }
        guard let d = try? await fs.collection("businesses").document(venueId).collection("perkClaims").document(parts[3]).getDocument(),
              d.exists, let c = try? d.data(as: PerkClaim.self) else { return (nil, String(localized: "Perk not found.")) }
        return (c, nil)
    }

    /// Kapı: kullanıldı olarak işaretle
    func redeemPerk(_ c: PerkClaim) async -> Bool {
        guard let me = currentUser?.id else { return false }
        do {
            try await fs.collection("businesses").document(c.venueId).collection("perkClaims").document(c.id)
                .updateData(["status": "redeemed", "redeemedAt": FieldValue.serverTimestamp(), "redeemedBy": me])
            HapticManager.shared.simpleSuccess()
            return true
        } catch { return false }
    }

    /// İşletme: bu geceki alınan / kullanılan sayısı
    func perkNightStats(venueId: String) async -> (claimed: Int, redeemed: Int) {
        guard let s = try? await fs.collection("businesses").document(venueId).collection("perkClaims")
            .whereField("night", isEqualTo: PendingVibe.nightKey()).getDocuments() else { return (0, 0) }
        let list = s.documents.compactMap { try? $0.data(as: PerkClaim.self) }
        return (list.count, list.filter(\.isRedeemed).count)
    }

    /// İşletme: fırsatları kaydet
    func savePerks(bizId: String, perks: [NoctPerk]) {
        let data = perks.compactMap { try? Firestore.Encoder().encode($0) }
        fs.collection("businesses").document(bizId).updateData(["perks": data]) { [weak self] err in
            Task { @MainActor [weak self] in
                self?.venueMessage = err == nil ? String(localized: "Perks saved.") : String(localized: "Perks not saved: \(err!.localizedDescription)")
                self?.venueMessageIsError = err != nil
            }
        }
    }
}

// MARK: - QR görseli
enum NoctQR {
    static func image(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 12, y: 12)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}

// MARK: - Mekân sayfası: fırsatlar bölümü
struct VenuePerksSection: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    var onSignIn: () -> Void = {}
    @State private var claims: [String: PerkClaim] = [:]
    @State private var showing: PerkClaim?
    @State private var busy: String?

    private var perks: [NoctPerk] { spot.livePerks(tonightEventId: manager.tonightEvent(spot)?.id.uuidString) }

    var body: some View {
        if !perks.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: "gift.fill").foregroundStyle(TonightStyle.grad)
                    Text("NOCT PERKS").font(.caption).bold().kerning(2).foregroundColor(NoctTheme.secondaryText)
                }
                ForEach(perks) { p in row(p) }
                Text("One per person per night. Show the code at the door.").font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
            .task(id: spot.id) {
                for p in perks { if let c = await manager.fetchPerkClaim(spot: spot, perk: p) { claims[p.id] = c } }
            }
            .sheet(item: $showing) { c in NoctSheetWrap { PerkQRSheet(manager: manager, claim: c) } }
        }
    }

    private func row(_ p: NoctPerk) -> some View {
        let c = claims[p.id]
        return HStack(spacing: 12) {
            Image(systemName: p.icon).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                .frame(width: 46, height: 46).background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(p.title).font(.subheadline).bold().foregroundColor(NoctTheme.text).lineLimit(2)
                if let d = p.detail, !d.isEmpty { Text(d).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(2) }
                if let u = p.validUntil {
                    Text("Until \(u.formatted(.dateTime.weekday(.abbreviated).hour().minute()))").font(.caption2).foregroundColor(TonightStyle.lilac)
                }
            }
            Spacer(minLength: 6)
            if let c = c, c.isRedeemed {
                Label("Used", systemImage: "checkmark.seal.fill").font(.caption).bold().foregroundColor(.green)
            } else {
                Button(action: {
                    if manager.isGuest { onSignIn(); return }
                    if let c = c { showing = c; return }
                    busy = p.id
                    Task {
                        if let new = await manager.claimPerk(spot: spot, perk: p) { claims[p.id] = new; showing = new }
                        busy = nil
                    }
                }) {
                    Group {
                        if busy == p.id { ProgressView().tint(.white) }
                        else { Text(c == nil ? "Get it" : "Show code").font(.caption).bold() }
                    }
                    .foregroundColor(.white).padding(.horizontal, 14).frame(height: 34)
                    .background(TonightStyle.grad, in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(12)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - Kullanıcının QR ekranı
struct PerkQRSheet: View {
    @ObservedObject var manager: NoctManager
    let claim: PerkClaim
    @Environment(\.dismiss) private var dismiss
    @State private var brightness: CGFloat = UIScreen.main.brightness

    var body: some View {
        VStack(spacing: 18) {
            Capsule().fill(Color.white.opacity(0.25)).frame(width: 40, height: 5).padding(.top, 10)
            VStack(spacing: 4) {
                Text(claim.venueName.uppercased()).font(.caption).bold().kerning(2).foregroundColor(.white.opacity(0.7))
                Text(claim.perkTitle).font(.noct(24, .black)).foregroundColor(.white).multilineTextAlignment(.center)
            }.padding(.horizontal)
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.white)
                if let img = NoctQR.image(claim.qrPayload) {
                    Image(uiImage: img).interpolation(.none).resizable().scaledToFit().padding(22)
                }
                if claim.isRedeemed {
                    RoundedRectangle(cornerRadius: 28, style: .continuous).fill(Color.black.opacity(0.75))
                    Label("Used", systemImage: "checkmark.seal.fill").font(.title2).bold().foregroundColor(.green)
                }
            }
            .frame(width: 260, height: 260)
            HStack(spacing: 10) {
                ProfileCircle(imgBase64: manager.currentUser?.profileImgBase64 ?? "", size: 36, fallbackIcon: "person.fill")
                VStack(alignment: .leading, spacing: 1) {
                    Text("@\(claim.username)").font(.subheadline).bold().foregroundColor(.white)
                    Text("Valid tonight only").font(.caption2).foregroundColor(.white.opacity(0.6))
                }
            }
            Text("Show this code at the door. Staff will scan it.").font(.caption).foregroundColor(.white.opacity(0.7))
            Spacer()
            Button(action: { dismiss() }) {
                Text("Done").bold().frame(maxWidth: .infinity).frame(height: 50)
                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 16)).foregroundColor(.white)
            }.padding(.horizontal, 24).padding(.bottom, 10)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            ZStack {
                LinearGradient(colors: [Color(red: 0.22, green: 0.10, blue: 0.40), Color(red: 0.06, green: 0.04, blue: 0.10)], startPoint: .top, endPoint: .bottom)
                Circle().fill(TonightStyle.hot.opacity(0.3)).frame(width: 300).blur(radius: 80).offset(x: 120, y: -260)
            }.ignoresSafeArea()
        )
        // Kapıda kolay okunsun diye ekranı aydınlat
        .onAppear { brightness = UIScreen.main.brightness; UIScreen.main.brightness = 1 }
        .onDisappear { UIScreen.main.brightness = brightness }
        .presentationDetents([.large])
    }
}

// MARK: - İşletme: fırsat yönetimi
struct PerkManagementSheet: View {
    @ObservedObject var manager: NoctManager
    let bizId: String
    let events: [NoctEvent]
    @State var perks: [NoctPerk]
    @Environment(\.dismiss) private var dismiss
    @State private var editing: NoctPerk?
    @State private var stats: (claimed: Int, redeemed: Int) = (0, 0)

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        statBox("\(stats.claimed)", "claimed tonight")
                        statBox("\(stats.redeemed)", "used at the door")
                    }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
                Section(footer: Text("Perks show on your venue page and give people a reason to pick you tonight. Each person can get a perk once per night.")) {
                    if perks.isEmpty {
                        Text("No perks yet. Add one: a welcome treat, a discount on food, skip the line...")
                            .font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                    ForEach(perks) { p in
                        Button(action: { editing = p }) {
                            HStack(spacing: 12) {
                                Image(systemName: p.icon).foregroundColor(.white).frame(width: 36, height: 36)
                                    .background(p.isLive ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.gray.opacity(0.4)), in: RoundedRectangle(cornerRadius: 10))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.title).bold().foregroundColor(NoctTheme.text)
                                    Text(p.isLive ? (p.validUntil.map { String(localized: "Until \($0.formatted(.dateTime.day().month().hour().minute()))") } ?? String(localized: "Always on")) : String(localized: "Off"))
                                        .font(.caption).foregroundColor(p.isLive ? .green : NoctTheme.secondaryText)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                            }
                        }
                    }
                    .onDelete { perks.remove(atOffsets: $0); manager.savePerks(bizId: bizId, perks: perks) }
                    Button(action: { editing = NoctPerk(title: "") }) {
                        Label("Add a perk", systemImage: "plus.circle.fill").bold().foregroundColor(NoctTheme.accent)
                    }
                }.listRowBackground(NoctTheme.surface)
            }
            .scrollContentBackground(.hidden).background(NoctTheme.bg)
            .navigationTitle("Noct perks").navigationBarTitleDisplayMode(.inline)
            .task { stats = await manager.perkNightStats(venueId: bizId) }
            .sheet(item: $editing) { p in NoctSheetWrap {
                PerkEditSheet(perk: p, events: events) { saved in
                    if let i = perks.firstIndex(where: { $0.id == saved.id }) { perks[i] = saved } else { perks.append(saved) }
                    manager.savePerks(bizId: bizId, perks: perks)
                }
            } }
        }
    }

    private func statBox(_ v: String, _ l: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.noct(26, .black)).foregroundColor(NoctTheme.text)
            Text(l).font(.caption2).foregroundColor(NoctTheme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct PerkEditSheet: View {
    @State var perk: NoctPerk
    let events: [NoctEvent]
    let onSave: (NoctPerk) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var hasEnd = false
    @State private var end = Calendar.current.date(bySettingHour: 23, minute: 59, second: 0, of: Date()) ?? Date()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("e.g. Free welcome lemonade", text: $perk.title)
                    TextField("Details (optional), e.g. before 00:00", text: Binding(get: { perk.detail ?? "" }, set: { perk.detail = $0.isEmpty ? nil : $0 }), axis: .vertical)
                        .lineLimit(1...3)
                    Picker("Type", selection: $perk.kind) {
                        ForEach(NoctPerk.kinds, id: \.0) { k in Text(k.1).tag(k.0) }
                    }
                } header: { NoctSectionHeader("PERK") } footer: {
                    Text("Free or discounted alcohol can't be offered in Türkiye. Offer food, soft drinks, entry or a discount on the bill instead.")
                }
.listRowBackground(NoctRowBG())
                Section {
                    Toggle("Active", isOn: $perk.active).tint(NoctTheme.accent)
                    Toggle("Ends at a set time", isOn: $hasEnd).tint(NoctTheme.accent)
                    if hasEnd { DatePicker("Ends", selection: $end, in: Date()..., displayedComponents: [.date, .hourAndMinute]) }
                    if !events.isEmpty {
                        Picker("Only for event", selection: Binding(get: { perk.eventId ?? "" }, set: { perk.eventId = $0.isEmpty ? nil : $0 })) {
                            Text("Any night").tag("")
                            ForEach(events) { e in Text(e.title).tag(e.id.uuidString) }
                        }
                    }
                } header: { NoctSectionHeader("WHEN") }
.listRowBackground(NoctRowBG())
            }
.noctFormStyle()
            .noctKeyboardDone()
            .navigationTitle(perk.title.isEmpty ? "New perk" : "Edit perk").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Save") {
                        var p = perk
                        p.title = String(p.title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
                        p.detail = p.detail.map { String($0.prefix(140)) }
                        p.validUntil = hasEnd ? end : nil
                        onSave(p); dismiss()
                    }.bold().disabled(perk.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .onAppear { if let u = perk.validUntil { hasEnd = true; end = u } }
        }
    }
}

// MARK: - KAPI: QR okut
struct PerkScannerSheet: View {
    @Environment(\.noctInSheet) private var noctInSheet
    @ObservedObject var manager: NoctManager
    let venueId: String
    @Environment(\.dismiss) private var dismiss
    @State private var claim: PerkClaim?
    @State private var guest: User?
    @State private var error: String?
    @State private var busy = false
    @State private var done = false
    @State private var scanning = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if scanning {
                QRScannerView { code in
                    guard scanning else { return }
                    scanning = false
                    HapticManager.shared.lightImpact()
                    Task { await handle(code) }
                }.ignoresSafeArea()
                RoundedRectangle(cornerRadius: 28).stroke(Color.white.opacity(0.9), lineWidth: 3).frame(width: 250, height: 250)
            }
            VStack {
                HStack {
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark").font(.headline).foregroundColor(.white)
                            .frame(width: 40, height: 40).background(Color.white.opacity(0.15), in: Circle())
                    }.opacity(noctInSheet ? 0 : 1).disabled(noctInSheet)
                    Spacer()
                    Text("Scan perk code").font(.headline).foregroundColor(.white)
                    Spacer()
                    Color.clear.frame(width: 40, height: 40)
                }.padding()
                Spacer()
                if !scanning { resultCard.padding().transition(.move(edge: .bottom).combined(with: .opacity)) }
            }
        }
        .animation(.spring(response: 0.35), value: scanning)
    }

    private func handle(_ code: String) async {
        let r = await manager.lookupPerkClaim(payload: code, venueId: venueId)
        claim = r.claim; error = r.error; done = false
        if let c = r.claim { guest = await manager.fetchUsers([c.userId])[c.userId] }
    }

    @ViewBuilder
    private var resultCard: some View {
        VStack(spacing: 14) {
            if let e = error {
                Image(systemName: "xmark.octagon.fill").font(.system(size: 44)).foregroundColor(.red)
                Text(e).font(.headline).foregroundColor(.white).multilineTextAlignment(.center)
            } else if let c = claim {
                ProfileCircle(imgBase64: guest?.profileImgBase64 ?? "", size: 72, fallbackIcon: "person.fill")
                Text("@\(c.username)").font(.headline).foregroundColor(.white)
                Text(c.perkTitle).font(.title3).bold().foregroundColor(.white).multilineTextAlignment(.center)
                if c.isRedeemed || done {
                    Label(done ? String(localized: "Done! Enjoy the night.") : (c.redeemedAt.map { String(localized: "Already used · \($0.formatted(date: .omitted, time: .shortened))") } ?? String(localized: "Already used")),
                          systemImage: done ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                        .font(.headline).foregroundColor(done ? .green : .orange)
                } else if c.night != PendingVibe.nightKey() {
                    Label("This code was for another night", systemImage: "calendar.badge.exclamationmark").font(.headline).foregroundColor(.orange)
                } else {
                    Button(action: {
                        busy = true
                        Task { done = await manager.redeemPerk(c); if !done { error = String(localized: "Couldn't mark it used. Try again.") }; busy = false }
                    }) {
                        Group { if busy { ProgressView().tint(.white) } else { Text("Mark as used").bold() } }
                            .frame(maxWidth: .infinity).frame(height: 52).background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 16)).foregroundColor(.white)
                    }.buttonStyle(.plain)
                }
            } else {
                ProgressView().tint(.white)
            }
            Button(action: { claim = nil; guest = nil; error = nil; done = false; scanning = true }) {
                Text("Scan next").bold().frame(maxWidth: .infinity).frame(height: 46)
                    .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.white)
            }.buttonStyle(.plain)
        }
        .padding(20)
        .background(Color(red: 0.1, green: 0.08, blue: 0.14), in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

/// Kamera ile QR okuma
struct QRScannerView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    var types: [AVMetadataObject.ObjectType] = [.qr]
    func makeUIViewController(context: Context) -> QRScannerController {
        let c = QRScannerController(); c.onCode = onCode; c.types = types; return c
    }
    func updateUIViewController(_ vc: QRScannerController, context: Context) {}
}

final class QRScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onCode: ((String) -> Void)?
    var types: [AVMetadataObject.ObjectType] = [.qr]
    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let dev = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: dev),
              session.canAddInput(input) else { return }
        session.addInput(input)
        let out = AVCaptureMetadataOutput()
        guard session.canAddOutput(out) else { return }
        session.addOutput(out)
        out.setMetadataObjectsDelegate(self, queue: .main)
        out.metadataObjectTypes = types.filter { out.availableMetadataObjectTypes.contains($0) }
        let p = AVCaptureVideoPreviewLayer(session: session)
        p.videoGravity = .resizeAspectFill
        view.layer.addSublayer(p)
        preview = p
        let s = session
        DispatchQueue.global(qos: .userInitiated).async { s.startRunning() }
    }
    override func viewDidLayoutSubviews() { super.viewDidLayoutSubviews(); preview?.frame = view.bounds }
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        let s = session
        DispatchQueue.global(qos: .userInitiated).async { s.stopRunning() }
    }
    nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
        guard let o = objects.first as? AVMetadataMachineReadableCodeObject, let s = o.stringValue else { return }
        MainActor.assumeIsolated { self.onCode?(s) }
    }
}
