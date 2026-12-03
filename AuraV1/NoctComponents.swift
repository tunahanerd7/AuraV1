import SwiftUI
import Combine
import PhotosUI
import CoreLocation

// MARK: - TEMEL UI BİLEŞENLERİ

/// Aynı fotoğrafın her ekran çiziminde yeniden çözülmesini önler
final class NoctImageCache {
    static let shared = NoctImageCache()
    private let cache = NSCache<NSString, UIImage>()
    
    init() { cache.totalCostLimit = 120 * 1024 * 1024 }
    
    /// Hızlı anahtar: utf8.count anında hesaplanır (count ise metni baştan sona sayar)
    private func baseKey(_ base64: String) -> String {
        let u = base64.utf8
        return "\(u.count)-\(String(decoding: u.prefix(48), as: UTF8.self))-\(String(decoding: u.suffix(48), as: UTF8.self))"
    }
    
    /// Tam boy (akışta tam ekran gösterim için)
    func image(for base64: String) -> UIImage? {
        let key = NSString(string: baseKey(base64))
        if let hit = cache.object(forKey: key) { return hit }
        guard let d = Data(base64Encoded: base64), let ui = UIImage(data: d) else { return nil }
        let decoded = ui.preparingForDisplay() ?? ui
        cache.setObject(decoded, forKey: key, cost: Int(decoded.size.width * decoded.size.height * decoded.scale * decoded.scale * 4))
        return decoded
    }
    
    /// Küçük gösterim için küçültülmüş kopya (yuvarlak profil resimleri, harita baloncukları)
    func thumbnail(for base64: String, side: CGFloat) -> UIImage? {
        let bucket: CGFloat = side * 3 <= 160 ? 160 : (side * 3 <= 320 ? 320 : 640)
        let key = NSString(string: "\(baseKey(base64))-t\(Int(bucket))")
        if let hit = cache.object(forKey: key) { return hit }
        guard let d = Data(base64Encoded: base64), let ui = UIImage(data: d) else { return nil }
        let w = ui.size.width * ui.scale, h = ui.size.height * ui.scale
        let m = max(w, h)
        var out = ui
        if m > bucket * 1.2, let t = ui.preparingThumbnail(of: CGSize(width: w * bucket / m, height: h * bucket / m)) {
            out = t
        } else if let p = ui.preparingForDisplay() {
            out = p
        }
        cache.setObject(out, forKey: key, cost: Int(out.size.width * out.size.height * out.scale * out.scale * 4))
        return out
    }
}

struct ProfileCircle: View {
    let imgBase64: String
    let size: CGFloat
    let fallbackIcon: String
    
    var body: some View {
        if !imgBase64.isEmpty, let ui = NoctImageCache.shared.thumbnail(for: imgBase64, side: size) {
            Image(uiImage: ui)
                .resizable()
                .scaledToFill()
                .frame(width: size, height: size)
                .clipShape(Circle())
        } else {
            Circle()
                .fill(NoctTheme.surface)
                .frame(width: size, height: size)
                .overlay(
                    Image(systemName: fallbackIcon)
                        .resizable()
                        .scaledToFit()
                        .frame(width: size * 0.5)
                        .foregroundColor(NoctTheme.secondaryText)
                )
        }
    }
}

struct LockedBox: View {
    let icon: String
    let text: String
    
    var body: some View {
        VStack {
            Image(systemName: icon)
            Text(noctLoc(text)).font(.caption).bold()
        }
        .foregroundColor(NoctTheme.secondaryText)
        .frame(maxWidth: .infinity)
        .frame(height: 100)
        .background(NoctTheme.secondaryBackground)
        .cornerRadius(15)
    }
}

struct NoctMarker: View {
    let spot: NoctSpot
    let isSelected: Bool
    
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle()
                    .fill(isSelected ? NoctTheme.accent : NoctTheme.surface)
                    .frame(width: isSelected ? 60 : 46, height: isSelected ? 60 : 46)
                Circle()
                    .fill(NoctTheme.bg)
                    .frame(width: isSelected ? 54 : 42, height: isSelected ? 54 : 42)
                ProfileCircle(imgBase64: spot.img, size: isSelected ? 48 : 38, fallbackIcon: "building.2.fill")
                // Şu an etkinlik varsa kırmızı "canlı" noktası
                if spot.events.liveEvent != nil {
                    Circle().fill(Color.red).frame(width: 14, height: 14)
                        .overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                        .offset(x: isSelected ? 22 : 17, y: isSelected ? -22 : -17)
                }
            }
            .animation(.spring(response: 0.4, dampingFraction: 0.6), value: isSelected)
            
            Image(systemName: "triangle.fill")
                .resizable()
                .frame(width: 10, height: 8)
                .foregroundColor(isSelected ? NoctTheme.accent : NoctTheme.surface)
                .rotationEffect(.degrees(180))
                .offset(y: -4)
        }
        .scaleEffect(isSelected ? 1.1 : 1.0)
    }
}

struct AccountCard: View {
    let title: String
    let name: String
    let img: String
    let isSelected: Bool
    
    var body: some View {
        VStack(alignment: .leading) {
            HStack {
                Text(noctLoc(title))
                    .font(.noct(8, .bold))
                    .foregroundColor(isSelected ? NoctTheme.bg.opacity(0.8) : NoctTheme.secondaryText)
                Spacer()
                Circle()
                    .fill(isSelected ? Color.green : NoctTheme.surface)
                    .frame(width: 6)
            }
            Spacer()
            ProfileCircle(imgBase64: img, size: 40, fallbackIcon: "person.fill")
            Text(name)
                .font(.caption)
                .bold()
                .foregroundColor(isSelected ? NoctTheme.bg : NoctTheme.text)
                .lineLimit(1)
        }
        .padding(12)
        .frame(width: 110, height: 130)
        .background(isSelected ? NoctTheme.text : NoctTheme.surface)
        .cornerRadius(15)
        .shadow(color: NoctTheme.shadow, radius: 5)
        .scaleEffect(isSelected ? 1.05 : 1.0)
    }
}

struct StatCard: View {
    let val: String
    let title: String
    let icon: String
    
    var body: some View {
        VStack {
            Image(systemName: icon).foregroundColor(NoctTheme.text)
            Text(val).font(.title2).bold().foregroundColor(NoctTheme.text)
            Text(noctLoc(title)).font(.caption).bold().foregroundColor(NoctTheme.secondaryText)
        }
        .frame(maxWidth: .infinity)
        .padding()
        .background(NoctTheme.surface)
        .cornerRadius(15)
        .shadow(color: NoctTheme.shadow, radius: 5)
    }
}

struct MatchOverlayView: View {
    let name: String
    var dismiss: () -> Void
    
    var body: some View {
        ZStack {
            NoctTheme.bg.opacity(0.95).ignoresSafeArea()
            VStack(spacing: 30) {
                Image(systemName: "heart.fill")
                    .font(.noct(100, .regular))
                    .foregroundColor(NoctTheme.accent)
                Text("MATCH!")
                    .font(.largeTitle.bold())
                    .foregroundColor(NoctTheme.text)
                Text("With \(name)")
                    .font(.title3)
                    .foregroundColor(NoctTheme.text)
                Button("Great") { dismiss() }
                    .bold()
                    .padding()
                    .frame(width: 200)
                    .background(NoctTheme.text)
                    .foregroundColor(NoctTheme.bg)
                    .cornerRadius(20)
            }
        }
    }
}

struct NearSpotsListView: View {
    var manager: NoctManager? = nil
    var spots: [NoctSpot]
    @Binding var selectedSpot: NoctSpot?
    @Binding var isShown: Bool
    @State private var filter = 0   // 0 hepsi, 1 mekânlar, 2 kamuya açık alanlar

    private func isPlace(_ s: NoctSpot) -> Bool { s.isPublic }
    private func featured(_ s: NoctSpot) -> Bool { s.isFeaturedVenue || s.hasFeaturedEvent }
    private var filtered: [NoctSpot] {
        switch filter {
        case 1: return spots.filter { !isPlace($0) }
        case 2: return spots.filter { isPlace($0) }
        default: return spots
        }
    }
    /// Öne çıkanlar ayrı; geri kalanı: şu an etkinlik → bu hafta canlı → açık → yakınlık
    private var featuredList: [NoctSpot] { filtered.filter(featured).sorted { (distance($0) ?? .greatestFiniteMagnitude) < (distance($1) ?? .greatestFiniteMagnitude) } }
    private var rest: [NoctSpot] {
        filtered.filter { !featured($0) }.sorted { a, b in
            let la = a.events.liveEvent != nil, lb = b.events.liveEvent != nil
            if la != lb { return la }
            if a.heat != b.heat { return a.heat > b.heat }
            let oa = a.details.openStatus()?.isOpen == true, ob = b.details.openStatus()?.isOpen == true
            if oa != ob { return oa }
            return (distance(a) ?? .greatestFiniteMagnitude) < (distance(b) ?? .greatestFiniteMagnitude)
        }
    }
    private func distance(_ s: NoctSpot) -> Double? {
        guard let l = manager?.userLocation else { return nil }
        return l.distance(from: CLLocation(latitude: s.lat, longitude: s.lon))
    }
    private func distanceText(_ s: NoctSpot) -> String? {
        guard let d = distance(s) else { return nil }
        return d < 1000 ? String(localized: "\(Int(d)) m") : String(format: "%.1f km", d / 1000)
    }
    private func icon(_ s: NoctSpot) -> String { s.isPublic ? noctPublicTypeIcon(s.type) : "building.2.fill" }

    var body: some View {
        let venues = spots.filter { !isPlace($0) }.count, places = spots.count - venues
        NoctPage(title: "Venues in this area",
                 subtitle: places > 0 ? String(localized: "\(venues) venues · \(places) public places") : String(localized: "\(spots.count) venues"),
                 onClose: { isShown = false }) {
            if venues > 0 && places > 0 {
                HStack(spacing: 8) {
                    NoctChip(text: String(localized: "All"), on: filter == 0) { withAnimation { filter = 0 } }
                    NoctChip(text: String(localized: "Venues"), icon: "building.2.fill", on: filter == 1) { withAnimation { filter = 1 } }
                    NoctChip(text: String(localized: "Public places"), icon: "building.columns.fill", on: filter == 2) { withAnimation { filter = 2 } }
                }
            }
            if filtered.isEmpty {
                NoctListSection { NoctEmptyState(icon: "map", title: "No venues here yet", text: "Zoom out or move the map to see more.") }
            }
            // Öne çıkanlar: büyük kart + öne çıkan efekti
            if !featuredList.isEmpty {
                VStack(spacing: 12) {
                    ForEach(featuredList) { s in
                        Button(action: { selectedSpot = s; isShown = false }) { bigCard(s) }.buttonStyle(.plain)
                    }
                }
            }
            if !rest.isEmpty {
                VStack(spacing: 10) {
                    ForEach(rest) { s in
                        Button(action: { selectedSpot = s; isShown = false }) { card(s) }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func thumb(_ s: NoctSpot, size: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
        return Group {
            if let ui = NoctImageCache.shared.thumbnail(for: s.img, side: size * 2) {
                Image(uiImage: ui).resizable().scaledToFill()
            } else {
                ZStack {
                    LinearGradient(colors: [Color(red: 0.24, green: 0.2, blue: 0.36), Color(red: 0.14, green: 0.12, blue: 0.22)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    Image(systemName: icon(s)).font(.system(size: size * 0.36, weight: .semibold)).foregroundColor(.white.opacity(0.85))
                }
            }
        }
        .frame(width: size, height: size).clipShape(shape)
        .overlay(shape.stroke(s.events.liveEvent != nil ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.08)), lineWidth: s.events.liveEvent != nil ? 2 : 1))
    }

    @ViewBuilder private func statusLine(_ s: NoctSpot) -> some View {
        if let e = s.events.liveEvent {
            HStack(spacing: 5) {
                Circle().fill(TonightStyle.hot).frame(width: 6, height: 6)
                Text("Now: \(e.title)").lineLimit(1)
            }.font(.caption).bold().foregroundColor(TonightStyle.hot)
        } else {
            HStack(spacing: 5) {
                if let st = s.details.openStatus() {
                    Circle().fill(st.isOpen ? Color.green : Color.white.opacity(0.35)).frame(width: 6, height: 6)
                    Text(st.text).lineLimit(1)
                    Text("·")
                }
                Text(s.displayType).lineLimit(1)
            }.font(.caption).foregroundColor(NoctTheme.secondaryText)
        }
    }

    private func distancePill(_ s: NoctSpot) -> some View {
        Group {
            if let d = distanceText(s) {
                Text(d).font(.noct(11, .bold)).monospacedDigit().foregroundColor(NoctTheme.text)
                    .padding(.horizontal, 8).frame(height: 24).background(Color.white.opacity(0.08), in: Capsule())
            }
        }
    }

    private func card(_ s: NoctSpot) -> some View {
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return HStack(spacing: 12) {
            thumb(s, size: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(s.name).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                statusLine(s)
                if let h = NoctHeat.label(s.heat) {
                    Text(h).font(.noct(10, .heavy)).foregroundColor(NoctHeat.warmColor)
                }
            }
            Spacer(minLength: 6)
            BrandSealStack(keys: ["venue:\(s.id)"], country: NoctCountry.code(lat: s.lat, lon: s.lon), size: .small)
            distancePill(s)
        }
        .padding(10)
        .background(NoctTheme.surface, in: shape)
        .overlay(shape.stroke(s.heat > 0 ? AnyShapeStyle(NoctHeat.warm) : AnyShapeStyle(Color.clear), lineWidth: 1.5))
        .contentShape(shape)
    }

    private func bigCard(_ s: NoctSpot) -> some View {
        let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)
        return VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottomLeading) {
                Group {
                    if let ui = NoctImageCache.shared.thumbnail(for: s.img, side: 400) {
                        Image(uiImage: ui).resizable().scaledToFill()
                    } else {
                        ZStack {
                            TonightStyle.grad.opacity(0.5)
                            Image(systemName: icon(s)).font(.system(size: 40, weight: .semibold)).foregroundColor(.white.opacity(0.8))
                        }
                    }
                }
                .frame(height: 130).frame(maxWidth: .infinity).clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom).frame(height: 130)
                    .overlay(alignment: .topTrailing) {
                        BrandSealStack(keys: ["venue:\(s.id)"], country: NoctCountry.code(lat: s.lat, lon: s.lon), size: .medium).padding(4)
                    }
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.name).font(.noct(19, .black)).foregroundColor(.white).lineLimit(1)
                        Text(s.displayType).font(.caption).foregroundColor(.white.opacity(0.8)).lineLimit(1)
                    }
                    Spacer()
                    distancePill(s)
                }.padding(12)
            }
            statusLine(s).padding(.horizontal, 12).padding(.vertical, 10)
        }
        .background(NoctTheme.surface)
        .clipShape(shape)
        .noctFeatured(shape, active: true, lineWidth: 2.5, sparkles: 24)
        .contentShape(shape)
    }
}
