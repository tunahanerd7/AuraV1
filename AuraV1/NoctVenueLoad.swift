import Foundation
import CoreLocation
import MapKit
import FirebaseFirestore

// MARK: - MEKÂNLARI BÖLGEYE GÖRE YÜKLEME
// Eskiden uygulama açılınca TÜM mekânlar (logolarıyla) her telefona iniyordu. Artık:
//  • Konumun çevresi (~260 km) ve haritada baktığın bölge, 2°'lik hücreler hâlinde ("cell" alanı) yüklenir
//  • Konum yoksa seçtiğin semtlerin şehirleri (yoksa en çok mekânı olan şehir) yüklenir
//  • Ekibinde olduğun / davet edildiğin, takip ettiğin ve arkadaşlarının bulunduğu mekânlar her zaman yüklenir
//  • Aramada yüklü olmayan mekânlar ada göre (nameLower) sunucuda aranır
// "cell" ve "nameLower" alanlarını worker saatte bir doldurur ve meta/venueIndex kaydını yazar.
// meta/venueIndex.cellsReady true olmadan (worker henüz çalışmadıysa) eski yöntemle hepsi yüklenir.

enum NoctVenueCell {
    static let size = 2.0
    static func id(lat: Double, lon: Double) -> String {
        "c\(Int(floor(lat / size)))_\(Int(floor(lon / size)))"
    }
    /// Kutuyu kaplayan hücreler (en fazla `limit`; fazlaysa boş döner: çok uzaktan bakılıyor)
    static func cells(minLat: Double, maxLat: Double, minLon: Double, maxLon: Double, limit: Int = 40) -> [String] {
        let a = Int(floor(max(-90, minLat) / size)), b = Int(floor(min(89.999, maxLat) / size))
        let c = Int(floor(max(-180, minLon) / size)), d = Int(floor(min(179.999, maxLon) / size))
        guard a <= b, c <= d, (b - a + 1) * (d - c + 1) <= limit else { return [] }
        var out: [String] = []
        for y in a...b { for x in c...d { out.append("c\(y)_\(x)") } }
        return out
    }
    static func around(_ c: CLLocationCoordinate2D, km: Double) -> [String] {
        let dLat = km / 111.0
        let dLon = km / max(20, 111.0 * cos(c.latitude * .pi / 180))
        return cells(minLat: c.latitude - dLat, maxLat: c.latitude + dLat, minLon: c.longitude - dLon, maxLon: c.longitude + dLon)
    }
    static func nameKey(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(with: Locale(identifier: "tr_TR"))
    }
}

enum NoctVenueLoadMode { case notStarted, deciding, full, regional }

extension NoctManager {
    func fetchGlobalMapData() {
        listenToCreators()
        guard venueLoadMode == .notStarted else { return }
        venueLoadMode = .deciding
        Task { [weak self] in
            guard let self else { return }
            let idx = try? await self.db.collection("meta").document("venueIndex").getDocument()
            let data = idx?.data() ?? [:]
            self.venueIndexProvinces = (data["provinces"] as? [String: Any] ?? [:]).compactMapValues { ($0 as? NSNumber)?.intValue }
            guard data["cellsReady"] as? Bool == true else { self.startFullVenueListener(); return }
            self.venueLoadMode = .regional
            self.listenMyTeamVenues()
            self.ensureVenuesLoaded(self.currentUser?.followedVenues ?? [])
            if let l = self.userLocation {
                self.loadVenuesAround(l.coordinate)
            } else {
                self.loadFallbackProvinces()
                // Konum biraz sonra gelirse çevresi de yüklenir (updateUserLocation)
            }
        }
    }

    /// Eski yöntem: bütün koleksiyon (worker henüz hücreleri doldurmadıysa)
    private func startFullVenueListener() {
        venueLoadMode = .full
        addVenueListener(key: "all", query: db.collection("businesses"))
    }

    /// Konumun ya da haritanın merkezinin çevresindeki hücreler
    func loadVenuesAround(_ c: CLLocationCoordinate2D, km: Double = 260) {
        guard venueLoadMode == .regional else { return }
        loadVenueCells(NoctVenueCell.around(c, km: km))
    }

    /// Haritada bakılan bölge (çok uzaklaştırılmışsa yüklenmez; şehir baloncukları yüklenenlerden çizilir)
    func loadVenuesForMap(region r: MKCoordinateRegion) {
        guard venueLoadMode == .regional, r.span.latitudeDelta <= 8 else { return }
        let pad = 0.25
        loadVenueCells(NoctVenueCell.cells(minLat: r.center.latitude - r.span.latitudeDelta * (0.5 + pad),
                                           maxLat: r.center.latitude + r.span.latitudeDelta * (0.5 + pad),
                                           minLon: r.center.longitude - r.span.longitudeDelta * (0.5 + pad),
                                           maxLon: r.center.longitude + r.span.longitudeDelta * (0.5 + pad)))
    }

    private func loadVenueCells(_ cells: [String]) {
        let new = cells.filter { !loadedVenueCells.contains($0) }
        guard !new.isEmpty else { return }
        loadedVenueCells.formUnion(new)
        for chunk in stride(from: 0, to: new.count, by: 30).map({ Array(new[$0..<min($0 + 30, new.count)]) }) {
            addVenueListener(key: "cells:" + chunk.joined(separator: ","), query: db.collection("businesses").whereField("cell", in: chunk))
        }
    }

    /// Konum izni yoksa: semtlerimin şehirleri, o da yoksa en çok mekânı olan şehir
    private func loadFallbackProvinces() {
        var ps = Array(Set((currentUser?.areas ?? []).compactMap { $0.split(separator: "|").first.map(String.init) }))
        if ps.isEmpty, let top = venueIndexProvinces.max(by: { $0.value < $1.value })?.key { ps = [top] }
        loadVenueProvinces(ps)
    }

    /// Belirli şehirlerin tüm mekânları (şehir seçicide bir şehre bakınca)
    func loadVenueProvinces(_ provinces: [String]) {
        guard venueLoadMode == .regional else { return }
        let new = provinces.filter { !$0.isEmpty && !loadedVenueProvinces.contains($0) }
        guard !new.isEmpty else { return }
        loadedVenueProvinces.formUnion(new)
        for chunk in stride(from: 0, to: new.count, by: 10).map({ Array(new[$0..<min($0 + 10, new.count)]) }) {
            addVenueListener(key: "prov:" + chunk.joined(separator: ","), query: db.collection("businesses").whereField("province", in: chunk))
        }
    }

    /// Ekibinde olduğum ya da davet edildiğim mekânlar (nerede olursa olsun)
    private func listenMyTeamVenues() {
        guard let uid = currentUser?.id else { return }
        let roles = ["owner", "manager", "events", "staff"]
        let col = db.collection("businesses")
        addVenueListener(key: "team:owner", query: col.whereField("ownerId", isEqualTo: uid))
        addVenueListener(key: "team:member", query: col.whereField(FieldPath(["team", uid]), in: roles))
        addVenueListener(key: "team:invite", query: col.whereField(FieldPath(["teamInvites", uid]), in: roles))
    }

    /// Kimliğiyle istenen mekânlar (takip edilen, arkadaşın bulunduğu, bağlantıdan açılan…). Yüklüyse bir şey yapmaz.
    func ensureVenuesLoaded(_ ids: [String]) {
        guard venueLoadMode == .regional else { return }
        let have = Set(venueSources.values.flatMap { $0.keys })
        let need = Array(Set(ids.filter { !$0.isEmpty && !have.contains($0) && !requestedVenueIds.contains($0) }))
        guard !need.isEmpty else { return }
        requestedVenueIds.formUnion(need)
        for chunk in stride(from: 0, to: need.count, by: 30).map({ Array(need[$0..<min($0 + 30, need.count)]) }) {
            addVenueListener(key: "ids:" + chunk.joined(separator: ","),
                             query: db.collection("businesses").whereField(FieldPath.documentID(), in: chunk))
        }
    }

    /// Yüklü olmayan mekânları adla ara (ad başı eşleşmesi). Bulunanlar haritaya da eklenir.
    func searchVenuesOnServer(_ query: String) async {
        guard venueLoadMode == .regional else { return }
        let q = NoctVenueCell.nameKey(query)
        guard q.count >= 2 else { return }
        guard let s = try? await db.collection("businesses")
            .whereField("nameLower", isGreaterThanOrEqualTo: q)
            .whereField("nameLower", isLessThan: q + "\u{f8ff}")
            .limit(to: 20).getDocuments() else { return }
        var found = venueSources["search"] ?? [:]
        for d in s.documents { found[d.documentID] = d.data() }
        if found.count > 120 { found = Dictionary(uniqueKeysWithValues: found.prefix(120).map { ($0.key, $0.value) }) }
        venueSources["search"] = found
        rebuildVenues()
    }

    /// Tek tek eklenen mekân (ör. haritadaki yerin Noct'a kaydedilmesi)
    func rememberVenue(id: String, data: [String: Any]) {
        venueSources["extra", default: [:]][id] = data
        rebuildVenues()
    }

    private func addVenueListener(key: String, query: Query) {
        guard venueListeners[key] == nil else { return }
        venueListeners[key] = query.addSnapshotListener { [weak self] snap, _ in
            guard let docs = snap?.documents else { return }
            let raw = Dictionary(docs.map { ($0.documentID, $0.data()) }, uniquingKeysWith: { a, _ in a })
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.venueSources[key] = raw
                self.rebuildVenues()
            }
        }
    }

    /// Çıkışta / hesap değişince
    func stopVenueListeners() {
        for l in venueListeners.values { l.remove() }
        venueListeners = [:]; venueSources = [:]
        loadedVenueCells = []; loadedVenueProvinces = []; requestedVenueIds = []
        venueLoadMode = .notStarted
    }

    /// Tüm kaynakları birleştirip çöz (arka planda). Art arda gelen güncellemeler tek seferde işlenir.
    private func rebuildVenues() {
        venueRebuildToken += 1
        let token = venueRebuildToken
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self, token == self.venueRebuildToken else { return }
            var merged: [String: [String: Any]] = [:]
            for docs in self.venueSources.values { merged.merge(docs) { a, _ in a } }
            let raw = NoctRawDocs(items: Array(merged.values))
            let result = await Task.detached(priority: .userInitiated) { () -> NoctDecodedVenues in
                let decoder = Firestore.Decoder()
                var bizs: [BusinessProfile] = []
                var spots: [NoctSpot] = []
                for d in raw.items {
                    if let biz = try? decoder.decode(BusinessProfile.self, from: d) { bizs.append(biz); spots.append(NoctSpot(fromBusiness: biz)) }
                    else if let s = try? decoder.decode(NoctSpot.self, from: d) { spots.append(s) }
                }
                return NoctDecodedVenues(bizs: bizs, spots: spots)
            }.value
            guard token == self.venueRebuildToken else { return }
            self.applyDecodedVenues(result)
        }
    }
}
