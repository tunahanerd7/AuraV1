import SwiftUI
import Combine
import PhotosUI
import CoreLocation
import FirebaseFirestore

// MARK: - CANLI AKIŞ (anlar)
// moments/{id}            → küçük önizleme + bilgiler (akışta hızlı yüklenir)
// moments/{id}/full/img   → tam boy fotoğraf (sadece açılınca indirilir)
// "live": sadece o an mekânda check-in yapmış kişi paylaşabilir (kurallar doğrular)
// "venue": mekân ekibi (etkinlik müdürü ve üstü) mekân adına paylaşır
// Her paylaşım 24 saat görünür.

extension NoctManager {
    private var fdb: Firestore { Firestore.firestore() }

    /// Son 24 saatin anları, sana göre sıralı (engellediklerin hariç)
    var feedMoments: [NoctMoment] {
        let me = currentUser
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        let interests = Set((me?.interests ?? []).map { $0.lowercased() })
        let followed = Set(me?.followedVenues ?? [])
        let friendIds = Set(me?.friends ?? [])
        let blocked = Set(me?.blocked ?? [])
        func score(_ m: NoctMoment) -> Double {
            var s = 0.0
            let hours = Date().timeIntervalSince(m.timestamp) / 3600
            s += max(0, 6 - hours)                                   // tazelik
            if friendIds.contains(m.userId) { s += 5 }
            if followed.contains(m.venueId) { s += 3 }
            if let spot = activeHotspots.first(where: { $0.id == m.venueId }) {
                let terms = (spot.tags + [spot.currentMusic] + spot.details.features).map { $0.lowercased() }
                if interests.contains(where: { i in terms.contains { $0.contains(i) || i.contains($0) } }) { s += 2.5 }
                if spot.visitors > 0 { s += min(2, log2(Double(spot.visitors) + 1)) }
                if let loc = userLocation {
                    let km = loc.distance(from: CLLocation(latitude: spot.lat, longitude: spot.lon)) / 1000
                    if km < 3 { s += 1.5 } else if km > 25 { s -= 2 }
                }
            }
            if m.isVenuePost { s += 0.5 }
            return s
        }
        // Puanlar bir kez hesaplanır, sonra sıralanır
        return moments
            .filter { $0.timestamp > cutoff && !blocked.contains($0.userId) }
            .map { ($0, score($0)) }
            .sorted { $0.1 > $1.1 }
            .map { $0.0 }
    }

    /// Hikâye satırı: anı olan mekânlar (en yeni önce)
    var momentVenues: [MomentVenue] {
        let feed = feedMoments
        var order: [String] = []
        var groups: [String: [NoctMoment]] = [:]
        for m in feed.sorted(by: { $0.timestamp > $1.timestamp }) {
            if groups[m.venueId] == nil { order.append(m.venueId) }
            groups[m.venueId, default: []].append(m)
        }
        return order.compactMap { id in
            guard let s = activeHotspots.first(where: { $0.id == id }), let list = groups[id] else { return nil }
            return MomentVenue(spot: s, moments: list)
        }
    }

    /// Paylaş: "live" (mekândayım) ya da "venue" (mekân adına)
    func postMoment(image: UIImage, caption: String, spot: NoctSpot, asVenue: Bool, eventTitle: String?) async -> String? {
        guard let me = currentUser else { return String(localized: "Please sign in first.") }
        if asVenue {
            guard myRole(in: spot.id)?.canManageEvents == true else { return String(localized: "Only the venue team can post for the venue.") }
        } else {
            guard currentVenueId == spot.id else { return String(localized: "You need to be checked in here to share.") }
        }
        guard let full = image.noctJPEG(maxDimension: 1080, maxBytes: 220_000),
              let thumb = image.noctJPEG(maxDimension: 360, maxBytes: 40_000) else { return String(localized: "Could not prepare this photo.") }
        var m = NoctMoment(userId: me.id, username: asVenue ? spot.name : me.username, venueId: spot.id, timestamp: Date())
        m.thumbBase64 = thumb.base64EncodedString()
        let c = NoctFilter.clean(caption.trimmingCharacters(in: .whitespacesAndNewlines))
        m.caption = c.isEmpty ? nil : String(c.prefix(200))
        m.venueName = spot.name
        m.kind = asVenue ? "venue" : "live"
        m.eventTitle = eventTitle
        do {
            let ref = fdb.collection("moments").document(m.id)
            try await ref.setData(Firestore.Encoder().encode(m))
            try await ref.collection("full").document("img").setData(["img": full.base64EncodedString()])
            MomentImageStore.shared.remember(m.id, full.base64EncodedString())
            if !asVenue { addNoctPoints(amount: 20) }
            return nil
        } catch {
            return String(localized: "Not shared: \(error.localizedDescription)")
        }
    }

    func canDeleteMoment(_ m: NoctMoment) -> Bool {
        guard let me = currentUser?.id else { return false }
        return m.userId == me || isAdmin || (myRole(in: m.venueId)?.canEditProfile ?? false)
    }

    func deleteMoment(_ m: NoctMoment) {
        let ref = fdb.collection("moments").document(m.id)
        moments.removeAll { $0.id == m.id }
        Task {
            try? await ref.collection("full").document("img").delete()
            try? await ref.delete()
        }
    }

    func reportMoment(_ m: NoctMoment, reason: String) {
        reportUser(targetId: m.userId, reason: reason, details: "moment:\(m.id) venue:\(m.venueId)", messageText: m.caption)
        moments.removeAll { $0.id == m.id }
    }

    /// Kendi süresi dolmuş anlarımı sil (yer kaplamasın)
    func cleanupMyExpiredMoments() {
        guard let uid = currentUser?.id else { return }
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        Task {
            guard let s = try? await fdb.collection("moments").whereField("userId", isEqualTo: uid).getDocuments() else { return }
            for d in s.documents {
                guard let ts = (d.data()["timestamp"] as? Timestamp)?.dateValue(), ts < cutoff else { continue }
                try? await d.reference.collection("full").document("img").delete()
                try? await d.reference.delete()
            }
        }
    }
}

struct MomentVenue: Identifiable {
    let spot: NoctSpot
    let moments: [NoctMoment]
    var id: String { spot.id }
}

// MARK: - TAM BOY FOTOĞRAF ÖNBELLEĞİ
@MainActor
final class MomentImageStore: ObservableObject {
    static let shared = MomentImageStore()
    @Published var images: [String: String] = [:]
    private var loading: Set<String> = []

    func load(_ momentId: String) async {
        guard images[momentId] == nil, !loading.contains(momentId) else { return }
        loading.insert(momentId)
        if let d = try? await Firestore.firestore().collection("moments").document(momentId).collection("full").document("img").getDocument(),
           let img = d.data()?["img"] as? String {
            images[momentId] = img
        }
        loading.remove(momentId)
    }
    func remember(_ id: String, _ img: String) { images[id] = img }
}

// MARK: - HİKÂYE SATIRI (Bu Gece ekranının üstü)
struct MomentStoriesRow: View {
    @ObservedObject var manager: NoctManager
    let onOpen: (_ startId: String?) -> Void

    var body: some View {
        let venues = manager.momentVenues
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                Button(action: { onOpen(nil) }) {
                    VStack(spacing: 6) {
                        ZStack {
                            Circle().fill(LinearGradient(colors: [Color(red: 0.48, green: 0.36, blue: 1), Color(red: 1, green: 0.37, blue: 0.64)], startPoint: .topLeading, endPoint: .bottomTrailing))
                                .frame(width: 66, height: 66)
                            Image(systemName: "play.rectangle.on.rectangle.fill").font(.title2).foregroundColor(.white)
                        }
                        Text("Feed").font(.caption2).bold().foregroundColor(NoctTheme.text)
                    }
                }.buttonStyle(.plain)
                ForEach(venues) { v in
                    Button(action: { onOpen(v.moments.first?.id) }) {
                        VStack(spacing: 6) {
                            ProfileCircle(imgBase64: v.moments.first?.previewBase64 ?? v.spot.img, size: 60, fallbackIcon: "building.2.fill")
                                .padding(3)
                                .overlay(Circle().stroke(LinearGradient(colors: [Color(red: 0.48, green: 0.36, blue: 1), Color(red: 1, green: 0.37, blue: 0.64)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 3))
                            Text(v.spot.name).font(.caption2).foregroundColor(NoctTheme.text).lineLimit(1).frame(width: 70)
                        }
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal).padding(.vertical, 4)
        }
    }
}

// MARK: - TAM EKRAN ANLIKLAR (hikâye gibi: dokun ileri/geri, kendiliğinden geçer)
struct MomentFeedViewer: View {
    @Environment(\.noctInSheet) private var noctInSheet
    @ObservedObject var manager: NoctManager
    let moments: [NoctMoment]
    var startId: String? = nil
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var store = MomentImageStore.shared
    @State private var index = 0
    @State private var progress: CGFloat = 0
    @State private var paused = false
    @State private var pressStart: Date?
    @State private var waited: Double = 0
    @State private var pull: CGFloat = 0
    @State private var openSpot: NoctSpot?
    @State private var confirmDelete = false
    @State private var confirmBlock = false
    @State private var reported = false
    @State private var menuOpen = false
    private let duration: Double = 5
    private let step: Double = 0.05
    private let tick = Timer.publish(every: 0.05, on: .main, in: .common).autoconnect()

    private var current: NoctMoment? { moments.indices.contains(index) ? moments[index] : nil }
    private func full(_ m: NoctMoment) -> UIImage? {
        if let b = store.images[m.id] { return NoctImageCache.shared.image(for: b) }
        if let legacy = m.imgBase64 { return NoctImageCache.shared.image(for: legacy) }
        return nil
    }
    private func thumb(_ m: NoctMoment) -> UIImage? { m.thumbBase64.flatMap { NoctImageCache.shared.image(for: $0) } }
    private func spot(_ m: NoctMoment) -> NoctSpot? { manager.activeHotspots.first { $0.id == m.venueId } }
    private var ring: LinearGradient {
        LinearGradient(colors: [Color(red: 0.48, green: 0.36, blue: 1), Color(red: 0.75, green: 0.30, blue: 0.99), Color(red: 1, green: 0.37, blue: 0.64)],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let m = current {
                // Bulanık arka plan (fotoğrafın kendisi)
                GeometryReader { g in
                    if let ui = full(m) ?? thumb(m) {
                        Image(uiImage: ui).resizable().scaledToFill()
                            .frame(width: g.size.width, height: g.size.height).clipped()
                            .blur(radius: 50).overlay(Color.black.opacity(0.55))
                    }
                }
                .ignoresSafeArea()
                .animation(.easeInOut(duration: 0.3), value: index)

                VStack(spacing: 12) {
                    progressBars.padding(.top, 6)
                    header(m)
                    card(m)
                    footer(m)
                }
                .padding(.horizontal, 14)
                .padding(.bottom, 6)
                .offset(y: pull)
                .opacity(1 - Double(min(pull, 300)) / 500)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "camera.on.rectangle").font(.system(size: 44)).foregroundColor(NoctTheme.secondaryText)
                    Text("Nothing shared yet tonight").font(.headline).foregroundColor(NoctTheme.text)
                    Button("Close") { dismiss() }.bold().foregroundColor(NoctTheme.accent)
                }
            }
        }
        .statusBarHidden()
        .onAppear {
            if let s = startId, let i = moments.firstIndex(where: { $0.id == s }) { index = i }
            preload()
        }
        .onChange(of: index) { _, _ in progress = 0; waited = 0; reported = false; preload() }
        .onReceive(tick) { _ in advance() }
        .sheet(item: $openSpot) { s in NoctSheetWrap {
            VenueDetailView(manager: manager, spot: manager.activeHotspots.first(where: { $0.id == s.id }) ?? s, showAuthFlow: .constant(false))
                .presentationDetents([.fraction(0.85), .large])
        } }
        .confirmationDialog("", isPresented: $menuOpen) {
            if let m = current {
                if manager.canDeleteMoment(m) {
                    Button("Delete", role: .destructive) { confirmDelete = true }
                }
                if m.userId != manager.currentUser?.id {
                    Button("Report") { manager.reportMoment(m, reason: "Inappropriate photo"); reported = true }
                    if !m.isVenuePost {
                        Button("Block @\(m.username)", role: .destructive) { confirmBlock = true }
                    }
                }
            }
        }
        .confirmationDialog("Delete this photo?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let m = current { manager.deleteMoment(m) }; next() }
        }
        .confirmationDialog("Block this person?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) { if let m = current { manager.blockUser(m.userId) }; next() }
        }
    }

    // MARK: Zamanlayıcı
    private func advance() {
        guard let m = current, !paused, openSpot == nil, !confirmDelete, !confirmBlock, !menuOpen else { return }
        // Tam fotoğraf gelmeden süre başlamasın (en fazla 3 sn bekle)
        if full(m) == nil && waited < 3 { waited += step; return }
        progress += CGFloat(step / duration)
        if progress >= 1 { next() }
    }
    private func next() {
        if index < moments.count - 1 { index += 1 } else { dismiss() }
    }
    private func prev() {
        if index > 0 { index -= 1 } else { progress = 0 }
    }
    private func preload() {
        for i in [index, index + 1] where moments.indices.contains(i) {
            let m = moments[i]
            if m.thumbBase64 != nil { Task { await store.load(m.id) } }
        }
    }

    // MARK: Üst: ilerleme çubukları
    private var progressBars: some View {
        HStack(spacing: 4) {
            ForEach(moments.indices, id: \.self) { i in
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.25))
                        Capsule().fill(Color.white)
                            .frame(width: g.size.width * (i < index ? 1 : (i == index ? min(1, progress) : 0)))
                    }
                }
                .frame(height: 3)
            }
        }
    }

    // MARK: Başlık: mekân + menü + kapat
    private func header(_ m: NoctMoment) -> some View {
        let s = spot(m)
        return HStack(spacing: 10) {
            Button(action: { if let s = s { openSpot = s } }) {
                HStack(spacing: 10) {
                    ProfileCircle(imgBase64: s?.img ?? "", size: 36, fallbackIcon: "building.2.fill")
                        .padding(2).background(Circle().fill(ring))
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(m.venueName ?? s?.name ?? "").font(.noct(15, .heavy)).foregroundColor(.white).lineLimit(1)
                            Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).foregroundColor(.white.opacity(0.6))
                        }
                        HStack(spacing: 4) {
                            Image(systemName: m.isVenuePost ? "building.2.fill" : "checkmark.seal.fill").font(.system(size: 9))
                            Text(m.isVenuePost ? String(localized: "Venue post") : String(localized: "Shared from inside"))
                            Text("· \(m.timestamp.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))")
                        }
                        .font(.noct(11, .medium)).foregroundColor(.white.opacity(0.75)).lineLimit(1)
                    }
                }
            }.buttonStyle(.plain)
            Spacer(minLength: 4)
            if manager.canDeleteMoment(m) || m.userId != manager.currentUser?.id {
                Button(action: { menuOpen = true }) {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                        .frame(width: 36, height: 36).background(.ultraThinMaterial, in: Circle())
                }.buttonStyle(.plain)
            }
            Button(action: { dismiss() }) {
                Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                    .frame(width: 36, height: 36).background(.ultraThinMaterial, in: Circle())
            }.buttonStyle(.plain).opacity(noctInSheet ? 0 : 1).disabled(noctInSheet)
        }
    }

    // MARK: Ortada: çerçeveli fotoğraf kartı (dokun: sol geri, sağ ileri; basılı tut: durdur; aşağı çek: kapat)
    private func card(_ m: NoctMoment) -> some View {
        GeometryReader { g in
            ZStack {
                if let ui = full(m) {
                    Image(uiImage: ui).resizable().scaledToFill()
                } else if let t = thumb(m) {
                    Image(uiImage: t).resizable().scaledToFill().blur(radius: 6).overlay(ProgressView().tint(.white))
                } else {
                    NoctTheme.surface.overlay(ProgressView().tint(.white))
                }
            }
            .frame(width: g.size.width, height: g.size.height).clipped()
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(ring, lineWidth: 2.5))
            .shadow(color: .black.opacity(0.55), radius: 30, y: 12)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { v in
                        if pressStart == nil { pressStart = Date() }
                        paused = true
                        if v.translation.height > 0 && abs(v.translation.height) > abs(v.translation.width) { pull = v.translation.height }
                    }
                    .onEnded { v in
                        let quick = Date().timeIntervalSince(pressStart ?? Date()) < 0.3
                        pressStart = nil
                        paused = false
                        if v.translation.height > 120 { dismiss(); return }
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { pull = 0 }
                        let dx = v.translation.width, dy = v.translation.height
                        if abs(dx) > 50 && abs(dx) > abs(dy) { if dx < 0 { next() } else { prev() }; return }
                        if quick && abs(dx) < 12 && abs(dy) < 12 {
                            if v.location.x < g.size.width / 3 { prev() } else { next() }
                        }
                    }
            )
        }
        .aspectRatio(9 / 16, contentMode: .fit)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .id(m.id)
        .transition(.opacity)
    }

    // MARK: Alt: etkinlik, yazı, paylaşan
    private func footer(_ m: NoctMoment) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let e = m.eventTitle, !e.isEmpty {
                Label(e, systemImage: "music.note").font(.subheadline).bold().foregroundColor(.white)
                    .padding(.horizontal, 12).padding(.vertical, 6).background(.ultraThinMaterial, in: Capsule())
            }
            if let c = m.caption, !c.isEmpty {
                Text(c).font(.subheadline).foregroundColor(.white).lineLimit(3)
            }
            HStack {
                if !m.isVenuePost {
                    Text("@\(m.username)").font(.caption).bold().foregroundColor(.white.opacity(0.8))
                }
                if reported {
                    Text("Thanks, your report was sent.").font(.caption).foregroundColor(.green)
                }
                Spacer()
                if moments.count > 1 {
                    Text("\(index + 1)/\(moments.count)").font(.caption2).bold().foregroundColor(.white.opacity(0.6))
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
    }
}

struct MomentPage: View {
    @ObservedObject var manager: NoctManager
    let moment: NoctMoment
    let onVenue: (NoctSpot) -> Void
    @ObservedObject private var store = MomentImageStore.shared
    @State private var confirmDelete = false
    @State private var confirmBlock = false
    @State private var reported = false

    private var spot: NoctSpot? { manager.activeHotspots.first(where: { $0.id == moment.venueId }) }
    private var fullImage: UIImage? {
        if let b = store.images[moment.id] { return NoctImageCache.shared.image(for: b) }
        if let legacy = moment.imgBase64 { return NoctImageCache.shared.image(for: legacy) }
        return nil
    }
    private var thumbImage: UIImage? { moment.thumbBase64.flatMap { NoctImageCache.shared.image(for: $0) } }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let ui = fullImage {
                        Image(uiImage: ui).resizable().scaledToFill()
                    } else if let t = thumbImage {
                        Image(uiImage: t).resizable().scaledToFill().blur(radius: 6).overlay(ProgressView().tint(.white))
                    } else {
                        Color.black.overlay(ProgressView().tint(.white))
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height).clipped()

                LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                    .allowsHitTesting(false)

                VStack(alignment: .leading, spacing: 10) {
                    Button(action: { if let s = spot { onVenue(s) } }) {
                        HStack(spacing: 10) {
                            ProfileCircle(imgBase64: spot?.img ?? "", size: 38, fallbackIcon: "building.2.fill")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(moment.venueName ?? spot?.name ?? "").font(.headline).foregroundColor(.white)
                                HStack(spacing: 6) {
                                    if moment.isVenuePost {
                                        Label("Venue post", systemImage: "building.2.fill")
                                    } else {
                                        Label("Shared from inside", systemImage: "checkmark.seal.fill")
                                    }
                                    Text("· \(moment.timestamp.formatted(.relative(presentation: .named)))")
                                }.font(.caption2).foregroundColor(.white.opacity(0.85))
                            }
                            Image(systemName: "chevron.right").font(.caption).foregroundColor(.white.opacity(0.7))
                        }
                    }.buttonStyle(.plain)

                    if let e = moment.eventTitle, !e.isEmpty {
                        Label(e, systemImage: "music.note").font(.subheadline).bold().foregroundColor(NoctTheme.accent)
                    }
                    if let c = moment.caption, !c.isEmpty {
                        Text(c).font(.subheadline).foregroundColor(.white).lineLimit(4)
                    }
                    if !moment.isVenuePost {
                        Text("@\(moment.username)").font(.caption).bold().foregroundColor(.white.opacity(0.8))
                    }
                    if reported {
                        Text("Thanks, your report was sent.").font(.caption).foregroundColor(.green)
                    }
                }
                .padding(.horizontal, 18).padding(.bottom, max(geo.safeAreaInsets.bottom, 34) + 36)

                // Menü
                VStack {
                    HStack {
                        Menu {
                            if manager.canDeleteMoment(moment) {
                                Button("Delete", role: .destructive) { confirmDelete = true }
                            }
                            if moment.userId != manager.currentUser?.id {
                                Button("Report") { manager.reportMoment(moment, reason: "Inappropriate photo"); reported = true }
                                if !moment.isVenuePost {
                                    Button("Block @\(moment.username)", role: .destructive) { confirmBlock = true }
                                }
                            }
                        } label: {
                            Image(systemName: "ellipsis").font(.headline).foregroundColor(.white)
                                .padding(12).background(Color.black.opacity(0.4)).clipShape(Circle())
                        }
                        Spacer()
                    }
                    Spacer()
                }
                .padding(.leading, 16).padding(.top, max(geo.safeAreaInsets.top, 50) + 4)
            }
        }
        .task { if moment.thumbBase64 != nil { await store.load(moment.id) } }
        .confirmationDialog("Delete this photo?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { manager.deleteMoment(moment) }
        }
        .confirmationDialog("Block this person?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) { manager.blockUser(moment.userId) }
        }
    }
}

// MARK: - PAYLAŞ
struct ShareMomentSheetClassic: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    var asVenue: Bool = false
    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var pickerItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var caption = ""
    @State private var eventTitle: String?
    @State private var sending = false
    @State private var error: String?

    private var events: [NoctEvent] { spot.events.activeEvents.filter { !$0.cancelled && $0.startTime < manager.endOfTonight } }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 18).fill(NoctTheme.surface)
                        if let ui = image {
                            Image(uiImage: ui).resizable().scaledToFill()
                                .frame(maxWidth: .infinity).frame(height: 420).clipShape(RoundedRectangle(cornerRadius: 18))
                        } else {
                            VStack(spacing: 10) {
                                Image(systemName: "camera.fill").font(.system(size: 40)).foregroundColor(NoctTheme.secondaryText)
                                Text("Show everyone what it's like right now").font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                            }
                        }
                    }
                    .frame(height: 420)

                    HStack(spacing: 12) {
                        if UIImagePickerController.isSourceTypeAvailable(.camera) {
                            Button(action: { showCamera = true }) {
                                Label("Camera", systemImage: "camera").frame(maxWidth: .infinity).padding()
                                    .background(NoctTheme.surface).foregroundColor(NoctTheme.text).cornerRadius(14)
                            }.buttonStyle(.plain)
                        }
                        PhotosPicker(selection: $pickerItem, matching: .images) {
                            Label("Library", systemImage: "photo").frame(maxWidth: .infinity).padding()
                                .background(NoctTheme.surface).foregroundColor(NoctTheme.text).cornerRadius(14)
                        }
                    }

                    TextField("Say something about tonight...", text: $caption, axis: .vertical)
                        .lineLimit(1...4).padding().background(NoctTheme.surface).cornerRadius(14).foregroundColor(NoctTheme.text)

                    if !events.isEmpty {
                        Picker("Event", selection: $eventTitle) {
                            Text("No specific event").tag(String?.none)
                            ForEach(events) { e in Text(e.title).tag(Optional(e.title)) }
                        }.pickerStyle(.menu).tint(NoctTheme.accent)
                    }

                    Text(asVenue ? "Posted as \(spot.name). Visible to everyone for 24 hours." : "Only people checked in here can post. Visible to everyone for 24 hours.")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
                    if let e = error { Text(e).font(.caption).foregroundColor(.red) }

                    Button(action: send) {
                        HStack { Spacer(); if sending { ProgressView().tint(.white) } else { Text("Share").bold() }; Spacer() }
                            .padding().background(image == nil ? NoctTheme.surface : NoctTheme.accent).foregroundColor(.white).cornerRadius(16)
                    }.disabled(image == nil || sending).buttonStyle(.plain)
                }.padding()
            }
            .background(NoctTheme.bg.ignoresSafeArea())
            .navigationTitle(spot.name).navigationBarTitleDisplayMode(.inline)
            .onChange(of: pickerItem) { _, item in
                guard let item = item else { return }
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d) { image = ui }
                    pickerItem = nil
                }
            }
            .fullScreenCover(isPresented: $showCamera) {
                NoctCameraView(recipient: spot.name, captureOnly: true, allowLibrary: asVenue) { img, _, _ in image = img }
            }
        }
    }

    private func send() {
        guard let ui = image else { return }
        sending = true; error = nil
        Task {
            let e = await manager.postMoment(image: ui, caption: caption, spot: spot, asVenue: asVenue, eventTitle: eventTitle)
            sending = false
            if let e = e { error = e } else { HapticManager.shared.simpleSuccess(); dismiss() }
        }
    }
}
