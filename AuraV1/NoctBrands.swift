import SwiftUI
import Combine
import FirebaseFirestore
import FirebaseAuth

// MARK: - MARKA DESTEKLERİ
// Doğrulanmış marka profilleri (brands) + iki tarafın onayladığı tarihli bağlantılar (brandLinks).
// Damga yalnızca: bağlantı aktif + bugün tarih aralığında + marka doğrulanmış ve aktif + logo var + ülke kuralı izin veriyor.

// MARK: Yardımcılar (Firestore sözlüğünden okuma)
func noctDate(_ v: Any?) -> Date? {
    if let t = v as? Timestamp { return t.dateValue() }
    if let d = v as? Date { return d }
    if let s = v as? String { return ISO8601DateFormatter().date(from: s) }
    if let n = v as? Double { return Date(timeIntervalSince1970: n / 1000) }
    return nil
}

/// Ülke kodu (iki harf). Şimdilik sadece Türkiye sınırları kutusu; bilinmiyorsa boş.
enum NoctCountry {
    static func code(lat: Double, lon: Double) -> String {
        if lat == 0 && lon == 0 { return "" }
        return (lat >= 35.8 && lat <= 42.2 && lon >= 25.6 && lon <= 44.9) ? "TR" : "XX"
    }
    /// İzleyenin bölgesi: cihaz bölgesi ya da saat dilimi Türkiye ise TR
    static var viewer: String {
        if Locale.current.region?.identifier == "TR" || TimeZone.current.identifier == "Europe/Istanbul" { return "TR" }
        return Locale.current.region?.identifier ?? ""
    }
    static let common: [(String, String)] = [("TR", "Türkiye"), ("DE", "Deutschland"), ("GB", "United Kingdom"), ("NL", "Nederland"),
                                             ("FR", "France"), ("ES", "España"), ("IT", "Italia"), ("GR", "Ελλάδα"), ("US", "United States")]
}

// MARK: Bağlantı türleri
enum BrandLinkKind: String, CaseIterable, Identifiable {
    // artistPartner = sanatçının sponsoru (marka sanatçıyı destekler) · artistAmbassador = marka elçisi (sanatçı markayı temsil eder)
    // venuePartner = mekânın resmî partneri (ör. resmî kahve / içecek / telekom partneri)
    case eventSponsor, eventSupport, venuePartner, artistPartner, artistAmbassador, seriesSponsor, seriesSupport
    var id: String { rawValue }
    var targetType: String {
        switch self {
        case .eventSponsor, .eventSupport: return "event"
        case .venuePartner: return "venue"
        case .artistPartner, .artistAmbassador: return "artist"
        case .seriesSponsor, .seriesSupport: return "series"
        }
    }
    /// Rozetteki tür (detayda ve listelerde)
    var label: String {
        switch self {
        case .eventSponsor, .seriesSponsor: return String(localized: "Official sponsor")
        case .eventSupport: return String(localized: "Event support")
        case .venuePartner: return String(localized: "Official partner")
        case .artistPartner: return String(localized: "Sponsor")
        case .artistAmbassador: return String(localized: "Brand ambassador")
        case .seriesSupport: return String(localized: "Series support")
        }
    }
    /// Damga halkası (büyük boy) ve kurdele (orta boy)
    var ringText: String {
        switch self {
        case .eventSponsor, .seriesSponsor: return String(localized: "OFFICIAL SPONSOR")
        case .eventSupport: return String(localized: "EVENT SUPPORT")
        case .venuePartner: return String(localized: "OFFICIAL PARTNER")
        case .artistPartner: return String(localized: "SPONSOR")
        case .artistAmbassador: return String(localized: "BRAND AMBASSADOR")
        case .seriesSupport: return String(localized: "SERIES SUPPORT")
        }
    }
    var ribbon: String {
        switch self {
        case .eventSponsor, .seriesSponsor: return String(localized: "Sponsor")
        case .venuePartner, .artistPartner, .artistAmbassador: return String(localized: "Partner")
        case .eventSupport, .seriesSupport: return String(localized: "Support")
        }
    }
    /// "Efes — Bu etkinliğin resmî sponsoru"
    var sentence: String {
        switch self {
        case .eventSponsor: return String(localized: "Official sponsor of this event")
        case .eventSupport: return String(localized: "Supports this event")
        case .venuePartner: return String(localized: "Official partner of this venue")
        case .artistPartner: return String(localized: "Sponsors this artist")
        case .artistAmbassador: return String(localized: "This artist is the brand's ambassador")
        case .seriesSponsor: return String(localized: "Official sponsor of this series")
        case .seriesSupport: return String(localized: "Supports this series")
        }
    }
    var priority: Int {
        switch self {
        case .eventSponsor, .seriesSponsor: return 0
        case .venuePartner, .artistPartner, .artistAmbassador: return 1
        case .eventSupport, .seriesSupport: return 2
        }
    }
    static func kinds(for targetType: String) -> [BrandLinkKind] { allCases.filter { $0.targetType == targetType } }
}

// MARK: Modeller
struct NoctBrand: Identifiable, Hashable {
    static func == (a: NoctBrand, b: NoctBrand) -> Bool {
        a.id == b.id && a.name == b.name && a.logo.count == b.logo.count && a.logoBg == b.logoBg && a.logoShape == b.logoShape
            && a.status == b.status && a.verified == b.verified && a.managerIds == b.managerIds && a.ownerIds == b.ownerIds
            && a.inviteIds == b.inviteIds && a.tagline == b.tagline && a.about == b.about && a.cover.count == b.cover.count
            && a.website == b.website && a.instagram == b.instagram && a.sector == b.sector
            && (a.changeRequest?["at"] as? Timestamp) == (b.changeRequest?["at"] as? Timestamp)
    }
    func hash(into h: inout Hasher) { h.combine(id) }

    var id: String
    var name: String
    var logo: String
    var logoBg: String          // "light" / "dark"
    var about: String
    var website: String
    var instagram: String
    var sector: String
    var verified: Bool
    var status: String          // active / suspended
    var managerIds: [String]
    var tagline: String
    var cover: String           // kapak görseli (base64 JPEG)
    var founderCreatorIds: [String]   // sanatçının kendi markası (profilde "Markaları")
    var ownerIds: [String]            // marka sahipleri (ekibi ve markayı yönetir)
    var logoShape: String             // "round" (yuvarlak damga) / "wide" (dikdörtgen pul)
    var changeRequest: [String: Any]? // logo / sektör değişikliği: Noct onaylayınca geçer
    var inviteIds: [String]           // ekibe davet edilenler
    var inviteRoles: [String: String]
    var memberRoles: [String: String]     // ekipteki görev: owner / marketing / partnerships / agency / employee / other

    init(id: String, data d: [String: Any]) {
        self.id = id
        tagline = d["tagline"] as? String ?? ""
        founderCreatorIds = d["founderCreatorIds"] as? [String] ?? []
        ownerIds = d["ownerIds"] as? [String] ?? []
        logoShape = d["logoShape"] as? String ?? "round"
        changeRequest = d["changeRequest"] as? [String: Any]
        inviteIds = d["inviteIds"] as? [String] ?? []
        inviteRoles = d["inviteRoles"] as? [String: String] ?? [:]
        memberRoles = d["memberRoles"] as? [String: String] ?? [:]
        cover = d["cover"] as? String ?? ""
        name = d["name"] as? String ?? ""
        logo = d["logo"] as? String ?? ""
        logoBg = d["logoBg"] as? String ?? "light"
        about = d["about"] as? String ?? ""
        website = d["website"] as? String ?? ""
        instagram = d["instagram"] as? String ?? ""
        sector = d["sector"] as? String ?? ""
        verified = d["verified"] as? Bool ?? false
        status = d["status"] as? String ?? "active"
        managerIds = d["managerIds"] as? [String] ?? []
    }
    var isLive: Bool { verified && status == "active" && !logo.isEmpty }
    /// Sahipler (eski markalarda ilk yönetici sahip sayılır)
    var owners: [String] {
        let o = ownerIds.filter { managerIds.contains($0) }
        return o.isEmpty ? Array(managerIds.prefix(1)) : o
    }
    func isOwner(_ uid: String?) -> Bool { uid.map { owners.contains($0) } ?? false }
    /// Markanın sahibi/kurucusu mu (görevi "Sahibi ya da kurucusu"; görev yazılmamışsa sahip olması yeterli)
    func isFounderOwner(_ uid: String) -> Bool {
        guard isOwner(uid) else { return false }
        if let r = memberRoles[uid] { return r == "owner" }
        return true
    }
    /// Ekipteki görevinin adı (sahipse her zaman "Sahibi ya da kurucusu")
    func roleLabel(_ uid: String) -> String {
        if isOwner(uid) { return NoctBrand.roleName("owner") }
        return memberRoles[uid].map { NoctBrand.roleName($0) } ?? String(localized: "Brand manager")
    }
    static func roleName(_ key: String) -> String {
        CreatorApplySheet.brandRoles.first { $0.0 == key }?.1 ?? String(localized: "Brand manager")
    }
    var sectorLabel: String {
        switch sector {
        case "alcohol": return String(localized: "Alcoholic drinks")
        case "tobacco": return String(localized: "Tobacco")
        case "betting": return String(localized: "Betting")
        case "": return ""
        default: return sector
        }
    }
}

struct NoctBrandApproval: Hashable { var by: String; var at: Date }

struct NoctBrandLink: Identifiable, Hashable {
    var id: String
    var brandId: String
    var brandName: String
    var kindRaw: String
    var targetType: String
    var targetKey: String
    var targetName: String
    var venueId: String
    var eventId: String
    var creatorId: String
    var seriesId: String
    var startAt: Date
    var endAt: Date
    var status: String          // pending / active / rejected / ended / expired / hidden
    var createdSide: String     // brand / target
    var createdBy: String
    var createdAt: Date?
    var brandApproval: NoctBrandApproval?
    var targetApproval: NoctBrandApproval?
    var endedBy: String
    var endedAt: Date?
    var endReason: String
    var note: String
    var countryCode: String
    var partyIds: [String]
    var shareStats: Bool        // partner sayılarını markayla paylaşıyor mu

    init(id: String, data d: [String: Any]) {
        self.id = id
        shareStats = d["shareStats"] as? Bool ?? false
        brandId = d["brandId"] as? String ?? ""
        brandName = d["brandName"] as? String ?? ""
        kindRaw = d["kind"] as? String ?? ""
        targetType = d["targetType"] as? String ?? ""
        targetKey = d["targetKey"] as? String ?? ""
        targetName = d["targetName"] as? String ?? ""
        venueId = d["venueId"] as? String ?? ""
        eventId = d["eventId"] as? String ?? ""
        creatorId = d["creatorId"] as? String ?? ""
        seriesId = d["seriesId"] as? String ?? ""
        startAt = noctDate(d["startAt"]) ?? .distantPast
        endAt = noctDate(d["endAt"]) ?? .distantPast
        status = d["status"] as? String ?? "pending"
        createdSide = d["createdSide"] as? String ?? "brand"
        createdBy = d["createdBy"] as? String ?? ""
        createdAt = noctDate(d["createdAt"])
        func appr(_ k: String) -> NoctBrandApproval? {
            guard let m = d[k] as? [String: Any], let by = m["by"] as? String, let at = noctDate(m["at"]) else { return nil }
            return NoctBrandApproval(by: by, at: at)
        }
        brandApproval = appr("brandApproval")
        targetApproval = appr("targetApproval")
        endedBy = d["endedBy"] as? String ?? ""
        endedAt = noctDate(d["endedAt"])
        endReason = d["endReason"] as? String ?? ""
        note = d["note"] as? String ?? ""
        countryCode = d["countryCode"] as? String ?? ""
        partyIds = d["partyIds"] as? [String] ?? []
    }
    var kind: BrandLinkKind? { BrandLinkKind(rawValue: kindRaw) }
    /// Damga şu an görünür mü: onaylı ve bitmemiş. Etkinlik ve seri sponsorluğu onaydan itibaren görünür
    /// (etkinlik günü beklenmez, sponsor etkinliğin duyurusunda da görünmeli); mekân / sanatçı partnerliği başlangıç tarihinde başlar.
    var isLiveNow: Bool {
        status == "active" && endAt > Date() && (targetType == "event" || targetType == "series" || startAt <= Date())
    }
    var dateText: String {
        let f = Date.FormatStyle.dateTime.day().month(.wide).year()
        return "\(startAt.formatted(f)) – \(endAt.formatted(f))"
    }
    var statusLabel: String {
        switch status {
        case "pending": return String(localized: "Waiting for approval")
        case "active": return startAt > Date() ? String(localized: "Approved · starts soon") : (endAt <= Date() ? String(localized: "Expired") : String(localized: "Active"))
        case "rejected": return String(localized: "Declined")
        case "ended": return String(localized: "Ended")
        case "expired": return String(localized: "Expired")
        case "hidden": return String(localized: "Hidden by Noct")
        default: return status
        }
    }
    var statusColor: Color {
        switch status {
        case "pending": return .orange
        case "active": return endAt <= Date() ? .gray : .green
        case "rejected", "hidden": return .red
        default: return .gray
        }
    }
}

struct NoctBrandLogEntry: Identifiable, Hashable {
    var id: String
    var action: String
    var by: String
    var side: String
    var at: Date
    var note: String
    var actionLabel: String {
        switch action {
        case "created": return String(localized: "Request created")
        case "approved": return String(localized: "Approved")
        case "rejected": return String(localized: "Declined")
        case "ended": return String(localized: "Ended")
        case "expired": return String(localized: "Expired")
        case "hidden": return String(localized: "Hidden by Noct")
        case "statsShared": return String(localized: "Partner shared their numbers")
        case "statsHidden": return String(localized: "Partner stopped sharing numbers")
        default: return action
        }
    }
    var sideLabel: String {
        switch side {
        case "brand": return String(localized: "brand")
        case "target": return String(localized: "partner")
        case "admin": return "Noct"
        default: return side
        }
    }
}

// MARK: - MAĞAZA (tek seferde yüklenir, kartlar buradan okur)
final class BrandStore: ObservableObject {
    static let shared = BrandStore()
    weak var manager: NoctManager?

    @Published private(set) var brands: [String: NoctBrand] = [:]
    @Published private(set) var active: [NoctBrandLink] = []
    @Published private(set) var mine: [NoctBrandLink] = []          // bana ait taraf olduğum tüm bağlantılar (her durum)
    @Published private(set) var blocked: [String: [String]] = ["alcohol": ["TR"], "tobacco": ["TR"], "betting": ["TR"]]
    /// Profilde öne çıkan (en fazla 2) damga: "a~sanatçı" / "v~mekân" → bağlantı kimlikleri
    @Published private(set) var pins: [String: [String]] = [:]
    /// Takip ettiğim markalar (yeni sponsorluklarda bildirim)
    @Published private(set) var followed: Set<String> = []
    private var byTarget: [String: [NoctBrandLink]] = [:]
    private var lastLoad: Date = .distantPast
    private var loading = false
    private var db: Firestore { Firestore.firestore() }

    func loadIfNeeded() async {
        guard !loading, Date().timeIntervalSince(lastLoad) > 120 else { return }
        await load()
    }

    func load() async {
        loading = true
        defer { loading = false }
        if let s = try? await db.collection("brands").limit(to: 500).getDocuments() {
            var m: [String: NoctBrand] = [:]
            for d in s.documents { m[d.documentID] = NoctBrand(id: d.documentID, data: d.data()) }
            brands = m
        }
        if let s = try? await db.collection("brandLinks").whereField("status", isEqualTo: "active").limit(to: 2000).getDocuments() {
            let list = s.documents.map { NoctBrandLink(id: $0.documentID, data: $0.data()) }.filter { $0.endAt > Date() }
            active = list
            byTarget = Dictionary(grouping: list, by: \.targetKey)
        }
        if let d = try? await db.collection("config").document("brandRules").getDocument(), let b = d.data()?["blocked"] as? [String: [String]] {
            blocked = b
        }
        if let s = try? await db.collection("brandPins").limit(to: 2000).getDocuments() {
            var m: [String: [String]] = [:]
            for d in s.documents { m[d.documentID] = d.data()["links"] as? [String] ?? [] }
            pins = m
        }
        if let uid = Auth.auth().currentUser?.uid,
           let d = try? await db.collection("users").document(uid).collection("private").document("state").getDocument() {
            followed = Set(d.data()?["followingBrands"] as? [String] ?? [])
            manager?.syncTopics()
        }
        lastLoad = Date()
        await loadMine()
    }

    func loadMine() async {
        guard let uid = Auth.auth().currentUser?.uid else { mine = []; return }
        if let s = try? await db.collection("brandLinks").whereField("partyIds", arrayContains: uid).limit(to: 500).getDocuments() {
            mine = s.documents.map { NoctBrandLink(id: $0.documentID, data: $0.data()) }
                .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        }
    }

    func brand(_ id: String) -> NoctBrand? { brands[id] }
    var myBrands: [NoctBrand] {
        guard let uid = Auth.auth().currentUser?.uid else { return [] }
        return brands.values.filter { $0.managerIds.contains(uid) }.sorted { $0.name < $1.name }
    }
    var liveBrands: [NoctBrand] { brands.values.filter { $0.isLive && allowedInViewer($0) }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending } }

    /// Engelli sektördeki marka bu izleyiciye/ülkeye gösterilebilir mi?
    /// Bana gelen marka ekibi davetleri
    var myBrandInvites: [NoctBrand] {
        guard let uid = Auth.auth().currentUser?.uid else { return [] }
        return brands.values.filter { $0.inviteIds.contains(uid) && $0.status != "closed" }.sorted { $0.name < $1.name }
    }
    /// Marka ekibi işlemi (davet, kabul, ret, çıkarma, rol, kapatma) — sunucuda yapılır
    func team(_ brandId: String, _ action: String, _ extra: [String: Any] = [:]) async -> String? {
        var ref: [String: Any] = ["brandId": brandId, "action": action]
        for (k, v) in extra { ref[k] = v }
        return await call("brandTeam", ref)
    }

    /// Sanatçının kendi markaları (kurucusu olduğu, doğrulanmış)
    /// Sanatçının kendi markaları: kurucu olarak işaretlendiği ya da markanın SAHİBİ olduğu markalar
    func ownBrands(_ creatorId: String, ownerUid: String? = nil) -> [NoctBrand] {
        brands.values.filter { b in
            guard b.isLive, b.status == "active", allowedInViewer(b) else { return false }
            if b.founderCreatorIds.contains(creatorId) { return true }
            guard let u = ownerUid else { return false }
            return b.isFounderOwner(u)
        }
        .sorted { $0.name < $1.name }
    }

    func allowedInViewer(_ b: NoctBrand) -> Bool {
        guard let list = blocked[b.sector], !list.isEmpty else { return true }
        return !list.contains(NoctCountry.viewer)
    }
    func allowed(_ b: NoctBrand, targetCountry: String) -> Bool {
        guard let list = blocked[b.sector], !list.isEmpty else { return true }
        if list.contains(NoctCountry.viewer) { return false }
        if targetCountry.isEmpty { return false }      // ülke bilinmiyorsa temkinli: gösterme
        return !list.contains(targetCountry)
    }

    /// "artist:X" → "a~X", "venue:X" → "v~X" (öne çıkarma kaydının kimliği)
    static func pinId(_ key: String) -> String? {
        if key.hasPrefix("artist:") { return "a~" + key.dropFirst(7) }
        if key.hasPrefix("venue:") { return "v~" + key.dropFirst(6) }
        return nil
    }
    /// Profilde öne çıkacak damgaları kaydet (en fazla 2)
    func setPins(_ key: String, _ linkIds: [String]) async -> String? {
        guard let id = BrandStore.pinId(key) else { return nil }
        let list = Array(linkIds.prefix(2))
        do {
            try await db.collection("brandPins").document(id).setData(["links": list, "updatedAt": FieldValue.serverTimestamp()])
            pins[id] = list
            return nil
        } catch { return String(localized: "Not saved: \(error.localizedDescription)") }
    }
    func isFollowing(_ brandId: String) -> Bool { followed.contains(brandId) }
    func toggleFollow(_ brandId: String) {
        guard let uid = Auth.auth().currentUser?.uid else { return }
        let on = !followed.contains(brandId)
        if on { followed.insert(brandId) } else { followed.remove(brandId) }
        db.collection("users").document(uid).collection("private").document("state")
            .setData(["followingBrands": on ? FieldValue.arrayUnion([brandId]) : FieldValue.arrayRemove([brandId])], merge: true)
        manager?.syncTopics()
        HapticManager.shared.lightImpact()
    }

    /// Bir hedefin (ve verilen ek anahtarların) şu an görünen damgaları. Profil sahibi seçtiyse onun 2 damgası önde.
    func seals(_ keys: [String], country: String = "", hideBrandIds: [String] = []) -> [(NoctBrandLink, NoctBrand)] {
        var out: [(NoctBrandLink, NoctBrand)] = []
        var seen = Set<String>()
        for k in keys {
            for l in byTarget[k] ?? [] where l.isLiveNow && !hideBrandIds.contains(l.brandId) {
                guard let b = brands[l.brandId], b.isLive else { continue }
                let c = country.isEmpty ? l.countryCode : country
                guard allowed(b, targetCountry: c) else { continue }
                let key = "\(l.brandId)_\(l.kindRaw)"
                if seen.insert(key).inserted { out.append((l, b)) }
            }
        }
        let pinned = keys.first.flatMap { BrandStore.pinId($0) }.flatMap { pins[$0] } ?? []
        func rank(_ l: NoctBrandLink) -> Int { pinned.firstIndex(of: l.id) ?? (10 + (l.kind?.priority ?? 9)) }
        return out.sorted { (rank($0.0), $0.1.name) < (rank($1.0), $1.1.name) }
    }

    func venueCountry(_ venueId: String) -> String {
        guard let s = manager?.activeHotspots.first(where: { $0.id == venueId }) else { return "" }
        return NoctCountry.code(lat: s.lat, lon: s.lon)
    }
    func eventKeys(venueId: String, event: NoctEvent) -> [String] {
        var k = ["event:\(venueId):\(event.id.uuidString)"]
        if let sid = event.seriesId, !sid.isEmpty { k.append("series:\(sid)") }
        return k
    }

    /// Onayımı bekleyen talepler. perspective: "brand" (marka yöneticisi olarak) ya da "target" (mekân / sanatçı olarak)
    /// Aynı kişi hem marka hem mekân yöneticisi olabilir; bu yüzden hangi ekrandan bakıldığına göre ayrılır.
    func incoming(_ perspective: String) -> [NoctBrandLink] {
        mine.filter { $0.status == "pending" && $0.createdSide != perspective && $0.createdSide != "admin" }
    }

    // MARK: İstatistik (sadece toplam sayılar)
    private var tapped = Set<String>()
    private var viewed = Set<String>()
    /// Sayacı sunucu yazar: kişi başına günde bir kez (kind: "brandTap" bağlantı kimliğiyle, "brandView" marka kimliğiyle)
    private func bump(_ kind: String, _ id: String) {
        noctServerNotify("stat", ref: ["kind": kind, "id": id])
    }
    /// Damga açıldı (oturum başına bağlantı başına bir kez)
    func recordTaps(_ linkIds: [String]) {
        guard Auth.auth().currentUser != nil else { return }
        for id in linkIds where tapped.insert(id).inserted { bump("brandTap", id) }
    }
    /// Marka sayfası ziyareti (oturum başına bir kez)
    func recordView(_ brandId: String) {
        guard Auth.auth().currentUser != nil, viewed.insert(brandId).inserted else { return }
        bump("brandView", brandId)
    }
    /// (toplam, son 7 gün)
    func stats(_ docId: String) async -> (Int, Int) {
        guard let d = try? await db.collection("brandStats").document(docId).getDocument(), let x = d.data() else { return (0, 0) }
        let total = (x["taps"] as? Int) ?? (x["views"] as? Int) ?? 0
        let days = x["days"] as? [String: Any] ?? [:]
        let f = ISO8601DateFormatter()
        let cutoff = String(f.string(from: Date().addingTimeInterval(-7 * 86400)).prefix(10))
        let week = days.filter { $0.key > cutoff }.reduce(0) { $0 + (($1.value as? Int) ?? 0) }
        return (total, week)
    }

    func log(_ linkId: String) async -> [NoctBrandLogEntry] {
        guard let s = try? await db.collection("brandLinks").document(linkId).collection("log").getDocuments() else { return [] }
        return s.documents.map { d in
            let x = d.data()
            return NoctBrandLogEntry(id: d.documentID, action: x["action"] as? String ?? "", by: x["by"] as? String ?? "",
                                     side: x["side"] as? String ?? "", at: noctDate(x["at"]) ?? .distantPast, note: x["note"] as? String ?? "")
        }.sorted { $0.at < $1.at }
    }

    func saveBrandProfile(_ id: String, about: String, website: String, instagram: String, tagline: String, cover: String) async -> String? {
        do {
            try await db.collection("brands").document(id).updateData([
                "about": NoctFilter.clean(String(about.prefix(600))),
                "tagline": NoctFilter.clean(String(tagline.trimmingCharacters(in: .whitespaces).prefix(80))),
                "cover": cover,
                "website": String(website.trimmingCharacters(in: .whitespaces).prefix(200)),
                "instagram": String(instagram.trimmingCharacters(in: .whitespaces).prefix(80))
            ])
            if var b = brands[id] { b.about = about; b.website = website; b.instagram = instagram; b.tagline = tagline; b.cover = cover; brands[id] = b }
            return nil
        } catch { return String(localized: "Not saved: \(error.localizedDescription)") }
    }

    /// Logo görünümü: zemin ve damga şekli hemen; yeni logo / sektör Noct onayına gider
    func saveLook(_ id: String, logoBg: String, logoShape: String, newLogo: String?, newSector: String?) async -> String? {
        var data: [String: Any] = ["logoBg": logoBg, "logoShape": logoShape]
        if newLogo != nil || newSector != nil {
            var cr: [String: Any] = ["by": Auth.auth().currentUser?.uid ?? "", "at": Timestamp(date: Date())]
            if let l = newLogo { cr["logo"] = l }
            if let s = newSector { cr["sector"] = s }
            data["changeRequest"] = cr
        }
        do {
            try await db.collection("brands").document(id).updateData(data)
            lastLoad = .distantPast
            await load()
            return nil
        } catch { return String(localized: "Not saved: \(error.localizedDescription)") }
    }

    /// Markanın tamamlanmış (süresi dolmuş) işbirlikleri — herkese açık geçmiş
    func past(_ brandId: String) async -> [NoctBrandLink] {
        guard let s = try? await db.collection("brandLinks").whereField("brandId", isEqualTo: brandId)
            .whereField("status", isEqualTo: "expired").limit(to: 60).getDocuments() else { return [] }
        return s.documents.map { NoctBrandLink(id: $0.documentID, data: $0.data()) }.sorted { $0.endAt > $1.endAt }
    }

    /// Sunucuya istek (talep, onay, red, bitirme)
    func call(_ type: String, _ ref: [String: Any]) async -> String? {
        guard let m = manager else { return String(localized: "Try again.") }
        guard let r = await m.serverCall(type, ref: ref) else { return String(localized: "No connection. Try again.") }
        if let e = r["error"] as? String { return String(localized: String.LocalizationValue(e)) }
        lastLoad = .distantPast
        await load()
        return nil
    }
}

// MARK: - DAMGA ŞEKLİ (posta pulu gibi tırtıklı kenar)
struct NoctStampShape: Shape {
    var teeth: Int = 20
    func path(in rect: CGRect) -> Path {
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let r = min(rect.width, rect.height) / 2
        let inner = r * 0.92
        var p = Path()
        let n = max(8, teeth)
        for i in 0..<n {
            let a0 = Double(i) / Double(n) * 2 * .pi - .pi / 2
            let a1 = Double(i) / Double(n) * 2 * .pi + .pi / Double(n) - .pi / 2
            let a2 = Double(i + 1) / Double(n) * 2 * .pi - .pi / 2
            let p0 = CGPoint(x: c.x + r * cos(a0), y: c.y + r * sin(a0))
            let pm = CGPoint(x: c.x + inner * cos(a1), y: c.y + inner * sin(a1))
            let p2 = CGPoint(x: c.x + r * cos(a2), y: c.y + r * sin(a2))
            if i == 0 { p.move(to: p0) }
            p.addQuadCurve(to: pm, control: CGPoint(x: c.x + r * 1.02 * cos((a0 + a1) / 2), y: c.y + r * 1.02 * sin((a0 + a1) / 2)))
            p.addQuadCurve(to: p2, control: CGPoint(x: c.x + r * 1.02 * cos((a1 + a2) / 2), y: c.y + r * 1.02 * sin((a1 + a2) / 2)))
        }
        p.closeSubpath()
        return p
    }
}

/// Halka üstünde kıvrık yazı (büyük damga)
struct NoctCurvedText: View {
    let text: String
    let radius: CGFloat
    let size: CGFloat
    var body: some View {
        let chars = Array(text)
        let step = Double(size * 0.68 / radius)
        let total = step * Double(max(0, chars.count - 1))
        ZStack {
            ForEach(chars.indices, id: \.self) { i in
                Text(String(chars[i])).font(.system(size: size, weight: .heavy)).foregroundColor(.white)
                    .offset(y: -radius)
                    .rotationEffect(.radians(-total / 2 + step * Double(i)))
            }
        }
        .accessibilityHidden(true)
    }
}

enum NoctSealSize { case small, medium, large, hero
    var d: CGFloat { switch self { case .small: return 30; case .medium: return 44; case .large: return 68; case .hero: return 104 } }
}

/// Markanın kendi logosuyla basılmış damga. Üzerinde yazı yok: logo öne çıkar.
/// Logo oranı korunur, kırpılmaz, renklendirilmez.
/// İki şekil: yuvarlak damga (kare / yuvarlak logolar) ve dikdörtgen posta pulu (yatay, yazılı logolar).
/// Dikdörtgen pul, aynı satırda yuvarlakla aynı yükseklikte durur; sırıtmasın diye oranı sabit (1.8 : 1).
struct NoctBrandSeal: View {
    let brand: NoctBrand
    var kind: BrandLinkKind? = nil      // erişilebilirlik ve detay için (damgada yazılmaz)
    var size: NoctSealSize = .medium
    var shape: String? = nil            // önizleme için (yoksa markanınki)

    var body: some View {
        if (shape ?? brand.logoShape) == "wide" { wideSeal } else { roundSeal }
    }

    static func size(_ s: NoctSealSize, wide: Bool) -> CGSize {
        wide ? CGSize(width: (s.d * 0.9 * 1.8).rounded(), height: (s.d * 0.9).rounded()) : CGSize(width: s.d, height: s.d)
    }

    private var bg: Color { brand.logoBg == "dark" ? Color(white: 0.09) : Color.white }

    private var roundSeal: some View {
        let d = size.d
        let ringInset = d * 0.07                    // kesik çizgili halka
        let disc = d - ringInset * 2 - d * 0.03     // halkanın hemen içi
        let logoBox = disc * 0.96
        return ZStack {
            NoctStampShape(teeth: d < 40 ? 16 : 22).fill(TonightStyle.grad).rotationEffect(.degrees(-8))
            Circle().fill(bg).frame(width: disc, height: disc)
            if let ui = NoctImageCache.shared.thumbnail(for: brand.logo, side: max(120, d * 3)) {
                let fit = NoctBrandSeal.fit(ui.size, in: logoBox)
                Image(uiImage: ui).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(width: fit.width, height: fit.height)
            }
            Circle().strokeBorder(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: max(0.8, d * 0.022), dash: [d * 0.035, d * 0.026]))
                .padding(ringInset).rotationEffect(.degrees(-8))
        }
        .frame(width: d, height: d)
        .shadow(color: .black.opacity(0.35), radius: d * 0.06, y: d * 0.03)
    }

    private var wideSeal: some View {
        let sz = NoctBrandSeal.size(size, wide: true)
        let h = sz.height
        let edge = h * 0.12                         // pulun tırtıklı kenarı
        let inner = CGSize(width: sz.width - edge * 2, height: h - edge * 2)
        let pad = h * 0.1
        let box = CGSize(width: inner.width - pad * 2, height: inner.height - pad * 2)
        return ZStack {
            NoctPostageShape(hole: h * 0.055).fill(TonightStyle.grad)
            RoundedRectangle(cornerRadius: h * 0.08, style: .continuous).fill(bg)
                .frame(width: inner.width, height: inner.height)
            if let ui = NoctImageCache.shared.thumbnail(for: brand.logo, side: max(160, sz.width * 3)) {
                let fit = NoctBrandSeal.fitRect(ui.size, in: box)
                Image(uiImage: ui).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(width: fit.width, height: fit.height)
            }
            RoundedRectangle(cornerRadius: h * 0.06, style: .continuous)
                .strokeBorder(Color.white.opacity(0.85), style: StrokeStyle(lineWidth: max(0.8, h * 0.024), dash: [h * 0.04, h * 0.03]))
                .frame(width: sz.width - edge * 0.9, height: h - edge * 0.9)
        }
        .frame(width: sz.width, height: h)
        .rotationEffect(.degrees(-3))
        .shadow(color: .black.opacity(0.35), radius: h * 0.06, y: h * 0.03)
    }

    /// Daireye sığan en büyük dikdörtgen (logonun kendi oranında): geniş logolar genişliğe, kare logolar köşegene göre büyür
    static func fit(_ s: CGSize, in diameter: CGFloat) -> CGSize {
        guard s.width > 0, s.height > 0 else { return CGSize(width: diameter * 0.7, height: diameter * 0.7) }
        let a = s.width / s.height
        let h = diameter / sqrt(1 + a * a)
        return CGSize(width: h * a, height: h)
    }
    /// Kutuya oranı korunarak sığdır
    static func fitRect(_ s: CGSize, in box: CGSize) -> CGSize {
        guard s.width > 0, s.height > 0 else { return box }
        let k = min(box.width / s.width, box.height / s.height)
        return CGSize(width: s.width * k, height: s.height * k)
    }
}

/// Dikdörtgen posta pulu: kenarları boyunca yarım daire delikler
struct NoctPostageShape: Shape {
    var hole: CGFloat = 3
    func path(in rect: CGRect) -> Path {
        let base = Path(roundedRect: rect, cornerRadius: hole * 0.6)
        var holes = Path()
        let step = hole * 3.2
        func along(_ from: CGPoint, _ to: CGPoint) {
            let len = hypot(to.x - from.x, to.y - from.y)
            let n = max(2, Int((len / step).rounded()))
            for i in 0...n {
                let t = CGFloat(i) / CGFloat(n)
                let c = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
                holes.addEllipse(in: CGRect(x: c.x - hole, y: c.y - hole, width: hole * 2, height: hole * 2))
            }
        }
        along(CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.minY))
        along(CGPoint(x: rect.minX, y: rect.maxY), CGPoint(x: rect.maxX, y: rect.maxY))
        along(CGPoint(x: rect.minX, y: rect.minY), CGPoint(x: rect.minX, y: rect.maxY))
        along(CGPoint(x: rect.maxX, y: rect.minY), CGPoint(x: rect.maxX, y: rect.maxY))
        return base.subtracting(holes)
    }
}

/// "+N" damgası (aynı taşıyıcı şekil)
private struct NoctSealMore: View {
    let n: Int
    let size: NoctSealSize
    var body: some View {
        let d = size.d
        ZStack {
            NoctStampShape(teeth: d < 40 ? 16 : 22).fill(TonightStyle.grad).rotationEffect(.degrees(-8))
            Circle().fill(Color.black.opacity(0.35)).frame(width: d * 0.70, height: d * 0.70)
            Text("+\(n)").font(.system(size: d * 0.3, weight: .black)).foregroundColor(.white)
        }
        .frame(width: d, height: d)
        .shadow(color: .black.opacity(0.35), radius: d * 0.06, y: d * 0.03)
    }
}

// MARK: - KARTTAKİ DAMGALAR (en fazla 2 + "+N"; her biri ayrı buton)
struct BrandSealStack: View {
    let keys: [String]
    var country: String = ""
    var hideBrandIds: [String] = []
    var size: NoctSealSize = .medium
    @ObservedObject private var store = BrandStore.shared
    @State private var showSheet = false
    @State private var profileBrand: NoctBrand?

    var body: some View {
        let items = store.seals(keys, country: country, hideBrandIds: hideBrandIds)
        HStack(spacing: -size.d * 0.38) {
            ForEach(Array(items.prefix(2).enumerated()), id: \.offset) { _, it in
                NoctBrandSeal(brand: it.1, kind: it.0.kind, size: size)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .highPriorityGesture(TapGesture().onEnded { open() })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(verbatim: "\(it.1.name), \(it.0.kind?.label ?? ""), \(it.0.dateText)"))
                    .accessibilityHint(Text("Double-tap for details"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { open() }
            }
            if items.count > 2 {
                NoctSealMore(n: items.count - 2, size: size)
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                    .highPriorityGesture(TapGesture().onEnded { open() })
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text("\(items.count - 2) more brands"))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { open() }
            }
        }
        .task { await store.loadIfNeeded() }
        .noctSheet(isPresented: $showSheet) { close in
            BrandLinksCard(items: items, close: close) { b in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { profileBrand = b }
            }
        }
        .sheet(item: $profileBrand) { b in NoctSheetWrap {
            if let m = store.manager { BrandProfileView(manager: m, brandId: b.id) }
        } }
    }
    private func open() {
        HapticManager.shared.lightImpact()
        store.recordTaps(store.seals(keys, country: country, hideBrandIds: hideBrandIds).map(\.0.id))
        noctPresent { showSheet = true }
    }
}

/// Sayfalarda: damga + marka adı + tür (dokununca aynı detay)
struct BrandSealRow: View {
    let keys: [String]
    var country: String = ""
    var hideBrandIds: [String] = []
    @ObservedObject private var store = BrandStore.shared
    @State private var showSheet = false
    @State private var profileBrand: NoctBrand?

    var body: some View {
        let items = store.seals(keys, country: country, hideBrandIds: hideBrandIds)
        Group {
            if !items.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                            Button(action: { HapticManager.shared.lightImpact(); store.recordTaps(items.map(\.0.id)); noctPresent { showSheet = true } }) {
                                HStack(spacing: 10) {
                                    NoctBrandSeal(brand: it.1, kind: it.0.kind, size: .small)
                                    VStack(alignment: .leading, spacing: 1) {
                                        HStack(spacing: 4) {
                                            Text(verbatim: it.1.name).font(.noct(14, .heavy)).foregroundColor(NoctTheme.text).lineLimit(1)
                                            Image(systemName: "checkmark.seal.fill").font(.system(size: 10)).foregroundColor(TonightStyle.lilac)
                                        }
                                        Text(verbatim: it.0.kind?.label ?? "").font(.caption2).foregroundColor(TonightStyle.lilac)
                                    }
                                }
                                .padding(.leading, 6).padding(.trailing, 12).padding(.vertical, 6)
                                .background(NoctTheme.surface, in: Capsule())
                                .overlay(Capsule().stroke(Color.white.opacity(0.06), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(verbatim: "\(it.1.name), \(it.0.kind?.label ?? ""), \(it.0.dateText)"))
                            .accessibilityHint(Text("Double-tap for details"))
                            .accessibilityAddTraits(.isButton)
                        }
                    }.padding(.vertical, 2)
                }
            }
        }
        .task { await store.loadIfNeeded() }
        .noctSheet(isPresented: $showSheet) { close in
            BrandLinksCard(items: items, close: close) { b in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { profileBrand = b }
            }
        }
        .sheet(item: $profileBrand) { b in NoctSheetWrap {
            if let m = store.manager { BrandProfileView(manager: m, brandId: b.id) }
        } }
    }
}

// MARK: - DAMGAYA DOKUNUNCA: hangi marka, hangi sıfatla, hangi tarihler
struct BrandLinksCard: View {
    let items: [(NoctBrandLink, NoctBrand)]
    let close: () -> Void
    let onBrand: (NoctBrand) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Capsule().fill(Color.white.opacity(0.25)).frame(width: 38, height: 5).frame(maxWidth: .infinity)
            HStack(spacing: 6) {
                Image(systemName: "seal.fill").font(.caption).foregroundStyle(TonightStyle.grad)
                Text("COMMERCIAL PARTNERSHIP").font(.noct(11, .heavy)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
            }
            ScrollView {
                VStack(spacing: 10) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, it in row(it.0, it.1) }
                }
            }
            .frame(maxHeight: 420)
            .fixedSize(horizontal: false, vertical: items.count < 3)
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 22)
        .background(
            LinearGradient(colors: [Color(red: 0.16, green: 0.07, blue: 0.24), Color(red: 0.06, green: 0.03, blue: 0.10)], startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 30, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .padding(.horizontal, 8)
    }

    private func row(_ l: NoctBrandLink, _ b: NoctBrand) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 14) {
                NoctBrandSeal(brand: b, kind: l.kind, size: .large)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(verbatim: b.name).font(.noct(20, .black)).foregroundColor(NoctTheme.text)
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 13)).foregroundColor(TonightStyle.lilac)
                            .accessibilityLabel(Text("Verified brand"))
                    }
                    Text(verbatim: "\(b.name) — \(l.kind?.sentence ?? "")").font(.subheadline.weight(.semibold)).foregroundColor(NoctTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Label { Text(verbatim: l.dateText) } icon: { Image(systemName: "calendar") }
                        .font(.caption).foregroundColor(TonightStyle.lilac)
                }
                Spacer(minLength: 0)
            }
            Button(action: { close(); onBrand(b) }) {
                HStack {
                    Text("View brand profile").font(.noct(14, .bold))
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold())
                }
                .foregroundColor(NoctTheme.text).padding(.horizontal, 14).frame(height: 44)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }.buttonStyle(.plain)
        }
        .padding(12)
        .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

// MARK: - Marka sektörleri (admin panelindekiyle aynı anahtarlar)
enum NoctBrandSectors {
    static let all: [(key: String, label: String)] = [
        ("energy", String(localized: "Energy drinks")),
        ("soft", String(localized: "Soft drinks and water")),
        ("coffee", String(localized: "Coffee and tea")),
        ("food", String(localized: "Food and snacks")),
        ("restaurant", String(localized: "Cafe or restaurant chain")),
        ("delivery", String(localized: "Food delivery")),
        ("telecom", String(localized: "Telecom")),
        ("bank", String(localized: "Banking and fintech")),
        ("payment", String(localized: "Cards and payments")),
        ("insurance", String(localized: "Insurance")),
        ("music", String(localized: "Music and streaming")),
        ("ticketing", String(localized: "Ticketing and events")),
        ("media", String(localized: "Media, radio, TV")),
        ("gaming", String(localized: "Gaming and esports")),
        ("fashion", String(localized: "Fashion")),
        ("sports", String(localized: "Sportswear and shoes")),
        ("beauty", String(localized: "Beauty and care")),
        ("fragrance", String(localized: "Fragrance")),
        ("tech", String(localized: "Tech and electronics")),
        ("auto", String(localized: "Automotive")),
        ("mobility", String(localized: "Transport and mobility")),
        ("travel", String(localized: "Airlines and travel")),
        ("hotel", String(localized: "Hotels and stays")),
        ("retail", String(localized: "Retail and e-commerce")),
        ("fitness", String(localized: "Gyms and health")),
        ("education", String(localized: "Education")),
        ("fuel", String(localized: "Energy and fuel")),
        ("public", String(localized: "Municipality or public")),
        ("ngo", String(localized: "Non-profit or foundation")),
        ("alcohol", String(localized: "Alcoholic drinks")),
        ("tobacco", String(localized: "Tobacco")),
        ("betting", String(localized: "Betting")),
        ("", String(localized: "Other"))
    ]
    static func label(_ key: String) -> String { all.first { $0.key == key }?.label ?? key }
    /// Türkiye'de sponsorluk gösteremeyen sektörler
    static let restricted: Set<String> = ["alcohol", "tobacco", "betting"]
}
