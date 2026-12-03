import SwiftUI
import FirebaseFirestore

// MARK: - ZİYARET SONRASI ORTAM OYU (🔥 Çok iyi / 🙂 İdare eder / 👎 Kötü)
// Sadece check-in yapanlar, mekân başına gecede bir kez, anonim.

/// Oy bekleyen ziyaret (telefonda saklanır)
struct PendingVibe: Codable, Identifiable, Equatable {
    var venueId: String
    var venueName: String
    var night: String      // gecenin günü: "2026-11-10" (sabah 06:00'ya kadar önceki gün sayılır)
    var at: Date           // check-in zamanı
    var id: String { "\(venueId)|\(night)" }

    static let storageKey = "noct.pendingVibes"
    static func load() -> [PendingVibe] {
        guard let d = UserDefaults.standard.data(forKey: storageKey),
              let list = try? JSONDecoder().decode([PendingVibe].self, from: d) else { return [] }
        return list
    }
    static func save(_ list: [PendingVibe]) {
        if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: storageKey) }
    }
    /// Gecenin anahtarı: 06:00'dan önceki saatler bir önceki geceye aittir
    static func nightKey(_ date: Date = Date()) -> String { noctDayKey(date.addingTimeInterval(-6 * 3600)) }
}

enum VibeChoice: String, CaseIterable {
    case fire = "f", ok = "o", bad = "b"
    var emoji: String { switch self { case .fire: return "🔥"; case .ok: return "🙂"; case .bad: return "👎" } }
    var label: String {
        switch self {
        case .fire: return String(localized: "Loved it")
        case .ok: return String(localized: "It was okay")
        case .bad: return String(localized: "Not great")
        }
    }
}

extension NoctSpot {
    /// Son N günün oyları
    func vibeTotals(days: Int = 30) -> (fire: Int, ok: Int, bad: Int) {
        let cutoff = noctDayKey(Date().addingTimeInterval(-Double(days) * 86400))
        var f = 0, o = 0, b = 0
        for (k, v) in vibe {
            let parts = k.split(separator: "_")
            guard parts.count == 2, String(parts[0]) >= cutoff else { continue }
            switch parts[1] { case "f": f += v; case "o": o += v; case "b": b += v; default: break }
        }
        return (f, o, b)
    }
    /// Bir gecenin oyları
    func vibeNight(_ night: String) -> (fire: Int, ok: Int, bad: Int) {
        (vibe["\(night)_f"] ?? 0, vibe["\(night)_o"] ?? 0, vibe["\(night)_b"] ?? 0)
    }
    /// En az 5 oy varsa "çok beğenenlerin" oranı (0...1)
    var vibeLoveShare: Double? {
        let t = vibeTotals()
        let total = t.fire + t.ok + t.bad
        guard total >= 5 else { return nil }
        return Double(t.fire) / Double(total)
    }
    /// Öneriler için puan etkisi: çok beğenilen +, çok kötü −
    var vibeBoost: Double {
        let t = vibeTotals()
        let total = t.fire + t.ok + t.bad
        guard total >= 5 else { return 0 }
        let net = Double(t.fire - t.bad) / Double(total)   // -1 ... +1
        return net * 2
    }
}

extension NoctManager {
    /// Check-in olunca oylama sırasına ekle
    func queueVibe(venueId: String) {
        guard let s = activeHotspots.first(where: { $0.id == venueId }) else { return }
        let p = PendingVibe(venueId: venueId, venueName: s.name, night: PendingVibe.nightKey(), at: Date())
        var list = pendingVibes.filter { $0.id != p.id && Date().timeIntervalSince($0.at) < 36 * 3600 }
        list.append(p)
        pendingVibes = list
        PendingVibe.save(list)
    }

    /// Şimdi sorulacak ziyaret: mekândan çıkmış (ya da 3 saat geçmiş), en az 45 dk önce gelinmiş, 36 saati geçmemiş
    var vibePrompt: PendingVibe? {
        let done = currentUser?.vibes ?? [:]
        return pendingVibes
            .filter { p in
                let age = Date().timeIntervalSince(p.at)
                let left = currentVenueId != p.venueId || age > 3 * 3600
                return done[p.id] == nil && left && age > 45 * 60 && age < 36 * 3600
            }
            .sorted { $0.at > $1.at }
            .first
    }

    func dismissVibe(_ p: PendingVibe) {
        pendingVibes.removeAll { $0.id == p.id }
        PendingVibe.save(pendingVibes)
    }

    /// Oy ver: kullanıcıya "verdim" işareti + mekâna +1 (ikisi birlikte yazılır)
    func rateVibe(_ p: PendingVibe, _ choice: VibeChoice) {
        guard let uid = currentUser?.id else { return }
        dismissVibe(p)
        var mine = currentUser?.vibes ?? [:]
        mine[p.id] = choice.rawValue
        currentUser?.vibes = mine
        HapticManager.shared.simpleSuccess()
        let key = "\(p.night)_\(choice.rawValue)"
        let db = Firestore.firestore()
        let batch = db.batch()
        batch.setData(["vibes": [p.id: choice.rawValue]], forDocument: db.collection("users").document(uid).collection("private").document("state"), merge: true)
        batch.updateData([FieldPath(["vibe", key]): FieldValue.increment(Int64(1)), "vibeTouch": key],
                         forDocument: db.collection("businesses").document(p.venueId))
        batch.commit { _ in }
    }
}

// MARK: - "Dün gece X nasıldı?" kartı (Bu Gece ekranının üstünde)
struct VibePromptCard: View {
    @ObservedObject var manager: NoctManager
    let visit: PendingVibe
    @State private var picked: VibeChoice?

    private var spot: NoctSpot? { manager.activeHotspots.first { $0.id == visit.venueId } }
    private var isTonight: Bool { visit.night == PendingVibe.nightKey() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ProfileCircle(imgBase64: spot?.img ?? "", size: 38, fallbackIcon: "building.2.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text(isTonight ? String(localized: "How was \(visit.venueName)?") : String(localized: "How was \(visit.venueName) last night?"))
                        .font(.noct(16, .bold)).foregroundColor(.white).lineLimit(2)
                    Text("Anonymous · helps others pick their night").font(.caption2).foregroundColor(.white.opacity(0.6))
                }
                Spacer(minLength: 0)
                Button(action: { withAnimation { manager.dismissVibe(visit) } }) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(.white.opacity(0.6))
                        .frame(width: 26, height: 26).background(Color.white.opacity(0.08), in: Circle())
                }.buttonStyle(.plain)
            }
            if let p = picked {
                HStack(spacing: 8) {
                    Text(p.emoji).font(.title2)
                    Text("Thanks! Your vote counts.").font(.subheadline).bold().foregroundColor(.white)
                }
                .frame(maxWidth: .infinity).frame(height: 64)
                .transition(.opacity)
            } else {
                HStack(spacing: 10) {
                    ForEach(VibeChoice.allCases, id: \.self) { c in
                        Button(action: { vote(c) }) {
                            VStack(spacing: 4) {
                                Text(c.emoji).font(.noct(30, .regular))
                                Text(c.label).font(.caption2).bold().foregroundColor(.white.opacity(0.85)).lineLimit(1).minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity).frame(height: 64)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(14)
        .background(
            LinearGradient(colors: [Color(red: 0.20, green: 0.10, blue: 0.32), Color(red: 0.10, green: 0.06, blue: 0.16)], startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
    }

    private func vote(_ c: VibeChoice) {
        withAnimation(.spring(response: 0.35)) { picked = c }
        // Teşekkür kısa görünsün, sonra kart kaybolsun
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) {
            withAnimation { manager.rateVibe(visit, c) }
        }
    }
}

// MARK: - Mekân sayfasında tek satır: "Gidenlerin %87'si çok beğendi 🔥"
struct VenueVibeLine: View {
    let spot: NoctSpot
    var body: some View {
        if let share = spot.vibeLoveShare {
            let t = spot.vibeTotals()
            let pct = Int((share * 100).rounded())
            HStack(spacing: 10) {
                Text(pct >= 50 ? "🔥" : "🙂").font(.title3)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(pct)% of visitors loved it").font(.subheadline).bold().foregroundColor(NoctTheme.text)
                    Text("\(t.fire + t.ok + t.bad) votes from people who checked in · last 30 days")
                        .font(.caption2).foregroundColor(NoctTheme.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

// MARK: - İşletme paneli satırı: "Dün gece: 12 🔥 · 3 🙂 · 1 👎"
struct VenueVibeNightRow: View {
    let spot: NoctSpot
    var body: some View {
        let tonightKey = PendingVibe.nightKey()
        let lastKey = PendingVibe.nightKey(Date().addingTimeInterval(-86400))
        let tn = spot.vibeNight(tonightKey)
        let useTonight = tn.fire + tn.ok + tn.bad > 0
        let n = useTonight ? tn : spot.vibeNight(lastKey)
        if n.fire + n.ok + n.bad > 0 {
            HStack(spacing: 10) {
                Text(useTonight ? "Tonight's vibe" : "Last night's vibe").font(.caption).bold().foregroundColor(.white.opacity(0.7))
                Spacer()
                Text("\(n.fire) 🔥").font(.subheadline).bold().foregroundColor(.white)
                Text("\(n.ok) 🙂").font(.subheadline).bold().foregroundColor(.white)
                Text("\(n.bad) 👎").font(.subheadline).bold().foregroundColor(.white)
            }
            .padding(12)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}
