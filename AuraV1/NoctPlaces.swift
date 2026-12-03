import SwiftUI
import Combine
import MapKit
import FirebaseAuth
import FirebaseFirestore

// MARK: - KAMUYA AÇIK ALANLAR: OPENSTREETMAP + WIKIDATA (dünya çapında, otomatik)
// Harita hangi bölgeye bakıyorsa oradaki stadyum, tiyatro, müze, meydan, plaj, AVM... OpenStreetMap'ten canlı gelir.
// Veritabanına yazılmaz (ücretsiz kota için); biri orada etkinlik önerince ya da sahiplenince kaydedilir.
// Fotoğraf: yer Wikidata'ya bağlıysa Wikimedia Commons'taki serbest lisanslı fotoğrafı (çekeni ve lisansıyla) gösterilir.
// Veri © OpenStreetMap katkıcıları (ODbL). Fotoğraflar Wikimedia Commons (her birinin kendi lisansı).

nonisolated enum NoctOSM {
    static let userAgent = "Noct/2.0 (iOS app; https://tunahanerd7.github.io/noct/)"

    /// OSM etiketleri → Noct türü (nil = alma)
    static func type(_ t: [String: String]) -> String? {
        let name = (t["name"] ?? "").lowercased()
        if t["leisure"] == "stadium" { return "Stadium" }
        if t["leisure"] == "sports_hall" { return name.contains("arena") ? "Arena" : "Sports Hall" }
        if let a = t["amenity"] {
            switch a {
            case "theatre":
                let tt = (t["theatre:type"] ?? "").lowercased(), genre = (t["theatre:genre"] ?? "").lowercased()
                if tt == "amphi" || tt == "open_air" { return t["historic"] != nil || name.contains("antik") || name.contains("ancient") ? "Ancient Theatre" : "Open-air Theatre" }
                if genre.contains("opera") || name.contains("opera") { return "Opera House" }
                if genre.contains("concert") || genre.contains("philharmonic") || name.contains("konser") || name.contains("concert") { return "Concert Hall" }
                return "Theatre Hall"
            case "concert_hall": return "Concert Hall"
            case "arts_centre": return "Culture Center"
            case "events_venue": return "Event Venue"
            case "exhibition_centre": return "Exhibition Center"
            case "conference_centre": return "Convention Center"
            default: break
            }
        }
        if t["tourism"] == "museum" { return "Museum" }
        if t["shop"] == "mall" { return "Shopping Mall" }
        if t["place"] == "square" { return "Square" }
        if t["leisure"] == "park", t["wikidata"] != nil { return "Park" }
        if t["natural"] == "beach" {
            let acc = (t["access"] ?? "").lowercased()
            return ["private", "no", "customers"].contains(acc) ? nil : "Public Beach"
        }
        if t["man_made"] == "pier" { return "Pier & Waterfront" }
        return nil
    }

    static func displayName(_ t: [String: String]) -> String? {
        let lang = Locale.current.language.languageCode?.identifier ?? "en"
        return t["name:\(lang)"] ?? t["name"]
    }

    static let query = """
    (
     nwr["leisure"="stadium"]["name"]({{bbox}});
     nwr["leisure"="sports_hall"]["name"]({{bbox}});
     nwr["amenity"~"^(theatre|concert_hall|arts_centre|events_venue|exhibition_centre|conference_centre)$"]["name"]({{bbox}});
     nwr["tourism"="museum"]["name"]({{bbox}});
     nwr["shop"="mall"]["name"]({{bbox}});
     nwr["place"="square"]["name"]({{bbox}});
     nwr["leisure"="park"]["name"]["wikidata"]({{bbox}});
     nwr["natural"="beach"]["name"]({{bbox}});
     nwr["man_made"="pier"]["name"]({{bbox}});
    );
    out center tags 400;
    """

    struct Element: Codable, Sendable {
        let type: String; let id: Int64
        let lat: Double?; let lon: Double?
        let center: Center?
        let tags: [String: String]?
        struct Center: Codable, Sendable { let lat: Double; let lon: Double }
        var ref: String { "osm_\(type.prefix(1))_\(id)" }
        var coord: (Double, Double)? { if let a = lat, let b = lon { return (a, b) }; return center.map { ($0.lat, $0.lon) } }
    }
    private struct Response: Decodable { let elements: [Element] }

    static let endpoints = ["https://overpass-api.de/api/interpreter", "https://overpass.private.coffee/api/interpreter",
                            "https://maps.mail.ru/osm/tools/overpass/api/interpreter", "https://overpass.kumi.systems/api/interpreter"]
    nonisolated(unsafe) static var lastError = ""   // admin teşhisi için
    nonisolated(unsafe) static var syncing = false

    /// Bir kutudaki yerler (önce önbellek)
    static func fetch(s: Double, w: Double, n: Double, e: Double) async -> [Element]? {
        let bbox = String(format: "%.4f,%.4f,%.4f,%.4f", s, w, n, e)
        let q = "[out:json][timeout:25];" + query.replacingOccurrences(of: "{{bbox}}", with: bbox)
        return await run(q)
    }
    /// Sorguyu tüm sunuculara aynı anda gönderir, ilk düzgün cevap kazanır (biri yavaş / meşgulse beklemeyiz)
    static func run(_ q: String) async -> [Element]? {
        let body = ("data=" + (q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")).data(using: .utf8)
        return await withTaskGroup(of: [Element]?.self) { group in
            for ep in NoctOSM.endpoints {
                group.addTask {
                    guard let url = URL(string: ep) else { return nil }
                    var req = URLRequest(url: url)
                    req.httpMethod = "POST"
                    req.setValue(NoctOSM.userAgent, forHTTPHeaderField: "User-Agent")
                    req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
                    req.httpBody = body
                    req.timeoutInterval = 25
                    do {
                        let (d, r) = try await URLSession.shared.data(for: req)
                        let code = (r as? HTTPURLResponse)?.statusCode ?? 0
                        guard code == 200 else { NoctOSM.lastError = "\(url.host ?? "") HTTP \(code)"; return nil }
                        do { return try JSONDecoder().decode(NoctOSM.Response.self, from: d).elements }
                        catch { NoctOSM.lastError = "\(url.host ?? ""): bad data"; return nil }
                    } catch { if !Task.isCancelled { NoctOSM.lastError = "\(url.host ?? ""): \(error.localizedDescription)" }; return nil }
                }
            }
            for await r in group { if let r = r { group.cancelAll(); NoctOSM.lastError = ""; return r } }
            return nil
        }
    }

    /// Noct sunucusundaki ortak önbellekten tek kare (başkası baktıysa anında gelir)
    static func fetchTile(_ key: String) async -> [Element]? {
        let k = key.replacingOccurrences(of: "t_", with: "")
        guard let url = URL(string: noctPushURL + "?tile=" + k) else { return nil }
        var req = URLRequest(url: url); req.timeoutInterval = 35
        guard let (d, r) = try? await URLSession.shared.data(for: req), (r as? HTTPURLResponse)?.statusCode == 200,
              let res = try? JSONDecoder().decode(Response.self, from: d) else { return nil }
        return res.elements
    }

    /// Sunucu OpenStreetMap'e ulaşamadıysa: telefonun aldığı kareyi ortak depoya gönder (başkaları anında alsın)
    static func uploadTile(_ key: String, _ els: [Element]) {
        struct Upload: Encodable { let type = "placesTile"; let ref: [String: String]; let elements: [Element] }
        guard let url = URL(string: noctPushURL), let user = Auth.auth().currentUser else { return }
        let k = key.replacingOccurrences(of: "t_", with: "")
        Task.detached(priority: .utility) {
            guard let tok = try? await user.getIDToken(), let body = try? JSONEncoder().encode(Upload(ref: ["tile": k], elements: els)) else { return }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"; req.httpBody = body; req.timeoutInterval = 20
            req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            _ = try? await URLSession.shared.data(for: req)
        }
    }

    /// Admin teşhisi: Beşiktaş'ta küçük bir sorgu, ham sonucu metin olarak döner. Önbelleği de temizler.
    static func diagnose() async -> String {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("noct-places", isDirectory: true)
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        await NoctPlaceCache.shared.clear()
        var lines: [String] = []
        let q = "[out:json][timeout:25];" + query.replacingOccurrences(of: "{{bbox}}", with: "41.03,28.98,41.06,29.02")
        let body = ("data=" + (q.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")).data(using: .utf8)
        for ep in endpoints {
            guard let url = URL(string: ep) else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"; req.httpBody = body; req.timeoutInterval = 25
            req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            let t0 = Date()
            do {
                let (d, r) = try await URLSession.shared.data(for: req)
                let code = (r as? HTTPURLResponse)?.statusCode ?? 0
                let secs = String(format: "%.1f", Date().timeIntervalSince(t0))
                if let res = try? JSONDecoder().decode(Response.self, from: d) {
                    let ok = res.elements.compactMap { spot(from: $0) }
                    lines.append("\(url.host ?? ""): \(code) · \(secs)s · \(res.elements.count) → \(ok.count) ✓ \(ok.prefix(3).map(\.name).joined(separator: ", "))")
                } else {
                    lines.append("\(url.host ?? ""): \(code) · \(secs)s · " + String(decoding: d.prefix(160), as: UTF8.self))
                }
            } catch { lines.append("\(url.host ?? ""): \(error.localizedDescription)") }
        }
        return lines.joined(separator: "\n")
    }

    static func spot(from el: Element) -> NoctSpot? {
        guard let t = el.tags, let kind = NoctOSM.type(t), let name = displayName(t), let c = el.coord else { return nil }
        var s = NoctSpot(id: el.ref, name: name, type: kind, lat: c.0, lon: c.1, visitors: 0, img: "", currentMusic: "",
                         instagram: "", tags: [kind], events: [])
        s.isPublic = true
        s.osmRef = el.ref
        s.wikidata = t["wikidata"]
        s.details.website = t["website"] ?? t["contact:website"] ?? ""
        s.details.phone = t["phone"] ?? t["contact:phone"] ?? ""
        s.details.address = [t["addr:street"].map { st in [st, t["addr:housenumber"]].compactMap { $0 }.joined(separator: " ") }, t["addr:district"], t["addr:city"]]
            .compactMap { $0 }.joined(separator: ", ")
        return s
    }
}

/// Yer listesi önbelleği: 0.1° karelere bölünür, 7 gün saklanır
actor NoctPlaceCache {
    static let shared = NoctPlaceCache()
    private var mem: [String: (Date, [NoctOSM.Element])] = [:]
    private let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("noct-places", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private struct Disk: Codable { let at: Date; let data: Data }

    func tile(_ key: String) -> [NoctOSM.Element]? {
        if let m = mem[key], Date().timeIntervalSince(m.0) < 7 * 86400 { return m.1 }
        let f = dir.appendingPathComponent(key + ".json")
        guard let d = try? Data(contentsOf: f), let disk = try? JSONDecoder().decode(Disk.self, from: d),
              Date().timeIntervalSince(disk.at) < 7 * 86400,
              let els = try? JSONDecoder().decode([NoctOSM.Element].self, from: disk.data) else { return nil }
        mem[key] = (disk.at, els)
        return els
    }
    func clear() { mem = [:] }
    func store(_ key: String, _ els: [NoctOSM.Element]) {
        mem[key] = (Date(), els)
        if let data = try? JSONEncoder().encode(els), let d = try? JSONEncoder().encode(Disk(at: Date(), data: data)) {
            try? d.write(to: dir.appendingPathComponent(key + ".json"))
        }
    }
}


// MARK: - Wikimedia fotoğrafı (doğru yer: OSM'deki Wikidata bağlantısından)
@MainActor
final class NoctPlacePhotos: ObservableObject {
    static let shared = NoctPlacePhotos()
    struct Photo: Codable { let base64: String; let credit: String }
    @Published private(set) var photos: [String: Photo] = [:]
    private var loading: Set<String> = []
    private var missing: Set<String> = []
    private let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("noct-place-photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    func photo(_ qid: String?) -> Photo? { qid.flatMap { photos[$0] } }
    /// Bu telefonda gösterilen fotoğrafların sahipleri ve lisansları
    var allCredits: [String] {
        var credits = Set(photos.values.map { $0.credit })
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for f in files where f.pathExtension == "json" {
                if let d = try? Data(contentsOf: f), let p = try? JSONDecoder().decode(Photo.self, from: d) { credits.insert(p.credit) }
            }
        }
        return credits.filter { !$0.isEmpty }.sorted()
    }

    func load(_ qid: String) async {
        guard qid.range(of: "^Q[0-9]{1,12}$", options: .regularExpression) != nil,
              photos[qid] == nil, !loading.contains(qid), !missing.contains(qid) else { return }
        let f = dir.appendingPathComponent(qid + ".json")
        if let d = try? Data(contentsOf: f), let p = try? JSONDecoder().decode(Photo.self, from: d) { photos[qid] = p; return }
        loading.insert(qid)
        defer { loading.remove(qid) }
        guard let p = await fetch(qid) else { missing.insert(qid); return }
        photos[qid] = p
        if let d = try? JSONEncoder().encode(p) { try? d.write(to: f) }
    }

    private func get(_ s: String) async -> Data? {
        guard let u = URL(string: s) else { return nil }
        var r = URLRequest(url: u); r.setValue(NoctOSM.userAgent, forHTTPHeaderField: "User-Agent"); r.timeoutInterval = 20
        guard let (d, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return d
    }

    private func fetch(_ qid: String) async -> Photo? {
        // 1) Wikidata: P18 (fotoğraf)
        guard let d = await get("https://www.wikidata.org/w/api.php?action=wbgetclaims&entity=\(qid)&property=P18&format=json"),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let claims = (j["claims"] as? [String: Any])?["P18"] as? [[String: Any]],
              let file = ((claims.first?["mainsnak"] as? [String: Any])?["datavalue"] as? [String: Any])?["value"] as? String else { return nil }
        // 2) Commons: küçük boy adresi + çeken kişi + lisans
        let title = "File:" + file
        var allowed = CharacterSet.urlQueryAllowed; allowed.remove(charactersIn: "&+=?#")
        guard let enc = title.addingPercentEncoding(withAllowedCharacters: allowed),
              let d2 = await get("https://commons.wikimedia.org/w/api.php?action=query&titles=\(enc)&prop=imageinfo&iiprop=url%7Cextmetadata&iiurlwidth=600&format=json"),
              let j2 = try? JSONSerialization.jsonObject(with: d2) as? [String: Any],
              let pages = (j2["query"] as? [String: Any])?["pages"] as? [String: Any],
              let info = ((pages.values.first as? [String: Any])?["imageinfo"] as? [[String: Any]])?.first,
              let thumb = info["thumburl"] as? String else { return nil }
        let meta = info["extmetadata"] as? [String: Any] ?? [:]
        func m(_ k: String) -> String { ((meta[k] as? [String: Any])?["value"] as? String ?? "").noctStrippingHTML }
        let artist = m("Artist"), license = m("LicenseShortName")
        // 3) İndir, küçült
        guard let img = await get(thumb), let ui = UIImage(data: img), let jpg = ui.noctJPEG(maxDimension: 600, maxBytes: 70_000) else { return nil }
        let credit = [artist.isEmpty ? nil : artist, license.isEmpty ? nil : license, "Wikimedia Commons"].compactMap { $0 }.joined(separator: " · ")
        return Photo(base64: jpg.base64EncodedString(), credit: credit)
    }
}

extension String {
    var noctStrippingHTML: String {
        replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&nbsp;", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - Yönetici + harita bağlantısı
extension NoctManager {
    /// Haritada bakılan bölgenin yerlerini getir (şehir yakınlığında; uzakta istek atılmaz)
    func loadPublicPlaces(region: MKCoordinateRegion) {
        guard region.span.latitudeDelta < 0.3 else { if !osmSpots.isEmpty { osmSpots = [] }; return }
        let step = 0.1
        let s = floor((region.center.latitude - region.span.latitudeDelta / 2) / step) * step
        let w = floor((region.center.longitude - region.span.longitudeDelta / 2) / step) * step
        let n = region.center.latitude + region.span.latitudeDelta / 2
        let e = region.center.longitude + region.span.longitudeDelta / 2
        var tiles: [(String, Double, Double)] = []
        var la = s
        while la < n && tiles.count < 9 {
            var lo = w
            while lo < e && tiles.count < 9 { tiles.append((String(format: "t_%.1f_%.1f", la, lo), la, lo)); lo += step }
            la += step
        }
        placeTask?.cancel()
        placeStatus = "…"
        placeTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            var all: [NoctOSM.Element] = []
            var missing: [(String, Double, Double)] = []
            for t in tiles {
                if let c = await NoctPlaceCache.shared.tile(t.0) { all += c } else { missing.append(t) }
            }
            if !all.isEmpty { self?.setOSMSpots(all) }
            if !missing.isEmpty {
                // 1) Ortak önbellek (Noct sunucusu): kareler 3'er 3'er, geldikçe göster
                var failed: [(String, Double, Double)] = []
                var i = 0
                while i < missing.count {
                    let batch = Array(missing[i..<min(i + 3, missing.count)]); i += 3
                    let got: [(String, [NoctOSM.Element]?)] = await withTaskGroup(of: (String, [NoctOSM.Element]?).self) { g in
                        for t in batch { g.addTask { (t.0, await NoctOSM.fetchTile(t.0)) } }
                        var out: [(String, [NoctOSM.Element]?)] = []
                        for await r in g { out.append(r) }
                        return out
                    }
                    if Task.isCancelled { return }
                    for (k, els) in got {
                        if let els = els { await NoctPlaceCache.shared.store(k, els); all += els }
                        else if let t = batch.first(where: { $0.0 == k }) { failed.append(t) }
                    }
                    self?.setOSMSpots(all)
                }
                // 2) Sunucu cevap vermediyse doğrudan OpenStreetMap
                if !failed.isEmpty {
                    let s0 = failed.map { $0.1 }.min()!, w0 = failed.map { $0.2 }.min()!
                    let n0 = failed.map { $0.1 }.max()! + step, e0 = failed.map { $0.2 }.max()! + step
                    if let fresh = await NoctOSM.fetch(s: s0, w: w0, n: n0, e: e0) {
                        for t in failed {
                            let part = fresh.filter { el in
                                guard let c = el.coord else { return false }
                                return c.0 >= t.1 && c.0 < t.1 + step && c.1 >= t.2 && c.1 < t.2 + step
                            }
                            await NoctPlaceCache.shared.store(t.0, part)
                            NoctOSM.uploadTile(t.0, part)
                            all += part
                        }
                    } else if all.isEmpty {
                        if !Task.isCancelled { self?.placeStatus = NoctOSM.lastError.isEmpty ? "?" : NoctOSM.lastError }
                        return
                    }
                }
            }
            guard let self = self, !Task.isCancelled else { return }
            self.setOSMSpots(all)
        }
    }

    /// Uygulama açılınca bulunduğum yerin çevresini (yaklaşık 30 km) arka planda hazırla: haritayı açınca hemen görünsün
    func prefetchPublicPlaces(around c: CLLocationCoordinate2D) {
        let step = 0.1
        let s0 = floor(c.latitude / step) * step - step, w0 = floor(c.longitude / step) * step - step
        var keys: [String] = []
        for i in 0..<3 { for j in 0..<3 { keys.append(String(format: "t_%.1f_%.1f", s0 + Double(i) * step, w0 + Double(j) * step)) } }
        Task.detached(priority: .utility) {
            var missing = false
            for k in keys {
                if await NoctPlaceCache.shared.tile(k) == nil { missing = true; break }
            }
            guard missing else { return }
            // Önce ortak önbellekten
            var allOK = true
            for k in keys where !k.isEmpty {
                if await NoctPlaceCache.shared.tile(k) != nil { continue }
                if let els = await NoctOSM.fetchTile(k) { await NoctPlaceCache.shared.store(k, els) } else { allOK = false }
            }
            guard !allOK, let fresh = await NoctOSM.fetch(s: s0, w: w0, n: s0 + 3 * step, e: w0 + 3 * step) else { return }
            for i in 0..<3 { for j in 0..<3 {
                let la = s0 + Double(i) * step, lo = w0 + Double(j) * step
                let part = fresh.filter { el in
                    guard let p = el.coord else { return false }
                    return p.0 >= la && p.0 < la + step && p.1 >= lo && p.1 < lo + step
                }
                let key = String(format: "t_%.1f_%.1f", la, lo)
                await NoctPlaceCache.shared.store(key, part)
                NoctOSM.uploadTile(key, part)
            } }
        }
    }

    private func setOSMSpots(_ els: [NoctOSM.Element]) {
        placeStatus = "\(els.count)"
        let saved = Set(activeHotspots.compactMap { $0.osmRef } + activeHotspots.map { $0.id })
        let hidden = Set(UserDefaults.standard.stringArray(forKey: "noct.hiddenPlaces") ?? [])
        var seen = Set<String>()
        var out: [NoctSpot] = []
        // Yakınlık kontrolü için sadece bu bölgedeki Noct mekânları
        let lats = els.compactMap { $0.coord?.0 }, lons = els.compactMap { $0.coord?.1 }
        let nearby: [CLLocation] = {
            guard let a = lats.min(), let b = lats.max(), let c = lons.min(), let d = lons.max() else { return [] }
            return activeHotspots.filter { $0.lat > a - 0.01 && $0.lat < b + 0.01 && $0.lon > c - 0.01 && $0.lon < d + 0.01 }
                .map { CLLocation(latitude: $0.lat, longitude: $0.lon) }
        }()
        for el in els {
            guard !seen.contains(el.ref), !saved.contains(el.ref), !hidden.contains(el.ref), var sp = NoctOSM.spot(from: el) else { continue }
            seen.insert(el.ref)
            // Noct'ta aynı yerde (60 m) zaten bir mekân varsa gösterme
            let here = CLLocation(latitude: sp.lat, longitude: sp.lon)
            if nearby.contains(where: { $0.distance(from: here) < 60 }) { continue }
            if let p = NoctPlacePhotos.shared.photo(sp.wikidata) { sp.img = p.base64; sp.photoCredit = p.credit }
            out.append(sp)
        }
        // Bilinenler (Wikidata'lı) önce, en fazla 250
        osmSpots = Array(out.sorted { ($0.wikidata != nil ? 0 : 1) < ($1.wikidata != nil ? 0 : 1) }.prefix(250))
        // Bölge listesini de güncelle
        if let r = lastMapRegion {
            let a = r.center.latitude - r.span.latitudeDelta / 2, b = r.center.latitude + r.span.latitudeDelta / 2
            let c = r.center.longitude - r.span.longitudeDelta / 2, d = r.center.longitude + r.span.longitudeDelta / 2
            visibleSpots = (activeHotspots + osmSpots).filter { $0.lat >= a && $0.lat <= b && $0.lon >= c && $0.lon <= d }
        }
        // Fotoğraflar (Wikidata bağlantısı olanlar; önbellekten ya da yavaş yavaş)
        let needPhoto = (osmSpots + activeHotspots.filter { $0.isPublic }).filter { $0.wikidata != nil && $0.img.isEmpty }.prefix(40)
        Task { [weak self] in
            for sp in needPhoto {
                guard let q = sp.wikidata else { continue }
                await NoctPlacePhotos.shared.load(q)
                self?.applyPlacePhoto(q)
            }
        }
    }

    /// Fotoğraf geldikçe hem canlı yerlere hem kayıtlı kamuya açık alanlara uygula
    func applyPlacePhoto(_ qid: String) {
        guard let p = NoctPlacePhotos.shared.photo(qid) else { return }
        for i in osmSpots.indices where osmSpots[i].wikidata == qid && osmSpots[i].img.isEmpty { osmSpots[i].img = p.base64; osmSpots[i].photoCredit = p.credit }
        for i in activeHotspots.indices where activeHotspots[i].wikidata == qid && activeHotspots[i].img.isEmpty {
            activeHotspots[i].img = p.base64; activeHotspots[i].photoCredit = p.credit
        }
    }
    func loadPlacePhoto(_ s: NoctSpot) {
        guard let q = s.wikidata, s.img.isEmpty else { return }
        Task { await NoctPlacePhotos.shared.load(q); applyPlacePhoto(q) }
    }

    /// Bir yer bul: önce bulunduğum harita, sonra OpenStreetMap araması (Nominatim)
    func searchPublicPlaces(_ query: String) async -> [NoctSpot] {
        let t = query.trimmingCharacters(in: .whitespaces)
        var allowed = CharacterSet.urlQueryAllowed; allowed.remove(charactersIn: "&+=?#")
        guard t.count >= 3, let enc = t.addingPercentEncoding(withAllowedCharacters: allowed),
              let url = URL(string: "https://nominatim.openstreetmap.org/search?q=\(enc)&format=jsonv2&extratags=1&namedetails=1&limit=10&accept-language=\(Locale.current.language.languageCode?.identifier ?? "en")") else { return [] }
        var req = URLRequest(url: url); req.setValue(NoctOSM.userAgent, forHTTPHeaderField: "User-Agent")
        guard let (d, _) = try? await URLSession.shared.data(for: req),
              let arr = try? JSONSerialization.jsonObject(with: d) as? [[String: Any]] else { return [] }
        var out: [NoctSpot] = []
        for o in arr {
            guard let ot = o["osm_type"] as? String, let oid = (o["osm_id"] as? NSNumber)?.int64Value,
                  let la = Double(o["lat"] as? String ?? ""), let lo = Double(o["lon"] as? String ?? "") else { continue }
            var tags = (o["extratags"] as? [String: String]) ?? [:]
            if let cat = o["category"] as? String, let ty = o["type"] as? String { tags[cat] = ty }
            tags["name"] = (o["name"] as? String) ?? tags["name"]
            let el = NoctOSM.Element(type: ot, id: oid, lat: la, lon: lo, center: nil, tags: tags)
            if let sp = NoctOSM.spot(from: el) { out.append(sp) }
        }
        return out
    }

    /// Canlı (kaydedilmemiş) yeri veritabanına al: sunucu OSM'den doğrular ve oluşturur
    func ensurePlace(_ s: NoctSpot) async -> String? {
        guard s.id.hasPrefix("osm_"), activeHotspots.first(where: { $0.id == s.id }) == nil else { return nil }
        guard let url = URL(string: noctPushURL), let user = Auth.auth().currentUser, let tok = try? await user.getIDToken() else { return String(localized: "Sign in first.") }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["type": "ensurePlace", "ref": ["osm": s.id]])
        req.timeoutInterval = 30
        guard let (d, _) = try? await URLSession.shared.data(for: req),
              let j = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return String(localized: "Couldn't reach Noct. Try again.") }
        if let e = j["error"] as? String { return e }
        return nil
    }

    /// Bu yeri benim haritamda gizle (admin: yanlış etiketli yerler)
    func hidePlace(_ id: String) {
        var h = UserDefaults.standard.stringArray(forKey: "noct.hiddenPlaces") ?? []
        h.append(id); UserDefaults.standard.set(h, forKey: "noct.hiddenPlaces")
        osmSpots.removeAll { $0.id == id }
    }

    /// Önceden hazırlanacak şehirler (merkezlerinin ~30 km'si)
    static let warmCities: [(String, Double, Double)] = [
        ("İstanbul Avrupa", 41.04, 28.98), ("İstanbul Anadolu", 40.99, 29.08), ("İstanbul Batı", 41.02, 28.75), ("İstanbul Sarıyer", 41.15, 29.05),
        ("Ankara", 39.93, 32.85), ("İzmir", 38.42, 27.14), ("Antalya", 36.89, 30.70), ("Bursa", 40.19, 29.06), ("Eskişehir", 39.77, 30.52),
        ("Bodrum", 37.03, 27.43), ("Muğla / Akyaka", 37.05, 28.33), ("Marmaris", 36.85, 28.27), ("Fethiye", 36.62, 29.11), ("Kaş", 36.20, 29.64),
        ("Alanya", 36.54, 32.00), ("Çeşme", 38.32, 26.30), ("Kuşadası", 37.86, 27.26), ("Ayvalık", 39.32, 26.69), ("Çanakkale", 40.15, 26.41),
        ("Adana", 37.00, 35.32), ("Mersin", 36.80, 34.62), ("Gaziantep", 37.07, 37.38), ("Konya", 37.87, 32.48), ("Kayseri", 38.72, 35.49),
        ("Kocaeli", 40.77, 29.94), ("Sakarya", 40.78, 30.40), ("Tekirdağ", 40.98, 27.51), ("Edirne", 41.68, 26.56), ("Samsun", 41.29, 36.33),
        ("Trabzon", 41.00, 39.72), ("Erzurum", 39.90, 41.27), ("Diyarbakır", 37.91, 40.23), ("Şanlıurfa", 37.16, 38.79), ("Malatya", 38.35, 38.31),
        ("Denizli", 37.78, 29.09), ("Aydın", 37.85, 27.84), ("Manisa", 38.61, 27.43), ("Balıkesir", 39.65, 27.89), ("Kapadokya", 38.64, 34.83),
        ("Hatay", 36.20, 36.16), ("Van", 38.50, 43.38), ("Sivas", 39.75, 37.02), ("Bolu", 40.74, 31.61), ("Afyon", 38.76, 30.54),
        ("London", 51.51, -0.13), ("Paris", 48.86, 2.35), ("Berlin", 52.52, 13.40), ("Barcelona", 41.39, 2.17), ("Rome", 41.90, 12.50),
        ("Amsterdam", 52.37, 4.90), ("Athens", 37.98, 23.73), ("Dubai", 25.20, 55.27), ("New York", 40.73, -73.99), ("Baku", 40.41, 49.87)
    ]

    /// Admin: şehirleri bu telefondan hazırlayıp ortak depoya gönder (sonra herkes anında görür). Hazır olanları atlar.
    func warmPublicPlaces(progress: @escaping (Int, Int, String) -> Void) async -> Int {
        let step = 0.1
        var done = 0
        for (i, city) in NoctManager.warmCities.enumerated() {
            progress(i, NoctManager.warmCities.count, city.0)
            let s0 = floor(city.1 / step) * step - step, w0 = floor(city.2 / step) * step - step
            var keys: [(String, Double, Double)] = []
            for a in 0..<3 { for b in 0..<3 {
                let la = s0 + Double(a) * step, lo = w0 + Double(b) * step
                keys.append((String(format: "t_%.1f_%.1f", la, lo), la, lo))
            } }
            // Ortak depoda hepsi varsa atla
            var allThere = true
            for k in keys { if await NoctOSM.fetchTile(k.0) == nil { allThere = false; break } }
            if allThere { continue }
            guard let fresh = await NoctOSM.fetch(s: s0, w: w0, n: s0 + 3 * step, e: w0 + 3 * step) else { continue }
            for k in keys {
                let part = fresh.filter { el in
                    guard let c = el.coord else { return false }
                    return c.0 >= k.1 && c.0 < k.1 + step && c.1 >= k.2 && c.1 < k.2 + step
                }
                await NoctPlaceCache.shared.store(k.0, part)
                NoctOSM.uploadTile(k.0, part)
            }
            done += 1
            try? await Task.sleep(nanoseconds: 1_000_000_000)
        }
        progress(NoctManager.warmCities.count, NoctManager.warmCities.count, "")
        return done
    }

    /// Admin: uygulama açılınca günde bir kez, arka planda kendiliğinden eşitle
    func autoSyncPublicPlaces() {
        let last = UserDefaults.standard.object(forKey: "noct.placeSyncAt") as? Date ?? .distantPast
        guard Date().timeIntervalSince(last) > 86400 else { return }
        Task { [weak self] in
            try? await Task.sleep(nanoseconds: 20_000_000_000)   // mekân listesi yüklensin
            guard let self = self, self.isAdmin, !self.publicBusinesses.isEmpty else { return }
            _ = await self.syncPublicPlacesWithOSM()
        }
    }

    /// Admin: elle eklenen kamuya açık alanları OpenStreetMap ile eşleştir; adı, türü ve fotoğraf bağlantısını güncelle
    func syncPublicPlacesWithOSM() async -> String {
        guard isAdmin else { return String(localized: "Admins only.") }
        guard !NoctOSM.syncing else { return String(localized: "Already syncing…") }
        NoctOSM.syncing = true
        defer { NoctOSM.syncing = false }
        var matched = 0, renamed = 0, fails = 0
        // Sahiplenilmiş yerlerin adını sahipleri yönetir
        for var b in publicBusinesses where b.ownerId.isEmpty && b.team.isEmpty {
            // Öneri listesinde türsüz olan yer (ör. Anıtkabir) türsüz kalsın
            let seedNames = Set([b.seedName ?? "", b.name] + b.seedAliases)
            if !b.type.isEmpty, noctPublicPlaceSuggestions.contains(where: { $0.type.isEmpty && seedNames.contains($0.name) }) {
                try? await Firestore.firestore().collection("businesses").document(b.id).updateData(["type": "", "tags": [String]()])
                b.type = ""
            }
            var el: NoctOSM.Element?
            if let ref = b.osmRef {
                let parts = ref.split(separator: "_")
                if parts.count == 3, let id = Int64(parts[2]) {
                    let t = parts[1] == "n" ? "node" : (parts[1] == "w" ? "way" : "relation")
                    if let r = await NoctOSM.run("[out:json][timeout:20];\(t)(\(id));out center tags;") { el = r.first; fails = 0 } else { fails += 1 }
                }
            } else {
                let around = "(around:200,\(b.coordinateLat),\(b.coordinateLon))"
                // Türsüz yer (ör. Anıtkabir): sadece adı ve fotoğraf bağlantısı için, her türden adlı yere bakılır
                let q = b.type.isEmpty ? "[out:json][timeout:20];nwr[\"name\"][\"wikidata\"]\(around);out center tags 40;"
                    : "[out:json][timeout:20];" + NoctOSM.query.replacingOccurrences(of: "({{bbox}})", with: around)
                let res = await NoctOSM.run(q)
                if res == nil { fails += 1 } else { fails = 0 }
                let found = res ?? []
                let here = CLLocation(latitude: b.coordinateLat, longitude: b.coordinateLon)
                func words(_ x: String) -> Set<String> {
                    Set(x.lowercased(with: Locale(identifier: "tr")).folding(options: .diacriticInsensitive, locale: nil)
                        .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 })
                }
                let mine = words(b.name)
                // Sadece adı da tutan yerle eşleştir (yakındaki başka bir yerin adını almasın)
                el = found.compactMap { x -> (NoctOSM.Element, Double)? in
                    guard let t = x.tags, b.type.isEmpty || NoctOSM.type(t) != nil, let c = x.coord else { return nil }
                    let common = mine.intersection(words(t["name"] ?? "").union(words(t["name:tr"] ?? ""))).count
                    guard common > 0 else { return nil }
                    let d = CLLocation(latitude: c.0, longitude: c.1).distance(from: here)
                    return (x, d - Double(common) * 100)
                }.min { $0.1 < $1.1 }?.0
            }
            // Sunucuya üst üste 3 kez ulaşılamadıysa dur (sonsuza kadar dönmesin)
            if fails >= 3 {
                return String(localized: "Couldn't reach OpenStreetMap (\(NoctOSM.lastError)). Try again later.")
            }
            guard let e = el, let tags = e.tags, let name = NoctOSM.displayName(tags) else { continue }
            var data: [String: Any] = ["osmRef": e.ref]
            if let q = tags["wikidata"] { data["wikidata"] = q }
            if name != b.name { data["name"] = name; renamed += 1 }
            // Türsüz bırakılan yerlere (ör. Anıtkabir) tür eklenmez
            if let t = NoctOSM.type(tags), !b.type.isEmpty, t != b.type, b.osmRef == nil { data["type"] = t; data["tags"] = [t] }
            try? await Firestore.firestore().collection("businesses").document(b.id).updateData(data)
            matched += 1
            try? await Task.sleep(nanoseconds: 300_000_000)   // OSM sunucusuna nazik ol
        }
        UserDefaults.standard.set(Date(), forKey: "noct.placeSyncAt")
        fetchGlobalMapData()
        return String(localized: "Matched \(matched) places with OpenStreetMap, \(renamed) names updated.")
    }
}

// MARK: - Haritadaki yer işareti (canlı OSM yeri)
struct NoctPlaceMarker: View {
    let spot: NoctSpot
    var isSelected = false
    var body: some View { NoctMapDot(img: spot.img, icon: noctPublicTypeIcon(spot.type), isSelected: isSelected) }
}

/// Ayarlar → Hakkında → Harita ve fotoğraf kaynakları (lisans gereği atıf burada)
struct NoctCreditsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var photos = NoctPlacePhotos.shared
    var body: some View {
        NoctPage(title: "Map and photo credits", subtitle: nil, onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Public places on the map (stadiums, theatres, museums, squares, beaches) come from OpenStreetMap.")
                Text("Place data © OpenStreetMap contributors, available under the Open Database License (ODbL).")
                Text("Place photos come from Wikimedia Commons; each belongs to its author and is used under its own free license.")
            }
            .font(.subheadline).foregroundColor(NoctTheme.text)
            .padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            let list = photos.allCredits
            if !list.isEmpty {
                NoctListSection(title: "PHOTOS ON THIS PHONE", trailing: "\(list.count)") {
                    ForEach(Array(list.enumerated()), id: \.offset) { i, c in
                        if i > 0 { NoctRowDivider(inset: 12) }
                        Text(c).font(.caption).foregroundColor(NoctTheme.secondaryText)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 9)
                    }
                }
            }
        }
    }
}

/// (eski) Kaynak ve fotoğraf atfı: artık sadece Ayarlar'daki kaynaklar sayfasında
struct NoctPlaceAttribution: View {
    let spot: NoctSpot
    var body: some View {
        if spot.isPublic {
            VStack(alignment: .leading, spacing: 3) {
                if let c = spot.photoCredit, !c.isEmpty { Text("Photo: \(c)").lineLimit(2) }
                if spot.osmRef != nil { Text("Place data © OpenStreetMap contributors") }
            }
            .font(.noct(10, .regular)).foregroundColor(NoctTheme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
