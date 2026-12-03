import SwiftUI
import CoreLocation

// MARK: - MEKÂN SAYFASI (sanatçı profili ile aynı düzen)
// Kart → butonlar → bu gece (ortam + kalabalık) → fırsatlar → yaklaşan (3, tümü) → bilgi kartı → anlar
struct VenueDetailView: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    @Binding var showAuthFlow: Bool
    @Environment(\.openURL) private var openURL

    @State private var selectedEvent: NoctEvent?
    @State private var reserveEvent: NoctEvent?
    @State private var showPlanSheet = false
    @State private var showCrowd = false
    @State private var showGeneralReserve = false
    @State private var resChat: NoctResRef?
    @State private var showShare = false
    @State private var showClaim = false
    @State private var showAllEvents = false
    @State private var wallStart: MomentStart?
    @State private var photos: [NoctPhoto] = []
    @State private var viewer: ViewerItem?
    @State private var checkInMessage: String?
    @State private var showHours = false
    @State private var showMenu = false
    @State private var aboutExpanded = false
    @State private var showLogoChoice = false
    
    private func openLogo() {
        if let ui = NoctImageCache.shared.image(for: s.img) { gallery = GalleryItem(images: [ui], title: s.name, subtitle: s.displayType) }
    }
    @State private var gallery: GalleryItem?

    private var s: NoctSpot { manager.activeHotspots.first(where: { $0.id == spot.id }) ?? spot }
    private var d: VenueDetails { s.details }
    private var amIHere: Bool { manager.currentVenueId == s.id }
    private var isTeam: Bool { manager.isStaff(s) }
    private var freshInsideOthers: [User] {
        let cutoff = Date().addingTimeInterval(-3 * 3600)
        return manager.insideUsers.filter { $0.id != manager.currentUser?.id && $0.showOnline != false && ($0.lastSeenAt ?? .distantPast) > cutoff }
    }
    private var liveCount: Int { manager.insideCount(s.id) }
    private var distance: Double? {
        guard let l = manager.userLocation else { return nil }
        return l.distance(from: CLLocation(latitude: s.lat, longitude: s.lon))
    }
    private var canReserve: Bool { d.acceptsReservations || s.events.activeEvents.contains { $0.reservable == true } }
    private var moments: [NoctMoment] { manager.moments.filter { $0.venueId == s.id } }
    private var events: [NoctEvent] {
        s.events.activeEvents.filter { !$0.cancelled || $0.startTime > Date() }.sorted { $0.startTime < $1.startTime }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VenuePassCard(manager: manager, spot: s, liveCount: liveCount, onLogoTap: {
                    // Canlı paylaşım varsa seçtir (logo / anlar), yoksa logoyu büyük göster
                    if !moments.isEmpty && !manager.isGuest { showLogoChoice = true } else { openLogo() }
                }, onInsideTap: { if manager.isGuest { showAuthFlow = true } else { showCrowd = true } })
                    .overlay(alignment: .topTrailing) {
                        NoctShareButton(link: .venue(s.id), text: manager.shareText(venue: s), size: 34).padding(12)
                    }
                    .padding(.horizontal).padding(.top, 64)

                buttons.padding(.horizontal)
                linkRow.padding(.horizontal)
                BrandSealRow(keys: ["venue:\(s.id)"], country: NoctCountry.code(lat: s.lat, lon: s.lon)).padding(.horizontal)
                if s.isFeaturedVenue {
                    // Tanıtım olduğu yasal olarak belli olmalı: küçük ve sade
                    Text("✦ Promoted on Noct").font(.caption2).foregroundColor(NoctTheme.secondaryText).padding(.horizontal)
                }
                VenuePerksSection(manager: manager, spot: s, onSignIn: { showAuthFlow = true }).padding(.horizontal)
                upcoming
                momentsSection
                Color.clear.frame(height: 40)
            }
        }
        .ignoresSafeArea(edges: .top)
        .background(NoctTheme.bg)
        .onAppear { manager.fetchInsideUsers(venueId: s.id); manager.loadPlacePhoto(s) }
        .task(id: s.id) {
            photos = await manager.fetchVenuePhotos(s.id)
            manager.recordVenueView(s)
        }
        .fullScreenCover(isPresented: $showShare) { ShareMomentSheet(manager: manager, spot: s) }
        .fullScreenCover(item: $wallStart) { st in MomentFeedViewer(manager: manager, moments: moments, startId: st.id) }
        .fullScreenCover(item: $viewer) { PhotoViewer(image: $0.image, seconds: nil) }
        .fullScreenCover(item: $gallery) { NoctPhotoViewer(item: $0) }
        .sheet(item: $selectedEvent) { ev in NoctSheetWrap {
            EventDetailModal(event: ev, venueId: s.id, featured: s.isFeatured(ev), onTicketTap: { manager.recordTicketClick(s.id) },
                             onReserve: ((d.acceptsReservations || ev.reservable == true) && !manager.isGuest && !isTeam) ? ({ reserveEvent = ev } as () -> Void) : nil,
                             manager: manager, spot: s)
        } }
        .sheet(item: $reserveEvent) { ev in NoctSheetWrap { ReservationRequestSheet(manager: manager, spot: s, preselectedEventId: ev.id.uuidString) } }
        .sheet(isPresented: $showGeneralReserve) { NoctSheetWrap { ReservationRequestSheet(manager: manager, spot: s) } }
        .sheet(item: $resChat) { x in NoctSheetWrap { ReservationChatView(manager: manager, venueId: x.venueId, resId: x.resId, asVenue: false) } }
        .sheet(isPresented: $showPlanSheet) { NoctSheetWrap { CreatePlanView(manager: manager, preselected: s) } }
        .sheet(isPresented: $showCrowd) { NoctSheetWrap { CrowdSheet(manager: manager, venueName: s.name, amIHere: amIHere).presentationDetents([.medium, .large]) } }
        .sheet(isPresented: $showClaim) { NoctSheetWrap { ClaimVenueSheet(manager: manager, preset: s) } }
        .sheet(isPresented: $showAllEvents) { NoctSheetWrap { allEventsSheet } }
        .sheet(isPresented: $showLogoChoice) { NoctSheetWrap {
            AvatarChoiceSheet(photoB64: s.img, square: true, momentB64: moments.first?.previewBase64 ?? "", momentCount: moments.count,
                              onPhoto: { openLogo() }, onMoments: { if let f = moments.first { wallStart = MomentStart(id: f.id) } })
        } }
    }

    // MARK: Butonlar (sanatçı profili gibi: büyük Takip et + küçük kareler)
    /// Haritadan gelen (kaydedilmemiş) kamuya açık alan: takip / plan / check-in öncesi Noct'a kaydedilir
    private func ensureSaved(_ then: @escaping () -> Void) {
        guard s.id.hasPrefix("osm_"), !manager.activeHotspots.contains(where: { $0.id == s.id }) else { then(); return }
        Task { if let e = await manager.materializePlace(s) { checkInMessage = e } else { then() } }
    }

    @ViewBuilder
    private var buttons: some View {
        if manager.isGuest {
            Button(action: { showAuthFlow = true }) {
                Text("Sign in to follow, plan and check in").font(.subheadline).bold().frame(maxWidth: .infinity).frame(height: 44)
                    .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.white)
            }.buttonStyle(.plain)
        } else if isTeam {
            VStack(spacing: 8) {
                Label("You're on this venue's team · \(manager.myRole(in: s.id)?.title ?? "")", systemImage: "building.2.fill")
                    .font(.caption).bold().foregroundColor(NoctTheme.secondaryText)
                    .frame(maxWidth: .infinity).frame(height: 40).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                // Misafirlerin bu sayfada ne gördüğü
                HStack(spacing: 10) {
                    Image(systemName: d.reservationRequired ? "lock.fill" : (canReserve ? "fork.knife" : "xmark.circle"))
                        .font(.system(size: 14, weight: .bold)).foregroundColor(TonightStyle.lilac)
                    Text(d.reservationRequired ? LocalizedStringKey("Guests see: Book a table · reservation only")
                         : (canReserve ? LocalizedStringKey("Guests see: Book a table · optional") : LocalizedStringKey("Reservations are off. Turn them on in venue settings.")))
                        .font(.caption).foregroundColor(NoctTheme.secondaryText)
                    Spacer()
                }
                .padding(.horizontal, 12).frame(height: 40)
                .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    let f = manager.isFollowing(s.id)
                    Button(action: { ensureSaved { manager.toggleFollow(s.id) }; HapticManager.shared.lightImpact() }) {
                        Label(f ? "Following" : "Follow", systemImage: f ? "checkmark" : "plus").font(.subheadline).bold()
                            .frame(maxWidth: .infinity).frame(height: 44)
                            .background(f ? AnyShapeStyle(NoctTheme.surface) : AnyShapeStyle(TonightStyle.grad), in: RoundedRectangle(cornerRadius: 14))
                            .foregroundColor(f ? NoctTheme.text : .white)
                    }.buttonStyle(.plain)
                    square("calendar.badge.plus") { ensureSaved { showPlanSheet = true } }
                    if amIHere {
                        square("checkmark.circle.fill", tint: .green) {}
                    } else if let dist = distance, dist < 150 {
                        square("mappin.and.ellipse", tint: .green) {
                            ensureSaved { checkInMessage = manager.manualCheckIn(s) }
                            HapticManager.shared.simpleSuccess()
                        }
                    }
                }
                // Rezervasyon: isteğe bağlı ya da zorunlu mekânlarda büyük buton
                if canReserve {
                    let mine = manager.venueReservation(s)
                    Button(action: {
                        if let r = mine { resChat = NoctResRef(venueId: r.venueId, resId: r.id) } else { showGeneralReserve = true }
                    }) {
                        HStack(spacing: 10) {
                            Image(systemName: mine?.status == "accepted" ? "checkmark.seal.fill" : (d.reservationRequired ? "lock.fill" : "fork.knife")).font(.system(size: 15, weight: .bold))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(mine == nil ? LocalizedStringKey("Book a table") : (mine?.status == "accepted" ? LocalizedStringKey("You're booked") : LocalizedStringKey("Waiting for the venue")))
                                    .font(.noct(15, .bold))
                                Text(d.reservationRequired ? LocalizedStringKey("This venue works by reservation only")
                                     : (d.acceptsReservations ? LocalizedStringKey("Book ahead or just walk in") : LocalizedStringKey("Reservations open for some events")))
                                    .font(.caption2).opacity(0.85)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold())
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 14).frame(height: 54)
                        .background(mine?.status == "pending" ? AnyShapeStyle(Color.white.opacity(0.1)) : AnyShapeStyle(TonightStyle.grad),
                                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }.buttonStyle(.plain)
                }
                HStack {
                    if let m = checkInMessage { Text(m).font(.caption2).bold().foregroundColor(NoctTheme.accent) }
                    Spacer()
                    Button(action: { showClaim = true }) {
                        Text(s.isManaged ? "Work here? Ask for access" : (s.isPublic ? "Do you run this place? Apply to manage it" : "Do you run this place? Claim it"))
                            .font(.caption2).underline().foregroundColor(NoctTheme.secondaryText)
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: Linkler (sanatçı profilindeki gibi butonların altında)
    @ViewBuilder
    private var linkRow: some View {
        let items = venueLinks
        if !items.isEmpty || (!manager.isGuest && !isTeam && myReservation != nil) {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(items, id: \.0) { it in
                            Button(action: it.2) {
                                Label(it.0, systemImage: it.1).font(.caption).bold()
                                    .padding(.horizontal, 12).frame(height: 32)
                                    .background(NoctTheme.surface, in: Capsule()).foregroundColor(NoctTheme.text)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if !manager.isGuest && !isTeam, let r = myReservation {
                    Button(action: { resChat = NoctResRef(venueId: r.venueId, resId: r.id) }) {
                        HStack(spacing: 10) {
                            Image(systemName: "calendar.badge.checkmark").foregroundColor(NoctTheme.accent)
                            Text("Your reservation · \(r.whenText)").font(.caption).foregroundColor(NoctTheme.text)
                            Spacer()
                            if manager.resUnread(r, asVenue: false) { Circle().fill(TonightStyle.grad).frame(width: 8, height: 8) }
                            ReservationStatusPill(status: r.status, label: r.statusLabel)
                            Image(systemName: "bubble.left.fill").font(.caption).foregroundColor(TonightStyle.lilac)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(10).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 12))
                }
            }
            .sheet(isPresented: $showMenu) { NoctSheetWrap { menuSheet } }
        }
    }
    
    private var myReservation: NoctReservation? {
        manager.myReservations.first { $0.venueId == s.id && $0.isActive && $0.isUpcoming }
    }
    
    private var venueLinks: [(String, String, () -> Void)] {
        var out: [(String, String, () -> Void)] = []
        if s.lat != 0 || s.lon != 0 {
            out.append((String(localized: "Directions"), "map.fill", {
                let q = s.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                if let u = URL(string: "http://maps.apple.com/?ll=\(s.lat),\(s.lon)&q=\(q)") { openURL(u) }
            }))
        }
        if !instaHandle.isEmpty {
            out.append(("Instagram", NoctCreator.linkIcon("instagram"), { if let u = URL(string: "https://instagram.com/\(instaHandle)") { openURL(u) } }))
        }
        if !d.phone.isEmpty {
            out.append((String(localized: "Call"), "phone.fill", { if let u = URL(string: "tel:\(d.phone.filter { $0.isNumber || $0 == "+" })") { openURL(u) } }))
        }
        if let u = webURL { out.append((String(localized: "Website"), "globe", { openURL(u) })) }
        return out
    }
    
    private var menuSheet: some View {
        NavigationStack {
            List {
                ForEach(d.menu) { item in
                    HStack { Text(item.name).foregroundColor(NoctTheme.text); Spacer(); Text(item.price).bold().foregroundColor(NoctTheme.accent) }
                        .listRowBackground(NoctRowBG())
                }
            }
            .noctFormStyle()
            .navigationTitle("Menu highlights").navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
    
    private func square(_ icon: String, tint: Color = NoctTheme.text, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundColor(tint)
                .frame(width: 50, height: 44).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }

    // MARK: Bu gece: canlı etkinlik + ortam + kalabalık (tek kart)
    private var tonightCard: some View {
        VStack(spacing: 0) {
            if let live = s.events.liveEvent {
                Button(action: { selectedEvent = live }) {
                    HStack(spacing: 12) {
                        EventPosterFill(venueId: s.id, event: live, fallbackLogo: s.img)
                            .frame(width: 44, height: 58).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("HAPPENING NOW").font(.noct(10, .heavy)).kerning(1.5).foregroundColor(TonightStyle.hot)
                            Text(live.title).font(.subheadline).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                            Text("Until \(live.endTime.formatted(date: .omitted, time: .shortened))").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }.padding(12)
                }.buttonStyle(.plain)
                Divider().overlay(Color.white.opacity(0.06))
            }
            Button(action: { if manager.isGuest { showAuthFlow = true } else { showCrowd = true } }) {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("VIBE").font(.noct(10, .heavy)).kerning(1.5).foregroundColor(NoctTheme.secondaryText)
                        Text(NoctSpot.vibeLabel(for: liveCount)).font(.subheadline).bold().foregroundColor(NoctTheme.text)
                    }
                    Spacer()
                    HStack(spacing: -8) {
                        if amIHere, let me = manager.currentUser {
                            ProfileCircle(imgBase64: me.profileImgBase64, size: 26, fallbackIcon: "person.fill").overlay(Circle().stroke(Color.green, lineWidth: 1.5))
                        }
                        ForEach(Array(freshInsideOthers.prefix(amIHere ? 3 : 4))) { u in
                            ProfileCircle(imgBase64: u.profileImgBase64, size: 26, fallbackIcon: "person.fill").overlay(Circle().stroke(NoctTheme.surface, lineWidth: 1.5))
                        }
                    }
                    Text("\(liveCount) inside").font(.caption).bold().foregroundColor(liveCount > 0 ? .green : NoctTheme.secondaryText)
                    Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }.padding(12)
            }.buttonStyle(.plain)
            if amIHere {
                Divider().overlay(Color.white.opacity(0.06))
                Button(action: { showShare = true }) {
                    Label("Capture the vibe", systemImage: "camera.fill").font(.subheadline).bold().foregroundColor(.white)
                        .frame(maxWidth: .infinity).frame(height: 42).background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 12)).padding(10)
                }.buttonStyle(.plain)
            }
        }
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: Yaklaşan (en fazla 3 + tümü)
    @ViewBuilder
    private var upcoming: some View {
        let list = events.filter { !$0.isLiveNow }
        let live = s.events.liveEvent
        if !list.isEmpty || live != nil {
            VStack(alignment: .leading, spacing: 10) {
                if let l = live {
                    Button(action: { selectedEvent = l }) {
                        CreatorEventRow(manager: manager, item: FollowedEvent(spot: s, event: l))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(TonightStyle.grad, lineWidth: 2))
                            .overlay(alignment: .topTrailing) {
                                Text("NOW").font(.noct(10, .heavy)).foregroundColor(.white)
                                    .padding(.horizontal, 7).padding(.vertical, 3).background(TonightStyle.hot, in: Capsule()).padding(8)
                            }
                    }.buttonStyle(.plain)
                }
                Button(action: { showAllEvents = true }) {
                    if !list.isEmpty { HStack {
                        Text("UPCOMING · \(list.count)").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText)
                        Spacer()
                        if list.count > 3 { Text("See all").font(.caption).bold().foregroundColor(NoctTheme.accent) }
                        Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }.contentShape(Rectangle()) }
                }.buttonStyle(.plain)
                ForEach(list.prefix(3)) { e in eventRow(e) }
            }.padding(.horizontal)
        }
    }

    private func eventRow(_ e: NoctEvent) -> some View {
        Button(action: { selectedEvent = e }) {
            CreatorEventRow(manager: manager, item: FollowedEvent(spot: s, event: e))
        }
        .buttonStyle(.plain)
        .contextMenu {
            if manager.isAdmin {
                Button { manager.setEventFeatured(venueId: s.id, eventId: e.id.uuidString, days: 1) } label: { Label("Feature for 1 day", systemImage: "star") }
                Button { manager.setEventFeatured(venueId: s.id, eventId: e.id.uuidString, days: 7) } label: { Label("Feature for 7 days", systemImage: "star.fill") }
                if s.isFeatured(e) { Button(role: .destructive) { manager.setEventFeatured(venueId: s.id, eventId: e.id.uuidString, days: nil) } label: { Label("Remove feature", systemImage: "star.slash") } }
            }
        }
    }

    private var allEventsSheet: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 10) { ForEach(events) { eventRow($0) } }.padding()
            }
            .background(NoctTheme.bg)
            .navigationTitle("Upcoming").navigationBarTitleDisplayMode(.inline)
        }
    }

    // MARK: Bilgi kartı (kompakt: etiketler, hakkında, kısa yollar, saatler, menü)
    private var instaHandle: String { s.instagram.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespaces) }
    private var webURL: URL? {
        let w = d.website.trimmingCharacters(in: .whitespaces)
        if w.isEmpty { return nil }
        return URL(string: w.lowercased().hasPrefix("http") ? w : "https://\(w)")
    }
    private var todayHours: VenueHours? {
        let wd = Calendar.current.component(.weekday, from: Date().addingTimeInterval(-6 * 3600))   // gece 06:00'ya kadar önceki gün
        let day = wd == 1 ? 7 : wd - 1
        return d.hours.first { $0.day == day }
    }

    private var venueTags: [(String, String)] {
        var t: [(String, String)] = []
        if d.minAge > 0 { t.append(("person.badge.shield.checkmark", "\(d.minAge)+")) }
        if !d.dressCode.isEmpty { t.append(("tshirt.fill", d.dressCode)) }
        return t
    }
    
    @ViewBuilder
    private var infoCard: some View {
        let hasLinks = !d.address.isEmpty || !d.phone.isEmpty || webURL != nil || !instaHandle.isEmpty
        if !d.features.isEmpty || hasLinks || !d.hours.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text("INFO").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText)
                if !d.features.isEmpty {
                    Text(d.features.map { noctLoc($0) }.joined(separator: " · ")).font(.caption).foregroundColor(TonightStyle.lilac)
                }
                // Kısa yollar
                if hasLinks {
                    HStack(spacing: 10) {
                        if !d.address.isEmpty || (s.lat != 0 && s.lon != 0) {
                            shortcut("map.fill", "Directions") {
                                let q = s.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                                if let u = URL(string: "http://maps.apple.com/?ll=\(s.lat),\(s.lon)&q=\(q)") { openURL(u) }
                            }
                        }
                        if !d.phone.isEmpty {
                            shortcut("phone.fill", "Call") {
                                if let u = URL(string: "tel:\(d.phone.filter { $0.isNumber || $0 == "+" })") { openURL(u) }
                            }
                        }
                        if !instaHandle.isEmpty {
                            shortcut("camera.fill", "Instagram") { if let u = URL(string: "https://instagram.com/\(instaHandle)") { openURL(u) } }
                        }
                        if let u = webURL { shortcut("globe", "Website") { openURL(u) } }
                    }
                    if !d.address.isEmpty { Text(d.address).font(.caption2).foregroundColor(NoctTheme.secondaryText) }
                }
                // Saatler
                if !d.hours.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Button(action: { withAnimation(.spring(response: 0.3)) { showHours.toggle() } }) {
                            HStack {
                                Image(systemName: "clock.fill").foregroundColor(NoctTheme.accent)
                                if let t = todayHours {
                                    Text("Tonight").font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                                    Text(t.closed ? String(localized: "Closed") : "\(t.open) – \(t.close)").font(.subheadline).bold().foregroundColor(t.closed ? .red : NoctTheme.text)
                                } else {
                                    Text("Opening hours").font(.subheadline).bold().foregroundColor(NoctTheme.text)
                                }
                                Spacer()
                                Image(systemName: showHours ? "chevron.up" : "chevron.down").font(.caption).foregroundColor(NoctTheme.secondaryText)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        if showHours {
                            HStack(spacing: 6) {
                                ForEach(d.hours.sorted { $0.day < $1.day }) { h in
                                    VStack(spacing: 4) {
                                        Text(String(VenueHours.dayName(h.day).prefix(2))).font(.noct(10, .heavy)).foregroundColor(h.day == todayHours?.day ? NoctTheme.accent : NoctTheme.secondaryText)
                                        if h.closed {
                                            Text("—").font(.noct(10, .regular)).foregroundColor(NoctTheme.secondaryText)
                                        } else {
                                            Text(h.open).font(.noct(9, .semibold)).foregroundColor(NoctTheme.text)
                                            Text(h.close).font(.noct(9, .regular)).foregroundColor(NoctTheme.secondaryText)
                                        }
                                    }
                                    .frame(maxWidth: .infinity).padding(.vertical, 8)
                                    .background(h.day == todayHours?.day ? NoctTheme.accent.opacity(0.15) : Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 10))
                                }
                            }
                        }
                    }
                }
                // Rezervasyonum
                if !manager.isGuest && !isTeam, let r = manager.myReservations.first(where: { $0.venueId == s.id && $0.isActive && $0.isUpcoming }) {
                    Button(action: { resChat = NoctResRef(venueId: r.venueId, resId: r.id) }) {
                        HStack(spacing: 10) {
                            Image(systemName: "calendar.badge.checkmark").foregroundColor(NoctTheme.accent)
                            Text("Your reservation · \(r.whenText)").font(.caption).foregroundColor(NoctTheme.text)
                            Spacer()
                            if manager.resUnread(r, asVenue: false) { Circle().fill(TonightStyle.grad).frame(width: 8, height: 8) }
                            ReservationStatusPill(status: r.status, label: r.statusLabel)
                            Image(systemName: "bubble.left.fill").font(.caption).foregroundColor(TonightStyle.lilac)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(16)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }

    private func shortcut(_ icon: String, _ title: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 44, height: 44).background(TonightStyle.grad, in: Circle())
                Text(title).font(.noct(10, .semibold)).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
            }.frame(maxWidth: .infinity)
        }.buttonStyle(.plain)
    }

    // MARK: Fotoğraflar: mekânın kendi eklediği fotoğraflar (mozaik, ilk kare büyük)
    @ViewBuilder
    private var momentsSection: some View {
        let imgs: [UIImage] = photos.compactMap { NoctImageCache.shared.image(for: $0.imageBase64) }
        if !imgs.isEmpty {
            let w = UIScreen.main.bounds.width - 32
            let cell = (w - 8) / 3
            let h = cell * 1.25
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "photo.stack").foregroundStyle(TonightStyle.grad)
                    Text("PHOTOS").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText)
                }
                VStack(spacing: 4) {
                    if imgs.count >= 3 {
                        HStack(spacing: 4) {
                            photoTile(imgs[0], cell * 2 + 4, h * 2 + 4, big: true)
                            VStack(spacing: 4) { photoTile(imgs[1], cell, h); photoTile(imgs[2], cell, h) }
                        }
                        let rest = Array(imgs.dropFirst(3))
                        ForEach(0..<Int((Double(rest.count) / 3).rounded(.up)), id: \.self) { r in
                            HStack(spacing: 4) {
                                ForEach((r * 3)..<min(rest.count, r * 3 + 3), id: \.self) { i in photoTile(rest[i], cell, h) }
                                Spacer(minLength: 0)
                            }
                        }
                    } else {
                        HStack(spacing: 4) {
                            ForEach(Array(imgs.enumerated()), id: \.offset) { _, ui in photoTile(ui, (w - 4) / 2, h * 1.4) }
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            .padding(.horizontal)
        }
    }
    
    private func photoTile(_ ui: UIImage, _ w: CGFloat, _ h: CGFloat, big: Bool = false) -> some View {
        Image(uiImage: ui).resizable().scaledToFill().frame(width: w, height: h)
            .clipShape(RoundedRectangle(cornerRadius: big ? 22 : 14, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture {
                let imgs = photos.compactMap { NoctImageCache.shared.image(for: $0.imageBase64) }
                gallery = GalleryItem(images: imgs, index: imgs.firstIndex(where: { $0 === ui }) ?? 0, title: s.name, subtitle: String(localized: "Photos"))
            }
    }
}
