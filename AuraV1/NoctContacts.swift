import SwiftUI
import Contacts
import CryptoKit
import FirebaseAuth
import FirebaseFirestore

// MARK: - REHBERDEN ARKADAŞ BULMA
// Gizlilik: rehberdeki numara/e-postalar telefondan ÇIKMAZ. Sadece karıştırılmış (SHA-256) kodları
// Noct sunucusuna gider; sunucu bunları gizli anahtarlı HMAC ile dizinde arar. Dizini uygulama
// doğrudan okuyamaz ve tarama günlük kota ile sınırlıdır (tahminle numara taraması engellenir).
// Bir kullanıcı sadece kendi doğrulanmış e-postası ve profiline kaydettiği telefonla bulunabilir,
// "Rehberden bulunabilirim" kapalıysa hiç bulunamaz.

nonisolated enum NoctContactHash {
    private static let salt = "noct-contact-v1:"

    static func hash(_ s: String) -> String {
        SHA256.hash(data: Data((salt + s).utf8)).map { String(format: "%02x", $0) }.joined()
    }
    static func email(_ e: String) -> String? {
        let n = e.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return n.contains("@") ? hash(n) : nil
    }
    /// Uluslararası biçim (sadece rakam, + olmadan). Türkiye'de "0532…" ve "532…" → "90532…"
    static func normalizePhone(_ raw: String) -> String? {
        let t = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var d = t.filter { $0.isNumber }
        if t.hasPrefix("+") {
            // zaten ülke koduyla
        } else if d.hasPrefix("00") {
            d = String(d.dropFirst(2))
        } else if d.hasPrefix("0") && d.count == 11 {
            d = "90" + d.dropFirst()
        } else if d.count == 10 && d.hasPrefix("5") {
            d = "90" + d
        }
        return (d.count >= 11 && d.count <= 15) ? d : nil
    }
    static func phone(_ p: String) -> String? { normalizePhone(p).map { hash($0) } }
}

struct ContactMatch: Identifiable {
    let user: User
    let contactName: String
    var id: String { user.id }
}

extension NoctManager {
    private var contactIndex: CollectionReference { Firestore.firestore().collection("contactIndex") }
    private var privateProfile: DocumentReference? {
        guard let uid = currentUser?.id else { return nil }
        return Firestore.firestore().collection("users").document(uid).collection("private").document("profile")
    }

    /// Rehberden bulunabilir miyim? (varsayılan: evet)
    func contactFindable() async -> Bool {
        guard let ref = privateProfile, let d = try? await ref.getDocument() else { return true }
        return (d.data()?["findable"] as? Bool) ?? true
    }
    func setContactFindable(_ on: Bool) async {
        guard let ref = privateProfile else { return }
        try? await ref.setData(["findable": on], merge: true)
        await syncContactIndex(force: true)
    }

    /// Kendi kodlarımı (doğrulanmış e-posta + kayıtlı telefon) dizine yaz / kaldır.
    /// Kodları sunucu kendisi üretir (e-posta kimlik jetonundan, telefon özel profilden).
    func syncContactIndex(force: Bool = false) async {
        guard let uid = currentUser?.id, let au = Auth.auth().currentUser, au.uid == uid else { return }
        let key = "noct.contactSyncAt.\(uid)"
        if !force, let at = UserDefaults.standard.object(forKey: key) as? Date, Date().timeIntervalSince(at) < 86400 { return }
        await removeLegacyContactIndex(uid: uid)
        if let r = await serverCall("contactSync", ref: [:]), r["ok"] as? Bool == true {
            UserDefaults.standard.set(Date(), forKey: key)
        }
    }

    /// Hesap silinirken: dizindeki kodlarımı kaldır
    func removeContactIndex(uid: String) async {
        _ = await serverCall("contactForget", ref: [:])
        await removeLegacyContactIndex(uid: uid)
        UserDefaults.standard.removeObject(forKey: "noct.contactSyncAt.\(uid)")
    }

    /// Eski (istemcinin doğrudan yazdığı) contactIndex kayıtlarımı sil. Bir kez çalışır.
    private func removeLegacyContactIndex(uid: String) async {
        let key = "noct.contactIndex.\(uid)"
        guard let prev = UserDefaults.standard.stringArray(forKey: key) else { return }
        var hs = Set(prev)
        if let e = Auth.auth().currentUser?.email, let h = NoctContactHash.email(e) { hs.insert(h) }
        if let d = try? await privateProfile?.getDocument(), let p = d.data()?["phone"] as? String, let h = NoctContactHash.phone(p) { hs.insert(h) }
        for h in hs { try? await contactIndex.document(h).delete() }
        UserDefaults.standard.removeObject(forKey: key)
    }

    /// Rehberdeki kişilerden Noct'ta olanlar.
    /// Kota için: tam tarama (her numara bir okuma) günde en fazla bir kez; arada son sonuç kullanılır.
    func findContactFriends(force: Bool = false) async -> [ContactMatch] {
        let me = currentUser?.id ?? ""
        let cacheKey = "noct.contactMatches.\(me)", dateKey = "noct.contactMatchesAt.\(me)"
        if !force, let at = UserDefaults.standard.object(forKey: dateKey) as? Date, Date().timeIntervalSince(at) < 86400,
           let cached = UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: String] {
            if cached.isEmpty { return [] }
            let users = await fetchUsers(Array(cached.keys))
            return users.values.filter { !isBlockedEitherWay($0) }
                .map { ContactMatch(user: $0, contactName: cached[$0.id] ?? "") }
                .sorted { $0.contactName.localizedCaseInsensitiveCompare($1.contactName) == .orderedAscending }
        }
        // Sunucu cevap vermezse / günlük kota dolduysa son sonuç gösterilir (boş sonuç önbelleğe yazılmaz)
        guard let found = await scanContacts() else {
            let cached = UserDefaults.standard.dictionary(forKey: cacheKey) as? [String: String] ?? [:]
            let users = await fetchUsers(Array(cached.keys))
            return users.values.filter { !isBlockedEitherWay($0) }
                .map { ContactMatch(user: $0, contactName: cached[$0.id] ?? "") }
                .sorted { $0.contactName.localizedCaseInsensitiveCompare($1.contactName) == .orderedAscending }
        }
        UserDefaults.standard.set(found, forKey: cacheKey)
        UserDefaults.standard.set(Date(), forKey: dateKey)
        guard !found.isEmpty else { return [] }
        let users = await fetchUsers(Array(found.keys))
        return users.values
            .filter { !isBlockedEitherWay($0) }
            .map { ContactMatch(user: $0, contactName: found[$0.id] ?? "") }
            .sorted { $0.contactName.localizedCaseInsensitiveCompare($1.contactName) == .orderedAscending }
    }

    /// Rehberi tara: kullanıcı kimliği → rehberdeki adı. Sunucuya ulaşılamazsa nil.
    private func scanContacts() async -> [String: String]? {
        // 1) Rehberi oku (telefonda, ana iş parçacığı dışında)
        let entries: [(name: String, hashes: [String])] = await Task.detached(priority: .userInitiated) {
            let store = CNContactStore()
            let keys: [CNKeyDescriptor] = [CNContactGivenNameKey as CNKeyDescriptor, CNContactFamilyNameKey as CNKeyDescriptor,
                                           CNContactPhoneNumbersKey as CNKeyDescriptor, CNContactEmailAddressesKey as CNKeyDescriptor]
            var out: [(String, [String])] = []
            try? store.enumerateContacts(with: CNContactFetchRequest(keysToFetch: keys)) { c, _ in
                var hs: [String] = []
                for p in c.phoneNumbers { if let h = NoctContactHash.phone(p.value.stringValue) { hs.append(h) } }
                for e in c.emailAddresses { if let h = NoctContactHash.email(e.value as String) { hs.append(h) } }
                if !hs.isEmpty { out.append(("\(c.givenName) \(c.familyName)".trimmingCharacters(in: .whitespaces), hs)) }
            }
            return out.map { (name: $0.0, hashes: $0.1) }
        }.value

        // 2) Kodları sunucuda ara (en fazla 1500 kod, günde birkaç tarama)
        var nameFor: [String: String] = [:]
        for e in entries { for h in e.hashes where nameFor[h] == nil { nameFor[h] = e.name } }
        let all = Array(nameFor.keys.prefix(1500))
        var uidFor: [String: String] = [:]   // kod → kullanıcı
        if !all.isEmpty {
            guard let r = await serverCall("contactMatch", ref: ["hashes": all]), r["ok"] as? Bool == true,
                  let m = r["matches"] as? [String: String] else { return nil }
            uidFor = m
        }

        // 3) Kullanıcı → rehberdeki ad (kendim hariç)
        let me = currentUser?.id ?? ""
        var contactFor: [String: String] = [:]
        for (h, u) in uidFor where u != me && contactFor[u] == nil { contactFor[u] = nameFor[h] ?? "" }
        return contactFor
    }
}

// MARK: - Rehberden bul (sayfa içinde kullanılabilir panel)
struct ContactFriendsPanel: View {
    @ObservedObject var manager: NoctManager
    var compact: Bool = false
    @State private var state: Phase = .idle
    @State private var results: [ContactMatch] = []
    @State private var profileUser: User?

    enum Phase { case idle, scanning, done, denied }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch state {
            case .idle: intro
            case .scanning:
                HStack(spacing: 12) {
                    ProgressView().tint(.white)
                    Text("Looking through your contacts…").font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 30)
            case .denied: denied
            case .done: resultList
            }
        }
        .sheet(item: $profileUser) { u in NoctSheetWrap { UserProfileView(manager: manager, user: u) } }
        .onAppear {
            if CNContactStore.authorizationStatus(for: .contacts) == .authorized && state == .idle && !compact { scan() }
        }
    }

    private var intro: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: -10) {
                ForEach(0..<3, id: \.self) { i in
                    Circle().fill(i == 1 ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface))
                        .frame(width: 46, height: 46)
                        .overlay(Image(systemName: "person.fill").foregroundColor(.white.opacity(i == 1 ? 1 : 0.5)))
                        .overlay(Circle().stroke(NoctTheme.bg, lineWidth: 3))
                }
            }
            Text("Find friends from your contacts").font(.noct(20, .heavy)).foregroundColor(NoctTheme.text)
            Label("Your contact list never leaves your phone. Only scrambled codes of the numbers and emails are sent to Noct to find matches, and they aren't stored.", systemImage: "lock.fill")
                .font(.caption).foregroundColor(NoctTheme.secondaryText)
            Button(action: scan) {
                HStack(spacing: 8) { Image(systemName: "person.crop.circle.badge.magnifyingglass"); Text("Find my friends").bold() }
                    .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 48)
                    .background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain)
        }
    }

    private var denied: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Contacts access is off").font(.headline).foregroundColor(NoctTheme.text)
            Text("Turn it on in Settings to find friends who are already on Noct.").font(.caption).foregroundColor(NoctTheme.secondaryText)
            Button(action: { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }) {
                Text("Open Settings").bold().foregroundColor(.white).padding(.horizontal, 18).frame(height: 40)
                    .background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain)
        }
    }

    @ViewBuilder private var resultList: some View {
        if results.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("None of your contacts are on Noct yet").font(.headline).foregroundColor(NoctTheme.text)
                Text("Invite them, the night is better together.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                inviteButton
            }
        } else {
            Text(String(localized: "\(results.count) friends on Noct")).font(.noct(12, .bold)).kerning(1.4)
                .foregroundColor(NoctTheme.secondaryText)
            VStack(spacing: 0) {
                ForEach(results) { m in
                    row(m)
                    if m.id != results.last?.id { Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 62) }
                }
            }
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            inviteButton
        }
    }

    private func row(_ m: ContactMatch) -> some View {
        HStack(spacing: 12) {
            Button(action: { profileUser = m.user }) {
                HStack(spacing: 12) {
                    ProfileCircle(imgBase64: m.user.profileImgBase64, size: 42, fallbackIcon: "person.fill")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(m.user.username).font(.subheadline).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                        if !m.contactName.isEmpty {
                            Text(m.contactName).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }.buttonStyle(.plain)
            actionButton(m.user)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }

    @ViewBuilder private func actionButton(_ u: User) -> some View {
        let me = manager.currentUser
        if me?.friends.contains(u.id) == true {
            Label("Friends", systemImage: "checkmark").font(.caption).bold().foregroundColor(.green)
        } else if me?.outgoingRequests.contains(u.id) == true {
            Text("Requested").font(.caption).bold().foregroundColor(NoctTheme.secondaryText)
        } else if me?.incomingRequests.contains(u.id) == true {
            Button(action: { manager.acceptFriendRequest(userId: u.id) }) {
                Text("Accept").font(.caption).bold().foregroundColor(.white).padding(.horizontal, 14).frame(height: 32)
                    .background(Color.green.opacity(0.8), in: Capsule())
            }.buttonStyle(.plain)
        } else {
            Button(action: { manager.sendFriendRequest(to: u.id); HapticManager.shared.lightImpact() }) {
                Text("Add").font(.caption).bold().foregroundColor(.white).padding(.horizontal, 16).frame(height: 32)
                    .background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain)
        }
    }

    private var inviteButton: some View {
        ShareLink(item: URL(string: "https://tunahanerd7.github.io/noct/")!,
                  message: Text("Join me on Noct, see where the night is happening 🌙")) {
            HStack(spacing: 8) { Image(systemName: "paperplane.fill"); Text("Invite friends").bold() }
                .foregroundColor(NoctTheme.text).frame(maxWidth: .infinity).frame(height: 44)
                .background(Color.white.opacity(0.08), in: Capsule())
        }
    }

    private func scan() {
        Task {
            let store = CNContactStore()
            let granted = (try? await store.requestAccess(for: .contacts)) ?? false
            guard granted else { state = .denied; return }
            state = .scanning
            await manager.syncContactIndex()
            results = await manager.findContactFriends()
            withAnimation { state = .done }
        }
    }
}

/// Tam sayfa: rehberden arkadaş bul
struct ContactFriendsView: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                ContactFriendsPanel(manager: manager).padding()
            }
            .background(NoctTheme.bg)
            .navigationTitle("From contacts").navigationBarTitleDisplayMode(.inline)
        }
    }
}
