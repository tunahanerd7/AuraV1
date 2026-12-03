import SwiftUI
import Combine
import MapKit
import CoreLocation

// MARK: - ŞEHİR HARİTASI: YAKINLAŞTIRMA SEVİYELERİ
/// Çok uzak: ülke · Uzak: il · Orta: ilçe · Yakın: tek tek mekânlar
enum MapLevel {
    case country, province, district, venue
    static func from(latitudeDelta d: Double) -> MapLevel {
        if d > 12 { return .country }
        if d > 2.5 { return .province }
        if d > 0.12 { return .district }
        return .venue
    }
}

/// Bir il ya da ilçe baloncuğu
struct AreaCluster: Identifiable {
    let id: String
    let name: String
    let center: CLLocationCoordinate2D
    let venues: Int
    let live: Int
    let latSpan: Double
    let lonSpan: Double
    var venueIds: [String] = []
    var level: MapLevel = .district
    var hot: Int = 0      // bu hafta canlı (🔥/✨) mekân sayısı
}

// MARK: - MEKÂNLARIN İL / İLÇE BİLGİSİ
/// Koordinattan il ve ilçe adı bulunur (Apple'ın ücretsiz adres hizmeti), telefonda saklanır.
@MainActor
final class VenueAreaStore: ObservableObject {
    static let shared = VenueAreaStore()
    struct Area: Codable { var province: String; var district: String; var country: String? }
    @Published private(set) var areas: [String: Area] = [:]
    private var resolving = false
    private let storageKey = "noct.venueAreas.v1"

    init() {
        if let d = UserDefaults.standard.data(forKey: storageKey),
           let a = try? JSONDecoder().decode([String: Area].self, from: d) {
            areas = a
        }
    }

    private func key(_ s: NoctSpot) -> String {
        "\(s.id)_\(String(format: "%.3f", s.lat))_\(String(format: "%.3f", s.lon))"
    }
    /// Önce mekân kaydındaki (admin onayında yazılan) bilgi, yoksa telefonun bulduğu
    func area(for s: NoctSpot) -> Area? {
        if !s.areaProvince.isEmpty {
            return Area(province: s.areaProvince, district: s.areaDistrict.isEmpty ? s.areaProvince : s.areaDistrict,
                        country: s.areaCountry.isEmpty ? nil : s.areaCountry)
        }
        return areas[key(s)]
    }
    
    /// Koordinattan ülke / il / ilçe (Türkçe adlarla)
    static func lookup(lat: Double, lon: Double) async -> (country: String, province: String, district: String)? {
        guard let p = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: lat, longitude: lon),
                                                                      preferredLocale: Locale(identifier: "tr_TR")).first else { return nil }
        let province = p.administrativeArea ?? p.locality ?? ""
        guard !province.isEmpty else { return nil }
        return (p.country ?? "", province, p.subAdministrativeArea ?? p.locality ?? p.subLocality ?? province)
    }

    /// Bilinmeyen mekânların il / ilçesini sırayla bul (Apple sınırına takılmamak için yavaş)
    func resolve(_ spots: [NoctSpot]) async {
        guard !resolving else { return }
        resolving = true
        defer { resolving = false }
        let geocoder = CLGeocoder()
        for s in spots where s.areaProvince.isEmpty && areas[key(s)]?.country == nil && (s.lat != 0 || s.lon != 0) {
            let loc = CLLocation(latitude: s.lat, longitude: s.lon)
            if let p = try? await geocoder.reverseGeocodeLocation(loc, preferredLocale: Locale(identifier: "tr_TR")).first {
                let province = p.administrativeArea ?? p.locality ?? ""
                let district = p.subAdministrativeArea ?? p.locality ?? p.subLocality ?? province
                if !province.isEmpty {
                    areas[key(s)] = Area(province: province, district: district, country: p.country ?? "")
                    if let d = try? JSONEncoder().encode(areas) { UserDefaults.standard.set(d, forKey: storageKey) }
                }
            }
            try? await Task.sleep(nanoseconds: 1_300_000_000)
        }
    }

    /// Bölgenin "sıcak noktası": alt bölgeler (ülke → il, il → ilçe, ilçe → ~1 km'lik kare) içinden
    /// en çok canlı paylaşım olan, yoksa en çok mekân olan; orada da canlı mekânların (yoksa tüm mekânların) ortası
    private func hotspot(_ spots: [NoctSpot], liveVenueIds: Set<String>, level: MapLevel) -> CLLocationCoordinate2D {
        func subKey(_ s: NoctSpot) -> String {
            let a = area(for: s)
            switch level {
            case .country: return a?.province ?? ""
            case .province: return a?.district ?? ""
            default: return "\(Int((s.lat * 100).rounded()))_\(Int((s.lon * 100).rounded()))"
            }
        }
        let groups = Dictionary(grouping: spots, by: subKey)
        let best = groups.values.max { a, b in
            let la = a.filter { liveVenueIds.contains($0.id) }.count, lb = b.filter { liveVenueIds.contains($0.id) }.count
            return la != lb ? la < lb : a.count < b.count
        } ?? spots
        let live = best.filter { liveVenueIds.contains($0.id) }
        let pts = live.isEmpty ? best : live
        return CLLocationCoordinate2D(latitude: pts.map { $0.lat }.reduce(0, +) / Double(pts.count),
                                      longitude: pts.map { $0.lon }.reduce(0, +) / Double(pts.count))
    }
    
    /// Mekânları seviyeye göre il ya da ilçe baloncuklarında topla
    func clusters(spots: [NoctSpot], liveVenueIds: Set<String>, level: MapLevel) -> [AreaCluster] {
        guard level != .venue else { return [] }
        var groups: [String: (name: String, query: String, spots: [NoctSpot])] = [:]
        for s in spots {
            guard let a = area(for: s) else { continue }
            let country = a.country ?? ""
            let k: String
            let name: String
            let query: String
            switch level {
            case .country: k = country; name = country; query = country
            case .province: k = a.province; name = a.province; query = country.isEmpty ? a.province : "\(a.province), \(country)"
            default: k = "\(a.province)|\(a.district)"; name = a.district; query = ""
            }
            if k.isEmpty { continue }
            groups[k, default: (name, query, [])].spots.append(s)
        }
        return groups.map { k, g in
            let lats = g.spots.map { $0.lat }, lons = g.spots.map { $0.lon }
            // Baloncuk, bölgenin en canlı yerinde durur; canlılık yoksa en çok mekân olan yerde
            let center = hotspot(g.spots, liveVenueIds: liveVenueIds, level: level)
            return AreaCluster(id: k, name: g.name, center: center, venues: g.spots.count,
                               live: g.spots.filter { liveVenueIds.contains($0.id) }.count,
                               latSpan: (lats.max() ?? 0) - (lats.min() ?? 0),
                               lonSpan: (lons.max() ?? 0) - (lons.min() ?? 0),
                               venueIds: g.spots.map { $0.id }, level: level, hot: g.spots.filter { $0.heat > 0 }.count)
        }
        .sorted { $0.venues > $1.venues }
    }

    /// Henüz Noct mekânı olmayan ama haritası hazır dünya şehirleri: ülke ve şehir seviyesinde (sönük) görünür,
    /// dokununca yaklaşır ve oradaki kamuya açık alanlar (stadyum, tiyatro, müze...) açılır.
    static let worldCities: [(region: String, city: String, lat: Double, lon: Double)] = [
        ("GB", "London", 51.51, -0.13), ("FR", "Paris", 48.86, 2.35), ("DE", "Berlin", 52.52, 13.40),
        ("ES", "Barcelona", 41.39, 2.17), ("IT", "Rome", 41.90, 12.50), ("NL", "Amsterdam", 52.37, 4.90),
        ("GR", "Athens", 37.98, 23.73), ("PT", "Lisbon", 38.72, -9.14), ("CZ", "Prague", 50.08, 14.43),
        ("AE", "Dubai", 25.20, 55.27), ("US", "New York", 40.73, -73.99), ("AZ", "Baku", 40.41, 49.87)
    ]
    func seedClusters(level: MapLevel, existing: [AreaCluster]) -> [AreaCluster] {
        guard level == .country || level == .province else { return [] }
        let names = Set(existing.map { $0.name.lowercased() })
        var out: [AreaCluster] = []
        var seen = Set<String>()
        for c in Self.worldCities {
            let country = Locale.current.localizedString(forRegionCode: c.region) ?? c.region
            let here = CLLocation(latitude: c.lat, longitude: c.lon)
            if level == .country {
                guard !names.contains(country.lowercased()), seen.insert(c.region).inserted else { continue }
                out.append(AreaCluster(id: "seed_\(c.region)", name: country, center: here.coordinate, venues: 0, live: 0,
                                       latSpan: 0, lonSpan: 0, level: .country))
            } else {
                // Yakınında (40 km) gerçek bir il baloncuğu varsa ekleme
                if existing.contains(where: { CLLocation(latitude: $0.center.latitude, longitude: $0.center.longitude).distance(from: here) < 40_000 }) { continue }
                out.append(AreaCluster(id: "seed_\(c.city)", name: c.city, center: here.coordinate, venues: 0, live: 0,
                                       latSpan: 0, lonSpan: 0, level: .province))
            }
        }
        return out
    }
}

// MARK: - GÖRÜNÜMLER
private var noctRing: AngularGradient { AngularGradient(colors: [Color(red: 0.48, green: 0.36, blue: 1), Color(red: 0.75, green: 0.30, blue: 0.99),
                                                Color(red: 1, green: 0.37, blue: 0.64), Color(red: 0.48, green: 0.36, blue: 1)],
                                       center: .center) }

/// Bölge baloncuğu (ülke / il / ilçe): sadece yer adı.
/// Ülke: başında bayrak + öne çıkan efekti. İl / ilçe: canlıysa öne çıkan efekti, değilse sönük.
struct AreaBubble: View {
    let cluster: AreaCluster
    var photos: [String] = []
    var scale: CGFloat = 1   // dünya görünümüne açıldıkça ülke baloncukları küçülür
    @State private var pulse = false
    private var isCountry: Bool { cluster.level == .country }
    /// Canlı: şu an paylaşım var ya da bu hafta canlı mekânı var
    private var isActive: Bool { cluster.live > 0 || cluster.hot > 0 }
    /// Küçük başlar; canlılık arttıkça büyür
    private var size: CGFloat { min(60, 34 + CGFloat(cluster.live) * 4 + CGFloat(min(cluster.hot, 4)) * 2) + (isCountry ? 8 : 0) }

    /// Ülke adından bayrak (telefonun dilindeki ülke adına göre)
    private static var flagCache: [String: String] = [:]
    private var flag: String? {
        guard isCountry else { return nil }
        if let f = Self.flagCache[cluster.name] { return f.isEmpty ? nil : f }
        let f = findFlag()
        Self.flagCache[cluster.name] = f ?? ""
        return f
    }
    private func findFlag() -> String? {
        let name = cluster.name.lowercased()
        for r in Locale.Region.isoRegions where r.identifier.count == 2 {
            let names = [Locale.current.localizedString(forRegionCode: r.identifier), Locale(identifier: "en").localizedString(forRegionCode: r.identifier),
                         Locale(identifier: "tr").localizedString(forRegionCode: r.identifier)].compactMap { $0?.lowercased() }
            if names.contains(name) {
                return r.identifier.unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }.map { String($0) }.joined()
            }
        }
        return nil
    }

    var body: some View {
        let lit = isCountry || isActive
        ZStack {
            if cluster.live > 0 {
                Circle().stroke(Color(red: 1, green: 0.37, blue: 0.64).opacity(0.5), lineWidth: 2)
                    .frame(width: size + 8, height: size + 8)
                    .scaleEffect(pulse ? 1.2 : 0.95).opacity(pulse ? 0 : 1)
                    .animation(.easeOut(duration: 1.8).repeatForever(autoreverses: false), value: pulse)
            }
            ZStack {
                Circle().fill(lit ? NoctTheme.bg.opacity(0.88) : NoctTheme.surface.opacity(0.55))
                VStack(spacing: 0) {
                    if let f = flag { Text(f).font(.system(size: size * 0.32)) }
                    Text(cluster.name)
                        .font(.system(size: size > 48 ? 11 : 9, weight: .heavy))
                        .foregroundColor(lit ? .white : .white.opacity(0.45)).lineLimit(2).minimumScaleFactor(0.6).multilineTextAlignment(.center)
                }
                .padding(4)
            }
            .frame(width: size, height: size)
            .noctFeatured(Circle(), active: lit, lineWidth: 2, sparkles: 0, sheen: false)
        }
        .shadow(color: lit ? Color(red: 0.75, green: 0.30, blue: 0.99).opacity(0.45) : .clear, radius: lit ? 10 : 0)
        .scaleEffect(scale)
        .onAppear { pulse = true }
    }
}

/// Mekân baloncuğu: paylaşım varsa son fotoğraf + renkli halka + logo rozeti; yoksa sadece logo
/// Haritadaki tek işaret standardı: küçük yuvarlak (mekânlar, kamuya açık alanlar, OpenStreetMap yerleri hepsi aynı)
struct NoctMapDot: View {
    let img: String
    let icon: String
    var ring: Bool = false          // canlı paylaşım var: renkli halka
    var live: Bool = false          // şu an etkinlik var: nabız
    var featured: Bool = false      // öne çıkan etkinlik: küçük yıldız
    var promoted: Bool = false      // öne çıkan mekân (ücretli): biraz büyük, mor halka
    var heat: Int = 0               // bu haftanın canlısı: turuncu-pembe hale
    var isSelected: Bool = false
    @State private var pulse = false
    @State private var glow = false

    private var size: CGFloat { (isSelected ? 40 : 32) + (promoted || featured ? 6 : 0) }

    var body: some View {
        ZStack {
            if heat > 0 {
                Circle().fill(NoctHeat.warm).frame(width: size + (heat >= 2 ? 16 : 10), height: size + (heat >= 2 ? 16 : 10))
                    .blur(radius: heat >= 2 ? 7 : 5).opacity(heat >= 2 ? 0.85 : 0.6)   // sabit (animasyon yok: pil)
            }
            if live {
                Circle().stroke(Color(red: 1, green: 0.37, blue: 0.64).opacity(0.6), lineWidth: 2)
                    .frame(width: size + 10, height: size + 10)
                    .scaleEffect(pulse ? 1.3 : 0.95).opacity(pulse ? 0 : 1)
                    .animation(.easeOut(duration: 1.6).repeatForever(autoreverses: false), value: pulse)
            }
            if let ui = NoctImageCache.shared.thumbnail(for: img, side: 96) {
                Image(uiImage: ui).resizable().scaledToFill().frame(width: size, height: size).clipShape(Circle())
            } else {
                Image(systemName: icon).font(.system(size: size * 0.4, weight: .bold)).foregroundColor(.white)
                    .frame(width: size, height: size).background(Color(red: 0.2, green: 0.18, blue: 0.3), in: Circle())
            }
        }
        .overlay(Circle().strokeBorder(ring ? AnyShapeStyle(noctRing)
                                       : (promoted || featured ? AnyShapeStyle(Color.clear) : (heat > 0 ? AnyShapeStyle(NoctHeat.warm) : AnyShapeStyle(Color.white.opacity(0.9)))),
                                       lineWidth: ring || promoted || featured || heat > 0 ? 2.5 : 1.5)
                    .frame(width: size, height: size))
        .noctFeatured(Circle(), active: promoted || featured, lineWidth: 2, sparkles: 0, sheen: false)
        .overlay(Circle().stroke(isSelected ? NoctTheme.accent : .clear, lineWidth: 2).frame(width: size + 5, height: size + 5))
        .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        .animation(.spring(response: 0.35, dampingFraction: 0.7), value: isSelected)
        .onAppear { if live { pulse = true }; if heat > 0 { glow = true } }
    }
}

struct NoctLiveMarker: View {
    let spot: NoctSpot
    let latest: NoctMoment?
    let isSelected: Bool

    var body: some View {
        // Canlı paylaşım varsa son anın fotoğrafı + renkli halka; yoksa logo
        NoctMapDot(img: latest?.previewBase64 ?? spot.img,
                   icon: spot.isPublic ? noctPublicTypeIcon(spot.type) : "building.2.fill",
                   ring: latest != nil, live: spot.events.liveEvent != nil,
                   featured: spot.hasFeaturedEvent, promoted: spot.isFeaturedVenue, heat: spot.heat, isSelected: isSelected)
    }
}

// MARK: - HARİTA ALT ŞERİDİ: bu bölgedeki canlı paylaşımlar
struct MapMomentItem: Identifiable {
    let spot: NoctSpot
    let moment: NoctMoment
    var id: String { spot.id }
}

struct MapMomentStrip: View {
    let items: [MapMomentItem]
    let onTap: (MapMomentItem) -> Void
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(items) { it in
                        Button(action: { onTap(it) }) { MapMomentCard(item: it) }.buttonStyle(.plain)
                    }
                }
                .scrollTargetLayout()
                .padding(.horizontal)
            }
            .scrollTargetBehavior(.viewAligned)
        }
    }
}

struct MapMomentCard: View {
    let item: MapMomentItem
    private let w: CGFloat = 92, h: CGFloat = 132

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let ui = NoctImageCache.shared.thumbnail(for: item.moment.previewBase64, side: h * 2) {
                Image(uiImage: ui).resizable().scaledToFill().frame(width: w, height: h).clipped()
            } else {
                NoctTheme.surface
            }
            LinearGradient(colors: [.black.opacity(0.35), .clear, .clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
            // Üstte: mekân logosu (halkalı)
            VStack {
                HStack {
                    ProfileCircle(imgBase64: item.spot.img, size: 24, fallbackIcon: "building.2.fill")
                        .padding(2).background(Circle().fill(noctRing))
                    Spacer()
                }
                Spacer()
            }.padding(7)
            // Altta: ad + süre
            VStack(alignment: .leading, spacing: 1) {
                Text(item.spot.name).font(.noct(12, .heavy)).foregroundColor(.white).lineLimit(1)
                Text(item.moment.timestamp.formatted(.relative(presentation: .named, unitsStyle: .abbreviated)))
                    .font(.noct(10, .semibold)).foregroundColor(.white.opacity(0.75)).lineLimit(1)
            }
            .padding(8)
        }
        .frame(width: w, height: h)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        // Dış çerçeve: hikâye halkası gibi (renkli kenar + koyu boşluk)
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 21, style: .continuous).fill(NoctTheme.bg))
        .padding(2.5)
        .background(RoundedRectangle(cornerRadius: 23.5, style: .continuous).fill(noctRing))
        .shadow(color: .black.opacity(0.45), radius: 10, y: 5)
    }
}

/// Haritanın altındaki "Bu bölgedeki mekânlar" düğmesi
struct AreaListButton: View {
    let count: Int
    var body: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(LinearGradient(colors: [Color(red: 0.48, green: 0.36, blue: 1), Color(red: 1, green: 0.37, blue: 0.64)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 30, height: 30)
                Image(systemName: "list.bullet").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
            }
            Text("Venues in this area").font(.noct(14, .semibold)).foregroundColor(.white)
            if count > 0 {
                Text("\(count)").font(.noct(12, .bold)).foregroundColor(.white)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Color.white.opacity(0.15), in: Capsule())
            }
            Image(systemName: "chevron.up").font(.system(size: 11, weight: .bold)).foregroundColor(.white.opacity(0.6))
        }
        .padding(.leading, 6).padding(.trailing, 14).padding(.vertical, 6)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 10, y: 4)
    }
}

// MARK: - HARİTA MEKÂN ÖNİZLEME KARTI
/// Baloncuğa dokununca alttan çıkar: mekân + içeride + canlı paylaşımlar + bu gece + "Mekânı gör"
struct VenueFeedRequest: Identifiable {
    let id = UUID()
    let moments: [NoctMoment]
    let startId: String?
}

struct VenueMapPreview: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    let moments: [NoctMoment]
    let onMoment: (String) -> Void
    let onOpen: () -> Void
    let onShare: () -> Void
    let onClose: () -> Void
    @State private var drag: CGFloat = 0

    private var inside: Int { manager.insideCount(spot.id) }
    private var amHere: Bool { manager.currentVenueId == spot.id }
    private var canCheckIn: Bool { !manager.isGuest && !amHere && manager.nearbyVenues().contains { $0.spot.id == spot.id } }
    @State private var checkInMsg: String?
    private var status: VenueOpenStatus? { spot.details.openStatus() }
    private var tonight: NoctEvent? {
        spot.events.liveEvent ?? spot.events.activeEvents.first { !$0.cancelled && $0.startTime < manager.endOfTonight }
    }
    private var accent: Color { NoctMusicDNA.color(for: spot.currentMusic) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Capsule().fill(Color.white.opacity(0.25)).frame(width: 36, height: 4).frame(maxWidth: .infinity)
            header
            if canCheckIn { checkInRow }
            if !moments.isEmpty { momentStrip }
            else if amHere && !manager.isGuest { shareFirst }
            if let e = tonight { eventRow(e) }
            actions
        }
        .padding(14)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.ultraThinMaterial)
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .fill(LinearGradient(colors: [accent.opacity(0.28), NoctTheme.bg.opacity(0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        )
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.white.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
        .offset(y: max(0, drag))
        .gesture(DragGesture()
            .onChanged { drag = $0.translation.height }
            .onEnded { v in if v.translation.height > 70 { onClose() } else { withAnimation(.spring()) { drag = 0 } } })
        .onAppear { manager.fetchInsideUsers(venueId: spot.id) }
    }

    // Logo + ad + mühür + durum + içeride
    private var header: some View {
        HStack(spacing: 12) {
            Button(action: onOpen) {
                ProfileCircle(imgBase64: spot.img, size: 52, fallbackIcon: "building.2.fill")
                    .overlay(Circle().stroke(moments.isEmpty ? Color.white.opacity(0.15) : Color.clear, lineWidth: 1))
                    .padding(moments.isEmpty ? 0 : 3)
                    .background(Circle().fill(moments.isEmpty ? AnyShapeStyle(Color.clear) : AnyShapeStyle(noctRing)))
            }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text(spot.name).font(.noct(18, .heavy)).foregroundColor(.white).lineLimit(1)
                }
                HStack(spacing: 6) {
                    if let st = status {
                        Circle().fill(st.isOpen ? Color.green : Color.white.opacity(0.4)).frame(width: 6, height: 6)
                        Text(st.text).lineLimit(1)
                    }
                    if !spot.displayType.isEmpty {
                        if status != nil { Text("·") }
                        Text(spot.displayType).lineLimit(1)
                    }
                }
                .font(.caption).foregroundColor(.white.opacity(0.7))
            }
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 6) {
                Button(action: onClose) {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(.white.opacity(0.8))
                        .frame(width: 26, height: 26).background(Color.white.opacity(0.12), in: Circle())
                }.buttonStyle(.plain)
                if inside > 0 {
                    HStack(spacing: 4) {
                        Circle().fill(Color(red: 1, green: 0.23, blue: 0.36)).frame(width: 6, height: 6)
                        Text("\(noctCount(inside)) inside").font(.noct(11, .bold))
                    }
                    .foregroundColor(.white).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Color.white.opacity(0.12), in: Capsule())
                }
            }
        }
    }

    // ŞU AN: canlı paylaşımlar
    private var momentStrip: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Circle().fill(Color(red: 1, green: 0.23, blue: 0.36)).frame(width: 6, height: 6)
                Text("RIGHT NOW").font(.noct(11, .heavy)).tracking(1.2).foregroundColor(.white.opacity(0.75))
                Spacer()
                if amHere && !manager.isGuest {
                    Button(action: onShare) {
                        Label("Leave yours", systemImage: "camera.fill").font(.noct(11, .bold)).foregroundColor(.white)
                    }.buttonStyle(.plain)
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(moments.prefix(12)) { m in
                        Button(action: { onMoment(m.id) }) { thumb(m) }.buttonStyle(.plain)
                    }
                }.padding(.vertical, 2)
            }
        }
    }

    private func thumb(_ m: NoctMoment) -> some View {
        ZStack(alignment: .bottomLeading) {
            if let ui = NoctImageCache.shared.thumbnail(for: m.previewBase64, side: 120) {
                Image(uiImage: ui).resizable().scaledToFill().frame(width: 64, height: 86).clipped()
            } else {
                NoctTheme.surface.frame(width: 64, height: 86)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .center, endPoint: .bottom)
            Text(shortAgo(m.timestamp)).font(.noct(9, .bold)).foregroundColor(.white).padding(5)
        }
        .frame(width: 64, height: 86)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(noctRing, lineWidth: 2))
    }

    private func shortAgo(_ d: Date) -> String {
        let m = max(0, Int(Date().timeIntervalSince(d) / 60))
        if m < 60 { return String(localized: "\(max(1, m))m") }
        return String(localized: "\(m / 60)h")
    }

    // Mekânın yanındaysan: "Buradayım"
    private var checkInRow: some View {
        Button(action: { checkInMsg = manager.manualCheckIn(spot); HapticManager.shared.simpleSuccess() }) {
            HStack(spacing: 10) {
                Image(systemName: "mappin.and.ellipse").font(.system(size: 15, weight: .semibold))
                    .frame(width: 36, height: 36).background(Color.green.opacity(0.35), in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("I'm here · Check in").font(.subheadline).bold()
                    Text(checkInMsg ?? String(localized: "Then leave a moment through your own eyes")).font(.caption2).opacity(0.7)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).opacity(0.6)
            }
            .foregroundColor(.white).padding(10)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.buttonStyle(.plain)
    }

    private var shareFirst: some View {
        Button(action: onShare) {
            HStack(spacing: 10) {
                Image(systemName: "camera.fill").font(.system(size: 15, weight: .semibold))
                    .frame(width: 36, height: 36).background(TonightStyle.grad, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("Leave the first moment here").font(.subheadline).bold()
                    Text("Through your own eyes · on the map for 24h").font(.caption2).opacity(0.7)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption).opacity(0.6)
            }
            .foregroundColor(.white).padding(10)
            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }.buttonStyle(.plain)
    }

    private func eventRow(_ e: NoctEvent) -> some View {
        let live = e.startTime <= Date()
        return HStack(spacing: 10) {
            Image(systemName: live ? "waveform" : "music.note").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                .frame(width: 30, height: 30).background(live ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.12)), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title).font(.subheadline).bold().foregroundColor(.white).lineLimit(1)
                Text(live ? String(localized: "Now") : e.startTime.formatted(date: .omitted, time: .shortened))
                    .font(.caption2).foregroundColor(live ? TonightStyle.hot : .white.opacity(0.6))
            }
            Spacer()
        }
    }

    private var actions: some View {
        HStack(spacing: 8) {
            Button(action: onOpen) {
                HStack(spacing: 6) { Text("View venue").bold(); Image(systemName: "arrow.up.right") }
                    .font(.subheadline).foregroundColor(.white)
                    .frame(maxWidth: .infinity).frame(height: 44)
                    .background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain)
            if !manager.isGuest {
                let following = manager.isFollowing(spot.id)
                Button(action: { HapticManager.shared.lightImpact(); manager.toggleFollow(spot.id) }) {
                    Image(systemName: following ? "checkmark" : "plus")
                        .font(.noct(16, .semibold)).foregroundColor(.white)
                        .frame(width: 44, height: 44)
                        .background(following ? AnyShapeStyle(TonightStyle.lilac.opacity(0.45)) : AnyShapeStyle(Color.white.opacity(0.12)), in: Circle())
                }.buttonStyle(.plain)
            }
        }
    }
}

// MARK: - YER ARAMA (şehir / ilçe / mahalle) — Apple Haritalar önerileri
final class PlaceSearchModel: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()

    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = .address   // sadece yer adları (mahalle, ilçe, şehir); mekânlar bizim listemizden
        // Varsayılan: Türkiye
        completer.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 39.0, longitude: 35.2),
                                              span: MKCoordinateSpan(latitudeDelta: 12, longitudeDelta: 20))
    }

    func update(_ q: String, near: CLLocationCoordinate2D?) {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { completer.cancel(); results = []; return }
        if let n = near {
            // Önce yakındaki yerler öne çıksın (ama uzaktakiler de gelir)
            completer.region = MKCoordinateRegion(center: n, span: MKCoordinateSpan(latitudeDelta: 3, longitudeDelta: 3))
        }
        completer.queryFragment = t
    }

    nonisolated func completerDidUpdateResults(_ c: MKLocalSearchCompleter) {
        let r = Array(c.results.prefix(5))
        MainActor.assumeIsolated { self.results = r }
    }
    nonisolated func completer(_ c: MKLocalSearchCompleter, didFailWithError error: Error) {
        MainActor.assumeIsolated { self.results = [] }
    }

    /// Seçilen yerin kapsadığı alan
    func region(for c: MKLocalSearchCompletion) async -> MKCoordinateRegion? {
        let res = try? await MKLocalSearch(request: MKLocalSearch.Request(completion: c)).start()
        guard let res = res else { return nil }
        if let item = res.mapItems.first, res.boundingRegion.span.latitudeDelta < 0.0005 {
            return MKCoordinateRegion(center: item.placemark.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02))
        }
        return res.boundingRegion
    }
}

// MARK: - CHECK-IN: konumuma en yakın mekânlar (sadece yanındaysan)
struct CheckInSheet: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var msg: String?

    var body: some View {
        NavigationStack {
            let list = manager.nearbyVenues()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Which venue are you at?").font(.noct(22, .black)).foregroundColor(NoctTheme.text)
                    Text("Closest to you first. You can only check in where you are.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        .padding(.bottom, 6)
                    if list.isEmpty {
                        Text("No venues right next to you.").font(.subheadline).foregroundColor(NoctTheme.secondaryText).padding(.top, 20)
                    }
                    ForEach(Array(list.prefix(6).enumerated()), id: \.element.spot.id) { i, item in
                        Button(action: {
                            let r = manager.manualCheckIn(item.spot)
                            if manager.currentVenueId == item.spot.id { HapticManager.shared.simpleSuccess(); dismiss() } else { msg = r }
                        }) {
                            HStack(spacing: 12) {
                                ProfileCircle(imgBase64: item.spot.img, size: 46, fallbackIcon: "building.2.fill")
                                    .overlay(Circle().stroke(i == 0 ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.clear), lineWidth: 2))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.spot.name).font(.headline).foregroundColor(NoctTheme.text).lineLimit(1)
                                    Text(item.spot.displayType).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                                }
                                Spacer()
                                VStack(alignment: .trailing, spacing: 2) {
                                    if i == 0 { Text("Closest").font(.noct(10, .heavy)).foregroundColor(.green) }
                                    Text("\(Int(item.distance)) m").font(.caption).bold().foregroundColor(NoctTheme.secondaryText)
                                }
                            }
                            .padding(12)
                            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }.buttonStyle(.plain)
                    }
                    if let m = msg { Text(m).font(.caption).foregroundColor(.orange) }
                }
                .padding()
            }
            .background(NoctTheme.bg)
        }
    }
}
