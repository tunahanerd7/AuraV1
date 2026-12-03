import SwiftUI

// MARK: - PAYLAŞIM LİNKLERİ
// Paylaşılan link: https://tunahanerd7.github.io/noct/go.html?t=e&v=<mekân>&id=<etkinlik>
// Web sayfası uygulamayı noct://e/<mekân>/<etkinlik> ile açar; uygulama yoksa indirme sayfasına yönlendirir.

enum NoctLink: Identifiable, Equatable {
    case venue(String)
    case event(venueId: String, eventId: String)
    case plan(String)
    case user(String)
    case creator(String)
    case chat(String)      // bildirimden: o arkadaşla sohbet
    case admin             // bildirimden: admin paneli (sadece adminde açılır)
    case share(String)     // hatırlatmadan: o mekânda an bırak
    case reservation(venueId: String, resId: String)   // bildirimden: rezervasyon sohbeti

    var id: String {
        switch self {
        case .venue(let v): return "v_\(v)"
        case .event(let v, let e): return "e_\(v)_\(e)"
        case .plan(let p): return "p_\(p)"
        case .user(let u): return "u_\(u)"
        case .creator(let c): return "c_\(c)"
        case .chat(let u): return "m_\(u)"
        case .admin: return "admin"
        case .share(let v): return "s_\(v)"
        case .reservation(_, let r): return "r_\(r)"
        }
    }

    static let web = "https://tunahanerd7.github.io/noct/go.html"

    /// Paylaşılacak web linki
    var shareURL: URL {
        var c = URLComponents(string: NoctLink.web)!
        switch self {
        case .venue(let v): c.queryItems = [URLQueryItem(name: "t", value: "v"), URLQueryItem(name: "v", value: v)]
        case .event(let v, let e): c.queryItems = [URLQueryItem(name: "t", value: "e"), URLQueryItem(name: "v", value: v), URLQueryItem(name: "id", value: e)]
        case .plan(let p): c.queryItems = [URLQueryItem(name: "t", value: "p"), URLQueryItem(name: "id", value: p)]
        case .user(let u): c.queryItems = [URLQueryItem(name: "t", value: "u"), URLQueryItem(name: "id", value: u)]
        case .creator(let a): c.queryItems = [URLQueryItem(name: "t", value: "c"), URLQueryItem(name: "id", value: a)]
        case .chat(let u): c.queryItems = [URLQueryItem(name: "t", value: "u"), URLQueryItem(name: "id", value: u)]
        case .admin: c.queryItems = []
        case .share(let v): c.queryItems = [URLQueryItem(name: "t", value: "v"), URLQueryItem(name: "v", value: v)]
        case .reservation(let v, _): c.queryItems = [URLQueryItem(name: "t", value: "v"), URLQueryItem(name: "v", value: v)]
        }
        return c.url!
    }

    /// noct://e/<mekân>/<etkinlik>, noct://v/<mekân>, noct://p/<plan> ya da web linkinin kendisi
    init?(url: URL) {
        if url.scheme == "noct" {
            let parts = ([url.host ?? ""] + url.pathComponents.filter { $0 != "/" }).filter { !$0.isEmpty }
            switch (parts.first, parts.count) {
            case ("v", 2): self = .venue(parts[1])
            case ("e", 3): self = .event(venueId: parts[1], eventId: parts[2])
            case ("p", 2): self = .plan(parts[1])
            case ("u", 2): self = .user(parts[1])
            case ("c", 2): self = .creator(parts[1])
            case ("m", 2): self = .chat(parts[1])
            case ("admin", 1): self = .admin
            case ("share", 2): self = .share(parts[1])
            case ("r", 3): self = .reservation(venueId: parts[1], resId: parts[2])
            default: return nil
            }
            return
        }
        guard let c = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let q = Dictionary((c.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        switch q["t"] {
        case "v": guard let v = q["v"], !v.isEmpty else { return nil }; self = .venue(v)
        case "e": guard let v = q["v"], let e = q["id"], !v.isEmpty, !e.isEmpty else { return nil }; self = .event(venueId: v, eventId: e)
        case "p": guard let p = q["id"], !p.isEmpty else { return nil }; self = .plan(p)
        case "u": guard let u = q["id"], !u.isEmpty else { return nil }; self = .user(u)
        case "c": guard let c = q["id"], !c.isEmpty else { return nil }; self = .creator(c)
        default: return nil
        }
    }
}

extension NoctManager {
    func shareText(event e: NoctEvent, spot: NoctSpot) -> String {
        let when = e.startTime.formatted(.dateTime.weekday(.abbreviated).day().month().hour().minute())
        return String(localized: "🔥 \(e.title) @ \(spot.name) · \(when)\nSee who's going on Noct:")
    }
    func shareText(venue s: NoctSpot) -> String {
        String(localized: "📍 \(s.name) on Noct, see what's on tonight:")
    }
    func shareText(plan p: NoctPlan) -> String {
        String(localized: "🌙 Join our plan on Noct: \(p.isVoting ? String(localized: "where are we going?") : p.venueName) · \(p.whenText)")
    }
}

/// Paylaş butonu (yuvarlak)
struct NoctShareButton: View {
    let link: NoctLink
    let text: String
    var size: CGFloat = 40
    var body: some View {
        ShareLink(item: link.shareURL, message: Text(text)) {
            Image(systemName: "square.and.arrow.up").font(.system(size: size * 0.4, weight: .semibold)).foregroundColor(.white)
                .frame(width: size, height: size).background(.ultraThinMaterial, in: Circle())
        }
    }
}

// MARK: - Linkle açılan ekran
struct DeepLinkSheet: View {
    @ObservedObject var manager: NoctManager
    let link: NoctLink
    @Binding var showAuthFlow: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        switch link {
        case .venue(let v):
            if let s = manager.activeHotspots.first(where: { $0.id == v }) {
                VenueDetailView(manager: manager, spot: s, showAuthFlow: $showAuthFlow)
            } else { missing }
        case .event(let v, let e):
            if let s = manager.activeHotspots.first(where: { $0.id == v }),
               let ev = s.events.first(where: { $0.id.uuidString == e }) {
                EventDetailModal(event: ev, venueId: s.id, featured: s.isFeatured(ev), onTicketTap: { manager.recordTicketClick(s.id) }, manager: manager, spot: s)
            } else if let s = manager.activeHotspots.first(where: { $0.id == v }) {
                VenueDetailView(manager: manager, spot: s, showAuthFlow: $showAuthFlow)
            } else { missing }
        case .plan(let p):
            if manager.isGuest {
                VStack(spacing: 14) {
                    Image(systemName: "calendar.badge.plus").font(.system(size: 44)).foregroundStyle(TonightStyle.grad)
                    Text("Sign in to join this plan").font(.headline).foregroundColor(NoctTheme.text)
                    Button("Sign in") { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showAuthFlow = true } }.bold()
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(NoctTheme.bg)
            } else if let plan = manager.recentPlans.first(where: { $0.id == p }) ?? manager.friendPlans.first(where: { $0.id == p }) {
                PlanDetailView(manager: manager, plan: plan)
            } else { missing }
        case .user(let u):
            LinkedProfileView(manager: manager, userId: u)
        case .creator(let c):
            CreatorProfileView(manager: manager, creatorId: c, showAuthFlow: $showAuthFlow)
        case .chat(let u):
            if let f = manager.friends.first(where: { $0.id == u }) {
                NavigationStack { ChatView(manager: manager, friend: f) }
            } else {
                LinkedProfileView(manager: manager, userId: u)
            }
        case .admin:
            notFound   // yönetim web panelinde
        case .reservation(let v, let r):
            // Misafirsem kendi rezervasyonum, ekipteysem mekân tarafı
            let mine = manager.myReservations.contains { $0.id == r }
            NavigationStack { ReservationChatView(manager: manager, venueId: v, resId: r, asVenue: !mine) }
        case .share(let v):
            // Hâlâ oradaysan doğrudan kamera; değilsen mekân sayfası
            if let sp = manager.activeHotspots.first(where: { $0.id == v }) {
                if manager.currentVenueId == v && !manager.isGuest { ShareMomentSheet(manager: manager, spot: sp) }
                else { VenueDetailView(manager: manager, spot: sp, showAuthFlow: $showAuthFlow) }
            } else { missing }
        }
    }

    @ViewBuilder
    private var missing: some View {
        if manager.activeHotspots.isEmpty {
            ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(NoctTheme.bg)
        } else {
            notFound
        }
    }
    private var notFound: some View {
        VStack(spacing: 12) {
            Image(systemName: "link.badge.plus").font(.system(size: 40)).foregroundColor(NoctTheme.secondaryText)
            Text("This link has expired or isn't available.").font(.headline).foregroundColor(NoctTheme.text).multilineTextAlignment(.center)
            Button("Close") { dismiss() }.bold().padding(.top, 6)
        }
        .padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(NoctTheme.bg)
    }
}
