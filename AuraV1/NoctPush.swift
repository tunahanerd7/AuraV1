import SwiftUI
import UserNotifications
import Combine
import FirebaseAuth
import FirebaseFirestore
#if canImport(FirebaseMessaging)
import FirebaseMessaging
#endif

// MARK: - ANLIK BİLDİRİMLER (uygulama kapalıyken de)
// Uygulama bir şey yapınca (mesaj, arkadaşlık isteği, plan daveti, rezervasyon) Cloudflare'deki küçük sunucuya
// "şu kişiye haber ver" der. Sunucu isteği gerçekten bu kişinin yaptığını ve izinli olduğunu Firebase'den doğrular,
// bildirimi metniyle birlikte kendisi oluşturur ve Firebase Cloud Messaging (ücretsiz) ile gönderir.

/// Bildirim sunucusunun adresi (Cloudflare Worker). Boşsa bildirim gönderilmez, uygulama normal çalışır.
let noctPushURL = "https://noct-push.tunahanerd7.workers.dev/"

final class NoctPush: NSObject, ObservableObject {
    static let shared = NoctPush()
    @Published private(set) var fcmToken: String?
    // Bildirim testi ekranı için durum bilgileri
    @Published var apnsOK = false
    @Published var apnsError: String?
    @Published var tokenSaved = false
    @Published var saveError: String?
    var savedKey: String?
    var onToken: ((String) -> Void)?
    var onOpenLink: ((URL) -> Void)?
    private var pendingLink: URL?

    func setToken(_ t: String?) {
        fcmToken = t
        if let t = t { onToken?(t) }
    }
    /// Bildirime dokunuldu: uygulama hazırsa hemen, değilse hazır olunca aç
    func open(_ url: URL) {
        if let f = onOpenLink { f(url) } else { pendingLink = url }
    }
    func flushPending() {
        if let u = pendingLink, let f = onOpenLink { pendingLink = nil; f(u) }
    }
}

extension NoctManager {
    /// Bildirim izni varsa Apple'a kaydol (FCM jetonu bundan sonra gelir)
    func registerPush() {
        Task {
            let s = await UNUserNotificationCenter.current().notificationSettings()
            if s.authorizationStatus == .authorized || s.authorizationStatus == .provisional {
                UIApplication.shared.registerForRemoteNotifications()
            }
        }
    }

    /// Cihaz jetonunu kaydet (sadece sahibi yazabilir, kimse okuyamaz; sunucu servis hesabıyla okur)
    func savePushToken(_ token: String) async {
        guard let uid = currentUser?.id else { return }
        let lang = (Locale.current.language.languageCode?.identifier == "tr") ? "tr" : "en"
        // Her açılışta bir kez yazılır (sunucu süresi dolan kodu silmiş olabilir; telefondaki kayda güvenmiyoruz)
        let key = "\(uid)|\(token)|\(lang)"
        if NoctPush.shared.savedKey == key { NoctPush.shared.tokenSaved = true; return }
        do {
            try await Firestore.firestore().collection("pushTokens").document(uid)
                .setData(["token": token, "lang": lang, "updatedAt": FieldValue.serverTimestamp()])
            NoctPush.shared.savedKey = key
            NoctPush.shared.tokenSaved = true
            NoctPush.shared.saveError = nil
        } catch {
            NoctPush.shared.saveError = error.localizedDescription
        }
    }

    /// Çıkışta / hesap silinirken: bu cihaza artık bildirim gitmesin
    func removePushToken(uid: String) {
        Firestore.firestore().collection("pushTokens").document(uid).delete { _ in }
        NoctPush.shared.savedKey = nil
    }

    /// Sunucuya "haber ver" isteği. type: message, friendRequest, friendAccepted, planInvite, reservation, reservationStatus
    func notify(_ type: String, to: [String] = [], ref: [String: String] = [:]) {
        noctServerNotify(type, to: to, ref: ref)
    }
}

/// Sunucuya istek (giriş yapmış kişinin kimliğiyle); cevabı beklenmez. Bildirimler ve sunucunun tuttuğu sayaçlar için.
func noctServerNotify(_ type: String, to: [String] = [], ref: [String: String] = [:]) {
    guard !noctPushURL.isEmpty, let url = URL(string: noctPushURL), let user = Auth.auth().currentUser else { return }
    Task.detached {
        guard let idToken = try? await user.getIDToken() else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["type": type, "to": to, "ref": ref])
        req.timeoutInterval = 15
        _ = try? await URLSession.shared.data(for: req)
    }
}

// MARK: - Bildirim testi (Ayarlar → Bildirimler)
extension NoctManager {
    /// Admin: saatlik temizliği şimdi çalıştır (sunucu sonucu döner)
    func runServerCleanup() async -> String {
        guard isAdmin, let url = URL(string: noctPushURL), let user = Auth.auth().currentUser,
              let idToken = try? await user.getIDToken() else { return "Admins only" }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["type": "cleanup"])
        req.timeoutInterval = 30
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let j = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return "No answer from server" }
        if let e = j["error"] as? String { return e }
        let c = j["closedCheckIns"] as? Int ?? 0, f = j["fixedCounters"] as? Int ?? 0, m = j["deletedMoments"] as? Int ?? 0
        return String(localized: "Done: \(c) old check-ins closed, \(f) counters fixed, \(m) old moments deleted")
    }

    /// Kendime test bildirimi: sunucunun cevabını metin olarak döner
    func sendTestPush() async -> String {
        guard let url = URL(string: noctPushURL), let user = Auth.auth().currentUser else { return "Not signed in" }
        guard let idToken = try? await user.getIDToken() else { return "Could not get sign-in token" }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(idToken)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["type": "test"])
        req.timeoutInterval = 20
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            return "HTTP \(code): " + (String(data: data, encoding: .utf8) ?? "")
        } catch {
            return "Network error: \(error.localizedDescription)"
        }
    }
}

struct PushDiagnosticsView: View {
    @ObservedObject var manager: NoctManager
    @ObservedObject private var push = NoctPush.shared
    @State private var permission: UNAuthorizationStatus = .notDetermined
    @State private var result: String?
    @State private var testing = false

    var body: some View {
        List {
            Section(footer: Text("If a step shows ✗, send a screenshot of this screen.")) {
                row("Notification permission", ok: permission == .authorized || permission == .provisional,
                    detail: permissionText)
                row("Registered with Apple", ok: push.apnsOK, detail: push.apnsError)
                row("Device code received", ok: push.fcmToken != nil, detail: push.fcmToken.map { String($0.prefix(12)) + "…" })
                row("Saved to Noct", ok: push.tokenSaved, detail: push.saveError)
            }
            .listRowBackground(NoctRowBG())
            Section {
                if permission == .notDetermined {
                    Button("Allow notifications") {
                        Task {
                            _ = await NoctReminders.shared.requestPermission()
                            await refresh()
                        }
                    }
                } else if permission == .denied {
                    Button("Open Settings") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                }
                Button(action: retry) { Text("Register again") }
                Button(action: test) {
                    HStack {
                        Text("Send me a test notification").bold()
                        Spacer()
                        if testing { ProgressView() }
                    }
                }.disabled(testing)
                if let r = result {
                    Text(r).font(.caption.monospaced()).foregroundColor(NoctTheme.secondaryText).textSelection(.enabled)
                }
            }
            .listRowBackground(NoctRowBG())
        }
        .scrollContentBackground(.hidden).background(NoctTheme.bg)
        .navigationTitle("Notifications").navigationBarTitleDisplayMode(.inline)
        .task { await refresh() }
    }

    private var permissionText: String {
        switch permission {
        case .authorized: return "On"
        case .denied: return "Off in iPhone Settings"
        case .notDetermined: return "Not asked yet"
        case .provisional: return "Quiet"
        default: return "?"
        }
    }

    private func row(_ title: LocalizedStringKey, ok: Bool, detail: String?) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: ok ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundColor(ok ? .green : .red)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).foregroundColor(NoctTheme.text)
                if let d = detail, !d.isEmpty { Text(d).font(.caption).foregroundColor(NoctTheme.secondaryText).textSelection(.enabled) }
            }
        }
    }

    private func refresh() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }
    private func retry() {
        push.savedKey = nil
        push.tokenSaved = false
        UIApplication.shared.registerForRemoteNotifications()
        if let t = push.fcmToken { Task { await manager.savePushToken(t) } }
        #if canImport(FirebaseMessaging)
        // Eski cihaz kodunu sil ve yenisini al (Apple ortamı değiştiyse eski kod geçersiz kalır)
        Messaging.messaging().deleteToken { _ in
            Messaging.messaging().token { t, err in
                Task { @MainActor in
                    if let t = t { NoctPush.shared.setToken(t) }
                    if let err = err { NoctPush.shared.apnsError = err.localizedDescription }
                }
            }
        }
        #endif
        Task { await refresh() }
    }
    private func test() {
        testing = true; result = nil
        Task {
            result = await manager.sendTestPush()
            testing = false
        }
    }
}

// MARK: - KONU ABONELİKLERİ (duyurular ve etkinlik iptali tek seferde herkese gider)
// Takip ettiğim mekân/sanatçı ve "gidiyorum" dediğim etkinlikler için cihaz bir "konuya" abone olur.
// Sunucu o konuya tek bildirim gönderir; takipçi sayısı ne olursa olsun ücretsiz sınırlar içinde kalır.
nonisolated func noctTopicName(_ raw: String) -> String {
    let allowed = Set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.~")
    return String(raw.map { allowed.contains($0) ? $0 : "_" })
}

extension NoctManager {
    private var topicLang: String { (Locale.current.language.languageCode?.identifier == "tr") ? "tr" : "en" }

    /// Olması gereken abonelikler
    private var wantedTopics: Set<String> {
        guard let me = currentUser else { return [] }
        let l = topicLang
        var out = Set<String>()
        for v in me.followedVenues ?? [] { out.insert(noctTopicName("v_\(v)_\(l)")) }
        for c in me.followingCreators ?? [] { out.insert(noctTopicName("c_\(c)_\(l)")) }
        for g in (me.going ?? []).suffix(40) { out.insert(noctTopicName("e_\(g)_\(l)")) }
        for b in BrandStore.shared.followed { out.insert(noctTopicName("b_\(b)_\(l)")) }
        return out
    }

    /// Abonelikleri güncelle (sadece değişenler)
    func syncTopics() {
        #if canImport(FirebaseMessaging)
        guard let uid = currentUser?.id, NoctPush.shared.fcmToken != nil else { return }
        let key = "noct.topics.\(uid)"
        let have = Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
        let want = wantedTopics
        guard have != want else { return }
        for t in want.subtracting(have) { Messaging.messaging().subscribe(toTopic: t) }
        for t in have.subtracting(want) { Messaging.messaging().unsubscribe(fromTopic: t) }
        UserDefaults.standard.set(Array(want), forKey: key)
        #endif
    }

    /// Çıkışta: bu cihaz artık hiçbir konudan bildirim almasın
    func clearTopics(uid: String) {
        #if canImport(FirebaseMessaging)
        let key = "noct.topics.\(uid)"
        for t in UserDefaults.standard.stringArray(forKey: key) ?? [] { Messaging.messaging().unsubscribe(fromTopic: t) }
        UserDefaults.standard.removeObject(forKey: key)
        #endif
    }

    /// Etkinlik iptali: "gidiyorum" diyenlere haber ver (kayıt sunucuya ulaşsın diye kısa gecikmeyle)
    func notifyEventCancelled(venueId: String, event: NoctEvent) {
        let occ = occurrenceKey(event)
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            self?.notify("eventCancelled", ref: ["venueId": venueId, "occ": occ])
        }
    }
}
