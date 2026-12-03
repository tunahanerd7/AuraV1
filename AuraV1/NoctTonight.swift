import SwiftUI
import CoreLocation
import UserNotifications
import FirebaseFirestore

// MARK: - BU GECE: ÖNERİ MOTORU
/// Bir mekân önerisi: neden önerildiği kısa gerekçelerle birlikte
struct NoctPick: Identifiable {
    let spot: NoctSpot
    let score: Double
    let reasons: [String]
    let event: NoctEvent?
    var id: String { spot.id }
}

/// Bir arkadaşın şu an bulunduğu mekân
struct FriendOut: Identifiable {
    let user: User
    let spot: NoctSpot?
    var id: String { user.id }
}

extension NoctManager {
    /// Bu gecenin bittiği an (sabah 06:00)
    var endOfTonight: Date {
        let cal = Calendar.current
        let now = Date()
        let six = cal.date(bySettingHour: 6, minute: 0, second: 0, of: now) ?? now
        return cal.component(.hour, from: now) < 6 ? six : (cal.date(byAdding: .day, value: 1, to: six) ?? six)
    }

    /// Mekânın bu geceki (iptal edilmemiş) etkinliği
    func tonightEvent(_ spot: NoctSpot) -> NoctEvent? {
        let end = endOfTonight
        return spot.events.activeEvents.first { !$0.cancelled && $0.startTime < end }
    }

    /// Şu an hareketli mekânlar: canlı etkinlik ya da içeride insan olanlar
    var liveSpots: [NoctSpot] {
        activeHotspots
            .filter { $0.visitors > 0 || $0.events.liveEvent != nil }
            .sorted { ($0.visitors + ($0.events.liveEvent != nil ? 10 : 0)) > ($1.visitors + ($1.events.liveEvent != nil ? 10 : 0)) }
    }

    /// Şu an bir mekânda olan arkadaşlar
    var friendsOut: [FriendOut] {
        friends
            .filter { $0.showOnline != false && $0.activeVenueId != nil }
            .map { f in FriendOut(user: f, spot: activeHotspots.first(where: { $0.id == f.activeVenueId })) }
    }

    /// "Bu gece senin için": ilgi alanları, arkadaşlar, takip, etkinlik, açıklık ve mesafeye göre puanlama
    /// Bugün sayfasının baktığı mekânlar: konum varsa 60 km içi; orada hiç etkinlik yoksa 250 km, o da yoksa her yer.
    /// Konum yoksa seçtiğin semtlerin illeri. (Akyaka'daki biri İstanbul'daki etkinliği en başta görmesin.)
    var localHotspots: [NoctSpot] { localArea.spots }
    /// Şu an hangi yarıçap kullanılıyor (0 = her yer)
    var localRadiusKm: Int { localArea.radiusKm }

    private var localArea: (spots: [NoctSpot], radiusKm: Int) {
        let all = activeHotspots
        let loc = userLocation
        let areas = currentUser?.areas ?? []
        let evCount = all.reduce(0) { $0 + $1.events.count }
        let key = "\(all.count)|\(evCount)|\(loc.map { String(format: "%.2f,%.2f", $0.coordinate.latitude, $0.coordinate.longitude) } ?? "-")|\(areas.joined(separator: ","))"
        if let c = localCache, c.key == key { return (c.spots, c.radiusKm) }
        func hasEvents(_ l: [NoctSpot]) -> Bool { l.contains { s in s.events.activeEvents.contains { !$0.cancelled && $0.endTime > Date() } } }
        var result: (spots: [NoctSpot], radiusKm: Int) = (all, 0)
        if let loc = loc {
            let withDist = all.map { ($0, CLLocation(latitude: $0.lat, longitude: $0.lon).distance(from: loc)) }
            for r in [60, 250] {
                let l = withDist.filter { $0.1 < Double(r) * 1000 }.map { $0.0 }
                if hasEvents(l) { result = (l, r); break }
            }
        } else {
            let provinces = Set(areas.compactMap { $0.split(separator: "|").first.map(String.init) })
            if !provinces.isEmpty {
                let l = all.filter { provinces.contains($0.areaProvince) }
                if hasEvents(l) { result = (l, -1) }
            }
        }
        localCache = (key, result.spots, result.radiusKm)
        return result
    }

    func tonightPicks(limit: Int = 6) -> [NoctPick] {
        let me = currentUser
        let interests = Set((me?.interests ?? []).map { $0.lowercased() })
        let followed = Set(me?.followedVenues ?? [])
        let visits = me?.venueVisits ?? [:]
        let friendsHere = Dictionary(grouping: friendsOut.compactMap { $0.spot?.id }, by: { $0 }).mapValues { $0.count }
        let friendPlans = Dictionary(grouping: visiblePlans.filter { $0.date < endOfTonight }.map { $0.venueId }, by: { $0 }).mapValues { $0.count }

        var picks: [NoctPick] = []
        for spot in localHotspots {
            if let me = me, spot.ownerId == me.id || spot.team[me.id] != nil { continue }   // kendi mekânını önerme
            var score = 0.0
            var reasons: [String] = []
            let event = tonightEvent(spot)

            // Arkadaşlar
            if let n = friendsHere[spot.id], n > 0 {
                score += 4 + Double(n)
                reasons.append(n == 1 ? String(localized: "1 friend here now") : String(localized: "\(n) friends here now"))
            }
            if let n = friendPlans[spot.id], n > 0 {
                score += 3
                reasons.append(String(localized: "Friends are planning to go"))
            }
            // Etkinliğe gidenler
            if let e = event {
                let fg = friendsGoing(spot, e).count
                if fg > 0 {
                    score += 3 + Double(fg)
                    reasons.append(fg == 1 ? String(localized: "1 friend is going") : String(localized: "\(fg) friends are going"))
                }
                score += min(2, log2(Double(rsvpCount(spot, e, .going)) + 1))
            }
            // Etkinlik
            if let e = event {
                score += e.isLiveNow ? 4 : 3
                reasons.append(e.isLiveNow ? String(localized: "Live: \(e.title)") : String(localized: "Today: \(e.title)"))
                if spot.isFeatured(e) { score += 1.5 }
            }
            // İlgi alanı eşleşmesi
            if !interests.isEmpty {
                var terms = spot.tags + [spot.currentMusic] + spot.details.features
                if let e = event { terms.append(e.title); terms += e.genres ?? []; if let l = e.lineup { terms.append(l) } }
                let lowered = terms.map { $0.lowercased() }.filter { !$0.isEmpty }
                let hit = interests.first { i in lowered.contains { $0.contains(i) || i.contains($0) } }
                if let hit = hit {
                    score += 2.5
                    let original = (me?.interests ?? []).first { $0.lowercased() == hit } ?? hit
                    reasons.append(String(localized: "Matches your taste: \(noctLoc(original))"))
                } else if let k = event.map({ NoctScene.key(event: $0, spot: spot) }) ?? NoctScene.key(spot: spot), k != "night", myScenes.contains(k), let sc = NoctScene.byKey(k) {
                    // Yoga seçtiyse yoga stüdyosu / wellness etkinliği de önerilsin (gece için genel eşleşme yazılmaz)
                    score += 2
                    reasons.append(String(localized: "Matches your interests: \(sc.label)"))
                }
            }
            // Öne çıkarılan mekân (Noct'un tanıtımı; her zaman "Öne çıkan" etiketiyle gösterilir)
            if spot.isFeaturedVenue { score += 5 }
            // Takip ve geçmiş ziyaret
            if followed.contains(spot.id) { score += 2; reasons.append(String(localized: "You follow this place")) }
            if let v = visits[spot.id], v > 0 { score += min(2, Double(v) * 0.5) }
            // Takip ettiğin sanatçı
            if let e = event, let cid = e.creatorId, isFollowingCreator(cid) {
                score += 4
                reasons.append(String(localized: "🎧 You follow \(e.creatorName ?? e.lineup ?? "")"))
            }
            // Noct fırsatı
            if let perk = spot.livePerks(tonightEventId: event?.id.uuidString).first {
                score += 1.5
                reasons.append(String(localized: "🎁 Perk: \(perk.title)"))
            }
            // Semt
            let myAreas = Set(me?.areas ?? [])
            if !myAreas.isEmpty && !spot.areaProvince.isEmpty {
                if myAreas.contains("\(spot.areaProvince)|\(spot.areaDistrict)") {
                    score += 2
                    reasons.append(String(localized: "In your area: \(spot.areaDistrict)"))
                } else if myAreas.contains("\(spot.areaProvince)|*") {
                    score += 1
                } else if !myAreas.contains(where: { $0.hasPrefix(spot.areaProvince + "|") }) {
                    score -= 1.5
                }
            }
            // Ziyaret sonrası oylar
            score += spot.vibeBoost
            if let share = spot.vibeLoveShare, share >= 0.7 {
                reasons.append(String(localized: "Loved by \(Int((share * 100).rounded()))% of visitors"))
            }
            // Kalabalık
            // (Sayı gösterilmiyor: sayaç uygulaması kapalı kalanlar yüzünden şişebiliyor; sadece sıralamada hafif etki)
            if spot.visitors > 0 {
                score += min(1.5, log2(Double(spot.visitors) + 1) / 2)
            }
            // Açık mı?
            if let st = spot.details.openStatus() {
                if st.isOpen { score += 1 } else if event == nil { score -= 2 }
            }
            // Mesafe
            if let loc = userLocation {
                let km = loc.distance(from: CLLocation(latitude: spot.lat, longitude: spot.lon)) / 1000
                if km < 3 { score += 1 } else if km > 20 { score -= 2 }
            }
            if score > 0.5 { picks.append(NoctPick(spot: spot, score: score, reasons: Array(reasons.prefix(2)), event: event)) }
        }
        return Array(picks.sorted { $0.score > $1.score }.prefix(limit))
    }

    /// Bu hafta: takip ettiğin mekânların ve öne çıkan etkinlikler (7 gün)
    var weekItems: [FollowedEvent] {
        let limit = Date().addingTimeInterval(7 * 86400)
        var seen = Set<String>()
        return (featuredItems + followedEvents)
            .filter { $0.event.startTime < limit && !$0.event.cancelled }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.event.startTime < $1.event.startTime }
    }
}

// MARK: - YEREL BİLDİRİMLER (sunucu gerektirmez, ücretsiz)
@MainActor
final class NoctReminders {
    static let shared = NoctReminders()
    private let center = UNUserNotificationCenter.current()

    func status() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// İzin iste; verilirse haftalık hatırlatmaları kur
    func requestPermission() async -> Bool {
        let ok = (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        if ok { scheduleWeekly(); UIApplication.shared.registerForRemoteNotifications() }
        return ok
    }

    /// Perşembe 19:00 hafta sonu, Cumartesi 20:30 bu gece hatırlatması
    func scheduleWeekly() {
        center.removePendingNotificationRequests(withIdentifiers: ["weekly_thu", "weekly_sat"])
        add(id: "weekly_thu", title: String(localized: "The weekend is coming 🌙"),
            body: String(localized: "See what's on this weekend and make a plan with your friends."),
            weekday: 5, hour: 19, minute: 0)
        add(id: "weekly_sat", title: String(localized: "What's on today? ✨"),
            body: String(localized: "See where it's lively right now and who's out."),
            weekday: 7, hour: 20, minute: 30)
    }

    private func add(id: String, title: String, body: String, weekday: Int, hour: Int, minute: Int) {
        let c = UNMutableNotificationContent()
        c.title = title; c.body = body; c.sound = .default
        var d = DateComponents(); d.weekday = weekday; d.hour = hour; d.minute = minute
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNCalendarNotificationTrigger(dateMatching: d, repeats: true)))
    }

    /// Katıldığım planlar için 1 saat önce, takip ettiğim mekânların etkinlikleri için 2 saat önce hatırlatma
    func syncReminders(plans: [NoctPlan], myId: String, events: [FollowedEvent]) async {
        guard await status() == .authorized else { return }
        let pending = await center.pendingNotificationRequests()
        center.removePendingNotificationRequests(withIdentifiers: pending.map { $0.identifier }.filter { $0.hasPrefix("plan_") || $0.hasPrefix("event_") })
        let now = Date()
        for p in plans.filter({ $0.attendees.contains(myId) }).prefix(20) {
            let at = p.date.addingTimeInterval(-3600)
            guard at > now else { continue }
            let c = UNMutableNotificationContent()
            c.title = String(localized: "Your plan starts in 1 hour")
            c.body = String(localized: "\(p.venueName) · get ready 🌙")
            c.sound = .default
            schedule(id: "plan_\(p.id)", content: c, at: at)
        }
        for f in events.prefix(20) {
            let at = f.event.startTime.addingTimeInterval(-2 * 3600)
            guard at > now, !f.event.cancelled else { continue }
            let c = UNMutableNotificationContent()
            c.title = String(localized: "\(f.event.title) starts in 2 hours")
            c.body = String(localized: "At \(f.spot.name). Tap to see who's going.")
            c.sound = .default
            schedule(id: "event_\(f.spot.id)_\(f.event.id.uuidString)", content: c, at: at)
        }
    }

    private func schedule(id: String, content: UNMutableNotificationContent, at date: Date) {
        let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        center.add(UNNotificationRequest(identifier: id, content: content, trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
    }
}


// MARK: - GİDİYORUM / İLGİLENİYORUM
/// Herkes sadece sayıyı görür; kimin gittiğini yalnızca arkadaşlar görür. Mekân da sadece sayıyı görür.
enum RSVPState: String { case going, interested }

extension NoctManager {
    /// Tekrarlayan etkinliklerde her haftanın kaydı ayrı tutulur
    func occurrenceKey(_ e: NoctEvent) -> String { "\(e.id.uuidString)@\(noctDayKey(e.startTime))" }
    func userRSVPKey(_ spot: NoctSpot, _ e: NoctEvent) -> String { "\(spot.id)|\(occurrenceKey(e))" }
    
    func rsvp(_ spot: NoctSpot, _ e: NoctEvent) -> RSVPState? {
        let k = userRSVPKey(spot, e)
        if currentUser?.going?.contains(k) == true { return .going }
        if currentUser?.interested?.contains(k) == true { return .interested }
        return nil
    }
    
    func rsvpCount(_ spot: NoctSpot, _ e: NoctEvent, _ st: RSVPState) -> Int {
        let live = activeHotspots.first(where: { $0.id == spot.id }) ?? spot
        return max(0, live.rsvp["\(occurrenceKey(e))_\(st == .going ? "g" : "i")"] ?? 0)
    }
    
    /// Giden arkadaşlar: "gidiyorum" diyenler + o etkinlik için kurulan plana katılanlar (sadece arkadaşlar görür)
    func friendsGoing(_ spot: NoctSpot, _ e: NoctEvent) -> [User] {
        let k = userRSVPKey(spot, e)
        let day = noctDayKey(e.startTime.addingTimeInterval(-6 * 3600))
        let inPlans = Set(visiblePlans.filter { $0.venueId == spot.id && $0.eventId == e.id.uuidString
                                                && noctDayKey($0.date.addingTimeInterval(-6 * 3600)) == day }.flatMap { $0.attendees })
        return friends.filter { ($0.going ?? []).contains(k) || inPlans.contains($0.id) }
    }
    func friendsInterested(_ spot: NoctSpot, _ e: NoctEvent) -> [User] {
        let k = userRSVPKey(spot, e)
        let g = Set(friendsGoing(spot, e).map { $0.id })
        return friends.filter { ($0.interested ?? []).contains(k) && !g.contains($0.id) }
    }
    
    /// nil = vazgeç
    func setRSVP(_ new: RSVPState?, spot: NoctSpot, event e: NoctEvent) {
        guard currentUser != nil else { return }
        // Rezervasyon zorunlu: "gidiyorum" ancak rezervasyon onaylanınca
        if new == .going && needsReservation(spot, e) && reservation(for: spot, e)?.status != "accepted" { return }
        let old = rsvp(spot, e)
        guard old != new else { return }
        let k = userRSVPKey(spot, e)
        // Kendi profilim (arkadaşlarım "kim gidiyor"u buradan görür)
        var going = currentUser?.going ?? [], interested = currentUser?.interested ?? []
        going.removeAll { $0 == k }; interested.removeAll { $0 == k }
        if new == .going { going.append(k) }
        if new == .interested { interested.append(k) }
        currentUser?.going = going; currentUser?.interested = interested
        // Mekândaki "gidiyorum / ilgileniyorum" sayacını sunucu günceller (kişi başına etkinlik başına bir kez sayılır).
        // Sunucu durumumu okuyacağı için önce kayıt bitmeli.
        let vid = spot.id, occ = occurrenceKey(e)
        writeMe(["going": going, "interested": interested]) { err in
            guard err == nil else { return }
            Task { @MainActor [weak self] in self?.notify("rsvp", ref: ["venueId": vid, "occ": occ]) }
        }
        syncTopics()
        if new == .going { HapticManager.shared.simpleSuccess() }
    }
    
    /// Geçmiş etkinliklerin kayıtlarını profilden temizle
    func pruneOldRSVPs() {
        guard currentUser != nil else { return }
        let yesterday = noctDayKey(Date().addingTimeInterval(-86400))
        func keep(_ k: String) -> Bool { (k.components(separatedBy: "@").last ?? "") >= yesterday }
        let g = currentUser?.going ?? [], i = currentUser?.interested ?? []
        let g2 = g.filter(keep), i2 = i.filter(keep)
        guard g2.count != g.count || i2.count != i.count else { return }
        currentUser?.going = g2; currentUser?.interested = i2
        writeMe(["going": g2, "interested": i2])
        syncTopics()
    }
    
    /// Gidiyorum dediğim etkinlikler (hatırlatma için)
    var myGoingEvents: [FollowedEvent] {
        activeHotspots.flatMap { s in s.events.activeEvents.filter { rsvp(s, $0) == .going }.map { FollowedEvent(spot: s, event: $0) } }
    }
}

// MARK: - HIZLI FİLTRELER
enum TonightFilter: String, CaseIterable, Identifiable {
    // Keşif alanları (Noct sadece gece değil) + birkaç ince filtre
    case all, nearby, free, nightlife, dayOutdoor, wellness, sport, culture, food, techno, house, cocktails
    var id: String { rawValue }
    /// Alan filtresiyse karşılığı
    var sceneKey: String? {
        switch self {
        case .nightlife: return "night"
        case .dayOutdoor: return "day"
        case .wellness: return "wellness"
        case .sport: return "sport"
        case .culture: return "culture"
        case .food: return "food"
        default: return nil
        }
    }
    var label: String {
        switch self {
        case .all: return String(localized: "All")
        case .nightlife: return String(localized: "🌙 Nightlife")
        case .dayOutdoor: return String(localized: "☀️ Day & outdoors")
        case .wellness: return String(localized: "🧘 Wellness")
        case .sport: return String(localized: "🏃 Sport")
        case .culture: return String(localized: "🎭 Culture")
        case .food: return String(localized: "🍽 Food & drink")
        case .techno: return "Techno"
        case .house: return "House"
        case .cocktails: return String(localized: "🍸 Cocktails")
        case .free: return String(localized: "Free entry")
        case .nearby: return String(localized: "📍 Nearby")
        }
    }
}

extension NoctManager {
    func matches(_ spot: NoctSpot, event: NoctEvent?, _ f: TonightFilter) -> Bool {
        // Etkinlik varsa SADECE etkinliğin kendi bilgilerine bakılır (mekânın genel özellikleri karışmasın:
        // "canlı müzik" özelliği olan bir mekândaki House gecesi canlı müzik değildir)
        let genres = Set((event?.genres ?? []).map { $0.lowercased() })
        let eventText = [event?.title ?? "", event?.lineup ?? ""].joined(separator: " ").lowercased()
        let venueText = ([spot.currentMusic] + spot.tags + spot.details.features).joined(separator: " ").lowercased()
        func genre(_ names: [String], words: [String]) -> Bool {
            if let _ = event {
                return names.contains { genres.contains($0.lowercased()) } || words.contains { eventText.contains($0) }
            }
            return words.contains { venueText.contains($0) }
        }
        switch f {
        case .all: return true
        case .nightlife, .dayOutdoor, .wellness, .sport, .culture, .food:
            let k = f.sceneKey ?? ""
            if let e = event { return NoctScene.key(event: e, spot: spot) == k }
            return NoctScene.key(spot: spot) == k
        case .techno: return genre(["Techno", "Melodic Techno", "Hard Techno"], words: ["techno"])
        case .house: return genre(["House", "Deep House", "Afro House", "Tech House", "Progressive House"], words: ["house"])
        case .cocktails: return venueText.contains("cocktail") || venueText.contains("kokteyl")
        case .free:
            if let e = event { return e.entryType == "free" }
            let fee = spot.details.entryFee.lowercased()
            return fee.contains("free") || fee.contains("ücretsiz")
        case .nearby:
            guard let l = userLocation else { return false }
            return l.distance(from: CLLocation(latitude: spot.lat, longitude: spot.lon)) < 3000
        }
    }
}

// MARK: - BU GECE EKRANI (saate göre değişir)
enum TonightMode {
    case plan, live, weekend
    /// Ana sayfa saate bağlı değil: her ülkede, günün her saatinde aynı mantık ("bugün neler var")
    static var now: TonightMode { .plan }
}

/// Bu Gece üstündeki tarih seçici
enum TonightDay: String, CaseIterable, Identifiable {
    case tonight, tomorrow, weekend
    var id: String { rawValue }
    var label: LocalizedStringKey {
        switch self { case .tonight: return "Today"; case .tomorrow: return "Tomorrow"; case .weekend: return "Weekend" }
    }
}

struct TonightView: View {
    @ObservedObject var manager: NoctManager
    @Binding var showAuthFlow: Bool
    @State private var selectedSpot: NoctSpot?
    @State private var selectedPlan: NoctPlan?
    @State private var notifStatus: UNAuthorizationStatus = .authorized
    @State private var filter: TonightFilter = .all
    @State private var planSpot: NoctSpot?
    @State private var eventDetail: FollowedEvent?
    @State private var mode: TonightMode = TonightMode.now
    @State private var heroPage: String?
    @State private var goingWith: FollowedEvent?
    @AppStorage("noct.tasteDone") private var tasteDone = false
    @AppStorage("noct.areaDone") private var areaDone = false
    @State private var showSafetyT = false
    @State private var showArtists = false
    @State private var showUpdatesT = false
    @State private var shareHere: NoctSpot?
    @State private var showAreas = false
    @State private var day: TonightDay = .tonight
    @Namespace private var dayNS
    @State private var followSpot: NoctSpot?
    @State private var followArtist: String?
    
    private var areaCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "mappin.and.ellipse").font(.title3).foregroundColor(.white)
                .frame(width: 44, height: 44).background(TonightStyle.grad, in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("Where do you hang out?").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                Text("Pick your areas, see what's on there first.").font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
            Spacer(minLength: 0)
            Button(action: { showAreas = true }) {
                Text("Pick").font(.noct(13, .bold)).foregroundColor(.white)
                    .padding(.horizontal, 14).frame(height: 34).background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain)
            Button(action: { withAnimation { areaDone = true } }) {
                Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(NoctTheme.secondaryText)
                    .frame(width: 26, height: 26).background(Color.white.opacity(0.08), in: Circle())
            }.buttonStyle(.plain)
        }
        .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .sheet(isPresented: $showAreas, onDismiss: { if !(manager.currentUser?.areas ?? []).isEmpty { areaDone = true } }) { NoctSheetWrap {
            NavigationStack {
                AreaSettingsView(manager: manager)
            }
        } }
    }
    
    // MARK: Veri
    private func filtered(_ list: [FollowedEvent]) -> [FollowedEvent] { list.filter { manager.matches($0.spot, event: $0.event, filter) } }
    private func events(from start: Date, to end: Date) -> [FollowedEvent] {
        manager.localHotspots
            .flatMap { s in s.events.activeEvents.filter { !$0.cancelled && $0.endTime > start && $0.startTime < end }.map { FollowedEvent(spot: s, event: $0) } }
    }
    private var tonight: [FollowedEvent] { filtered(events(from: Date(), to: manager.endOfTonight)) }
    /// Seçili gün aralığı (gece 06:00'ya kadar bir önceki güne sayılır)
    private var window: (start: Date, end: Date) {
        let eot = manager.endOfTonight
        switch day {
        case .tonight: return (Date(), eot)
        case .tomorrow: return (eot, eot.addingTimeInterval(86400))
        case .weekend:
            let cal = Calendar.current, now = Date()
            let shifted = now.addingTimeInterval(-6 * 3600)
            let wd = cal.component(.weekday, from: shifted)          // 1 Pazar … 6 Cuma, 7 Cumartesi
            let base = cal.startOfDay(for: shifted)
            let toMon = (2 - wd + 7) % 7 == 0 ? 7 : (2 - wd + 7) % 7
            let end = cal.date(byAdding: .hour, value: 24 * toMon + 6, to: base) ?? eot
            if wd == 6 || wd == 7 || wd == 1 { return (now, end) }
            let toFri = (6 - wd + 7) % 7
            let start = cal.date(byAdding: .hour, value: 24 * toFri + 12, to: base) ?? now
            return (start, end)
        }
    }
    private var inRange: [FollowedEvent] {
        day == .tonight ? tonight : filtered(events(from: window.start, to: window.end)).filter { $0.event.startTime >= window.start }
    }
    private var upcoming: [FollowedEvent] {
        filtered(events(from: manager.endOfTonight, to: Date().addingTimeInterval(7 * 86400)))
            .filter { $0.event.startTime >= manager.endOfTonight }
            .sorted { $0.event.startTime < $1.event.startTime }
    }
    /// Öne çıkan (ücretli) etkinlik > şu an devam eden > arkadaşların gittiği > zevkine uygun > çok kişinin gittiği
    private func rank(_ f: FollowedEvent, _ pickIds: Set<String> = []) -> Double {
        var s = 0.0
        if f.spot.isFeatured(f.event) { s += 100 }
        if f.event.isLiveNow { s += 40 }
        s += Double(manager.friendsGoing(f.spot, f.event).count) * 12
        s += Double(manager.rsvpCount(f.spot, f.event, .going)) * 1.5
        if pickIds.contains(f.spot.id) { s += 15 }
        if manager.rsvp(f.spot, f.event) == .going { s += 5 }
        if let c = f.event.creatorId, manager.isFollowingCreator(c) { s += 25 }
        if manager.myScenes.contains(NoctScene.key(event: f.event, spot: f.spot)) { s += 8 }
        return s
    }
    /// En üstteki büyük afişler
    private var heroEvents: [FollowedEvent] {
        let t = inRange
        let pool = day == .tonight && (mode == .weekend || t.isEmpty) ? (t + upcoming) : t
        let pickIds = Set(manager.tonightPicks(limit: 20).map { $0.spot.id })
        let scored = pool.map { ($0, rank($0, pickIds)) }.sorted { $0.1 > $1.1 }
        return Array(scored.prefix(30).map { $0.0 })
    }
    private func inHero(_ f: FollowedEvent) -> Bool { heroEvents.contains { $0.id == f.id && $0.event.startTime == f.event.startTime } }
    private var venuePicks: [NoctPick] {
        let picks = manager.tonightPicks(limit: 40).filter { manager.matches($0.spot, event: $0.event, filter) }
        let featured = picks.filter { $0.spot.isFeaturedVenue }
        return featured + picks.filter { !$0.spot.isFeaturedVenue }.prefix(8)
    }
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    header
                    if !manager.isGuest && manager.mySafety != nil {
                        SafetyBanner(manager: manager) { showSafetyT = true }.padding(.horizontal)
                    }
                    if !manager.isGuest && !manager.checkInChoices.isEmpty {
                        CheckInChoiceCard(manager: manager).padding(.horizontal)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    if !manager.isGuest, let v = manager.vibePrompt {
                        VibePromptCard(manager: manager, visit: v).id(v.id).padding(.horizontal)
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }
                    filterChips

                    // ① ARKADAŞLARIN — kararı en çok "kim gidiyor?" belirler
                    friendsBlock

                    // Yakında etkinlik yoksa nereden gösterdiğimizi söyle
                    if manager.userLocation != nil && manager.localRadiusKm != 60 {
                        Label(manager.localRadiusKm == 250 ? String(localized: "Nothing close by today, showing events within 250 km")
                              : String(localized: "Nothing close by yet, showing events from everywhere"), systemImage: "location.circle")
                            .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal)
                    }

                    // ② SENİN İÇİN
                    let hero = heroEvents
                    if !hero.isEmpty {
                        section("FOR YOU") { heroCarousel(hero) }
                    } else {
                        emptyNudge
                    }
                    // İlgi alanlarına göre: yoga, sahil koşusu, gündüz partisi… (gece dışı alanlar da)
                    if filter == .all && !manager.isGuest {
                        RhythmEventsRail(manager: manager) { eventDetail = $0 }
                    }

                    if notifStatus == .notDetermined && !manager.isGuest {
                        notificationCard.padding(.horizontal)
                    }

                    // Az kişiyi takip eden (yeni) kullanıcı: önce keşfet (kimi takip edeceğini göster), sonra takip akışı.
                    // Çok takip eden: önce kendi akışı, sonra keşfet.
                    if followsFew {
                        discoverArtists
                        discoverPlaces
                        followingBlock
                    } else {
                        followingBlock
                        discoverArtists
                        discoverPlaces
                    }

                    if !manager.isGuest && !tasteDone && (manager.currentUser?.interests ?? []).count < 3 {
                        TasteCard(manager: manager).padding(.horizontal)
                    }
                    if !manager.isGuest && !areaDone && (manager.currentUser?.areas ?? []).isEmpty {
                        areaCard.padding(.horizontal)
                    }

                    Spacer(minLength: 110)
                }
            }
            .background(NoctTheme.bg.ignoresSafeArea())
            .refreshable { manager.refreshFriends(); mode = TonightMode.now }
            .sheet(item: $selectedSpot) { s in NoctSheetWrap {
                VenueDetailView(manager: manager, spot: manager.activeHotspots.first(where: { $0.id == s.id }) ?? s, showAuthFlow: $showAuthFlow)
                    .presentationDetents([.fraction(0.85), .large])
            } }
            .sheet(item: $selectedPlan) { p in NoctSheetWrap { PlanDetailView(manager: manager, plan: p) } }
            .sheet(item: $planSpot) { s in NoctSheetWrap { CreatePlanView(manager: manager, preselected: s) } }
            .sheet(item: $goingWith) { f in NoctSheetWrap { GoingWithSheet(manager: manager, spot: f.spot, event: f.event).presentationDetents([.large]) } }
            .sheet(isPresented: $showSafetyT) { NoctSheetWrap { SafetySheet(manager: manager) } }
            .sheet(isPresented: $showArtists) { NoctSheetWrap { CreatorDiscoverSheet(manager: manager) } }
            .sheet(isPresented: $showUpdatesT) { NoctSheetWrap { UpdatesSheet(manager: manager) } }
            .sheet(item: $followSpot) { s in NoctSheetWrap {
                VenueDetailView(manager: manager, spot: manager.activeHotspots.first(where: { $0.id == s.id }) ?? s, showAuthFlow: $showAuthFlow)
                    .presentationDetents([.fraction(0.85), .large])
            } }
            .sheet(item: Binding(get: { followArtist.map { ArtistRef(id: $0) } }, set: { followArtist = $0?.id })) { r in NoctSheetWrap {
                NavigationStack { CreatorProfileView(manager: manager, creatorId: r.id) }
            } }
            .fullScreenCover(item: $shareHere) { sp in ShareMomentSheet(manager: manager, spot: sp) }
            .sheet(item: $eventDetail) { f in NoctSheetWrap {
                EventDetailModal(event: f.event, venueId: f.spot.id, featured: f.spot.isFeatured(f.event),
                                 onTicketTap: { manager.recordTicketClick(f.spot.id) }, manager: manager, spot: f.spot)
            } }
            .onAppear { mode = TonightMode.now }
            .task {
                manager.pruneOldRSVPs()
                notifStatus = await NoctReminders.shared.status()
                if notifStatus == .authorized, let me = manager.currentUser?.id {
                    NoctReminders.shared.scheduleWeekly()
                    await NoctReminders.shared.syncReminders(plans: manager.visiblePlans, myId: me, events: manager.myGoingEvents + manager.followedEvents)
                }
            }
        }
    }
    
    /// Gidiyorum: açıksa kapat; değilse işaretle ve "kimlerle?" sayfasını aç
    private func toggleGoing(_ f: FollowedEvent) {
        if manager.needsReservation(f.spot, f.event) {
            eventDetail = f
            return
        }
        if manager.rsvp(f.spot, f.event) == .going {
            manager.setRSVP(nil, spot: f.spot, event: f.event)
        } else {
            manager.setRSVP(.going, spot: f.spot, event: f.event)
            if !manager.friends.isEmpty { goingWith = f }
        }
    }
    
    /// Arkadaşlarının gittiği / ilgilendiği ama senin henüz katılmadığın etkinlikler
    private var friendsPull: [FriendPull] {
        (tonight + upcoming).compactMap { f in
            guard manager.rsvp(f.spot, f.event) == nil else { return nil }
            let k = manager.userRSVPKey(f.spot, f.event)
            let g = manager.friends.filter { ($0.going ?? []).contains(k) }
            let i = manager.friends.filter { ($0.interested ?? []).contains(k) }
            if !g.isEmpty { return FriendPull(f: f, users: g, going: true) }
            if !i.isEmpty { return FriendPull(f: f, users: i, going: false) }
            return nil
        }
        .sorted { $0.users.count > $1.users.count }
    }
    
    private func friendsPullCard(_ item: FriendPull) -> some View {
        let names = item.users.prefix(2).map { $0.username }.joined(separator: ", ")
        let more = item.users.count - min(2, item.users.count)
        return HStack(spacing: 12) {
            Button(action: { eventDetail = item.f }) {
                HStack(spacing: 12) {
                    ZStack(alignment: .bottomTrailing) {
                        EventPosterFill(venueId: item.f.spot.id, event: item.f.event, fallbackLogo: item.f.spot.img)
                            .frame(width: 56, height: 72).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        ProfileCircle(imgBase64: item.users.first?.profileImgBase64 ?? "", size: 26, fallbackIcon: "person.fill")
                            .overlay(Circle().stroke(NoctTheme.surface, lineWidth: 2)).offset(x: 8, y: 8)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(more > 0 ? (item.going ? String(localized: "\(names) +\(more) are going") : String(localized: "\(names) +\(more) are interested"))
                                      : (item.going ? String(localized: "\(names) is going") : String(localized: "\(names) is interested")))
                            .font(.noct(13, .bold)).foregroundColor(TonightStyle.lilac).lineLimit(1)
                        Text(item.f.event.title).font(.noct(16, .heavy)).foregroundColor(NoctTheme.text).lineLimit(1)
                        Text("\(item.f.spot.name) · \(item.f.event.timeText)").font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
            }.buttonStyle(.plain)
            Button(action: { toggleGoing(item.f) }) {
                Text("Join").font(.noct(13, .bold)).foregroundColor(.white)
                    .padding(.horizontal, 14).frame(height: 34).background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain)
        }
        .padding(12)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(TonightStyle.lilac.opacity(0.45), lineWidth: 1))
    }
    
    // MARK: Başlık ve filtreler
    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Group {
                switch day {
                case .tomorrow: Text("What's on tomorrow?")
                case .weekend: Text("What's on this weekend?")
                case .tonight: Text("What's on today?")
                }
            }
            .font(.noct(34, .black)).foregroundColor(NoctTheme.text)
            .fixedSize(horizontal: false, vertical: true)
            daySwitcher.padding(.top, 10)
        }
        .padding(.horizontal).padding(.top, 16)
    }

    // Bu gece | Yarın | Hafta sonu
    private var daySwitcher: some View {
        HStack(spacing: 4) {
            ForEach(TonightDay.allCases) { d in
                Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { day = d; heroPage = nil } }) {
                    Text(d.label).font(.noct(14, .bold))
                        .foregroundColor(day == d ? .white : NoctTheme.secondaryText)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background {
                            if day == d { Capsule().fill(TonightStyle.grad).matchedGeometryEffect(id: "daypill", in: dayNS) }
                        }
                        .contentShape(Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(NoctTheme.surface, in: Capsule())
    }

    private var dayTitleWord: LocalizedStringKey {
        switch day { case .tonight: return "TODAY"; case .tomorrow: return "TOMORROW"; case .weekend: return "THIS WEEKEND" }
    }

    // MARK: ① Arkadaşların (seçili gün)
    private struct FriendEvent: Identifiable {
        let f: FollowedEvent
        let users: [User]
        let going: Bool
        var id: String { f.id }
    }
    private var friendEvents: [FriendEvent] {
        guard !manager.isGuest else { return [] }
        return inRange.compactMap { f in
            let g = manager.friendsGoing(f.spot, f.event)
            if !g.isEmpty { return FriendEvent(f: f, users: g, going: true) }
            let i = manager.friendsInterested(f.spot, f.event)
            if !i.isEmpty { return FriendEvent(f: f, users: i, going: false) }
            return nil
        }
        .sorted { ($0.going ? 1 : 0, $0.users.count) > ($1.going ? 1 : 0, $1.users.count) }
    }
    private var rangePlans: [NoctPlan] {
        guard !manager.isGuest else { return [] }
        let w = window
        let lower = day == .tonight ? Date().addingTimeInterval(-3600) : w.start
        return manager.visiblePlans.filter { $0.date >= lower && $0.date < w.end && $0.eventId == nil }
    }

    @ViewBuilder private var friendsBlock: some View {
        let fe = friendEvents
        let plans = rangePlans
        let out = day == .tonight && !manager.isGuest ? manager.friendsOut : []
        if !fe.isEmpty || !plans.isEmpty || !out.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text("YOUR FRIENDS").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    Text("·").foregroundColor(NoctTheme.secondaryText)
                    Text(dayTitleWord).font(.noct(12, .bold)).kerning(1.6).foregroundColor(TonightStyle.lilac)
                }.padding(.horizontal)
                if !out.isEmpty {
                    // Sadece şu an bir mekânda olanlar: dokununca mekân açılır
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(out) { f in friendBubble(f.user, subtitle: f.spot?.name ?? "", spot: f.spot) }
                        }.padding(.horizontal).padding(.vertical, 4)
                    }
                }
                if !fe.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) { ForEach(fe.prefix(8)) { friendEventCard($0) } }.padding(.horizontal)
                    }
                }
                if !plans.isEmpty {
                    VStack(spacing: 10) { ForEach(plans) { planRow($0) } }.padding(.horizontal)
                }
            }
        }
    }

    private func friendEventCard(_ it: FriendEvent) -> some View {
        let names = it.users.prefix(2).map { $0.username }.joined(separator: ", ")
        let more = it.users.count - min(2, it.users.count)
        let label: String = more > 0
            ? (it.going ? String(localized: "\(names) +\(more) are going") : String(localized: "\(names) +\(more) are interested"))
            : (it.going ? String(localized: "\(names) is going") : String(localized: "\(names) is interested"))
        return VStack(alignment: .leading, spacing: 0) {
            Button(action: { eventDetail = it.f }) {
                ZStack(alignment: .bottomLeading) {
                    EventPosterFill(venueId: it.f.spot.id, event: it.f.event, fallbackLogo: it.f.spot.img)
                        .frame(width: 190, height: 150).clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .center, endPoint: .bottom)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(it.f.event.title).font(.noct(15, .heavy)).foregroundColor(.white).lineLimit(1)
                        Text("\(it.f.spot.name) · \(timeChip(it.f.event))").font(.noct(11, .semibold)).foregroundColor(.white.opacity(0.75)).lineLimit(1)
                    }.padding(10)
                }
                .frame(width: 190, height: 150)
            }.buttonStyle(.plain)
            HStack(spacing: 8) {
                avatarStack(it.users, ring: NoctTheme.surface)
                Text(label).font(.noct(11, .bold)).foregroundColor(TonightStyle.lilac).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).padding(.top, 9)
            EventGoingButton(manager: manager, item: it.f, compact: true) { toggleGoing(it.f) }
                .padding(10)
        }
        .frame(width: 190)
        .background(NoctTheme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(TonightStyle.lilac.opacity(it.going ? 0.5 : 0.2), lineWidth: 1))
    }

    // MARK: ③ Takip ettiklerin (mekân + sanatçı; etkinlik + duyuru)
    private struct FollowRow: Identifiable {
        let f: FollowedEvent
        let fromArtist: Bool
        var id: String { f.id }
    }
    private var followRows: [FollowRow] {
        guard !manager.isGuest else { return [] }
        let limit = Date().addingTimeInterval(8 * 86400)
        var seen = Set<String>(); var rows: [FollowRow] = []
        for f in manager.followedCreatorEvents where f.event.startTime < limit && !f.event.cancelled {
            if seen.insert(f.id).inserted { rows.append(FollowRow(f: f, fromArtist: true)) }
        }
        for f in manager.followedEvents where f.event.startTime < limit && !f.event.cancelled && f.event.endTime > Date() {
            if seen.insert(f.id).inserted { rows.append(FollowRow(f: f, fromArtist: false)) }
        }
        return rows.sorted { $0.f.event.startTime < $1.f.event.startTime }
    }

    @ViewBuilder private var followingBlock: some View {
        let rows = followRows
        let fresh = manager.updates.filter { !manager.isUpdateSeen($0) }
        if !rows.isEmpty || !manager.updates.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("FOLLOWING").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    if !fresh.isEmpty {
                        Text("\(fresh.count) new").font(.caption2).bold().foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(TonightStyle.grad, in: Capsule())
                    }
                    Spacer()
                    if !manager.updates.isEmpty {
                        Button(action: { showUpdatesT = true }) {
                            Label("Updates", systemImage: "megaphone.fill").labelStyle(.titleAndIcon)
                        }.font(.caption).bold().foregroundColor(NoctTheme.accent)
                    }
                }.padding(.horizontal)
                // Yeni duyurular önce
                ForEach(fresh.prefix(2)) { a in
                    UpdateCard(manager: manager, a: a, onOpenEvent: { eventDetail = $0 }, onOpenSource: {
                        if a.sourceType == "venue" { followSpot = manager.activeHotspots.first { $0.id == a.sourceId } } else { followArtist = a.sourceId }
                    }).padding(.horizontal)
                }
                if !rows.isEmpty {
                    VStack(spacing: 0) {
                        ForEach(Array(rows.prefix(6).enumerated()), id: \.element.id) { i, r in
                            followRow(r)
                            if i < min(rows.count, 6) - 1 { Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 70) }
                        }
                    }
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .padding(.horizontal)
                }
            }
        } else if !manager.isGuest {
            // Henüz kimseyi takip etmiyorsa: neden takip etmeli?
            HStack(spacing: 12) {
                Image(systemName: "bell.badge.fill").font(.title3).foregroundColor(.white)
                    .frame(width: 44, height: 44).background(TonightStyle.grad, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("Follow venues and artists").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                    Text("Their nights and news will show up here.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .padding(.horizontal)
        }
    }

    private func followRow(_ r: FollowRow) -> some View {
        let artist = r.fromArtist ? manager.creator(r.f.event.creatorId ?? "") : nil
        let source = r.fromArtist ? (artist?.name ?? r.f.event.creatorName ?? r.f.spot.name) : r.f.spot.name
        let sourceImg = r.fromArtist ? (artist?.img ?? "") : r.f.spot.img
        return CreatorEventRow(manager: manager, item: r.f,
                               source: (sourceImg, source, r.fromArtist ? "person.fill" : "building.2.fill"),
                               onOpen: { eventDetail = r.f }, onGoing: { toggleGoing(r.f) })
    }
    
    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(TonightFilter.allCases) { f in
                    Button(action: { withAnimation(.easeInOut(duration: 0.2)) { filter = f } }) {
                        Text(f.label).font(.noct(13, .semibold))
                            .padding(.horizontal, 14).padding(.vertical, 8)
                            .background(filter == f ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: Capsule())
                            .foregroundColor(.white)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal)
        }
    }
    
    @ViewBuilder
    private func section<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                .padding(.horizontal)
            content()
        }
    }
    
    // MARK: Büyük afiş kaydırması
    /// Takip ettiği mekân + sanatçı sayısı azsa yönlendirme önce gelir
    private var followsFew: Bool {
        (manager.currentUser?.followedVenues ?? []).count + (manager.currentUser?.followingCreators ?? []).count < 5
    }

    // MARK: Keşfet
    @ViewBuilder private var discoverArtists: some View {
        let artists = Array(manager.suggestedCreators.prefix(10))
        if !artists.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("ARTISTS TO FOLLOW").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    Spacer()
                    Button("See all") { showArtists = true }.font(.caption).bold().foregroundColor(NoctTheme.accent)
                }.padding(.horizontal)
                CreatorBubbles(manager: manager, creators: artists)
            }
        }
    }
    @ViewBuilder private var discoverPlaces: some View {
        let followed = Set(manager.currentUser?.followedVenues ?? [])
        // Öne çıkan (ücretli) önce, sonra bu haftanın canlıları
        let vp: [NoctPick] = venuePicks.filter { ($0.event == nil || $0.spot.isFeaturedVenue) && !followed.contains($0.spot.id) }
            .enumerated().sorted { a, b in
                let fa = a.element.spot.isFeaturedVenue || a.element.spot.hasFeaturedEvent ? 0 : 1, fb = b.element.spot.isFeaturedVenue || b.element.spot.hasFeaturedEvent ? 0 : 1
                if fa != fb { return fa < fb }
                if a.element.spot.heat != b.element.spot.heat { return a.element.spot.heat > b.element.spot.heat }
                return a.offset < b.offset
            }.map { $0.element }
        if !vp.isEmpty {
            section("PLACES TO DISCOVER") {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) { ForEach(vp) { venueTile($0) } }.padding(.horizontal).padding(.vertical, 6)
                }.scrollClipDisabled()
            }
        }
    }

    private func heroCarousel(_ list: [FollowedEvent]) -> some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    ForEach(list) { f in
                        heroCard(f).containerRelativeFrame(.horizontal) { w, _ in w - 40 }
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
            .scrollPosition(id: $heroPage)
            .scrollClipDisabled()   // öne çıkan kartın ışığı kesilmesin
            if list.count > 8 {
                let idx = (list.firstIndex { $0.id == (heroPage ?? list.first?.id) } ?? 0) + 1
                Text("\(idx) / \(list.count)").font(.noct(12, .bold)).monospacedDigit().foregroundColor(NoctTheme.secondaryText)
            } else if list.count > 1 {
                HStack(spacing: 6) {
                    ForEach(list) { f in
                        Capsule().fill((heroPage ?? list.first?.id) == f.id ? Color.white : Color.white.opacity(0.25))
                            .frame(width: (heroPage ?? list.first?.id) == f.id ? 18 : 6, height: 6)
                    }
                }
                .animation(.easeInOut(duration: 0.2), value: heroPage)
            }
        }
    }
    
    private func timeChip(_ e: NoctEvent) -> String {
        if e.isLiveNow { return String(localized: "HAPPENING NOW") }
        if let soon = e.startsSoonText { return soon }
        let cal = Calendar.current
        let t = e.startTime.formatted(date: .omitted, time: .shortened)
        if cal.isDateInToday(e.startTime) { return String(localized: "TODAY \(t)") }
        if cal.isDateInTomorrow(e.startTime) { return String(localized: "TOMORROW \(t)") }
        return "\(e.startTime.formatted(.dateTime.weekday(.wide)).uppercased()) \(t)"
    }
    
    private func heroCard(_ f: FollowedEvent) -> some View {
        ZStack(alignment: .bottomLeading) {
            Button(action: { eventDetail = f }) {
                EventPosterFill(venueId: f.spot.id, event: f.event, fallbackLogo: f.spot.img)
            }.buttonStyle(.plain)
            LinearGradient(stops: [.init(color: .clear, location: 0.35), .init(color: .black.opacity(0.55), location: 0.6), .init(color: .black.opacity(0.95), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            // Üst etiketler
            VStack {
                HStack(spacing: 6) {
                    Text(timeChip(f.event)).font(.noct(10, .heavy)).foregroundColor(.white)
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(f.event.isLiveNow ? AnyShapeStyle(TonightStyle.hot) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
                    Spacer()
                }
                Spacer()
            }
            .padding(14).allowsHitTesting(false)
            // Alt bilgiler
            VStack(alignment: .leading, spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    if let g = f.event.genres, !g.isEmpty {
                        HStack(spacing: 6) {
                            ForEach(g.prefix(3), id: \.self) { t in
                                Text(noctLoc(t)).font(.noct(11, .bold)).foregroundColor(.white)
                                    .padding(.horizontal, 8).padding(.vertical, 4).background(.ultraThinMaterial, in: Capsule())
                            }
                        }
                    }
                    Text(f.event.title).font(.noct(30, .black)).foregroundColor(.white).lineLimit(2).minimumScaleFactor(0.7)
                    // Sanatçılar: profil fotoğrafı + sahne adı, yan yana (Noct'ta olmayanlar düz yazı)
                    let artists = manager.eventArtistIds(f.spot, f.event).compactMap { manager.creator($0) }
                    if !artists.isEmpty {
                        HStack(spacing: 12) {
                            ForEach(artists.prefix(3)) { a in
                                HStack(spacing: 6) {
                                    ProfileCircle(imgBase64: a.img ?? "", size: 22, fallbackIcon: "person.fill")
                                        .overlay(Circle().stroke(Color.white.opacity(0.5), lineWidth: 1))
                                    Text(verbatim: a.name).font(.noct(14, .bold)).foregroundColor(TonightStyle.lilac).lineLimit(1)
                                }
                            }
                            if artists.count > 3 {
                                Text(verbatim: "+\(artists.count - 3)").font(.noct(13, .heavy)).foregroundColor(.white.opacity(0.8))
                            }
                        }
                        .accessibilityElement(children: .combine)
                    } else if let l = f.event.lineup, !l.isEmpty {
                        Text(l).font(.noct(14, .bold)).foregroundColor(TonightStyle.lilac).lineLimit(1)
                    }
                    Text(subtitle(f)).font(.noct(14, .semibold)).foregroundColor(.white.opacity(0.85)).lineLimit(1)
                }
                EventGoingLine(manager: manager, item: f, ring: .black, big: true)
                HStack(spacing: 10) {
                    EventGoingButton(manager: manager, item: f) { toggleGoing(f) }
                    Button(action: { planSpot = f.spot }) {
                        Label("Make a plan", systemImage: "person.2.fill")
                            .font(.noct(15, .bold)).frame(maxWidth: .infinity).frame(height: 46)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .foregroundColor(.white)
                    }.buttonStyle(.plain)
                }
            }
            .padding(16)
        }
        .frame(height: 500)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .noctFeatured(RoundedRectangle(cornerRadius: 28, style: .continuous), active: f.spot.isFeatured(f.event), lineWidth: 3, sparkles: 40)
        .shadow(color: Color(red: 0.6, green: 0.3, blue: 1).opacity(f.spot.isFeatured(f.event) ? 0.4 : 0.25), radius: 20, y: 10)
    }
    
    private func subtitle(_ f: FollowedEvent) -> String {
        var parts = [f.spot.name]
        if let entry = f.event.entryLabel { parts.append(entry) }
        if let l = manager.userLocation {
            let km = l.distance(from: CLLocation(latitude: f.spot.lat, longitude: f.spot.lon)) / 1000
            parts.append(km < 1 ? "\(Int(km * 1000)) m" : String(format: "%.1f km", km))
        }
        return parts.joined(separator: " · ")
    }
    
    private func avatarStack(_ users: [User], ring: Color) -> some View {
        HStack(spacing: -8) {
            ForEach(users.prefix(3)) { u in
                ProfileCircle(imgBase64: u.profileImgBase64, size: 26, fallbackIcon: "person.fill")
                    .overlay(Circle().stroke(ring, lineWidth: 2))
            }
        }
    }
    
    // MARK: Küçük afiş kartı
    private func posterTile(_ f: FollowedEvent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                Button(action: { eventDetail = f }) {
                    EventPosterFill(venueId: f.spot.id, event: f.event, fallbackLogo: f.spot.img)
                        .frame(width: 168, height: 220)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }.buttonStyle(.plain)
                Text(timeChip(f.event)).font(.noct(9, .heavy)).foregroundColor(.white)
                    .padding(.horizontal, 7).padding(.vertical, 4)
                    .background(f.event.isLiveNow ? AnyShapeStyle(TonightStyle.hot) : AnyShapeStyle(.ultraThinMaterial), in: Capsule())
                    .padding(8)
            }
            .frame(width: 168, height: 220)
            .padding(.bottom, 2)
            Text(f.event.title).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
            Label(f.spot.name, systemImage: "mappin").font(.noct(12, .regular)).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
            // Sabit yükseklik: yan yana kartlarda düğmeler aynı hizada kalsın
            Text(f.event.lineup ?? "").font(.noct(12, .regular)).foregroundColor(TonightStyle.lilac).lineLimit(1)
                .frame(height: 16, alignment: .leading)
            EventGoingLine(manager: manager, item: f)
                .frame(height: 20, alignment: .leading)
            EventGoingButton(manager: manager, item: f, compact: true) { toggleGoing(f) }
                .padding(.top, 2)
        }
        .frame(width: 168)
    }
    
    // MARK: Ajanda (gün gün)
    private func dayTitle(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return String(localized: "Today") }
        if cal.isDateInTomorrow(d) { return String(localized: "Tomorrow") }
        return d.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
    
    private func agendaSection(_ list: [FollowedEvent]) -> some View {
        let cal = Calendar.current
        let groups = Dictionary(grouping: list) { cal.startOfDay(for: $0.event.startTime) }
        let days = groups.keys.sorted()
        return section(mode == .weekend ? "THIS WEEK" : "COMING UP") {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(days, id: \.self) { d in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(dayTitle(d)).font(.noct(18, .heavy)).foregroundColor(NoctTheme.text)
                        ForEach((groups[d] ?? []).sorted { $0.event.startTime < $1.event.startTime }) { agendaRow($0) }
                    }
                }
            }.padding(.horizontal)
        }
    }
    
    private func agendaRow(_ f: FollowedEvent) -> some View {
        CreatorEventRow(manager: manager, item: f, onOpen: { eventDetail = f }, onGoing: { toggleGoing(f) })
    }
    
    // MARK: Mekân kartı
    private func venueTile(_ p: NoctPick) -> some View {
        let latest = manager.moments.filter { $0.venueId == p.spot.id }.max { $0.timestamp < $1.timestamp }
        return Button(action: { selectedSpot = p.spot }) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack(alignment: .bottomLeading) {
                    Group {
                        if let m = latest, let ui = NoctImageCache.shared.thumbnail(for: m.previewBase64, side: 160) {
                            Image(uiImage: ui).resizable().scaledToFill()
                        } else if let ui = NoctImageCache.shared.thumbnail(for: p.spot.img, side: 160) {
                            Image(uiImage: ui).resizable().scaledToFill()
                        } else {
                            TonightStyle.grad
                        }
                    }
                    .frame(width: 150, height: 112).clipped()
                    if !(p.spot.isFeaturedVenue || p.spot.hasFeaturedEvent), let h = NoctHeat.label(p.spot.heat) {
                        Text(h).font(.noct(9, .heavy)).foregroundColor(.white)
                            .padding(.horizontal, 7).padding(.vertical, 4).background(NoctHeat.warm, in: Capsule()).padding(7)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(!(p.spot.isFeaturedVenue || p.spot.hasFeaturedEvent) && p.spot.heat > 0 ? AnyShapeStyle(NoctHeat.warm) : AnyShapeStyle(Color.clear), lineWidth: 2))
                .noctFeatured(RoundedRectangle(cornerRadius: 16, style: .continuous), active: p.spot.isFeaturedVenue || p.spot.hasFeaturedEvent, lineWidth: 2, sparkles: 14)
                .shadow(color: p.spot.heat > 0 ? NoctHeat.warmColor.opacity(0.45) : .clear, radius: p.spot.heat >= 2 ? 12 : 7)
                Text(p.spot.name).font(.noct(14, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                if let r = p.reasons.first {
                    Text(r).font(.noct(11, .regular)).foregroundColor(TonightStyle.lilac).lineLimit(1)
                } else {
                    Text(p.spot.displayType).font(.noct(11, .regular)).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                }
            }.frame(width: 150)
        }.buttonStyle(.plain)
    }
    
    // MARK: Arkadaşlar ve planlar
    @ViewBuilder private var friendsSection: some View {
        if !manager.isGuest {
            let out = manager.friendsOut
            if !out.isEmpty {
                section("FRIENDS OUT") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(alignment: .top, spacing: 14) {
                            ForEach(out) { f in friendBubble(f.user, subtitle: f.spot?.name ?? "", spot: f.spot) }
                        }.padding(.horizontal).padding(.vertical, 4)
                    }
                }
            }
        }
    }
    
    @ViewBuilder private var plansSection: some View {
        if !manager.isGuest {
            let plans = manager.visiblePlans.filter { $0.date < manager.endOfTonight }
            if !plans.isEmpty {
                section("PLANS TONIGHT") {
                    VStack(spacing: 10) { ForEach(plans) { planRow($0) } }.padding(.horizontal)
                }
            }
        }
    }
    
    private func friendBubble(_ u: User, subtitle: String, spot: NoctSpot?) -> some View {
        Button(action: { if let s = spot { selectedSpot = s } }) {
            VStack(spacing: 5) {
                ProfileCircle(imgBase64: u.profileImgBase64, size: 58, fallbackIcon: "person.fill")
                    .padding(2).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2))
                Text(u.username).font(.noct(12, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                Text(subtitle).font(.noct(10, .regular)).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
            }.frame(width: 78)
        }.buttonStyle(.plain)
    }
    
    private func planRow(_ p: NoctPlan) -> some View {
        Button(action: { selectedPlan = p }) {
            HStack(spacing: 12) {
                Image(systemName: "calendar.badge.clock").font(.title3).foregroundColor(NoctTheme.accent).frame(width: 36)
                VStack(alignment: .leading, spacing: 3) {
                    Text(p.venueName).font(.subheadline).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                    Text("\(p.whenText) · \(p.username)").font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 0)
                Text("\(p.attendees.count)").font(.caption).bold().foregroundColor(NoctTheme.text)
                Image(systemName: "person.2.fill").font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
            .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.buttonStyle(.plain)
    }
    
    // MARK: Davet, boş ekran, bildirim
    private var emptyNudge: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(manager.isGuest ? LocalizedStringKey("Sign in to see what's on today") : LocalizedStringKey("No events here yet"))
                .font(.noct(18, .bold)).foregroundColor(NoctTheme.text)
            Text(manager.isGuest ? LocalizedStringKey("Get picks based on your taste and see where your friends are.")
                                 : LocalizedStringKey("Follow a few venues and artists and pick what you're into. We'll show you the best events."))
                .font(.subheadline).foregroundColor(NoctTheme.secondaryText)
            if manager.isGuest {
                Button(action: { showAuthFlow = true }) {
                    Text("Sign in").font(.noct(14, .bold)).foregroundColor(.white)
                        .padding(.horizontal, 18).frame(height: 38).background(TonightStyle.grad, in: Capsule())
                }.buttonStyle(.plain)
            } else if filter != .all {
                Button(action: { filter = .all }) {
                    Text("Show everything").font(.noct(14, .bold)).foregroundColor(.white)
                        .padding(.horizontal, 18).frame(height: 38).background(TonightStyle.grad, in: Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal)
    }
    
    private var notificationCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "bell.badge.fill").font(.title2).foregroundColor(NoctTheme.accent)
            VStack(alignment: .leading, spacing: 3) {
                Text("Never miss a good night").font(.subheadline).bold().foregroundColor(NoctTheme.text)
                Text("Weekend heads-ups, plan reminders and events from venues you follow.").font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
            Spacer(minLength: 0)
            Button(action: {
                Task {
                    _ = await NoctReminders.shared.requestPermission()
                    notifStatus = await NoctReminders.shared.status()
                    if let me = manager.currentUser?.id {
                        await NoctReminders.shared.syncReminders(plans: manager.visiblePlans, myId: me, events: manager.myGoingEvents + manager.followedEvents)
                    }
                }
            }) {
                Text("Turn on").font(.caption).bold().padding(.horizontal, 12).padding(.vertical, 8)
                    .background(NoctTheme.accent).foregroundColor(.white).cornerRadius(10)
            }.buttonStyle(.plain)
        }
        .padding().background(NoctTheme.surface).cornerRadius(14)
    }
}

/// Arkadaşlarının gittiği / ilgilendiği etkinlik
struct FriendPull: Identifiable {
    let f: FollowedEvent
    let users: [User]
    let going: Bool
    var id: String { f.id }
}

// MARK: - ORTAK RENKLER
enum TonightStyle {
    static let grad = LinearGradient(colors: [Color(red: 0.48, green: 0.36, blue: 1), Color(red: 0.75, green: 0.30, blue: 0.99), Color(red: 1, green: 0.37, blue: 0.64)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing)
    static let hot = Color(red: 1, green: 0.27, blue: 0.42)
    static let lilac = Color(red: 0.79, green: 0.71, blue: 1)
}

// MARK: - AFİŞ (kartı tamamen doldurur)
/// Afiş varsa tam doldurur; yoksa mekân logosundan bulanık bir arka plan + Noct renkleri
struct EventPosterFill: View {
    let venueId: String
    let event: NoctEvent
    var fallbackLogo: String = ""
    var showSeals: Bool = true          // detay sayfasında damgalar ayrı bölümde (sağ üstte ✕ var)
    @ObservedObject private var store = PosterStore.shared
    
    private var base64: String? { event.posterBase64 ?? store.images[event.id.uuidString] }
    
    var body: some View {
        GeometryReader { geo in
            ZStack {
                if let b = base64, let ui = NoctImageCache.shared.thumbnail(for: b, side: max(geo.size.width, geo.size.height)) {
                    Image(uiImage: ui).resizable().scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height).clipped()
                } else {
                    TonightStyle.grad
                    if let ui = NoctImageCache.shared.thumbnail(for: fallbackLogo, side: 200), !fallbackLogo.isEmpty {
                        Image(uiImage: ui).resizable().scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height).clipped()
                            .blur(radius: 30).opacity(0.55)
                    }
                    Image(systemName: "music.note").font(.system(size: min(geo.size.width, geo.size.height) * 0.28, weight: .bold))
                        .foregroundColor(.white.opacity(0.25))
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            // Marka damgaları (onaylı + tarihi geçerli) ve seri etiketi: temel bilgileri örtmesin diye üst köşelerde
            .overlay(alignment: .topTrailing) {
                if showSeals && geo.size.width >= 70 {
                    BrandSealStack(keys: BrandStore.shared.eventKeys(venueId: venueId, event: event), country: BrandStore.shared.venueCountry(venueId),
                                   hideBrandIds: event.hideSeriesBrands ?? [], size: geo.size.width < 150 ? .small : .medium)
                        .padding(2)
                }
            }
            .overlay(alignment: .topLeading) {
                if geo.size.width >= 150, let t = event.seriesTitle, !t.isEmpty { NoctSeriesTag(title: t).padding(8) }
            }
        }
        .task(id: event.id) {
            if event.posterBase64 == nil && event.hasPoster == true {
                await store.load(venueId: venueId, eventId: event.id.uuidString)
            }
        }
    }
}

// MARK: - ZEVK SEÇİMİ (öneriler zayıfken)
struct TasteCard: View {
    @ObservedObject var manager: NoctManager
    @State private var picked: Set<String> = []
    @AppStorage("noct.tasteDone") private var tasteDone = false
    private let options = ["Techno", "House", "Deep House", "Hip-Hop", "R&B", "Pop", "Turkish Pop", "Jazz", "Live Music", "Cocktails", "Rooftops", "Wine"]
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Tell us your taste").font(.noct(17, .bold)).foregroundColor(NoctTheme.text)
                Spacer()
                Button(action: { withAnimation { tasteDone = true } }) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(NoctTheme.secondaryText)
                        .frame(width: 28, height: 28).background(Color.white.opacity(0.08), in: Circle())
                }.buttonStyle(.plain)
            }
            Text("Pick a few and we'll bring you events that fit.").font(.caption).foregroundColor(NoctTheme.secondaryText)
            NoctTagPicker(category: "interest", groups: [("", options)],
                          selected: Binding(get: { Array(picked) }, set: { picked = Set($0) }), max: 10)
            if !picked.isEmpty {
                Button(action: {
                    let merged = Array(Set((manager.currentUser?.interests ?? []) + picked)).sorted()
                    manager.updateProfileDetails(bio: manager.currentUser?.bio ?? "", interests: merged)
                    HapticManager.shared.simpleSuccess()
                    withAnimation { tasteDone = true }
                }) {
                    Text("Save").font(.noct(14, .bold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).frame(height: 40).background(NoctTheme.accent, in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain)
            }
        }
        .padding(16).background(NoctTheme.surface).clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onAppear { picked = Set(manager.currentUser?.interests ?? []) }
    }
}

// MARK: - ETKİNLİK SAYFASINDA GİDİYORUM / İLGİLENİYORUM
struct EventRSVPBar: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    let event: NoctEvent
    
    var body: some View {
        let st = manager.rsvp(spot, event)
        let fg = manager.friendsGoing(spot, event)
        let going = manager.rsvpCount(spot, event, .going)
        let interested = manager.rsvpCount(spot, event, .interested)
        VStack(alignment: .leading, spacing: 10) {
            if manager.needsReservation(spot, event) {
                // Rezervasyon zorunlu: önce rezervasyon, onaylanınca "gidiyor"
                ReservationGateButton(manager: manager, spot: spot, event: event)
            } else {
            HStack(spacing: 10) {
                Button(action: { manager.setRSVP(st == .going ? nil : .going, spot: spot, event: event) }) {
                    Label(st == .going ? LocalizedStringKey("You're going") : LocalizedStringKey("I'm going"), systemImage: st == .going ? "checkmark" : "flame.fill")
                        .font(.noct(15, .bold)).frame(maxWidth: .infinity).frame(height: 46)
                        .background(st == .going ? AnyShapeStyle(LinearGradient(colors: [Color(red: 0.48, green: 0.36, blue: 1), Color(red: 1, green: 0.37, blue: 0.64)], startPoint: .leading, endPoint: .trailing)) : AnyShapeStyle(NoctTheme.accent), in: RoundedRectangle(cornerRadius: 14))
                        .foregroundColor(.white)
                }.buttonStyle(.plain)
                Button(action: { manager.setRSVP(st == .interested ? nil : .interested, spot: spot, event: event) }) {
                    Label(st == .interested ? LocalizedStringKey("You're interested") : LocalizedStringKey("Maybe"), systemImage: st == .interested ? "star.fill" : "star")
                        .font(.noct(15, .bold)).frame(maxWidth: .infinity).frame(height: 46)
                        .background(Color.white.opacity(st == .interested ? 0.18 : 0.08), in: RoundedRectangle(cornerRadius: 14))
                        .foregroundColor(.white)
                }.buttonStyle(.plain)
            }
            }
            if going > 0 || interested > 0 || !fg.isEmpty {
                HStack(spacing: 8) {
                    HStack(spacing: -8) {
                        ForEach(fg.prefix(3)) { u in
                            ProfileCircle(imgBase64: u.profileImgBase64, size: 24, fallbackIcon: "person.fill")
                                .overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                        }
                    }
                    Text(fg.isEmpty ? String(localized: "\(going) going · \(interested) interested")
                                    : String(localized: "\(going) going · \(fg.count) friends"))
                        .font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
            }
        }
    }
}

// MARK: - "GİDİYORUM" SONRASI: KİMLERLE?
/// Kararı plana çevirir: arkadaşın zaten plan kurduysa ona katıl, yoksa arkadaşlarını seçip plan kur
struct GoingWithSheet: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    let event: NoctEvent
    @Environment(\.dismiss) private var dismiss
    @State private var picked: Set<String> = []
    @State private var done = false
    @State private var joinRequest: NoctPlan?
    
    private var existingPlans: [NoctPlan] {
        manager.visiblePlans.filter { $0.eventId == event.id.uuidString && $0.date > Date().addingTimeInterval(-6 * 3600) }
    }
    private var sortedFriends: [User] {
        manager.friends.sorted { a, b in
            let ka = score(a), kb = score(b)
            return ka != kb ? ka > kb : a.username < b.username
        }
    }
    private func score(_ u: User) -> Int {
        let k = manager.userRSVPKey(spot, event)
        if (u.going ?? []).contains(k) { return 3 }
        if (u.interested ?? []).contains(k) { return 2 }
        return u.activeTonightOption == .out ? 1 : 0
    }
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    // Başlık
                    HStack(spacing: 14) {
                        EventPosterFill(venueId: spot.id, event: event, fallbackLogo: spot.img)
                            .frame(width: 64, height: 84).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Label("You're going", systemImage: "checkmark.circle.fill").font(.noct(13, .bold)).foregroundColor(TonightStyle.lilac)
                            Text(event.title).font(.noct(20, .heavy)).foregroundColor(NoctTheme.text).lineLimit(2)
                            Text("\(spot.name) · \(event.timeText)").font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                        }
                    }
                    
                    if done {
                        VStack(spacing: 10) {
                            Image(systemName: "party.popper.fill").font(.system(size: 44)).foregroundStyle(TonightStyle.grad)
                            Text("Plan's on!").font(.title2).bold().foregroundColor(NoctTheme.text)
                            Text("Your friends will see it in NoctNoct. Chat in the plan to sort out the details.")
                                .font(.subheadline).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity).padding(.vertical, 20)
                    } else {
                        // Arkadaşın zaten plan kurmuş
                        ForEach(existingPlans) { p in
                            let joined = p.attendees.contains(manager.currentUser?.id ?? "")
                            HStack(spacing: 12) {
                                ProfileCircle(imgBase64: p.userImg, size: 40, fallbackIcon: "person.fill")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(p.username) already made a plan").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                                    Text("\(p.attendees.count) in · \(p.whenText)").font(.caption).foregroundColor(NoctTheme.secondaryText)
                                }
                                Spacer()
                                Button(action: { joinRequest = p }) {
                                    Text(joined ? LocalizedStringKey("Joined") : LocalizedStringKey("Join"))
                                        .font(.noct(13, .bold)).foregroundColor(.white)
                                        .padding(.horizontal, 16).frame(height: 34).background(TonightStyle.grad, in: Capsule())
                                }.buttonStyle(.plain).disabled(joined)
                            }
                            .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }
                        
                        if !manager.friends.isEmpty {
                            Text("WHO'S COMING WITH YOU?").font(.noct(12, .bold)).kerning(1.5).foregroundColor(NoctTheme.secondaryText)
                            VStack(spacing: 8) {
                                ForEach(sortedFriends) { u in friendRow(u) }
                            }
                            Button(action: create) {
                                Text(picked.isEmpty ? LocalizedStringKey("Make a plan") : LocalizedStringKey("Make a plan with \(picked.count)"))
                                    .font(.noct(16, .bold)).frame(maxWidth: .infinity).frame(height: 50)
                                    .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    .foregroundColor(.white)
                            }.buttonStyle(.plain)
                        }
                        
                        ShareLink(item: URL(string: "https://tunahanerd7.github.io/noct/")!,
                                  message: Text("\(event.title) at \(spot.name), \(event.timeText). Coming? 🌙")) {
                            Label("Share outside Noct", systemImage: "square.and.arrow.up")
                                .font(.noct(15, .semibold)).frame(maxWidth: .infinity).frame(height: 46)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .foregroundColor(.white)
                        }
                    }
                }
                .padding(20)
            }
            .background(NoctTheme.bg.ignoresSafeArea())
            .planJoinGuard(manager, request: $joinRequest) { withAnimation { done = true } }
        }
    }
    
    private func friendRow(_ u: User) -> some View {
        let k = manager.userRSVPKey(spot, event)
        let on = picked.contains(u.id)
        return Button(action: { if on { picked.remove(u.id) } else { picked.insert(u.id) } }) {
            HStack(spacing: 12) {
                ProfileCircle(imgBase64: u.profileImgBase64, size: 42, fallbackIcon: "person.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text(u.username).font(.noct(15, .semibold)).foregroundColor(NoctTheme.text)
                    if (u.going ?? []).contains(k) {
                        Text("Going too 🔥").font(.caption).foregroundColor(TonightStyle.lilac)
                    } else if (u.interested ?? []).contains(k) {
                        Text("Interested").font(.caption).foregroundColor(TonightStyle.lilac)
                    } else if let t = u.activeTonightOption {
                        Text(t.short).font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                }
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText))
            }
            .padding(10).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }.buttonStyle(.plain)
    }
    
    private func create() {
        manager.createPlan(venueId: spot.id, venueName: spot.name, date: event.startTime,
                           eventId: event.id.uuidString, eventTitle: event.title, invited: Array(picked))
        HapticManager.shared.simpleSuccess()
        withAnimation { done = true }
    }
}

// MARK: - ETKİNLİK: MÜZİK TÜRÜ VE ACİLİYET
/// Müzik türleri gruplar halinde (etkinlik oluştururken ve sanatçı profilinde)
let noctGenreGroups: [(String, [String])] = [
    ("Electronic", ["Techno", "Melodic Techno", "Hard Techno", "House", "Deep House", "Afro House", "Tech House", "Progressive House",
                    "Minimal", "Trance", "Drum & Bass", "Disco", "Nu Disco", "Indie Dance", "Electronic"]),
    ("Urban", ["Hip-Hop", "Turkish Rap", "Trap", "R&B", "Afrobeats", "Reggaeton", "Dancehall", "Latin"]),
    ("Pop & Turkish", ["Pop", "Turkish Pop", "Commercial", "90s & 2000s", "80s", "Arabesk", "Fasıl", "Türkü", "Balkan", "Oriental"]),
    ("Live & more", ["Live Music", "Rock", "Turkish Rock", "Indie", "Alternative", "Metal", "Jazz", "Blues", "Funk & Soul", "Acoustic", "Lounge", "Chill", "Ambient"])
]
let noctEventGenres: [String] = noctGenreGroups.flatMap { $0.1 }

extension NoctEvent {
    /// "2 saat 10 dk sonra başlıyor" gibi aciliyet etiketi (3 saatten yakınsa)
    var startsSoonText: String? {
        let mins = Int(startTime.timeIntervalSinceNow / 60)
        guard !cancelled, mins > 0, mins <= 180 else { return nil }
        if mins < 60 { return String(localized: "STARTS IN \(mins) MIN") }
        let h = mins / 60, m = mins % 60
        return m == 0 ? String(localized: "STARTS IN \(h)H") : String(localized: "STARTS IN \(h)H \(m)M")
    }
}

// MARK: - ARKADAŞ DAVET KARTI (NoctNoct'ta; ✕ ile ya da 5 arkadaşa ulaşınca kaybolur)
struct NoctInviteCard: View {
    @ObservedObject var manager: NoctManager
    @AppStorage("noct.inviteDone") private var inviteDone = false
    @State private var showContacts = false
    
    var body: some View {
        if !inviteDone && manager.friends.count < 5 {
            HStack(spacing: 12) {
                Image(systemName: "person.2.fill").font(.title3).foregroundColor(.white)
                    .frame(width: 44, height: 44).background(TonightStyle.grad, in: Circle())
                VStack(alignment: .leading, spacing: 3) {
                    Text("Bring your friends").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                    Text("Find who's already on Noct from your contacts.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
                Spacer(minLength: 0)
                Button(action: { showContacts = true }) {
                    Text("Find").font(.noct(13, .bold)).foregroundColor(.white)
                        .padding(.horizontal, 14).frame(height: 34).background(TonightStyle.grad, in: Capsule())
                }.buttonStyle(.plain)
                Button(action: { withAnimation { inviteDone = true } }) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(NoctTheme.secondaryText)
                        .frame(width: 26, height: 26).background(Color.white.opacity(0.08), in: Circle())
                }.buttonStyle(.plain)
            }
            .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .sheet(isPresented: $showContacts) { NoctSheetWrap { ContactFriendsView(manager: manager) } }
        }
    }
}


// MARK: - İŞLETME: "BU GECE" PANELİ
extension NoctManager {
    /// Bu gece bu mekâna gelmeyi planlayan gruplar ve kişi sayısı (oylamadaki seçenekler dahil)
    func venuePlanStats(_ venueId: String) -> (groups: Int, people: Int) {
        let from = Date().addingTimeInterval(-3 * 3600), to = endOfTonight
        let list = recentPlans.filter { p in
            guard p.date > from && p.date < to else { return false }
            if p.isVoting { return (p.options ?? []).contains { NoctPlan.optionParts($0).venue == venueId } }
            return p.venueId == venueId
        }
        return (list.count, list.reduce(0) { $0 + max(1, $1.attendees.count) })
    }
}

struct VenueTonightPanel: View {
    @ObservedObject var manager: NoctManager
    let bizId: String
    let role: VenueRole
    let onAddEvent: () -> Void
    let onPost: () -> Void
    let onReservations: () -> Void
    @State private var today: VenueStatDay?
    @State private var yesterday: VenueStatDay?
    
    private var spot: NoctSpot? { manager.activeHotspots.first { $0.id == bizId } }
    private var event: NoctEvent? { spot.flatMap { manager.tonightEvent($0) } }
    private var tonightRes: [NoctReservation] {
        let end = manager.endOfTonight
        return manager.venueReservations.filter { $0.venueId == bizId && $0.isActive && $0.isUpcoming && $0.date < end }
    }
    private var postedRecently: Bool {
        manager.moments.contains { $0.venueId == bizId && $0.isVenuePost && Date().timeIntervalSince($0.timestamp) < 6 * 3600 }
    }
    
    var body: some View {
        let inside = manager.insideCount(bizId)
        let plans = manager.venuePlanStats(bizId)
        let going = (spot != nil && event != nil) ? manager.rsvpCount(spot!, event!, .going) : 0
        let interested = (spot != nil && event != nil) ? manager.rsvpCount(spot!, event!, .interested) : 0
        let pending = tonightRes.filter { $0.status == "pending" }.count
        let guests = tonightRes.reduce(0) { $0 + $1.partySize }
        
        VStack(alignment: .leading, spacing: 14) {
            // Başlık
            HStack(spacing: 8) {
                Circle().fill(inside > 0 ? Color.green : TonightStyle.hot).frame(width: 7, height: 7)
                Text("TONIGHT").font(.caption).bold().kerning(2).foregroundColor(.white)
                Text(Date().formatted(.dateTime.weekday(.wide).day().month())).font(.caption).foregroundColor(.white.opacity(0.6))
                Spacer()
                if inside > 0 {
                    Text("\(inside) inside").font(.caption2).bold().foregroundColor(.white)
                        .padding(.horizontal, 8).padding(.vertical, 4).background(Color.green.opacity(0.35), in: Capsule())
                }
            }
            
            // Bu geceki etkinlik
            if let s = spot, let e = event {
                HStack(spacing: 12) {
                    EventPosterFill(venueId: s.id, event: e, fallbackLogo: s.img)
                        .frame(width: 66, height: 88).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(e.title).font(.noct(18, .black)).foregroundColor(.white).lineLimit(2)
                        Text(e.startTime <= Date() ? String(localized: "Happening now") : (e.startsSoonText ?? String(localized: "Starts at \(e.startTime.formatted(date: .omitted, time: .shortened))")))
                            .font(.caption).bold().foregroundColor(TonightStyle.lilac)
                        HStack(spacing: 14) {
                            metric("\(going)", "going", "flame.fill")
                            metric("\(interested)", "interested", "star.fill")
                        }
                    }
                    Spacer(minLength: 0)
                }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("No event today").font(.noct(17, .bold)).foregroundColor(.white)
                    Text("Venues with an event today appear at the top of everyone's home page.")
                        .font(.caption).foregroundColor(.white.opacity(0.7))
                    if role.canManageEvents {
                        Button(action: onAddEvent) {
                            Label("Add today's event", systemImage: "plus").font(.caption).bold().foregroundColor(.white)
                                .padding(.horizontal, 14).frame(height: 34).background(TonightStyle.grad, in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
            }
            
            // Sayılar
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                tile("\(plans.people)", plans.groups == 0 ? String(localized: "planning to come") : String(localized: "planning · \(plans.groups) groups"), "person.3.fill", nil)
                tile("\(today?.checkIns ?? 0)", String(localized: "check-ins today"), "mappin.and.ellipse", delta(today?.checkIns, yesterday?.checkIns))
                if role.canSeeInsights {
                    tile("\(today?.views ?? 0)", String(localized: "profile views today"), "eye.fill", delta(today?.views, yesterday?.views))
                }
                Button(action: onReservations) {
                    tile("\(tonightRes.count)", guests > 0 ? String(localized: "bookings · \(guests) guests") : String(localized: "bookings tonight"), "fork.knife",
                         pending > 0 ? String(localized: "\(pending) waiting") : nil, alert: pending > 0)
                }.buttonStyle(.plain)
            }
            
            if let s = spot { VenueVibeNightRow(spot: s) }
            
            // Akıllı ipucu
            if let tip = tip(going: going, pending: pending) {
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "sparkles").font(.caption).foregroundColor(TonightStyle.lilac)
                    Text(tip).font(.caption).foregroundColor(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
                }
            }
            
            // Hızlı işlemler
            if role.canManageEvents {
                HStack(spacing: 10) {
                    action("Post tonight's vibe", "camera.fill", filled: !postedRecently, onPost)
                    action(event == nil ? "Add event" : "Events", "calendar", filled: false, onAddEvent)
                }
            }
        }
        .padding(16)
        .background(
            ZStack {
                LinearGradient(colors: [Color(red: 0.16, green: 0.08, blue: 0.30), Color(red: 0.08, green: 0.05, blue: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Circle().fill(TonightStyle.hot.opacity(0.25)).frame(width: 220).blur(radius: 60).offset(x: 140, y: -90)
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .padding(.horizontal)
        .task(id: bizId) {
            let days = await manager.fetchVenueStats(bizId)
            let key = noctDayKey()
            let yKey = noctDayKey(Date().addingTimeInterval(-86400))
            today = days.first { $0.day == key }
            yesterday = days.first { $0.day == yKey }
        }
    }
    
    private func tip(going: Int, pending: Int) -> String? {
        if pending > 0 { return String(localized: "\(pending) reservations are waiting for your answer.") }
        guard role.canManageEvents else { return nil }
        if event == nil { return nil }
        if !postedRecently && going > 0 { return String(localized: "\(going) people are going. A photo of tonight's vibe turns interest into visits.") }
        if !postedRecently { return String(localized: "Post a photo of tonight's vibe. Live venues stand out on the map and in the feed.") }
        return nil
    }
    
    private func delta(_ a: Int?, _ b: Int?) -> String? {
        guard let a = a, let b = b, a != b else { return nil }
        return a > b ? String(localized: "▲ \(a - b) vs yesterday") : String(localized: "▼ \(b - a) vs yesterday")
    }
    
    private func metric(_ val: String, _ label: LocalizedStringKey, _ icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 10)).foregroundColor(TonightStyle.hot)
            Text(val).font(.subheadline).bold().foregroundColor(.white)
            Text(label).font(.caption2).foregroundColor(.white.opacity(0.6))
        }
    }
    
    private func tile(_ val: String, _ label: String, _ icon: String, _ sub: String?, alert: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Image(systemName: icon).font(.caption).foregroundColor(TonightStyle.lilac)
                Spacer()
                if let sub = sub {
                    Text(sub).font(.noct(10, .bold))
                        .foregroundColor(alert ? .white : (sub.hasPrefix("▲") ? .green : .white.opacity(0.55)))
                        .padding(.horizontal, alert ? 6 : 0).padding(.vertical, alert ? 2 : 0)
                        .background(alert ? Color.red : Color.clear, in: Capsule())
                }
            }
            Text(val).font(.noct(24, .black)).foregroundColor(.white)
            Text(label).font(.caption2).foregroundColor(.white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
    
    private func action(_ title: LocalizedStringKey, _ icon: String, filled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Label(title, systemImage: icon).font(.caption).bold()
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(filled ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: RoundedRectangle(cornerRadius: 12))
                .foregroundColor(.white)
        }.buttonStyle(.plain)
    }
}


// MARK: - YAN YANA MEKÂNLAR: "Hangisindesin?"
struct CheckInChoiceCard: View {
    @ObservedObject var manager: NoctManager
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    if manager.checkInChoices.count == 1, let s = manager.checkInChoices.first {
                        Text("Are you at \(s.name)?").font(.noct(16, .bold)).foregroundColor(.white)
                        Text("Check in to leave a moment and see who's inside.").font(.caption2).foregroundColor(.white.opacity(0.6))
                    } else {
                        Text("Which one are you at?").font(.noct(16, .bold)).foregroundColor(.white)
                        Text("Closest first. Check in to leave a moment.").font(.caption2).foregroundColor(.white.opacity(0.6))
                    }
                }
                Spacer()
                Button(action: { withAnimation { manager.dismissCheckInChoices() } }) {
                    Text(manager.checkInChoices.count == 1 ? "No" : "None").font(.caption).bold().foregroundColor(.white.opacity(0.7))
                        .padding(.horizontal, 10).frame(height: 26).background(Color.white.opacity(0.08), in: Capsule())
                }.buttonStyle(.plain)
            }
            HStack(spacing: 10) {
                ForEach(Array(manager.checkInChoices.enumerated()), id: \.element.id) { i, s in
                    Button(action: { withAnimation { manager.chooseCheckIn(s) } }) {
                        VStack(spacing: 6) {
                            ProfileCircle(imgBase64: s.img, size: 44, fallbackIcon: "building.2.fill")
                                .overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2))
                            Text(s.name).font(.caption).bold().foregroundColor(.white).lineLimit(2).multilineTextAlignment(.center)
                            Text(manager.checkInChoices.count == 1 ? "Yes, I'm here" : (i == 0 ? "Closest" : " "))
                                .font(.noct(10, .bold)).foregroundColor(Color.green.opacity(0.9))
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
        }
        .padding(14)
        .background(
            LinearGradient(colors: [Color(red: 0.10, green: 0.18, blue: 0.20), Color(red: 0.06, green: 0.08, blue: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.green.opacity(0.25), lineWidth: 1))
    }
}

/// Sanatçı profili açmak için kimlik sarmalayıcı (sheet(item:))
struct ArtistRef: Identifiable { let id: String }
