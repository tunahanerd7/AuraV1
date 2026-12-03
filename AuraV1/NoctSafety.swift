import SwiftUI
import FirebaseFirestore
import CoreLocation
import UserNotifications

// MARK: - GÜVENLİ GECE + YARDIM
// Seçtiğin arkadaşlar, eve varana kadar nerede olduğunu (mekân + konum) görür. Başka kimse görmez.
// "Eve vardım" deyince paylaşım biter ve arkadaşlarına mesaj gider.
// Konum uygulama açıkken güncellenir (en fazla 2 dakikada bir).

struct SafetyShare: Codable, Identifiable, Equatable {
    var userId: String
    var username: String
    var to: [String]
    var startedAt: Date
    var until: Date
    var active: Bool
    var lat: Double? = nil
    var lon: Double? = nil
    var at: Date? = nil
    var venueName: String? = nil
    var id: String { userId }
    var isLive: Bool { active && until > Date() }
    var mapsURL: URL? {
        guard let lat = lat, let lon = lon else { return nil }
        return URL(string: "https://maps.apple.com/?ll=\(lat),\(lon)&q=\(username.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "Noct")")
    }
}

extension NoctManager {
    private var safetyRef: DocumentReference? {
        guard let uid = currentUser?.id else { return nil }
        return Firestore.firestore().collection("users").document(uid).collection("safety").document("current")
    }

    /// Güvendiğin arkadaşlar (bu telefonda hatırlanır)
    var trustedFriends: [String] {
        get { UserDefaults.standard.stringArray(forKey: "noct.trusted") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "noct.trusted") }
    }

    func loadMySafety() {
        guard let ref = safetyRef, throttle("mySafety", every: 120) else { return }
        Task {
            let d = try? await ref.getDocument()
            let s = (d?.exists ?? false) ? (try? d?.data(as: SafetyShare.self)) : nil
            mySafety = (s?.isLive ?? false) ? s : nil
            setSafetyBackgroundLocation(mySafety != nil)
        }
    }

    /// Güvenli geceyi başlatır. Kayıt SUNUCUYA ulaşmadan "açık" gösterilmez ve arkadaşlara mesaj gitmez.
    /// Başarısızlıkta kullanıcıya gösterilecek hata metnini döner (nil = başarılı).
    @discardableResult
    func startSafeNight(to friends: [String], until: Date) async -> String? {
        guard let u = currentUser, let ref = safetyRef, !friends.isEmpty else {
            return String(localized: "Pick at least one friend.")
        }
        trustedFriends = friends
        var s = SafetyShare(userId: u.id, username: u.username, to: friends, startedAt: Date(), until: until, active: true)
        if let loc = userLocation { s.lat = loc.coordinate.latitude; s.lon = loc.coordinate.longitude; s.at = Date() }
        s.venueName = currentVenueId.flatMap { v in activeHotspots.first { $0.id == v }?.name }
        do {
            try await Self.writeConfirmed(ref, s, timeout: 15)
        } catch {
            return String(localized: "Safe night couldn't start. Your friends were not notified. Check your connection and try again.")
        }
        mySafety = s
        setSafetyBackgroundLocation(true)
        lastSafetyPush = Date()
        for f in friends { sendMessage(to: f, text: String(localized: "🛡️ I'm sharing my night with you on Noct until I'm home. You'll find me at the top of NoctNoct under “Watching over”: the venue I'm at, when my location was last updated and a map button.")) }
        // Bitişe 30 dk kala hatırlat
        let c = UNMutableNotificationContent()
        c.title = String(localized: "Home safe?")
        c.body = String(localized: "Tap \"I'm home\" so your friends know you made it.")
        c.sound = .default
        let t = max(60, until.addingTimeInterval(-1800).timeIntervalSinceNow)
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: "noct.safety", content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: t, repeats: false)))
        HapticManager.shared.simpleSuccess()
        return nil
    }

    /// Yazımı yapar ve sunucunun onayını bekler. Çevrimdışıyken Firestore yazımı yerelde bekletir ve
    /// tamamlanma hiç gelmeyebilir; bu yüzden süre dolunca hata sayılır ve bekleyen yazım geri alınır.
    private static func writeConfirmed(_ ref: DocumentReference, _ s: SafetyShare, timeout: TimeInterval) async throws {
        let data = try Firestore.Encoder().encode(s)
        try await withThrowingTaskGroup(of: Void.self) { g in
            g.addTask { try await ref.setData(data) }
            g.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                throw URLError(.timedOut)
            }
            defer { g.cancelAll() }
            do { try await g.next() } catch {
                // Sunucuya ulaşmayan kayıt sonradan sessizce "açık" olmasın
                ref.updateData(["active": false]) { _ in }
                throw error
            }
        }
    }

    func endSafeNight(home: Bool) {
        guard let s = mySafety, let ref = safetyRef else { return }
        ref.updateData(["active": false]) { _ in }
        if home { for f in s.to { sendMessage(to: f, text: String(localized: "🏠 I'm home safe. Good night!")) } }
        mySafety = nil
        setSafetyBackgroundLocation(false)
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: ["noct.safety"])
        HapticManager.shared.simpleSuccess()
    }

    /// Konum değişince (en fazla 2 dk'da bir) paylaşımı güncelle
    func pushSafetyLocationIfNeeded(_ loc: CLLocation) {
        guard var s = mySafety, let ref = safetyRef else { return }
        if !s.isLive { mySafety = nil; setSafetyBackgroundLocation(false); return }
        if let last = lastSafetyPush, Date().timeIntervalSince(last) < 120 { return }
        lastSafetyPush = Date()
        s.lat = loc.coordinate.latitude; s.lon = loc.coordinate.longitude; s.at = Date()
        s.venueName = currentVenueId.flatMap { v in activeHotspots.first { $0.id == v }?.name }
        mySafety = s
        var data: [String: Any] = ["lat": s.lat!, "lon": s.lon!, "at": FieldValue.serverTimestamp()]
        data["venueName"] = s.venueName ?? FieldValue.delete()
        ref.updateData(data) { _ in }
    }

    /// Gecesini benimle paylaşan arkadaşlar
    func refreshWatching(force: Bool = false) {
        guard let me = currentUser?.id, throttle("watching", every: 120, force: force) else { return }
        let ids = friends.map(\.id)
        Task {
            var out: [SafetyShare] = []
            for id in ids {
                let ref = Firestore.firestore().collection("users").document(id).collection("safety").document("current")
                if let d = try? await ref.getDocument(), d.exists, let s = try? d.data(as: SafetyShare.self), s.isLive, s.to.contains(me) {
                    out.append(s)
                }
            }
            watchingSafety = out
            watchSafetyLive(out.map(\.userId))
        }
    }

    /// Paylaşan arkadaşların kaydını canlı dinle: "Eve vardım" deyince kart anında kalkar, konum anında güncellenir
    private func watchSafetyLive(_ ids: [String]) {
        guard let me = currentUser?.id else { return }
        for (id, l) in safetyWatchListeners where !ids.contains(id) { l.remove(); safetyWatchListeners[id] = nil }
        for id in ids where safetyWatchListeners[id] == nil {
            let ref = Firestore.firestore().collection("users").document(id).collection("safety").document("current")
            safetyWatchListeners[id] = ref.addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    if let d = snap, d.exists, let s = try? d.data(as: SafetyShare.self), s.isLive, s.to.contains(me) {
                        if let i = self.watchingSafety.firstIndex(where: { $0.userId == id }) { self.watchingSafety[i] = s }
                        else { self.watchingSafety.append(s) }
                    } else {
                        self.watchingSafety.removeAll { $0.userId == id }
                        self.safetyWatchListeners[id]?.remove(); self.safetyWatchListeners[id] = nil
                    }
                }
            }
        }
    }

    /// Yardım: o anki konumumu SEÇTİĞİM arkadaşlara mesajla gönder
    /// Konum, uygulama açıkken sürekli güncellenir (20 metrede bir); gönderilen konum basıldığı anki konumdur.
    func sendHelpMessage(to: [String]) -> Int {
        guard !to.isEmpty else { return 0 }
        trustedFriends = to
        var text = String(localized: "🆘 I need help.")
        if let loc = userLocation {
            let lat = String(format: "%.5f", loc.coordinate.latitude), lon = String(format: "%.5f", loc.coordinate.longitude)
            text += "\n" + String(localized: "My location:") + " https://maps.apple.com/?ll=\(lat),\(lon)&q=SOS"
            let age = Date().timeIntervalSince(loc.timestamp)
            if age > 120 { text += "\n" + String(localized: "(location from \(Int(age / 60)) min ago)") }
        }
        if let v = currentVenueId.flatMap({ v in activeHotspots.first { $0.id == v }?.name }) { text += " (\(v))" }
        for f in to { sendMessage(to: f, text: text) }
        HapticManager.shared.simpleSuccess()
        return to.count
    }
}

// MARK: - Güvenli gece ekranı
struct SafetySheet: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var picked: Set<String> = []
    @State private var untilHour = 5
    @State private var helpSent: Int?
    @State private var confirmHelp = false
    @State private var helpTo: Set<String> = []
    @State private var starting = false
    @State private var startError: String?

    private var untilDate: Date {
        let cal = Calendar.current
        var d = cal.date(bySettingHour: untilHour, minute: 0, second: 0, of: Date()) ?? Date()
        if d <= Date().addingTimeInterval(1800) { d = cal.date(byAdding: .day, value: 1, to: d) ?? d }
        return d
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    if let s = manager.mySafety { activeCard(s) } else { startCard }
                    helpCard
                }.padding()
            }
            .background(NoctTheme.bg)
            .navigationTitle("Safe night").navigationBarTitleDisplayMode(.inline)
            .onAppear {
                let mine = Set(manager.friends.map(\.id))
                if picked.isEmpty { picked = Set(manager.trustedFriends).intersection(mine) }
                if helpTo.isEmpty { helpTo = Set(manager.mySafety?.to ?? manager.trustedFriends).intersection(mine) }
            }
            .noctSheet(isPresented: $confirmHelp) { close in
                NoctActionSheet(close: close, actions: [
                    NoctSheetAction(icon: "location.fill", title: "Send help message", tint: .red, destructive: true) {
                        helpSent = manager.sendHelpMessage(to: Array(helpTo))
                    }
                ]) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Send your location?").font(.noct(20, .black)).foregroundColor(NoctTheme.text)
                        Text("Only to: \(helpNames)").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                }
            }
        }
    }

    private var startCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "shield.lefthalf.filled").font(.title).foregroundStyle(TonightStyle.grad)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Share your night").font(.headline).foregroundColor(NoctTheme.text)
                    Text("Friends you pick see where you are until you're home. Nobody else.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
            }
            Text("WHO").font(.caption2).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
            if manager.friends.isEmpty {
                Text("Add friends first.").font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
            ForEach(manager.friends) { f in
                Button(action: { if picked.contains(f.id) { picked.remove(f.id) } else { picked.insert(f.id) } }) {
                    HStack(spacing: 10) {
                        ProfileCircle(imgBase64: f.profileImgBase64, size: 34, fallbackIcon: "person.fill")
                        Text(f.username).foregroundColor(NoctTheme.text)
                        Spacer()
                        Image(systemName: picked.contains(f.id) ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(picked.contains(f.id) ? NoctTheme.accent : NoctTheme.secondaryText)
                    }
                }.buttonStyle(.plain)
            }
            Text("UNTIL").font(.caption2).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText).padding(.top, 4)
            HStack(spacing: 8) {
                ForEach([3, 5, 7, 9], id: \.self) { h in
                    Button(action: { untilHour = h }) {
                        InterestChip(text: String(format: "%02d:00", h), selected: untilHour == h)
                    }.buttonStyle(.plain)
                }
            }
            Button(action: {
                starting = true; startError = nil
                Task {
                    startError = await manager.startSafeNight(to: Array(picked), until: untilDate)
                    if startError != nil { HapticManager.shared.error() }
                    starting = false
                }
            }) {
                Group {
                    if starting { ProgressView().tint(.white) }
                    else { Label(startError == nil ? "Start safe night" : "Try again", systemImage: "shield.fill").bold() }
                }
                .frame(maxWidth: .infinity).frame(height: 50)
                .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 16)).foregroundColor(.white)
            }.buttonStyle(.plain).disabled(picked.isEmpty || starting).opacity(picked.isEmpty ? 0.5 : 1)
            if let e = startError {
                Label(e, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).foregroundColor(.red)
            }
            Text("Your location keeps updating even when Noct is closed, every couple of minutes. You see a blue location sign at the top while it runs. It stops when you tap “I'm home” or at the time you pick.")
                .font(.caption2).foregroundColor(NoctTheme.secondaryText)
        }
        .padding(16).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func activeCard(_ s: SafetyShare) -> some View {
        let names = s.to.compactMap { id in manager.friends.first { $0.id == id }?.username }
        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "shield.fill").font(.title2).foregroundColor(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Safe night is on").font(.headline).foregroundColor(NoctTheme.text)
                    Text("Shared with \(names.joined(separator: ", ")) · until \(s.until.formatted(date: .omitted, time: .shortened))")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
            }
            if let at = s.at {
                Text("Location updated \(at.formatted(.relative(presentation: .named)))").font(.caption2).foregroundColor(TonightStyle.lilac)
            }
            Label("Your location updates even when Noct is closed (blue sign at the top). If location is off or the phone is off, friends see your last location and when it was updated.", systemImage: "info.circle")
                .font(.caption2).foregroundColor(NoctTheme.secondaryText)
            Button(action: { manager.endSafeNight(home: true); dismiss() }) {
                Label("I'm home", systemImage: "house.fill").bold().frame(maxWidth: .infinity).frame(height: 54)
                    .background(Color.green, in: RoundedRectangle(cornerRadius: 16)).foregroundColor(.white)
            }.buttonStyle(.plain)
            Button("Stop sharing without a message") { manager.endSafeNight(home: false) }
                .font(.caption).foregroundColor(NoctTheme.secondaryText).frame(maxWidth: .infinity)
        }
        .padding(16).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var helpNames: String {
        helpTo.compactMap { id in manager.friends.first { $0.id == id }?.username }.sorted().joined(separator: ", ")
    }

    private var helpCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("NEED HELP?").font(.caption2).bold().kerning(1.5).foregroundColor(.red.opacity(0.9))
            Text("WHO GETS IT").font(.caption2).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
            if manager.friends.isEmpty {
                Text("Add friends first.").font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(manager.friends) { f in
                        let on = helpTo.contains(f.id)
                        Button(action: { if on { helpTo.remove(f.id) } else { helpTo.insert(f.id) }; HapticManager.shared.lightImpact() }) {
                            VStack(spacing: 4) {
                                ProfileCircle(imgBase64: f.profileImgBase64, size: 48, fallbackIcon: "person.fill")
                                    .overlay(Circle().stroke(on ? Color.red : Color.clear, lineWidth: 2.5))
                                    .overlay(alignment: .bottomTrailing) {
                                        if on { Image(systemName: "checkmark.circle.fill").foregroundColor(.red).background(Circle().fill(NoctTheme.bg)) }
                                    }
                                Text(verbatim: f.username).font(.caption2).foregroundColor(on ? NoctTheme.text : NoctTheme.secondaryText).lineLimit(1)
                            }.frame(width: 62)
                        }.buttonStyle(.plain)
                    }
                }
            }
            let canSend = !helpTo.isEmpty
            Button(action: { noctPresent { confirmHelp = true } }) {
                Label("Send my location to trusted friends", systemImage: "location.fill").bold().frame(maxWidth: .infinity).frame(height: 46)
                    .background(Color.red.opacity(0.15), in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.red)
            }.buttonStyle(.plain).disabled(!canSend).opacity(canSend ? 1 : 0.5)
            Text("Sends where you are right now, as a map link in your chat with each of them.").font(.caption2).foregroundColor(NoctTheme.secondaryText)
            if let loc = manager.userLocation, let u = URL(string: "https://maps.apple.com/?ll=\(loc.coordinate.latitude),\(loc.coordinate.longitude)") {
                ShareLink(item: u, message: Text("My location")) {
                    Label("Share my location another way", systemImage: "square.and.arrow.up").font(.subheadline).bold()
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14)).foregroundColor(NoctTheme.text)
                }
            }
            if let n = helpSent { Label("Sent to \(n) friends", systemImage: "checkmark.circle.fill").font(.caption).foregroundColor(.green) }
        }
        .padding(16).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// "Güvenli gece açık · Eve vardım" şeridi
struct SafetyBanner: View {
    @ObservedObject var manager: NoctManager
    var onOpen: () -> Void
    var body: some View {
        if let s = manager.mySafety, s.isLive {
            HStack(spacing: 10) {
                Image(systemName: "shield.fill").foregroundColor(.green)
                Text("Safe night on · until \(s.until.formatted(date: .omitted, time: .shortened))").font(.caption).bold().foregroundColor(NoctTheme.text)
                Spacer()
                Button(action: { manager.endSafeNight(home: true) }) {
                    Text("I'm home").font(.caption).bold().foregroundColor(.white)
                        .padding(.horizontal, 12).frame(height: 30).background(Color.green, in: Capsule())
                }.buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.vertical, 10)
            .background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .contentShape(Rectangle()).onTapGesture(perform: onOpen)
        }
    }
}

/// Gecesini benimle paylaşan arkadaşlar
struct SafetyWatchCard: View {
    @ObservedObject var manager: NoctManager
    var onMessage: (User) -> Void
    @Environment(\.openURL) private var openURL
    var body: some View {
        if !manager.watchingSafety.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label("WATCHING OVER", systemImage: "shield.lefthalf.filled").font(.caption).bold().kerning(1.5).foregroundColor(.green)
                ForEach(manager.watchingSafety) { s in
                    let f = manager.friends.first { $0.id == s.userId }
                    HStack(spacing: 10) {
                        ProfileCircle(imgBase64: f?.profileImgBase64 ?? "", size: 38, fallbackIcon: "person.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.username).bold().foregroundColor(NoctTheme.text)
                            Text(s.venueName.map { String(localized: "At \($0)") } ?? String(localized: "Out tonight"))
                                .font(.caption).foregroundColor(TonightStyle.lilac)
                            if let at = s.at {
                                Text("Updated \(at.formatted(.relative(presentation: .named)))").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                                if Date().timeIntervalSince(at) > 600 {
                                    Label("Location may be out of date. Their phone may be off or out of signal.", systemImage: "exclamationmark.triangle.fill")
                                        .font(.caption2).foregroundColor(.orange)
                                }
                            } else {
                                Text("No location yet").font(.caption2).foregroundColor(.orange)
                            }
                        }
                        Spacer()
                        if let u = s.mapsURL {
                            Button(action: { openURL(u) }) {
                                Image(systemName: "map.fill").foregroundColor(.white).frame(width: 34, height: 34).background(Color.green, in: Circle())
                            }.buttonStyle(.plain)
                        }
                        if let f = f {
                            Button(action: { onMessage(f) }) {
                                Image(systemName: "bubble.left.fill").foregroundColor(.white).frame(width: 34, height: 34).background(TonightStyle.grad, in: Circle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(14).background(Color.green.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.green.opacity(0.25), lineWidth: 1))
        }
    }
}
