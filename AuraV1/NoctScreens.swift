import SwiftUI
import MapKit
import PhotosUI
import Firebase
import FirebaseFirestore
@preconcurrency import Contacts

// MARK: - MAIN APP TABS
struct MainAppView: View {
    @ObservedObject var manager: NoctManager
    @Binding var showAuthFlow: Bool
    @State private var selectedTab = 4
    
    var body: some View {
        TabView(selection: $selectedTab) {
            TonightView(manager: manager, showAuthFlow: $showAuthFlow)
                .tabItem { Label("Today", systemImage: "sparkles") }.tag(4)
                .badge(manager.isGuest ? 0 : manager.unreadUpdatesCount)
            
            NoctExploreView(manager: manager, showAuthFlow: $showAuthFlow)
                .tabItem { Label("City", systemImage: "map.fill") }.tag(1)
            
            NoctNoctView(manager: manager)
                .tabItem { Label("NoctNoct", systemImage: "bubble.left.and.bubble.right.fill") }.tag(3)
                .badge(manager.unreadChatCount)
            
            Group {
                if manager.isGuest {
                    GuestLandingView(showAuth: $showAuthFlow)
                } else {
                    ProfileView(manager: manager)
                }
            }
            .tabItem {
                // Sadece profil fotoğrafı (yazı yok)
                if let img = NoctTabAvatar.image(manager.currentUser?.profileImgBase64 ?? "") {
                    Image(uiImage: img).accessibilityLabel(Text("Profile"))
                } else {
                    Image(systemName: "person.crop.circle.fill").accessibilityLabel(Text("Profile"))
                }
            }
            .tag(2)
            .badge(manager.isGuest ? 0 : manager.pendingRequests.count)
        }
        .accentColor(NoctTheme.accent)
        .sheet(item: $manager.deepLink) { l in NoctSheetWrap { DeepLinkSheet(manager: manager, link: l, showAuthFlow: $showAuthFlow) } }
        .task(id: manager.currentUser?.id) { if manager.currentUser != nil { manager.loadUpdates() } }
    }
}

// MARK: - 1. RADAR VIEW (DÜZELTİLMİŞ)
struct RadarView: View {
    @ObservedObject var manager: NoctManager
    @State private var selectedUser: RadarUser?
    @State private var showAll = false

    /// Halkalar: içte seninle aynı mekândakiler, ortada 1 km, dışta 3 km'ye kadar yakındakiler.
    /// Her halkaya sığan kadar kişi, eşit aralıkla (üst üste binmez)
    private static let rings: [(radius: CGFloat, maxDist: Double, cap: Int)] = [(72, 0, 7), (118, 1000, 11), (160, .infinity, 15)]
    /// Önce aynı mekândakiler, sonra en yakınlar
    private var sorted: [RadarUser] {
        manager.nearbyRadarUsers.sorted { a, b in a.atVenue != b.atVenue ? a.atVenue : a.distance < b.distance }
    }
    struct Placed: Identifiable { let u: RadarUser; let at: CGPoint; var id: String { u.id } }
    private var placed: [Placed] {
        var buckets: [[RadarUser]] = [[], [], []]
        for u in sorted {
            var i = u.atVenue ? 0 : (u.distance <= Self.rings[1].maxDist ? 1 : 2)
            // Halka doluysa bir dışarıdakine
            while i < 3 && buckets[i].count >= Self.rings[i].cap { i += 1 }
            if i < 3 { buckets[i].append(u) }
        }
        var out: [Placed] = []
        for (i, list) in buckets.enumerated() where !list.isEmpty {
            let r = Self.rings[i].radius
            let start = Double(i) * 0.7 - .pi / 2
            for (k, u) in list.enumerated() {
                let a = start + Double(k) * 2 * .pi / Double(list.count)
                out.append(Placed(u: u, at: CGPoint(x: r * cos(a), y: r * sin(a))))
            }
        }
        return out
    }
    private var hiddenCount: Int { max(0, manager.nearbyRadarUsers.count - placed.count) }
    
    /// Görünürlük: üstte küçük düğme (aç / kapat)
    private var visibilityPill: some View {
        Button(action: { withAnimation { manager.setRadarVisible(!manager.radarVisible) }; HapticManager.shared.lightImpact() }) {
            HStack(spacing: 6) {
                Image(systemName: manager.radarVisible ? "eye.fill" : "eye.slash.fill").font(.system(size: 11, weight: .bold))
                Text(manager.radarVisible ? LocalizedStringKey("You're visible nearby · Hide") : LocalizedStringKey("Hidden nearby · Show me"))
                    .font(.noct(12, .bold))
            }
            .foregroundColor(manager.radarVisible ? .white : TonightStyle.lilac)
            .padding(.horizontal, 12).frame(height: 30)
            .background(manager.radarVisible ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(TonightStyle.lilac.opacity(0.14)), in: Capsule())
        }.buttonStyle(.plain)
    }

    /// Görünmüyorsa: neden açmalı (karşılıklı, isim gizli)
    private var visibilityCard: some View {
        VStack(spacing: 10) {
            Text("Turn on to see Nocters near you. They see you too, only your photo, never your name or exact spot.")
                .font(.noct(13, .regular)).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(action: { withAnimation { manager.setRadarVisible(true) }; HapticManager.shared.simpleSuccess() }) {
                Label("Show me on the radar", systemImage: "dot.radiowaves.left.and.right")
                    .font(.noct(14, .bold)).foregroundColor(.white)
                    .padding(.horizontal, 18).frame(height: 42).background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain)
            if manager.currentVenueId != nil {
                Text("People at your venue still show up while you're checked in.").font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
        }
        .padding(.horizontal, 36)
    }

    private func radarNote(_ u: RadarUser) -> String {
        if u.atVenue { return String(localized: "At the same venue as you") }
        return u.distance < 1000 ? String(localized: "Near you · under 1 km") : String(localized: "Near you · \(String(format: "%.1f", u.distance / 1000)) km")
    }

    var body: some View {
        ZStack {
            // KATMAN 2: RADAR VE İÇERİK
            VStack {
                // ÜST KISIM (Global Sayı)
                VStack(spacing: 10) {
                    HStack {
                        Circle().fill(Color.green).frame(width: 8, height: 8).shadow(color: .green, radius: 5)
                        Text("\(manager.totalOnlineSouls.roundedWithAbbreviations) NOCTERS")
                            .font(.headline)
                            .bold()
                            .foregroundColor(NoctTheme.text)
                    }
                    .padding(.vertical, 8)
                    .padding(.horizontal, 20)
                    .background(NoctTheme.surface)
                    .cornerRadius(20)
                    .shadow(color: NoctTheme.shadow, radius: 5)
                    
                    VStack(spacing: 4) {
                        Text("Who's around you?").font(.noct(20, .heavy)).foregroundColor(NoctTheme.text)
                        Text("Nocters nearby and people at your venue. Tap a photo, add them, meet up.")
                            .font(.noct(14, .regular)).foregroundColor(NoctTheme.secondaryText)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(.horizontal, 32)
                    if !manager.isGuest { visibilityPill }
                    if manager.isGuest {
                        Text("Sign in to appear on the radar.")
                            .font(.caption).foregroundColor(NoctTheme.secondaryText)
                            .multilineTextAlignment(.center).padding(.horizontal, 40)
                    }
                }
                .padding(.top, 60)
                
                Spacer()
                
                // ORTA KISIM (Halkalar ve Kullanıcılar)
                ZStack {
                    Circle().stroke(NoctTheme.accent.opacity(0.3), lineWidth: 1).frame(width: 144, height: 144)
                    Circle().stroke(NoctTheme.accent.opacity(0.2), lineWidth: 1).frame(width: 236, height: 236)
                    Circle().stroke(NoctTheme.accent.opacity(0.1), lineWidth: 1).frame(width: 320, height: 320)
                    
                    // MERKEZ (Sen)
                    ProfileCircle(imgBase64: manager.currentUser?.profileImgBase64 ?? "", size: 80, fallbackIcon: "person.fill")
                        .overlay(Circle().stroke(NoctTheme.text, lineWidth: 2))
                        .shadow(color: NoctTheme.accent, radius: 15)
                    
                    // ETRAFTAKİ İNSANLAR (en fazla 33; fazlası "+N" listesinde)
                    let list = placed
                    ForEach(list) { item in
                        UserPlanetView(radarUser: item.u, size: list.count > 18 ? 38 : 46, at: item.at, isFriend: !item.u.atVenue) {
                            selectedUser = item.u
                            HapticManager.shared.lightImpact()
                        }
                        .transition(.scale.combined(with: .opacity))
                    }
                }
                .padding(.bottom, 20)

                // Altta: kaç kişi, hepsini listele
                Group {
                    if manager.nearbyRadarUsers.isEmpty {
                        if !manager.radarVisible && !manager.isGuest {
                            visibilityCard
                        } else {
                            Text(manager.currentVenueId == nil ? LocalizedStringKey("No one nearby right now. Check in at a venue to see who's there.")
                                                               : LocalizedStringKey("No one else here yet. New people show up as they arrive."))
                                .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
                                .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 40)
                        }
                    } else {
                        Button(action: { showAll = true }) {
                            HStack(spacing: 8) {
                                Image(systemName: "list.bullet").font(.system(size: 12, weight: .bold))
                                Text(hiddenCount > 0 ? String(localized: "See all \(manager.nearbyRadarUsers.count) · +\(hiddenCount) more")
                                                     : String(localized: "See all \(manager.nearbyRadarUsers.count)"))
                                    .font(.noct(13, .bold))
                            }
                            .foregroundColor(.white).padding(.horizontal, 16).frame(height: 38)
                            .background(hiddenCount > 0 ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 30)
                
                Spacer()
            }
            
            // KATMAN 3: BUTONLAR (EN ÜST KATMAN - Overlay)
            VStack {
                HStack {
                    
                    Spacer()
                    
                    // Eşleşme / sinyal kaldırıldı: radar sadece arkadaşlar ve aynı mekândakiler için
                }
                .padding(.horizontal, 20)
                .padding(.top, 50) // Çentik (Notch) payı
                
                Spacer() // Butonları yukarı itmek için
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        // KATMAN 1: arka plan efekti (yerleşimi etkilemesin diye arkada: 600'lük halka ekranı genişletip yazıyı taşırıyordu)
        .background {
            ZStack {
                NoctTheme.bg.ignoresSafeArea()
                Circle()
                    .stroke(NoctTheme.accent.opacity(0.1), lineWidth: 1)
                    .frame(width: 600, height: 600)
                    .scaleEffect(manager.isRadarActive ? 1.2 : 1.0)
                    .opacity(manager.isRadarActive ? 0 : 1)
                    .animation(manager.isRadarActive ? Animation.easeOut(duration: 2).repeatForever(autoreverses: false) : .default, value: manager.isRadarActive)
            }
            .allowsHitTesting(false)
        }
        .onAppear { manager.safeHandleRadar(active: true) }
        .onDisappear { manager.safeHandleRadar(active: false) }
        // Check-in yapınca / çıkınca aynı mekândakiler de güncellensin
        .onChange(of: manager.currentVenueId) { _, _ in manager.listenToNearbyRadarUsers() }
        .sheet(item: $selectedUser) { user in
            RadarUserDetailView(manager: manager, user: user.user, note: radarNote(user)).presentationDetents([.fraction(0.42)])
        }
        .sheet(isPresented: $showAll) { NoctSheetWrap { RadarListSheet(manager: manager, users: sorted) { u in
            showAll = false
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { selectedUser = u }
        } } }
    }
}

/// Radardaki herkes: arkadaşlar önce, sonra en yakın
struct RadarListSheet: View {
    @ObservedObject var manager: NoctManager
    let users: [RadarUser]
    let onPick: (RadarUser) -> Void
    @Environment(\.dismiss) private var dismiss

    private func distanceText(_ d: Double) -> String {
        // Konum ~500 m'ye yuvarlandığı için tam mesafe verilmez
        d < 1000 ? String(localized: "Under 1 km away") : String(localized: "\(String(format: "%.1f", d / 1000)) km away")
    }

    var body: some View {
        NoctPage(title: "On the radar", subtitle: String(localized: "\(users.count) people"), onClose: { dismiss() }) {
            NoctListSection {
                ForEach(Array(users.enumerated()), id: \.element.id) { i, r in
                    if i > 0 { NoctRowDivider(inset: 64) }
                    let venue = r.atVenue ? manager.currentVenueId.flatMap { v in manager.activeHotspots.first { $0.id == v }?.name } : nil
                    let requested = manager.currentUser?.outgoingRequests.contains(r.id) == true
                    HStack(spacing: 12) {
                        HStack(spacing: 12) {
                            // Arkadaş olmayanların adı görünmez: sadece fotoğraf
                            ProfileCircle(imgBase64: r.user.profileImgBase64, size: 44, fallbackIcon: "person.fill")
                                .overlay(Circle().stroke(r.atVenue ? AnyShapeStyle(Color.green) : AnyShapeStyle(TonightStyle.grad), lineWidth: 2))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.atVenue ? LocalizedStringKey("Someone at your venue") : LocalizedStringKey("Someone near you"))
                                    .font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                Text(verbatim: venue.map { "📍 \($0)" } ?? distanceText(r.distance))
                                    .font(.caption).foregroundColor(venue != nil ? Color.green : NoctTheme.secondaryText).lineLimit(1)
                            }
                            Spacer()
                        }
                        .contentShape(Rectangle())
                        .onTapGesture { onPick(r) }
                            Button(action: { if !requested { manager.sendFriendRequest(to: r.id); HapticManager.shared.simpleSuccess() } }) {
                                Label(requested ? LocalizedStringKey("Sent") : LocalizedStringKey("Add"), systemImage: requested ? "checkmark" : "person.badge.plus")
                                    .font(.noct(12, .bold)).foregroundColor(requested ? NoctTheme.secondaryText : .white)
                                    .padding(.horizontal, 12).frame(height: 30)
                                    .background(requested ? AnyShapeStyle(Color.white.opacity(0.08)) : AnyShapeStyle(TonightStyle.grad), in: Capsule())
                            }.buttonStyle(.plain).disabled(requested)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 9)
                }
            }
        }
    }
}

// MARK: - 2. CITY (EXPLORE) VIEW
struct NoctExploreView: View {
    @ObservedObject var manager: NoctManager
    @Binding var showAuthFlow: Bool
    // Konum yoksa İstanbul'dan başlar. ".automatic" kullanılmaz: baloncuklar değiştikçe haritayı yeniden sığdırıp döngüye sokuyordu
    @State private var pos: MapCameraPosition = .userLocation(fallback: .region(MKCoordinateRegion(
        center: CLLocationCoordinate2D(latitude: 41.03, longitude: 28.98), span: MKCoordinateSpan(latitudeDelta: 0.08, longitudeDelta: 0.08))))
    @State private var selectedSpot: NoctSpot?
    @State private var showList = false
    @State private var span: Double = 0.05
    @State private var feedRequest: VenueFeedRequest?
    @State private var previewSpot: NoctSpot?
    @State private var shareSpot: NoctSpot?
    @ObservedObject private var areas = VenueAreaStore.shared
    @StateObject private var places = PlaceSearchModel()
    @State private var searchEvent: FollowedEvent?
    @State private var showCheckIn = false
    @State private var searchArtist: ArtistRef?
    @FocusState private var isSearchFocused: Bool
    
    private var level: MapLevel { MapLevel.from(latitudeDelta: span) }
    /// Ekrandaki bölgede son 24 saatte paylaşım yapılmış mekânlar (en yeni önce, mekân başına son fotoğraf)
    private var areaMoments: [MapMomentItem] {
        guard !manager.isGuest else { return [] }
        return manager.visibleSpots
            .compactMap { s in latestMoment(s).map { MapMomentItem(spot: s, moment: $0) } }
            .sorted { $0.moment.timestamp > $1.moment.timestamp }
    }
    /// Bölgede son 24 saatte paylaşılan anların minik fotoğrafları (en yeni önce, en fazla 3)
    private func areaPhotos(_ c: AreaCluster) -> [String] {
        guard c.live > 0, !manager.isGuest else { return [] }
        let ids = Set(c.venueIds), cutoff = Date().addingTimeInterval(-24 * 3600)
        return manager.moments.filter { ids.contains($0.venueId) && $0.timestamp > cutoff }
            .sorted { $0.timestamp > $1.timestamp }.prefix(3).map { $0.previewBase64 }
    }
    private func latestMoment(_ s: NoctSpot) -> NoctMoment? {
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        return manager.moments.filter { $0.venueId == s.id && $0.timestamp > cutoff }.max { $0.timestamp < $1.timestamp }
    }
    private var liveVenueIds: Set<String> {
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        return Set(manager.moments.filter { $0.timestamp > cutoff }.map { $0.venueId })
    }
    /// Baloncuğa dokununca önce alttan mekân önizleme kartı
    private func tapVenue(_ s: NoctSpot) {
        isSearchFocused = false
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { previewSpot = s }
    }
    private func venueMoments(_ venueId: String) -> [NoctMoment] {
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        return manager.moments.filter { $0.venueId == venueId && $0.timestamp > cutoff }.sorted { $0.timestamp > $1.timestamp }
    }
    private func openFeed(_ venueId: String, start: String?) {
        let list = venueMoments(venueId)
        guard !list.isEmpty else { return }
        feedRequest = VenueFeedRequest(moments: list, startId: start ?? list.first?.id)
    }
    // MARK: Arama: mekân → konumuna git + önizleme kartı; yer (mahalle/ilçe/şehir) → o alanı göster
    private func searchHeader(_ t: LocalizedStringKey) -> some View {
        Text(t).font(.noct(11, .heavy)).tracking(1.2).foregroundColor(NoctTheme.secondaryText)
            .padding(.horizontal, 14).padding(.top, 8).padding(.bottom, 2)
    }
    private func venueSubtitle(_ s: NoctSpot) -> String {
        let a = areas.area(for: s)
        return [s.displayType, a?.district ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    private func goToMe() {
        manager.requestLocationPermission()
        isSearchFocused = false
        if let l = manager.userLocation {
            withAnimation(.easeInOut(duration: 0.6)) { pos = .region(MKCoordinateRegion(center: l.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))) }
        }
    }
    private func closeSearch() {
        manager.searchText = ""; places.update("", near: nil); isSearchFocused = false
    }
    private func goToVenue(_ s: NoctSpot) {
        closeSearch()
        withAnimation(.easeInOut(duration: 0.6)) {
            pos = .region(MKCoordinateRegion(center: s.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.006, longitudeDelta: 0.006)))
        }
        withAnimation(.spring(response: 0.38, dampingFraction: 0.86)) { previewSpot = s }
    }
    private func goToPlace(_ c: MKLocalSearchCompletion) {
        closeSearch()
        Task {
            guard let r = await places.region(for: c) else { return }
            previewSpot = nil
            // Biraz pay bırak ki mahalle sınırları kenara yapışmasın
            let span = MKCoordinateSpan(latitudeDelta: max(0.008, r.span.latitudeDelta * 1.25), longitudeDelta: max(0.008, r.span.longitudeDelta * 1.25))
            withAnimation(.easeInOut(duration: 0.7)) { pos = .region(MKCoordinateRegion(center: r.center, span: span)) }
        }
    }
    private var eventResults: [FollowedEvent] {
        let q = manager.searchText.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        return manager.activeHotspots.flatMap { s in
            s.events.activeEvents.filter { e in
                !e.cancelled && e.endTime > Date()
                && (e.title.localizedCaseInsensitiveContains(q) || (e.creatorName ?? "").localizedCaseInsensitiveContains(q))
            }.map { FollowedEvent(spot: s, event: $0) }
        }
        .sorted { $0.event.startTime < $1.event.startTime }
        .prefix(5).map { $0 }
    }
    private var artistResults: [NoctCreator] {
        let q = manager.searchText.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        return Array(manager.creators.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(4))
    }
    /// Etkinlik: haritada mekâna git + etkinlik sayfası
    private func goToEvent(_ f: FollowedEvent) {
        goToVenue(f.spot)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { searchEvent = f }
    }
    private func submitSearch() {
        if let v = manager.searchResults.first { goToVenue(v) }
        else if let e = eventResults.first { goToEvent(e) }
        else if let a = artistResults.first { closeSearch(); searchArtist = ArtistRef(id: a.id) }
        else if let p = places.results.first { goToPlace(p) }
    }

    /// İl / ilçe baloncuğuna dokununca o bölgeye yaklaş
    private func zoom(to c: AreaCluster) {
        // Baloncuğun durduğu sıcak noktaya, bir alt seviyeyi gösterecek kadar yaklaş
        // Henüz mekânı olmayan dünya şehri: doğrudan kamuya açık alanların görüneceği yakınlığa in
        let d: Double = c.id.hasPrefix("seed_") && level == .province ? 0.2 : (level == .country ? 4 : (level == .province ? 0.6 : 0.05))
        withAnimation { pos = .region(MKCoordinateRegion(center: c.center, span: MKCoordinateSpan(latitudeDelta: d, longitudeDelta: d))) }
    }
    
    var body: some View {
        ZStack(alignment: .top) {
            Map(position: $pos) {
                UserAnnotation {
                    ZStack {
                        Circle().fill(NoctTheme.accent.opacity(0.2)).frame(width: 24, height: 24)
                        Circle().fill(NoctTheme.text).frame(width: 16, height: 16)
                        Circle().fill(NoctTheme.accent).frame(width: 12, height: 12)
                    }.shadow(color: NoctTheme.shadow, radius: 5)
                }
                // Kamuya açık alanlar (OpenStreetMap, dünya çapında): stadyum, tiyatro, müze, meydan, plaj...
                // Şehir yakınlığında bilinenler (Wikidata'lı), yaklaşınca hepsi
                if span < 0.3 {
                    ForEach(level == .venue ? manager.osmSpots : manager.osmSpots.filter { $0.wikidata != nil }) { spot in
                        Annotation(spot.name, coordinate: spot.coordinate) {
                            Button(action: { tapVenue(spot) }) { NoctPlaceMarker(spot: spot, isSelected: previewSpot?.id == spot.id) }.buttonStyle(.plain)
                        }
                    }
                }
                if level == .venue {
                    ForEach(manager.activeHotspots) { spot in
                        Annotation(spot.name, coordinate: spot.coordinate) {
                            Button(action: { tapVenue(spot) }) {
                                NoctLiveMarker(spot: spot, latest: latestMoment(spot), isSelected: previewSpot?.id == spot.id)
                            }.buttonStyle(.plain)
                        }
                    }
                } else {
                    let real = areas.clusters(spots: manager.activeHotspots, liveVenueIds: liveVenueIds, level: level)
                    ForEach(real + areas.seedClusters(level: level, existing: real)) { c in
                        Annotation("", coordinate: c.center) {
                            Button(action: { zoom(to: c) }) {
                                AreaBubble(cluster: c, photos: areaPhotos(c), scale: level == .country ? max(0.55, min(1, 18 / span)) : 1)
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .ignoresSafeArea()
            .simultaneousGesture(TapGesture().onEnded { isSearchFocused = false })
            .onMapCameraChange(frequency: .onEnd) { context in manager.updateVisibleSpots(region: context.region); let d = context.region.span.latitudeDelta; if MapLevel.from(latitudeDelta: d) != level || abs(d - span) / max(span, 0.0001) > 0.05 { span = d } }
            .task(id: manager.activeHotspots.count) { await areas.resolve(manager.activeHotspots) }
            
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                HStack {
                    Image(systemName: "magnifyingglass").foregroundColor(NoctTheme.secondaryText)
                    TextField("Venue, event, artist, place", text: $manager.searchText).focused($isSearchFocused).foregroundColor(NoctTheme.text)
                        .submitLabel(.search)
                        .onSubmit { submitSearch() }
                        .onChange(of: manager.searchText) { _, n in
                            manager.searchRegisteredVenues(query: n)
                            places.update(n, near: manager.userLocation?.coordinate)
                        }
                    if !manager.searchText.isEmpty {
                        Button(action: { manager.searchText = ""; places.update("", near: nil); isSearchFocused = false }) { Image(systemName: "xmark.circle.fill").foregroundColor(NoctTheme.secondaryText) }
                    }
                }.padding(12).background(NoctTheme.surface).cornerRadius(20).shadow(color: NoctTheme.shadow, radius: 10)
                    // Konumuma dön (arama kutusunun yanında)
                    Button(action: goToMe) {
                        Image(systemName: "location.fill").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                            .frame(width: 46, height: 46)
                            .background(NoctTheme.surface, in: Circle())
                            .overlay(Circle().stroke(Color.white.opacity(0.08), lineWidth: 1))
                            .shadow(color: NoctTheme.shadow, radius: 10)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal).padding(.top, 50)
                
                if isSearchFocused && !manager.searchText.isEmpty && (!manager.searchResults.isEmpty || !places.results.isEmpty || !eventResults.isEmpty || !artistResults.isEmpty) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            if !manager.searchResults.isEmpty {
                                searchHeader("VENUES")
                                ForEach(manager.searchResults.prefix(6)) { item in
                                    Button(action: { goToVenue(item) }) {
                                        HStack(spacing: 12) {
                                            ProfileCircle(imgBase64: item.img, size: 36, fallbackIcon: "building.2.fill")
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(item.name).foregroundColor(NoctTheme.text).bold().lineLimit(1)
                                                Text(venueSubtitle(item)).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                                            }
                                            Spacer()
                                            Image(systemName: "arrow.up.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                                        }.padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                            if !eventResults.isEmpty {
                                searchHeader("EVENTS")
                                ForEach(eventResults) { f in
                                    Button(action: { goToEvent(f) }) {
                                        HStack(spacing: 12) {
                                            EventPosterFill(venueId: f.spot.id, event: f.event, fallbackLogo: f.spot.img)
                                                .frame(width: 36, height: 46).clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(f.event.title).foregroundColor(NoctTheme.text).bold().lineLimit(1)
                                                Text("\(f.spot.name) · \(f.event.startTime.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                                                    .font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                                            }
                                            Spacer()
                                            if f.event.isLiveNow {
                                                Text("NOW").font(.noct(10, .heavy)).foregroundColor(.white)
                                                    .padding(.horizontal, 7).padding(.vertical, 3).background(TonightStyle.grad, in: Capsule())
                                            }
                                        }.padding(.horizontal, 14).padding(.vertical, 8).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                            if !artistResults.isEmpty {
                                searchHeader("ARTISTS")
                                ForEach(artistResults) { c in
                                    Button(action: { closeSearch(); searchArtist = ArtistRef(id: c.id) }) {
                                        HStack(spacing: 12) {
                                            ProfileCircle(imgBase64: c.img ?? "", size: 36, fallbackIcon: "music.mic")
                                            HStack(spacing: 4) {
                                                Text(c.name).foregroundColor(NoctTheme.text).bold().lineLimit(1)
                                                Image(systemName: "checkmark.seal.fill").font(.system(size: 12)).foregroundColor(TonightStyle.lilac)
                                            }
                                            Spacer()
                                        }.padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                            if !places.results.isEmpty {
                                searchHeader("PLACES")
                                ForEach(Array(places.results.enumerated()), id: \.offset) { _, c in
                                    Button(action: { goToPlace(c) }) {
                                        HStack(spacing: 12) {
                                            Image(systemName: "mappin.and.ellipse").font(.system(size: 15, weight: .semibold)).foregroundColor(.white)
                                                .frame(width: 36, height: 36).background(Color.white.opacity(0.1), in: Circle())
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(c.title).foregroundColor(NoctTheme.text).bold().lineLimit(1)
                                                if !c.subtitle.isEmpty { Text(c.subtitle).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1) }
                                            }
                                            Spacer()
                                        }.padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
                                    }.buttonStyle(.plain)
                                }
                            }
                        }.padding(.vertical, 6)
                        .background(NoctTheme.surface).cornerRadius(18).padding(.horizontal).shadow(color: NoctTheme.shadow, radius: 8)
                    }.frame(maxHeight: 360).padding(.top, 8)
                }
                if !isSearchFocused && !manager.featuredItems.isEmpty {
                    FeaturedStrip(items: manager.featuredItems) { spot in goToVenue(spot) }.padding(.top, 10)
                }
            }
            
            VStack(spacing: 12) {
                Spacer()
                
                if manager.locationStatus != .authorizedWhenInUse && manager.locationStatus != .authorizedAlways {
                    LocationPromptCard(manager: manager).padding(.horizontal)
                }
                
                // Bu bölgedeki canlı paylaşımlar
                if let p = previewSpot {
                    let sp = manager.activeHotspots.first(where: { $0.id == p.id }) ?? manager.osmSpots.first(where: { $0.id == p.id }) ?? p
                    VenueMapPreview(manager: manager, spot: sp, moments: manager.isGuest ? [] : venueMoments(sp.id),
                                    onMoment: { id in openFeed(sp.id, start: id) },
                                    onOpen: { selectedSpot = sp },
                                    onShare: {
                                        if sp.id.hasPrefix("osm_") && !manager.activeHotspots.contains(where: { $0.id == sp.id }) {
                                            Task { if await manager.materializePlace(sp) == nil { shareSpot = manager.activeHotspots.first { $0.id == sp.id } ?? sp } }
                                        } else { shareSpot = sp }
                                    },
                                    onClose: { withAnimation(.spring(response: 0.35, dampingFraction: 0.9)) { previewSpot = nil } })
                        .padding(.horizontal, 12).padding(.bottom, 14)
                        .id(sp.id)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                } else if !manager.isGuest && manager.currentVenueId == nil && !manager.checkInChoices.isEmpty {
                    // "Bu mekânda mısın?" (en yakın mekân önce)
                    CheckInChoiceCard(manager: manager).padding(.horizontal)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                
                // Ortamı paylaş: sadece bir mekânda check-in yaptıysan (paylaşım haritada canlı baloncuk olur)
                if previewSpot == nil && !manager.isGuest && manager.currentVenueId == nil && manager.checkInChoices.isEmpty && !manager.nearbyVenues().isEmpty {
                    // Yakında mekân var ama check-in yok: sor
                    Button(action: { showCheckIn = true }) {
                        HStack(spacing: 8) {
                            Image(systemName: "mappin.and.ellipse")
                            Text("Check in").bold()
                            Text("· \(manager.nearbyVenues().first?.spot.name ?? "")").lineLimit(1).opacity(0.85)
                        }
                        .font(.subheadline).foregroundColor(.white)
                        .padding(.horizontal, 18).frame(height: 46)
                        .background(TonightStyle.grad, in: Capsule())
                        .shadow(color: TonightStyle.hot.opacity(0.45), radius: 14, y: 6)
                    }.buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                }
                if previewSpot == nil, !manager.isGuest, let vid = manager.currentVenueId, let here = manager.activeHotspots.first(where: { $0.id == vid }) {
                    let tonightCount = manager.moments.filter { $0.venueId == here.id && Date().timeIntervalSince($0.timestamp) < 6 * 3600 }.count
                    Button(action: { shareSpot = here }) {
                        HStack(spacing: 8) {
                            Image(systemName: "camera.fill")
                            Text(tonightCount == 0 ? "Leave the first moment" : "Leave a moment").bold()
                            Text("· \(here.name)").lineLimit(1).opacity(0.85)
                        }
                        .font(.subheadline).foregroundColor(.white)
                        .padding(.horizontal, 18).frame(height: 46)
                        .background(TonightStyle.grad, in: Capsule())
                        .shadow(color: TonightStyle.hot.opacity(0.45), radius: 14, y: 6)
                    }.buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                }
                
                if previewSpot == nil {
                    Button(action: { showList.toggle() }) {
                        AreaListButton(count: manager.visibleSpots.count)
                    }.buttonStyle(.plain).padding(.bottom, 16)
                }
            }
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: manager.currentVenueId)
            .animation(.spring(response: 0.35, dampingFraction: 0.85), value: manager.checkInChoices.map { $0.id })
        }
        .sheet(item: $selectedSpot) { spot in NoctSheetWrap { VenueDetailView(manager: manager, spot: manager.activeHotspots.first(where: { $0.id == spot.id }) ?? spot, showAuthFlow: $showAuthFlow).presentationDetents([.fraction(0.85), .large]) } }
        .sheet(isPresented: $showList) { NoctSheetWrap { NearSpotsListView(manager: manager, spots: manager.visibleSpots, selectedSpot: $selectedSpot, isShown: $showList) } }
        .fullScreenCover(item: $shareSpot) { sp in ShareMomentSheet(manager: manager, spot: sp) }
        .sheet(item: $searchEvent) { f in NoctSheetWrap {
            EventDetailModal(event: f.event, venueId: f.spot.id, featured: f.spot.isFeatured(f.event),
                             onTicketTap: { manager.recordTicketClick(f.spot.id) }, manager: manager, spot: f.spot)
        } }
        .sheet(isPresented: $showCheckIn) { NoctSheetWrap { CheckInSheet(manager: manager).presentationDetents([.medium, .large]) } }
        .sheet(item: $searchArtist) { r in NoctSheetWrap { NavigationStack { CreatorProfileView(manager: manager, creatorId: r.id) } } }
        .fullScreenCover(item: $feedRequest) { r in
            MomentFeedViewer(manager: manager, moments: r.moments, startId: r.startId)
        }
        .onAppear { if let l = manager.userLocation { pos = .region(MKCoordinateRegion(center: l.coordinate, span: MKCoordinateSpan(latitudeDelta: 0.01, longitudeDelta: 0.01))) } }
    }
}

// MARK: - 3. NOCTNOCT (FRIENDS) VIEW
