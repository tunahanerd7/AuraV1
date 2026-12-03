import SwiftUI
import Combine
import FirebaseFirestore
import FirebaseAuth

// MARK: - SERİLER (turne, festival, parti serisi, sezon)
// Seriyi sanatçı / organizatör (ya da izinli menajer, ekip) oluşturur. Mekânlar oluşturamaz, kendi durağını onaylar.

enum NoctSeriesKind: String, CaseIterable, Identifiable {
    case tour, festival, partySeries, season
    var id: String { rawValue }
    var label: String {
        switch self {
        case .tour: return String(localized: "Tour")
        case .festival: return String(localized: "Festival")
        case .partySeries: return String(localized: "Party series")
        case .season: return String(localized: "Season")
        }
    }
    var icon: String {
        switch self {
        case .tour: return "point.3.connected.trianglepath.dotted"
        case .festival: return "tent.2.fill"
        case .partySeries: return "sparkles"
        case .season: return "calendar"
        }
    }
}

struct NoctSeries: Identifiable, Hashable {
    var id: String
    var ownerCreatorId: String
    var ownerName: String
    var title: String
    var kindRaw: String
    var poster: String
    var about: String
    var status: String          // draft / published
    var createdBy: String
    var createdAt: Date?
    init(id: String, data d: [String: Any]) {
        self.id = id
        ownerCreatorId = d["ownerCreatorId"] as? String ?? ""
        ownerName = d["ownerName"] as? String ?? ""
        title = d["title"] as? String ?? ""
        kindRaw = d["kind"] as? String ?? "tour"
        poster = d["poster"] as? String ?? ""
        about = d["about"] as? String ?? ""
        status = d["status"] as? String ?? "draft"
        createdBy = d["createdBy"] as? String ?? ""
        createdAt = noctDate(d["createdAt"])
    }
    var kind: NoctSeriesKind { NoctSeriesKind(rawValue: kindRaw) ?? .tour }
    var isPublished: Bool { status == "published" }
}

struct NoctSeriesStop: Identifiable, Hashable {
    var id: String
    var seriesId: String
    var type: String            // venue / external
    var venueId: String
    var venueName: String
    var city: String
    var countryCode: String
    var startAt: Date
    var endAt: Date
    var eventId: String
    var gigId: String
    var status: String          // pending / confirmed / declined / removed / cancelled / external
    var ticketURL: String
    init(id: String, seriesId: String, data d: [String: Any]) {
        self.id = id; self.seriesId = seriesId
        type = d["type"] as? String ?? "venue"
        venueId = d["venueId"] as? String ?? ""
        venueName = d["venueName"] as? String ?? ""
        city = d["city"] as? String ?? ""
        countryCode = d["countryCode"] as? String ?? ""
        startAt = noctDate(d["startAt"]) ?? .distantPast
        endAt = noctDate(d["endAt"]) ?? .distantPast
        eventId = d["eventId"] as? String ?? ""
        gigId = d["gigId"] as? String ?? ""
        status = d["status"] as? String ?? "pending"
        ticketURL = d["ticketURL"] as? String ?? ""
    }
    /// Herkese görünen durak: onaylı ya da Noct dışı
    var isPublic: Bool { status == "confirmed" || status == "external" }
    var statusLabel: String {
        switch status {
        case "pending": return String(localized: "Waiting for the venue")
        case "confirmed": return String(localized: "Confirmed")
        case "declined": return String(localized: "Declined by the venue")
        case "removed": return String(localized: "Removed by the venue")
        case "cancelled": return String(localized: "Cancelled")
        case "external": return String(localized: "Not on Noct")
        default: return status
        }
    }
    var statusColor: Color {
        switch status {
        case "pending": return .orange
        case "confirmed": return .green
        case "external": return TonightStyle.lilac
        default: return .red
        }
    }
}

// MARK: - Sanatçı / organizatör yetkileri (sahip, ekip, menajer)
extension NoctManager {
    func creatorRank(_ c: NoctCreator) -> Int {
        guard let u = currentUser?.id else { return 0 }
        if c.ownerId == u { return 5 }
        return VenueRole(rawValue: c.team?[u] ?? "")?.rank ?? 0
    }
    /// perm: "gigs" / "series" / "brands"
    func canRun(_ c: NoctCreator, _ perm: String) -> Bool {
        guard let u = currentUser?.id else { return false }
        return creatorRank(c) >= 2 || (c.delegates?[perm] ?? []).contains(u)
    }
    func canRunAny(_ c: NoctCreator) -> Bool { ["gigs", "series", "brands"].contains { canRun(c, $0) } }
    /// Kendim dışında yönetebildiğim profiller (ekip üyesi ya da menajer olarak)
    var otherRunnableCreators: [NoctCreator] {
        guard let me = currentUser?.id else { return [] }
        return creators.filter { $0.ownerId != me && canRunAny($0) }.sorted { $0.name < $1.name }
    }
    var creatorTeamInvites: [NoctCreator] {
        guard let me = currentUser?.id else { return [] }
        return creators.filter { ($0.invitedIds ?? []).contains(me) }
    }
}

// MARK: - MAĞAZA
final class SeriesStore: ObservableObject {
    static let shared = SeriesStore()
    @Published private(set) var published: [NoctSeries] = []
    @Published private(set) var byCreator: [String: [NoctSeries]] = [:]
    @Published private(set) var stops: [String: [NoctSeriesStop]] = [:]
    @Published private(set) var single: [String: NoctSeries] = [:]
    private var lastLoad: Date = .distantPast
    private var db: Firestore { Firestore.firestore() }

    func loadPublished(force: Bool = false) async {
        guard force || Date().timeIntervalSince(lastLoad) > 600 else { return }
        lastLoad = Date()
        if let s = try? await db.collection("series").whereField("status", isEqualTo: "published").limit(to: 300).getDocuments() {
            published = s.documents.map { NoctSeries(id: $0.documentID, data: $0.data()) }
        }
    }
    func loadFor(_ creatorId: String) async {
        if let s = try? await db.collection("series").whereField("ownerCreatorId", isEqualTo: creatorId).limit(to: 100).getDocuments() {
            byCreator[creatorId] = s.documents.map { NoctSeries(id: $0.documentID, data: $0.data()) }
                .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        }
    }
    func loadStops(_ sid: String) async {
        if let s = try? await db.collection("series").document(sid).collection("stops").getDocuments() {
            stops[sid] = s.documents.map { NoctSeriesStop(id: $0.documentID, seriesId: sid, data: $0.data()) }.sorted { $0.startAt < $1.startAt }
        }
    }
    func fetch(_ sid: String) async -> NoctSeries? {
        if let d = try? await db.collection("series").document(sid).getDocument(), let x = d.data() {
            let s = NoctSeries(id: sid, data: x); single[sid] = s; return s
        }
        return nil
    }
    func series(_ sid: String) -> NoctSeries? {
        single[sid] ?? published.first { $0.id == sid } ?? byCreator.values.flatMap { $0 }.first { $0.id == sid }
    }
    func forCreator(_ cid: String) -> [NoctSeries] { byCreator[cid] ?? published.filter { $0.ownerCreatorId == cid } }

    func save(id: String?, creator: NoctCreator, title: String, kind: NoctSeriesKind, about: String, poster: String?) async -> (String?, String?) {
        guard let me = Auth.auth().currentUser?.uid else { return (nil, String(localized: "Sign in first.")) }
        let t = NoctFilter.clean(String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)))
        guard !t.isEmpty else { return (nil, String(localized: "Add a name.")) }
        var data: [String: Any] = ["title": t, "kind": kind.rawValue, "about": NoctFilter.clean(String(about.prefix(600))),
                                   "ownerName": creator.name, "updatedAt": FieldValue.serverTimestamp()]
        if let p = poster { data["poster"] = p }
        do {
            if let id = id {
                try await db.collection("series").document(id).updateData(data)
                await loadFor(creator.id); _ = await fetch(id)
                return (id, nil)
            }
            let ref = db.collection("series").document()
            data["ownerCreatorId"] = creator.id; data["createdBy"] = me; data["status"] = "draft"; data["createdAt"] = FieldValue.serverTimestamp()
            try await ref.setData(data)
            await loadFor(creator.id); _ = await fetch(ref.documentID)
            return (ref.documentID, nil)
        } catch { return (nil, String(localized: "Not saved: \(error.localizedDescription)")) }
    }

    func setPublished(_ s: NoctSeries, _ on: Bool) async -> String? {
        do {
            try await db.collection("series").document(s.id).updateData(["status": on ? "published" : "draft"])
            await loadFor(s.ownerCreatorId); _ = await fetch(s.id); await loadPublished(force: true)
            return nil
        } catch { return String(localized: "Not saved: \(error.localizedDescription)") }
    }

    func delete(_ s: NoctSeries) async -> String? {
        do {
            let st = try await db.collection("series").document(s.id).collection("stops").getDocuments()
            for d in st.documents { try? await d.reference.delete() }
            try await db.collection("series").document(s.id).delete()
            byCreator[s.ownerCreatorId]?.removeAll { $0.id == s.id }
            published.removeAll { $0.id == s.id }
            return nil
        } catch { return String(localized: "Couldn't delete: \(error.localizedDescription)") }
    }

    /// Noct'taki mekâna durak: durak "bekliyor" kaydedilir ve mekâna mevcut etkinlik önerisi seri bilgisiyle gider
    func addVenueStop(manager: NoctManager, series s: NoctSeries, creator: NoctCreator, venue: NoctSpot,
                      start: Date, end: Date, ticket: String, price: String) async -> String? {
        guard let me = manager.currentUser?.id else { return String(localized: "Sign in first.") }
        let stopRef = db.collection("series").document(s.id).collection("stops").document()
        var g = GigRequest(creatorId: creator.id, creatorName: creator.name, ownerId: me, venueId: venue.id, venueName: venue.name,
                           title: s.title, startTime: start, endTime: end)
        g.desc = s.about
        g.category = s.kind == .festival ? "Festival" : "Concert"
        if !ticket.trimmingCharacters(in: .whitespaces).isEmpty { g.ticketURL = ticket.trimmingCharacters(in: .whitespaces) }
        if !price.trimmingCharacters(in: .whitespaces).isEmpty { g.priceText = price; g.entryType = "paid" }
        if !s.poster.isEmpty, s.poster.count < 380_000 { g.posterBase64 = s.poster }
        g.seriesId = s.id; g.seriesStopId = stopRef.documentID; g.seriesTitle = s.title
        do {
            try await stopRef.setData([
                "type": "venue", "venueId": venue.id, "venueName": venue.name, "city": venue.areaProvince.isEmpty ? venue.areaDistrict : venue.areaProvince,
                "countryCode": NoctCountry.code(lat: venue.lat, lon: venue.lon), "startAt": Timestamp(date: start), "endAt": Timestamp(date: end),
                "status": "pending", "gigId": g.id, "ticketURL": g.ticketURL ?? "", "createdBy": me, "createdAt": FieldValue.serverTimestamp()
            ])
        } catch { return String(localized: "Not saved: \(error.localizedDescription)") }
        if let e = await manager.submitGig(g) {
            try? await stopRef.delete()
            return e
        }
        await loadStops(s.id)
        return nil
    }

    /// Noct dışı durak (mekân Noct'ta yok ya da yurt dışında): onay gerekmez
    func addExternalStop(series s: NoctSeries, name: String, city: String, country: String, start: Date, end: Date, ticket: String) async -> String? {
        let n = name.trimmingCharacters(in: .whitespaces), c = city.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, !c.isEmpty else { return String(localized: "Add the place and the city.") }
        do {
            try await db.collection("series").document(s.id).collection("stops").document().setData([
                "type": "external", "venueName": NoctFilter.clean(String(n.prefix(80))), "city": String(c.prefix(60)), "countryCode": country,
                "startAt": Timestamp(date: start), "endAt": Timestamp(date: end), "status": "external",
                "ticketURL": String(ticket.trimmingCharacters(in: .whitespaces).prefix(300)),
                "createdBy": Auth.auth().currentUser?.uid ?? "", "createdAt": FieldValue.serverTimestamp()
            ])
            await loadStops(s.id)
            return nil
        } catch { return String(localized: "Not saved: \(error.localizedDescription)") }
    }

    /// Sahip durağı iptal eder (bekleyen öneri de geri çekilir)
    func cancelStop(manager: NoctManager, _ st: NoctSeriesStop) async {
        if st.type == "external" {
            try? await db.collection("series").document(st.seriesId).collection("stops").document(st.id).delete()
        } else {
            try? await db.collection("series").document(st.seriesId).collection("stops").document(st.id).updateData(["status": "cancelled"])
            if st.status == "pending", !st.gigId.isEmpty {
                try? await db.collection("businesses").document(st.venueId).collection("gigRequests").document(st.gigId).delete()
            } else if st.status == "confirmed" {
                manager.notify("seriesStopCancelled", ref: ["seriesId": st.seriesId, "stopId": st.id])
            }
        }
        await loadStops(st.seriesId)
    }
}

// MARK: - Mekân onay / ret: seri durağını güncelle
extension NoctManager {
    func markSeriesStop(_ g: GigRequest, status: String, eventId: String?) {
        guard let sid = g.seriesId, let stid = g.seriesStopId else { return }
        var data: [String: Any] = ["status": status, "decidedAt": FieldValue.serverTimestamp()]
        if let e = eventId { data["eventId"] = e }
        Firestore.firestore().collection("series").document(sid).collection("stops").document(stid).updateData(data) { [weak self] error in
            guard error == nil, status == "confirmed" else { return }
            Task { @MainActor [weak self] in self?.notify("seriesStop", ref: ["seriesId": sid, "stopId": stid, "venueId": g.venueId]) }
        }
    }
}

// MARK: - KARTTA KÜÇÜK SERİ ETİKETİ
struct NoctSeriesTag: View {
    let title: String
    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 9, weight: .bold))
            Text(verbatim: title).font(.noct(10, .heavy)).lineLimit(1)
        }
        .foregroundColor(.white)
        .padding(.horizontal, 7).padding(.vertical, 4)
        .background(Color.black.opacity(0.45), in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.25), lineWidth: 0.5))
        .accessibilityLabel(Text("Series: \(title)"))
    }
}

// MARK: - SERİ SAYFASI
struct SeriesPageView: View {
    @ObservedObject var manager: NoctManager
    let seriesId: String
    @ObservedObject private var store = SeriesStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var openEvent: FollowedEvent?
    @State private var openCreator: IdBox?
    @State private var loaded = false

    private var series: NoctSeries? { store.series(seriesId) }
    private var stops: [NoctSeriesStop] { (store.stops[seriesId] ?? []).filter(\.isPublic) }

    var body: some View {
        NoctPage(title: "", onClose: { dismiss() }) {
            if let s = series {
                header(s)
                BrandSealRow(keys: ["series:\(s.id)"])
                if !s.about.isEmpty {
                    Text(verbatim: s.about).font(.subheadline).foregroundColor(NoctTheme.text.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                }
                NoctListSection(title: "DATES", trailing: "\(stops.count)") {
                    if stops.isEmpty {
                        Text("No dates yet.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    ForEach(Array(stops.enumerated()), id: \.element.id) { i, st in
                        if i > 0 { NoctRowDivider(inset: 70) }
                        stopRow(st)
                    }
                }
                if let c = manager.creator(s.ownerCreatorId) {
                    let f = manager.isFollowingCreator(c.id)
                    Button(action: { manager.toggleFollowCreator(c.id) }) {
                        Label(f ? String(localized: "Following \(c.name)") : String(localized: "Follow \(c.name) for new dates"), systemImage: f ? "checkmark" : "bell.fill")
                            .font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 46)
                            .background(f ? AnyShapeStyle(NoctTheme.surface) : AnyShapeStyle(TonightStyle.grad), in: RoundedRectangle(cornerRadius: 14))
                            .foregroundColor(f ? NoctTheme.text : .white)
                    }.buttonStyle(.plain).disabled(manager.isGuest)
                }
            } else if loaded {
                NoctEmptyState(icon: "point.3.connected.trianglepath.dotted", title: "This series isn't available").padding(.top, 60)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 80)
            }
        }
        .task(id: seriesId) {
            if store.series(seriesId) == nil { _ = await store.fetch(seriesId) }
            await store.loadStops(seriesId)
            loaded = true
        }
        .sheet(item: $openEvent) { f in NoctSheetWrap {
            EventDetailModal(event: f.event, venueId: f.spot.id, featured: f.spot.isFeatured(f.event), onTicketTap: { manager.recordTicketClick(f.spot.id) }, manager: manager, spot: f.spot)
        } }
        .sheet(item: $openCreator) { c in NoctSheetWrap { CreatorProfileView(manager: manager, creatorId: c.id) } }
    }

    private func header(_ s: NoctSeries) -> some View {
        let all = stops
        let cities = Set(all.map { $0.city.lowercased() }.filter { !$0.isEmpty }).count
        return VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let ui = NoctImageCache.shared.image(for: s.poster), !s.poster.isEmpty {
                        Image(uiImage: ui).resizable().scaledToFill()
                    } else {
                        ZStack { TonightStyle.grad; Image(systemName: s.kind.icon).font(.system(size: 54, weight: .bold)).foregroundColor(.white.opacity(0.85)) }
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 300).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                BrandSealStack(keys: ["series:\(s.id)"], size: .large).padding(10)
            }
            HStack(spacing: 6) {
                Label(s.kind.label, systemImage: s.kind.icon).font(.noct(11, .heavy))
                    .padding(.horizontal, 9).padding(.vertical, 4).background(TonightStyle.grad, in: Capsule()).foregroundColor(.white)
                if let f = all.first, let l = all.last {
                    Text(verbatim: f.startAt.formatted(.dateTime.day().month(.abbreviated)) + (all.count > 1 ? " – " + l.startAt.formatted(.dateTime.day().month(.abbreviated).year()) : ""))
                        .font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                }
            }
            Text(verbatim: s.title).font(.noct(30, .black)).foregroundColor(NoctTheme.text)
            HStack(spacing: 10) {
                Button(action: { openCreator = IdBox(id: s.ownerCreatorId) }) {
                    HStack(spacing: 6) {
                        ProfileCircle(imgBase64: manager.creator(s.ownerCreatorId)?.img ?? "", size: 24, fallbackIcon: "music.mic")
                        Text(verbatim: s.ownerName).font(.subheadline.bold()).foregroundColor(NoctTheme.text)
                    }
                }.buttonStyle(.plain)
                Text("\(all.count) dates · \(cities) cities").font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
        }
    }

    private func stopRow(_ st: NoctSeriesStop) -> some View {
        let past = st.endAt < Date()
        let spot = manager.activeHotspots.first { $0.id == st.venueId }
        let ev = spot?.events.first { $0.id.uuidString == st.eventId }
        return Button(action: {
            if let sp = spot, let e = ev { openEvent = FollowedEvent(spot: sp, event: e) }
            else if let u = URL(string: st.ticketURL.hasPrefix("http") ? st.ticketURL : "https://" + st.ticketURL), !st.ticketURL.isEmpty { UIApplication.shared.open(u) }
        }) {
            HStack(spacing: 12) {
                VStack(spacing: 0) {
                    Text(verbatim: st.startAt.formatted(.dateTime.month(.abbreviated)).uppercased()).font(.noct(10, .heavy)).foregroundColor(TonightStyle.lilac)
                    Text(verbatim: st.startAt.formatted(.dateTime.day())).font(.noct(20, .black)).foregroundColor(NoctTheme.text)
                }
                .frame(width: 46, height: 50).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: st.venueName).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                    Text(verbatim: [st.city, st.countryCode == "TR" ? "" : st.countryCode].filter { !$0.isEmpty }.joined(separator: " · ") + " · " + st.startAt.formatted(.dateTime.hour().minute()))
                        .font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 6)
                if st.status == "external" {
                    Text("Not on Noct").font(.noct(10, .heavy)).foregroundColor(NoctTheme.secondaryText)
                        .padding(.horizontal, 8).padding(.vertical, 4).background(Color.white.opacity(0.06), in: Capsule())
                } else if ev != nil {
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
            .opacity(past ? 0.45 : 1)
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// MARK: - STÜDYO: seriler, marka işbirlikleri, ekip, menajer
struct CreatorStudioView: View {
    @ObservedObject var manager: NoctManager
    let creatorId: String
    @ObservedObject private var series = SeriesStore.shared
    @ObservedObject private var brands = BrandStore.shared
    @State private var editSeries: IdBox?
    @State private var newSeries = false
    @State private var newGig = false

    private var c: NoctCreator? { manager.creator(creatorId) }

    var body: some View {
        ScrollView {
            if let c = c {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) {
                        ProfileCircle(imgBase64: c.img ?? "", size: 60, fallbackIcon: c.kindIcon).padding(3).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2.5))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: c.name).font(.noct(24, .black)).foregroundColor(NoctTheme.text)
                            Text(verbatim: roleLine(c)).font(.subheadline).foregroundColor(TonightStyle.lilac)
                        }
                    }.padding(.top, 8)

                    if manager.canRun(c, "gigs") {
                        Button(action: { newGig = true }) {
                            Label("New event at a venue", systemImage: "plus").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 46)
                                .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.white)
                        }.buttonStyle(.plain)
                    }

                    if manager.creatorRank(c) < 5 && manager.canRun(c, "profile") {
                        NoctListSection(title: "PROFILE") {
                            NavigationLink(destination: ManagedArtistProfileView(manager: manager, artistId: c.id)) {
                                SettingsRow(icon: "person.crop.square.fill", tint: .pink, title: "Profile and photos", value: String(localized: "Photo, gallery, about, links"))
                            }.buttonStyle(.plain)
                        }
                    }
                    if manager.canRun(c, "insights") && !c.isManager {
                        NoctListSection(title: "STATISTICS") {
                            NavigationLink(destination: ArtistInsightsView(manager: manager, artistId: c.id)) {
                                SettingsRow(icon: "chart.bar.fill", tint: .green, title: "Statistics", value: String(localized: "Followers, events, brand seals"))
                            }.buttonStyle(.plain)
                        }
                    }

                    if manager.canRun(c, "series") {
                        NoctListSection(title: "SERIES", footer: "Tours, festivals and party series across venues and cities. Venues confirm their own dates.") {
                            let list = series.forCreator(c.id)
                            ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                                if i > 0 { NoctRowDivider(inset: 56) }
                                Button(action: { editSeries = IdBox(id: s.id) }) {
                                    SettingsRow(icon: s.kind.icon, tint: .purple, title: LocalizedStringKey(s.title),
                                                value: s.isPublished ? String(localized: "Published") : String(localized: "Draft"))
                                }.buttonStyle(.plain)
                            }
                            if !list.isEmpty { NoctRowDivider(inset: 56) }
                            Button(action: { newSeries = true }) {
                                SettingsRow(icon: "plus", tint: .pink, title: "New series")
                            }.buttonStyle(.plain)
                        }
                    }

                    if manager.canRun(c, "brands") {
                        NoctListSection(title: "BRANDS") {
                            NavigationLink(destination: BrandCollabsView(manager: manager, scope: .creator(c.id))) {
                                let n = brands.incoming("target").filter { $0.creatorId == c.id }.count
                                SettingsRow(icon: "seal.fill", tint: .orange, title: "Brand partnerships",
                                            value: n > 0 ? String(localized: "\(n) waiting") : "", alert: n > 0)
                            }.buttonStyle(.plain)
                        }
                    }

                    if c.hasTeam && manager.creatorRank(c) >= 3 {
                        NoctListSection(title: "TEAM", footer: "People who run this profile with their own Noct accounts.") {
                            NavigationLink(destination: CreatorTeamView(manager: manager, creatorId: c.id)) {
                                SettingsRow(icon: "person.3.fill", tint: .blue, title: "Team", value: "\(1 + (c.team?.count ?? 0))")
                            }.buttonStyle(.plain)
                        }
                    }

                    if c.isManager && manager.creatorRank(c) >= 3 {
                        NoctListSection(title: "ARTISTS I REPRESENT") {
                            NavigationLink(destination: ManagerRosterView(manager: manager, managerId: c.id)) {
                                SettingsRow(icon: "person.badge.key.fill", tint: .indigo, title: "Represented artists",
                                            value: "\(manager.creators.filter { ($0.managerIds ?? []).contains(c.id) }.count)")
                            }.buttonStyle(.plain)
                        }
                    } else if !c.isManager && manager.creatorRank(c) == 5 {
                        NoctListSection(title: "MANAGEMENT", footer: "A manager can send events, run series or approve brand partnerships for you. You choose what they can do.") {
                            NavigationLink(destination: ArtistRepsView(manager: manager, artistId: c.id)) {
                                SettingsRow(icon: "person.badge.key.fill", tint: .indigo, title: "Managers")
                            }.buttonStyle(.plain)
                        }
                    }
                }
                .padding(.horizontal).padding(.bottom, 40)
                .task {
                    await series.loadFor(c.id)
                    await brands.loadIfNeeded(); await brands.loadMine()
                    if manager.creatorRank(c) == 5 { await manager.refreshDelegates(artistId: c.id) }
                }
                .sheet(isPresented: $newSeries) { NoctSheetWrap { SeriesEditorView(manager: manager, creatorId: c.id, seriesId: nil) } }
                .sheet(item: $editSeries) { s in NoctSheetWrap { SeriesEditorView(manager: manager, creatorId: c.id, seriesId: s.id) } }
                .sheet(isPresented: $newGig) { NoctSheetWrap { CreateGigSheet(manager: manager, creator: c) } }
            } else {
                NoctEmptyState(icon: "music.mic", title: "Profile not found").padding(.top, 60)
            }
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    }

    private func roleLine(_ c: NoctCreator) -> String {
        let r = manager.creatorRank(c)
        if r == 5 { return c.kindLabel }
        if r >= 2 { return String(localized: "You're on the team · \(VenueRole(rawValue: c.team?[manager.currentUser?.id ?? ""] ?? "")?.title ?? "")") }
        return String(localized: "You manage this artist")
    }
}

// MARK: - SERİ DÜZENLEYİCİ
struct SeriesEditorView: View {
    @ObservedObject var manager: NoctManager
    let creatorId: String
    let seriesId: String?
    @ObservedObject private var store = SeriesStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var kind: NoctSeriesKind = .tour
    @State private var about = ""
    @State private var poster: String?
    @State private var savedId: String?
    @State private var saving = false
    @State private var error: String?
    @State private var addStop = false
    @State private var confirmDelete = false
    @State private var didLoad = false

    private var sid: String? { savedId ?? seriesId }
    private var series: NoctSeries? { sid.flatMap { store.series($0) } }
    private var creator: NoctCreator? { manager.creator(creatorId) }

    var body: some View {
        NoctPage(title: sid == nil ? "New series" : "Edit series", onClose: { dismiss() }) {
            NoctField(prompt: "Name (e.g. Summer Tour 2027)", text: $title, big: true)
            NoctFlowLayout {
                ForEach(NoctSeriesKind.allCases) { k in NoctChip(text: k.label, icon: k.icon, on: kind == k) { kind = k } }
            }
            NoctPosterField(poster: $poster, maxBytes: 300_000, hasExisting: !(series?.poster.isEmpty ?? true)) {
                if let s = series, let ui = NoctImageCache.shared.image(for: s.poster) { Image(uiImage: ui).resizable().scaledToFill() }
            }
            NoctField(prompt: "About this series", text: $about, multiline: true)
            if let e = error { Text(e).font(.caption).foregroundColor(.red) }
            Button(action: save) {
                Text(sid == nil ? "Create draft" : "Save").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 46)
                    .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.white)
            }.buttonStyle(.plain).disabled(saving)

            if let s = series {
                let stops = store.stops[s.id] ?? []
                NoctListSection(title: "DATES", trailing: "\(stops.count)",
                                footer: "Noct venues get a request and confirm their date. Places not on Noct show with their city and ticket link.") {
                    ForEach(Array(stops.enumerated()), id: \.element.id) { i, st in
                        if i > 0 { NoctRowDivider(inset: 14) }
                        HStack(spacing: 10) {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(verbatim: st.venueName).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                Text(verbatim: st.city + " · " + st.startAt.formatted(.dateTime.day().month(.abbreviated).hour().minute()))
                                    .font(.caption).foregroundColor(NoctTheme.secondaryText)
                            }
                            Spacer()
                            Text(verbatim: st.statusLabel).font(.noct(10, .heavy)).foregroundColor(st.statusColor)
                            if st.status == "pending" || st.status == "confirmed" || st.status == "external" {
                                Menu {
                                    Button(role: .destructive) { Task { await store.cancelStop(manager: manager, st) } } label: { Label("Cancel this date", systemImage: "xmark") }
                                } label: { Image(systemName: "ellipsis").frame(width: 30, height: 30).foregroundColor(NoctTheme.secondaryText) }
                            }
                        }.padding(.horizontal, 14).padding(.vertical, 10)
                    }
                    if !stops.isEmpty { NoctRowDivider(inset: 14) }
                    Button(action: { addStop = true }) {
                        SettingsRow(icon: "plus", tint: .pink, title: "Add a date")
                    }.buttonStyle(.plain)
                }

                Button(action: { Task { error = await store.setPublished(s, !s.isPublished) } }) {
                    Label(s.isPublished ? "Unpublish" : "Publish series", systemImage: s.isPublished ? "eye.slash" : "paperplane.fill")
                        .font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 46)
                        .background(s.isPublished ? AnyShapeStyle(NoctTheme.surface) : AnyShapeStyle(TonightStyle.grad), in: RoundedRectangle(cornerRadius: 14))
                        .foregroundColor(s.isPublished ? NoctTheme.text : .white)
                }.buttonStyle(.plain)
                Text("Only confirmed dates and dates not on Noct are shown on the series page.").font(.caption).foregroundColor(NoctTheme.secondaryText)

                Button(action: { confirmDelete = true }) {
                    Text("Delete series").font(.subheadline.bold()).foregroundColor(.red).frame(maxWidth: .infinity).frame(height: 44)
                }.buttonStyle(.plain)
            }
        }
        .task {
            guard !didLoad else { return }
            didLoad = true
            if let id = seriesId {
                if store.series(id) == nil { _ = await store.fetch(id) }
                if let s = store.series(id) { title = s.title; kind = s.kind; about = s.about }
                await store.loadStops(id)
            }
        }
        .sheet(isPresented: $addStop) { NoctSheetWrap {
            if let s = series, let c = creator { AddSeriesStopSheet(manager: manager, series: s, creator: c) }
        } }
        .noctSheet(isPresented: $confirmDelete) { close in
            NoctActionSheet(close: close, actions: [
                NoctSheetAction(icon: "trash.fill", title: "Delete series", subtitle: "Venues keep their events", destructive: true) {
                    Task { if let s = series { error = await store.delete(s); if error == nil { dismiss() } } }
                }
            ]) {
                Text("Delete this series?").font(.noct(22, .heavy)).foregroundColor(NoctTheme.text).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func save() {
        guard let c = creator else { return }
        saving = true
        Task {
            let r = await store.save(id: sid, creator: c, title: title, kind: kind, about: about, poster: poster)
            saving = false
            error = r.1
            if let id = r.0 { savedId = id; poster = nil; HapticManager.shared.simpleSuccess() }
        }
    }
}

// MARK: - DURAK EKLE
struct AddSeriesStopSheet: View {
    @ObservedObject var manager: NoctManager
    let series: NoctSeries
    let creator: NoctCreator
    @Environment(\.dismiss) private var dismiss
    @State private var onNoct = true
    @State private var q = ""
    @State private var venue: NoctSpot?
    @State private var start = AddEventSheet.defaultStart().addingTimeInterval(7 * 86400)
    @State private var end = AddEventSheet.defaultStart().addingTimeInterval(7 * 86400 + 4 * 3600)
    @State private var ticket = ""
    @State private var price = ""
    @State private var extName = ""
    @State private var extCity = ""
    @State private var extCountry = "TR"
    @State private var sending = false
    @State private var error: String?

    private var results: [NoctSpot] {
        let t = q.trimmingCharacters(in: .whitespaces)
        return Array(manager.activeHotspots.filter { $0.acceptsProposals
            && (t.isEmpty || $0.name.localizedCaseInsensitiveContains(t) || $0.areaProvince.localizedCaseInsensitiveContains(t) || $0.areaDistrict.localizedCaseInsensitiveContains(t)) }
            .sorted { $0.name < $1.name }.prefix(t.isEmpty ? 8 : 25))
    }

    var body: some View {
        NoctPage(title: "Add a date", subtitle: series.title, onClose: { dismiss() }) {
            HStack(spacing: 8) {
                NoctChip(text: String(localized: "Venue on Noct"), icon: "building.2.fill", on: onNoct) { onNoct = true }
                NoctChip(text: String(localized: "Not on Noct"), icon: "globe", on: !onNoct) { onNoct = false }
            }
            NoctWhenPicker(start: $start, end: $end)
            if onNoct {
                if let v = venue {
                    HStack(spacing: 12) {
                        ProfileCircle(imgBase64: v.img, size: 44, fallbackIcon: "building.2.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: v.name).font(.headline).foregroundColor(NoctTheme.text)
                            Text(verbatim: [v.areaDistrict, v.areaProvince].filter { !$0.isEmpty }.joined(separator: ", ")).font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                        Spacer()
                        Button("Change") { venue = nil }.font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                    }.padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                } else {
                    NoctSearchField(text: $q, prompt: "Search venues or cities")
                    VStack(spacing: 0) {
                        ForEach(results) { v in
                            Button(action: { venue = v }) {
                                HStack(spacing: 10) {
                                    ProfileCircle(imgBase64: v.img, size: 34, fallbackIcon: "building.2.fill")
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(verbatim: v.name).font(.subheadline.bold()).foregroundColor(NoctTheme.text)
                                        Text(verbatim: v.areaProvince).font(.caption2).foregroundColor(NoctTheme.secondaryText)
                                    }
                                    Spacer()
                                }.padding(.horizontal, 12).padding(.vertical, 8).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                }
                NoctField(prompt: "Ticket link (optional)", text: $ticket, icon: "ticket")
                NoctField(prompt: "Price (optional)", text: $price, icon: "creditcard")
                Text("The venue gets a request for this date. It shows on the series once they confirm.").font(.caption).foregroundColor(NoctTheme.secondaryText)
            } else {
                NoctField(prompt: "Place name", text: $extName, icon: "mappin")
                NoctField(prompt: "City", text: $extCity, icon: "building.columns")
                NoctFlowLayout {
                    ForEach(NoctCountry.common, id: \.0) { c in NoctChip(text: c.1, on: extCountry == c.0) { extCountry = c.0 } }
                }
                NoctField(prompt: "Ticket link (optional)", text: $ticket, icon: "ticket")
                Text("Shows on the series page as “Not on Noct” with the ticket link.").font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
            if let e = error { Text(e).font(.caption).foregroundColor(.red) }
            Button(action: send) {
                HStack { if sending { ProgressView().tint(.white) }; Text(onNoct ? "Send to venue" : "Add date").font(.subheadline.bold()) }
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.white)
                    .opacity(canSend ? 1 : 0.4)
            }.buttonStyle(.plain).disabled(!canSend)
        }
    }

    private var canSend: Bool { !sending && end > Date() && (onNoct ? venue != nil : !extName.isEmpty && !extCity.isEmpty) }

    private func send() {
        sending = true; error = nil
        Task {
            if onNoct, let v = venue {
                error = await SeriesStore.shared.addVenueStop(manager: manager, series: series, creator: creator, venue: v, start: start, end: end, ticket: ticket, price: price)
            } else {
                error = await SeriesStore.shared.addExternalStop(series: series, name: extName, city: extCity, country: extCountry, start: start, end: end, ticket: ticket)
            }
            sending = false
            if error == nil { HapticManager.shared.simpleSuccess(); dismiss() }
        }
    }
}

// MARK: - SANATÇI PROFİLİNDE SERİLER
struct CreatorSeriesStrip: View {
    @ObservedObject var manager: NoctManager
    let creatorId: String
    @ObservedObject private var store = SeriesStore.shared
    @State private var open: IdBox?
    var body: some View {
        let list = store.published.filter { $0.ownerCreatorId == creatorId }
        Group {
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("SERIES").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(list) { s in
                                Button(action: { open = IdBox(id: s.id) }) {
                                    ZStack(alignment: .bottomLeading) {
                                        Group {
                                            if let ui = NoctImageCache.shared.thumbnail(for: s.poster, side: 300), !s.poster.isEmpty { Image(uiImage: ui).resizable().scaledToFill() }
                                            else { TonightStyle.grad }
                                        }.frame(width: 150, height: 110).clipped()
                                        LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(verbatim: s.kind.label.uppercased()).font(.noct(9, .heavy)).foregroundColor(TonightStyle.lilac)
                                            Text(verbatim: s.title).font(.noct(14, .black)).foregroundColor(.white).lineLimit(2)
                                        }.padding(10)
                                    }
                                    .frame(width: 150, height: 110)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
        .task { await store.loadPublished() }
        .sheet(item: $open) { s in NoctSheetWrap { SeriesPageView(manager: manager, seriesId: s.id) } }
    }
}

// MARK: - ORGANİZATÖR / MENAJER EKİBİ
extension NoctManager {
    private func creatorTeamUpdate(_ cid: String, _ fields: [AnyHashable: Any]) async -> String? {
        do { try await Firestore.firestore().collection("creators").document(cid).updateData(fields); return nil }
        catch { return String(localized: "Not saved: \(error.localizedDescription)") }
    }
    func inviteCreatorTeam(_ c: NoctCreator, username raw: String, role: VenueRole) async -> String? {
        let mine = creatorRank(c)
        guard mine >= 3 else { return String(localized: "You can't add people to this team.") }
        guard role.rank < min(mine, 5) || mine >= 4 else { return String(localized: "You can only add roles below yours.") }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "@", with: "")
        guard !name.isEmpty else { return String(localized: "Enter a username.") }
        guard let s = try? await Firestore.firestore().collection("users").whereField("usernameLower", isEqualTo: name).limit(to: 1).getDocuments(),
              let doc = s.documents.first else { return String(localized: "No one is called @\(name).") }
        let uid = doc.documentID
        if uid == currentUser?.id { return String(localized: "That's you.") }
        if c.ownerId == uid || c.team?[uid] != nil { return String(localized: "@\(name) is already on the team.") }
        return await creatorTeamUpdate(c.id, [FieldPath(["teamInvites", uid]): role.rawValue, FieldPath(["invitedIds"]): FieldValue.arrayUnion([uid]),
                                              FieldPath(["teamChange"]): ["uid": uid]])
    }
    func cancelCreatorInvite(_ c: NoctCreator, uid: String) async -> String? {
        await creatorTeamUpdate(c.id, [FieldPath(["teamInvites", uid]): FieldValue.delete(), FieldPath(["invitedIds"]): FieldValue.arrayRemove([uid]),
                                       FieldPath(["teamChange"]): ["uid": uid]])
    }
    func removeCreatorMember(_ c: NoctCreator, uid: String) async -> String? {
        await creatorTeamUpdate(c.id, [FieldPath(["team", uid]): FieldValue.delete(), FieldPath(["teamIds"]): FieldValue.arrayRemove([uid]),
                                       FieldPath(["teamChange"]): ["uid": uid]])
    }
    func acceptCreatorInvite(_ c: NoctCreator) async -> String? {
        guard let uid = currentUser?.id, let r = c.teamInvites?[uid] else { return String(localized: "This invite is no longer valid.") }
        return await creatorTeamUpdate(c.id, [FieldPath(["team", uid]): r, FieldPath(["teamIds"]): FieldValue.arrayUnion([uid]),
                                              FieldPath(["teamInvites", uid]): FieldValue.delete(), FieldPath(["invitedIds"]): FieldValue.arrayRemove([uid]),
                                              FieldPath(["teamChange"]): ["uid": uid]])
    }
    func declineCreatorInvite(_ c: NoctCreator) async -> String? {
        guard let uid = currentUser?.id else { return nil }
        return await cancelCreatorInvite(c, uid: uid)
    }
    func leaveCreatorTeam(_ c: NoctCreator) async -> String? {
        guard let uid = currentUser?.id else { return nil }
        return await removeCreatorMember(c, uid: uid)
    }
}

struct CreatorTeamView: View {
    @ObservedObject var manager: NoctManager
    let creatorId: String
    @State private var users: [String: User] = [:]
    @State private var username = ""
    @State private var role: VenueRole = .events
    @State private var error: String?
    @State private var busy = false
    private var c: NoctCreator? { manager.creator(creatorId) }

    var body: some View {
        ScrollView {
            if let c = c {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Team").font(.noct(30, .black)).foregroundColor(NoctTheme.text).padding(.top, 8)
                    NoctListSection(title: "MEMBERS") {
                        member(c.ownerId, VenueRole.owner, removable: false)
                        ForEach((c.team ?? [:]).keys.sorted(), id: \.self) { uid in
                            NoctRowDivider(inset: 56)
                            member(uid, VenueRole(rawValue: c.team?[uid] ?? "") ?? .staff, removable: manager.creatorRank(c) >= 3)
                        }
                        ForEach((c.teamInvites ?? [:]).keys.sorted(), id: \.self) { uid in
                            NoctRowDivider(inset: 56)
                            HStack {
                                Text(verbatim: "@" + (users[uid]?.username ?? "…")).foregroundColor(NoctTheme.text)
                                Text("invited").font(.caption).foregroundColor(.orange)
                                Spacer()
                                Button("Cancel") { Task { error = await manager.cancelCreatorInvite(c, uid: uid) } }.font(.caption.bold()).foregroundColor(.red)
                            }.padding(.horizontal, 14).padding(.vertical, 12)
                        }
                    }
                    if manager.creatorRank(c) >= 3 {
                        NoctListSection(title: "INVITE") {
                            VStack(alignment: .leading, spacing: 10) {
                                NoctUserPicker(text: $username, prompt: "username", excludeIds: [c.ownerId] + Array((c.team ?? [:]).keys) + Array((c.teamInvites ?? [:]).keys))
                                NoctFlowLayout {
                                    ForEach([VenueRole.owner, .manager, .events], id: \.self) { r in
                                        NoctChip(text: r.title, icon: r.icon, on: role == r) { role = r }
                                    }
                                }
                                Button(action: {
                                    busy = true
                                    Task { error = await manager.inviteCreatorTeam(c, username: username, role: role); busy = false; if error == nil { username = ""; HapticManager.shared.simpleSuccess() } }
                                }) {
                                    Text("Send invite").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 42)
                                        .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 12)).foregroundColor(.white)
                                }.buttonStyle(.plain).disabled(busy || username.isEmpty)
                            }.padding(14)
                        }
                    }
                    if let e = error { Text(e).font(.caption).foregroundColor(.red) }
                }
                .padding(.horizontal).padding(.bottom, 40)
                .task(id: (c.teamIds ?? []).count + (c.invitedIds ?? []).count) {
                    users = await manager.fetchUsers([c.ownerId] + Array((c.team ?? [:]).keys) + Array((c.teamInvites ?? [:]).keys))
                }
            }
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    }

    private func member(_ uid: String, _ r: VenueRole, removable: Bool) -> some View {
        HStack(spacing: 12) {
            ProfileCircle(imgBase64: users[uid]?.profileImgBase64 ?? "", size: 34, fallbackIcon: "person.fill")
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "@" + (users[uid]?.username ?? "…")).font(.subheadline.bold()).foregroundColor(NoctTheme.text)
                Text(verbatim: r.title).font(.caption).foregroundColor(TonightStyle.lilac)
            }
            Spacer()
            if removable, let c = c, uid != c.ownerId, uid != manager.currentUser?.id {
                Button("Remove") { Task { error = await manager.removeCreatorMember(c, uid: uid) } }.font(.caption.bold()).foregroundColor(.red)
            }
        }.padding(.horizontal, 14).padding(.vertical, 10)
    }
}

// MARK: - MENAJER ↔ SANATÇI (temsil)
struct NoctRep: Identifiable, Hashable {
    var id: String              // menajer profilinin kimliği
    var artistId: String
    var managerName: String
    var managerOwnerId: String
    var status: String          // invited (menajer davet etti) / requested (sanatçı istedi) / active / ended
    var perms: [String: Bool]
    var gigs: Bool { perms["gigs"] == true }
    var series: Bool { perms["series"] == true }
    var brands: Bool { perms["brands"] == true }
    var invitedAt: Date?
    init(id: String, artistId: String, data d: [String: Any]) {
        self.id = id; self.artistId = artistId
        managerName = d["managerName"] as? String ?? ""
        managerOwnerId = d["managerOwnerId"] as? String ?? ""
        status = d["status"] as? String ?? "invited"
        let p = d["perms"] as? [String: Any] ?? [:]
        var m: [String: Bool] = [:]
        for k in noctRepPerms.map(\.0) { m[k] = p[k] as? Bool ?? false }
        perms = m
        invitedAt = noctDate(d["invitedAt"])
    }
}

/// Menajere verilebilecek izinler (sanatçı seçer; hepsi birden de verilebilir)
let noctRepPerms: [(String, LocalizedStringKey, String)] = [
    ("profile", "Edit my profile and photos", "person.crop.square.fill"),
    ("gigs", "Send events to venues for me and answer lineup invites", "calendar.badge.plus"),
    ("series", "Create and run series for me", "point.3.connected.trianglepath.dotted"),
    ("brands", "Approve and end brand partnerships for me", "seal.fill"),
    ("insights", "See my statistics", "chart.bar.fill")
]

/// İzin seçici: "Her şey" + tek tek izinler
struct RepPermsEditor: View {
    @Binding var perms: [String: Bool]
    var disabled: Bool = false
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: Binding(get: { noctRepPerms.allSatisfy { perms[$0.0] == true } },
                                 set: { on in for k in noctRepPerms.map(\.0) { perms[k] = on } })) {
                Label("Everything: my manager runs my Noct", systemImage: "star.fill").font(.subheadline.bold())
            }
            Divider().overlay(Color.white.opacity(0.08))
            ForEach(noctRepPerms, id: \.0) { p in
                Toggle(isOn: Binding(get: { perms[p.0] == true }, set: { perms[p.0] = $0 })) {
                    Label { Text(p.1).font(.subheadline) } icon: { Image(systemName: p.2).foregroundStyle(TonightStyle.grad) }
                }
            }
        }
        .disabled(disabled)
        .tint(TonightStyle.lilac)
    }
}

extension NoctManager {
    private var repsDb: Firestore { Firestore.firestore() }
    func fetchReps(artistId: String) async -> [NoctRep] {
        guard let s = try? await repsDb.collection("creators").document(artistId).collection("reps").getDocuments() else { return [] }
        return s.documents.map { NoctRep(id: $0.documentID, artistId: artistId, data: $0.data()) }
    }
    func fetchRep(artistId: String, managerId: String) async -> NoctRep? {
        guard let d = try? await repsDb.collection("creators").document(artistId).collection("reps").document(managerId).getDocument(), let x = d.data() else { return nil }
        return NoctRep(id: managerId, artistId: artistId, data: x)
    }
    /// Menajer bir sanatçıya temsil daveti gönderir (sanatçı kabul edene kadar hiçbir yetki yok)
    func inviteArtistToRepresent(manager m: NoctCreator, artist a: NoctCreator) async -> String? {
        guard let me = currentUser?.id, creatorRank(m) >= 3, m.isManager else { return String(localized: "Only a manager profile can do this.") }
        if a.isManager { return String(localized: "Pick an artist profile.") }
        do {
            try await repsDb.collection("creators").document(a.id).collection("reps").document(m.id).setData([
                "managerCreatorId": m.id, "managerName": m.name, "managerOwnerId": m.ownerId, "artistId": a.id, "status": "invited",
                "perms": Dictionary(uniqueKeysWithValues: noctRepPerms.map { ($0.0, false) }), "invitedBy": me, "invitedAt": FieldValue.serverTimestamp()
            ])
            try await repsDb.collection("creators").document(m.id).updateData(["repInvites": FieldValue.arrayUnion([a.id])])
            if let i = creators.firstIndex(where: { $0.id == m.id }) { creators[i].repInvites = (creators[i].repInvites ?? []) + [a.id] }
            notify("repInvite", ref: ["artistId": a.id, "managerId": m.id])
            return nil
        } catch { return String(localized: "Invite not sent: \(error.localizedDescription)") }
    }
    /// Sanatçı: daveti kabul et / izinleri değiştir
    func setRep(artistId: String, managerId: String, status: String, perms: [String: Bool]) async -> String? {
        guard let me = currentUser?.id else { return nil }
        do {
            var data: [String: Any] = ["status": status, "perms": perms]
            if status == "active" { data["acceptedAt"] = FieldValue.serverTimestamp() }
            if status == "ended" { data["endedAt"] = FieldValue.serverTimestamp(); data["endedBy"] = me }
            let wasInvite = (await fetchRep(artistId: artistId, managerId: managerId))?.status == "invited"
            try await repsDb.collection("creators").document(artistId).collection("reps").document(managerId).updateData(data)
            if status == "active" && wasInvite { _ = await serverCall("repAccepted", ref: ["artistId": artistId, "managerId": managerId]) }
            else { await refreshDelegates(artistId: artistId) }
            return nil
        } catch { return String(localized: "Not saved: \(error.localizedDescription)") }
    }
    /// Menajer temsili bırakır
    func endRepAsManager(artistId: String, managerId: String) async -> String? {
        guard let me = currentUser?.id else { return nil }
        do {
            try await repsDb.collection("creators").document(artistId).collection("reps").document(managerId)
                .updateData(["status": "ended", "endedAt": FieldValue.serverTimestamp(), "endedBy": me])
            try? await repsDb.collection("creators").document(managerId).updateData(["repInvites": FieldValue.arrayRemove([artistId])])
            _ = await serverCall("repSync", ref: ["artistId": artistId])
            return nil
        } catch { return String(localized: "Not saved: \(error.localizedDescription)") }
    }
    /// Aktif temsillerden izinli kişi listesini sunucu yeniden hesaplar (sanatçı ya da menajer tetikleyebilir)
    func refreshDelegates(artistId: String) async {
        _ = await serverCall("repSync", ref: ["artistId": artistId])
    }
    /// Sanatçı bir menajer profilini ekler; menajer kabul edince geçerli olur (karşılıklı onay)
    func requestManager(artist a: NoctCreator, manager m: NoctCreator, perms: [String: Bool]) async -> String? {
        guard let me = currentUser?.id, a.ownerId == me else { return String(localized: "Only the artist can do this.") }
        guard m.isManager else { return String(localized: "Pick a manager profile.") }
        let ref = repsDb.collection("creators").document(a.id).collection("reps").document(m.id)
        if let r = await fetchRep(artistId: a.id, managerId: m.id), r.status != "ended" { return String(localized: "This manager is already on your list.") }
        do {
            try await ref.setData([
                "managerCreatorId": m.id, "managerName": m.name, "managerOwnerId": m.ownerId, "artistId": a.id, "status": "requested",
                "perms": perms, "requestedBy": me, "requestedAt": FieldValue.serverTimestamp()
            ])
            let r = await serverCall("repRequest", ref: ["artistId": a.id, "managerId": m.id])
            if let e = r?["error"] as? String { return String(localized: String.LocalizationValue(e)) }
            return nil
        } catch { return String(localized: "Not sent: \(error.localizedDescription)") }
    }
    /// Menajer: sanatçının isteğini kabul / ret
    func answerManagerRequest(artistId: String, managerId: String, accept: Bool) async -> String? {
        guard let me = currentUser?.id else { return nil }
        do {
            var data: [String: Any] = ["status": accept ? "active" : "ended"]
            if accept { data["acceptedAt"] = FieldValue.serverTimestamp() } else { data["endedAt"] = FieldValue.serverTimestamp(); data["endedBy"] = me }
            try await repsDb.collection("creators").document(artistId).collection("reps").document(managerId).updateData(data)
            if accept { _ = await serverCall("repAccepted", ref: ["artistId": artistId, "managerId": managerId]) }
            return nil
        } catch { return String(localized: "Not saved: \(error.localizedDescription)") }
    }
}

/// Sanatçı: menajer davetleri ve izinler
struct ArtistRepsView: View {
    @ObservedObject var manager: NoctManager
    let artistId: String
    @State private var reps: [NoctRep] = []
    @State private var error: String?
    @State private var loaded = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Managers").font(.noct(30, .black)).foregroundColor(NoctTheme.text).padding(.top, 8)
                Text("Managers ask to represent you. Nothing changes until you accept, and you choose exactly what they can do. Everything they do shows as “by your manager”.")
                    .font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                let live = reps.filter { $0.status != "ended" }
                if loaded && live.isEmpty {
                    NoctEmptyState(icon: "person.badge.key", title: "No managers", text: "Add your manager below, or accept an invite when a manager sends one.").padding(.top, 20)
                }
                ForEach(live) { r in RepCard(rep: r) { st, perms in
                    Task { error = await manager.setRep(artistId: artistId, managerId: r.id, status: st, perms: perms); await reload() }
                } }
                if let e = error { Text(e).font(.caption).foregroundColor(.red) }
                AddManagerBox(manager: manager, artistId: artistId, existing: Set(live.map(\.id))) { await reload() }
            }
            .padding(.horizontal).padding(.bottom, 40)
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .task { await reload() }
    }
    private func reload() async { reps = await manager.fetchReps(artistId: artistId); loaded = true }
}

private struct RepCard: View {
    let rep: NoctRep
    let onSave: (String, [String: Bool]) -> Void
    @State private var perms: [String: Bool] = [:]
    @State private var didInit = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "person.badge.key.fill").foregroundStyle(TonightStyle.grad)
                Text(verbatim: rep.managerName).font(.headline).foregroundColor(NoctTheme.text)
                Spacer()
                Text(rep.status == "invited" ? "Invite" : (rep.status == "requested" ? "Waiting for the manager" : "Active"))
                    .font(.caption.bold()).foregroundColor(rep.status == "active" ? .green : .orange)
            }
            RepPermsEditor(perms: $perms, disabled: rep.status == "requested")
            HStack(spacing: 8) {
                if rep.status != "requested" {
                    Button(action: { onSave("active", perms) }) {
                        Text(rep.status == "invited" ? "Accept" : "Save").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 40)
                            .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 12)).foregroundColor(.white)
                    }.buttonStyle(.plain)
                }
                Button(action: { onSave("ended", perms) }) {
                    Text(rep.status == "invited" ? "Decline" : (rep.status == "requested" ? "Cancel request" : "End")).font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 40)
                        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 12)).foregroundColor(.red)
                }.buttonStyle(.plain)
            }
        }
        .tint(TonightStyle.lilac).foregroundColor(NoctTheme.text)
        .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18))
        .onAppear { if !didInit { didInit = true; perms = rep.perms } }
    }
}

/// Menajer: temsil ettiğim sanatçılar + davet
struct ManagerRosterView: View {
    @ObservedObject var manager: NoctManager
    let managerId: String
    @State private var q = ""
    @State private var reps: [String: NoctRep] = [:]
    @State private var error: String?
    @State private var studio: IdBox?

    private var m: NoctCreator? { manager.creator(managerId) }
    private var candidates: [NoctCreator] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return [] }
        return Array(manager.creators.filter { !$0.isManager && $0.id != managerId && $0.name.localizedCaseInsensitiveContains(t) }.prefix(15))
    }

    var body: some View {
        ScrollView {
            if let m = m {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Represented artists").font(.noct(30, .black)).foregroundColor(NoctTheme.text).padding(.top, 8)
                    let ids = Array(Set((m.repInvites ?? []) + manager.creators.filter { ($0.managerIds ?? []).contains(m.id) }.map(\.id)))
                    NoctListSection(title: "ARTISTS") {
                        if ids.isEmpty { Text("No artists yet. Search below and send an invite.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(14) }
                        ForEach(Array(ids.sorted().enumerated()), id: \.element) { i, aid in
                            if i > 0 { NoctRowDivider(inset: 56) }
                            let a = manager.creator(aid)
                            let r = reps[aid]
                            Button(action: { if r?.status == "active" { studio = IdBox(id: aid) } }) {
                                HStack(spacing: 12) {
                                    ProfileCircle(imgBase64: a?.img ?? "", size: 34, fallbackIcon: "music.mic")
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(verbatim: a?.name ?? "…").font(.subheadline.bold()).foregroundColor(NoctTheme.text)
                                        Text(verbatim: repLine(r)).font(.caption).foregroundColor(r?.status == "active" ? .green : .orange)
                                    }
                                    Spacer()
                                    if r?.status == "active" { Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText) }
                                    else if r?.status == "requested" {
                                        Button("Decline") { Task { error = await manager.answerManagerRequest(artistId: aid, managerId: m.id, accept: false); await load(m) } }
                                            .font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                                        Button("Accept") { Task { error = await manager.answerManagerRequest(artistId: aid, managerId: m.id, accept: true); await load(m) } }
                                            .font(.caption.bold()).foregroundColor(.white).padding(.horizontal, 10).frame(height: 28).background(TonightStyle.grad, in: Capsule())
                                    }
                                    else if r?.status == "ended" || r == nil {
                                        Button("Remove") { Task { error = await manager.endRepAsManager(artistId: aid, managerId: m.id); await load(m) } }
                                            .font(.caption.bold()).foregroundColor(.red)
                                    }
                                }.padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                    NoctListSection(title: "INVITE AN ARTIST") {
                        VStack(alignment: .leading, spacing: 8) {
                            NoctSearchField(text: $q, prompt: "Artist name")
                            ForEach(candidates) { a in
                                HStack {
                                    ProfileCircle(imgBase64: a.img ?? "", size: 30, fallbackIcon: a.kindIcon)
                                    Text(verbatim: a.name).foregroundColor(NoctTheme.text)
                                    Spacer()
                                    Button("Invite") { Task { error = await manager.inviteArtistToRepresent(manager: m, artist: a); if error == nil { q = ""; await load(m) } } }
                                        .font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                                }
                            }
                        }.padding(14)
                    }
                    if let e = error { Text(e).font(.caption).foregroundColor(.red) }
                }
                .padding(.horizontal).padding(.bottom, 40)
                .task { await load(m) }
            }
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $studio) { s in CreatorStudioView(manager: manager, creatorId: s.id) }
    }

    private func repLine(_ r: NoctRep?) -> String {
        guard let r = r else { return String(localized: "Invite sent") }
        switch r.status {
        case "active":
            let names = ["profile": String(localized: "profile"), "gigs": String(localized: "events"), "series": String(localized: "series"),
                         "brands": String(localized: "brands"), "insights": String(localized: "statistics")]
            let p = noctRepPerms.map(\.0).filter { r.perms[$0] == true }.compactMap { names[$0] }
            return p.isEmpty ? String(localized: "Active · no permissions yet") : String(localized: "Active · \(p.joined(separator: ", "))")
        case "ended": return String(localized: "Ended")
        case "requested": return String(localized: "Wants you as their manager")
        default: return String(localized: "Waiting for the artist")
        }
    }
    private func load(_ m: NoctCreator) async {
        var out: [String: NoctRep] = [:]
        let ids = Set((m.repInvites ?? []) + manager.creators.filter { ($0.managerIds ?? []).contains(m.id) }.map(\.id))
        for aid in ids { if let r = await manager.fetchRep(artistId: aid, managerId: m.id) { out[aid] = r } }
        reps = out
    }
}

extension IdBox: Hashable {
    static func == (a: IdBox, b: IdBox) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}


/// Sanatçı: menajerini kendisi ekler (menajer kabul edince geçerli olur)
private struct AddManagerBox: View {
    @ObservedObject var manager: NoctManager
    let artistId: String
    let existing: Set<String>
    let reload: () async -> Void
    @State private var q = ""
    @State private var picked: NoctCreator?
    @State private var perms: [String: Bool] = ["profile": true, "gigs": true, "series": true, "brands": false, "insights": true]
    @State private var sending = false
    @State private var error: String?

    private var results: [NoctCreator] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return [] }
        return Array(manager.creators.filter { $0.isManager && !existing.contains($0.id) && $0.name.localizedCaseInsensitiveContains(t) }.prefix(12))
    }

    var body: some View {
        NoctListSection(title: "ADD YOUR MANAGER", footer: "Your manager gets a request and has to accept. You can change what they can do any time.") {
            VStack(alignment: .leading, spacing: 10) {
                if let m = picked {
                    HStack(spacing: 10) {
                        ProfileCircle(imgBase64: m.img ?? "", size: 36, fallbackIcon: m.kindIcon)
                        Text(verbatim: m.name).font(.headline).foregroundColor(NoctTheme.text)
                        Spacer()
                        Button("Change") { picked = nil }.font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                    }
                    RepPermsEditor(perms: $perms)
                    Button(action: send) {
                        Text("Send request").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 42)
                            .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 12)).foregroundColor(.white)
                    }.buttonStyle(.plain).disabled(sending)
                } else {
                    NoctSearchField(text: $q, prompt: "Manager name")
                    ForEach(results) { m in
                        Button(action: { picked = m; q = "" }) {
                            HStack(spacing: 10) {
                                ProfileCircle(imgBase64: m.img ?? "", size: 30, fallbackIcon: m.kindIcon)
                                Text(verbatim: m.name).foregroundColor(NoctTheme.text)
                                Spacer()
                                Image(systemName: "plus.circle.fill").foregroundStyle(TonightStyle.grad)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if q.trimmingCharacters(in: .whitespaces).count >= 2 && results.isEmpty {
                        Text("No manager profile with this name. Your manager can apply as “Artist manager” in Settings.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                }
                if let e = error { Text(verbatim: e).font(.caption).foregroundColor(.red) }
            }
            .tint(TonightStyle.lilac).foregroundColor(NoctTheme.text)
            .padding(14)
        }
    }

    private func send() {
        guard let m = picked, let a = manager.creator(artistId) else { return }
        sending = true; error = nil
        Task {
            error = await manager.requestManager(artist: a, manager: m, perms: perms)
            sending = false
            if error == nil { picked = nil; HapticManager.shared.simpleSuccess(); await reload() }
        }
    }
}
