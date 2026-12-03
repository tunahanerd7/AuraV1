import Foundation
import CoreLocation
import FirebaseFirestore

struct RadarUser: Identifiable, Equatable {
    let id: String; let user: User; let distance: Double; var angle: Double
    var atVenue: Bool = false   // seninle aynı mekânda check-in yapmış
    static func == (lhs: RadarUser, rhs: RadarUser) -> Bool { lhs.id == rhs.id }
}

struct NoctMatch: Identifiable, Codable {
    var id: String; var user1Id: String; var user2Id: String; var user1Message: String?; var user2Message: String?; var timestamp: Date; var participants: [String]? = nil
}

struct NoctMessage: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString; var senderId: String; var text: String; var timestamp: Date; var imageBase64: String? = nil; var viewOnce: Bool? = nil; var viewedAt: Date? = nil; var senderName: String? = nil
}

// Bir arkadaş sohbetinin özeti (son mesaj, kim okudu) — okunmamış göstergesi ve "Seen" için
struct ChatSummary: Codable, Identifiable {
    var id: String = ""
    var participants: [String]?
    var lastMessageAt: Date?
    var lastSenderId: String?
    var lastPreview: String?
    var lastRead: [String: Date]?
    var clearedAt: [String: Date]?   // kişi → sohbeti kendinden sildiği an
    var endedAt: Date?               // arkadaşlık bittiği / engellendiği an: öncesindeki mesajlar iki tarafta da görünmez
    var muted: [String: Bool]?       // kişi → bu sohbetin bildirimlerini kapattı
    enum CodingKeys: String, CodingKey { case participants, lastMessageAt, lastSenderId, lastPreview, lastRead, clearedAt, endedAt, muted }
}

struct NoctPlan: Identifiable, Codable {
    var id: String = UUID().uuidString
    var userId: String
    var username: String
    var userImg: String
    var venueId: String
    var venueName: String
    var date: Date
    var attendees: [String]
    var creationDate: Date = Date() // Sıralama için eklendi
    var invited: [String]? = nil      // davet edilen arkadaşlar
    var visibleTo: [String]? = nil    // planı görebilenler: kuran + arkadaşları + davetliler ("sadece davetliler"de kuran + davetliler)
    var note: String? = nil
    var eventId: String? = nil
    var eventTitle: String? = nil
    var onlyInvited: Bool? = nil      // true: sadece davetliler görür
    var joinBy: Date? = nil           // bu zamana kadar kimse katılmazsa plan sadece kurana görünür
    var options: [String]? = nil      // oylamadaki mekânlar (2+ ise oylama açık)
    var votes: [String: String]? = nil  // kişi → seçtiği mekân
    // Plan sohbetinin son mesajı (NoctNoct sohbet listesinde görünsün diye)
    var lastMessageAt: Date? = nil
    var lastPreview: String? = nil
    var lastSenderId: String? = nil
    var lastSenderName: String? = nil
    var isVoting: Bool { (options?.count ?? 0) >= 2 }
    /// Seçenek "mekânId" ya da "mekânId#etkinlikId" biçiminde
    static func optionParts(_ o: String) -> (venue: String, event: String?) {
        let p = o.split(separator: "#", maxSplits: 1).map(String.init)
        return (p.first ?? o, p.count > 1 ? p[1] : nil)
    }
    func voteCount(_ venueId: String) -> Int { (votes ?? [:]).values.filter { $0 == venueId }.count }
    /// Önde giden mekân (eşitlikte listede önce gelen)
    var leadingOption: String? {
        guard let o = options, !o.isEmpty else { return nil }
        return o.max { a, b in voteCount(a) < voteCount(b) || (voteCount(a) == voteCount(b) && (o.firstIndex(of: a) ?? 0) > (o.firstIndex(of: b) ?? 0)) }
    }
}

enum Gender: String, Codable, CaseIterable, Identifiable, Sendable {
    case male = "Erkek", female = "Kadın", preferNotToSay = "Belirtmek İstemiyorum"
    var id: String { self.rawValue }
}

struct NoctEvent: Identifiable, Codable, Hashable, Sendable {
    var id = UUID(); var title: String; var desc: String; var startTime: Date; var endTime: Date; var isRecurring: Bool; var posterBase64: String?
    // BİLETLER — ticketMode: nil = biletsiz, "external" = dış link (şimdi), "noct" = uygulama içi satış (Aşama 2)
    var ticketURL: String? = nil; var priceText: String? = nil; var ticketMode: String? = nil
    var capacity: Int? = nil   // Aşama 2: satılabilecek bilet sayısı
    var reservable: Bool? = nil   // bu etkinlik için rezervasyon açık mı
    var reservationRequired: Bool? = nil   // rezervasyonsuz gidilemez: "Gidiyorum" yerine "Rezervasyon yap"
    var entryType: String? = nil  // "free" / "paid" (nil = belirtilmemiş)
    var isCancelled: Bool? = nil
    var cancelReason: String? = nil
    var hasPoster: Bool? = nil   // afiş ayrı dokümanda: businesses/{id}/posters/{eventId}
    var genres: [String]? = nil   // müzik türleri (öneriler ve filtreler için)
    var lineup: String? = nil     // DJ / sanatçılar
    var creatorId: String? = nil  // etkinliği öneren sanatçı profili
    var creatorName: String? = nil
    var category: String? = nil   // tür: Party / Concert / Theatre ... (noctEventCategories)
    var creatorPos: Int? = nil      // kadroda etkinliği önerenin sırası (0 = en üst)
    var artistIds: [String]? = nil  // mekânın kadroya eklediği Noct sanatçıları (sanatçı kabul edince sayfasında görünür)
    // SERİ (turne / festival / parti serisi): bu etkinlik bir serinin durağı
    var seriesId: String? = nil
    var seriesStopId: String? = nil
    var seriesTitle: String? = nil
    var hideSeriesBrands: [String]? = nil   // mekân: serinin bu markalarını bu durakta gösterme
}

struct NoctSpot: Identifiable, Sendable, Equatable, Codable {
    var id: String; var name: String; var type: String; var lat: Double; var lon: Double;
    var visitors: Int; var img: String; var currentMusic: String; var instagram: String; var tags: [String]; var events: [NoctEvent]
    var ownerId: String = ""; var details: VenueDetails = VenueDetails(); var followerCount: Int = 0; var viewCount: Int = 0; var checkInTotal: Int = 0; var checkInHours: [String: Int] = [:]
    var featuredEvents: [String: Date] = [:]; var ticketClicks: Int = 0
    var featuredUntil: Date? = nil     // mekân öne çıkarma (sadece admin yazar)
    var isPublic: Bool = false         // Noct'un açtığı kamuya açık alan (stadyum, meydan, açık hava): sahibi yok, etkinlikleri Noct onaylar
    var team: [String: String] = [:]   // uid → rol (sahip hariç)
    var osmRef: String? = nil          // OpenStreetMap kimliği (osm_n_123): yer haritadan otomatik geldiyse
    var wikidata: String? = nil        // Wikidata kimliği (Q123): doğru fotoğraf buradan bulunur
    var photoCredit: String? = nil     // fotoğrafı çeken + lisans (Wikimedia)
    var heat: Int = 0                  // bu haftaki canlılık: 2 = 🔥 en canlılar, 1 = ✨ canlı (sunucu her gece hesaplar)
    var areaCountry = ""; var areaProvince = ""; var areaDistrict = ""   // admin onayında kaydedilir
    var rsvp: [String: Int] = [:]   // "etkinlik@gün_g" (gidiyor) / "_i" (ilgileniyor) sayıları
    var vibe: [String: Int] = [:]   // ziyaret sonrası oylar: "gece_f" (🔥) / "_o" (🙂) / "_b" (👎)
    var perks: [NoctPerk] = []      // Noct fırsatları
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    
    var calculatedVibe: String { NoctSpot.vibeLabel(for: visitors) }
    
    static func vibeLabel(for count: Int) -> String {
        let v = max(0, count)
        if v == 0 { return String(localized: "💤 Empty") }
        switch v { case 1...5: return String(localized: "👀 Quiet"); case 6...20: return String(localized: "🍸 Chill"); case 21...50: return String(localized: "🔥 Hot"); default: return String(localized: "🧨 On Fire") }
    }
    var displayType: String { return tags.isEmpty ? noctLoc(NoctSpot.prettyType(type)) : tags.map { noctLoc($0) }.joined(separator: " • ") }
    /// Apple Haritalar'dan gelen "MKPOICategoryNightlife" gibi değerleri okunur hâle getirir
    static func prettyType(_ raw: String) -> String {
        guard raw.hasPrefix("MKPOICategory") else { return raw }
        switch raw.replacingOccurrences(of: "MKPOICategory", with: "") {
        case "Nightlife": return String(localized: "Nightlife")
        case "Restaurant": return String(localized: "Restaurant")
        case "Cafe": return String(localized: "Cafe")
        case "Bakery": return String(localized: "Bakery")
        case "Brewery": return String(localized: "Brewery")
        case "Winery": return String(localized: "Winery")
        case "Theater": return String(localized: "Theater")
        case "MusicVenue": return String(localized: "Music venue")
        case "Beach": return String(localized: "Beach")
        case "Hotel": return String(localized: "Hotel")
        default: return String(localized: "Venue")
        }
    }
    static func == (lhs: NoctSpot, rhs: NoctSpot) -> Bool { lhs.id == rhs.id }
    
    init(fromBusiness biz: BusinessProfile) {
        self.id = biz.id; self.name = biz.name; self.type = biz.type; self.lat = biz.coordinateLat; self.lon = biz.coordinateLon; self.visitors = max(0, biz.visitors); self.img = biz.logoBase64; self.currentMusic = biz.musicStyle; self.instagram = biz.instagram; self.tags = biz.tags; self.events = biz.events
        self.ownerId = biz.ownerId; self.details = biz.details; self.followerCount = biz.followerCount; self.viewCount = biz.viewCount; self.checkInTotal = biz.checkInTotal; self.checkInHours = biz.checkInHours
        self.featuredEvents = biz.featuredEvents; self.ticketClicks = biz.ticketClicks; self.team = biz.team; self.featuredUntil = biz.featuredUntil; self.isPublic = biz.isPublic
        self.osmRef = biz.osmRef; self.wikidata = biz.wikidata; self.heat = biz.heat
        self.areaCountry = biz.country; self.areaProvince = biz.province; self.areaDistrict = biz.district; self.rsvp = biz.rsvp; self.vibe = biz.vibe; self.perks = biz.perks
    }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Unknown"
        type = try c.decodeIfPresent(String.self, forKey: .type) ?? "Spot"
        lat = try c.decodeIfPresent(Double.self, forKey: .lat) ?? (try c.decodeIfPresent(Double.self, forKey: .coordinateLat) ?? 0.0)
        lon = try c.decodeIfPresent(Double.self, forKey: .lon) ?? (try c.decodeIfPresent(Double.self, forKey: .coordinateLon) ?? 0.0)
        visitors = try c.decodeIfPresent(Int.self, forKey: .visitors) ?? 0
        img = try c.decodeIfPresent(String.self, forKey: .img) ?? (try c.decodeIfPresent(String.self, forKey: .logoBase64) ?? "")
        currentMusic = try c.decodeIfPresent(String.self, forKey: .currentMusic) ?? "Mixed"
        instagram = try c.decodeIfPresent(String.self, forKey: .instagram) ?? ""
        tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        events = try c.decodeIfPresent([NoctEvent].self, forKey: .events) ?? []
        ownerId = try c.decodeIfPresent(String.self, forKey: .ownerId) ?? ""
        details = (try? c.decodeIfPresent(VenueDetails.self, forKey: .details)) ?? VenueDetails()
        followerCount = max(0, try c.decodeIfPresent(Int.self, forKey: .followerCount) ?? 0)
    }
    
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(name, forKey: .name); try c.encode(type, forKey: .type); try c.encode(lat, forKey: .lat); try c.encode(lon, forKey: .lon); try c.encode(visitors, forKey: .visitors); try c.encode(img, forKey: .img); try c.encode(currentMusic, forKey: .currentMusic); try c.encode(instagram, forKey: .instagram); try c.encode(tags, forKey: .tags); try c.encode(events, forKey: .events); try c.encode(details, forKey: .details)
    }
    
    init(id: String, name: String, type: String, lat: Double, lon: Double, visitors: Int, img: String, currentMusic: String, instagram: String, tags: [String], events: [NoctEvent]) {
        self.id = id; self.name = name; self.type = type; self.lat = lat; self.lon = lon; self.visitors = visitors; self.img = img; self.currentMusic = currentMusic; self.instagram = instagram; self.tags = tags; self.events = events
    }
    enum CodingKeys: String, CodingKey { case id, name, type, lat, coordinateLat, lon, coordinateLon, visitors, img, logoBase64, currentMusic, instagram, tags, events, ownerId, details, followerCount }
}

struct BusinessProfile: Identifiable, Codable, Hashable, Sendable {
    var id: String; var ownerId: String; var uniqueMapId: String; var name: String; var type: String; var instagram: String; var coordinateLat: Double; var coordinateLon: Double; var logoBase64: String; var description: String; var musicStyle: String; var tags: [String] = []; var events: [NoctEvent] = []; var noctScore: Int = 0; var visitors: Int = 0
    var details: VenueDetails = VenueDetails(); var viewCount: Int = 0; var checkInTotal: Int = 0; var followerCount: Int = 0; var checkInHours: [String: Int] = [:]
    var featuredEvents: [String: Date] = [:]; var ticketClicks: Int = 0   // featuredEvents'i sadece admin yazar
    var featuredUntil: Date? = nil   // mekânın kendisi öne çıkarıldıysa bitiş (sadece admin yazar)
    var isPublic: Bool = false       // kamuya açık alan (sadece admin açar)
    var seedName: String? = nil      // admin öneri listesinden eklediyse o satırın adı (listede bir daha çıkmasın)
    var seedAliases: [String] = []   // aynı yerin listedeki diğer / eski adları
    var osmRef: String? = nil        // OpenStreetMap kimliği (eşleşmişse)
    var wikidata: String? = nil      // Wikidata kimliği (fotoğraf için)
    var heat: Int = 0                // canlılık seviyesi (sadece sunucu yazar)
    var team: [String: String] = [:]          // uid → "manager" / "events" / "staff" (sahip ownerId'de)
    var teamInvites: [String: String] = [:]   // bekleyen davetler: uid → rol
    var country = ""; var province = ""; var district = ""   // harita baloncukları için (admin yazar)
    var rsvp: [String: Int] = [:]
    var vibe: [String: Int] = [:]   // sadece okunur (oylar kurallarla yazılır)
    var perks: [NoctPerk] = []      // sadece okunur (updateData ile yazılır)
    var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: coordinateLat, longitude: coordinateLon) }
    
    init(id: String = UUID().uuidString, ownerId: String, uniqueMapId: String, name: String, type: String, instagram: String, coordinateLat: Double, coordinateLon: Double, logoBase64: String, description: String, musicStyle: String, tags: [String] = [], events: [NoctEvent] = [], noctScore: Int = 0) {
        self.id = id; self.ownerId = ownerId; self.uniqueMapId = uniqueMapId; self.name = name; self.type = type; self.instagram = instagram; self.coordinateLat = coordinateLat; self.coordinateLon = coordinateLon; self.logoBase64 = logoBase64; self.description = description; self.musicStyle = musicStyle; self.tags = tags; self.events = events; self.noctScore = noctScore
    }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString; ownerId = try c.decodeIfPresent(String.self, forKey: .ownerId) ?? ""; uniqueMapId = try c.decodeIfPresent(String.self, forKey: .uniqueMapId) ?? ""; name = try c.decodeIfPresent(String.self, forKey: .name) ?? "Unknown"; type = try c.decodeIfPresent(String.self, forKey: .type) ?? "Venue"; instagram = try c.decodeIfPresent(String.self, forKey: .instagram) ?? ""; coordinateLat = try c.decodeIfPresent(Double.self, forKey: .coordinateLat) ?? (try c.decodeIfPresent(Double.self, forKey: .lat) ?? 0.0); coordinateLon = try c.decodeIfPresent(Double.self, forKey: .coordinateLon) ?? (try c.decodeIfPresent(Double.self, forKey: .lon) ?? 0.0); logoBase64 = try c.decodeIfPresent(String.self, forKey: .logoBase64) ?? ""; description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""; musicStyle = try c.decodeIfPresent(String.self, forKey: .musicStyle) ?? "Mixed"; tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []; events = try c.decodeIfPresent([NoctEvent].self, forKey: .events) ?? []; noctScore = try c.decodeIfPresent(Int.self, forKey: .noctScore) ?? 0; visitors = max(0, try c.decodeIfPresent(Int.self, forKey: .visitors) ?? 0); details = (try? c.decodeIfPresent(VenueDetails.self, forKey: .details)) ?? VenueDetails(); viewCount = try c.decodeIfPresent(Int.self, forKey: .viewCount) ?? 0; checkInTotal = try c.decodeIfPresent(Int.self, forKey: .checkInTotal) ?? 0; followerCount = max(0, try c.decodeIfPresent(Int.self, forKey: .followerCount) ?? 0); checkInHours = (try? c.decodeIfPresent([String: Int].self, forKey: .checkInHours)) ?? [:]; featuredEvents = (try? c.decodeIfPresent([String: Date].self, forKey: .featuredEvents)) ?? [:]; featuredUntil = try? c.decodeIfPresent(Date.self, forKey: .featuredUntil); isPublic = (try? c.decodeIfPresent(Bool.self, forKey: .isPublic)) ?? false; seedName = try? c.decodeIfPresent(String.self, forKey: .seedName); seedAliases = (try? c.decodeIfPresent([String].self, forKey: .seedAliases)) ?? []; osmRef = try? c.decodeIfPresent(String.self, forKey: .osmRef); wikidata = try? c.decodeIfPresent(String.self, forKey: .wikidata); heat = (try? c.decodeIfPresent(Int.self, forKey: .heat)) ?? 0; ticketClicks = try c.decodeIfPresent(Int.self, forKey: .ticketClicks) ?? 0; team = (try? c.decodeIfPresent([String: String].self, forKey: .team)) ?? [:]; teamInvites = (try? c.decodeIfPresent([String: String].self, forKey: .teamInvites)) ?? [:]; country = (try? c.decodeIfPresent(String.self, forKey: .country)) ?? ""; province = (try? c.decodeIfPresent(String.self, forKey: .province)) ?? ""; district = (try? c.decodeIfPresent(String.self, forKey: .district)) ?? ""; rsvp = (try? c.decodeIfPresent([String: Int].self, forKey: .rsvp)) ?? [:]; vibe = (try? c.decodeIfPresent([String: Int].self, forKey: .vibe)) ?? [:]; perks = (try? c.decodeIfPresent([NoctPerk].self, forKey: .perks)) ?? []
    }
    
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(ownerId, forKey: .ownerId); try c.encode(uniqueMapId, forKey: .uniqueMapId); try c.encode(name, forKey: .name); try c.encode(type, forKey: .type); try c.encode(instagram, forKey: .instagram); try c.encode(coordinateLat, forKey: .coordinateLat); try c.encode(coordinateLon, forKey: .coordinateLon); try c.encode(logoBase64, forKey: .logoBase64); try c.encode(description, forKey: .description); try c.encode(musicStyle, forKey: .musicStyle); try c.encode(tags, forKey: .tags); try c.encode(events, forKey: .events); try c.encode(noctScore, forKey: .noctScore); try c.encode(visitors, forKey: .visitors); try c.encode(details, forKey: .details); try c.encode(viewCount, forKey: .viewCount); try c.encode(checkInTotal, forKey: .checkInTotal); try c.encode(followerCount, forKey: .followerCount); try c.encode(checkInHours, forKey: .checkInHours)
    }
    
    enum CodingKeys: String, CodingKey { case id, ownerId, uniqueMapId, name, type, instagram, coordinateLat, lat, coordinateLon, lon, logoBase64, description, musicStyle, tags, events, noctScore, visitors, details, viewCount, checkInTotal, followerCount, checkInHours, featuredEvents, featuredUntil, isPublic, seedName, seedAliases, osmRef, wikidata, heat, ticketClicks, team, teamInvites, country, province, district, rsvp, vibe, perks }
}

struct User: Identifiable, Codable, Hashable, Sendable {
    var id: String; var username: String; var email: String; var countryCode: String; var phone: String; var gender: Gender; var birthDate: Date; var profileImgBase64: String; var joinDate: Date; var isEmailVerified: Bool; var ownedBusinesses: [BusinessProfile] = []; var noctScore: Int; var currentVenueId: String?
    var isRadarActive: Bool? = false; var lastLocationLat: Double?; var lastLocationLon: Double?; var lastActiveAt: Date?; var usernameLower: String?; var lastSeenAt: Date?; var showOnline: Bool?
    // ZENGİN PROFİL
    var bio: String?; var interests: [String]?; var visitedVenueIds: [String]?; var checkInCount: Int?
    var blocked: [String]?   // engellediğim kişiler
    var followedVenues: [String]?
    // ETKİLEŞİM: bu gecenin durumu, gece geçmişi, ödüller
    var tonightStatus: String?; var tonightStatusAt: Date?
    var checkInDays: [String]?; var venueVisits: [String: Int]?; var rewardsClaimed: [String]?
    var going: [String]?; var interested: [String]?   // "mekân|etkinlik@gün" (arkadaşlar görür)
    var vibes: [String: String]?   // "mekân|gece" → verdiğim oy (aynı geceye iki kez oy verilmesin)
    var followingCreators: [String]?   // takip ettiği sanatçılar
    var profilePrivate: Bool?   // profil sadece arkadaşlara açık
    var hideVenues: Bool?       // gittiği mekânları gizle
    var checkInAt: Date?        // son check-in zamanı (eski check-in'ler 3 saat sonra görünmez)
    var displayName: String?   // herkese açık görünen ad (isteğe bağlı; gerçek ad soyad değil)
    var displayNameChanges: [Date]?   // son değişiklikler (14 günde en fazla 2)
    var memberNo: Int?   // kayıt sırasına göre üye numarası (sunucu verir; Noct Pass barkodu)
    var areas: [String]?   // gece çıktığı semtler: "İstanbul|Kadıköy" ya da tüm şehir "İstanbul|*"
    var friendCount: Int?  // herkese açık arkadaş sayısı (liste "sadece arkadaşlar" profilinde gizli)
    
    // YENİ ALANLAR (ARKADAŞLIK SİSTEMİ)
    var friends: [String] = []
    var incomingRequests: [String] = [] // Bana gelen istekler
    var outgoingRequests: [String] = [] // Benim gönderdiğim istekler
    
    /// Ekranda gösterilecek ad: görünen ad varsa o, yoksa kullanıcı adı
    var shownName: String { let d = (displayName ?? "").trimmingCharacters(in: .whitespaces); return d.isEmpty ? username : d }
    var hasDisplayName: Bool { !(displayName ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    /// Gösterilecek arkadaş sayısı: liste elimdeyse (kendim ya da görmeme izin verilen) ondan, yoksa herkese açık sayıdan
    var shownFriendCount: Int { friends.isEmpty ? (friendCount ?? 0) : friends.count }
    var age: Int { Calendar.current.dateComponents([.year], from: birthDate, to: Date()).year ?? 0 }; var rankTitle: String { NoctTheme.getRankName(score: noctScore) }; var rankIcon: String { NoctTheme.getRankIcon(score: noctScore) }
    
    init(id: String, username: String, email: String, countryCode: String, phone: String, gender: Gender = .preferNotToSay, birthDate: Date, profileImgBase64: String) {
        self.id = id; self.username = username; self.email = email; self.countryCode = countryCode; self.phone = phone; self.gender = gender; self.birthDate = birthDate; self.profileImgBase64 = profileImgBase64; self.joinDate = Date(); self.isEmailVerified = false; self.noctScore = 0; self.currentVenueId = nil
    }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self); id = try c.decode(String.self, forKey: .id); username = try c.decode(String.self, forKey: .username); email = try c.decodeIfPresent(String.self, forKey: .email) ?? ""; countryCode = try c.decodeIfPresent(String.self, forKey: .countryCode) ?? ""; phone = try c.decodeIfPresent(String.self, forKey: .phone) ?? ""; gender = try c.decodeIfPresent(Gender.self, forKey: .gender) ?? .preferNotToSay; birthDate = try c.decodeIfPresent(Date.self, forKey: .birthDate) ?? Date(); profileImgBase64 = try c.decodeIfPresent(String.self, forKey: .profileImgBase64) ?? ""; joinDate = try c.decodeIfPresent(Date.self, forKey: .joinDate) ?? Date(); isEmailVerified = try c.decodeIfPresent(Bool.self, forKey: .isEmailVerified) ?? false; noctScore = try c.decodeIfPresent(Int.self, forKey: .noctScore) ?? 0; currentVenueId = try c.decodeIfPresent(String.self, forKey: .currentVenueId); isRadarActive = try c.decodeIfPresent(Bool.self, forKey: .isRadarActive); lastLocationLat = try c.decodeIfPresent(Double.self, forKey: .lastLocationLat); lastLocationLon = try c.decodeIfPresent(Double.self, forKey: .lastLocationLon); lastActiveAt = try c.decodeIfPresent(Date.self, forKey: .lastActiveAt); usernameLower = try c.decodeIfPresent(String.self, forKey: .usernameLower); lastSeenAt = try c.decodeIfPresent(Date.self, forKey: .lastSeenAt); showOnline = try c.decodeIfPresent(Bool.self, forKey: .showOnline); bio = try c.decodeIfPresent(String.self, forKey: .bio); interests = try c.decodeIfPresent([String].self, forKey: .interests); visitedVenueIds = try c.decodeIfPresent([String].self, forKey: .visitedVenueIds); checkInCount = try c.decodeIfPresent(Int.self, forKey: .checkInCount); blocked = try c.decodeIfPresent([String].self, forKey: .blocked); followedVenues = try c.decodeIfPresent([String].self, forKey: .followedVenues); tonightStatus = try c.decodeIfPresent(String.self, forKey: .tonightStatus); tonightStatusAt = try c.decodeIfPresent(Date.self, forKey: .tonightStatusAt); checkInDays = try c.decodeIfPresent([String].self, forKey: .checkInDays); venueVisits = (try? c.decodeIfPresent([String: Int].self, forKey: .venueVisits)) ?? nil; rewardsClaimed = try c.decodeIfPresent([String].self, forKey: .rewardsClaimed); going = try? c.decodeIfPresent([String].self, forKey: .going); interested = try? c.decodeIfPresent([String].self, forKey: .interested); vibes = try? c.decodeIfPresent([String: String].self, forKey: .vibes); areas = try? c.decodeIfPresent([String].self, forKey: .areas); profilePrivate = try? c.decodeIfPresent(Bool.self, forKey: .profilePrivate); followingCreators = try? c.decodeIfPresent([String].self, forKey: .followingCreators); hideVenues = try? c.decodeIfPresent(Bool.self, forKey: .hideVenues); checkInAt = try? c.decodeIfPresent(Date.self, forKey: .checkInAt); ownedBusinesses = []
        displayName = try? c.decodeIfPresent(String.self, forKey: .displayName)
        displayNameChanges = try? c.decodeIfPresent([Date].self, forKey: .displayNameChanges)
        memberNo = try? c.decodeIfPresent(Int.self, forKey: .memberNo)
        friendCount = try? c.decodeIfPresent(Int.self, forKey: .friendCount)
        friends = try c.decodeIfPresent([String].self, forKey: .friends) ?? []
        incomingRequests = try c.decodeIfPresent([String].self, forKey: .incomingRequests) ?? []
        outgoingRequests = try c.decodeIfPresent([String].self, forKey: .outgoingRequests) ?? []
    }
    enum CodingKeys: String, CodingKey { case id, username, email, countryCode, phone, gender, birthDate, profileImgBase64, joinDate, isEmailVerified, currentVenueId, noctScore, isRadarActive, lastLocationLat, lastLocationLon, lastActiveAt, usernameLower, lastSeenAt, showOnline, bio, interests, visitedVenueIds, checkInCount, blocked, followedVenues, tonightStatus, tonightStatusAt, checkInDays, venueVisits, rewardsClaimed, going, interested, vibes, areas, profilePrivate, hideVenues, checkInAt, followingCreators, displayName, displayNameChanges, memberNo, friendCount, friends, incomingRequests, outgoingRequests }
}

struct NoctMoment: Identifiable, Codable, Sendable {
    var id: String = UUID().uuidString; var userId: String; var username: String; var userImgBase64: String? = nil; var venueId: String; var imgBase64: String? = nil; var timestamp: Date
    // Akış (yeni): küçük önizleme burada, tam boy fotoğraf moments/{id}/full/img'de
    var thumbBase64: String? = nil; var caption: String? = nil; var venueName: String? = nil; var kind: String? = nil; var eventTitle: String? = nil
    var isVenuePost: Bool { kind == "venue" }
    var previewBase64: String { thumbBase64 ?? imgBase64 ?? "" }
}


// MARK: - ONLINE DURUMU
extension User {
    /// Hâlâ geçerli check-in: son check-in ya da son görülme 3 saatten yeniyse.
    /// (Uygulamayı kapatıp unutan kişi mekânda takılı kalmasın.)
    var activeVenueId: String? {
        guard let v = currentVenueId else { return nil }
        let last = [checkInAt, lastSeenAt].compactMap { $0 }.max() ?? .distantPast
        return Date().timeIntervalSince(last) < 3 * 3600 ? v : nil
    }
    /// Son 6 dakika içinde uygulamayı açtıysa ve durumunu gizlemediyse "online"
    var isOnline: Bool {
        guard showOnline != false, let seen = lastSeenAt else { return false }
        return Date().timeIntervalSince(seen) < 360
    }
    /// "Last seen 5 min ago" gibi kısa metin (gizliyse nil)
    var lastSeenText: String? {
        guard showOnline != false, let seen = lastSeenAt else { return nil }
        let m = Int(Date().timeIntervalSince(seen) / 60)
        if m < 1 { return String(localized: "Last seen just now") }
        if m < 60 { return String(localized: "Last seen \(m) min ago") }
        if m < 60 * 24 { return String(localized: "Last seen \(m / 60) h ago") }
        return String(localized: "Last seen \(m / 1440) d ago")
    }
}


// MARK: - PROFİL FOTOĞRAFLARI
let noctMaxProfilePhotos = 6

struct NoctPhoto: Identifiable, Codable {
    var id: String = UUID().uuidString
    var imageBase64: String
    var createdAt: Date
}

// MARK: - ROZETLER (veriden hesaplanır, ayrıca kaydedilmez)
struct NoctBadge {
    let id: String
    let icon: String
    let title: String
    let detail: String
}

struct BadgeStatus: Identifiable {
    let badge: NoctBadge
    let earned: Bool
    var id: String { badge.id }
    
    static func evaluate(for u: User, photoCount: Int, isMe: Bool) -> [BadgeStatus] {
        let visits = u.checkInCount ?? 0
        let places = u.visitedVenueIds?.count ?? 0
        var list: [BadgeStatus] = [
            BadgeStatus(badge: NoctBadge(id: "first", icon: "moon.stars.fill", title: "First Night", detail: "Check in at a venue"), earned: visits >= 1),
            BadgeStatus(badge: NoctBadge(id: "regular", icon: "flame.fill", title: "Regular", detail: "10 check-ins"), earned: visits >= 10),
            BadgeStatus(badge: NoctBadge(id: "explorer", icon: "map.fill", title: "Explorer", detail: "5 different venues"), earned: places >= 5),
            BadgeStatus(badge: NoctBadge(id: "social", icon: "person.3.fill", title: "Social", detail: "10 friends"), earned: u.shownFriendCount >= 10),
            BadgeStatus(badge: NoctBadge(id: "story", icon: "camera.fill", title: "Storyteller", detail: "3 profile photos"), earned: photoCount >= 3),
            BadgeStatus(badge: NoctBadge(id: "fullmoon", icon: "star.fill", title: "Full Moon", detail: "2,500 Noct points"), earned: u.noctScore >= 2500),
            BadgeStatus(badge: NoctBadge(id: "streak", icon: "bolt.fill", title: "Weekend Warrior", detail: "Out 4 weeks in a row"), earned: u.weekStreak >= 4),
            BadgeStatus(badge: NoctBadge(id: "legend", icon: "crown.fill", title: "Local Legend", detail: "5 visits to one venue"), earned: (u.venueVisits?.values.max() ?? 0) >= 5)
        ]
        if isMe && !u.ownedBusinesses.isEmpty {
            list.append(BadgeStatus(badge: NoctBadge(id: "owner", icon: "building.2.fill", title: "Venue Owner", detail: "Runs a venue on Noct"), earned: true))
        }
        return list
    }
}


// MARK: - ETKİNLİK ZAMANI
extension NoctEvent {
    var isLiveNow: Bool { let now = Date(); return isCancelled != true && startTime <= now && endTime > now }
    var cancelled: Bool { isCancelled == true }
    
    /// "FREE" ya da "PAID · 400₺" (belirtilmediyse fiyat, o da yoksa nil)
    var entryLabel: String? {
        if entryType == "free" { return String(localized: "FREE") }
        if entryType == "paid" { return priceText.map { String(localized: "PAID · \($0)") } ?? String(localized: "PAID") }
        return priceText
    }
    
    /// "Şimdi • 02:00'ye kadar" ya da "Cum 23:00" gibi kısa zaman metni
    var timeText: String {
        if cancelled { return String(localized: "Cancelled") }
        if isLiveNow { return String(localized: "Now • until \(endTime.formatted(date: .omitted, time: .shortened))") }
        return startTime.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }
    
    /// Etkinliğin şu anki hali: bittiyse nil; haftalık tekrarlıysa bir sonraki haftaya taşınır
    func current(now: Date = Date()) -> NoctEvent? {
        if endTime > now { return self }
        guard isRecurring else { return nil }
        let week: TimeInterval = 7 * 24 * 3600
        var e = self
        let weeks = (now.timeIntervalSince(endTime) / week).rounded(.up)
        e.startTime = startTime.addingTimeInterval(weeks * week)
        e.endTime = endTime.addingTimeInterval(weeks * week)
        if e.endTime <= now {
            e.startTime = e.startTime.addingTimeInterval(week)
            e.endTime = e.endTime.addingTimeInterval(week)
        }
        e.isCancelled = nil
        e.cancelReason = nil
        return e
    }
}

extension Array where Element == NoctEvent {
    /// Sadece bitmemiş etkinlikler, en yakını önce
    var activeEvents: [NoctEvent] {
        compactMap { $0.current() }.sorted { $0.startTime < $1.startTime }
    }
    /// Şu an devam eden etkinlik (başladı, bitmedi)
    var liveEvent: NoctEvent? {
        let now = Date()
        return activeEvents.first { !$0.cancelled && $0.startTime <= now && $0.endTime > now }
    }
    /// Veritabanında güncellenmesi gereken (bitmiş) etkinlik var mı?
    var hasEndedEvents: Bool {
        let now = Date()
        return contains { $0.endTime <= now }
    }
}


// MARK: - KAYIT YARDIMCILARI
extension Gender {
    var displayName: String {
        switch self {
        case .male: return String(localized: "Male")
        case .female: return String(localized: "Female")
        case .preferNotToSay: return String(localized: "Prefer not to say")
        }
    }
}

enum UsernameStatus: Equatable {
    case empty, invalid, checking, available, taken, current
    
    var message: String? {
        switch self {
        case .invalid: return String(localized: "3-20 characters: letters, numbers, _ and . only")
        case .taken: return String(localized: "This username is taken")
        case .available: return String(localized: "Available")
        default: return nil
        }
    }
}


// MARK: - ZENGİN İŞLETME PROFİLİ
let noctMaxVenuePhotos = 8

struct VenueHours: Codable, Hashable, Sendable, Identifiable {
    var day: Int          // 1 = Pazartesi ... 7 = Pazar
    var open: String      // "22:00"
    var close: String     // "04:00" (açılıştan küçükse gece yarısını geçer)
    var closed: Bool
    var id: Int { day }
    
    static func dayName(_ d: Int) -> String {
        noctLoc(["", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"][max(0, min(7, d))])
    }
    static func minutes(_ s: String) -> Int? {
        let p = s.split(separator: ":").compactMap { Int($0) }
        guard p.count == 2, (0..<24).contains(p[0]), (0..<60).contains(p[1]) else { return nil }
        return p[0] * 60 + p[1]
    }
    static func date(from s: String) -> Date {
        let m = minutes(s) ?? 22 * 60
        return Calendar.current.date(bySettingHour: m / 60, minute: m % 60, second: 0, of: Date()) ?? Date()
    }
    static func string(from d: Date) -> String {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return String(format: "%02d:%02d", c.hour ?? 0, c.minute ?? 0)
    }
}

struct VenueMenuItem: Codable, Hashable, Sendable, Identifiable {
    var id: String = UUID().uuidString
    var name: String
    var price: String
}

struct VenueOpenStatus {
    let isOpen: Bool
    let text: String
}

struct VenueDetails: Codable, Hashable, Sendable {
    var about: String = ""
    var address: String = ""
    var phone: String = ""
    var website: String = ""
    var priceLevel: Int = 0      // 0 = belirtilmemiş, 1-4
    var entryFee: String = ""
    var dressCode: String = ""
    var minAge: Int = 0          // 0 = yok
    var features: [String] = []
    var hours: [VenueHours] = []
    var menu: [VenueMenuItem] = []
    var acceptsReservations: Bool = false
    var reservationRequired: Bool = false   // mekân sadece rezervasyonla çalışıyor
    var reservationInfo: String = ""
    /// "off" / "optional" / "required"
    var reservationMode: String {
        get { reservationRequired ? "required" : (acceptsReservations ? "optional" : "off") }
        set { acceptsReservations = newValue != "off"; reservationRequired = newValue == "required" }
    }
    
    init() {}
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        about = try c.decodeIfPresent(String.self, forKey: .about) ?? ""
        address = try c.decodeIfPresent(String.self, forKey: .address) ?? ""
        phone = try c.decodeIfPresent(String.self, forKey: .phone) ?? ""
        website = try c.decodeIfPresent(String.self, forKey: .website) ?? ""
        priceLevel = try c.decodeIfPresent(Int.self, forKey: .priceLevel) ?? 0
        entryFee = try c.decodeIfPresent(String.self, forKey: .entryFee) ?? ""
        dressCode = try c.decodeIfPresent(String.self, forKey: .dressCode) ?? ""
        minAge = try c.decodeIfPresent(Int.self, forKey: .minAge) ?? 0
        features = try c.decodeIfPresent([String].self, forKey: .features) ?? []
        hours = (try? c.decodeIfPresent([VenueHours].self, forKey: .hours)) ?? []
        menu = (try? c.decodeIfPresent([VenueMenuItem].self, forKey: .menu)) ?? []
        acceptsReservations = try c.decodeIfPresent(Bool.self, forKey: .acceptsReservations) ?? false
        reservationRequired = try c.decodeIfPresent(Bool.self, forKey: .reservationRequired) ?? false
        reservationInfo = try c.decodeIfPresent(String.self, forKey: .reservationInfo) ?? ""
    }
    
    enum CodingKeys: String, CodingKey { case about, address, phone, website, priceLevel, entryFee, dressCode, minAge, features, hours, menu, acceptsReservations, reservationRequired, reservationInfo }
    
    static var defaultHours: [VenueHours] {
        (1...7).map { VenueHours(day: $0, open: "22:00", close: "04:00", closed: $0 <= 3) }
    }
    
    /// Şu an açık mı? Gece yarısını geçen saatleri de doğru hesaplar
    func openStatus(now: Date = Date()) -> VenueOpenStatus? {
        guard !hours.isEmpty else { return nil }
        let cal = Calendar.current
        let wd = cal.component(.weekday, from: now)            // 1 = Pazar
        let today = wd == 1 ? 7 : wd - 1                         // 1 = Pazartesi
        let yesterday = today == 1 ? 7 : today - 1
        let nowMin = cal.component(.hour, from: now) * 60 + cal.component(.minute, from: now)
        
        // Dünden taşan gece (ör. Cuma 22:00 - 04:00, şimdi Cumartesi 02:00)
        if let y = hours.first(where: { $0.day == yesterday }), !y.closed,
           let o = VenueHours.minutes(y.open), let c = VenueHours.minutes(y.close), c <= o, nowMin < c {
            return VenueOpenStatus(isOpen: true, text: String(localized: "Open until \(y.close)"))
        }
        if let t = hours.first(where: { $0.day == today }), !t.closed,
           let o = VenueHours.minutes(t.open), let c = VenueHours.minutes(t.close) {
            if c > o {
                if nowMin >= o && nowMin < c { return VenueOpenStatus(isOpen: true, text: String(localized: "Open until \(t.close)")) }
                if nowMin < o { return VenueOpenStatus(isOpen: false, text: String(localized: "Opens at \(t.open)")) }
            } else {
                if nowMin >= o { return VenueOpenStatus(isOpen: true, text: String(localized: "Open until \(t.close)")) }
                return VenueOpenStatus(isOpen: false, text: String(localized: "Opens at \(t.open)"))
            }
        }
        return VenueOpenStatus(isOpen: false, text: String(localized: "Closed now"))
    }
}

/// Mekân profilini tamamla: her madde düzenleme sayfasında doldurulabilir
struct VenueProfileCheck: Identifiable {
    let id: String
    let title: String
    let done: Bool
}

func noctVenueChecks(hasLogo: Bool, about: String, tags: [String], phone: String, website: String, instagram: String,
                     hours: [VenueHours], features: [String]) -> [VenueProfileCheck] {
    [
        VenueProfileCheck(id: "logo", title: String(localized: "Logo"), done: hasLogo),
        VenueProfileCheck(id: "about", title: String(localized: "About"), done: about.trimmingCharacters(in: .whitespacesAndNewlines).count >= 20),
        VenueProfileCheck(id: "kind", title: String(localized: "Kind of place"), done: !tags.isEmpty),
        VenueProfileCheck(id: "contact", title: String(localized: "Contact"), done: !phone.isEmpty || !website.isEmpty || !instagram.isEmpty),
        VenueProfileCheck(id: "hours", title: String(localized: "Opening hours"), done: !hours.isEmpty),
        VenueProfileCheck(id: "features", title: String(localized: "Features"), done: features.count >= 3)
    ]
}

extension BusinessProfile {
    var profileChecks: [VenueProfileCheck] {
        noctVenueChecks(hasLogo: !logoBase64.isEmpty, about: details.about, tags: tags, phone: details.phone,
                        website: details.website, instagram: instagram, hours: details.hours, features: details.features)
    }
    /// Profil ne kadar dolu? (0...1)
    var completeness: Double {
        let c = profileChecks
        return Double(c.filter { $0.done }.count) / Double(c.count)
    }
}

/// Takip edilen mekândan bir etkinlik (NoctNoct sekmesinde gösterilir)
struct FollowedEvent: Identifiable {
    let spot: NoctSpot
    let event: NoctEvent
    var id: String { spot.id + "_" + event.id.uuidString }
}


// MARK: - ÖNE ÇIKAN ETKİNLİKLER
extension NoctSpot {
    func isFeatured(_ e: NoctEvent, now: Date = Date()) -> Bool {
        (featuredEvents[e.id.uuidString] ?? .distantPast) > now
    }
    /// Etkinlik önerisi alabilir mi (ekibi var ya da Noct'un kamuya açık alanı)
    var acceptsProposals: Bool { !ownerId.isEmpty || !team.isEmpty || isPublic }
    /// Kamuya açık alan ve henüz kimse sahiplenmedi: etkinlik için izin belgesi istenir, Noct onaylar
    var needsPermit: Bool { isPublic && ownerId.isEmpty && team.isEmpty }
    var isManagedPublic: Bool { isPublic && !(ownerId.isEmpty && team.isEmpty) }
    /// Mekân öne çıkarılmış mı (şimdi geçerli)
    var isFeaturedVenue: Bool { (featuredUntil ?? .distantPast) > Date() }
    var hasFeaturedEvent: Bool { events.activeEvents.contains { isFeatured($0) && !$0.cancelled } }
    /// Mekân sayfasında sıralama: öne çıkanlar önce
    var displayEvents: [NoctEvent] {
        let a = events.activeEvents
        return a.filter { isFeatured($0) } + a.filter { !isFeatured($0) }
    }
}

// MARK: - REZERVASYON
/// status: "pending" (bekliyor) → "accepted" / "declined" (mekân) ya da "cancelled" (kullanıcı / mekân)
struct NoctReservation: Identifiable, Codable {
    var id: String = UUID().uuidString
    var userId: String
    var username: String
    var venueId: String
    var venueName: String
    var ownerId: String
    var date: Date
    var partySize: Int
    var note: String
    var status: String
    var ownerNote: String? = nil
    var eventId: String? = nil
    var eventTitle: String? = nil
    var createdAt: Date
    // İletişim: SADECE bu rezervasyonun mekânı ve kullanıcının kendisi görür
    var contactName: String? = nil
    var contactPhone: String? = nil
    // AŞAMA 2 (ödeme): bu alanları SADECE sunucu yazar (kurallar uygulamanın yazmasını engeller)
    var depositAmount: Int? = nil      // kuruş cinsinden kapora
    var paymentStatus: String? = nil   // "unpaid" / "paid" / "refunded"
    // MESAJLAŞMA: rezervasyon, misafir ile mekân arasında bir sohbet gibi çalışır
    var lastMessageAt: Date? = nil
    var lastSenderId: String? = nil
    var lastPreview: String? = nil
    var lastFromVenue: Bool? = nil
    var lastSenderName: String? = nil
    /// Rezervasyona eklenen arkadaşlar: rezervasyon onların da planında görünür, sohbete katılırlar
    var guestIds: [String]? = nil
    var people: [String] { [userId] + (guestIds ?? []) }
    /// Ekleyebileceği en fazla kişi (kendisi hariç)
    var guestLimit: Int { max(0, partySize - 1) }
    /// Sohbet, rezervasyon saatinden 2 gün sonrasına kadar açık
    var chatOpen: Bool { date > Date().addingTimeInterval(-2 * 86400) }
    var activityAt: Date { lastMessageAt ?? createdAt }
    
    var isUpcoming: Bool { date > Date().addingTimeInterval(-6 * 3600) }
    var isActive: Bool { status == "pending" || status == "accepted" }
    var statusLabel: String {
        switch status {
        case "pending": return String(localized: "Waiting for venue")
        case "accepted": return String(localized: "Confirmed")
        case "declined": return String(localized: "Declined")
        case "cancelled": return ownerNote != nil ? "Cancelled by venue" : "Cancelled"
        default: return status.capitalized
        }
    }
    var whenText: String {
        "\(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())) · \(partySize) \(partySize == 1 ? "person" : "people")"
    }
}


// MARK: - PLAN YARDIMCILARI
extension NoctPlan {
    var whenText: String {
        let cal = Calendar.current
        let t = date.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(date) { return cal.component(.hour, from: date) >= 17 ? String(localized: "Tonight \(t)") : String(localized: "Today \(t)") }
        if cal.isDateInTomorrow(date) { return String(localized: "Tomorrow \(t)") }
        return "\(date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))) \(t)"
    }
}

// MARK: - İŞLETME: GÜNLÜK İSTATİSTİK
/// businesses/{id}/stats/{yyyy-MM-dd} dokümanı
struct VenueStatDay: Codable, Identifiable {
    var day: String
    var views: Int = 0
    var checkIns: Int = 0
    var ticketClicks: Int = 0
    var reservations: Int = 0
    var follows: Int = 0
    var unfollows: Int = 0
    var id: String { day }
    
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decodeIfPresent(String.self, forKey: .day) ?? ""
        views = try c.decodeIfPresent(Int.self, forKey: .views) ?? 0
        checkIns = try c.decodeIfPresent(Int.self, forKey: .checkIns) ?? 0
        ticketClicks = try c.decodeIfPresent(Int.self, forKey: .ticketClicks) ?? 0
        reservations = try c.decodeIfPresent(Int.self, forKey: .reservations) ?? 0
        follows = try c.decodeIfPresent(Int.self, forKey: .follows) ?? 0
        unfollows = try c.decodeIfPresent(Int.self, forKey: .unfollows) ?? 0
    }
    enum CodingKeys: String, CodingKey { case day, views, checkIns, ticketClicks, reservations, follows, unfollows }
}

/// "2026-11-03" biçiminde gün anahtarı
func noctDayKey(_ date: Date = Date()) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.dateFormat = "yyyy-MM-dd"
    return f.string(from: date)
}


// MARK: - REZERVASYON İLETİŞİM BİLGİSİ
/// Telefonu sadeleştirir: rakamlar ve baştaki + kalır
func noctCleanPhone(_ raw: String) -> String {
    var out = ""
    for (i, ch) in raw.trimmingCharacters(in: .whitespaces).enumerated() {
        if ch.isNumber || (ch == "+" && i == 0) { out.append(ch) }
    }
    return out
}

func noctPhoneLooksValid(_ raw: String) -> Bool {
    let digits = noctCleanPhone(raw).filter { $0.isNumber }
    return digits.count >= 10 && digits.count <= 15
}


// MARK: - BU GECE DURUMU + GECE İSTATİSTİKLERİ
enum TonightOption: String, CaseIterable, Identifiable {
    case out, plans, chill
    var id: String { rawValue }
    var label: String {
        switch self {
        case .out: return String(localized: "🔥 Going out tonight")
        case .plans: return String(localized: "👀 Looking for plans")
        case .chill: return String(localized: "🛋️ Staying in")
        }
    }
    var short: String {
        switch self {
        case .out: return String(localized: "🔥 Out")
        case .plans: return String(localized: "👀 Open to plans")
        case .chill: return String(localized: "🛋️ In")
        }
    }
}

extension User {
    /// "Gece" sabah 06:00'da biter; durum o geceye aitse geçerlidir
    var activeTonightOption: TonightOption? {
        guard let s = tonightStatus, let at = tonightStatusAt, let opt = TonightOption(rawValue: s) else { return nil }
        let cal = Calendar.current
        let now = Date()
        var start = cal.date(bySettingHour: 6, minute: 0, second: 0, of: now) ?? now
        if start > now { start = cal.date(byAdding: .day, value: -1, to: start) ?? start }
        return at >= start ? opt : nil
    }
    
    /// Art arda kaç hafta en az bir kez dışarı çıktı (bu hafta henüz çıkmadıysa seri bozulmaz)
    var weekStreak: Int {
        let days = checkInDays ?? []
        if days.isEmpty { return 0 }
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        var cal = Calendar(identifier: .iso8601); cal.timeZone = .current
        func weekKey(_ d: Date) -> String {
            let c = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: d)
            return "\(c.yearForWeekOfYear ?? 0)-\(c.weekOfYear ?? 0)"
        }
        let weeks = Set(days.compactMap { f.date(from: $0) }.map(weekKey))
        var cursor = Date()
        if !weeks.contains(weekKey(cursor)) { cursor = cal.date(byAdding: .weekOfYear, value: -1, to: cursor) ?? cursor }
        var streak = 0
        while weeks.contains(weekKey(cursor)) {
            streak += 1
            cursor = cal.date(byAdding: .weekOfYear, value: -1, to: cursor) ?? cursor
        }
        return streak
    }
    
    var nightsThisMonth: Int {
        let prefix = String(noctDayKey().prefix(7))   // "2026-11"
        return (checkInDays ?? []).filter { $0.hasPrefix(prefix) }.count
    }
    
    var favoriteVenueId: String? {
        venueVisits?.max(by: { $0.value < $1.value })?.key
    }
}

/// Ay evresi seviyeleri: puan aralıkları
enum NoctLevels {
    static let bounds = [0, 100, 500, 1000, 2500, 5000]
    /// (bu seviyenin başlangıcı, sonraki seviyenin başlangıcı) — son seviyede nil
    static func range(for score: Int) -> (Int, Int?) {
        var lower = 0
        for b in bounds where score >= b { lower = b }
        let next = bounds.first(where: { $0 > score })
        return (lower, next)
    }
}


// MARK: - GECE ANILARI
/// Birlikte en çok dışarı çıktığın arkadaşlar
struct CrewMate: Identifiable {
    let user: User
    let nights: Int
    var id: String { user.id }
}


// MARK: - MEKÂN EKİBİ (ROLLER)
/// Sahip > Müdür > Etkinlik müdürü > Kapı / Personel
enum VenueRole: String, CaseIterable, Identifiable, Codable {
    case owner, manager, events, staff
    var id: String { rawValue }
    
    var rank: Int {
        switch self {
        case .owner: return 4
        case .manager: return 3
        case .events: return 2
        case .staff: return 1
        }
    }
    var title: String {
        switch self {
        case .owner: return String(localized: "Owner")
        case .manager: return String(localized: "Manager")
        case .events: return String(localized: "Event manager")
        case .staff: return String(localized: "Door / Staff")
        }
    }
    var icon: String {
        switch self {
        case .owner: return "crown.fill"
        case .manager: return "briefcase.fill"
        case .events: return "calendar"
        case .staff: return "person.badge.shield.checkmark.fill"
        }
    }
    var summary: String {
        switch self {
        case .owner: return String(localized: "Full control. Adds other owners, managers and everyone else.")
        case .manager: return String(localized: "Edits the venue profile, photos, events and reservations. Adds event managers and staff.")
        case .events: return String(localized: "Creates and edits events, sees insights and reservations.")
        case .staff: return String(localized: "Sees and answers reservations at the door.")
        }
    }
    var canEditProfile: Bool { rank >= 3 }
    var canManageTeam: Bool { rank >= 3 }
    var canManageEvents: Bool { rank >= 2 }
    var canSeeInsights: Bool { rank >= 2 }
    /// Bu rolün ekibe ekleyebileceği roller: sahipler her rolü (başka sahip dahil), diğerleri sadece kendinden düşük
    var assignableRoles: [VenueRole] { self == .owner ? VenueRole.allCases : VenueRole.allCases.filter { $0.rank < rank } }
}

extension BusinessProfile {
    /// Bu kişinin mekândaki rolü (yoksa nil)
    func role(of uid: String) -> VenueRole? {
        if uid.isEmpty { return nil }
        if ownerId == uid { return .owner }
        guard let r = team[uid], let role = VenueRole(rawValue: r) else { return nil }
        return role
    }
    func invitedRole(of uid: String) -> VenueRole? {
        guard let r = teamInvites[uid] else { return nil }
        return VenueRole(rawValue: r)
    }
    /// Ana sahip: mekânı ilk alan kişi (kimse çıkaramaz, diğer sahipleri o çıkarır)
    func isMainOwner(_ uid: String) -> Bool { !uid.isEmpty && ownerId == uid }
    /// Bu kişi (actor) şu üyenin rolünü değiştirip onu çıkarabilir mi?
    func canEditMember(_ uid: String, by actor: String) -> Bool {
        guard uid != actor, !isMainOwner(uid), let mine = role(of: actor), mine.canManageTeam, let theirs = role(of: uid) else { return false }
        if theirs == .owner { return isMainOwner(actor) }
        return theirs.rank < mine.rank
    }
}

extension NoctSpot {
    /// Mekânın bir yöneticisi / ekibi var mı?
    var isManaged: Bool { !ownerId.isEmpty || !team.isEmpty }
}

/// Mekân "harita kimliği": aynı yer iki kez eklenmesin
func noctMapId(lat: Double, lon: Double) -> String {
    "\(String(format: "%.4f", lat))_\(String(format: "%.4f", lon))"
}

/// Başvuru yapılacak mekân (Noct'ta kayıtlı ya da Apple Haritalar'dan)
struct ClaimTarget: Identifiable, Equatable {
    var venueId: String?        // nil = Noct'ta henüz yok
    var name: String
    var address: String
    var type: String
    var lat: Double
    var lon: Double
    var uniqueMapId: String
    var isManaged: Bool = false
    var id: String { venueId ?? uniqueMapId }
}

/// Mekân yönetim başvurusu: admin onaylar / reddeder
struct VenueClaim: Identifiable, Codable {
    var id: String = UUID().uuidString
    var reviewedAt: Date? = nil
    var userId: String
    var username: String
    var fullName: String
    var phone: String
    var role: String
    var note: String
    var venueId: String
    var venueName: String
    var venueAddress: String
    var venueType: String
    var lat: Double
    var lon: Double
    var uniqueMapId: String
    var status: String          // "pending" / "approved" / "rejected"
    var adminNote: String? = nil
    var needsDocs: Bool? = nil      // ekip ek belge istedi
    var docCount: Int? = nil        // yüklenen belge sayısı
    var reservationMode: String? = nil   // başvuruda soruldu: "off" / "optional" / "required"
    var createdAt: Date
    
    var roleValue: VenueRole { VenueRole(rawValue: role) ?? .staff }
}

/// Şikâyet (sadece admin okur)
struct NoctReport: Identifiable {
    var id: String
    var reporterId: String
    var targetUserId: String
    var reason: String
    var details: String
    var messageText: String?
    var createdAt: Date?
    
    init(id: String, data: [String: Any]) {
        self.id = id
        reporterId = data["reporterId"] as? String ?? ""
        targetUserId = data["targetUserId"] as? String ?? ""
        reason = data["reason"] as? String ?? ""
        details = data["details"] as? String ?? ""
        messageText = data["messageText"] as? String
        createdAt = (data["createdAt"] as? Timestamp)?.dateValue()
    }
}

/// Askıya alınmış hesap
struct NoctBan: Identifiable {
    var id: String
    var username: String
    var reason: String
    var createdAt: Date?
    
    init(id: String, data: [String: Any]) {
        self.id = id
        username = data["username"] as? String ?? ""
        reason = data["reason"] as? String ?? ""
        createdAt = (data["createdAt"] as? Timestamp)?.dateValue()
    }
}


// MARK: - ETKİNLİK LİSTESİ BİRLEŞTİRME (eşzamanlı düzenleme)
/// Üç yönlü birleştirme: base = düzenlemeye başladığım liste, mine = kaydettiğim, server = sunucudaki güncel liste.
/// - Benim değiştirdiğim / eklediğim etkinlik → benimki yazılır
/// - Benim sildiğim (base'de var, mine'da yok) → silinir
/// - Başkasının eklediği ya da değiştirdiği (ben dokunmadım) → sunucudaki korunur
enum NoctEventMerge {
    static func merge(base: [NoctEvent], mine: [NoctEvent], server: [NoctEvent]) -> [NoctEvent] {
        let baseById = Dictionary(base.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let mineById = Dictionary(mine.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var out: [UUID: NoctEvent] = [:]
        for e in server {
            if let m = mineById[e.id] {
                out[e.id] = (baseById[e.id] == m) ? e : m   // dokunmadıysam sunucudaki (başkasının değişikliği)
            } else if baseById[e.id] == nil {
                out[e.id] = e                                // başkası ekledi
            }                                                // base'de vardı, mine'da yok → ben sildim
        }
        for m in mine where out[m.id] == nil {
            // Sunucuda yok: yeni eklediğim ya da değiştirdiğim etkinlik. Ben dokunmadıysam başkası silmiştir.
            if let b = baseById[m.id], b == m { continue }
            out[m.id] = m
        }
        return out.values.sorted { $0.startTime < $1.startTime }
    }
}
