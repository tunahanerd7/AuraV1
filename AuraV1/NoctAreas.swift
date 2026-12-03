import SwiftUI

// MARK: - SEMT SEÇİMİ (gece nerede çıkıyorsun?)
// Kayıt "İl|İlçe" (ör. "İstanbul|Kadıköy") ya da tüm şehir için "İl|*".

enum NoctAreas {
    /// Veritabanında henüz mekân yokken de seçilebilsin diye popüler gece semtleri
    static let fallback: [String: [String]] = [
        "İstanbul": ["Beşiktaş", "Beyoğlu", "Kadıköy", "Şişli", "Sarıyer", "Üsküdar", "Bakırköy", "Ataşehir", "Fatih"],
        "Ankara": ["Çankaya", "Yenimahalle", "Gölbaşı"],
        "İzmir": ["Konak", "Karşıyaka", "Bornova", "Çeşme", "Urla"],
        "Muğla": ["Bodrum", "Fethiye", "Marmaris", "Ula", "Datça"],
        "Antalya": ["Muratpaşa", "Konyaaltı", "Kaş", "Alanya"],
    ]

    /// Şehir → semtler (mekânlardan + yedek liste), şehirler mekân sayısına göre
    @MainActor
    static func options(_ manager: NoctManager) -> [(city: String, districts: [String])] {
        var map: [String: Set<String>] = [:]
        var count: [String: Int] = [:]
        for s in manager.activeHotspots where !s.areaProvince.isEmpty {
            map[s.areaProvince, default: []].insert(s.areaDistrict)
            count[s.areaProvince, default: 0] += 1
        }
        for (c, ds) in fallback { map[c, default: []].formUnion(ds) }
        // Henüz yüklenmemiş şehirler de listede olsun (worker'ın yazdığı şehir dizini)
        for (c, n) in manager.venueIndexProvinces where !c.isEmpty {
            if map[c] == nil { map[c] = [] }
            count[c] = max(count[c] ?? 0, n)
        }
        return map.map { (city: $0.key, districts: $0.value.filter { !$0.isEmpty }.sorted()) }
            .sorted { (count[$0.city] ?? 0, $1.city) > (count[$1.city] ?? 0, $0.city) }
    }

    static func label(_ key: String) -> String {
        let p = key.split(separator: "|", maxSplits: 1).map(String.init)
        guard p.count == 2 else { return key }
        return p[1] == "*" ? p[0] : p[1]
    }
}

/// Şehir seç → semtleri işaretle (en fazla 6)
struct AreaPicker: View {
    @ObservedObject var manager: NoctManager
    @Binding var selected: Set<String>
    @State private var city: String?

    var body: some View {
        let opts = NoctAreas.options(manager)
        VStack(alignment: .leading, spacing: 14) {
            Text("CITY").font(.caption).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(opts, id: \.city) { o in
                        let has = selected.contains { $0.hasPrefix(o.city + "|") }
                        Button(action: { manager.loadVenueProvinces([o.city]); withAnimation { city = o.city } }) {
                            Text(o.city).font(.subheadline).bold()
                                .padding(.horizontal, 14).frame(height: 36)
                                .background(city == o.city ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: Capsule())
                                .foregroundColor(city == o.city ? .white : NoctTheme.text)
                                .overlay(alignment: .topTrailing) {
                                    if has && city != o.city { Circle().fill(NoctTheme.accent).frame(width: 8, height: 8).offset(x: -2, y: 2) }
                                }
                        }.buttonStyle(.plain)
                    }
                }
            }
            if let c = city, let o = opts.first(where: { $0.city == c }) {
                Text("WHERE DO YOU GO IN \(c.uppercased())?").font(.caption).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
                NoctFlowLayout {
                    chip("\(c)|*", String(localized: "All of \(c)"))
                    ForEach(o.districts, id: \.self) { d in chip("\(c)|\(d)", d) }
                }
            }
            if !selected.isEmpty {
                Text("\(selected.count)/6 · \(selected.sorted().map(NoctAreas.label).joined(separator: ", "))")
                    .font(.caption).foregroundColor(TonightStyle.lilac)
            }
        }
        .onAppear {
            if city == nil {
                city = selected.first.map { String($0.split(separator: "|").first ?? "") } ?? opts.first?.city
            }
            if let c = city { manager.loadVenueProvinces([c]) }
        }
    }

    private func chip(_ key: String, _ text: String) -> some View {
        Button(action: {
            if selected.contains(key) { selected.remove(key) }
            else if selected.count < 6 { selected.insert(key) }
            HapticManager.shared.lightImpact()
        }) { InterestChip(text: text, selected: selected.contains(key)) }
        .buttonStyle(.plain)
    }
}

/// Profil → "Semtlerin" ekranı (değişiklik anında kaydedilir)
struct AreaSettingsView: View {
    @ObservedObject var manager: NoctManager
    @State private var selected: Set<String> = []
    @State private var loaded = false
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("We'll show you events in these areas first.").font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                AreaPicker(manager: manager, selected: $selected)
            }.padding()
        }
        .background(NoctTheme.bg)
        .navigationTitle("Your areas").navigationBarTitleDisplayMode(.inline)
        .onAppear { if !loaded { selected = Set(manager.currentUser?.areas ?? []); loaded = true } }
        .onChange(of: selected) { _, v in if loaded { manager.updateAreas(v.sorted()) } }
    }
}
