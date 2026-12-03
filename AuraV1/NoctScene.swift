import SwiftUI
import FirebaseFirestore

// MARK: - KEŞİF ALANLARI: Noct sadece gece değil
// Gece hayatı (canlı müzik dahil) · Gündüz ve açık hava · Wellness · Spor · Kültür · Yeme içme
struct NoctScene: Identifiable, Hashable {
    let key: String
    let icon: String
    let color: Color
    var id: String { key }
    var label: String {
        switch key {
        case "night": return String(localized: "Nightlife")
        case "day": return String(localized: "Day & outdoors")
        case "wellness": return String(localized: "Wellness")
        case "sport": return String(localized: "Sport")
        case "culture": return String(localized: "Culture")
        default: return String(localized: "Food & drink")
        }
    }

    static let all: [NoctScene] = [
        NoctScene(key: "night", icon: "moon.stars.fill", color: Color(red: 0.55, green: 0.42, blue: 1)),
        NoctScene(key: "day", icon: "sun.max.fill", color: Color(red: 1, green: 0.66, blue: 0.22)),
        NoctScene(key: "wellness", icon: "figure.mind.and.body", color: Color(red: 0.30, green: 0.85, blue: 0.80)),
        NoctScene(key: "sport", icon: "figure.run", color: Color(red: 0.35, green: 0.85, blue: 0.40)),
        NoctScene(key: "culture", icon: "theatermasks.fill", color: Color(red: 0.95, green: 0.80, blue: 0.35)),
        NoctScene(key: "food", icon: "fork.knife", color: Color(red: 1, green: 0.45, blue: 0.35))
    ]
    static func byKey(_ k: String?) -> NoctScene? { all.first { $0.key == k } }

    private static let map: [String: String] = {
        var m: [String: String] = [:]
        func put(_ k: String, _ words: [String]) { for w in words { m[w.lowercased()] = k } }
        // Canlı müzik gece hayatına dahil
        put("night", ["Clubbing", "Dancing", "Rooftops", "Chill Bars", "Cocktails", "Karaoke", "Concerts", "Festivals", "Live Music",
                      "Party", "DJ Set", "Concert", "Festival", "Club", "Bar", "Cocktail Bar", "Pub", "Lounge", "Nightlife",
                      "Live Music Venue", "Concert Hall", "Festival Area"])
        put("day", ["Beach Clubs", "Day Parties", "Brunch", "Picnics", "Hiking", "Day & Beach", "Outdoor", "Beach Club", "Beach",
                    "Public Beach", "Open-air Venue", "Pier & Waterfront", "Park"])
        put("wellness", ["Yoga", "Pilates", "Meditation", "Breathwork", "Sound Bath", "Sauna & Spa", "Dance Classes", "Yoga & Wellness",
                         "Yoga Studio", "Pilates Studio", "Wellness & Spa"])
        put("sport", ["Running", "Run Clubs", "Beach Runs", "Cycling", "Surfing", "Kitesurfing", "Climbing", "Padel", "Tennis", "Football",
                      "Basketball", "Swimming", "Skating", "Run", "Sport", "Gym & Fitness", "Sports Club", "Climbing Gym", "Padel & Tennis",
                      "Running Track", "Surf & Kite School", "Stadium", "Arena", "Sports Hall"])
        put("culture", ["Theatre", "Stand-up", "Art & Exhibitions", "Cinema", "Workshops", "Art & Exhibition", "Film", "Workshop", "Museum",
                        "Art Gallery", "Cultural Center", "Culture Center", "Stand-up Club", "Opera House", "Theatre Hall", "Open-air Theatre",
                        "Ancient Theatre", "Exhibition Center"])
        put("food", ["Wine", "Craft Beer", "Coffee", "Markets", "Food & Drink", "Market", "Restaurant", "Cafe", "Winery", "Brewery", "Bakery"])
        return m
    }()

    /// Bir kelimenin (ilgi alanı, etkinlik türü, mekân türü, müzik türü) alanı
    static func key(_ raw: String) -> String? {
        let l = raw.lowercased()
        if let k = map[l] { return k }
        if l.hasPrefix("mkpoicategory") { return map[NoctSpot.prettyType(raw).lowercased()] }
        if noctEventGenres.contains(where: { $0.lowercased() == l }) { return "night" }   // müzik türleri
        return nil
    }
    static func scene(for raw: String) -> NoctScene? { byKey(key(raw)) }

    /// Etkinliğin alanı: önce türü, sonra müziği, sonra mekânın türü (antik tiyatro = kültür), en son saati
    static func key(event e: NoctEvent, spot s: NoctSpot? = nil) -> String {
        if let c = e.category, c != "Other", let k = key(c) { return k }
        if let g = e.genres?.first, key(g) != nil { return "night" }
        if let s = s, let k = key(spot: s) { return k }
        let h = Calendar.current.component(.hour, from: e.startTime)
        return (h >= 6 && h < 17) ? "day" : "night"
    }
    static func key(spot s: NoctSpot) -> String? {
        if let k = key(s.type) { return k }
        for t in s.tags { if let k = key(t) { return k } }
        return nil
    }

    /// Kişinin seçtiği ilgi alanlarının alanları
    static func scenes(of interests: [String]) -> Set<String> { Set(interests.compactMap { key($0) }) }
    /// İlgi alanlarını alana göre sırala (karttaki düzen)
    static func ordered(_ interests: [String]) -> [String] {
        let order = Dictionary(uniqueKeysWithValues: all.enumerated().map { ($1.key, $0) })
        return interests.sorted { (order[key($0) ?? ""] ?? 9) < (order[key($1) ?? ""] ?? 9) }
    }
}

// MARK: - SON 90 GÜN: gerçek katılım (etkinlik sırasında yapılan check-in). "Gidiyorum / ilgileniyorum" sayılmaz.
// Önce sadece kişinin kendisine görünür; profilde göstermek isteğe bağlıdır (yalnızca alan başına sayılar paylaşılır).
struct NoctActivitySummary: View {
    @ObservedObject var manager: NoctManager
    let userId: String
    let isMe: Bool
    @State private var counts: [String: Int] = [:]
    @State private var events: [(Date, String, String)] = []    // tarih, etkinlik, mekân
    @State private var shared = false
    @State private var sharedAt: Date?
    @State private var loaded = false
    @State private var open = false

    private var total: Int { counts.values.reduce(0, +) }

    var body: some View {
        Group {
            if loaded && total > 0 && (isMe || shared) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        Text(isMe ? "YOUR LAST 90 DAYS" : "LAST 90 DAYS").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText)
                        Spacer()
                        if isMe {
                            Label(shared ? "On profile" : "Only you", systemImage: shared ? "eye" : "lock.fill")
                                .font(.noct(10, .bold)).foregroundColor(shared ? TonightStyle.lilac : NoctTheme.secondaryText)
                        }
                    }
                    HStack(spacing: 8) {
                        ForEach(NoctScene.all.filter { (counts[$0.key] ?? 0) > 0 }) { sc in
                            VStack(spacing: 4) {
                                Image(systemName: sc.icon).font(.system(size: 14, weight: .bold)).foregroundColor(sc.color)
                                Text("\(counts[sc.key] ?? 0)").font(.noct(18, .black)).foregroundColor(NoctTheme.text)
                                Text(verbatim: sc.label).font(.noct(9, .semibold)).foregroundColor(NoctTheme.secondaryText).lineLimit(1).minimumScaleFactor(0.7)
                            }
                            .frame(maxWidth: .infinity).padding(.vertical, 8)
                            .background(sc.color.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel(Text(verbatim: "\(sc.label): \(counts[sc.key] ?? 0)"))
                        }
                    }
                    Text(isMe ? "Events you checked in to in the last 90 days. “I'm going” and “Maybe” aren't counted."
                              : "Events they checked in to in the last 90 days.")
                        .font(.caption2).foregroundColor(NoctTheme.secondaryText)
                    if isMe {
                        if !events.isEmpty {
                            Button(action: { withAnimation { open.toggle() } }) {
                                Label(open ? "Hide events" : "Show events", systemImage: open ? "chevron.up" : "chevron.down").font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                            }.buttonStyle(.plain)
                            if open {
                                ForEach(Array(events.prefix(30).enumerated()), id: \.offset) { _, e in
                                    HStack {
                                        Text(verbatim: e.0.formatted(.dateTime.day().month(.abbreviated))).font(.caption.bold()).foregroundColor(TonightStyle.lilac).frame(width: 52, alignment: .leading)
                                        Text(verbatim: e.1).font(.caption).foregroundColor(NoctTheme.text).lineLimit(1)
                                        Spacer()
                                        Text(verbatim: e.2).font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                                    }
                                }
                            }
                        }
                        Toggle(isOn: Binding(get: { shared }, set: { on in shared = on; Task { await share(on) } })) {
                            Text("Show these numbers on my profile").font(.subheadline)
                        }.tint(TonightStyle.lilac).foregroundColor(NoctTheme.text)
                    }
                }
                .padding(14)
                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
        }
        .task(id: userId) { await load() }
    }

    private func load() async {
        let db = Firestore.firestore()
        let pub = try? await db.collection("users").document(userId).getDocument()
        shared = pub?.data()?["rhythmShared"] as? Bool ?? false
        sharedAt = NoctUserSplit.date(pub?.data()?["rhythm90At"])
        if isMe {
            let st = try? await db.collection("users").document(userId).collection("private").document("state").getDocument()
            let log = st?.data()?["attendLog"] as? [String] ?? []
            compute(log)
            if shared { await publish() }     // paylaşılıyorsa güncel tut
        } else if shared, let m = pub?.data()?["rhythm90"] as? [String: Any], (sharedAt ?? .distantPast) > Date().addingTimeInterval(-30 * 86400) {
            var c: [String: Int] = [:]
            for (k, v) in m { if let n = v as? Int, NoctScene.byKey(k) != nil { c[k] = n } }
            counts = c
        }
        loaded = true
    }

    /// "gün|mekân|etkinlik" kayıtlarından son 90 gün: sadece etkinlik sırasında yapılan check-in'ler
    private func compute(_ log: [String]) {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        let cutoff = Date().addingTimeInterval(-90 * 86400)
        var c: [String: Int] = [:]
        var list: [(Date, String, String)] = []
        var seen = Set<String>()
        for entry in log {
            let p = entry.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            guard p.count >= 3, !p[2].isEmpty, let d = f.date(from: p[0]), d >= cutoff, seen.insert(entry).inserted else { continue }
            let spot = manager.activeHotspots.first { $0.id == p[1] }
            let ev = spot?.events.first { $0.id.uuidString == p[2] }
            let k = p.count >= 4 && !p[3].isEmpty ? (NoctScene.key(p[3]) ?? (ev.map { NoctScene.key(event: $0, spot: spot) } ?? "night"))
                                                   : (ev.map { NoctScene.key(event: $0, spot: spot) } ?? "night")
            c[k, default: 0] += 1
            list.append((d, ev?.title ?? String(localized: "Event"), spot?.name ?? ""))
        }
        counts = c
        events = list.sorted { $0.0 > $1.0 }
    }

    private func publish() async {
        let data: [String: Any] = ["rhythmShared": true, "rhythm90": counts, "rhythm90At": FieldValue.serverTimestamp()]
        try? await Firestore.firestore().collection("users").document(userId).updateData(data)
    }
    private func share(_ on: Bool) async {
        if on { await publish() }
        else {
            try? await Firestore.firestore().collection("users").document(userId)
                .updateData(["rhythmShared": false, "rhythm90": FieldValue.delete(), "rhythm90At": FieldValue.delete()])
        }
    }
}

// MARK: - KEŞİF: ilgi alanlarına göre önümüzdeki 7 gün (gece dışı alanlar da öne çıkar)
extension NoctManager {
    var myScenes: Set<String> { NoctScene.scenes(of: currentUser?.interests ?? []) }

    /// İlgi alanlarının alanına giren yaklaşan etkinlikler; doğrudan ilgi alanı eşleşmesi öne
    func rhythmEvents(limit: Int = 12) -> [FollowedEvent] {
        let scenes = myScenes
        guard !scenes.isEmpty else { return [] }
        let words = Set((currentUser?.interests ?? []).map { $0.lowercased() })
        let horizon = Date().addingTimeInterval(7 * 86400)
        var out: [(FollowedEvent, Double)] = []
        for s in localHotspots {
            for e in s.events.activeEvents where !e.cancelled && e.endTime > Date() && e.startTime < horizon {
                let k = NoctScene.key(event: e, spot: s)
                guard scenes.contains(k) else { continue }
                var score = 10.0
                let terms = ([e.category ?? "", e.title] + (e.genres ?? [])).map { $0.lowercased() }
                if terms.contains(where: { t in words.contains { t.contains($0) } }) { score += 6 }
                if k != "night" { score += 3 }     // gündüz / wellness / spor / kültür görünür olsun
                score -= e.startTime.timeIntervalSinceNow / 86400   // yakın olan önce
                out.append((FollowedEvent(spot: s, event: e), score))
            }
        }
        return Array(out.sorted { $0.1 > $1.1 }.prefix(limit).map(\.0))
    }
}

/// Bugün ekranında: ritmine göre (yoga, koşu, sahil…) yaklaşan etkinlikler
struct RhythmEventsRail: View {
    @ObservedObject var manager: NoctManager
    let onOpen: (FollowedEvent) -> Void
    var body: some View {
        let list = manager.rhythmEvents()
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 6) {
                    Text("FOR YOUR INTERESTS").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    Spacer()
                }.padding(.horizontal)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(list) { f in
                            Button(action: { onOpen(f) }) {
                                VStack(alignment: .leading, spacing: 6) {
                                    EventPosterFill(venueId: f.spot.id, event: f.event, fallbackLogo: f.spot.img)
                                        .frame(width: 150, height: 188).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                    Text(verbatim: f.event.title).font(.noct(14, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                    Text(verbatim: f.event.startTime.formatted(.dateTime.weekday(.abbreviated).hour().minute()) + " · " + f.spot.name)
                                        .font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                                }.frame(width: 150)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal)
                }
            }
        }
    }
}
