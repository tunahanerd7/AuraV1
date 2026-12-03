import SwiftUI
import PhotosUI
import FirebaseFirestore

// MARK: - SANATÇI / DJ / INFLUENCER HESAPLARI
// • Herkes bir (ya da birkaç) sanatçı profili açabilir; admin "doğrulanmış" rozeti verir.
// • Kullanıcılar sanatçıları TAKİP eder (arkadaşlıktan ayrı, tek yönlü).
// • Sanatçı bir mekânda etkinlik önerir → mekân ekibi onaylar → etkinlik mekânın programına girer,
//   sanatçının profilinde ve takipçilerinin Bu Gece ekranında öne çıkar.

struct NoctCreator: Codable, Identifiable, Hashable {
    var id: String = ""
    var ownerId: String
    var name: String
    var kind: String = "dj"            // dj / band / singer / producer / influencer / other
    var genres: [String]? = nil
    var bio: String? = nil
    var img: String? = nil
    var city: String? = nil
    var instagram: String? = nil
    var spotify: String? = nil
    var soundcloud: String? = nil
    var youtube: String? = nil
    var followerCount: Int? = nil
    var verified: Bool? = nil
    var friendRequestsOff: Bool? = nil   // sadece takip edilebilir
    var gigVenues: [String]? = nil       // öneri gönderdiği mekânlar
    var featuredUntil: Date? = nil       // öne çıkarma bitişi (sadece admin yazar)
    var heat: Int? = nil                 // bu haftaki canlılık (sunucu yazar)
    var acceptedGigs: [String]? = nil    // kabul ettiğim kadro davetleri: "mekân#etkinlik"
    var declinedGigs: [String]? = nil
    // EKİP (organizatör / menajer profilleri, mekân ekibiyle aynı roller)
    var team: [String: String]? = nil
    var teamIds: [String]? = nil
    var teamInvites: [String: String]? = nil
    var invitedIds: [String]? = nil
    // MENAJER: sanatçının izin verdiği kişiler ("gigs" / "series" / "brands" → uid listesi) ve temsil eden menajer profilleri
    var delegates: [String: [String]]? = nil
    var managerIds: [String]? = nil
    var repInvites: [String]? = nil      // menajer: davet gönderdiğim sanatçılar
    var countryCode: String? = nil       // admin onayında: TR, DE...
    var isFeatured: Bool { (featuredUntil ?? .distantPast) > Date() }
    var createdAt: Date? = nil

    static let kinds: [(String, LocalizedStringKey, String)] = [
        ("dj", "DJ", "headphones"), ("band", "Band", "guitars.fill"), ("singer", "Singer", "music.mic"),
        ("musician", "Musician", "pianokeys"), ("producer", "Producer", "slider.vertical.3"),
        ("actor", "Actor", "theatermasks.fill"), ("comedian", "Comedian", "mic.fill"), ("dancer", "Dancer", "figure.dance"),
        ("visual", "Visual artist", "paintpalette.fill"), ("photographer", "Photographer", "camera.fill"),
        ("host", "Host / MC", "person.wave.2.fill"), ("instructor", "Instructor", "figure.mind.and.body"), ("athlete", "Athlete", "figure.run"),
        ("organizer", "Event organizer", "flag.2.crossed.fill"),
        ("manager", "Artist manager", "person.badge.key.fill"),
        ("influencer", "Influencer", "sparkles"), ("other", "Artist", "star.fill")
    ]
    var kindIcon: String { NoctCreator.kinds.first { $0.0 == kind }?.2 ?? "star.fill" }
    var kindLabel: String {
        switch kind {
        case "dj": return "DJ"
        case "band": return String(localized: "Band")
        case "singer": return String(localized: "Singer")
        case "musician": return String(localized: "Musician")
        case "producer": return String(localized: "Producer")
        case "actor", "actor / theatre": return String(localized: "Actor")
        case "comedian": return String(localized: "Comedian")
        case "dancer": return String(localized: "Dancer")
        case "visual": return String(localized: "Visual artist")
        case "photographer": return String(localized: "Photographer")
        case "host": return String(localized: "Host / MC")
        case "organizer": return String(localized: "Event organizer")
        case "manager": return String(localized: "Artist manager")
        case "instructor": return String(localized: "Instructor")
        case "athlete": return String(localized: "Athlete")
        case "influencer": return String(localized: "Influencer")
        default: return String(localized: "Artist")
        }
    }
    /// Organizasyon şirketi mi (festival, konser, parti düzenleyen)
    var isOrganizer: Bool { kind == "organizer" }
    var isManager: Bool { kind == "manager" }
    /// Sporcu / eğitmen (yoga, pilates, koşu koçu…): müzik türü yerine branş seçer
    var isSportKind: Bool { kind == "instructor" || kind == "athlete" }
    /// Profil grubu: sahnede olan (sanatçı), etkinlik yapan (organizatör), sanatçıyı temsil eden (menajer)
    var group: String { isManager ? "manager" : (isOrganizer ? "organizer" : "artist") }
    var isArtist: Bool { group == "artist" }
    /// Sadece sahnedeki sanatçı türleri (başvuru ve düzenlemede)
    static var artistKinds: [(String, LocalizedStringKey, String)] { kinds.filter { $0.0 != "organizer" && $0.0 != "manager" } }
    /// Profil türüne göre başlık
    var profileTitle: String {
        switch group {
        case "manager": return String(localized: "Manager profile")
        case "organizer": return String(localized: "Organizer profile")
        default: return String(localized: "Artist profile")
        }
    }
    /// Ekibi olabilen profil (organizatör, menajer)
    var hasTeam: Bool { isOrganizer || isManager }
    var followers: Int { max(0, followerCount ?? 0) }
    static func linkIcon(_ k: String) -> String {
        switch k {
        case "instagram": return "camera"
        case "spotify": return "music.note"
        case "soundcloud": return "cloud.fill"
        default: return "play.rectangle.fill"
        }
    }
    /// Sanatçı profilleri sadece admin onayıyla açılır → hepsi doğrulanmış (Noct rozeti)
    var isVerified: Bool { true }

    /// Tam link (kullanıcı adı ya da link girilebilir)
    func link(_ kind: String) -> URL? {
        let raw: String?
        switch kind {
        case "instagram": raw = instagram.map { $0.hasPrefix("http") ? $0 : "https://instagram.com/" + $0.replacingOccurrences(of: "@", with: "") }
        case "spotify": raw = spotify
        case "soundcloud": raw = soundcloud.map { $0.hasPrefix("http") ? $0 : "https://soundcloud.com/" + $0 }
        case "youtube": raw = youtube
        default: raw = nil
        }
        guard let r = raw?.trimmingCharacters(in: .whitespaces), !r.isEmpty else { return nil }
        return URL(string: r.hasPrefix("http") ? r : "https://" + r)
    }
}

/// Sanatçının bir mekâna gönderdiği etkinlik önerisi (businesses/{mekân}/gigRequests/{id})
struct GigRequest: Codable, Identifiable {
    var id: String = UUID().uuidString
    var creatorId: String
    var creatorName: String
    var ownerId: String
    var venueId: String
    var venueName: String
    var title: String
    var desc: String = ""
    var startTime: Date
    var endTime: Date
    var genres: [String]? = nil
    var entryType: String? = nil
    var priceText: String? = nil
    var ticketURL: String? = nil
    var posterBase64: String? = nil
    var category: String? = nil
    var creatorPos: Int? = nil         // kadroda önerenin sırası (headliner = 0)
    var artistIds: [String]? = nil     // kadroya eklenen diğer Noct sanatçıları (organizatörler için)
    var changeOf: String? = nil        // onaylı bir etkinlikte değişiklik isteği: o etkinliğin kimliği
    var permitBase64: String? = nil    // kamuya açık alanlarda: izin belgesi / sözleşme fotoğrafı (sadece admin görür)
    var permitNote: String? = nil      // belge hakkında not (ör. "Belediye izni, 12.06 tarihli")
    var status: String = "pending"     // pending / approved / rejected
    var rejectReason: String? = nil
    var eventId: String? = nil
    var createdAt: Date = Date()
    var decidedAt: Date? = nil
    // Seri durağı ise
    var seriesId: String? = nil
    var seriesStopId: String? = nil
    var seriesTitle: String? = nil
}

extension NoctManager {
    private var cfs: Firestore { Firestore.firestore() }

    func listenToCreators() {
        guard creatorsListener == nil else { return }
        creatorsListener = cfs.collection("creators").limit(to: 500).addSnapshotListener { [weak self] snap, _ in
            Task { @MainActor [weak self] in
                guard let self = self, let docs = snap?.documents else { return }
                self.creators = docs.compactMap { d in
                    var c = try? d.data(as: NoctCreator.self); c?.id = d.documentID; return c
                }
                self.syncArtistPhoto()
            }
        }
    }

    var myCreators: [NoctCreator] {
        guard let me = currentUser?.id else { return [] }
        return creators.filter { $0.ownerId == me }
    }
    func creator(_ id: String) -> NoctCreator? { creators.first { $0.id == id } }
    /// Kişinin sanatçı bilgisi (sanatçı profili kişisel hesaba bağlı: belge kimliği = kullanıcı kimliği)
    func artist(of userId: String) -> NoctCreator? { creators.first { $0.id == userId } ?? creators.first { $0.ownerId == userId } }
    var myArtist: NoctCreator? { currentUser.flatMap { artist(of: $0.id) } }

    /// Sanatçının şehri = profildeki ilk semtin şehri (tek konum)
    func artistCityFromAreas() -> String? {
        guard let first = currentUser?.areas?.first else { return nil }
        let city = first.components(separatedBy: "|").first ?? ""
        return city.isEmpty ? nil : city
    }

    /// Profil düzenlenince sanatçı sayfası da aynı biyografi ve konumu kullansın
    func syncArtistProfile() {
        guard let a = myArtist else { return }
        let bio = currentUser?.bio ?? ""
        // Semt seçilmemişse başvuruda yazılan şehir korunur
        let city = artistCityFromAreas() ?? a.city
        var data: [String: Any] = ["bio": bio.isEmpty ? FieldValue.delete() : bio]
        data["city"] = city ?? FieldValue.delete()
        Firestore.firestore().collection("creators").document(a.id).updateData(data) { _ in }
        if let i = creators.firstIndex(where: { $0.id == a.id }) { creators[i].bio = bio.isEmpty ? nil : bio; creators[i].city = city }
    }
    
    /// Sanatçı fotoğrafı = kişisel profil fotoğrafı (tek kimlik). Farklıysa eşitle.
    func syncArtistPhoto() {
        guard let me = currentUser, !me.profileImgBase64.isEmpty, let a = artist(of: me.id),
              a.ownerId == me.id, a.img != me.profileImgBase64 else { return }
        if let i = creators.firstIndex(where: { $0.id == a.id }) { creators[i].img = me.profileImgBase64 }
        cfs.collection("creators").document(a.id).updateData(["img": me.profileImgBase64]) { _ in }
    }

    // MARK: Profil oluştur / düzenle
    func saveCreator(_ c: NoctCreator) async -> String? {
        guard let me = currentUser?.id else { return String(localized: "Sign in first.") }
        var c = c
        c.name = String(c.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        guard !c.name.isEmpty else { return String(localized: "Add a name.") }
        c.bio = c.bio.map { NoctFilter.clean(String($0.prefix(300))) }
        c.name = NoctFilter.clean(c.name)
        if let p = currentUser?.profileImgBase64, !p.isEmpty { c.img = p }   // tek kimlik: profil fotoğrafı
        do {
            if c.id.isEmpty {
                let ref = cfs.collection("creators").document()
                c.id = ref.documentID; c.ownerId = me; c.followerCount = 0; c.verified = false; c.createdAt = Date()
                try ref.setData(from: c)
            } else {
                var data = try Firestore.Encoder().encode(c)
                for k in ["ownerId", "verified", "followerCount", "createdAt", "id", "gigVenues", "featuredUntil", "acceptedGigs", "declinedGigs",
                          "team", "teamIds", "teamInvites", "invitedIds", "delegates", "managerIds", "repInvites", "countryCode"] { data.removeValue(forKey: k) }
                for k in ["genres", "bio", "img", "city", "instagram", "spotify", "soundcloud", "youtube", "friendRequestsOff"] where data[k] == nil { data[k] = FieldValue.delete() }
                try await cfs.collection("creators").document(c.id).updateData(data)
            }
            if let i = creators.firstIndex(where: { $0.id == c.id }) { creators[i] = c } else { creators.append(c) }
            HapticManager.shared.simpleSuccess()
            return nil
        } catch { return String(localized: "Couldn't save: \(error.localizedDescription)") }
    }

    func deleteCreator(_ c: NoctCreator) {
        cfs.collection("creators").document(c.id).delete()
        creators.removeAll { $0.id == c.id }
    }

    func setCreatorVerified(_ c: NoctCreator, _ on: Bool) {
        guard isAdmin else { return }
        cfs.collection("creators").document(c.id).updateData(["verified": on]) { _ in }
    }

    // MARK: Takip
    func isFollowingCreator(_ id: String) -> Bool { (currentUser?.followingCreators ?? []).contains(id) }

    func toggleFollowCreator(_ id: String) {
        guard let me = currentUser else { return }
        let following = isFollowingCreator(id)
        if following { currentUser?.followingCreators?.removeAll { $0 == id } }
        else { currentUser?.followingCreators = (me.followingCreators ?? []) + [id] }
        // Takipçi sayısını sunucu yeniden sayar (kayıt bitince)
        cfs.collection("users").document(me.id).updateData([
            "followingCreators": following ? FieldValue.arrayRemove([id]) : FieldValue.arrayUnion([id])
        ]) { err in
            guard err == nil else { return }
            Task { @MainActor in noctServerNotify("follow", ref: ["creatorId": id]) }
        }
        if let i = creators.firstIndex(where: { $0.id == id }) { creators[i].followerCount = max(0, creators[i].followers + (following ? -1 : 1)) }
        syncTopics()
        if !following {
            // Kayıt sunucuya ulaşsın diye kısa gecikmeyle: sanatçıya "yeni takipçi"
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.notify("newFollower", ref: ["creatorId": id]) }
        }
        HapticManager.shared.lightImpact()
    }

    func fetchCreatorFollowers(_ id: String) async -> [User] {
        guard let s = try? await cfs.collection("users").whereField("followingCreators", arrayContains: id).limit(to: 200).getDocuments() else { return [] }
        return s.documents.compactMap { try? $0.data(as: User.self) }
    }

    /// Sanatçının yaklaşan (onaylı) etkinlikleri
    func creatorEvents(_ id: String) -> [FollowedEvent] {
        activeHotspots.flatMap { s in
            s.events.activeEvents.filter { eventArtistIds(s, $0).contains(id) && !$0.cancelled && $0.endTime > Date() }.map { FollowedEvent(spot: s, event: $0) }
        }.sorted { $0.event.startTime < $1.event.startTime }
    }

    // MARK: Kadro (mekân sanatçıyı ekler → sanatçı kabul eder → sayfasında görünür)
    func gigKey(_ venueId: String, _ e: NoctEvent) -> String { "\(venueId)#\(e.id.uuidString)" }
    /// Etkinliğin onaylı sanatçıları: öneren sanatçı + daveti kabul edenler
    func eventArtistIds(_ s: NoctSpot, _ e: NoctEvent) -> [String] {
        let key = gigKey(s.id, e)
        var out: [String] = []
        for id in e.artistIds ?? [] where id != e.creatorId && !out.contains(id) {
            if creator(id)?.acceptedGigs?.contains(key) == true { out.append(id) }
        }
        if let c = e.creatorId, creator(c)?.declinedGigs?.contains(key) != true {
            // öneren, kurulan sıradaki yerine girer (kabul etmemiş biri sayılmaz)
            let before = (e.artistIds ?? []).prefix(max(0, e.creatorPos ?? 0)).filter { out.contains($0) }.count
            out.insert(c, at: min(before, out.count))
        }
        return out
    }
    /// Bana gelen, henüz cevaplamadığım kadro davetleri
    var myLineupInvites: [FollowedEvent] {
        guard let a = myArtist else { return [] }
        let done = Set((a.acceptedGigs ?? []) + (a.declinedGigs ?? []))
        return activeHotspots.flatMap { s in
            s.events.activeEvents.filter { ($0.artistIds ?? []).contains(a.id) && !$0.cancelled && $0.endTime > Date() && !done.contains(gigKey(s.id, $0)) }
                .map { FollowedEvent(spot: s, event: $0) }
        }.sorted { $0.event.startTime < $1.event.startTime }
    }
    /// Sanatçı onaylı bir etkinlikten çekilir: sayfasından düşer, mekân ekibine haber gider
    func leaveEvent(_ f: FollowedEvent) {
        guard let a = myArtist, let i = creators.firstIndex(where: { $0.id == a.id }) else { return }
        let key = gigKey(f.spot.id, f.event)
        creators[i].declinedGigs = (creators[i].declinedGigs ?? []) + [key]
        cfs.collection("creators").document(a.id).updateData(["declinedGigs": FieldValue.arrayUnion([key])]) { [weak self] error in
            guard error == nil else { return }
            Task { @MainActor [weak self] in
                self?.notify("gigWithdrawn", ref: ["venueId": f.spot.id, "eventId": f.event.id.uuidString, "creatorId": a.id])
            }
        }
    }
    /// Sanatçı etkinlikten çekildi mi (mekân tarafında uyarı için)
    func artistLeft(_ s: NoctSpot, _ e: NoctEvent) -> [NoctCreator] {
        let key = gigKey(s.id, e)
        return ([e.creatorId].compactMap { $0 } + (e.artistIds ?? [])).compactMap { creator($0) }.filter { $0.declinedGigs?.contains(key) == true }
    }
    /// Bekleyen öneriyi düzenle: eskisini sil, yenisini gönder
    func resubmitGig(old: GigRequest, new: GigRequest) async -> String? {
        try? await cfs.collection("businesses").document(old.venueId).collection("gigRequests").document(old.id).delete()
        return await submitGig(new)
    }

    func respondLineup(_ f: FollowedEvent, accept: Bool) {
        guard let a = myArtist, let i = creators.firstIndex(where: { $0.id == a.id }) else { return }
        let key = gigKey(f.spot.id, f.event)
        if accept { creators[i].acceptedGigs = (creators[i].acceptedGigs ?? []) + [key] }
        else { creators[i].declinedGigs = (creators[i].declinedGigs ?? []) + [key] }
        cfs.collection("creators").document(a.id).updateData([(accept ? "acceptedGigs" : "declinedGigs"): FieldValue.arrayUnion([key])]) { _ in }
        if accept { HapticManager.shared.simpleSuccess() }
    }

    /// Takip ettiğim sanatçıların etkinlikleri
    var followedCreatorEvents: [FollowedEvent] {
        let ids = Set(currentUser?.followingCreators ?? [])
        guard !ids.isEmpty else { return [] }
        return activeHotspots.flatMap { s in
            s.events.activeEvents.filter { e in !e.cancelled && e.endTime > Date() && eventArtistIds(s, e).contains { ids.contains($0) } }
                .map { FollowedEvent(spot: s, event: $0) }
        }.sorted { $0.event.startTime < $1.event.startTime }
    }

    /// Zevkine uyan, takip etmediğin sanatçılar
    var suggestedCreators: [NoctCreator] {
        let mine = Set(currentUser?.followingCreators ?? [])
        let me = currentUser?.id
        let taste = Set((currentUser?.interests ?? []).map { $0.lowercased() })
        // Yakınlık: yakındaki mekânlarda etkinliği olan ya da şehrimdeki sanatçı öne çıkar
        let near = Set(localHotspots.map { $0.id })
        let myCities = Set((currentUser?.areas ?? []).compactMap { $0.split(separator: "|").first.map { String($0).lowercased() } })
        return creators.filter { !mine.contains($0.id) && $0.ownerId != me && !$0.isManager }
            .map { c -> (NoctCreator, Double) in
                let match = Double((c.genres ?? []).filter { taste.contains($0.lowercased()) }.count)
                let evs = creatorEvents(c.id)
                let upcoming = Double(evs.count)
                let nearby = Double(evs.filter { near.contains($0.spot.id) }.count)
                let sameCity = (c.city ?? "").isEmpty ? false : myCities.contains { ($0).contains((c.city ?? "").lowercased()) || (c.city ?? "").lowercased().contains($0) }
                return (c, match * 3 + upcoming * 1 + nearby * 5 + (sameCity ? 3 : 0) + (c.isVerified ? 2 : 0) + log2(Double(c.followers) + 1)
                        + (c.isFeatured && (nearby > 0 || sameCity || near.isEmpty) ? 12 : 0))
            }
            .sorted { $0.1 > $1.1 }.map(\.0)
    }

    // MARK: Etkinlik önerisi (sanatçı → mekân)
    func submitGig(_ g: GigRequest) async -> String? {
        var g = g
        g.title = NoctFilter.clean(g.title); g.desc = NoctFilter.clean(g.desc)
        if let n = g.permitNote { g.permitNote = NoctFilter.clean(n) }
        do {
            try cfs.collection("businesses").document(g.venueId).collection("gigRequests").document(g.id).setData(from: g)
            // Gönderdiğim mekânları hatırla (listemi indeks gerekmeden çekebilmek için)
            cfs.collection("creators").document(g.creatorId).updateData(["gigVenues": FieldValue.arrayUnion([g.venueId])]) { _ in }
            if let i = creators.firstIndex(where: { $0.id == g.creatorId }) {
                creators[i].gigVenues = Array(Set((creators[i].gigVenues ?? []) + [g.venueId]))
            }
            HapticManager.shared.simpleSuccess()
            let v = g.venueId, gid = g.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.notify("gigRequest", ref: ["venueId": v, "gigId": gid]) }
            return nil
        } catch { return String(localized: "Couldn't send: \(error.localizedDescription)") }
    }

    /// Sanatçının gönderdiği öneriler (tüm mekânlarda) — Firestore'da tek bir indeks gerektirir
    func fetchMyGigRequests() async -> [GigRequest]? {
        guard let me = currentUser?.id else { return [] }
        // Gönderdiğim mekânlar (yoksa Noct'ta yönetilen tüm mekânlar) — her birinde sadece benim önerilerim
        var venueIds = Set(myArtist?.gigVenues ?? [])
        if venueIds.isEmpty {
            venueIds = Set(activeHotspots.filter { !$0.ownerId.isEmpty }.prefix(60).map(\.id))
        }
        var out: [GigRequest] = []
        for v in venueIds {
            if let s = try? await cfs.collection("businesses").document(v).collection("gigRequests")
                .whereField("ownerId", isEqualTo: me).getDocuments() {
                out += s.documents.compactMap { try? $0.data(as: GigRequest.self) }
            }
        }
        return out.sorted { $0.startTime > $1.startTime }
    }

    func cancelGig(_ g: GigRequest) {
        cfs.collection("businesses").document(g.venueId).collection("gigRequests").document(g.id).delete()
    }

    /// Mekân: bekleyen öneriler
    func fetchVenueGigRequests(_ bizId: String) async -> [GigRequest] {
        guard let s = try? await cfs.collection("businesses").document(bizId).collection("gigRequests")
            .whereField("status", isEqualTo: "pending").getDocuments() else { return [] }
        return s.documents.compactMap { try? $0.data(as: GigRequest.self) }.sorted { $0.startTime < $1.startTime }
    }

    /// Mekân: onayla → etkinlik mekânın programına eklenir
    func approveGig(_ g: GigRequest) {
        guard let biz = businessForApproval(g.venueId) else { return }
        // Değişiklik isteği: var olan etkinliği güncelle (kimliği, gidenleri, rezervasyonları korunur)
        if let cid = g.changeOf, let i = biz.events.firstIndex(where: { $0.id.uuidString == cid }) {
            var events = biz.events
            var ev = events[i]
            ev.title = g.title; ev.desc = g.desc; ev.startTime = g.startTime; ev.endTime = g.endTime
            ev.genres = g.genres; ev.entryType = g.entryType; ev.priceText = g.priceText; ev.category = g.category
            if let t = g.ticketURL, !t.isEmpty { ev.ticketURL = t; ev.ticketMode = "external" } else { ev.ticketURL = nil; ev.ticketMode = nil }
            if let p = g.posterBase64 { ev.posterBase64 = p }
            ev.artistIds = g.artistIds; ev.creatorPos = g.creatorPos
            events[i] = ev
            updateVenueEvents(bizId: biz.id, events: events)
            cfs.collection("businesses").document(g.venueId).collection("gigRequests").document(g.id)
                .updateData(["status": "approved", "decidedAt": FieldValue.serverTimestamp(), "eventId": cid]) { [weak self] error in
                    guard error == nil else { return }
                    Task { @MainActor [weak self] in self?.notify("gigStatus", ref: ["venueId": g.venueId, "gigId": g.id]) }
                }
            HapticManager.shared.simpleSuccess()
            return
        }
        var ev = NoctEvent(title: g.title, desc: g.desc, startTime: g.startTime, endTime: g.endTime, isRecurring: false, posterBase64: g.posterBase64)
        ev.lineup = g.creatorName
        ev.genres = g.genres
        ev.entryType = g.entryType
        ev.priceText = g.priceText
        if let t = g.ticketURL, !t.isEmpty { ev.ticketURL = t; ev.ticketMode = "external" }
        ev.creatorId = g.creatorId
        ev.creatorName = g.creatorName
        ev.category = g.category
        ev.artistIds = g.artistIds; ev.creatorPos = g.creatorPos
        ev.seriesId = g.seriesId; ev.seriesStopId = g.seriesStopId; ev.seriesTitle = g.seriesTitle
        updateVenueEvents(bizId: biz.id, events: biz.events + [ev])
        markSeriesStop(g, status: "confirmed", eventId: ev.id.uuidString)
        cfs.collection("businesses").document(g.venueId).collection("gigRequests").document(g.id)
            .updateData(["status": "approved", "decidedAt": FieldValue.serverTimestamp(), "eventId": ev.id.uuidString]) { [weak self] error in
                guard error == nil else { return }
                Task { @MainActor [weak self] in self?.notify("gigStatus", ref: ["venueId": g.venueId, "gigId": g.id]) }
            }
        HapticManager.shared.simpleSuccess()
    }

    func rejectGig(_ g: GigRequest, reason: String) {
        markSeriesStop(g, status: "declined", eventId: nil)
        var data: [String: Any] = ["status": "rejected", "decidedAt": FieldValue.serverTimestamp()]
        let r = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !r.isEmpty { data["rejectReason"] = String(r.prefix(200)) }
        cfs.collection("businesses").document(g.venueId).collection("gigRequests").document(g.id).updateData(data) { [weak self] error in
            guard error == nil else { return }
            Task { @MainActor [weak self] in self?.notify("gigStatus", ref: ["venueId": g.venueId, "gigId": g.id]) }
        }
    }
}

// MARK: - SANATÇI PROFİLİ = kişinin kendi profili (sanatçı modunda)
struct CreatorProfileView: View {
    @ObservedObject var manager: NoctManager
    let creatorId: String
    var showAuthFlow: Binding<Bool>? = nil
    var body: some View {
        LinkedProfileView(manager: manager, userId: manager.creator(creatorId)?.ownerId ?? creatorId)
    }
}

/// ORTAK ETKİNLİK KARTI: Bugün sayfası, mekân / sanatçı profili "Yaklaşan" ve listeler hep bunu kullanır
/// (afiş · tarih · başlık · mekân · gidenler · marka damgaları · Reklam)
struct CreatorEventRow: View {
    @ObservedObject var manager: NoctManager
    let item: FollowedEvent
    /// Üstte kimden geldiği (takip ettiğin sanatçı / mekân): fotoğraf + ad
    var source: (img: String, name: String, icon: String)? = nil
    /// Verilirse kart dokununca bunu açar ve sağda "Gidiyorum" düğmesi çıkar
    var onOpen: (() -> Void)? = nil
    var onGoing: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 12) {
            if let open = onOpen {
                Button(action: open) { content.contentShape(Rectangle()) }.buttonStyle(.plain)
            } else {
                content
            }
            if let go = onGoing {
                let st = manager.rsvp(item.spot, item.event)
                let needs = manager.needsReservation(item.spot, item.event)
                Button(action: go) {
                    Image(systemName: st == .going ? "checkmark" : (needs ? "fork.knife" : "flame.fill"))
                        .font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                        .frame(width: 38, height: 38)
                        .background(st == .going ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Circle())
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityLabel(st == .going ? Text("You're going") : (needs ? Text("Book to go") : Text("I'm going")))
            } else {
                Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
        }
        .padding(10)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .noctFeatured(RoundedRectangle(cornerRadius: 16, style: .continuous), active: item.spot.isFeatured(item.event), lineWidth: 2, sparkles: 20, sheen: false)
    }

    private var content: some View {
        HStack(spacing: 12) {
            EventPosterFill(venueId: item.spot.id, event: item.event, fallbackLogo: item.spot.img)
                .frame(width: 64, height: 84).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                if let src = source {
                    HStack(spacing: 5) {
                        ProfileCircle(imgBase64: src.img, size: 16, fallbackIcon: src.icon)
                        Text(verbatim: src.name).font(.noct(12, .bold)).foregroundColor(TonightStyle.lilac).lineLimit(1)
                    }
                }
                Text(item.event.startTime.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()).uppercased())
                    .font(.caption2).bold().foregroundColor(item.event.isLiveNow ? TonightStyle.hot : TonightStyle.lilac)
                Text(item.event.title).font(.headline).foregroundColor(NoctTheme.text).lineLimit(source == nil ? 2 : 1)
                Label(item.spot.name, systemImage: "mappin").font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                goingLine
            }
            Spacer(minLength: 0)
            BrandSealStack(keys: BrandStore.shared.eventKeys(venueId: item.spot.id, event: item.event),
                           country: NoctCountry.code(lat: item.spot.lat, lon: item.spot.lon), hideBrandIds: item.event.hideSeriesBrands ?? [], size: .small)
        }
    }

    private var goingLine: some View { EventGoingLine(manager: manager, item: item) }
}

/// Bütün etkinlik kartlarında aynı "kim gidiyor" satırı: arkadaşların fotoğrafları + toplam (binlerce kişi kısaltılır: 2,4B)
struct EventGoingLine: View {
    @ObservedObject var manager: NoctManager
    let item: FollowedEvent
    var ring: Color = NoctTheme.surface
    var big = false

    var body: some View {
        let total = manager.rsvpCount(item.spot, item.event, .going)
        let fg = manager.friendsGoing(item.spot, item.event)
        if !fg.isEmpty {
            let others = max(0, total - fg.count)
            HStack(spacing: 6) {
                HStack(spacing: big ? -8 : -6) {
                    ForEach(fg.prefix(3)) { u in
                        ProfileCircle(imgBase64: u.profileImgBase64, size: big ? 24 : 18, fallbackIcon: "person.fill")
                            .overlay(Circle().stroke(ring, lineWidth: 1.5))
                    }
                }
                Text(fg.count == 1
                     ? (others > 0 ? String(localized: "\(fg[0].shownName) and \(noctCount(others)) others are going") : String(localized: "\(fg[0].shownName) is going"))
                     : (others > 0 ? String(localized: "\(fg.count) friends and \(noctCount(others)) others are going") : String(localized: "\(fg.count) friends are going")))
                    .font(big ? .noct(13, .semibold) : .caption).foregroundColor(TonightStyle.hot).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
        } else if total > 0 {
            Label("\(noctCount(total)) going", systemImage: "flame.fill")
                .font(big ? .noct(13, .semibold) : .caption2).foregroundColor(TonightStyle.hot)
        }
    }
}

/// Bütün etkinlik kartlarında aynı katılım düğmesi: "Gidiyorum", rezervasyon gerekiyorsa "Rezervasyonla git", gidiyorsan "Gidiyorsun"
struct EventGoingButton: View {
    @ObservedObject var manager: NoctManager
    let item: FollowedEvent
    var compact = false
    let action: () -> Void

    var body: some View {
        let going = manager.rsvp(item.spot, item.event) == .going
        let needs = manager.needsReservation(item.spot, item.event)
        Button(action: action) {
            Label(going ? LocalizedStringKey("You're going") : (needs ? LocalizedStringKey("Book to go") : LocalizedStringKey("I'm going")),
                  systemImage: going ? "checkmark" : (needs ? "fork.knife" : "flame.fill"))
                .font(.noct(compact ? 13 : 15, .bold)).foregroundColor(.white)
                .frame(maxWidth: .infinity).frame(height: compact ? 38 : 46)
                .background(going && compact ? AnyShapeStyle(Color.white.opacity(0.12)) : AnyShapeStyle(TonightStyle.grad),
                            in: RoundedRectangle(cornerRadius: compact ? 19 : 14, style: .continuous))
                .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// MARK: - SANATÇI PROFİLİ OLUŞTUR / DÜZENLE
struct CreatorEditSheet: View {
    @ObservedObject var manager: NoctManager
    @State var creator: NoctCreator
    @Environment(\.dismiss) private var dismiss
    @State private var saving = false
    @State private var error: String?
    @State private var confirmDelete = false
    @State private var bio = ""
    @State private var showAreas = false
    @State private var avatarItem: PhotosPickerItem?
    @State private var interests: [String] = []

    init(manager: NoctManager, creator: NoctCreator? = nil) {
        self.manager = manager
        _creator = State(initialValue: creator ?? NoctCreator(ownerId: manager.currentUser?.id ?? "", name: ""))
    }

    private func bind(_ kp: WritableKeyPath<NoctCreator, String?>) -> Binding<String> {
        Binding(get: { creator[keyPath: kp] ?? "" }, set: { creator[keyPath: kp] = $0.isEmpty ? nil : $0 })
    }

    var body: some View {
        NoctPage(title: creator.id.isEmpty ? "New artist profile" : "Artist profile",
                 subtitle: String(localized: "How fans and venues see you on Noct."), onClose: { dismiss() }) {
            if let e = error {
                Text(e).font(.caption).foregroundColor(.red).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            // Kimlik kartı
            HStack(spacing: 14) {
                // Tek kimlik: buradaki fotoğraf hem profil hem sanatçı fotoğrafı
                PhotosPicker(selection: $avatarItem, matching: .images) {
                    ProfileCircle(imgBase64: manager.currentUser?.profileImgBase64 ?? creator.img ?? "", size: 72, fallbackIcon: creator.kindIcon)
                        .padding(3).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2.5))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "camera.fill").font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                                .frame(width: 24, height: 24).background(TonightStyle.grad, in: Circle()).overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                        }
                }.buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 5) {
                        Text(creator.name.isEmpty ? String(localized: "Stage name") : creator.name).font(.noct(18, .heavy))
                            .foregroundColor(creator.name.isEmpty ? NoctTheme.secondaryText : NoctTheme.text).lineLimit(1)
                        if creator.isVerified { Image(systemName: "checkmark.seal.fill").font(.caption).foregroundColor(TonightStyle.lilac) }
                    }
                    Text("\(creator.kindLabel) · \(noctCount(creator.followers)) followers").font(.caption).foregroundColor(TonightStyle.lilac)
                    Text("@\(manager.currentUser?.username ?? "") · tap the photo to change it").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                Text("WHO YOU ARE").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                NoctField(prompt: "Stage name", text: $creator.name, big: true)
                // Tür başvuruda onaylandı: değişmez. Alt branşlar, isim, linkler değişebilir.
                HStack(spacing: 8) {
                    Image(systemName: "lock.fill").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    Text(creator.kindLabel).font(.subheadline.bold()).foregroundColor(TonightStyle.lilac)
                    Spacer()
                }
                .padding(.horizontal, 12).padding(.vertical, 10)
                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                Text("Your type was approved with your application. To change it, write to us from Messages from Noct.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                // Konum: profildeki semtlerle aynı (tek yerden yönetilir)
                Button(action: { showAreas = true }) {
                    HStack(spacing: 12) {
                        Image(systemName: "mappin.and.ellipse").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                            .frame(width: 34, height: 34).background(TonightStyle.grad, in: Circle())
                        Text((manager.currentUser?.areas ?? []).isEmpty ? String(localized: "Pick where you're based")
                             : (manager.currentUser?.areas ?? []).map(NoctAreas.label).joined(separator: ", "))
                            .font(.noct(15, .semibold)).foregroundColor(NoctTheme.text).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                    }
                    .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }.buttonStyle(.plain)
                Text("Same areas as your profile. Changing them here changes them there too.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("BIO").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    Spacer()
                    Text("\(bio.count)/300").font(.caption2).monospacedDigit().foregroundColor(NoctTheme.secondaryText)
                }.padding(.horizontal, 4)
                NoctField(prompt: "Your sound, your story, where you've played…", text: $bio, multiline: true)
                    .onChange(of: bio) { _, v in if v.count > 300 { bio = String(v.prefix(300)) } }
                Text("This is the bio on your profile card. Edit profile shows the same text.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            }

            if let t = noctKindTags(creator.kind) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(t.title).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                        Spacer()
                        Text("\((creator.genres ?? []).count)/5").font(.noct(12, .bold)).foregroundColor(TonightStyle.lilac)
                    }.padding(.horizontal, 4)
                    Text("People who like these see you first.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                    NoctTagPicker(category: t.category, groups: t.groups,
                                  selected: Binding(get: { creator.genres ?? [] }, set: { creator.genres = $0.isEmpty ? nil : $0 }), max: 5)
                        .id(creator.kind)
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("LINKS").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                linkField("Instagram username", bind(\.instagram), "camera.fill")
                linkField("Spotify link", bind(\.spotify), "music.note")
                linkField("SoundCloud username", bind(\.soundcloud), "waveform")
                linkField("YouTube link", bind(\.youtube), "play.rectangle.fill")
                Text("They show as buttons on your profile. Leave empty what you don't use.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("WHAT YOU'RE INTO").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    Spacer()
                    Text("\(interests.count)/\(EditProfileSheet.maxInterests)").font(.noct(12, .bold)).foregroundColor(TonightStyle.lilac)
                }.padding(.horizontal, 4)
                Text("Shapes “For you” and who sees you first.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                NoctTagPicker(category: "interest", groups: EditProfileSheet.interestGroups, selected: $interests, max: EditProfileSheet.maxInterests)
            }

            SettingsToggle(icon: "person.badge.plus", tint: .blue, title: "Accept friend requests",
                           detail: "Off: fans can only follow you. You can still add your real friends yourself.",
                           isOn: Binding(get: { creator.friendRequestsOff != true }, set: { creator.friendRequestsOff = $0 ? nil : true }))
                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            if !creator.id.isEmpty {
                Button(action: { confirmDelete = true }) {
                    Text("Delete artist profile").font(.noct(14, .bold)).foregroundColor(.red)
                        .frame(maxWidth: .infinity).frame(height: 44).background(Color.red.opacity(0.1), in: Capsule())
                }.buttonStyle(.plain)
            }
            Color.clear.frame(height: 70)
        }
        .safeAreaInset(edge: .bottom) {
            let ok = !saving && !creator.name.trimmingCharacters(in: .whitespaces).isEmpty
            Button(action: {
                saving = true
                Task {
                    // Tek biyografi ve tek konum: profil ile sanatçı sayfası aynı bilgiyi kullanır
                    var c = creator
                    let b = bio.trimmingCharacters(in: .whitespacesAndNewlines)
                    c.bio = b.isEmpty ? nil : b
                    c.city = manager.artistCityFromAreas() ?? creator.city
                    error = await manager.saveCreator(c)
                    if error == nil { manager.updateProfileDetails(bio: b, interests: interests) }
                    saving = false
                    if error == nil { dismiss() }
                }
            }) {
                HStack(spacing: 8) {
                    if saving { ProgressView().tint(.white) }
                    Text(creator.id.isEmpty ? "Create" : "Save").font(.noct(16, .heavy))
                }
                .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 54)
                .background(ok ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
            }
            .buttonStyle(.plain).disabled(!ok)
            .padding(.horizontal).padding(.top, 8).padding(.bottom, 6)
            .background(LinearGradient(colors: [NoctTheme.bg.opacity(0), NoctTheme.bg], startPoint: .top, endPoint: .center).ignoresSafeArea())
        }
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showAreas) { NoctSheetWrap { NavigationStack { AreaSettingsView(manager: manager) } } }
        .onAppear {
            if bio.isEmpty { bio = manager.currentUser?.bio ?? creator.bio ?? "" }
            if interests.isEmpty { interests = manager.currentUser?.interests ?? [] }
        }
        .onChange(of: avatarItem) { _, item in
            guard let item = item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d),
                   let c = ui.noctJPEG(maxDimension: 400, maxBytes: 80_000) {
                    manager.updateProfileImage(base64: c.base64EncodedString())
                }
                avatarItem = nil
            }
        }
        .confirmationDialog("Delete this artist profile?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { manager.deleteCreator(creator); dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Followers are lost. Approved events stay on the venues' programs.") }
    }

    private func linkField(_ prompt: LocalizedStringKey, _ text: Binding<String>, _ icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundColor(TonightStyle.lilac).frame(width: 20)
            TextField(prompt, text: text).textInputAutocapitalization(.never).autocorrectionDisabled().foregroundColor(NoctTheme.text)
            if !text.wrappedValue.isEmpty { Image(systemName: "checkmark.circle.fill").font(.caption).foregroundColor(.green) }
        }
        .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

// MARK: - SANATÇI PANELİ (Profil → hesap değiştir → sanatçı)
struct CreatorDashboard: View {
    @ObservedObject var manager: NoctManager
    let creatorId: String
    @State private var requests: [GigRequest]?
    @State private var loaded = false
    @State private var showNewGig = false
    @State private var showEdit = false
    @State private var showPublic = false
    @State private var showFollowers = false
    @State private var showFeature = false

    private var c: NoctCreator? { manager.creator(creatorId) }

    var body: some View {
        if let c = c {
            let events = manager.creatorEvents(c.id)
            VStack(alignment: .leading, spacing: 18) {
                // Üst kart
                HStack(spacing: 14) {
                    ProfileCircle(imgBase64: c.img ?? "", size: 70, fallbackIcon: c.kindIcon)
                        .overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2.5))
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Text(c.name).font(.title3).bold().foregroundColor(NoctTheme.text)
                            if c.isVerified { Image(systemName: "checkmark.seal.fill").foregroundColor(TonightStyle.lilac) }
                        }
                        Text(c.kindLabel).font(.caption).foregroundColor(TonightStyle.lilac)
                        Button(action: { showFollowers = true }) {
                            Text("\(noctCount(c.followers)) followers · \(events.count) upcoming").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }.buttonStyle(.plain)
                    }
                    Spacer()
                }.padding(.horizontal)

                HStack(spacing: 8) {
                    action("New event", "plus", filled: true) { showNewGig = true }
                    action("Edit", "pencil", filled: false) { showEdit = true }
                    action("View", "eye", filled: false) { showPublic = true }
                }.padding(.horizontal)

                Button(action: { showFeature = true }) {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").foregroundStyle(TonightStyle.grad)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.isFeatured ? "You're featured" : "Get featured").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                            Text("Show up first in “Artists to follow” and on Today.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                    }
                    .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }.buttonStyle(.plain).padding(.horizontal)
                .sheet(isPresented: $showFeature) { NoctSheetWrap {
                    FeatureRequestSheet(manager: manager, options:
                        [FeatureOption(kind: "artist", title: c.name, subtitle: String(localized: "Your artist profile"), creatorId: c.id)]
                        + events.prefix(12).map {
                            FeatureOption(kind: "event", title: $0.event.title, subtitle: "\($0.spot.name) · \($0.event.startTime.formatted(.dateTime.day().month(.abbreviated)))",
                                          venueId: $0.spot.id, eventId: $0.event.id.uuidString)
                        })
                } }

                if !c.isVerified {
                    Label("Get the blue tick: complete your profile and hold your first event on Noct. We verify real profiles.", systemImage: "checkmark.seal")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal)
                }

                // Yaklaşan
                VStack(alignment: .leading, spacing: 10) {
                    Text("UPCOMING").font(.caption).bold().kerning(2).foregroundColor(NoctTheme.secondaryText)
                    if events.isEmpty {
                        Text("Nothing scheduled. Tap \"New event\", pick a venue and send it. Once the venue approves, it's on their program and your followers see it.")
                            .font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                    ForEach(events) { CreatorEventRow(manager: manager, item: $0) }
                }.padding(.horizontal)

                // Gönderilen öneriler
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("SENT TO VENUES").font(.caption).bold().kerning(2).foregroundColor(NoctTheme.secondaryText)
                        Spacer()
                        Button(action: { Task { await reload() } }) { Image(systemName: "arrow.clockwise").font(.caption) }
                    }
                    if !loaded {
                        ProgressView().frame(maxWidth: .infinity)
                    } else if requests == nil {
                        Text("Couldn't load the list right now. Try again a bit later.")
                            .font(.caption).foregroundColor(.orange)
                    } else if let list = requests?.filter({ $0.creatorId == c.id }), !list.isEmpty {
                        ForEach(list) { g in requestRow(g) }
                    } else {
                        Text("No requests yet.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                }.padding(.horizontal)

                Spacer(minLength: 100)
            }
            .padding(.top, 10)
            .task(id: creatorId) { await reload() }
            .sheet(isPresented: $showNewGig, onDismiss: { Task { await reload() } }) { NoctSheetWrap { CreateGigSheet(manager: manager, creator: c) } }
            .sheet(isPresented: $showEdit) { NoctSheetWrap { CreatorEditSheet(manager: manager, creator: c) } }
            .sheet(isPresented: $showPublic) { NoctSheetWrap { CreatorProfileView(manager: manager, creatorId: c.id) } }
            .sheet(isPresented: $showFollowers) { NoctSheetWrap { CreatorFollowersSheet(manager: manager, creatorId: c.id) } }
        }
    }

    private func reload() async {
        requests = await manager.fetchMyGigRequests()
        loaded = true
    }

    private func action(_ t: LocalizedStringKey, _ icon: String, filled: Bool, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Label(t, systemImage: icon).font(.subheadline).bold().frame(maxWidth: .infinity).frame(height: 40)
                .background(filled ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: RoundedRectangle(cornerRadius: 12))
                .foregroundColor(filled ? .white : NoctTheme.text)
        }.buttonStyle(.plain)
    }

    private func requestRow(_ g: GigRequest) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(g.title).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                Text("\(g.venueName) · \(g.startTime.formatted(.dateTime.day().month(.abbreviated).hour().minute()))")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                if g.status == "rejected", let r = g.rejectReason { Text("“\(r)”").font(.caption2).italic().foregroundColor(.red) }
            }
            Spacer()
            switch g.status {
            case "approved": Label("Approved", systemImage: "checkmark.circle.fill").font(.caption).bold().foregroundColor(.green)
            case "rejected": Label("Declined", systemImage: "xmark.circle.fill").font(.caption).bold().foregroundColor(.red)
            default:
                Menu {
                    Button(role: .destructive) { manager.cancelGig(g); requests?.removeAll { $0.id == g.id } } label: { Label("Withdraw", systemImage: "trash") }
                } label: {
                    Label("Pending", systemImage: "hourglass").font(.caption).bold().foregroundColor(.orange)
                }
            }
        }
        .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}

struct CreatorFollowersSheet: View {
    @ObservedObject var manager: NoctManager
    let creatorId: String
    @Environment(\.dismiss) private var dismiss
    @State private var users: [User] = []
    @State private var loaded = false
    @State private var profile: User?
    var body: some View {
        NoctPage(title: "Followers", subtitle: loaded ? String(localized: "\(users.count) followers") : nil, onClose: { dismiss() }) {
            NoctListSection {
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
                } else if users.isEmpty {
                    NoctEmptyState(icon: "person.2.wave.2.fill", title: "No followers yet",
                                   text: "Share your profile so people can follow your events.")
                }
                ForEach(Array(users.enumerated()), id: \.element.id) { i, u in
                    NoctPersonRow(user: u, subtitle: manager.friends.contains(where: { $0.id == u.id }) ? String(localized: "Friend") : nil,
                                  subtitleColor: TonightStyle.lilac, onTap: { profile = u }) {
                        Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                    if i < users.count - 1 { NoctRowDivider() }
                }
            }
        }
        .task { users = await manager.fetchCreatorFollowers(creatorId); loaded = true }
        .sheet(item: $profile) { it in NoctSheetWrap { UserProfileView(manager: manager, user: it) } }
    }
}

// MARK: - SANATÇI: mekâna etkinlik öner
struct CreateGigSheet: View {
    @ObservedObject var manager: NoctManager
    let creator: NoctCreator
    var editing: GigRequest? = nil        // bekleyen öneriyi düzenle
    var changeOf: FollowedEvent? = nil    // onaylı etkinlikte değişiklik iste
    @Environment(\.dismiss) private var dismiss
    @State private var artistIds: [String] = []
    @State private var creatorPos: Int = 0
    @State private var permit: String?
    @State private var permitNote = ""
    @State private var permitItem: PhotosPickerItem?
    @State private var venue: NoctSpot?
    @State private var q = ""
    @State private var title = ""
    @State private var desc = ""
    @State private var category: String?
    @State private var start = AddEventSheet.defaultStart().addingTimeInterval(86400)
    @State private var end = AddEventSheet.defaultStart().addingTimeInterval(86400 + 4 * 3600)
    @State private var genres: [String] = []
    @State private var entryTab = 0
    @State private var price = ""
    @State private var ticket = ""
    @State private var poster: String?
    @State private var sending = false
    @State private var error: String?
    @State private var sent = false
    @State private var loaded = false
    @State private var placeResults: [NoctSpot] = []   // OpenStreetMap: stadyum, tiyatro, meydan... (dünya çapında)

    /// Önce daha önce çaldığım / öneri gönderdiğim mekânlar, sonra yönetilen mekânlar
    private var venues: [NoctSpot] {
        let t = q.trimmingCharacters(in: .whitespaces)
        let mine = Set(creator.gigVenues ?? [])
        let extra: [NoctSpot] = placeResults.filter { p in !manager.activeHotspots.contains(where: { $0.id == p.id || $0.osmRef == p.id }) }
        let local: [NoctSpot] = Array(manager.activeHotspots
            .filter { (t.isEmpty || $0.name.localizedCaseInsensitiveContains(t) || $0.areaDistrict.localizedCaseInsensitiveContains(t)) }
            .sorted { a, b in
                let ra = (mine.contains(a.id) ? 0 : 2) + (a.acceptsProposals ? 0 : 1), rb = (mine.contains(b.id) ? 0 : 2) + (b.acceptsProposals ? 0 : 1)
                return ra != rb ? ra < rb : a.name < b.name
            }.prefix(t.isEmpty ? 6 : 20))
        return local + extra
    }
    private var canSend: Bool {
        !sending && venue?.acceptsProposals == true && !title.trimmingCharacters(in: .whitespaces).isEmpty && end > Date()
            && (venue?.needsPermit != true || permit != nil || changeOf != nil)
    }

    var body: some View {
        if sent {
            ZStack {
                NoctFormBackground()
                VStack(spacing: 14) {
                    Image(systemName: "paperplane.circle.fill").font(.system(size: 64)).foregroundStyle(TonightStyle.grad)
                    Text(changeOf != nil ? String(localized: "Change sent to \(venue?.name ?? "")") : String(localized: "Sent to \(venue?.name ?? "")")).font(.title3).bold().foregroundColor(NoctTheme.text)
                    Text("The venue's team will review it. Once approved, it goes on their program, on your page and to your followers.")
                        .font(.subheadline).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center).padding(.horizontal, 30)
                    Button(action: { dismiss() }) {
                        Text("Done").font(.noct(16, .heavy)).foregroundColor(.white)
                            .padding(.horizontal, 40).frame(height: 48).background(TonightStyle.grad, in: Capsule())
                    }.buttonStyle(.plain).padding(.top, 10)
                }
            }
        } else {
            form
        }
    }

    private var form: some View {
        NoctPage(title: changeOf != nil ? "Request a change" : (editing != nil ? "Edit proposal" : "Propose an event"),
                 subtitle: changeOf != nil ? String(localized: "Change what you need. The venue approves it and the event updates for everyone who's going.")
                                           : String(localized: "Pick the venue, describe the event. Their team approves and it goes live for both of you."), onClose: { dismiss() }) {
            if let e = error {
                Text(e).font(.caption).foregroundColor(.red).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            // 1 · MEKÂN
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 1, title: "WHERE", done: venue != nil)
                if let v = venue {
                    HStack(spacing: 12) {
                        ProfileCircle(imgBase64: v.img, size: 50, fallbackIcon: "building.2.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(v.name).font(.noct(17, .heavy)).foregroundColor(NoctTheme.text)
                            Text(v.needsPermit ? String(localized: "Public place · Noct reviews your event")
                                 : (!v.acceptsProposals ? String(localized: "Not managed on Noct yet, nobody can approve") : v.displayType))
                                .font(.caption).foregroundColor(!v.acceptsProposals ? .orange : (v.isPublic ? TonightStyle.lilac : NoctTheme.secondaryText)).lineLimit(2)
                        }
                        Spacer()
                        if changeOf == nil {
                            Button(action: { withAnimation { venue = nil } }) {
                                Text("Change").font(.caption).bold().foregroundColor(.white)
                                    .padding(.horizontal, 12).frame(height: 30).background(Color.white.opacity(0.12), in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(TonightStyle.lilac.opacity(0.4), lineWidth: 1))
                } else {
                    NoctSearchField(text: $q, prompt: "Search venues or public places")
                        .task(id: q) {
                            let t = q.trimmingCharacters(in: .whitespaces)
                            guard t.count >= 3 else { placeResults = []; return }
                            try? await Task.sleep(nanoseconds: 700_000_000)
                            guard !Task.isCancelled else { return }
                            let near = manager.osmSpots.filter { $0.name.localizedCaseInsensitiveContains(t) }
                            let far = await manager.searchPublicPlaces(t)
                            guard !Task.isCancelled else { return }
                            var seen = Set<String>()
                            placeResults = (near + far).filter { seen.insert($0.id).inserted }.prefix(10).map { $0 }
                        }
                    NoctListSection {
                        if venues.isEmpty { NoctEmptyState(icon: "magnifyingglass", title: "No venue found") }
                        ForEach(Array(venues.enumerated()), id: \.element.id) { i, s in
                            if i > 0 { NoctRowDivider(inset: 66) }
                            Button(action: { withAnimation { venue = s; q = "" } }) {
                                HStack(spacing: 12) {
                                    ProfileCircle(imgBase64: s.img, size: 42, fallbackIcon: "building.2.fill")
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(s.name).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                        Text(s.isPublic ? String(localized: "Public place · \(s.displayType)")
                                             : (!s.acceptsProposals ? String(localized: "Not on Noct yet")
                                             : ((creator.gigVenues ?? []).contains(s.id) ? String(localized: "You've worked with them") : s.displayType)))
                                            .font(.caption).foregroundColor(!s.acceptsProposals ? NoctTheme.secondaryText : TonightStyle.lilac).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(TonightStyle.grad).opacity(s.acceptsProposals ? 1 : 0.3)
                                }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            if venue?.needsPermit == true && changeOf == nil {
                VStack(alignment: .leading, spacing: 10) {
                    NoctStepTitle(n: 1, title: "PERMISSION", done: permit != nil)
                    Text("This is a public place, so Noct checks that you're allowed to hold the event here. Add a photo of the permit, rental contract or confirmation from whoever runs the place. Only Noct sees it.")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                    PhotosPicker(selection: $permitItem, matching: .images) {
                        HStack(spacing: 12) {
                            ZStack {
                                if let p = permit, let ui = NoctImageCache.shared.image(for: p) { Image(uiImage: ui).resizable().scaledToFill() }
                                else { Color.white.opacity(0.06); Image(systemName: "doc.badge.plus").font(.title2).foregroundColor(TonightStyle.lilac) }
                            }
                            .frame(width: 64, height: 80).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(permit == nil ? "Add the document" : "Change the document").font(.noct(15, .heavy)).foregroundColor(NoctTheme.text)
                                Text("Permit, contract or written OK. A clear photo is enough.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                            }
                            Spacer(minLength: 0)
                            if permit != nil { Image(systemName: "checkmark.circle.fill").foregroundColor(.green) }
                        }
                        .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }.buttonStyle(.plain)
                    NoctField(prompt: "Note (optional), e.g. Municipality permit dated 12 June", text: $permitNote, icon: "text.alignleft")
                }
                .onChange(of: permitItem) { _, it in
                    guard let it = it else { return }
                    Task {
                        if let d = try? await it.loadTransferable(type: Data.self), let ui = UIImage(data: d),
                           let c = ui.noctJPEG(maxDimension: 1400, maxBytes: 300_000) { permit = c.base64EncodedString() }
                        permitItem = nil
                    }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 2, title: "WHAT KIND OF EVENT?", done: category != nil)
                NoctCategoryChips(selection: $category)
                Text("Not shown on the event. It only helps Noct suggest it to the right people.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                    .onChange(of: category) { _, c in noctDaytimeShift(c, &start, &end) }
            }
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 3, title: "NAME & POSTER", done: !title.trimmingCharacters(in: .whitespaces).isEmpty && poster != nil)
                NoctField(prompt: "Event name", text: $title, big: true)
                NoctPosterField(poster: $poster, maxBytes: 180_000, hasExisting: changeOf != nil) {
                    if let f = changeOf { EventPosterFill(venueId: f.spot.id, event: f.event, fallbackLogo: f.spot.img) }
                }
                NoctField(prompt: "Description (optional)", text: $desc, multiline: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 4, title: "WHEN", done: true,
                              trailing: "\(start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())) – \(end.formatted(date: .omitted, time: .shortened))")
                NoctWhenPicker(start: $start, end: $end)
            }
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 5, title: creator.isOrganizer ? "LINEUP" : "WITH OTHER ARTISTS?", done: !artistIds.isEmpty, trailing: artistIds.isEmpty ? nil : "\(artistIds.count)")
                Text(creator.isOrganizer ? "Add the artists playing. Each gets an invite and it shows on their page once they accept."
                                         : "Playing with someone? Add them, they get an invite.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                NoctArtistPicker(manager: manager, ids: $artistIds, exclude: creator.id,
                                 pinned: creator.isOrganizer ? nil : creator.id, pinnedPos: $creatorPos)
            }
            if noctCategoryHasMusic(category) {
                VStack(alignment: .leading, spacing: 10) {
                    NoctStepTitle(n: 6, title: "MUSIC", done: !genres.isEmpty, trailing: genres.isEmpty ? nil : "\(genres.count)/4")
                    NoctGenrePicker(genres: $genres)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: noctCategoryHasMusic(category) ? 7 : 6, title: "ENTRY & TICKETS", done: entryTab != 0)
                NoctPillPicker(options: ["Not set", "Free", "Paid"], selection: $entryTab)
                if entryTab == 2 { NoctField(prompt: "Price, e.g. 400₺", text: $price, icon: "banknote") }
                HStack(spacing: 10) {
                    Image(systemName: "ticket.fill").font(.system(size: 14, weight: .semibold)).foregroundColor(TonightStyle.lilac).frame(width: 20)
                    TextField("Ticket link (optional)", text: $ticket)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().foregroundColor(NoctTheme.text)
                }
                .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            Color.clear.frame(height: 70)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: send) {
                HStack(spacing: 8) {
                    if sending { ProgressView().tint(.white) } else { Image(systemName: "paperplane.fill") }
                    Text(venue == nil ? LocalizedStringKey("Pick a venue first")
                         : (venue?.needsPermit == true && permit == nil && changeOf == nil ? LocalizedStringKey("Add the permission document")
                            : LocalizedStringKey("Send to \(venue?.name ?? "")")))
                }
                .font(.noct(16, .heavy)).foregroundColor(.white).lineLimit(1)
                .frame(maxWidth: .infinity).frame(height: 54)
                .background(canSend ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
            }
            .buttonStyle(.plain).disabled(!canSend)
            .padding(.horizontal).padding(.top, 8).padding(.bottom, 6)
            .background(LinearGradient(colors: [NoctTheme.bg.opacity(0), NoctTheme.bg], startPoint: .top, endPoint: .center).ignoresSafeArea())
        }
        .presentationDragIndicator(.visible)
        .onAppear(perform: prefill)
    }

    private func prefill() {
        guard !loaded else { return }
        loaded = true
        if let f = changeOf {
            let e = f.event
            venue = f.spot; title = e.title; desc = e.desc; category = e.category; start = e.startTime; end = e.endTime
            genres = e.genres ?? []; entryTab = e.entryType == "free" ? 1 : (e.entryType == "paid" ? 2 : 0)
            price = e.priceText ?? ""; ticket = e.ticketURL ?? ""; artistIds = e.artistIds ?? []; creatorPos = e.creatorPos ?? 0
        } else if let g = editing {
            venue = manager.activeHotspots.first { $0.id == g.venueId }
            title = g.title; desc = g.desc; category = g.category; start = g.startTime; end = g.endTime
            genres = g.genres ?? []; entryTab = g.entryType == "free" ? 1 : (g.entryType == "paid" ? 2 : 0)
            price = g.priceText ?? ""; ticket = g.ticketURL ?? ""; poster = g.posterBase64; artistIds = g.artistIds ?? []; creatorPos = g.creatorPos ?? 0
            permit = g.permitBase64; permitNote = g.permitNote ?? ""
        } else {
            genres = Array((creator.genres ?? []).prefix(4))
        }
    }

    private func send() {
        guard let v = venue, let me = manager.currentUser?.id else { return }
        sending = true
        var g = GigRequest(creatorId: creator.id, creatorName: creator.name, ownerId: me, venueId: v.id, venueName: v.name,
                           title: String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)),
                           desc: String(desc.prefix(500)), startTime: start, endTime: end)
        g.genres = (genres.isEmpty || !noctCategoryHasMusic(category)) ? nil : genres
        g.category = category
        g.entryType = entryTab == 1 ? "free" : (entryTab == 2 ? "paid" : nil)
        g.priceText = entryTab == 2 && !price.isEmpty ? price : nil
        let link = ticket.trimmingCharacters(in: .whitespaces)
        g.ticketURL = link.isEmpty ? nil : (link.hasPrefix("http") ? link : "https://" + link)
        g.posterBase64 = poster
        g.artistIds = artistIds.isEmpty ? nil : artistIds
        g.creatorPos = (creator.isOrganizer || creatorPos == 0) ? nil : min(creatorPos, artistIds.count)
        g.changeOf = changeOf?.event.id.uuidString
        if v.needsPermit {
            g.permitBase64 = permit
            let n = permitNote.trimmingCharacters(in: .whitespacesAndNewlines)
            g.permitNote = n.isEmpty ? nil : String(n.prefix(200))
        }
        Task {
            // Haritadan gelen (henüz kaydedilmemiş) kamuya açık alan: önce Noct'a kaydedilir
            if v.id.hasPrefix("osm_"), let e = await manager.materializePlace(v) { error = e; sending = false; return }
            if let old = editing { error = await manager.resubmitGig(old: old, new: g) }
            else { error = await manager.submitGig(g) }
            sending = false
            if error == nil { withAnimation { sent = true } }
        }
    }
}

// MARK: - MEKÂN: sanatçı önerileri
struct VenueGigRequestsSheet: View {
    @ObservedObject var manager: NoctManager
    let bizId: String
    var publicMode: Bool = false   // admin: kamuya açık alanlara gelen öneriler
    @Environment(\.dismiss) private var dismiss
    @State private var list: [GigRequest] = []
    @State private var loaded = false
    @State private var rejecting: GigRequest?
    @State private var reason = ""
    @State private var artist: String?
    @State private var permitView: ViewerItem?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if loaded && list.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "music.mic").font(.system(size: 36)).foregroundColor(NoctTheme.secondaryText)
                            Text("No artist requests").font(.headline).foregroundColor(NoctTheme.text)
                            Text("When an artist or organizer proposes an event at your venue, it shows up here for you to approve.")
                                .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
                        }.padding(.top, 60).padding(.horizontal, 30)
                    }
                    ForEach(list) { g in card(g) }
                }.padding()
            }
            .overlay { if !loaded { ProgressView() } }
            .background(NoctTheme.bg)
            .navigationTitle(publicMode ? "Public place events" : "Artist requests").navigationBarTitleDisplayMode(.inline)
            .task { list = publicMode ? await manager.fetchPublicGigRequests() : await manager.fetchVenueGigRequests(bizId); loaded = true }
            .alert("Decline this request?", isPresented: Binding(get: { rejecting != nil }, set: { if !$0 { rejecting = nil } })) {
                TextField("Reason (the artist sees this)", text: $reason)
                Button("Decline", role: .destructive) {
                    if let g = rejecting { manager.rejectGig(g, reason: reason); list.removeAll { $0.id == g.id } }
                    reason = ""
                }
                Button("Cancel", role: .cancel) { reason = "" }
            }
            .sheet(item: Binding(get: { artist.map { IdBox(id: $0) } }, set: { artist = $0?.id })) { b in NoctSheetWrap { CreatorProfileView(manager: manager, creatorId: b.id) } }
            .fullScreenCover(item: $permitView) { PhotoViewer(image: $0.image, seconds: nil) }
        }
    }

    private func card(_ g: GigRequest) -> some View {
        let c = manager.creator(g.creatorId)
        return VStack(alignment: .leading, spacing: 12) {
            if let st = g.seriesTitle, !st.isEmpty {
                Label("Date of the series “\(st)”", systemImage: "point.3.connected.trianglepath.dotted")
                    .font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                    .padding(.horizontal, 10).padding(.vertical, 5).background(TonightStyle.lilac.opacity(0.12), in: Capsule())
            }
            if g.ownerId != c?.ownerId, let m = c?.managerIds, !m.isEmpty, (c?.delegates?["gigs"] ?? []).contains(g.ownerId) {
                Label("Sent by the artist's manager", systemImage: "person.badge.key.fill").font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
            Button(action: { artist = g.creatorId }) {
                HStack(spacing: 10) {
                    ProfileCircle(imgBase64: c?.img ?? "", size: 40, fallbackIcon: c?.kindIcon ?? "music.mic")
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(g.creatorName).bold().foregroundColor(NoctTheme.text)
                            if c?.isVerified == true { Image(systemName: "checkmark.seal.fill").font(.caption).foregroundColor(TonightStyle.lilac) }
                        }
                        Text("\(c?.kindLabel ?? "") · \(noctCount(c?.followers ?? 0)) followers").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
            }.buttonStyle(.plain)
            HStack(alignment: .top, spacing: 12) {
                if let p = g.posterBase64, let ui = NoctImageCache.shared.image(for: p) {
                    Image(uiImage: ui).resizable().scaledToFill().frame(width: 72, height: 96).clipShape(RoundedRectangle(cornerRadius: 10))
                }
                VStack(alignment: .leading, spacing: 4) {
                    if publicMode { Label(g.venueName, systemImage: "mappin.circle.fill").font(.noct(11, .heavy)).foregroundColor(TonightStyle.lilac) }
                    if g.changeOf != nil {
                        Label("CHANGE REQUEST", systemImage: "arrow.triangle.2.circlepath").font(.noct(10, .heavy)).foregroundColor(.orange)
                    }
                    if let c = g.category { Text(noctLoc(c).uppercased()).font(.noct(10, .heavy)).kerning(1).foregroundColor(TonightStyle.lilac) }
                    Text(g.title).font(.headline).foregroundColor(NoctTheme.text)
                    Text(g.startTime.formatted(.dateTime.weekday(.wide).day().month().hour().minute())).font(.caption).bold().foregroundColor(TonightStyle.lilac)
                    Text("\(Int(g.endTime.timeIntervalSince(g.startTime) / 3600)) h · \(g.entryType == "paid" ? (g.priceText ?? String(localized: "Paid")) : String(localized: "Free"))")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText)
                    if let gs = g.genres, !gs.isEmpty { Text(gs.joined(separator: " · ")).font(.caption2).foregroundColor(NoctTheme.secondaryText) }
                    if !g.desc.isEmpty { Text(g.desc).font(.caption).foregroundColor(NoctTheme.text).lineLimit(3) }
                    if publicMode {
                        if let p = g.permitBase64, let ui = NoctImageCache.shared.image(for: p) {
                            Button(action: { permitView = ViewerItem(image: ui, seconds: nil) }) {
                                Label("See permission document", systemImage: "doc.text.magnifyingglass").font(.caption).bold().foregroundColor(.white)
                                    .padding(.horizontal, 12).frame(height: 30).background(TonightStyle.grad, in: Capsule())
                            }.buttonStyle(.plain)
                        } else {
                            Label("No document attached", systemImage: "exclamationmark.triangle.fill").font(.caption).bold().foregroundColor(.orange)
                        }
                        if let n = g.permitNote { Text("“\(n)”").font(.caption2).italic().foregroundColor(NoctTheme.secondaryText) }
                    }
                    let names = (g.artistIds ?? []).compactMap { manager.creator($0)?.name }
                    if !names.isEmpty { Label(names.joined(separator: ", "), systemImage: "person.2.fill").font(.caption2).foregroundColor(TonightStyle.lilac).lineLimit(2) }
                }
            }
            HStack(spacing: 10) {
                Button(action: { rejecting = g }) {
                    Text("Decline").bold().frame(maxWidth: .infinity).frame(height: 42)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12)).foregroundColor(NoctTheme.text)
                }.buttonStyle(.plain)
                Button(action: { manager.approveGig(g); withAnimation { list.removeAll { $0.id == g.id } } }) {
                    Label("Approve", systemImage: "checkmark").bold().frame(maxWidth: .infinity).frame(height: 42)
                        .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 12)).foregroundColor(.white)
                }.buttonStyle(.plain)
            }
        }
        .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

struct IdBox: Identifiable { let id: String }

// MARK: - KEŞFET: sanatçılar
struct CreatorDiscoverSheet: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var genre: String?   // sanatçı çeşidi: dj, band, actor...
    @State private var open: String?
    @State private var showCreate = false
    @State private var showAll = false

    private var query: String { q.trimmingCharacters(in: .whitespaces) }
    private func hit(_ c: NoctCreator) -> Bool {
        (genre == nil || c.kind == genre! || (genre == "actor" && c.kind == "actor / theatre"))
        && (query.isEmpty || NoctSearch.matches(query, in: [c.name, c.kindLabel, c.city ?? ""] + (c.genres ?? []) + (c.genres ?? []).map { noctLoc($0) }))
    }
    /// Sıralama: adı yazılanla başlayanlar > takip ettiklerim > öne çıkanlar > takipçi sayısı
    private func score(_ c: NoctCreator) -> Double {
        var s = Double(min(c.followers, 100_000)) / 10_000
        if !query.isEmpty {
            let qn = NoctSearch.fold(query), n = NoctSearch.fold(c.name)
            if n == qn { s += 100 } else if n.hasPrefix(qn) { s += 50 } else if NoctSearch.words(c.name).contains(where: { $0.hasPrefix(qn) }) { s += 30 }
        }
        if manager.isFollowingCreator(c.id) { s += 20 }
        if c.isFeatured { s += 8 }
        if c.isVerified { s += 3 }
        return s
    }
    /// Noct'ta olan sanatçı çeşitleri (DJ, grup, oyuncu, komedyen...): sadece en az bir kişi varsa çip çıkar
    private var topGenres: [String] {
        let have = Set(manager.creators.map { $0.kind == "actor / theatre" ? "actor" : $0.kind })
        return NoctCreator.kinds.map { $0.0 }.filter { have.contains($0) }
    }
    private var suggested: [NoctCreator] { manager.suggestedCreators.filter(hit) }
    private var following: [NoctCreator] { manager.creators.filter { manager.isFollowingCreator($0.id) && hit($0) } }
    private var results: [NoctCreator] { manager.creators.filter { !$0.isManager && hit($0) }.sorted { score($0) > score($1) } }

    var body: some View {
        NoctPage(title: "Artists", subtitle: String(localized: "Follow artists and see their events first."), onClose: { dismiss() }) {
            NoctSearchField(text: $q, prompt: "Search artists, genres or cities")
            if topGenres.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        genreChip(nil, String(localized: "All"))
                        ForEach(topGenres, id: \.self) { g in genreChip(g, NoctCreator(ownerId: "", name: "", kind: g).kindLabel) }
                    }.padding(.vertical, 2)
                }
            }
            if query.isEmpty && genre == nil {
                if !suggested.isEmpty {
                    NoctListSection(title: "FOR YOU", footer: "Based on your taste, upcoming events and who's popular.") {
                        rows(Array(suggested.prefix(showAll ? 40 : 8)))
                        if suggested.count > 8 && !showAll {
                            NoctRowDivider(inset: 0)
                            Button(action: { withAnimation { showAll = true } }) {
                                Text("Show more").font(.noct(14, .bold)).foregroundColor(TonightStyle.lilac)
                                    .frame(maxWidth: .infinity).frame(height: 44)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if !following.isEmpty {
                    NoctListSection(title: "FOLLOWING", trailing: "\(following.count)") { rows(following) }
                }
                if manager.creators.isEmpty {
                    NoctListSection { NoctEmptyState(icon: "music.mic", title: "No artists yet", text: "Artists who join Noct show up here.") }
                }
            } else {
                let r = results
                NoctListSection(title: "RESULTS", trailing: "\(r.count)") {
                    if r.isEmpty { NoctEmptyState(icon: "magnifyingglass", title: "No artist found") }
                    rows(Array(r.prefix(60)))
                }
            }
            if manager.myArtist == nil && !manager.isGuest {
                Button(action: { showCreate = true }) {
                    HStack(spacing: 12) {
                        Image(systemName: "music.mic").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                            .frame(width: 42, height: 42).background(Color.white.opacity(0.2), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Artist, instructor or organizer?").font(.noct(15, .heavy)).foregroundColor(.white)
                            Text(manager.pendingCreatorClaim != nil ? String(localized: "Your application is being reviewed") : String(localized: "Apply for an artist profile"))
                                .font(.caption).foregroundColor(.white.opacity(0.85))
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(.white)
                    }
                    .padding(14).background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }.buttonStyle(.plain)
            }
        }
        .presentationDragIndicator(.visible)
        .sheet(item: Binding(get: { open.map { IdBox(id: $0) } }, set: { open = $0?.id })) { b in NoctSheetWrap { CreatorProfileView(manager: manager, creatorId: b.id) } }
        .sheet(isPresented: $showCreate) { NoctSheetWrap { CreatorApplySheet(manager: manager) } }
    }

    private func genreChip(_ g: String?, _ label: String) -> some View {
        Button(action: { withAnimation(.easeInOut(duration: 0.15)) { genre = g } }) {
            Text(label).font(.noct(13, .semibold)).foregroundColor(.white)
                .padding(.horizontal, 14).frame(height: 34)
                .background(genre == g ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: Capsule())
        }.buttonStyle(.plain)
    }

    @ViewBuilder private func rows(_ list: [NoctCreator]) -> some View {
        ForEach(Array(list.enumerated()), id: \.element.id) { i, c in
            if i > 0 { NoctRowDivider() }
            HStack(spacing: 12) {
                Button(action: { open = c.id }) {
                    HStack(spacing: 12) {
                        ProfileCircle(imgBase64: c.img ?? "", size: 46, fallbackIcon: c.kindIcon)
                            .overlay(Circle().stroke(c.isFeatured ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.clear), lineWidth: 2))
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(c.name).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                if c.isVerified { Image(systemName: "checkmark.seal.fill").font(.caption).foregroundColor(TonightStyle.lilac) }
                            }
                            let up = manager.creatorEvents(c.id).count
                            Text([c.kindLabel, (c.genres ?? []).prefix(2).map { noctLoc($0) }.joined(separator: ", "),
                                  up > 0 ? String(localized: "\(up) upcoming") : ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                if c.ownerId != manager.currentUser?.id && !manager.isGuest {
                    let f = manager.isFollowingCreator(c.id)
                    Button(action: { manager.toggleFollowCreator(c.id); HapticManager.shared.lightImpact() }) {
                        Text(f ? "Following" : "Follow").font(.caption).bold().foregroundColor(.white)
                            .padding(.horizontal, 14).frame(height: 30)
                            .background(f ? AnyShapeStyle(Color.white.opacity(0.1)) : AnyShapeStyle(TonightStyle.grad), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 10)
        }
    }
}

// MARK: - TAKİP ETTİKLERİM (sanatçılar + mekânlar)
struct FollowingSheet: View {
    @ObservedObject var manager: NoctManager
    let user: User
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var openCreator: String?
    @State private var openVenue: NoctSpot?
    private var isMe: Bool { user.id == manager.currentUser?.id }
    private var artists: [NoctCreator] { (user.followingCreators ?? []).compactMap { manager.creator($0) } }
    private var venues: [NoctSpot] { (user.followedVenues ?? []).compactMap { id in manager.activeHotspots.first { $0.id == id } } }

    var body: some View {
        NoctPage(title: "Following", subtitle: String(localized: "\(artists.count) artists · \(venues.count) venues"), onClose: { dismiss() }) {
            NoctPillPicker(options: ["Artists", "Venues"], selection: $tab)
            NoctListSection {
                if tab == 0 {
                    if artists.isEmpty { NoctEmptyState(icon: "music.mic", title: "Not following any artists yet") }
                    ForEach(Array(artists.enumerated()), id: \.element.id) { i, c in
                        placeRow(img: c.img ?? "", icon: c.kindIcon, name: c.name, sub: c.kindLabel, verified: true,
                                 open: { openCreator = c.id }, unfollow: isMe ? { manager.toggleFollowCreator(c.id) } : nil)
                        if i < artists.count - 1 { NoctRowDivider() }
                    }
                } else {
                    if venues.isEmpty { NoctEmptyState(icon: "building.2", title: "Not following any venues yet") }
                    ForEach(Array(venues.enumerated()), id: \.element.id) { i, s in
                        placeRow(img: s.img, icon: "building.2.fill", name: s.name, sub: s.displayType, verified: false,
                                 open: { openVenue = s }, unfollow: isMe ? { manager.toggleFollow(s.id) } : nil)
                        if i < venues.count - 1 { NoctRowDivider() }
                    }
                }
            }
        }
        .sheet(item: Binding(get: { openCreator.map { IdBox(id: $0) } }, set: { openCreator = $0?.id })) { b in NoctSheetWrap { CreatorProfileView(manager: manager, creatorId: b.id) } }
        .sheet(item: $openVenue) { s in NoctSheetWrap { VenueDetailView(manager: manager, spot: s, showAuthFlow: .constant(false)) } }
    }

    private func placeRow(img: String, icon: String, name: String, sub: String, verified: Bool,
                          open: @escaping () -> Void, unfollow: (() -> Void)?) -> some View {
        HStack(spacing: 12) {
            Button(action: open) {
                HStack(spacing: 12) {
                    ProfileCircle(imgBase64: img, size: 46, fallbackIcon: icon)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 4) {
                            Text(name).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                            if verified { Image(systemName: "checkmark.seal.fill").font(.system(size: 11)).foregroundColor(TonightStyle.lilac) }
                        }
                        Text(sub).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if let u = unfollow {
                Button(action: u) {
                    Text("Following").font(.caption).bold().foregroundColor(NoctTheme.text)
                        .padding(.horizontal, 12).frame(height: 30).background(Color.white.opacity(0.08), in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}

// MARK: - Etkinlik detayında sanatçı satırı
struct EventArtistRow: View {
    @ObservedObject var manager: NoctManager
    let creatorId: String
    @State private var open = false
    var body: some View {
        if let c = manager.creator(creatorId) {
            HStack(spacing: 12) {
                Button(action: { open = true }) {
                    HStack(spacing: 12) {
                        ProfileCircle(imgBase64: c.img ?? "", size: 46, fallbackIcon: c.kindIcon)
                            .overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("ARTIST").font(.caption2).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
                            HStack(spacing: 4) {
                                Text(c.name).bold().foregroundColor(NoctTheme.text)
                                if c.isVerified { Image(systemName: "checkmark.seal.fill").font(.caption).foregroundColor(TonightStyle.lilac) }
                            }
                            Text("\(c.kindLabel) · \(noctCount(c.followers)) followers").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                    }
                }.buttonStyle(.plain)
                Spacer()
                if !manager.isGuest && c.ownerId != manager.currentUser?.id {
                    let f = manager.isFollowingCreator(c.id)
                    Button(action: { manager.toggleFollowCreator(c.id) }) {
                        Text(f ? "Following" : "Follow").font(.caption).bold().foregroundColor(f ? NoctTheme.text : .white)
                            .padding(.horizontal, 14).frame(height: 32)
                            .background(f ? AnyShapeStyle(Color.white.opacity(0.08)) : AnyShapeStyle(TonightStyle.grad), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .sheet(isPresented: $open) { NoctSheetWrap { CreatorProfileView(manager: manager, creatorId: c.id) } }
        }
    }
}

// MARK: - Bu Gece: sanatçı balonları
struct CreatorBubbles: View {
    @ObservedObject var manager: NoctManager
    let creators: [NoctCreator]
    @State private var open: String?
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(creators) { c in
                    Button(action: { open = c.id }) {
                        VStack(spacing: 5) {
                            ProfileCircle(imgBase64: c.img ?? "", size: 64, fallbackIcon: c.kindIcon)
                                .padding(3).overlay(Circle().stroke((c.heat ?? 0) > 0 && !c.isFeatured ? AnyShapeStyle(NoctHeat.warm) : AnyShapeStyle(TonightStyle.grad), lineWidth: 2.5))
                                .shadow(color: (c.heat ?? 0) > 0 ? NoctHeat.warmColor.opacity((c.heat ?? 0) >= 2 ? 0.7 : 0.45) : .clear, radius: 10)
                                .noctFeatured(Circle(), active: c.isFeatured, lineWidth: 2.5, sparkles: 10, sheen: false)
                                .overlay(alignment: .bottomTrailing) {
                                    if c.isVerified { Image(systemName: "checkmark.seal.fill").font(.system(size: 14)).foregroundColor(TonightStyle.lilac).background(NoctTheme.bg, in: Circle()) }
                                }
                            Text(c.name).font(.caption).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                            if (c.heat ?? 0) >= 2 && !c.isFeatured {
                                Text("🔥 On fire").font(.noct(10, .bold)).foregroundColor(NoctHeat.warmColor).lineLimit(1)
                            } else {
                                Text((c.genres ?? []).first.map { noctLoc($0) } ?? c.kindLabel).font(.noct(10, .regular)).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                            }
                        }.frame(width: 78)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal).padding(.vertical, 4)
        }
        .sheet(item: Binding(get: { open.map { IdBox(id: $0) } }, set: { open = $0?.id })) { b in NoctSheetWrap { CreatorProfileView(manager: manager, creatorId: b.id) } }
    }
}

// MARK: - SANATÇI BAŞVURUSU (herkes açamaz: kanıt + admin onayı)
// Kanıt: 1) Instagram biyografisine geçici doğrulama kodu (hesabın sahibi olduğunu kanıtlar)
//        2) Sanatçılar için Spotify / SoundCloud / YouTube linki, influencer'lar için takipçi sayısı
//        3) İsteğe bağlı: etkinlik afişi / basın linki / menajer iletişimi
// Admin linkleri ve Instagram'daki kodu kontrol eder → onaylar → profil açılır (mavi tikli).

struct CreatorClaim: Codable, Identifiable {
    var id: String = UUID().uuidString
    var userId: String
    var username: String
    var name: String
    var kind: String
    var genres: [String]? = nil
    var city: String? = nil
    var instagram: String
    var code: String
    var musicLink: String? = nil
    var followers: String? = nil
    var extraLink: String? = nil
    var note: String? = nil
    var status: String = "pending"     // pending / approved / rejected
    var rejectReason: String? = nil
    var creatorId: String? = nil
    var createdAt: Date = Date()
    
    var instagramURL: URL? {
        let h = instagram.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespaces)
        return URL(string: h.hasPrefix("http") ? h : "https://instagram.com/\(h)")
    }
    static func newCode() -> String {
        let chars = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return "NOCT-" + String((0..<5).map { _ in chars.randomElement()! })
    }
}

extension NoctManager {
    private var afs: Firestore { Firestore.firestore() }
    
    func applyCreator(_ c: CreatorClaim) async -> String? {
        do {
            try afs.collection("creatorClaims").document(c.id).setData(from: c)
            myCreatorClaims.insert(c, at: 0)
            let cid = c.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.notify("adminClaim", ref: ["col": "creatorClaims", "id": cid]) }
            HapticManager.shared.simpleSuccess()
            return nil
        } catch { return String(localized: "Couldn't send: \(error.localizedDescription)") }
    }
    
    func loadMyCreatorClaims() async {
        guard let me = currentUser?.id,
              let s = try? await afs.collection("creatorClaims").whereField("userId", isEqualTo: me).getDocuments() else { return }
        myCreatorClaims = s.documents.compactMap { try? $0.data(as: CreatorClaim.self) }.sorted { $0.createdAt > $1.createdAt }
    }
    
    var pendingCreatorClaim: CreatorClaim? { myCreatorClaims.first { $0.status == "pending" } }
    
    func withdrawCreatorClaim(_ c: CreatorClaim) {
        afs.collection("creatorClaims").document(c.id).delete()
        myCreatorClaims.removeAll { $0.id == c.id }
    }
    
    // Admin
    func loadAdminCreatorClaims() async {
        guard isAdmin, let s = try? await afs.collection("creatorClaims").whereField("status", isEqualTo: "pending").getDocuments() else { return }
        adminCreatorClaims = s.documents.compactMap { try? $0.data(as: CreatorClaim.self) }.sorted { $0.createdAt < $1.createdAt }
    }
    
    func approveCreatorClaim(_ c: CreatorClaim) async -> String? {
        guard isAdmin else { return nil }
        let ref = afs.collection("creators").document(c.userId)
        var cr = NoctCreator(id: ref.documentID, ownerId: c.userId, name: c.name, kind: c.kind)
        cr.genres = c.genres; cr.city = c.city; cr.instagram = c.instagram
        if let m = c.musicLink {
            if m.contains("spotify") { cr.spotify = m } else if m.contains("soundcloud") { cr.soundcloud = m } else if m.contains("youtu") { cr.youtube = m }
        }
        cr.followerCount = 0; cr.verified = true; cr.createdAt = Date()
        // Sanatçı fotoğrafı: kişinin profil fotoğrafı
        if let u = await fetchUsers([c.userId])[c.userId], !u.profileImgBase64.isEmpty { cr.img = u.profileImgBase64 }
        do {
            try ref.setData(from: cr)
            try await afs.collection("creatorClaims").document(c.id).updateData(["status": "approved", "creatorId": ref.documentID])
            adminCreatorClaims.removeAll { $0.id == c.id }
            notify("claimResult", ref: ["col": "creatorClaims", "id": c.id])
            return String(localized: "Approved: \(c.name)")
        } catch { return String(localized: "Couldn't approve: \(error.localizedDescription)") }
    }
    
    func rejectCreatorClaim(_ c: CreatorClaim, reason: String) async {
        guard isAdmin else { return }
        var data: [String: Any] = ["status": "rejected"]
        let r = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if !r.isEmpty { data["rejectReason"] = String(r.prefix(200)) }
        try? await afs.collection("creatorClaims").document(c.id).updateData(data)
        adminCreatorClaims.removeAll { $0.id == c.id }
        notify("claimResult", ref: ["col": "creatorClaims", "id": c.id])
    }
}

/// Başvuru ekranı
/// Admin: sanatçı başvuruları (Admin → Requests sekmesinin üstünde)
struct AdminCreatorClaimsSection: View {
    @ObservedObject var manager: NoctManager
    @Binding var message: String?
    @Environment(\.openURL) private var openURL
    @State private var rejecting: CreatorClaim?
    @State private var reason = ""
    
    var body: some View {
        if !manager.adminCreatorClaims.isEmpty {
            Section(header: Text("ARTIST APPLICATIONS (\(manager.adminCreatorClaims.count))")) {
                ForEach(manager.adminCreatorClaims) { c in
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text(c.name).bold().foregroundColor(NoctTheme.text)
                            Text("· \(NoctCreator(ownerId: "", name: "", kind: c.kind).kindLabel)").font(.caption).foregroundColor(NoctTheme.secondaryText)
                            Spacer()
                            Text("@\(c.username)").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                        }
                        HStack(spacing: 8) {
                            if let u = c.instagramURL {
                                Button("Instagram @\(c.instagram)") { openURL(u) }.font(.caption).buttonStyle(.borderless)
                            }
                        }
                        if let m = c.musicLink, let u = URL(string: m.hasPrefix("http") ? m : "https://" + m) {
                            Button(m) { openURL(u) }.font(.caption).lineLimit(1).buttonStyle(.borderless)
                        }
                        if let f = c.followers { Text("Followers: \(f)").font(.caption).foregroundColor(NoctTheme.text) }
                        if let x = c.extraLink, let u = URL(string: x.hasPrefix("http") ? x : "https://" + x) {
                            Button(x) { openURL(u) }.font(.caption).lineLimit(1).buttonStyle(.borderless)
                        }
                        if let n = c.note { Text("“\(n)”").font(.caption).italic().foregroundColor(NoctTheme.secondaryText) }
                        HStack {
                            Button("Decline", role: .destructive) { rejecting = c }.buttonStyle(.borderless)
                            Spacer()
                            Button(action: { Task { message = await manager.approveCreatorClaim(c) } }) {
                                Label("Approve", systemImage: "checkmark.seal.fill").bold()
                            }.buttonStyle(.borderless)
                        }.padding(.top, 4)
                    }.padding(.vertical, 4)
                }
            }
            .listRowBackground(NoctTheme.surface)
            .alert("Decline application?", isPresented: Binding(get: { rejecting != nil }, set: { if !$0 { rejecting = nil } })) {
                TextField("Reason (they see this)", text: $reason)
                Button("Decline", role: .destructive) { if let c = rejecting { Task { await manager.rejectCreatorClaim(c, reason: reason); reason = "" } } }
                Button("Cancel", role: .cancel) { reason = "" }
            }
        }
    }
}

// MARK: - Etkinlik detayında mekân satırı
struct EventVenueRow: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    @State private var open = false
    var body: some View {
        HStack(spacing: 12) {
            Button(action: { open = true }) {
                HStack(spacing: 12) {
                    Group {
                        if let ui = NoctImageCache.shared.image(for: spot.img) { Image(uiImage: ui).resizable().scaledToFill() }
                        else { ZStack { Color.white.opacity(0.08); Image(systemName: "building.2.fill").foregroundColor(NoctTheme.secondaryText) } }
                    }
                    .frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(TonightStyle.grad, lineWidth: 2))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("VENUE").font(.caption2).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
                        HStack(spacing: 4) {
                            Text(spot.name).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                        }
                        let place = [spot.areaDistrict, spot.areaProvince].filter { !$0.isEmpty }.joined(separator: " · ")
                        Text(place.isEmpty ? spot.displayType : "\(spot.displayType) · \(place)").font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                    }
                }
            }.buttonStyle(.plain)
            Spacer()
            if !manager.isGuest && !manager.isStaff(spot) {
                let f = manager.isFollowing(spot.id)
                Button(action: { manager.toggleFollow(spot.id); HapticManager.shared.lightImpact() }) {
                    Text(f ? "Following" : "Follow").font(.caption).bold().foregroundColor(f ? NoctTheme.text : .white)
                        .padding(.horizontal, 14).frame(height: 32)
                        .background(f ? AnyShapeStyle(Color.white.opacity(0.08)) : AnyShapeStyle(TonightStyle.grad), in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .sheet(isPresented: $open) { NoctSheetWrap { VenueDetailView(manager: manager, spot: spot, showAuthFlow: .constant(false)) } }
    }
}

// MARK: - KADRO DAVETLERİ (mekân beni etkinliğine ekledi)
struct LineupInvitesCard: View {
    @ObservedObject var manager: NoctManager
    @State private var detail: FollowedEvent?
    var body: some View {
        let list = manager.myLineupInvites
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Text("LINEUP INVITES").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    Text("\(list.count)").font(.noct(11, .heavy)).foregroundColor(.white)
                        .padding(.horizontal, 6).frame(minWidth: 18, minHeight: 18).background(Color.red, in: Capsule())
                }
                ForEach(list.prefix(4)) { f in
                    VStack(alignment: .leading, spacing: 10) {
                        Button(action: { detail = f }) {
                            HStack(spacing: 12) {
                                EventPosterFill(venueId: f.spot.id, event: f.event, fallbackLogo: f.spot.img)
                                    .frame(width: 52, height: 65).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(f.event.title).font(.noct(16, .heavy)).foregroundColor(NoctTheme.text).lineLimit(1)
                                    Text("\(f.spot.name) · \(f.event.startTime.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))")
                                        .font(.caption).foregroundColor(TonightStyle.lilac).lineLimit(1)
                                    Text("They added you to the lineup. Accept to show it on your page and to your followers.")
                                        .font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(2)
                                }
                                Spacer(minLength: 0)
                            }
                        }.buttonStyle(.plain)
                        HStack(spacing: 10) {
                            Button(action: { withAnimation { manager.respondLineup(f, accept: false) } }) {
                                Text("Not me").font(.noct(14, .bold)).foregroundColor(.red)
                                    .frame(maxWidth: .infinity).frame(height: 38).background(Color.red.opacity(0.12), in: Capsule())
                            }.buttonStyle(.plain)
                            Button(action: { withAnimation { manager.respondLineup(f, accept: true) } }) {
                                Text("Accept").font(.noct(14, .bold)).foregroundColor(.white)
                                    .frame(maxWidth: .infinity).frame(height: 38).background(TonightStyle.grad, in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(12)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(TonightStyle.lilac.opacity(0.35), lineWidth: 1))
                }
            }
            .padding(.horizontal)
            .sheet(item: $detail) { f in NoctSheetWrap {
                EventDetailModal(event: f.event, venueId: f.spot.id, featured: f.spot.isFeatured(f.event), onTicketTap: {}, manager: manager, spot: f.spot)
            } }
        }
    }
}

// MARK: - ETKİNLİK İSTATİSTİKLERİ (mekân ve sanatçı aynı kartı görür)
struct EventStatsView: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    let event: NoctEvent
    var showReservations: Bool = false

    var body: some View {
        let s = manager.activeHotspots.first { $0.id == spot.id } ?? spot
        let going = manager.rsvpCount(s, event, .going)
        let interested = manager.rsvpCount(s, event, .interested)
        let artists = manager.eventArtistIds(s, event).count
        let res = manager.venueReservations.filter { $0.venueId == s.id && $0.eventId == event.id.uuidString && $0.isActive }
        let left = Int(ceil(event.startTime.timeIntervalSinceNow / 86400))
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
            tile("\(going)", "Going", "flame.fill")
            tile("\(interested)", "Interested", "star.fill")
            if showReservations {
                tile("\(res.reduce(0) { $0 + $1.partySize })", "Reserved guests", "fork.knife")
            } else {
                tile("\(artists)", "Artists", "music.mic")
            }
            tile(event.isLiveNow ? String(localized: "Now") : (left <= 0 ? String(localized: "Today") : "\(left)"), left > 0 && !event.isLiveNow ? "Days left" : "When", "clock.fill")
            tile(s.isFeatured(event) ? "✦" : "–", "Featured", "sparkles")
            tile("\(going + interested)", "Total interest", "chart.bar.fill")
        }
    }

    private func tile(_ v: String, _ t: LocalizedStringKey, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Image(systemName: icon).font(.system(size: 10, weight: .bold)).foregroundColor(TonightStyle.lilac)
            Text(v).font(.noct(19, .black, design: .rounded)).foregroundColor(NoctTheme.text).lineLimit(1).minimumScaleFactor(0.6)
            Text(t).font(.noct(10, .bold)).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Sanatçının kendi etkinliği: istatistik + değişiklik iste + çekil
struct ArtistEventSheet: View {
    @ObservedObject var manager: NoctManager
    let item: FollowedEvent
    let creator: NoctCreator
    @Environment(\.dismiss) private var dismiss
    @State private var showChange = false
    @State private var showDetail = false
    @State private var confirmLeave = false

    var body: some View {
        NoctPage(title: "Your event", subtitle: "\(item.spot.name) · \(item.event.startTime.formatted(.dateTime.weekday(.wide).day().month(.abbreviated).hour().minute()))", onClose: { dismiss() }) {
            HStack(alignment: .top, spacing: 14) {
                EventPosterFill(venueId: item.spot.id, event: item.event, fallbackLogo: item.spot.img)
                    .frame(width: 96, height: 120).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    if let c = item.event.category { Text(noctLoc(c).uppercased()).font(.noct(10, .heavy)).kerning(1).foregroundColor(TonightStyle.lilac) }
                    Text(item.event.title).font(.noct(20, .heavy)).foregroundColor(NoctTheme.text).lineLimit(3)
                    Text(item.event.timeText).font(.caption).foregroundColor(NoctTheme.secondaryText)
                    if item.event.cancelled {
                        Text("Cancelled by the venue").font(.caption).bold().foregroundColor(.red)
                    } else if item.event.isLiveNow {
                        Label("Happening now", systemImage: "dot.radiowaves.left.and.right").font(.caption).bold().foregroundColor(.green)
                    }
                }
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("STATS").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                EventStatsView(manager: manager, spot: item.spot, event: item.event)
                Text("Going and interested counts update live. Share the event to push them up.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            }
            NoctListSection(title: "MANAGE") {
                row("eye.fill", "See the event page", "What people see") { showDetail = true }
                NoctRowDivider(inset: 56)
                ShareLink(item: NoctLink.event(venueId: item.spot.id, eventId: item.event.id.uuidString).shareURL,
                          message: Text(manager.shareText(event: item.event, spot: item.spot))) {
                    rowLabel("square.and.arrow.up", "Share", "Send it to your fans")
                }.buttonStyle(.plain)
                if !item.event.cancelled && item.event.endTime > Date() {
                    NoctRowDivider(inset: 56)
                    row("pencil", "Request a change", "Time, name, poster, lineup. The venue approves.") { showChange = true }
                    NoctRowDivider(inset: 56)
                    row("rectangle.portrait.and.arrow.right", "Leave this event", "It's removed from your page. The venue is told.", destructive: true) { confirmLeave = true }
                }
            }
            Text("Only the venue can cancel the whole event, because it's on their program and people may have reservations.")
                .font(.caption2).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
        }
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showChange) { NoctSheetWrap { CreateGigSheet(manager: manager, creator: creator, changeOf: item) } }
        .sheet(isPresented: $showDetail) { NoctSheetWrap {
            EventDetailModal(event: item.event, venueId: item.spot.id, featured: item.spot.isFeatured(item.event), onTicketTap: {}, manager: manager, spot: item.spot)
        } }
        .confirmationDialog("Leave this event?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave", role: .destructive) { manager.leaveEvent(item); dismiss() }
        } message: { Text("It disappears from your page and your followers' home pages. \(item.spot.name) gets a notification.") }
    }

    private func rowLabel(_ icon: String, _ t: LocalizedStringKey, _ sub: LocalizedStringKey, destructive: Bool = false) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                .frame(width: 32, height: 32).background(destructive ? AnyShapeStyle(Color.red.opacity(0.8)) : AnyShapeStyle(TonightStyle.grad), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(t).font(.noct(15, .bold)).foregroundColor(destructive ? .red : NoctTheme.text)
                Text(sub).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(2)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
        }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
    }
    private func row(_ icon: String, _ t: LocalizedStringKey, _ sub: LocalizedStringKey, destructive: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { rowLabel(icon, t, sub, destructive: destructive) }.buttonStyle(.plain)
    }
}


/// Sporcu ve eğitmen branşları (ilgi alanlarıyla aynı kelimeler: öneriler eşleşsin)
let noctSportGroups: [(String, [String])] = EditProfileSheet.interestGroups.filter { $0.0 == "Wellness" || $0.0 == "Sport & outdoor" }

/// Eğitmen branşları (mesleğin genel adları)
let noctInstructorGroups: [(String, [String])] = [
    ("Mind & body", ["Yoga", "Pilates", "Reformer Pilates", "Meditation", "Breathwork", "Barre", "Mobility & stretching"]),
    ("Fitness", ["Personal training", "Functional training", "CrossFit", "HIIT", "Indoor cycling", "Boxing", "Kickboxing", "Zumba"]),
    ("Dance", ["Salsa", "Bachata", "Tango", "Hip-hop dance", "Contemporary dance", "Ballet"]),
    ("Sport coaching", ["Running coach", "Swimming", "Tennis", "Padel", "Climbing", "Surfing", "Kitesurfing", "Skiing & snowboarding", "Diving", "Martial arts"])
]
/// Sporcu branşları
let noctAthleteGroups: [(String, [String])] = [
    ("Team sports", ["Football", "Basketball", "Volleyball", "Handball"]),
    ("Racket sports", ["Tennis", "Padel", "Table tennis"]),
    ("Endurance", ["Athletics", "Marathon", "Trail running", "Triathlon", "Cycling", "Swimming"]),
    ("Water & board", ["Surfing", "Kitesurfing", "Windsurfing", "Sailing", "Skateboarding", "Skiing & snowboarding"]),
    ("Combat & strength", ["Boxing", "MMA", "Wrestling", "Martial arts", "Bodybuilding", "Weightlifting"]),
    ("Other", ["Climbing", "Gymnastics", "Motorsport", "Esports"])
]
func noctDisciplineGroups(_ kind: String) -> [(String, [String])] { kind == "athlete" ? noctAthleteGroups : noctInstructorGroups }

// MARK: - Türe göre alt branşlar (DJ'de DJ türleri, müzisyende enstrüman + müzik türleri, oyuncuda sahne/ekran…)
struct NoctKindTags {
    let title: LocalizedStringKey
    let category: String
    let groups: [(String, [String])]
}
func noctKindTags(_ kind: String) -> NoctKindTags? {
    switch kind {
    case "dj":
        return NoctKindTags(title: "GENRES", category: "genre", groups: [
        ("Electronic", ["Techno", "Melodic Techno", "Hard Techno", "House", "Deep House", "Afro House", "Tech House", "Progressive House", "Minimal", "Trance", "Drum & Bass", "Disco", "Nu Disco", "Indie Dance"]),
        ("Urban", ["Hip-Hop", "Turkish Rap", "Trap", "R&B", "Afrobeats", "Reggaeton", "Dancehall", "Latin"]),
        ("Party & open format", ["Commercial", "Pop", "Turkish Pop", "90s & 2000s", "80s", "Oriental", "Balkan", "Open format"]),
        ("Chill & lounge", ["Lounge", "Chill", "Ambient", "Funk & Soul", "Downtempo"])
    ])
    case "band", "singer":
        return NoctKindTags(title: "GENRES", category: "genre", groups: [
        ("Pop & Turkish", ["Pop", "Turkish Pop", "Arabesk", "Fasıl", "Türkü", "Turkish Classical", "Balkan"]),
        ("Rock & alternative", ["Rock", "Turkish Rock", "Indie", "Alternative", "Metal", "Punk"]),
        ("Jazz, blues & soul", ["Jazz", "Blues", "Funk & Soul", "R&B", "Acoustic"]),
        ("Urban & world", ["Hip-Hop", "Turkish Rap", "Latin", "Reggae", "World music", "Classical"])
    ])
    case "producer":
        return NoctKindTags(title: "GENRES", category: "genre", groups: [
        ("Electronic", ["Techno", "House", "Deep House", "Afro House", "Drum & Bass", "Ambient"]),
        ("Urban", ["Hip-Hop", "Turkish Rap", "Trap", "R&B", "Afrobeats"]),
        ("Pop & more", ["Pop", "Turkish Pop", "Film & TV music", "Sound design"])
    ])
    case "actor", "actor / theatre":
        return NoctKindTags(title: "WHAT YOU DO", category: "work", groups: [
        ("Stage", ["Theatre", "Musical theatre", "Improv", "Children's theatre", "Physical theatre"]),
        ("Screen", ["Film", "TV series", "Voice acting", "Commercials"])
    ])
    case "comedian":
        return NoctKindTags(title: "WHAT YOU DO", category: "work", groups: [
        ("Comedy", ["Stand-up", "Improv", "Sketch", "Storytelling", "Roast", "Comedy podcast"])
    ])
    case "dancer":
        return NoctKindTags(title: "STYLES", category: "style", groups: [
        ("Stage & street", ["Ballet", "Contemporary dance", "Hip-hop dance", "Breakdance", "Vogue", "Show dance"]),
        ("Partner & folk", ["Salsa", "Bachata", "Tango", "Oriental dance", "Folk dance"])
    ])
    case "visual":
        return NoctKindTags(title: "WHAT YOU DO", category: "work", groups: [
        ("Art", ["Painting", "Illustration", "Sculpture", "Ceramics", "Street art", "Digital art"]),
        ("Live & visuals", ["VJ", "Projection mapping", "Installation", "Video art", "Live painting"])
    ])
    case "photographer":
        return NoctKindTags(title: "WHAT YOU SHOOT", category: "work", groups: [
        ("Photography", ["Event photography", "Concert photography", "Nightlife photography", "Portrait", "Fashion", "Street photography", "Documentary"]),
        ("Video", ["Videography", "Aftermovie", "Drone"])
    ])
    case "host":
        return NoctKindTags(title: "WHAT YOU DO", category: "work", groups: [
        ("Hosting", ["Event host", "Party MC", "Hip-hop MC", "Quiz night", "Radio", "Podcast", "Awards & ceremonies"])
    ])
    case "organizer":
        return NoctKindTags(title: "EVENT TYPES", category: "events", groups: [
        ("Night", ["Parties", "Club nights", "Concerts", "Festivals"]),
        ("Day & culture", ["Day parties", "Theatre & stand-up", "Exhibitions", "Workshops", "Markets", "Talks & conferences"]),
        ("Sport & wellness", ["Sports events", "Runs & races", "Wellness retreats"])
    ])
    case "influencer":
        return NoctKindTags(title: "TOPICS", category: "topic", groups: [
        ("Topics", ["Nightlife", "Music", "Food & drink", "Travel", "Fashion", "Fitness", "Lifestyle", "Comedy", "Art"])
    ])
    case "musician":
        return NoctKindTags(title: "INSTRUMENTS AND GENRES", category: "musician", groups: [
        ("Instruments", ["Guitar", "Bass guitar", "Drums", "Piano & keys", "Violin", "Saxophone", "Trumpet", "Percussion", "Bağlama", "Oud", "Kanun", "Ney"]),
        ("Pop & Turkish", ["Pop", "Turkish Pop", "Arabesk", "Fasıl", "Türkü", "Turkish Classical", "Balkan"]),
        ("Rock & alternative", ["Rock", "Turkish Rock", "Indie", "Alternative", "Metal", "Punk"]),
        ("Jazz, blues & soul", ["Jazz", "Blues", "Funk & Soul", "R&B", "Acoustic"]),
        ("Urban & world", ["Hip-Hop", "Turkish Rap", "Latin", "Reggae", "World music", "Classical"])
    ])
    case "instructor", "athlete":
        return NoctKindTags(title: "DISCIPLINES", category: "discipline", groups: noctDisciplineGroups(kind))
    case "other":
        return NoctKindTags(title: "GENRES", category: "genre", groups: noctGenreGroups)
    default:
        return nil   // menajer: alt branş yok
    }
}
