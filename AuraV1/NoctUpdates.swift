import SwiftUI
import FirebaseFirestore
import Combine

// MARK: - DUYURULAR ("Takipçilerine duyur")
// Mekân ve sanatçılar takipçilerine günde 1 duyuru gönderir (belge kimliği = gün → ikinci gönderim mümkün değil).
// Takipçiler NoctNoct → GÜNCELLEMELER bölümünde ve Bu Gece'nin üstünde görür.
// Yollar: businesses/{mekân}/announcements/{gün}  ·  creators/{sanatçı}/announcements/{gün}

struct NoctAnnouncement: Codable, Identifiable, Hashable {
    var id: String = ""                 // gün: "2026-11-13"
    var sourceType: String              // venue / artist
    var sourceId: String
    var sourceName: String
    var authorId: String
    var text: String
    var eventId: String? = nil
    var eventVenueId: String? = nil
    var eventTitle: String? = nil
    var createdAt: Date = Date()
    var views: Int? = nil

    var key: String { "\(sourceType)_\(sourceId)_\(id)" }
    var collectionPath: String { sourceType == "venue" ? "businesses" : "creators" }
}

enum AnnounceSource: Identifiable {
    case venue(id: String, name: String)
    case artist(NoctCreator)
    var id: String {
        switch self { case .venue(let i, _): return "v_" + i; case .artist(let c): return "a_" + c.id }
    }
    var type: String { if case .venue = self { return "venue" } else { return "artist" } }
    var sourceId: String { switch self { case .venue(let i, _): return i; case .artist(let c): return c.id } }
    var name: String { switch self { case .venue(_, let n): return n; case .artist(let c): return c.name } }
    var collection: String { type == "venue" ? "businesses" : "creators" }
}

extension NoctManager {
    private var ufs: Firestore { Firestore.firestore() }

    // MARK: Okunanlar (bu telefonda)
    private var seenUpdateKeys: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "noct.seenUpdates") ?? []) }
        set { UserDefaults.standard.set(Array(newValue.suffix(300)), forKey: "noct.seenUpdates") }
    }
    func isUpdateSeen(_ a: NoctAnnouncement) -> Bool { seenUpdateKeys.contains(a.key) }
    var unreadUpdatesCount: Int { updates.filter { !isUpdateSeen($0) }.count }

    /// Gördüm: bir kez görüntülenme sayacı +1
    func markUpdateSeen(_ a: NoctAnnouncement) {
        guard !isUpdateSeen(a) else { return }
        var s = seenUpdateKeys; s.insert(a.key); seenUpdateKeys = s
        objectWillChange.send()
        // Görüntülenmeyi sunucu sayar (kişi başına bir kez)
        notify("stat", ref: ["kind": "annView", "col": a.collectionPath, "id": a.sourceId, "ann": a.id])
    }

    /// Takip ettiğim mekân ve sanatçıların son 3 günlük duyuruları
    func loadUpdates(force: Bool = false) {
        guard let me = currentUser, throttle("updates", every: 600, force: force) else { return }
        let sources: [(String, String)] = (me.followedVenues ?? []).map { ("businesses", $0) } + (me.followingCreators ?? []).map { ("creators", $0) }
        guard !sources.isEmpty else { updates = []; return }
        Task {
            var out: [NoctAnnouncement] = []
            let cutoff = Date().addingTimeInterval(-3 * 86400)
            for (col, id) in sources.prefix(60) {
                if let s = try? await ufs.collection(col).document(id).collection("announcements")
                    .order(by: "createdAt", descending: true).limit(to: 2).getDocuments() {
                    for d in s.documents {
                        if var a = try? d.data(as: NoctAnnouncement.self), a.createdAt > cutoff { a.id = d.documentID; out.append(a) }
                    }
                }
            }
            updates = out.sorted { $0.createdAt > $1.createdAt }
        }
    }

    /// Bugünkü duyuru (varsa) ve son duyurular
    func fetchMyAnnouncements(_ src: AnnounceSource) async -> [NoctAnnouncement] {
        guard let s = try? await ufs.collection(src.collection).document(src.sourceId).collection("announcements")
            .order(by: "createdAt", descending: true).limit(to: 7).getDocuments() else { return [] }
        return s.documents.compactMap { d in var a = try? d.data(as: NoctAnnouncement.self); a?.id = d.documentID; return a }
    }

    func postAnnouncement(_ src: AnnounceSource, text: String, event: FollowedEvent?) async -> String? {
        guard let me = currentUser?.id else { return String(localized: "Sign in first.") }
        let t = NoctFilter.clean(text.trimmingCharacters(in: .whitespacesAndNewlines))
        guard !t.isEmpty else { return String(localized: "Write a message.") }
        let day = noctDayKey()
        var a = NoctAnnouncement(id: day, sourceType: src.type, sourceId: src.sourceId, sourceName: src.name, authorId: me, text: String(t.prefix(280)))
        if let e = event { a.eventId = e.event.id.uuidString; a.eventVenueId = e.spot.id; a.eventTitle = e.event.title }
        a.views = 0
        let ref = ufs.collection(src.collection).document(src.sourceId).collection("announcements").document(day)
        if let ex = try? await ref.getDocument(), ex.exists { return String(localized: "You already sent today's update. You can send a new one tomorrow.") }
        do {
            try await ref.setData(from: a)
            HapticManager.shared.simpleSuccess()
            // Takipçilere bildirim (sunucu duyuruyu ve yazarını doğrular)
            notify("announcement", ref: ["col": src.collection, "id": src.sourceId, "day": day])
            return nil
        } catch { return String(localized: "Couldn't send: \(error.localizedDescription)") }
    }

    /// Mekân takipçileri (sadece ekip görür)
    func fetchVenueFollowers(_ venueId: String) async -> [User] {
        guard let s = try? await ufs.collection("users").whereField("followedVenues", arrayContains: venueId).limit(to: 300).getDocuments() else { return [] }
        return s.documents.compactMap { try? $0.data(as: User.self) }
    }
}

// MARK: - Duyuru gönder (mekân / sanatçı)
struct AnnounceSheet: View {
    @ObservedObject var manager: NoctManager
    let source: AnnounceSource
    let followerCount: Int
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var eventKey = ""
    @State private var past: [NoctAnnouncement] = []
    @State private var loaded = false
    @State private var sending = false
    @State private var error: String?
    @FocusState private var focused: Bool
    @State private var kind = 0     // 0 etkinlik, 1 fırsat, 2 haber/değişiklik, 3 son dakika

    private static let kinds: [(icon: String, title: LocalizedStringKey, sub: LocalizedStringKey)] = [
        ("calendar.badge.plus", "An event", "New date, lineup, tickets"),
        ("gift.fill", "An offer", "Free entry, treats, guest list"),
        ("megaphone.fill", "News", "New hours, new menu, a change"),
        ("clock.badge.exclamationmark.fill", "Last minute", "Doors open, almost full")
    ]
    private var placeholder: LocalizedStringKey {
        switch kind {
        case 0: return "e.g. Saturday we host … Doors 22:00, tickets in the link."
        case 1: return "e.g. Free entry before midnight tonight for Noct followers."
        case 2: return "e.g. From this week we're open on Sundays too."
        default: return "e.g. Doors are open, the terrace is filling up fast."
        }
    }

    private var events: [FollowedEvent] {
        switch source {
        case .venue(let id, _):
            guard let s = manager.activeHotspots.first(where: { $0.id == id }) else { return [] }
            return s.events.activeEvents.filter { !$0.cancelled && $0.endTime > Date() }.sorted { $0.startTime < $1.startTime }.map { FollowedEvent(spot: s, event: $0) }
        case .artist(let c): return manager.creatorEvents(c.id)
        }
    }
    private var todaySent: NoctAnnouncement? { past.first { $0.id == noctDayKey() } }
    private var earlier: [NoctAnnouncement] { past.filter { $0.id != noctDayKey() } }
    private var picked: FollowedEvent? { events.first { $0.id == eventKey } }
    private var canSend: Bool { !sending && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private var templates: [String] {
        let e = picked
        switch kind {
        case 0:
            if let e = e {
                return [String(localized: "🔥 \(e.event.title) is on \(e.event.startTime.formatted(.dateTime.weekday(.wide).hour().minute())). See you there!"),
                        String(localized: "🎟️ Last tickets left for \(e.event.title)"),
                        String(localized: "🪩 New lineup is out, check our events")]
            }
            return [String(localized: "🪩 New lineup is out, check our events"), String(localized: "🔥 Big night tonight, don't miss it")]
        case 1:
            return [String(localized: "🎁 First 50 people skip the line tonight"),
                    String(localized: "📍 Guest list is open, message us to get on it"),
                    String(localized: "🎟️ Free entry before midnight tonight")]
        case 2:
            return [String(localized: "🕘 We have new opening hours, check our page"),
                    String(localized: "🍸 New menu is out, come try it")]
        default:
            if let e = e {
                return [String(localized: "⏰ Doors open at \(e.event.startTime.formatted(date: .omitted, time: .shortened)) for \(e.event.title)"),
                        String(localized: "🔥 Tonight: \(e.event.title). See you on the floor!")]
            }
            return [String(localized: "🚪 Doors are open, come early"), String(localized: "🔥 Filling up fast, come now")]
        }
    }

    var body: some View {
        NoctPage(title: "Announce", subtitle: String(localized: "One short message to everyone who follows \(source.name)."), onClose: { dismiss() }) {
            if let e = error {
                Text(e).font(.caption).foregroundColor(.red)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            if !loaded {
                ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
            } else if let t = todaySent {
                sentCard(t)
            } else {
                composer
            }
            if !earlier.isEmpty {
                NoctListSection(title: "EARLIER", trailing: "\(earlier.count)") {
                    ForEach(Array(earlier.enumerated()), id: \.element.id) { i, a in
                        if i > 0 { NoctRowDivider(inset: 12) }
                        VStack(alignment: .leading, spacing: 5) {
                            Text(a.text).font(.subheadline).foregroundColor(NoctTheme.text).lineLimit(3)
                            HStack(spacing: 6) {
                                Text(a.createdAt.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))).font(.caption2).foregroundColor(NoctTheme.secondaryText)
                                if let et = a.eventTitle { Text("· \(et)").font(.caption2).foregroundColor(TonightStyle.lilac).lineLimit(1) }
                                Spacer()
                                Label("\(a.views ?? 0)", systemImage: "eye.fill").font(.caption2).bold().foregroundColor(NoctTheme.secondaryText)
                            }
                        }.padding(.horizontal, 12).padding(.vertical, 10)
                    }
                }
            }
            Color.clear.frame(height: todaySent == nil && loaded ? 70 : 0)
        }
        .safeAreaInset(edge: .bottom) {
            if loaded && todaySent == nil {
                Button(action: send) {
                    HStack(spacing: 8) {
                        if sending { ProgressView().tint(.white) } else { Image(systemName: "megaphone.fill") }
                        Text(followerCount == 1 ? String(localized: "Send to 1 follower") : String(localized: "Send to \(followerCount) followers"))
                    }
                    .font(.noct(16, .heavy)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .background(canSend ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
                }
                .buttonStyle(.plain).disabled(!canSend)
                .padding(.horizontal).padding(.top, 8).padding(.bottom, 6)
                .background(LinearGradient(colors: [NoctTheme.bg.opacity(0), NoctTheme.bg], startPoint: .top, endPoint: .center).ignoresSafeArea())
            }
        }
        .presentationDragIndicator(.visible)
        .task { past = await manager.fetchMyAnnouncements(source); loaded = true }
    }

    // MARK: Yazma alanı
    @ViewBuilder private var composer: some View {
        // Ne işe yarar
        VStack(alignment: .leading, spacing: 8) {
            Text("What is this?").font(.noct(15, .heavy)).foregroundColor(NoctTheme.text)
            explain("bell.badge.fill", "Your \(followerCount) followers get a notification with your message.")
            explain("rectangle.stack.fill", "It also shows as a card on their home page for 3 days.")
            explain("1.circle.fill", "One a day, so people don't mute you. Make it count.")
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

        // Ne duyuruyorsun?
        VStack(alignment: .leading, spacing: 10) {
            Text("WHAT ARE YOU ANNOUNCING?").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                ForEach(Self.kinds.indices, id: \.self) { i in
                    let k = Self.kinds[i]
                    Button(action: { withAnimation(.easeInOut(duration: 0.15)) { kind = i; if i == 1 || i == 2 { eventKey = "" } } }) {
                        VStack(alignment: .leading, spacing: 6) {
                            Image(systemName: k.icon).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                                .frame(width: 34, height: 34).background(kind == i ? AnyShapeStyle(Color.white.opacity(0.22)) : AnyShapeStyle(TonightStyle.grad), in: Circle())
                            Text(k.title).font(.noct(15, .bold)).foregroundColor(.white)
                            Text(k.sub).font(.caption2).foregroundColor(.white.opacity(0.75)).lineLimit(1)
                        }
                        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                        .background(kind == i ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }.buttonStyle(.plain)
                }
            }
        }

        // Etkinlik ekle
        if !events.isEmpty && (kind == 0 || kind == 3) {
            VStack(alignment: .leading, spacing: 10) {
                Text("WHICH EVENT?").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(events.prefix(10)) { f in
                            let on = eventKey == f.id
                            Button(action: { withAnimation { eventKey = on ? "" : f.id } }) {
                                VStack(alignment: .leading, spacing: 6) {
                                    EventPosterFill(venueId: f.spot.id, event: f.event, fallbackLogo: f.spot.img)
                                        .frame(width: 120, height: 90).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    Text(f.event.title).font(.noct(12, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                    Text(f.event.startTime.formatted(.dateTime.weekday(.abbreviated).hour().minute())).font(.caption2).foregroundColor(TonightStyle.lilac)
                                }
                                .frame(width: 120).padding(8)
                                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.clear), lineWidth: 2))
                                .overlay(alignment: .topTrailing) {
                                    if on {
                                        Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundColor(.white)
                                            .frame(width: 22, height: 22).background(TonightStyle.grad, in: Circle()).padding(12)
                                    }
                                }
                            }.buttonStyle(.plain)
                        }
                    }.padding(.vertical, 3).padding(.horizontal, 2)
                }
            }
        }

        // Mesaj
        VStack(alignment: .leading, spacing: 10) {
            Text("MESSAGE").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(templates, id: \.self) { t in
                        Button(action: { text = t; HapticManager.shared.lightImpact() }) {
                            Text(t).font(.noct(12, .semibold)).foregroundColor(.white).lineLimit(1)
                                .padding(.horizontal, 12).frame(height: 32).background(Color.white.opacity(0.08), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }.padding(.vertical, 2)
            }
            VStack(alignment: .trailing, spacing: 6) {
                TextField(placeholder, text: $text, axis: .vertical)
                    .lineLimit(4...8).focused($focused)
                    .foregroundColor(NoctTheme.text)
                    .onChange(of: text) { _, v in if v.count > 280 { text = String(v.prefix(280)) } }
                Text("\(text.count)/280").font(.caption2).monospacedDigit()
                    .foregroundColor(text.count > 250 ? .orange : NoctTheme.secondaryText)
            }
            .padding(14)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(focused ? TonightStyle.lilac.opacity(0.5) : Color.clear, lineWidth: 1))
        }

        // Bildirim önizlemesi
        VStack(alignment: .leading, spacing: 10) {
            Text("HOW IT LOOKS").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            HStack(alignment: .top, spacing: 10) {
                Text("N").font(.noct(18, .black)).foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text("📣 \(source.name)").font(.noct(14, .bold)).foregroundColor(.white).lineLimit(1)
                        Spacer()
                        Text("now").font(.caption2).foregroundColor(.white.opacity(0.6))
                    }
                    Text(text.isEmpty ? String(localized: "Your message shows here") : text)
                        .font(.noct(14, .regular)).foregroundColor(.white.opacity(text.isEmpty ? 0.5 : 0.9)).lineLimit(4)
                    if let e = picked {
                        Text("\(e.event.title) · \(e.event.startTime.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                            .font(.caption2).foregroundColor(.white.opacity(0.6)).lineLimit(1)
                    }
                }
            }
            .padding(12)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func explain(_ icon: String, _ t: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 12, weight: .bold)).foregroundColor(TonightStyle.lilac).frame(width: 18)
            Text(t).font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func sentCard(_ t: NoctAnnouncement) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(TonightStyle.grad)
                Text("TODAY'S UPDATE IS OUT").font(.noct(12, .heavy)).kerning(1.4).foregroundColor(TonightStyle.lilac)
            }
            Text(t.text).font(.noct(17, .semibold)).foregroundColor(NoctTheme.text)
            if let et = t.eventTitle { Label(et, systemImage: "star.fill").font(.caption).bold().foregroundColor(TonightStyle.lilac) }
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(t.views ?? 0)").font(.noct(26, .black, design: .rounded)).foregroundColor(NoctTheme.text)
                    Text("Seen").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(followerCount)").font(.noct(26, .black, design: .rounded)).foregroundColor(NoctTheme.text)
                    Text("Followers").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
                Spacer()
            }
            Text("You can send the next one tomorrow.").font(.caption).foregroundColor(NoctTheme.secondaryText)
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(TonightStyle.lilac.opacity(0.35), lineWidth: 1))
    }

    private func send() {
        guard canSend else { return }
        sending = true
        Task {
            error = await manager.postAnnouncement(source, text: text, event: picked)
            sending = false
            if error == nil { dismiss() }
        }
    }
}

// MARK: - Takipçilerin gördüğü güncellemeler
struct UpdateCard: View {
    @ObservedObject var manager: NoctManager
    let a: NoctAnnouncement
    var onOpenEvent: (FollowedEvent) -> Void = { _ in }
    var onOpenSource: () -> Void = {}

    private var sourceImg: String {
        if a.sourceType == "venue" { return manager.activeHotspots.first { $0.id == a.sourceId }?.img ?? "" }
        return manager.creator(a.sourceId)?.img ?? ""
    }
    private var event: FollowedEvent? {
        guard let v = a.eventVenueId, let e = a.eventId, let s = manager.activeHotspots.first(where: { $0.id == v }),
              let ev = s.events.first(where: { $0.id.uuidString == e }) else { return nil }
        return FollowedEvent(spot: s, event: ev)
    }

    var body: some View {
        let unread = !manager.isUpdateSeen(a)
        VStack(alignment: .leading, spacing: 10) {
            Button(action: onOpenSource) {
                HStack(spacing: 10) {
                    Group {
                        if a.sourceType == "venue" {
                            if let ui = NoctImageCache.shared.image(for: sourceImg) {
                                Image(uiImage: ui).resizable().scaledToFill()
                            } else { ZStack { NoctTheme.bg; Image(systemName: "building.2.fill").foregroundColor(NoctTheme.secondaryText) } }
                        } else {
                            ProfileCircle(imgBase64: sourceImg, size: 38, fallbackIcon: "music.mic")
                        }
                    }
                    .frame(width: 38, height: 38)
                    .clipShape(a.sourceType == "venue" ? AnyShape(RoundedRectangle(cornerRadius: 10, style: .continuous)) : AnyShape(Circle()))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(a.sourceName).font(.subheadline).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                            Image(systemName: "megaphone.fill").font(.system(size: 10)).foregroundColor(TonightStyle.lilac)
                        }
                        Text(a.createdAt.formatted(.relative(presentation: .named))).font(.caption2).foregroundColor(NoctTheme.secondaryText)
                    }
                    Spacer()
                    if unread { Circle().fill(TonightStyle.grad).frame(width: 9, height: 9) }
                }
            }.buttonStyle(.plain)
            Text(a.text).font(.subheadline).foregroundColor(NoctTheme.text).fixedSize(horizontal: false, vertical: true)
            if let f = event {
                Button(action: { onOpenEvent(f) }) {
                    HStack(spacing: 10) {
                        EventPosterFill(venueId: f.spot.id, event: f.event, fallbackLogo: f.spot.img)
                            .frame(width: 40, height: 52).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(f.event.title).font(.caption).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                            Text("\(f.spot.name) · \(f.event.startTime.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                                .font(.caption2).foregroundColor(TonightStyle.lilac).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                    .padding(8).background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(unread ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.clear), lineWidth: 1.2))
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { manager.markUpdateSeen(a) } }
    }
}

/// Tüm güncellemeler
struct UpdatesSheet: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var eventDetail: FollowedEvent?
    @State private var venue: NoctSpot?
    @State private var artist: String?
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    if manager.updates.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "megaphone").font(.system(size: 34)).foregroundColor(NoctTheme.secondaryText)
                            Text("No updates yet").font(.headline).foregroundColor(NoctTheme.text)
                            Text("Follow venues and artists to get their news here.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }.padding(.top, 60)
                    }
                    ForEach(manager.updates) { a in
                        UpdateCard(manager: manager, a: a, onOpenEvent: { eventDetail = $0 }, onOpenSource: { open(a) })
                    }
                }.padding()
            }
            .background(NoctTheme.bg)
            .navigationTitle("Updates").navigationBarTitleDisplayMode(.inline)
            .refreshable { manager.loadUpdates(force: true) }
            .sheet(item: $eventDetail) { f in NoctSheetWrap {
                EventDetailModal(event: f.event, venueId: f.spot.id, featured: f.spot.isFeatured(f.event), onTicketTap: { manager.recordTicketClick(f.spot.id) }, manager: manager, spot: f.spot)
            } }
            .sheet(item: $venue) { s in NoctSheetWrap { VenueDetailView(manager: manager, spot: s, showAuthFlow: .constant(false)) } }
            .sheet(item: Binding(get: { artist.map { IdBox(id: $0) } }, set: { artist = $0?.id })) { b in NoctSheetWrap { CreatorProfileView(manager: manager, creatorId: b.id) } }
        }
    }
    private func open(_ a: NoctAnnouncement) {
        if a.sourceType == "venue" { venue = manager.activeHotspots.first { $0.id == a.sourceId } } else { artist = a.sourceId }
    }
}

/// Mekân takipçileri listesi (sadece ekip)
struct VenueFollowersSheet: View {
    @ObservedObject var manager: NoctManager
    let venueId: String
    @Environment(\.dismiss) private var dismiss
    @State private var users: [User] = []
    @State private var loaded = false
    @State private var profile: User?
    var body: some View {
        NoctPage(title: "Followers", subtitle: loaded ? String(localized: "\(users.count) followers") : nil, onClose: { dismiss() }) {
            NoctListSection(footer: "Only your team sees this list.") {
                if !loaded {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
                } else if users.isEmpty {
                    NoctEmptyState(icon: "heart.fill", title: "No followers yet",
                                   text: "Share your venue page and post updates to grow your followers.")
                }
                ForEach(Array(users.enumerated()), id: \.element.id) { i, u in
                    NoctPersonRow(user: u, subtitle: nil, subtitleColor: TonightStyle.lilac,
                                  onTap: { profile = u }) {
                        Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                    if i < users.count - 1 { NoctRowDivider() }
                }
            }
        }
        .task {
            users = await manager.fetchVenueFollowers(venueId)
                .sorted { $0.username.lowercased() < $1.username.lowercased() }
            loaded = true
        }
        .sheet(item: $profile) { it in NoctSheetWrap { UserProfileView(manager: manager, user: it) } }
    }
}
