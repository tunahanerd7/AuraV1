import Foundation
import FirebaseFirestore

// MARK: - UYGUNSUZ İÇERİK FİLTRESİ
/// Herkese görünen yazılardaki (paylaşım notu, biyografi, duyuru, etkinlik, mesaj…) küfür ve hakaretleri yıldızla gizler.
/// Kullanıcı adında bu kelimeler hiç kullanılamaz. Şikâyet + engelleme + yönetim paneli ile birlikte çalışır.
nonisolated enum NoctFilter {
    /// Kelimenin tamamı eşleşirse (Türkçe karakterleriyle)
    private static let exactRaw: Set<String> = ["piç", "göt", "oç", "amcık", "sik", "sikik", "sikim", "sikin", "sikiş", "sikis", "puşt", "amına"]
    /// Kelimenin tamamı eşleşirse (Türkçe harfler sadeleştirilmiş: ç→c, ş→s, ı→i…)
    private static let exactFolded: Set<String> = [
        "amk", "aq", "amq", "siktir", "ibne", "gavat", "kahpe", "kaltak", "yavsak", "pezevenk",
        "fag", "dick", "cock", "shit", "shitty", "bullshit", "pussy", "retard", "bastard", "kys", "porn"
    ]
    /// Bu köklerle BAŞLAYAN kelimeler (yanlış eşleşme yapmayacak kadar uzun kökler)
    private static let prefixFolded: [String] = [
        "orospu", "oruspu", "orosbu", "siktir", "sikeyim", "sikerim", "sikiyim", "aminako", "amcik", "yarrak", "dalyarak",
        "pezevenk", "kahpe", "serefsiz", "yavsak", "gotveren", "gotver", "ibneler", "kaltak", "orospucocu", "ananisik",
        "fuck", "motherfuck", "cunt", "nigger", "nigga", "faggot", "whore", "bitch", "slut", "asshole", "dickhead", "cocksuck", "wanker", "twat", "pornhub"
    ]

    private static func fold(_ s: String) -> String {
        var t = s.lowercased(with: Locale(identifier: "tr_TR"))
        let map: [Character: Character] = ["ç": "c", "ğ": "g", "ı": "i", "ö": "o", "ş": "s", "ü": "u", "â": "a", "î": "i", "û": "u",
                                           "0": "o", "1": "i", "3": "e", "4": "a", "5": "s", "7": "t", "@": "a", "$": "s", "!": "i"]
        t = String(t.map { map[$0] ?? $0 })
        // "siiiktir" gibi uzatmaları sadeleştir
        var out = ""; var last: Character?; var run = 0
        for c in t { if c == last { run += 1; if run >= 2 { continue } } else { run = 0 }; out.append(c); last = c }
        return out
    }

    private static func isBad(_ token: String) -> Bool {
        let raw = token.lowercased(with: Locale(identifier: "tr_TR"))
        if exactRaw.contains(raw) { return true }
        let f = fold(token)
        if exactFolded.contains(f) { return true }
        return prefixFolded.contains { f.hasPrefix($0) }
    }

    private static let tokenRegex = try? NSRegularExpression(pattern: "[\\p{L}\\p{N}@$!]+")

    /// Metinde uygunsuz kelime var mı
    static func hasObjectionable(_ text: String) -> Bool {
        guard let re = tokenRegex else { return false }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).contains { isBad(ns.substring(with: $0.range)) }
    }

    /// Uygunsuz kelimeleri yıldızla gizler
    static func clean(_ text: String) -> String {
        guard let re = tokenRegex, !text.isEmpty else { return text }
        let ns = text as NSString
        var out = text as NSString
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)).reversed() {
            let tok = ns.substring(with: m.range)
            if isBad(tok) { out = out.replacingCharacters(in: m.range, with: String(repeating: "*", count: max(3, tok.count))) as NSString }
        }
        return out as String
    }
}

// MARK: - PARÇALI TOPLU YAZMA (hesap silme gibi büyük temizlikler için)
/// Firestore toplu yazması 500 işlemle sınırlı ve tek bir izin hatasında hepsi iptal olur.
/// Bu sınıf işlemleri 400'lük parçalarla yazar; bir parça başarısız olursa işlemleri tek tek dener.
final class NoctChunkBatch {
    private enum Op { case delete(DocumentReference), update([AnyHashable: Any], DocumentReference) }
    private var ops: [Op] = []
    private let db: Firestore
    init(_ db: Firestore) { self.db = db }
    func deleteDocument(_ r: DocumentReference) { ops.append(.delete(r)) }
    func updateData(_ d: [AnyHashable: Any], forDocument r: DocumentReference) { ops.append(.update(d, r)) }

    /// Yazılamayan işlem sayısını döndürür
    @discardableResult
    func commit() async -> Int {
        var failed = 0
        var i = 0
        while i < ops.count {
            let chunk = Array(ops[i..<min(i + 400, ops.count)])
            i += 400
            let b = db.batch()
            for op in chunk {
                switch op {
                case .delete(let r): b.deleteDocument(r)
                case .update(let d, let r): b.updateData(d, forDocument: r)
                }
            }
            do { try await b.commit() } catch {
                for op in chunk {
                    do {
                        switch op {
                        case .delete(let r): try await r.delete()
                        case .update(let d, let r): try await r.updateData(d)
                        }
                    } catch { failed += 1 }
                }
            }
        }
        ops.removeAll()
        return failed
    }
}
