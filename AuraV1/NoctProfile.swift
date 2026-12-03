import SwiftUI
import PhotosUI

// MARK: - 4. PROFİL (Instagram tarzı vitrin + hesap değiştirici)
struct ProfileView: View {
    @ObservedObject var manager: NoctManager
    @State private var selId: String? = nil
    @State private var showSwitcher = false
    @State private var showAddBiz = false
    @State private var showSettings = false
    @State private var showNewCreator = false

    private var selectedBiz: BusinessProfile? { selId.flatMap { id in manager.currentUser?.ownedBusinesses.first { $0.id == id } } }
    /// Sanatçı profili artık kişisel hesabın kendisi (ayrı hesap yok)
    private var selectedCreator: NoctCreator? { nil }

    var body: some View {
        VStack(spacing: 0) {
            // Üst çubuk: hesap adı ⌄ · paylaş · ayarlar
            HStack(spacing: 10) {
                Button(action: { showSwitcher = true }) {
                    HStack(spacing: 8) {
                        ProfileCircle(imgBase64: selectedCreator?.img ?? selectedBiz?.logoBase64 ?? manager.currentUser?.profileImgBase64 ?? "", size: 28,
                                      fallbackIcon: selectedCreator?.kindIcon ?? (selectedBiz == nil ? "person.fill" : "building.2.fill"))
                        Text(selectedCreator?.name ?? selectedBiz?.name ?? manager.currentUser?.username ?? "")
                            .font(.noct(21, .heavy)).foregroundColor(NoctTheme.text).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold)).foregroundColor(NoctTheme.secondaryText)
                    }
                }.buttonStyle(.plain)
                Spacer()
                if selectedBiz == nil && selectedCreator == nil, let me = manager.currentUser {
                    ShareLink(item: NoctLink.user(me.id).shareURL, message: Text(String(localized: "Find me on Noct: @\(me.username)"))) {
                        Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .semibold)).foregroundColor(NoctTheme.text)
                            .frame(width: 38, height: 38).background(NoctTheme.surface, in: Circle())
                    }
                }
                Button(action: { showSettings = true }) {
                    Image(systemName: "gearshape.fill").font(.system(size: 17)).foregroundColor(NoctTheme.text)
                        .frame(width: 38, height: 38).background(NoctTheme.surface, in: Circle())
                        .overlay(alignment: .topTrailing) {
                            // Noct ekibinden okunmamış mesaj ya da ekip daveti varsa
                            if manager.supportUnread > 0 || !manager.venueInvites.isEmpty {
                                Circle().fill(Color.red).frame(width: 10, height: 10).overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                            }
                        }
                }.buttonStyle(.plain)
            }
            .padding(.horizontal).padding(.vertical, 10)
            .background(NoctTheme.bg)

            ScrollView {
                if let biz = selectedBiz {
                    BusinessDashboard(manager: manager, biz: biz)
                } else {
                    MyProfileView(manager: manager)
                }
            }
            .background(NoctTheme.bg)
        }
        .background(NoctTheme.bg)
        .onChange(of: manager.currentUser?.ownedBusinesses.map(\.id) ?? []) { _, ids in
            if let s = selId, !s.hasPrefix("c:"), !ids.contains(s) { selId = nil }
        }
        .sheet(isPresented: $showSwitcher) { NoctSheetWrap {
            AccountSwitcherSheet(manager: manager, selected: selId) { id in selId = id } onAdd: {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showAddBiz = true }
            }
        } }
        .sheet(isPresented: $showNewCreator) { NoctSheetWrap { CreatorApplySheet(manager: manager) } }
        .task { await manager.loadMyCreatorClaims() }
        .sheet(isPresented: $showAddBiz) { NoctSheetWrap { ClaimVenueSheet(manager: manager) } }
        .sheet(isPresented: $showSettings) { NoctSheetWrap { SettingsView(manager: manager) } }
    }
}

/// Hesap değiştir: kişisel + işletmeler (küçük daireler)
struct AccountSwitcherSheet: View {
    @ObservedObject var manager: NoctManager
    let selected: String?
    let onPick: (String?) -> Void
    let onAdd: () -> Void
    var onAddCreator: () -> Void = {}
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Capsule().fill(Color.white.opacity(0.25)).frame(width: 40, height: 5).frame(maxWidth: .infinity).padding(.vertical, 10)
            if let me = manager.currentUser {
                row(img: me.profileImgBase64, icon: "person.fill", title: me.username, sub: String(localized: "Personal"), isOn: selected == nil) { onPick(nil) }
                ForEach(me.ownedBusinesses, id: \.id) { b in
                    row(img: b.logoBase64, icon: "building.2.fill", title: b.name, sub: manager.myRole(in: b.id)?.title ?? String(localized: "Business"), isOn: selected == b.id) { onPick(b.id) }
                }
            }
            Divider().overlay(Color.white.opacity(0.08)).padding(.vertical, 6)
            Button(action: { dismiss(); onAdd() }) {
                HStack(spacing: 14) {
                    Image(systemName: "plus").font(.system(size: 18, weight: .bold)).foregroundColor(NoctTheme.text)
                        .frame(width: 46, height: 46).overlay(Circle().stroke(Color.white.opacity(0.2), lineWidth: 1.5))
                    Text("Add a venue").bold().foregroundColor(NoctTheme.text)
                    Spacer()
                }.padding(.horizontal).padding(.vertical, 6)
            }.buttonStyle(.plain)
            Spacer(minLength: 10)
        }
        .background(NoctTheme.bg)
        .presentationDetents([.height(CGFloat(200 + 64 * (manager.currentUser?.ownedBusinesses.count ?? 0))), .large])
    }

    private func row(img: String, icon: String, title: String, sub: String, isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: { action(); dismiss() }) {
            HStack(spacing: 14) {
                ProfileCircle(imgBase64: img, size: 46, fallbackIcon: icon)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                    Text(sub).font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
                Spacer()
                Image(systemName: isOn ? "checkmark.circle.fill" : "circle")
                    .font(.title3).foregroundColor(isOn ? NoctTheme.accent : NoctTheme.secondaryText.opacity(0.5))
            }.padding(.horizontal).padding(.vertical, 6).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

// MARK: - Kendi profilim: vitrin + "Hesabım"
struct MyProfileView: View {
    @ObservedObject var manager: NoctManager
    @State private var avatarItem: PhotosPickerItem?
    @State private var galleryItem: PhotosPickerItem?
    @State private var showEdit = false
    @State private var showPersonalInfo = false
    @State private var showFindFriends = false
    @State private var showFriends = false
    @State private var reservationToCancel: NoctReservation?

    var body: some View {
        if let me = manager.currentUser {
            VStack(spacing: 18) {
                if !manager.emailVerified { EmailVerifyBanner(manager: manager).padding(.horizontal) }
                LineupInvitesCard(manager: manager)

                ProfileShowcase(manager: manager, user: me, isMe: true, photos: manager.myPhotos, photosLoaded: true,
                                avatarItem: $avatarItem, galleryItem: $galleryItem,
                                onEdit: { showEdit = true }, onFriends: { showFriends = true })

                if let msg = manager.profileMessage {
                    Text(msg).font(.caption).foregroundColor(.red).padding(.horizontal)
                }

                // Profil görevleri (rezervasyonlar artık NoctNoct'ta, mekânla sohbet olarak)
                ProfileQuestsCard(manager: manager, onEdit: { showEdit = true }, onPersonalInfo: { showPersonalInfo = true }, onFindFriends: { showFindFriends = true })
                    .padding(.horizontal)
                Spacer(minLength: 100)
            }
            .padding(.top, 6)
            .sheet(isPresented: $showEdit) { NoctSheetWrap {
                // Sanatçı hesabında kişi ve sahne kimliği aynı: tek düzenleme ekranı
                if let a = manager.myArtist { CreatorEditSheet(manager: manager, creator: a) } else { EditProfileSheet(manager: manager) }
            } }
            .sheet(isPresented: $showPersonalInfo) { NoctSheetWrap { NavigationStack { PersonalInfoView(manager: manager) } } }
            .sheet(isPresented: $showFindFriends) { NoctSheetWrap { FindFriendsView(manager: manager) } }
            .sheet(isPresented: $showFriends) { NoctSheetWrap { FriendsView(manager: manager) } }
            .confirmationDialog("Cancel this reservation?", isPresented: Binding(get: { reservationToCancel != nil }, set: { if !$0 { reservationToCancel = nil } }), titleVisibility: .visible, presenting: reservationToCancel) { r in
                Button("Cancel reservation", role: .destructive) { manager.cancelReservation(r) }
                Button("Keep it", role: .cancel) {}
            } message: { r in Text("\(r.venueName) · \(r.whenText)") }
            .onAppear { manager.loadPastPlans() }
            .onChange(of: avatarItem) { _, item in
                guard let item = item else { return }
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d),
                       let c = ui.noctJPEG(maxDimension: 400, maxBytes: 80_000) {
                        manager.updateProfileImage(base64: c.base64EncodedString())
                    }
                    avatarItem = nil
                }
            }
            .onChange(of: galleryItem) { _, item in
                guard let item = item else { return }
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d),
                       let c = ui.noctJPEG(maxDimension: 1080, maxBytes: 200_000) {
                        manager.addProfilePhoto(c)
                    } else {
                        manager.profileMessage = String(localized: "Could not prepare this photo.")
                    }
                    galleryItem = nil
                }
            }
        }
    }

    private func accountRow(_ icon: String, _ title: String, _ value: String, alert: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 14) {
                Image(systemName: icon).foregroundColor(NoctTheme.accent).frame(width: 24)
                Text(title).foregroundColor(NoctTheme.text)
                Spacer()
                Text(value).font(.caption).foregroundColor(alert ? .red : NoctTheme.secondaryText)
                Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
            }.padding(.horizontal, 14).padding(.vertical, 14).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    @ViewBuilder
    private var reservations: some View {
        let list = manager.myReservations.filter { $0.isUpcoming && ($0.status != "cancelled" || $0.ownerNote != nil) }
        if !list.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(list) { r in
                        Button(action: { if r.isActive { reservationToCancel = r } }) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Image(systemName: "fork.knife").foregroundColor(NoctTheme.accent)
                                    Text(r.venueName).font(.subheadline).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                                }
                                Text(r.whenText).font(.caption).foregroundColor(NoctTheme.secondaryText)
                                if let n = r.ownerNote { Text(n).font(.caption2).foregroundColor(.red).lineLimit(2) }
                                ReservationStatusPill(status: r.status, label: r.statusLabel)
                            }
                            .frame(width: 220, alignment: .leading).padding(12)
                            .background(NoctTheme.surface).cornerRadius(15)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
        }
    }
}

// MARK: - VİTRİN (kendi profilim ve başkasının profili aynı tasarım)
struct ProfileShowcase: View {
    @ObservedObject var manager: NoctManager
    let user: User
    let isMe: Bool
    let photos: [NoctPhoto]
    let photosLoaded: Bool
    var avatarItem: Binding<PhotosPickerItem?>? = nil
    var galleryItem: Binding<PhotosPickerItem?>? = nil
    var onEdit: () -> Void = {}
    var onFriends: () -> Void = {}
    var onMessage: (() -> Void)? = nil
    var onInvite: (() -> Void)? = nil

    @State private var tab = 0
    @State private var viewer: ViewerItem?
    @State private var storyStart: MomentStart?
    @State private var memory: NoctPlan?
    @State private var showFollowing = false
    @State private var shine = false
    @Namespace private var tabNS
    @State private var didInitTab = false
    @State private var showNewGig = false
    @State private var showFeatureArt = false
    @State private var myEvent: FollowedEvent?
    @State private var editGig: GigRequest?
    @State private var showFollowers = false
    @State private var showArtistEdit = false
    @State private var gigs: [GigRequest]?
    @State private var gigDetail: FollowedEvent?
    @State private var didLoadGigs = false
    @State private var showAnnounce = false
    @State private var showStudio = false
    @State private var showAllUpcoming = false
    @State private var allDetail: FollowedEvent?
    @State private var openVenue: NoctSpot?
    @State private var showAvatarChoice = false
    @State private var gallery: GalleryItem?
    @Environment(\.openURL) private var openURL
    
    /// Kişi sanatçı/influencer ise sanatçı bilgisi (profil sanatçı moduna geçer)
    private var artist: NoctCreator? { manager.artist(of: user.id) }
    private var artistEvents: [FollowedEvent] { artist.map { manager.creatorEvents($0.id) } ?? [] }

    private var isFriend: Bool { manager.currentUser?.friends.contains(user.id) == true }
    private var locked: Bool { !isMe && user.profilePrivate == true && !isFriend }
    private var hideVenues: Bool { !isMe && user.hideVenues == true }
    private var venueNow: NoctSpot? {
        // "Gittiğim mekânları gizle" açıksa şu an bulunduğu mekân da başkalarının profilinde görünmez
        guard user.showOnline != false, isMe || user.hideVenues != true, let v = user.activeVenueId else { return nil }
        return manager.activeHotspots.first { $0.id == v }
    }
    private var liveMoments: [NoctMoment] { manager.moments.filter { $0.userId == user.id }.sorted { $0.timestamp > $1.timestamp } }
    private var outTonight: Bool { venueNow != nil || user.activeTonightOption == .out || !liveMoments.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            if locked {
                VStack(spacing: 10) {
                    Image(systemName: "lock.fill").font(.system(size: 30)).foregroundColor(NoctTheme.secondaryText)
                    Text("This profile is private").font(.headline).foregroundColor(NoctTheme.text)
                    Text("Add them as a friend to see their nights.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }.frame(maxWidth: .infinity).padding(.vertical, 40)
            } else {
                // Noct Ritmi şimdilik beklemede (kart kodu duruyor)
                if artist != nil { upcomingPreview }
                tabs
                tabContent
                hauntsRow
            }
        }
        .fullScreenCover(item: $viewer) { PhotoViewer(image: $0.image, seconds: nil) }
        .fullScreenCover(item: $gallery) { NoctPhotoViewer(item: $0) }
        .fullScreenCover(item: $storyStart) { st in MomentFeedViewer(manager: manager, moments: liveMoments, startId: st.id) }
        .sheet(item: $memory) { it in NoctSheetWrap { PlanDetailView(manager: manager, plan: it) } }
        .sheet(isPresented: $showFollowing) { NoctSheetWrap { FollowingSheet(manager: manager, user: user) } }
        .sheet(isPresented: $showNewGig, onDismiss: { Task { gigs = await manager.fetchMyGigRequests() } }) { NoctSheetWrap {
            if let a = artist { CreateGigSheet(manager: manager, creator: a) }
        } }
        .sheet(isPresented: $showFollowers) { NoctSheetWrap { if let a = artist { CreatorFollowersSheet(manager: manager, creatorId: a.id) } } }
        .sheet(item: $myEvent) { f in NoctSheetWrap { if let a = artist { ArtistEventSheet(manager: manager, item: f, creator: a) } } }
        .sheet(item: $editGig, onDismiss: { Task { gigs = await manager.fetchMyGigRequests() } }) { g in NoctSheetWrap {
            if let a = artist { CreateGigSheet(manager: manager, creator: a, editing: g) }
        } }
        .sheet(isPresented: $showArtistEdit) { NoctSheetWrap { if let a = artist { CreatorEditSheet(manager: manager, creator: a) } } }
        .sheet(isPresented: $showAnnounce) { NoctSheetWrap { if let a = artist { AnnounceSheet(manager: manager, source: .artist(a), followerCount: a.followers) } } }
        .sheet(item: $gigDetail) { f in NoctSheetWrap {
            EventDetailModal(event: f.event, venueId: f.spot.id, featured: f.spot.isFeatured(f.event), onTicketTap: { manager.recordTicketClick(f.spot.id) }, manager: manager, spot: f.spot)
        } }
        .onAppear { didInitTab = true }
        .sheet(item: $openVenue) { s in NoctSheetWrap { VenueDetailView(manager: manager, spot: s, showAuthFlow: .constant(false)) } }
        .sheet(isPresented: $showAllUpcoming) { NoctSheetWrap {
            NavigationStack {
                ScrollView { upcomingTab.padding(.vertical) }
                    .background(NoctTheme.bg)
                    .navigationTitle("Upcoming").navigationBarTitleDisplayMode(.inline)
                    .sheet(item: $allDetail) { f in NoctSheetWrap {
                        EventDetailModal(event: f.event, venueId: f.spot.id, featured: f.spot.isFeatured(f.event), onTicketTap: { manager.recordTicketClick(f.spot.id) }, manager: manager, spot: f.spot)
                    } }
            }
        } }
    }

    // MARK: NOCT PASS (bilet şeklinde kimlik kartı)
    private var accent: Color { NoctMusicDNA.color(for: NoctMusicDNA.compute(user: user, spots: manager.activeHotspots).first?.genre) }
    
    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            passCard
            // Sanatçının kendi markası: kartın hemen altında (sponsor damgalarından ayrı)
            if let a = artist, a.isArtist { CreatorFounderLine(manager: manager, creatorId: a.id) }
            buttons
        }
        .padding(.horizontal)
    }
    
    private var passCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                // Üst şerit: NOCT PASS · damgalar · pass numarası
                HStack(alignment: .center, spacing: 8) {
                    // Her zaman İngilizce: NOCT DJ PASS, NOCT SINGER PASS… (sadece bu alanda)
                    Text(verbatim: passKindTitle)
                        .font(.noct(11, .heavy)).kerning(3).foregroundColor(.white.opacity(0.75)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 4)
                    if let a = artist, !locked {
                        BrandSealStack(keys: ["artist:\(a.id)"], country: a.countryCode ?? "", size: .medium)
                    }
                    if let a = artist, !a.isFeatured, let h = NoctHeat.label(a.heat ?? 0) {
                        Text(h).font(.noct(10, .heavy)).foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 4).background(NoctHeat.warm, in: Capsule())
                    }
                }

                // Kimlik: fotoğraf + büyük ad + @kullanıcı adı rozeti
                HStack(alignment: .center, spacing: 16) {
                    avatar
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(verbatim: passTitle).font(.noct(27, .black)).foregroundColor(.white)
                                .lineLimit(2).minimumScaleFactor(0.6).fixedSize(horizontal: false, vertical: true)
                            if artist?.isVerified == true { Image(systemName: "checkmark.seal.fill").font(.noct(16, .bold)).foregroundStyle(TonightStyle.grad) }
                        }
                        // @kullanıcı adı: biletteki "yolcu kodu" gibi cam rozet
                        HStack(spacing: 6) {
                            Text(verbatim: "@" + user.username)
                                .font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundColor(.white)
                                .lineLimit(1).minimumScaleFactor(0.7)
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(.ultraThinMaterial.opacity(0.7), in: Capsule())
                                .overlay(Capsule().stroke(LinearGradient(colors: [.white.opacity(0.5), .white.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1))
                        }
                        if let a = artist, a.isArtist, let g = a.genres, !g.isEmpty {
                            Text(g.prefix(3).map { noctLoc($0) }.joined(separator: " · ")).font(.noct(12, .semibold)).foregroundColor(.white.opacity(0.75)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }

                if !locked, let v = venueNow {
                    HStack(spacing: 6) {
                        Circle().fill(Color.green).frame(width: 8, height: 8).shadow(color: .green, radius: 4)
                        Text("At \(v.name) now").font(.noct(13, .bold)).foregroundColor(.white)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6).background(Color.black.opacity(0.28), in: Capsule())
                } else if !locked, let t = user.activeTonightOption {
                    Text(t.label).font(.noct(13, .bold)).foregroundColor(.white.opacity(0.92))
                        .padding(.horizontal, 10).padding(.vertical, 6).background(Color.black.opacity(0.22), in: Capsule())
                }
                if let bio = user.bio, !bio.isEmpty {
                    Text(bio).font(.subheadline).foregroundColor(.white.opacity(0.92)).fixedSize(horizontal: false, vertical: true)
                }

                // Bilet alanları
                HStack(alignment: .bottom, spacing: 16) {
                    passField(String(localized: "MEMBER SINCE"), user.joinDate.formatted(.dateTime.month(.abbreviated).year()).uppercased())
                    if !locked, let place = passPlace { passField(String(localized: "BASED IN"), place) }
                    Spacer(minLength: 6)
                    // Kişiye özel barkod (okutunca profili açılır) + kayıt sırasına göre üye numarası
                    if let n = user.memberNo { NoctPassBarcode(memberNo: n) }
                }
            }
            .padding(18)

            // Delikli kesim çizgisi
            NoctDashLine().stroke(style: StrokeStyle(lineWidth: 1.2, dash: [5, 5])).foregroundColor(.white.opacity(0.28))
                .frame(height: 1).padding(.horizontal, 22)
            
            // Bilet koçanları
            HStack(spacing: 0) {
                if let a = artist {
                    stub("\(a.followers)", String(localized: "FOLLOWERS")) { if isMe { showFollowers = true } }
                    NoctDashLine(vertical: true).stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 4])).foregroundColor(.white.opacity(0.22)).frame(width: 1, height: 38)
                    stub("\(user.shownFriendCount)", String(localized: "Friends"), badge: isMe ? manager.pendingRequests.count : 0) { if isMe { onFriends() } }
                    NoctDashLine(vertical: true).stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 4])).foregroundColor(.white.opacity(0.22)).frame(width: 1, height: 38)
                    if a.isManager {
                        stub("\(manager.creators.filter { ($0.managerIds ?? []).contains(a.id) }.count)", String(localized: "Artists")) { withAnimation { tab = 3 } }
                    } else {
                        stub("\(artistEvents.count)", String(localized: "Upcoming")) { withAnimation { tab = 3 } }
                    }
                } else {
                stub("\(user.shownFriendCount)", String(localized: "Friends"), badge: isMe ? manager.pendingRequests.count : 0) { if isMe { onFriends() } }
                NoctDashLine(vertical: true).stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 4])).foregroundColor(.white.opacity(0.22)).frame(width: 1, height: 38)
                stub("\((user.followingCreators ?? []).count + (user.followedVenues ?? []).count)", String(localized: "following_stat", defaultValue: "Following")) { showFollowing = true }
                NoctDashLine(vertical: true).stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 4])).foregroundColor(.white.opacity(0.22)).frame(width: 1, height: 38)
                stub("\(max(user.checkInDays?.count ?? 0, user.checkInCount ?? 0))", String(localized: "Nights")) {}
                }
            }
            .padding(.vertical, 14)
        }
        .background(passBackground)
        .clipShape(TicketShape(notchY: 74), style: FillStyle(eoFill: true))
        .overlay(TicketShape(notchY: 74).stroke((artist?.heat ?? 0) > 0 ? AnyShapeStyle(NoctHeat.warm) : AnyShapeStyle(Color.white.opacity(0.10)),
                                                 lineWidth: (artist?.heat ?? 0) > 0 ? 2 : 1))
        .noctFeatured(TicketShape(notchY: 74), active: artist?.isFeatured == true, lineWidth: 2.5, sparkles: 34)
        .shadow(color: artist?.isFeatured == true ? Color(red: 0.7, green: 0.4, blue: 1).opacity(0.35)
                : ((artist?.heat ?? 0) > 0 ? NoctHeat.warmColor.opacity(0.5) : accent.opacity(0.35)), radius: 24, y: 10)
    }
    
    private var passKindTitle: String {
        guard let a = artist else { return "NOCT PASS" }
        let k: String
        switch a.kind {
        case "dj": k = "DJ"
        case "band": k = "BAND"
        case "singer": k = "SINGER"
        case "musician": k = "MUSICIAN"
        case "producer": k = "PRODUCER"
        case "actor", "actor / theatre": k = "ACTOR"
        case "comedian": k = "COMEDIAN"
        case "dancer": k = "DANCER"
        case "photographer": k = "PHOTOGRAPHER"
        case "host": k = "HOST"
        case "instructor": k = "INSTRUCTOR"
        case "athlete": k = "ATHLETE"
        case "organizer": k = "ORGANIZER"
        case "manager": k = "MANAGER"
        case "influencer": k = "CREATOR"
        default: k = "ARTIST"   // görsel sanatçı ve diğer
        }
        return "NOCT \(k) PASS"
    }

    /// Kartın büyük adı: sanatçıysa sahne adı, değilse görünen ad, o da yoksa kullanıcı adı
    private var passTitle: String { artist?.name ?? user.shownName }
    private var passPlace: String? {
        if let c = artist?.city, !c.isEmpty { return c }
        if let a = user.areas?.first { return NoctAreas.label(a) }
        return nil
    }
    private func passField(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(verbatim: label).font(.noct(9, .heavy)).kerning(1.4).foregroundColor(.white.opacity(0.5))
            Text(verbatim: value).font(.noct(13, .heavy)).foregroundColor(.white).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private var passBackground: some View {
        ZStack {
            LinearGradient(colors: [accent.opacity(0.95), Color(red: 0.16, green: 0.07, blue: 0.28), Color(red: 0.07, green: 0.05, blue: 0.11)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(TonightStyle.hot.opacity(0.35)).frame(width: 240).blur(radius: 70).offset(x: 150, y: -110)
            Circle().fill(Color(red: 0.3, green: 0.85, blue: 0.95).opacity(0.18)).frame(width: 200).blur(radius: 70).offset(x: -140, y: 120)
            // ince çizgi deseni
            Canvas { ctx, size in
                var p = Path()
                stride(from: -size.height, to: size.width, by: 14).forEach { x in
                    p.move(to: CGPoint(x: x, y: size.height)); p.addLine(to: CGPoint(x: x + size.height, y: 0))
                }
                ctx.stroke(p, with: .color(.white.opacity(0.035)), lineWidth: 1)
            }
            // Holografik folyo: çapraz, yumuşak gökkuşağı parıltısı (sabit, pil harcamaz)
            LinearGradient(stops: [
                .init(color: .clear, location: 0.18),
                .init(color: Color(red: 0.55, green: 0.85, blue: 1).opacity(0.16), location: 0.34),
                .init(color: Color(red: 1, green: 0.55, blue: 0.85).opacity(0.18), location: 0.46),
                .init(color: Color(red: 1, green: 0.9, blue: 0.55).opacity(0.12), location: 0.56),
                .init(color: .clear, location: 0.72)
            ], startPoint: .topLeading, endPoint: .bottomTrailing)
            .blendMode(.screen)
            // Üst kenarda ince ışık
            LinearGradient(colors: [.white.opacity(0.14), .clear], startPoint: .top, endPoint: .center)
        }
    }
    
    private var avatar: some View {
        ZStack(alignment: .bottomTrailing) {
            Button(action: {
                if !liveMoments.isEmpty && !locked { showAvatarChoice = true } else { openProfilePhoto() }
            }) {
                ProfileCircle(imgBase64: user.profileImgBase64, size: 78, fallbackIcon: "person.fill")
                    .padding(3)
                    .overlay(Circle().stroke(outTonight ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.35)), lineWidth: outTonight ? 3 : 1.5))
                    .shadow(color: outTonight ? TonightStyle.hot.opacity(0.6) : .clear, radius: 10)
            }
            .buttonStyle(.plain)
            .sheet(isPresented: $showAvatarChoice) { NoctSheetWrap {
                AvatarChoiceSheet(photoB64: user.profileImgBase64, square: false,
                                  momentB64: liveMoments.first?.previewBase64 ?? "", momentCount: liveMoments.count,
                                  onPhoto: { openProfilePhoto() },
                                  onMoments: { if let f = liveMoments.first { storyStart = MomentStart(id: f.id) } })
            } }
            if isMe, let item = avatarItem {
                PhotosPicker(selection: item, matching: .images) {
                    Image(systemName: "camera.fill").font(.system(size: 10)).foregroundColor(.black)
                        .frame(width: 24, height: 24).background(Color.white, in: Circle())
                }
            } else if outTonight {
                Text("🌙").font(.noct(13, .regular)).frame(width: 24, height: 24).background(Color.black.opacity(0.6), in: Circle())
            }
        }
    }
    
    /// Profil fotoğrafını büyük göster (gizli profilde değil)
    private func openProfilePhoto() {
        guard !locked, let ui = NoctImageCache.shared.image(for: user.profileImgBase64) else { return }
        gallery = GalleryItem(images: [ui], title: artist?.name ?? user.username, subtitle: String(localized: "Profile photo"))
    }
    /// Profil fotoğrafları arasında kaydırılabilir görüntüleyici
    private func openGallery(_ p: NoctPhoto) {
        let imgs = photos.compactMap { NoctImageCache.shared.image(for: $0.imageBase64) }
        let idx = photos.firstIndex(where: { $0.id == p.id }) ?? 0
        gallery = GalleryItem(images: imgs, index: idx, title: artist?.name ?? user.username, subtitle: String(localized: "Photos"))
    }
    
    private func stub(_ v: String, _ l: String, badge: Int = 0, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(Int(v).map(noctCount) ?? v).font(.noct(20, .black, design: .rounded)).foregroundColor(.white)
                    .overlay(alignment: .topTrailing) {
                        // Bekleyen arkadaşlık istekleri (sadece kendi profilimde)
                        if badge > 0 {
                            Text("\(badge)").font(.noct(10, .heavy)).foregroundColor(.white)
                                .padding(.horizontal, 5).frame(minWidth: 17, minHeight: 17)
                                .background(Color.red, in: Capsule()).offset(x: 16, y: -6)
                        }
                    }
                Text(l.uppercased(with: Locale.current)).font(.noct(9, .bold)).kerning(1.2).foregroundColor(.white.opacity(0.6))
            }.frame(maxWidth: .infinity).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
    
    @ViewBuilder
    private var buttons: some View {
        VStack(spacing: 8) {
            mainButtons
            if let a = artist { linkChips(a) }
        }
    }
    
    /// Sanatçı linkleri (Instagram, Spotify...)
    @ViewBuilder
    private func linkChips(_ a: NoctCreator) -> some View {
        let links = ["instagram", "spotify", "soundcloud", "youtube"].compactMap { k in a.link(k).map { (k, $0) } }
        if !links.isEmpty {
            HStack(spacing: 8) {
                ForEach(links, id: \.0) { item in
                    Button(action: { openURL(item.1) }) {
                        Label(item.0.capitalized, systemImage: NoctCreator.linkIcon(item.0)).font(.caption).bold()
                            .padding(.horizontal, 10).frame(height: 30)
                            .background(NoctTheme.surface, in: Capsule()).foregroundColor(NoctTheme.text)
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 0)
            }
        }
    }
    
    /// Sanatçıyla arkadaşlık ⋯ menüsünde (ana ilişki: takip)
    @ViewBuilder
    private func artistFriendMenu(_ a: NoctCreator) -> some View {
        let me = manager.currentUser
        let incoming = me?.incomingRequests.contains(user.id) == true
        let outgoing = me?.outgoingRequests.contains(user.id) == true
        if !manager.isGuest && (isFriend || incoming || outgoing || a.friendRequestsOff != true) {
            Menu {
                if isFriend {
                    Button(role: .destructive) { manager.removeFriend(user.id) } label: { Label("Remove friend", systemImage: "person.badge.minus") }
                } else if incoming {
                    Button { manager.acceptFriendRequest(userId: user.id) } label: { Label("Accept friend request", systemImage: "person.crop.circle.badge.checkmark") }
                } else if outgoing {
                    Button(role: .destructive) { manager.cancelFriendRequest(user.id) } label: { Label("Cancel friend request", systemImage: "xmark") }
                } else {
                    Button { manager.sendFriendRequest(to: user.id) } label: { Label("Add as friend", systemImage: "person.badge.plus") }
                }
                if isFriend, let inv = onInvite { Button(action: inv) { Label("Invite to a plan", systemImage: "calendar.badge.plus") } }
            } label: {
                Image(systemName: isFriend ? "person.2.fill" : (outgoing ? "clock" : "ellipsis")).font(.subheadline).foregroundColor(NoctTheme.text)
                    .frame(width: 46, height: 40).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
            }
        }
    }
    
    @ViewBuilder
    private var mainButtons: some View {
        if isMe, artist != nil {
            HStack(spacing: 8) {
                pill("Edit", "pencil", filled: false, onEdit)
                // Yeni etkinlik (menajerde: sanatçılar) — diğerleri gibi kare, sadece simge
                Button(action: { if artist?.isManager == true { showStudio = true } else { showNewGig = true } }) {
                    Image(systemName: artist?.isManager == true ? "person.2.fill" : "plus").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                        .frame(width: 46, height: 40).background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain)
                .accessibilityLabel(Text(artist?.isManager == true ? "Artists" : "New event"))
                Button(action: { showFeatureArt = true }) {
                    Image(systemName: "sparkles").font(.subheadline).foregroundStyle(TonightStyle.grad)
                        .frame(width: 46, height: 40).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain)
                .sheet(isPresented: $showFeatureArt) { NoctSheetWrap {
                    if let a = artist {
                        FeatureRequestSheet(manager: manager, options:
                            [FeatureOption(kind: "artist", title: a.name, subtitle: String(localized: "Your artist profile"), creatorId: a.id)]
                            + manager.creatorEvents(a.id).prefix(12).map {
                                FeatureOption(kind: "event", title: $0.event.title, subtitle: "\($0.spot.name) · \($0.event.startTime.formatted(.dateTime.day().month(.abbreviated)))",
                                              venueId: $0.spot.id, eventId: $0.event.id.uuidString)
                            })
                    }
                } }
                Button(action: { showAnnounce = true }) {
                    Image(systemName: "megaphone.fill").font(.subheadline).foregroundColor(NoctTheme.text)
                        .frame(width: 46, height: 40).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain)
                // Stüdyo: seriler, marka işbirlikleri, ekip, menajer
                Button(action: { showStudio = true }) {
                    Image(systemName: "square.grid.2x2.fill").font(.subheadline).foregroundStyle(TonightStyle.grad)
                        .frame(width: 46, height: 40).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                }.buttonStyle(.plain)
                .accessibilityLabel(Text("Studio"))
                .sheet(isPresented: $showStudio) { NoctSheetWrap {
                    if let a = artist { NavigationStack { CreatorStudioView(manager: manager, creatorId: a.id) } }
                } }
                ShareLink(item: NoctLink.user(user.id).shareURL, message: Text(String(localized: "Find me on Noct: @\(user.username)"))) {
                    Image(systemName: "square.and.arrow.up").font(.subheadline).foregroundColor(NoctTheme.text)
                        .frame(width: 46, height: 40).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        } else if !isMe, let a = artist {
            HStack(spacing: 8) {
                let f = manager.isFollowingCreator(a.id)
                Button(action: { manager.toggleFollowCreator(a.id) }) {
                    Label(f ? "Following" : "Follow", systemImage: f ? "checkmark" : "plus").font(.subheadline).bold()
                        .frame(maxWidth: .infinity).frame(height: 40)
                        .background(f ? AnyShapeStyle(NoctTheme.surface) : AnyShapeStyle(TonightStyle.grad), in: RoundedRectangle(cornerRadius: 14))
                        .foregroundColor(f ? NoctTheme.text : .white)
                }.buttonStyle(.plain).disabled(manager.isGuest)
                if isFriend, let m = onMessage {
                    Button(action: m) {
                        Image(systemName: "bubble.left.fill").font(.subheadline).foregroundColor(NoctTheme.text)
                            .frame(width: 46, height: 40).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(.plain)
                }
                artistFriendMenu(a)
            }
        } else if isMe {
            HStack(spacing: 8) {
                pill("Edit profile", "pencil", filled: false, onEdit)
                ShareLink(item: NoctLink.user(user.id).shareURL, message: Text(String(localized: "Find me on Noct: @\(user.username)"))) {
                    Label("Share pass", systemImage: "qrcode").font(.subheadline).bold().foregroundColor(.white)
                        .frame(maxWidth: .infinity).frame(height: 40).background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14))
                }
            }
        } else {
            HStack(spacing: 8) {
                FriendActionButton(manager: manager, userId: user.id).frame(maxWidth: .infinity)
                if isFriend, let m = onMessage { pill("Message", "bubble.left.fill", filled: false, m) }
                if isFriend, let inv = onInvite {
                    Button(action: inv) {
                        Image(systemName: "calendar.badge.plus").font(.subheadline).foregroundColor(NoctTheme.text)
                            .frame(width: 46, height: 40).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
    
    private func pill(_ t: LocalizedStringKey, _ icon: String, filled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(t, systemImage: icon).font(.subheadline).bold().foregroundColor(filled ? .white : NoctTheme.text)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(filled ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: RoundedRectangle(cornerRadius: 14))
        }.buttonStyle(.plain)
    }
    
    // MARK: Noct Ritmi: kişinin KENDİ SEÇTİĞİ ilgi alanları (ölçüm iddiası yok) + isteğe bağlı son 90 gün özeti
    @ViewBuilder
    private var soundCard: some View {
        let picks = NoctScene.ordered(user.interests ?? [])
        VStack(alignment: .leading, spacing: 12) {
            if picks.count >= 3 {
                VStack(alignment: .leading, spacing: 10) {
                    Text("NOCT RHYTHM").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText)
                    NoctFlowLayout {
                        ForEach(picks, id: \.self) { i in
                            let sc = NoctScene.scene(for: i)
                            HStack(spacing: 5) {
                                if let sc = sc { Image(systemName: sc.icon).font(.system(size: 10, weight: .bold)).foregroundColor(sc.color) }
                                Text(verbatim: noctLoc(i)).font(.noct(13, .semibold)).foregroundColor(NoctTheme.text)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 6)
                            .background((sc?.color ?? TonightStyle.lilac).opacity(0.14), in: Capsule())
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            } else if isMe && !manager.isGuest {
                Button(action: onEdit) {
                    HStack(spacing: 12) {
                        Image(systemName: "sparkles").font(.title3).foregroundStyle(TonightStyle.grad)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Show your Noct rhythm").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                            Text("Pick at least 3 things you're into: yoga, running, techno, brunch… We use them to find events for you.")
                                .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                    }
                    .padding(14)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(TonightStyle.lilac.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [5, 4])))
                }.buttonStyle(.plain)
            }
            if !locked { NoctActivitySummary(manager: manager, userId: user.id, isMe: isMe) }
        }
        .padding(.horizontal)
    }
    
    // MARK: Yaklaşan (en fazla 3; dokununca tüm liste)
    @ViewBuilder
    private var upcomingPreview: some View {
        let events = artistEvents
        VStack(alignment: .leading, spacing: 10) {
            Button(action: { showAllUpcoming = true }) {
                HStack {
                    Text("UPCOMING · \(events.count)").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText)
                    Spacer()
                    Text(events.count > 3 ? String(localized: "See all") : (isMe ? String(localized: "Manage") : "")).font(.caption).bold().foregroundColor(NoctTheme.accent)
                    Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            if events.isEmpty {
                Text(isMe ? "No upcoming nights. Tap \"New event\", pick a venue and send it. Once approved, your followers see it." : "No upcoming nights yet. Follow to see them first.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
            ForEach(events.prefix(3)) { f in
                Button(action: { gigDetail = f }) { CreatorEventRow(manager: manager, item: f) }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal)
    }
    
    // MARK: Mekânlarım (en çok check-in) + Seri
    @ViewBuilder
    private var hauntsRow: some View {
        let favs = hideVenues ? [] : favoriteVenues
        VStack(spacing: 0) {
            if !favs.isEmpty || user.weekStreak > 0 {
                HStack(alignment: .top, spacing: 12) {
                    if !favs.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("HAUNTS · \(user.visitedVenueIds?.count ?? 0)").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText).lineLimit(1).minimumScaleFactor(0.7)
                            HStack(spacing: 6) {
                                ForEach(Array(favs.enumerated()), id: \.element.spot.id) { i, f in
                                    Button(action: { openVenue = f.spot }) { stamp(f.spot, f.visits, i) }.buttonStyle(.plain)
                                }
                            }
                        }
                        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
                        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                    if user.weekStreak > 0 || user.nightsThisMonth > 0 {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("STREAK").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText)
                            HStack(alignment: .firstTextBaseline, spacing: 3) {
                                Text("\(user.weekStreak)").font(.noct(30, .black, design: .rounded)).foregroundColor(NoctTheme.text)
                                Image(systemName: "flame.fill").foregroundStyle(LinearGradient(colors: [.yellow, TonightStyle.hot], startPoint: .top, endPoint: .bottom))
                            }
                            HStack(spacing: 3) {
                                ForEach(0..<6, id: \.self) { k in
                                    RoundedRectangle(cornerRadius: 2).fill(k < min(6, user.weekStreak) ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.08)))
                                        .frame(width: 9, height: 14)
                                }
                            }
                            Text("\(user.nightsThisMonth) nights this month").font(.noct(10, .regular)).foregroundColor(NoctTheme.secondaryText)
                        }
                        .padding(14).frame(width: favs.isEmpty ? nil : 120, alignment: .leading)
                        .frame(maxWidth: favs.isEmpty ? .infinity : nil, alignment: .leading)
                        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                }
            }
        }
        .padding(.horizontal)
    }
    
    /// Pasaport damgası gibi mekân
    private func stamp(_ s: NoctSpot, _ visits: Int, _ i: Int) -> some View {
        let tilt: [Double] = [-8, 6, -3]
        return VStack(spacing: 4) {
            ZStack {
                Circle().stroke(style: StrokeStyle(lineWidth: 1.5, dash: [3, 3])).foregroundColor(TonightStyle.lilac.opacity(0.6)).frame(width: 58, height: 58)
                ProfileCircle(imgBase64: s.img, size: 46, fallbackIcon: "building.2.fill")
            }
            .overlay(alignment: .bottom) {
                Text("×\(visits)").font(.noct(9, .heavy, design: .rounded)).foregroundColor(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1).background(TonightStyle.grad, in: Capsule()).offset(y: 6)
            }
            .rotationEffect(.degrees(tilt[i % tilt.count]))
            Text(s.name).font(.noct(10, .semibold)).foregroundColor(NoctTheme.text).lineLimit(1).frame(width: 64).padding(.top, 4)
        }
    }
    
    private var favoriteVenues: [(spot: NoctSpot, visits: Int)] {
        (user.venueVisits ?? [:]).sorted { $0.value > $1.value }
            .compactMap { kv in manager.activeHotspots.first { $0.id == kv.key }.map { (spot: $0, visits: kv.value) } }
            .prefix(3).map { $0 }
    }
    
    // MARK: Sekmeler (hap şeklinde)
    private var tabs: some View {
        HStack(spacing: 6) {
            tabButton(0, "Moments", "sparkles.rectangle.stack")
            tabButton(1, "Nights", "moon.stars.fill")
            tabButton(2, "Stamps", "seal.fill")
        }
        .padding(4)
        .background(NoctTheme.surface, in: Capsule())
        .padding(.horizontal)
    }
    
    private func tabButton(_ i: Int, _ title: LocalizedStringKey, _ icon: String) -> some View {
        Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { tab = i } }) {
            // Sadece simge
            Image(systemName: icon).accessibilityLabel(Text(title))
            .font(.noct(16, .bold))
                .foregroundColor(tab == i ? .white : NoctTheme.secondaryText)
                .frame(maxWidth: .infinity).frame(height: 36)
                .background {
                    if tab == i { Capsule().fill(TonightStyle.grad).matchedGeometryEffect(id: "tab", in: tabNS) }
                }
                .contentShape(Capsule())
        }.buttonStyle(.plain)
    }
    
    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case 0: photoGrid
        case 1: memoriesTab
        case 3: upcomingTab
        default: badgesTab
        }
    }
    
    // MARK: Sanatçı: yaklaşan geceler + mekânlara gönderilenler
    @ViewBuilder
    private var upcomingTab: some View {
        let events = artistEvents
        VStack(alignment: .leading, spacing: 10) {
            if let a = artist {
                CreatorSeriesStrip(manager: manager, creatorId: a.id)
                if a.isManager { ManagerRosterStrip(manager: manager, managerId: a.id) }
            }
            if events.isEmpty && artist?.isManager != true {
                VStack(spacing: 8) {
                    Image(systemName: "calendar.badge.plus").font(.system(size: 30)).foregroundStyle(TonightStyle.grad)
                    Text(isMe ? "No upcoming nights. Tap \"New event\", pick a venue and send it. Once approved, your followers see it." : "No upcoming nights yet. Follow to see them first.")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
                }.frame(maxWidth: .infinity).padding(.vertical, 24)
            }
            ForEach(events) { f in
                Button(action: { if isMe { myEvent = f } else { allDetail = f } }) { CreatorEventRow(manager: manager, item: f) }.buttonStyle(.plain)
            }
            if isMe, let a = artist {
                HStack {
                    Text("SENT TO VENUES").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText)
                    Spacer()
                    Button(action: { Task { gigs = await manager.fetchMyGigRequests() } }) { Image(systemName: "arrow.clockwise").font(.caption) }
                }.padding(.top, 10)
                if let list = gigs?.filter({ $0.creatorId == a.id || $0.ownerId == user.id }) {
                    if list.isEmpty { Text("No requests yet.").font(.caption).foregroundColor(NoctTheme.secondaryText) }
                    ForEach(list) { g in gigRow(g) }
                } else if gigs == nil && didLoadGigs {
                    Text("Couldn't load the list right now. Try again a bit later.").font(.caption).foregroundColor(.orange)
                } else {
                    ProgressView().frame(maxWidth: .infinity)
                }
            }
        }
        .padding(.horizontal)
        .task { if isMe && artist != nil { gigs = await manager.fetchMyGigRequests(); didLoadGigs = true } }
    }
    
    private func gigRow(_ g: GigRequest) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(g.title).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                Text("\(g.venueName) · \(g.startTime.formatted(.dateTime.day().month(.abbreviated).hour().minute()))")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                if g.status == "rejected", let r = g.rejectReason { Text("“\(r)”").font(.caption2).italic().foregroundColor(.red) }
            }
            Spacer()
            switch g.status {
            case "approved": Label("Approved", systemImage: "checkmark.circle.fill").font(.caption).bold().foregroundColor(.green)
            case "rejected": Label("Declined", systemImage: "xmark.circle.fill").font(.caption).bold().foregroundColor(.red)
            default:
                Menu {
                    Button { editGig = g } label: { Label("Edit", systemImage: "pencil") }
                    Button(role: .destructive) { manager.cancelGig(g); gigs?.removeAll { $0.id == g.id } } label: { Label("Withdraw", systemImage: "trash") }
                } label: { Label(g.changeOf != nil ? "Change pending" : "Pending", systemImage: "hourglass").font(.caption).bold().foregroundColor(.orange) }
            }
        }
        .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14))
    }
    
    // MARK: Anlar: mozaik (ilk kare büyük)
    private enum Tile: Identifiable {
        case moment(NoctMoment), photo(NoctPhoto), add
        var id: String {
            switch self { case .moment(let m): return "m" + m.id; case .photo(let p): return "p" + p.id; case .add: return "add" }
        }
    }
    
    private var tiles: [Tile] {
        // Canlı anlar burada değil, profil fotoğrafına dokununca açılıyor
        var t: [Tile] = photos.map { .photo($0) }
        if isMe && galleryItem != nil && photos.count < noctMaxProfilePhotos { t.append(.add) }
        return t
    }
    
    @ViewBuilder
    private var photoGrid: some View {
        let items = tiles
        let w = UIScreen.main.bounds.width - 32
        let cell = (w - 8) / 3
        let h = cell * 1.25
        if !photosLoaded {
            ProgressView().frame(maxWidth: .infinity).padding(.vertical, 30)
        } else if items.isEmpty {
            Text("No moments yet.").font(.caption).foregroundColor(NoctTheme.secondaryText).frame(maxWidth: .infinity).padding(.vertical, 30)
        } else {
            VStack(spacing: 4) {
                if items.count >= 3 {
                    HStack(spacing: 4) {
                        tile(items[0], width: cell * 2 + 4, height: h * 2 + 4, big: true)
                        VStack(spacing: 4) {
                            tile(items[1], width: cell, height: h)
                            tile(items[2], width: cell, height: h)
                        }
                    }
                    let rest = Array(items.dropFirst(3))
                    ForEach(0..<Int((Double(rest.count) / 3).rounded(.up)), id: \.self) { r in
                        HStack(spacing: 4) {
                            ForEach(rest[(r * 3)..<min(rest.count, r * 3 + 3)]) { tile($0, width: cell, height: h) }
                            Spacer(minLength: 0)
                        }
                    }
                } else {
                    HStack(spacing: 4) {
                        ForEach(items) { tile($0, width: (w - 4) / 2, height: h * 1.4) }
                        Spacer(minLength: 0)
                    }
                }
                if isMe && !photos.isEmpty {
                    Text("Long-press a photo to delete it.").font(.caption2).foregroundColor(NoctTheme.secondaryText).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }
            }
            .padding(.horizontal)
        }
    }
    
    @ViewBuilder
    private func tile(_ t: Tile, width: CGFloat, height: CGFloat, big: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: big ? 22 : 14, style: .continuous)
        switch t {
        case .moment(let m):
            Button(action: { storyStart = MomentStart(id: m.id) }) {
                ZStack(alignment: .topLeading) {
                    if let ui = NoctImageCache.shared.image(for: m.thumbBase64 ?? m.imgBase64 ?? "") {
                        Image(uiImage: ui).resizable().scaledToFill().frame(width: width, height: height)
                    } else { NoctTheme.surface }
                    Text("LIVE").font(.noct(9, .heavy)).foregroundColor(.white)
                        .padding(.horizontal, 6).padding(.vertical, 3).background(TonightStyle.hot, in: Capsule()).padding(8)
                }
                .frame(width: width, height: height).clipShape(shape)
                .overlay(shape.stroke(TonightStyle.grad, lineWidth: 2))
            }.buttonStyle(.plain)
        case .photo(let p):
            if let ui = NoctImageCache.shared.image(for: p.imageBase64) {
                Image(uiImage: ui).resizable().scaledToFill().frame(width: width, height: height).clipShape(shape)
                    .contentShape(shape)
                    .onTapGesture { openGallery(p) }
                    .contextMenu {
                        if isMe { Button(role: .destructive) { manager.deleteProfilePhoto(p) } label: { Label("Delete photo", systemImage: "trash") } }
                    }
            }
        case .add:
            if let item = galleryItem {
                PhotosPicker(selection: item, matching: .images) {
                    VStack(spacing: 6) { Image(systemName: "plus").font(.title2); Text("Add").font(.caption) }
                        .foregroundColor(NoctTheme.secondaryText)
                        .frame(width: width, height: height)
                        .background(NoctTheme.surface, in: shape)
                        .overlay(shape.stroke(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])).foregroundColor(Color.white.opacity(0.15)))
                }
            }
        }
    }
    
    // Gece anıları: benimkiler ya da birlikte geçirdiğimiz geceler
    @ViewBuilder
    private var memoriesTab: some View {
        let list = isMe ? manager.pastPlans : manager.pastPlans.filter { $0.attendees.contains(user.id) }
        VStack(alignment: .leading, spacing: 12) {
            if !isMe { Text("Nights you spent together").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal) }
            if isMe, !manager.nightCrew.isEmpty {
                HStack(spacing: 10) {
                    Text("CREW").font(.caption2).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
                    ForEach(Array(manager.nightCrew.prefix(3).enumerated()), id: \.element.id) { i, c in
                        HStack(spacing: 4) {
                            Text(["🥇", "🥈", "🥉"][i]).font(.caption)
                            ProfileCircle(imgBase64: c.user.profileImgBase64, size: 22, fallbackIcon: "person.fill")
                            Text(c.user.username).font(.caption2).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                        }
                    }
                }.padding(.horizontal)
            }
            if list.isEmpty {
                Text(isMe ? "Plans you join become memories here: where you went and who you were with." : "No shared nights yet. Make a plan together!")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).frame(maxWidth: .infinity).padding(.vertical, 30)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    ForEach(list) { p in
                        Button(action: { memory = p }) {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    ProfileCircle(imgBase64: manager.activeHotspots.first(where: { $0.id == p.venueId })?.img ?? "", size: 30, fallbackIcon: "building.2.fill")
                                    Spacer()
                                    Text(p.date.formatted(.dateTime.day().month(.abbreviated))).font(.caption2).bold().foregroundColor(NoctTheme.accent)
                                }
                                Text(p.venueName).font(.subheadline).fontWeight(.black).foregroundColor(NoctTheme.text).lineLimit(1)
                                if let et = p.eventTitle { Text(et).font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1) }
                                HStack(spacing: -7) {
                                    ForEach(Array(p.attendees.prefix(5)), id: \.self) { uid in
                                        ProfileCircle(imgBase64: manager.personInfo(uid, in: p).img, size: 22, fallbackIcon: "person.fill")
                                            .overlay(Circle().stroke(NoctTheme.surface, lineWidth: 1.5))
                                    }
                                }
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
        }
    }

    // MARK: Damgalar (rozetler)
    private var badgesTab: some View {
        let all = BadgeStatus.evaluate(for: user, photoCount: photos.count, isMe: isMe)
        let items = isMe ? all.sorted { $0.earned && !$1.earned } : all.filter(\.earned)
        let tilt: [Double] = [-6, 4, -2, 7, -4, 3]
        return VStack(alignment: .leading, spacing: 12) {
            if isMe {
                HStack {
                    Text("\(all.filter(\.earned).count)/\(all.count) collected").font(.caption).bold().foregroundColor(NoctTheme.text)
                    Spacer()
                    ProgressView(value: Double(all.filter(\.earned).count), total: Double(max(all.count, 1))).tint(NoctTheme.accent).frame(width: 120)
                }
            }
            if items.isEmpty {
                Text("No stamps yet.").font(.caption).foregroundColor(NoctTheme.secondaryText).frame(maxWidth: .infinity).padding(.vertical, 30)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 18) {
                ForEach(Array(items.enumerated()), id: \.element.id) { i, b in
                    VStack(spacing: 8) {
                        ZStack {
                            Circle().fill(b.earned ? TonightStyle.lilac.opacity(0.12) : Color.white.opacity(0.03))
                            Circle().stroke(style: StrokeStyle(lineWidth: 2, dash: [4, 3]))
                                .foregroundColor(b.earned ? TonightStyle.lilac : Color.white.opacity(0.15)).padding(4)
                            Image(systemName: b.earned ? b.badge.icon : "lock.fill").font(.system(size: 24, weight: .bold))
                                .foregroundStyle(b.earned ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText.opacity(0.4)))
                        }
                        .frame(width: 78, height: 78)
                        .rotationEffect(.degrees(b.earned ? tilt[i % tilt.count] : 0))
                        Text(noctLoc(b.badge.title)).font(.caption).bold().foregroundColor(b.earned ? NoctTheme.text : NoctTheme.secondaryText).lineLimit(1)
                        Text(noctLoc(b.badge.detail)).font(.noct(10, .regular)).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center).lineLimit(2)
                    }
                    .opacity(b.earned ? 1 : 0.6)
                }
            }
        }.padding(.horizontal)
    }
}

/// Bilet şekli: iki yanda yarım daire çentik (alttan notchY yukarıda)
struct TicketShape: Shape {
    var notchY: CGFloat
    var radius: CGFloat = 26
    var notch: CGFloat = 11
    func path(in r: CGRect) -> Path {
        var p = Path(roundedRect: r, cornerRadius: radius, style: .continuous)
        let y = r.maxY - notchY
        p.addEllipse(in: CGRect(x: r.minX - notch, y: y - notch, width: notch * 2, height: notch * 2))
        p.addEllipse(in: CGRect(x: r.maxX - notch, y: y - notch, width: notch * 2, height: notch * 2))
        return p
    }
}

/// Kesikli çizgi
struct NoctDashLine: Shape {
    var vertical = false
    func path(in r: CGRect) -> Path {
        var p = Path()
        if vertical { p.move(to: CGPoint(x: r.midX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY)) }
        else { p.move(to: CGPoint(x: r.minX, y: r.midY)); p.addLine(to: CGPoint(x: r.maxX, y: r.midY)) }
        return p
    }
}

/// Müzik DNA'sı: ilgi alanları + gittiği mekânların müziği
enum NoctMusicDNA {
    static var genres: [String] { noctEventGenres }
    static let colors: [Color] = [Color(red: 0.48, green: 0.36, blue: 1), Color(red: 1, green: 0.37, blue: 0.64),
                                  Color(red: 0.30, green: 0.85, blue: 0.95), Color(red: 1, green: 0.75, blue: 0.30)]

    /// Türe göre kart rengi
    static func color(for genre: String?) -> Color {
        switch genre {
        case "Techno", "Electronic": return Color(red: 0.42, green: 0.30, blue: 1.0)
        case "House", "Deep House": return Color(red: 0.20, green: 0.55, blue: 1.0)
        case "Afro House", "Latin": return Color(red: 1.0, green: 0.50, blue: 0.20)
        case "Hip-Hop", "R&B": return Color(red: 0.95, green: 0.25, blue: 0.45)
        case "Pop", "Turkish Pop", "90s & 2000s": return Color(red: 1.0, green: 0.40, blue: 0.70)
        case "Rock": return Color(red: 0.85, green: 0.20, blue: 0.20)
        case "Jazz", "Live Music": return Color(red: 0.85, green: 0.65, blue: 0.25)
        default: return Color(red: 0.55, green: 0.30, blue: 0.95)
        }
    }
    
    static func compute(user: User, spots: [NoctSpot]) -> [(genre: String, share: Double)] {
        var w: [String: Double] = [:]
        func add(_ raw: String, _ v: Double) {
            let l = raw.lowercased()
            if let g = genres.first(where: { $0.lowercased() == l }) { w[g, default: 0] += v }
        }
        for i in user.interests ?? [] { add(i, 2) }
        for (vid, n) in user.venueVisits ?? [:] {
            guard let s = spots.first(where: { $0.id == vid }) else { continue }
            add(s.currentMusic, Double(n))
            for t in s.tags { add(t, Double(n) * 0.5) }
        }
        let total = w.values.reduce(0, +)
        guard total > 0 else { return [] }
        // İlk 4'ü %100'e tamamla
        let top = w.sorted { $0.value > $1.value }.prefix(4)
        let t = top.reduce(0) { $0 + $1.value }
        return top.map { (genre: $0.key, share: $0.value / t) }
    }
}

// MARK: - Profil gizliliği
struct ProfilePrivacyView: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var findable = true
    var body: some View {
        Form {
            Section(footer: Text("When on, only your friends see your photos, nights, memories, badges and friends list. Others see your name, photo and friend count.")) {
                Toggle("Friends-only profile", isOn: Binding(get: { manager.currentUser?.profilePrivate == true },
                                                              set: { manager.updatePrivacy(profilePrivate: $0, hideVenues: nil) }))
                    .tint(NoctTheme.accent)
            }
.listRowBackground(NoctRowBG())
            Section(footer: Text("Hides your favorite spots and venue count from other people.")) {
                Toggle("Hide the venues I go to", isOn: Binding(get: { manager.currentUser?.hideVenues == true },
                                                                set: { manager.updatePrivacy(profilePrivate: nil, hideVenues: $0) }))
                    .tint(NoctTheme.accent)
            }
.listRowBackground(NoctRowBG())
            Section(footer: Text("People who have your verified email or the phone number in your profile in their contacts can find you. Your number is never shown.")) {
                Toggle("Let contacts find me", isOn: Binding(get: { findable }, set: { v in findable = v; Task { await manager.setContactFindable(v) } }))
                    .tint(NoctTheme.accent)
            }
.listRowBackground(NoctRowBG())
        }
.noctFormStyle()
        .scrollContentBackground(.hidden).background(NoctTheme.bg)
        .navigationTitle("Profile privacy").navigationBarTitleDisplayMode(.inline)
        .task { findable = await manager.contactFindable() }
    }
}

// MARK: - BAŞKASININ PROFİLİ (aynı vitrin)
struct UserProfileView: View {
    @ObservedObject var manager: NoctManager
    let user: User
    @Environment(\.dismiss) private var dismiss
    @State private var photos: [NoctPhoto] = []
    @State private var loaded = false
    @State private var showReport = false
    @State private var confirmBlock = false
    @State private var chatWith: User?
    @State private var invite: User?
    @State private var card: [String: Any]?

    private var u: User {
        var x = manager.friends.first(where: { $0.id == user.id }) ?? user
        if let c = card { NoctUserSplit.apply(c, to: &x, keys: NoctUserSplit.cardKeys) }
        return x
    }
    private var blockedMe: Bool { manager.blockedByIds.contains(user.id) }
    private var iBlocked: Bool { manager.iBlocked(user.id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                if blockedMe {
                    VStack(spacing: 14) {
                        Image(systemName: "person.crop.circle.badge.xmark").font(.system(size: 60)).foregroundColor(NoctTheme.secondaryText)
                        Text("This profile isn't available.").font(.headline).foregroundColor(NoctTheme.text)
                    }.padding(.top, 80).frame(maxWidth: .infinity)
                } else if iBlocked {
                    VStack(spacing: 14) {
                        ProfileCircle(imgBase64: u.profileImgBase64, size: 90, fallbackIcon: "person.fill")
                        Text(u.username).font(.title3).bold().foregroundColor(NoctTheme.text)
                        Text("You blocked this person. They can't see you on the radar, message you or send you requests.")
                            .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center).padding(.horizontal, 40)
                        FriendActionButton(manager: manager, userId: u.id)
                    }.padding(.top, 40).frame(maxWidth: .infinity)
                } else {
                    ProfileShowcase(manager: manager, user: u, isMe: manager.currentUser?.id == u.id, photos: photos, photosLoaded: loaded,
                                    onMessage: { chatWith = u }, onInvite: { invite = u })
                        .padding(.top, 8).padding(.bottom, 40)
                }
            }
            .background(NoctTheme.bg)
            .navigationTitle(u.username).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if !blockedMe && manager.currentUser?.id != user.id {
                        SafetyMenu(manager: manager, user: u, showReport: $showReport, confirmBlock: $confirmBlock)
                    }
                }
            }
            .navigationDestination(item: $chatWith) { f in ChatView(manager: manager, friend: f) }
            .task {
                card = await manager.fetchProfileCard(user.id)
                photos = await manager.fetchPhotos(for: user.id)
                loaded = true
                if manager.pastPlans.isEmpty { manager.loadPastPlans() }
            }
            .sheet(isPresented: $showReport) { NoctSheetWrap { ReportSheet(manager: manager, target: u) } }
            .sheet(item: $invite) { f in NoctSheetWrap { InviteToPlanSheet(manager: manager, friend: f) } }
            .confirmationDialog("Block \(u.username)?", isPresented: $confirmBlock, titleVisibility: .visible) {
                Button("Block", role: .destructive) { manager.blockUser(u.id) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("They won't be able to see you on the radar, message you or send you requests. They won't be notified. You can unblock them in Settings.")
            }
        }
    }
}

/// Linkle açılan profil (önce kullanıcıyı yükler)
struct LinkedProfileView: View {
    @ObservedObject var manager: NoctManager
    let userId: String
    @State private var user: User?
    @State private var failed = false
    var body: some View {
        Group {
            if let u = user {
                UserProfileView(manager: manager, user: u)
            } else if failed {
                VStack(spacing: 12) {
                    Image(systemName: "person.crop.circle.badge.questionmark").font(.system(size: 44)).foregroundColor(NoctTheme.secondaryText)
                    Text("This link has expired or isn't available.").font(.headline).foregroundColor(NoctTheme.text)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(NoctTheme.bg)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity).background(NoctTheme.bg)
            }
        }
        .task {
            if let u = manager.friends.first(where: { $0.id == userId }) { user = u; return }
            user = await manager.fetchUsers([userId])[userId]
            failed = user == nil
        }
    }
}

// MARK: - NOCT VENUE kartı (mekân sayfası ve işletme paneli; kişisel profil ile aynı dil)
struct VenuePassCard: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    var liveCount: Int = 0
    @State private var shine = false
    
    private var accent: Color { NoctMusicDNA.color(for: spot.currentMusic) }
    private var managed: Bool { !spot.ownerId.isEmpty }
    private var upcoming: Int { spot.events.activeEvents.filter { !$0.cancelled }.count }
    private var live: NoctEvent? { spot.events.liveEvent }
    var onLogoTap: (() -> Void)? = nil
    var onInsideTap: (() -> Void)? = nil
    @State private var aboutOpen = false
    @State private var hoursOpen = false
    
    private var statusOpen: Bool { spot.details.openStatus()?.isOpen == true }
    /// Tek satır: "Açık · 04:00'e kadar" ya da "Bu gece 22:00 – 04:00" ya da "Bu gece kapalı"
    private var statusText: String {
        if let st = spot.details.openStatus(), st.isOpen { return st.text }
        if let h = spot.details.hours.first(where: { $0.day == todayIndex }), h.closed { return String(localized: "Closed tonight") }
        return tonightHours.map { String(localized: "Tonight \($0)") } ?? (spot.details.openStatus()?.text ?? "")
    }
    private var todayIndex: Int {
        let wd = Calendar.current.component(.weekday, from: Date().addingTimeInterval(-6 * 3600))
        return wd == 1 ? 7 : wd - 1
    }
    private var weekHours: some View {
        HStack(spacing: 4) {
            ForEach(spot.details.hours.sorted { $0.day < $1.day }) { h in
                VStack(spacing: 3) {
                    Text(String(VenueHours.dayName(h.day).prefix(2))).font(.noct(10, .heavy))
                        .foregroundColor(h.day == todayIndex ? .white : .white.opacity(0.6))
                    if h.closed {
                        Text("—").font(.noct(10, .regular)).foregroundColor(.white.opacity(0.5))
                    } else {
                        Text(h.open).font(.noct(9, .semibold)).foregroundColor(.white)
                        Text(h.close).font(.noct(9, .regular)).foregroundColor(.white.opacity(0.6))
                    }
                }
                .frame(maxWidth: .infinity).padding(.vertical, 7)
                .background(h.day == todayIndex ? Color.white.opacity(0.18) : Color.black.opacity(0.22), in: RoundedRectangle(cornerRadius: 9))
            }
        }
    }
    
    private var venueFacts: [String] {
        let d = spot.details
        var t: [String] = []
        if d.minAge > 0 { t.append("\(d.minAge)+") }
        if !d.dressCode.isEmpty { t.append(d.dressCode) }
        return t
    }
    /// Bu gecenin saatleri (06:00'ya kadar önceki gün)
    private var tonightHours: String? {
        let wd = Calendar.current.component(.weekday, from: Date().addingTimeInterval(-6 * 3600))
        let day = wd == 1 ? 7 : wd - 1
        guard let h = spot.details.hours.first(where: { $0.day == day }) else { return nil }
        return h.closed ? nil : "\(h.open)–\(h.close)"
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("NOCT VENUE").font(.noct(11, .heavy)).kerning(3).foregroundColor(.white.opacity(0.7))
                    Spacer()
                    if !spot.isFeaturedVenue, let h = NoctHeat.label(spot.heat) {
                        Text(h).font(.noct(10, .heavy)).foregroundColor(.white)
                            .padding(.horizontal, 8).padding(.vertical, 4).background(NoctHeat.warm, in: Capsule())
                    }

                }
                HStack(alignment: .center, spacing: 14) {
                    logo
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(spot.name).font(.noct(24, .black)).foregroundColor(.white).lineLimit(2).minimumScaleFactor(0.7)
                        }
                        Text(spot.displayType).font(.caption).foregroundColor(.white.opacity(0.8)).lineLimit(1)
                        HStack(spacing: 6) {
                            if liveCount > 0 || onInsideTap != nil {
                                let chip = HStack(spacing: 4) {
                                    Circle().fill(liveCount > 0 ? Color.red : Color.white.opacity(0.4)).frame(width: 6, height: 6)
                                    Text("\(noctCount(liveCount)) inside").font(.noct(11, .bold))
                                    if onInsideTap != nil { Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold)) }
                                }
                                .padding(.horizontal, 8).padding(.vertical, 3).background(Color.black.opacity(0.3), in: Capsule()).foregroundColor(.white)
                                if let tap = onInsideTap { Button(action: tap) { chip }.buttonStyle(.plain) } else { chip }
                            }
                        }
                        if !spot.areaDistrict.isEmpty || !spot.areaProvince.isEmpty {
                            Label([spot.areaDistrict, spot.areaProvince].filter { !$0.isEmpty }.joined(separator: " · "), systemImage: "mappin.and.ellipse")
                                .font(.caption2).foregroundColor(.white.opacity(0.7)).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                if let share = spot.vibeLoveShare {
                    Text("🔥 \(Int((share * 100).rounded()))% of visitors loved it").font(.caption).bold().foregroundColor(.white.opacity(0.9))
                }
                // Saat (tek etiket: açık/kapalı + saatler; dokununca haftalık) + kısa bilgiler
                let facts = venueFacts
                if !facts.isEmpty || !spot.details.hours.isEmpty {
                    NoctFlowLayout {
                        if !spot.details.hours.isEmpty {
                            Button(action: { withAnimation(.spring(response: 0.3)) { hoursOpen.toggle() } }) {
                                HStack(spacing: 5) {
                                    Circle().fill(statusOpen ? Color.green : Color.white.opacity(0.5)).frame(width: 7, height: 7)
                                    Text(statusText).font(.noct(11, .bold))
                                    Image(systemName: hoursOpen ? "chevron.up" : "chevron.down").font(.system(size: 8, weight: .bold))
                                }
                                .padding(.horizontal, 9).padding(.vertical, 5)
                                .background((statusOpen ? Color.green : Color.black).opacity(statusOpen ? 0.22 : 0.28), in: Capsule())
                                .foregroundColor(statusOpen ? .green : .white)
                            }.buttonStyle(.plain)
                        }
                        ForEach(facts, id: \.self) { f in
                            Text(f).font(.noct(11, .bold)).lineLimit(1)
                                .padding(.horizontal, 9).padding(.vertical, 5).background(Color.black.opacity(0.28), in: Capsule()).foregroundColor(.white)
                        }
                    }
                    if hoursOpen { weekHours }
                }
                if !spot.details.features.isEmpty {
                    Text(spot.details.features.map { noctLoc($0) }.joined(separator: " · ")).font(.caption).foregroundColor(.white.opacity(0.75)).lineLimit(2)
                }
                if !spot.details.about.isEmpty {
                    Text(spot.details.about).font(.subheadline).foregroundColor(.white.opacity(0.9))
                        .lineLimit(aboutOpen ? nil : 2).fixedSize(horizontal: false, vertical: true)
                        .onTapGesture { withAnimation { aboutOpen.toggle() } }
                }
            }
            .padding(18)
            
            NoctDashLine().stroke(style: StrokeStyle(lineWidth: 1.2, dash: [5, 5])).foregroundColor(.white.opacity(0.28))
                .frame(height: 1).padding(.horizontal, 22)
            
            HStack(spacing: 0) {
                stub("\(max(0, spot.followerCount))", String(localized: "Followers"))
                NoctDashLine(vertical: true).stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 4])).foregroundColor(.white.opacity(0.22)).frame(width: 1, height: 38)
                stub("\(max(0, spot.checkInTotal))", String(localized: "Check-ins"))
                NoctDashLine(vertical: true).stroke(style: StrokeStyle(lineWidth: 1, dash: [3, 4])).foregroundColor(.white.opacity(0.22)).frame(width: 1, height: 38)
                stub("\(upcoming)", String(localized: "Upcoming"))
            }
            .padding(.vertical, 14)
        }
        .background(background)
        .clipShape(TicketShape(notchY: 74), style: FillStyle(eoFill: true))
        .overlay(TicketShape(notchY: 74).stroke(!spot.isFeaturedVenue && spot.heat > 0 ? AnyShapeStyle(NoctHeat.warm) : AnyShapeStyle(Color.white.opacity(0.10)),
                                                 lineWidth: !spot.isFeaturedVenue && spot.heat > 0 ? 2 : 1))
        .noctFeatured(TicketShape(notchY: 74), active: spot.isFeaturedVenue, lineWidth: 2.5, sparkles: 34)
        .shadow(color: spot.isFeaturedVenue ? Color(red: 0.7, green: 0.4, blue: 1).opacity(0.35)
                : (spot.heat > 0 ? NoctHeat.warmColor.opacity(spot.heat >= 2 ? 0.6 : 0.4) : accent.opacity(0.35)), radius: spot.heat >= 2 ? 30 : 24, y: 10)
    }
    
    /// Mekân logosu: kişiden ayrışsın diye yuvarlatılmış kare
    private var logo: some View {
        // Tıklanamıyorsa düz görsel (devre dışı buton görseli soluklaştırıyordu)
        Group {
            if let tap = onLogoTap { Button(action: tap) { logoImage }.buttonStyle(.plain) } else { logoImage }
        }
    }
    private var logoImage: some View {
        let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
        return Group {
            if let ui = NoctImageCache.shared.image(for: spot.img) {
                Image(uiImage: ui).resizable().scaledToFill()
            } else {
                ZStack { Color.white.opacity(0.1); Image(systemName: "building.2.fill").font(.title).foregroundColor(.white.opacity(0.7)) }
            }
        }
        .frame(width: 82, height: 82).clipShape(shape)
        .overlay(shape.stroke(live != nil || liveCount > 0 ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.3)), lineWidth: live != nil || liveCount > 0 ? 3 : 1.5))
        .shadow(color: live != nil ? TonightStyle.hot.opacity(0.6) : .clear, radius: 10)
    }
    
    private func stub(_ v: String, _ l: String) -> some View {
        VStack(spacing: 2) {
            Text(Int(v).map(noctCount) ?? v).font(.noct(20, .black, design: .rounded)).foregroundColor(.white)
            Text(l.uppercased()).font(.noct(9, .bold)).kerning(1.2).foregroundColor(.white.opacity(0.6))
        }.frame(maxWidth: .infinity)
    }
    
    private var background: some View {
        ZStack {
            LinearGradient(colors: [accent.opacity(0.95), Color(red: 0.12, green: 0.07, blue: 0.22), Color(red: 0.06, green: 0.05, blue: 0.10)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            Circle().fill(TonightStyle.hot.opacity(0.3)).frame(width: 240).blur(radius: 70).offset(x: 150, y: -110)
            Canvas { ctx, size in
                var p = Path()
                // mekânlarda kare desen (kişilerde çapraz çizgi)
                stride(from: 0, to: size.width, by: 16).forEach { x in p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: size.height)) }
                stride(from: 0, to: size.height, by: 16).forEach { y in p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y)) }
                ctx.stroke(p, with: .color(.white.opacity(0.03)), lineWidth: 1)
            }
            // Öne çıkan mekân: kartın her yerinde minik yıldızlar; bu haftanın canlısı: sıcak kıvılcımlar
        }
    }
}


/// Büyük sayıları kısalt: 1.250 → 1,3 B · 2.400.000 → 2,4 Mn (dile göre)
func noctCount(_ n: Int) -> String {
    n < 1000 ? "\(n)" : n.formatted(.number.notation(.compactName).precision(.fractionLength(0...1)))
}

/// Profil fotoğrafı mı, anlar mı? (iki baloncuk)
struct AvatarChoiceSheet: View {
    let photoB64: String
    let square: Bool
    let momentB64: String
    let momentCount: Int
    let onPhoto: () -> Void
    let onMoments: () -> Void
    @Environment(\.dismiss) private var dismiss
    
    var body: some View {
        HStack(spacing: 40) {
            bubble(label: String(localized: "Profile photo")) {
                Group {
                    if let ui = NoctImageCache.shared.image(for: photoB64) { Image(uiImage: ui).resizable().scaledToFill() }
                    else { ZStack { NoctTheme.surface; Image(systemName: square ? "building.2.fill" : "person.fill").foregroundColor(NoctTheme.secondaryText) } }
                }
                .frame(width: 96, height: 96)
                .clipShape(square ? AnyShape(RoundedRectangle(cornerRadius: 24, style: .continuous)) : AnyShape(Circle()))
                .overlay((square ? AnyShape(RoundedRectangle(cornerRadius: 24, style: .continuous)) : AnyShape(Circle())).stroke(Color.white.opacity(0.3), lineWidth: 2))
            } action: { go(onPhoto) }
            bubble(label: String(localized: "Moments · \(momentCount)")) {
                ZStack(alignment: .bottom) {
                    Group {
                        if let ui = NoctImageCache.shared.image(for: momentB64) { Image(uiImage: ui).resizable().scaledToFill() }
                        else { NoctTheme.surface }
                    }
                    .frame(width: 96, height: 96).clipShape(Circle())
                    .padding(4).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 3.5))
                    Text("LIVE").font(.noct(10, .heavy)).foregroundColor(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2).background(TonightStyle.hot, in: Capsule()).offset(y: 8)
                }
            } action: { go(onMoments) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(NoctTheme.bg)
        .presentationDetents([.height(230)])
        .presentationDragIndicator(.visible)
    }
    
    private func go(_ a: @escaping () -> Void) {
        dismiss()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { a() }
    }
    
    private func bubble<C: View>(label: String, @ViewBuilder content: () -> C, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 12) {
                content()
                Text(label).font(.caption).bold().foregroundColor(NoctTheme.text)
            }
        }.buttonStyle(.plain)
    }
}


/// Bilet barkodu: kullanıcının kimliğinden üretilir (süs; okutulmaz)
struct NoctBarcode: View {
    let seed: String
    var body: some View {
        Canvas { ctx, size in
            var bytes = Array(seed.utf8)
            if bytes.isEmpty { bytes = [7] }
            var x: CGFloat = 0, i = 0
            while x < size.width {
                let b = bytes[i % bytes.count] &+ UInt8(truncatingIfNeeded: i * 31)
                let w = CGFloat(1 + Int(b) % 3)
                if i % 2 == 0 { ctx.fill(Path(CGRect(x: x, y: 0, width: w, height: size.height)), with: .color(.white)) }
                x += w + CGFloat(1 + Int(b >> 3) % 2)
                i += 1
            }
        }
    }
}
