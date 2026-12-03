import Foundation
import FirebaseFirestore

// MARK: - KULLANICI VERİSİNİN AYRIMI (gizlilik)
// users/{uid}                 → herkese açık profil (ad, fotoğraf, biyografi, arkadaş listesi, takip ettikleri)
// users/{uid}/private/profile → e-posta, telefon, doğum tarihi (sadece kişinin kendisi)
// users/{uid}/private/state   → engeller, oylar, gece geçmişi, gidiyorum/ilgileniyorum (sadece kişinin kendisi)
// presence/{uid}              → şu an hangi mekânda, online, radar konumu (~500 m). Gizli moddaysan hiç yazılmaz.
// friendsView/{uid}           → arkadaşların görebildiği kısım (gidiyorum, bu gece durumu, mekân geçmişi). Sadece arkadaşlar okur.
// blocks/{engelleyen_engellenen} → engel kaydı (sadece iki taraf görür)
enum NoctUserSplit {
    static let presenceKeys: Set<String> = ["currentVenueId", "checkInAt", "lastSeenAt", "isRadarActive", "lastActiveAt", "lastLocationLat", "lastLocationLon", "radarCell", "radarVisible"]
    static let stateKeys: Set<String> = ["blocked", "vibes", "rewardsClaimed", "visitedVenueIds", "venueVisits", "checkInDays",
                                         "going", "interested", "tonightStatus", "tonightStatusAt"]
    /// Arkadaşların görebildikleri (geçmiş kısmı "gittiğim mekânları gizle" kapalıysa)
    static let friendViewKeys: Set<String> = ["going", "interested", "tonightStatus", "tonightStatusAt", "visitedVenueIds", "venueVisits", "checkInDays"]
    static var movedKeys: Set<String> { presenceKeys.union(stateKeys) }
    /// Arkadaşlık listeleri ayrı kayıtta (social/{uid}): "sadece arkadaşlar" profilinde sadece arkadaşlar okuyabilir
    static let socialKeys: Set<String> = ["friends", "incomingRequests", "outgoingRequests"]
    /// Profil kartı (users/{uid}/profile/card): hakkında, ilgi alanları, semtler. "Sadece arkadaşlar"
    /// profilinde bu kaydı kurallar gereği sadece sahibi ve arkadaşları okuyabilir.
    static let cardKeys: Set<String> = ["bio", "interests", "areas"]
    static func cardRef(_ uid: String) -> DocumentReference {
        Firestore.firestore().collection("users").document(uid).collection("profile").document("card")
    }

    static func root(_ key: String) -> String { String(key.split(separator: ".").first ?? Substring(key)) }

    /// "a.b": v → ["a": ["b": v]]  (setData(merge:) ile iç içe birleşir)
    static func nest(_ d: [String: Any]) -> [String: Any] {
        var out: [String: Any] = [:]
        for (k, v) in d { insert(&out, k.split(separator: ".").map(String.init), v) }
        return out
    }
    private static func insert(_ dict: inout [String: Any], _ path: [String], _ v: Any) {
        guard let first = path.first else { return }
        if path.count == 1 { dict[first] = v; return }
        var child = dict[first] as? [String: Any] ?? [:]
        insert(&child, Array(path.dropFirst()), v)
        dict[first] = child
    }

    static func date(_ v: Any?) -> Date? {
        if let t = v as? Timestamp { return t.dateValue() }
        return v as? Date
    }
    private static func strings(_ v: Any?) -> [String]? { v as? [String] }

    /// Ayrı kayıttaki alanları kullanıcı modeline uygula (kayıtta olmayan alan = boş)
    static func apply(_ d: [String: Any], to u: inout User, keys: Set<String>) {
        if keys.contains("currentVenueId") { u.currentVenueId = d["currentVenueId"] as? String }
        if keys.contains("checkInAt") { u.checkInAt = date(d["checkInAt"]) }
        if keys.contains("lastSeenAt") { u.lastSeenAt = date(d["lastSeenAt"]) }
        if keys.contains("isRadarActive") { u.isRadarActive = d["isRadarActive"] as? Bool }
        if keys.contains("lastActiveAt") { u.lastActiveAt = date(d["lastActiveAt"]) }
        if keys.contains("lastLocationLat") { u.lastLocationLat = d["lastLocationLat"] as? Double }
        if keys.contains("lastLocationLon") { u.lastLocationLon = d["lastLocationLon"] as? Double }
        if keys.contains("blocked") { u.blocked = strings(d["blocked"]) }
        if keys.contains("vibes") { u.vibes = d["vibes"] as? [String: String] }
        if keys.contains("rewardsClaimed") { u.rewardsClaimed = strings(d["rewardsClaimed"]) }
        if keys.contains("visitedVenueIds") { u.visitedVenueIds = strings(d["visitedVenueIds"]) }
        if keys.contains("venueVisits") {
            if let m = d["venueVisits"] as? [String: Any] { u.venueVisits = m.compactMapValues { ($0 as? NSNumber)?.intValue } } else { u.venueVisits = nil }
        }
        if keys.contains("checkInDays") { u.checkInDays = strings(d["checkInDays"]) }
        if keys.contains("going") { u.going = strings(d["going"]) }
        if keys.contains("interested") { u.interested = strings(d["interested"]) }
        if keys.contains("tonightStatus") { u.tonightStatus = d["tonightStatus"] as? String }
        if keys.contains("tonightStatusAt") { u.tonightStatusAt = date(d["tonightStatusAt"]) }
        if keys.contains("friends") { u.friends = strings(d["friends"]) ?? [] }
        if keys.contains("incomingRequests") { u.incomingRequests = strings(d["incomingRequests"]) ?? [] }
        if keys.contains("outgoingRequests") { u.outgoingRequests = strings(d["outgoingRequests"]) ?? [] }
        if keys.contains("bio") { u.bio = d["bio"] as? String }
        if keys.contains("interests") { u.interests = strings(d["interests"]) }
        if keys.contains("areas") { u.areas = strings(d["areas"]) }
    }
}
