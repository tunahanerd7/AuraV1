import SwiftUI
import FirebaseFirestore
import FirebaseAuth
import CoreImage
import AVFoundation
import CoreImage.CIFilterBuiltins

// MARK: - ARAMA MOTORU (kişiler ve sanatçılar)
// Firebase'de tam metin arama yok. Her kullanıcı için "arama anahtarları" tutulur:
// kullanıcı adının ve görünen addaki her kelimenin baş harfleri, Türkçe karakterler sadeleştirilmiş hâlde.
// "şul", "sule", "yilmaz", "tuna" gibi yazınca bulunur. Sıralama Instagram'daki gibi: arkadaşlar, ortak arkadaşlar, rehber…
enum NoctSearch {
    /// Türkçe karakter ve büyük/küçük harf farkını kaldır
    static func fold(_ s: String) -> String {
        let map: [Character: Character] = ["ç": "c", "ğ": "g", "ı": "i", "ö": "o", "ş": "s", "ü": "u", "â": "a", "î": "i", "û": "u", "é": "e", "è": "e", "á": "a", "à": "a", "ä": "a", "ë": "e", "ï": "i", "ñ": "n"]
        let low = s.lowercased(with: Locale(identifier: "tr_TR")).replacingOccurrences(of: "i̇", with: "i")
        return String(low.map { map[$0] ?? $0 })
    }
    /// Kelimelere böl (harf ve rakam dışı her şey ayırıcı)
    static func words(_ s: String) -> [String] {
        fold(s).split(whereSeparator: { !($0.isLetter || $0.isNumber) }).map(String.init).filter { !$0.isEmpty }
    }
    /// Arama anahtarları: her kelimenin 1..20 harflik başları + kullanıcı adının tamamının başları
    static func keys(username: String, displayName: String?) -> [String] {
        var out = Set<String>()
        func prefixes(_ w: String) { let a = Array(w); for n in 1...min(a.count, 20) { out.insert(String(a[0..<n])) } }
        let u = fold(username)
        if !u.isEmpty { prefixes(u) }
        for w in words(username) { prefixes(w) }
        if let d = displayName, !d.isEmpty {
            let ws = words(d)
            for w in ws { prefixes(w) }
            let joined = ws.joined()
            if !joined.isEmpty { prefixes(joined) }
        }
        return Array(out.sorted { $0.count < $1.count }.prefix(120))
    }

    /// Kelime başı eşleşmesi (her kelime için): "orhan" → "Mahmut Orhan"
    static func matches(_ q: String, in fields: [String]) -> Bool {
        let qs = words(q)
        guard !qs.isEmpty else { return false }
        let all = fields.flatMap { words($0) } + fields.map { fold($0).replacingOccurrences(of: " ", with: "") }
        return qs.allSatisfy { w in all.contains { $0.hasPrefix(w) } || (w.count >= 4 && all.contains { near($0, w) }) }
    }
    /// Küçük yazım hatası toleransı: kelimenin başı 1 harf farkla eşleşiyor mu
    static func near(_ word: String, _ q: String) -> Bool {
        let a = Array(word.prefix(q.count)), b = Array(q)
        guard abs(a.count - b.count) <= 1, a.count >= 3 else { return false }
        // Düzenleme mesafesi ≤ 1
        var prev = Array(0...b.count)
        for i in 1...a.count {
            var cur = [i] + Array(repeating: 0, count: b.count)
            for j in 1...b.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1)) }
            prev = cur
        }
        return prev[b.count] <= 1
    }

    /// Kişi ara: arama anahtarlarında + (eski hesaplar için) kullanıcı adının başında
    static func people(_ raw: String, limit: Int = 20) async -> [User] {
        var q = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        while q.hasPrefix("@") { q.removeFirst() }
        let ws = words(q)
        guard let first = ws.max(by: { $0.count < $1.count }) else { return [] }
        let db = Firestore.firestore()
        async let byKey = try? db.collection("users").whereField("searchKeys", arrayContains: String(first.prefix(20))).limit(to: 40).getDocuments()
        let lower = q.lowercased()
        async let byName = try? db.collection("users").whereField("usernameLower", isGreaterThanOrEqualTo: lower)
            .whereField("usernameLower", isLessThanOrEqualTo: lower + "\u{f8ff}").limit(to: 15).getDocuments()
        var seen = Set<String>(), out: [User] = []
        for d in ((await byKey)?.documents ?? []) + ((await byName)?.documents ?? []) {
            guard !seen.contains(d.documentID), let u = try? d.data(as: User.self) else { continue }
            seen.insert(d.documentID)
            // Birden fazla kelime yazıldıysa hepsi eşleşmeli
            if ws.count > 1 && !matches(q, in: [u.username, u.displayName ?? ""]) { continue }
            out.append(u)
        }
        return Array(out.prefix(limit))
    }

    /// Instagram benzeri sıralama: tam eşleşme > arkadaş > ortak arkadaş > bana istek atmış > görünen adı olan
    static func rank(_ list: [User], query: String, me: User?) -> [User] {
        let q = fold(query.replacingOccurrences(of: "@", with: ""))
        let mine = Set(me?.friends ?? [])
        func score(_ u: User) -> Double {
            var s = 0.0
            let un = fold(u.username), dn = fold(u.displayName ?? "")
            if un == q || dn == q { s += 100 }
            else if un.hasPrefix(q) || dn.hasPrefix(q) { s += 30 }
            if mine.contains(u.id) { s += 60 }
            s += Double(min(u.friends.filter { mine.contains($0) }.count, 20)) * 6
            if me?.incomingRequests.contains(u.id) == true { s += 25 }
            if u.hasDisplayName { s += 3 }
            if !u.profileImgBase64.isEmpty { s += 2 }
            return s
        }
        return list.sorted { score($0) > score($1) }
    }

    // MARK: Son aramalar (bu telefonda)
    static func recent() -> [String] { UserDefaults.standard.stringArray(forKey: "noct.recentPeople") ?? [] }
    static func remember(_ uid: String) {
        var r = recent().filter { $0 != uid }; r.insert(uid, at: 0)
        UserDefaults.standard.set(Array(r.prefix(8)), forKey: "noct.recentPeople")
    }
    static func forget(_ uid: String) { UserDefaults.standard.set(recent().filter { $0 != uid }, forKey: "noct.recentPeople") }
}

extension NoctManager {
    /// Arama anahtarlarını güncel tut (kullanıcı adı / görünen ad değişince ve bir kez açılışta)
    func syncSearchKeys(force: Bool = false) {
        guard let me = currentUser else { return }
        let sig = "v1|\(me.username)|\(me.displayName ?? "")"
        let key = "noct.searchKeys.\(me.id)"
        if !force && UserDefaults.standard.string(forKey: key) == sig { return }
        let keys = NoctSearch.keys(username: me.username, displayName: me.displayName)
        Firestore.firestore().collection("users").document(me.id).updateData(["searchKeys": keys]) { err in
            if err == nil { UserDefaults.standard.set(sig, forKey: key) }
        }
    }

    /// Görünen adı değiştir: en fazla 30 karakter, uygunsuz kelime yok, 14 günde en fazla 2 değişiklik
    func updateDisplayName(_ raw: String) async -> String? {
        guard let me = currentUser else { return String(localized: "You're not signed in.") }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "  ", with: " ")
        if name == (me.displayName ?? "") { return nil }
        if name.count > 30 { return String(localized: "Your name can be at most 30 characters.") }
        if NoctFilter.hasObjectionable(name) { return String(localized: "This name contains words that aren't allowed on Noct.") }
        let recent = (me.displayNameChanges ?? []).filter { $0 > Date().addingTimeInterval(-14 * 86400) }
        if recent.count >= 2 { return String(localized: "You can change your name twice in 14 days. Try again later.") }
        let changes = Array((recent + [Date()]).suffix(2))
        do {
            try await Firestore.firestore().collection("users").document(me.id).updateData([
                "displayName": name.isEmpty ? FieldValue.delete() : name,
                "displayNameChanges": changes.map { Timestamp(date: $0) },
                "searchKeys": NoctSearch.keys(username: me.username, displayName: name)
            ])
            currentUser?.displayName = name.isEmpty ? nil : name
            currentUser?.displayNameChanges = changes
            UserDefaults.standard.set("v1|\(me.username)|\(name)", forKey: "noct.searchKeys.\(me.id)")
            return nil
        } catch { return String(localized: "Not saved: \(error.localizedDescription)") }
    }
}


// MARK: - ÜYE NUMARASI ve NOCT PASS BARKODU
extension NoctManager {
    /// Kayıt sırasına göre üye numarası yoksa sunucudan al (bir kez)
    func ensureMemberNo() async {
        guard let me = currentUser, me.memberNo == nil else { return }
        if let r = await serverCall("memberNo", ref: [:]), let n = (r["memberNo"] as? Int) ?? (r["memberNo"] as? NSNumber)?.intValue {
            currentUser?.memberNo = n
        }
    }
    /// Barkoddaki numaradan kişiyi bul
    func userByMemberNo(_ n: Int) async -> User? {
        let s = try? await Firestore.firestore().collection("users").whereField("memberNo", isEqualTo: n).limit(to: 1).getDocuments()
        return s?.documents.first.flatMap { try? $0.data(as: User.self) }
    }
}

enum NoctPassCode {
    /// Kısa tutulur ki barkod küçükken de okunsun: "N213123"
    static func text(_ n: Int) -> String { "N\(n)" }
    /// Okutulan yazıdan üye numarası ("N213123"; eski biçim "NOCT-213123")
    static func memberNo(from s: String) -> Int? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if t.hasPrefix("NOCT-") { return Int(t.dropFirst(5)) }
        if t.hasPrefix("N") { return Int(t.dropFirst(1)) }
        return nil
    }
}

/// Gerçek, okutulabilir barkod (Code 128): açık lila zemin üstünde koyu mor çizgiler, altında üye numarası.
/// Kameranın okuması için açık zemin + koyu çizgi gerekir (koyu zeminde açık çizgiyi iPhone kamerası güvenilir okumaz).
struct NoctPassBarcode: View {
    let memberNo: Int
    var body: some View {
        VStack(spacing: 4) {
            if let img = Self.image(NoctPassCode.text(memberNo)) {
                Image(uiImage: img).interpolation(.none).resizable()
                    .renderingMode(.template).foregroundColor(Color(red: 0.13, green: 0.06, blue: 0.24))
                    .frame(width: 96, height: 26)
                    .padding(.horizontal, 6).padding(.vertical, 5)
                    .background(Color(red: 0.95, green: 0.93, blue: 1), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            }
            Text(verbatim: "№ \(memberNo)").font(.system(size: 10, weight: .heavy, design: .monospaced)).kerning(1.5).foregroundColor(.white.opacity(0.75))
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text("Noct Pass number \(memberNo)"))
    }
    private static var cache: [String: UIImage] = [:]
    static func image(_ text: String) -> UIImage? {
        if let c = cache[text] { return c }
        let f = CIFilter.code128BarcodeGenerator()
        f.message = Data(text.utf8)
        f.quietSpace = 0
        // Beyazı şeffaf yap (çizgiler renklendirilebilsin)
        let inv = CIFilter.colorInvert(); inv.inputImage = f.outputImage
        let mask = CIFilter.maskToAlpha(); mask.inputImage = inv.outputImage
        guard let out = (mask.outputImage ?? f.outputImage)?.transformed(by: CGAffineTransform(scaleX: 4, y: 4)),
              let cg = CIContext().createCGImage(out, from: out.extent) else { return nil }
        let img = UIImage(cgImage: cg)
        cache[text] = img
        return img
    }
}

/// Noct Pass okut → kişinin profili
struct PassScannerSheet: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var found: User?
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        ZStack(alignment: .bottom) {
            QRScannerView(onCode: handle, types: [.code128, .qr]).ignoresSafeArea()
            VStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white, lineWidth: 3)
                    .frame(width: 280, height: 110).shadow(color: .black.opacity(0.5), radius: 8)
                Spacer()
                VStack(spacing: 8) {
                    Text("Scan a Noct Pass").font(.noct(18, .heavy)).foregroundColor(.white)
                    Text(message ?? String(localized: "Point the camera at the barcode on a friend's Noct Pass.")).font(.caption)
                        .foregroundColor(.white.opacity(0.85)).multilineTextAlignment(.center)
                    Button("Close") { dismiss() }.font(.subheadline.bold()).foregroundColor(.white)
                        .padding(.horizontal, 24).frame(height: 40).background(Color.white.opacity(0.18), in: Capsule())
                }
                .padding(18).frame(maxWidth: .infinity)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
                .padding()
            }
            .padding(.top, 140)
        }
        .background(Color.black)
        .sheet(item: $found) { u in NoctSheetWrap { UserProfileView(manager: manager, user: u) } }
    }
    private func handle(_ s: String) {
        guard !busy, found == nil else { return }
        guard let n = NoctPassCode.memberNo(from: s) else { message = String(localized: "This isn't a Noct Pass barcode."); return }
        if n == manager.currentUser?.memberNo { message = String(localized: "That's your own pass."); return }
        busy = true
        Task {
            if let u = await manager.userByMemberNo(n), !manager.isBlockedEitherWay(u) {
                HapticManager.shared.simpleSuccess(); NoctSearch.remember(u.id); found = u
            } else { message = String(localized: "No one has this pass.") }
            busy = false
        }
    }
}
