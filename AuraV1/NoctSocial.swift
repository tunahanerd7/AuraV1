import SwiftUI
import PhotosUI

// MARK: - 3. NOCTNOCT = MESAJLAR + PLANLAR (tek gelen kutusu)
// Üstte "bu gece" şeridi (ben + arkadaşlar), tek bağlam kartı, yaklaşan planlar,
// altta kişi sohbetleri ve plan sohbetleri tek listede (son mesaja göre).
struct NoctNoctView: View {
    @ObservedObject var manager: NoctManager
    @State private var showRadar = false
    @State private var showCompose = false
    @State private var showCreatePlan = false
    @State private var planWith: [String] = []
    @State private var selectedPlan: NoctPlan?
    @State private var chatWith: User?
    @State private var showSafety = false
    @State private var showAddFriend = false
    @State private var showUpdates = false
    @State private var updateEvent: FollowedEvent?
    @State private var showContactsInbox = false
    @State private var showMyStatus = false
    @State private var friendAction: User?
    @State private var showNewSheet = false
    @State private var profileUser: User?
    @State private var openRes: NoctResRef?

    private var me: String { manager.currentUser?.id ?? "" }

    private func venueName(_ u: User) -> String? {
        guard u.showOnline != false, let v = u.activeVenueId else { return nil }
        return manager.activeHotspots.first { $0.id == v }?.name
    }
    /// Şeritteki arkadaşlar: mekânda > dışarı çıkıyor/plana açık > çevrimiçi
    private var stripFriends: [User] {
        func rank(_ u: User) -> Int {
            if venueName(u) != nil { return 0 }
            if manager.tonightPlan(for: u.id) != nil { return 1 }
            if u.activeTonightOption == .plans { return 2 }
            if u.activeTonightOption == .out { return 3 }
            if u.showOnline != false && u.isOnline { return 4 }
            return 9
        }
        return manager.friends.filter { rank($0) < 9 }.sorted { rank($0) < rank($1) }
    }
    /// Bu gece müsait arkadaşlar: plana açık ya da dışarı çıkacak ama henüz planı yok
    private var freeFriends: [User] {
        manager.friends.filter { ($0.activeTonightOption == .out || $0.activeTonightOption == .plans) && manager.tonightPlan(for: $0.id) == nil && venueName($0) == nil }
            .sorted { ($0.activeTonightOption == .plans ? 0 : 1) < ($1.activeTonightOption == .plans ? 0 : 1) }
    }
    private var myPlanTonight: NoctPlan? { manager.tonightPlan(for: me) }
    /// Yaklaşan planlar: katıldığım / davet edildiğim önce, sonra arkadaşların açık planları
    private var upcoming: [NoctPlan] {
        manager.visiblePlans.sorted { a, b in
            let ia = a.attendees.contains(me) || (a.invited ?? []).contains(me)
            let ib = b.attendees.contains(me) || (b.invited ?? []).contains(me)
            if ia != ib { return ia }
            return a.date < b.date
        }
    }
    private enum Conv: Identifiable {
        case dm(User, ChatSummary)
        case plan(NoctPlan)
        case res(NoctReservation)
        var id: String { switch self { case .dm(let u, _): return "dm_\(u.id)"; case .plan(let p): return "plan_\(p.id)"; case .res(let r): return "res_\(r.id)" } }
        var at: Date { switch self { case .dm(_, let s): return s.lastMessageAt ?? .distantPast; case .plan(let p): return p.lastMessageAt ?? .distantPast; case .res(let r): return r.activityAt } }
    }
    private var conversations: [Conv] {
        (manager.inbox.map { Conv.dm($0.friend, $0.summary) } + manager.planChats.map { Conv.plan($0) } + manager.reservationChats.map { Conv.res($0) })
            .sorted { $0.at > $1.at }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                NoctTheme.bg.ignoresSafeArea()
                if manager.isGuest {
                    VStack(spacing: 20) {
                        Image(systemName: "lock.fill").font(.largeTitle).foregroundColor(NoctTheme.secondaryText)
                        Text("Sign in to connect.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                } else {
                    List {
                        header.plainRow(top: 12, bottom: 6)
                        tonightStrip.plainRow(top: 4, bottom: 10)
                        PlanStartedCard(manager: manager).plainRow(top: 0, bottom: 4)
                        contextCard.plainRow(top: 0, bottom: 4)
                        plansBlock.plainRow(top: 8)

                        // SOHBETLER
                        HStack {
                            Text("CHATS").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                            if manager.unreadChatCount > 0 {
                                Text("\(manager.unreadChatCount) new").font(.caption2).bold().foregroundColor(.white)
                                    .padding(.horizontal, 8).padding(.vertical, 3).background(TonightStyle.grad, in: Capsule())
                            }
                            Spacer()
                        }.padding(.horizontal).plainRow(top: 14, bottom: 4)

                        let convs = conversations
                        if convs.isEmpty {
                            emptyInbox.plainRow()
                        } else {
                            ForEach(convs) { c in
                                switch c {
                                case .dm(let f, let s):
                                    Button(action: { chatWith = f }) { inboxRow(f, s) }
                                        .buttonStyle(.plain)
                                        .plainRow(top: 0, bottom: 0)
                                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                            Button(role: .destructive) {
                                                withAnimation { manager.clearChat(friendId: f.id) }
                                            } label: { Label("Delete", systemImage: "trash") }
                                        }
                                case .plan(let p):
                                    Button(action: { selectedPlan = p }) { planChatRow(p) }
                                        .buttonStyle(.plain)
                                        .plainRow(top: 0, bottom: 0)
                                case .res(let r):
                                    Button(action: { openRes = NoctResRef(venueId: r.venueId, resId: r.id) }) { ReservationChatRow(manager: manager, r: r, asVenue: false) }
                                        .buttonStyle(.plain)
                                        .plainRow(top: 0, bottom: 0)
                                }
                            }
                        }
                        Color.clear.frame(height: 90).plainRow()
                    }
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .environment(\.defaultMinListRowHeight, 0)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(item: $chatWith) { f in ChatView(manager: manager, friend: f) }
            .navigationDestination(item: $openRes) { x in ReservationChatView(manager: manager, venueId: x.venueId, resId: x.resId, asVenue: false) }
            .onAppear { manager.refreshFriends(); manager.loadPastPlans(); manager.loadMySafety(); manager.refreshWatching(); manager.loadUpdates() }
            .refreshable { manager.refreshFriends(); manager.refreshWatching(force: true); manager.loadPastPlans(force: true) }
            .sheet(isPresented: $showUpdates) { NoctSheetWrap { UpdatesSheet(manager: manager) } }
            .sheet(item: $updateEvent) { f in NoctSheetWrap {
                EventDetailModal(event: f.event, venueId: f.spot.id, featured: f.spot.isFeatured(f.event), onTicketTap: { manager.recordTicketClick(f.spot.id) }, manager: manager, spot: f.spot)
            } }
            .sheet(isPresented: $showSafety) { NoctSheetWrap { SafetySheet(manager: manager) } }
            .sheet(isPresented: $showAddFriend) { NoctSheetWrap { FindFriendsView(manager: manager) } }
            .sheet(isPresented: $showContactsInbox) { NoctSheetWrap { ContactFriendsView(manager: manager) } }
            .sheet(item: $profileUser) { u in NoctSheetWrap { UserProfileView(manager: manager, user: u) } }
            .sheet(isPresented: $showCompose) { NoctSheetWrap {
                NewMessageSheet(manager: manager) { f in
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { chatWith = f }
                }
            } }
            .sheet(isPresented: $showRadar) { NoctSheetWrap {
                RadarView(manager: manager)
                    .presentationDetents([.large])
                    .presentationDragIndicator(.visible)
            } }
            .sheet(isPresented: $showCreatePlan, onDismiss: { planWith = [] }) { NoctSheetWrap { CreatePlanView(manager: manager, preInvited: planWith) } }
            .sheet(item: $selectedPlan) { plan in NoctSheetWrap { PlanDetailView(manager: manager, plan: plan) } }
            // Benim durumum
            .noctSheet(isPresented: $showMyStatus) { close in myStatusSheet(close) }
            // Arkadaşa dokununca
            .noctSheet(item: $friendAction) { f, close in friendSheet(f, close) }
            // + : yeni mesaj / plan kur
            .noctSheet(isPresented: $showNewSheet) { close in newSheet(close) }
        }
    }

    // MARK: Kendi alt pencerelerimiz (sistem menüsü yerine)
    private func friendSheet(_ f: User, _ close: @escaping () -> Void) -> some View {
        let venue = venueName(f)
        let plan = manager.tonightPlan(for: f.id)
        let status: String = venue.map { "📍 " + $0 } ?? plan.map { "🗓 " + $0.venueName }
            ?? (f.isOnline ? String(localized: "Online") : (f.lastSeenText ?? ""))
        return NoctActionSheet(close: close, actions: [
            NoctSheetAction(icon: "bubble.left.fill", title: "Message") { chatWith = f },
            NoctSheetAction(icon: "calendar.badge.plus", title: "Invite to a plan") { planWith = [f.id]; showCreatePlan = true },
            NoctSheetAction(icon: "person.crop.circle", title: "View profile") { profileUser = f }
        ]) {
            HStack(spacing: 12) {
                ProfileCircle(imgBase64: f.profileImgBase64, size: 52, fallbackIcon: "person.fill")
                    .padding(2).overlay(Circle().stroke(f.isOnline || venue != nil ? Color.green : Color.white.opacity(0.15), lineWidth: 2))
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: f.shownName).font(.noct(19, .heavy)).foregroundColor(NoctTheme.text)
                    if !status.isEmpty { Text(status).font(.caption).foregroundColor(venue != nil || f.isOnline ? .green : TonightStyle.lilac).lineLimit(1) }
                }
                Spacer()
            }
        }
    }

    private func newSheet(_ close: @escaping () -> Void) -> some View {
        NoctActionSheet(close: close, actions: [
            NoctSheetAction(icon: "person.badge.plus", title: "Add friend", subtitle: "Name, username, contacts or Noct Pass") { showAddFriend = true },
            NoctSheetAction(icon: "bubble.left.and.bubble.right.fill", title: "New message", subtitle: "Write to a friend") { showCompose = true },
            NoctSheetAction(icon: "calendar.badge.plus", title: "Make a plan", subtitle: "Pick a place and a time, invite friends") { planWith = []; showCreatePlan = true }
        ]) {
            EmptyView()
        }
    }

    private func myStatusSheet(_ close: @escaping () -> Void) -> some View {
        var acts: [NoctSheetAction] = []
        if let p = myPlanTonight {
            acts.append(NoctSheetAction(icon: "calendar", title: "Open my plan", subtitle: LocalizedStringKey(p.venueName)) { selectedPlan = p })
        } else {
            let cur = manager.currentUser?.activeTonightOption
            acts.append(NoctSheetAction(icon: "sparkles", title: "Open to plans", subtitle: "Friends get one heads-up tonight", selected: cur == .plans) { manager.setTonightStatus(.plans) })
            acts.append(NoctSheetAction(icon: "flame.fill", title: "Going out", selected: cur == .out) { manager.setTonightStatus(.out) })
            acts.append(NoctSheetAction(icon: "sofa.fill", title: "Staying in", selected: cur == .chill) { manager.setTonightStatus(.chill) })
            if cur != nil { acts.append(NoctSheetAction(icon: "xmark.circle", title: "Clear", destructive: true) { manager.setTonightStatus(nil) }) }
        }
        return NoctActionSheet(close: close, actions: acts) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tonight I'm…").font(.noct(22, .heavy)).foregroundColor(NoctTheme.text)
                if let p = myPlanTonight {
                    Text("You're in a plan: \(p.venueName) · \(p.whenText). Friends see you're out.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                } else {
                    Text("“Open to plans” lets your friends know once tonight. Everyone sees it until 6 AM.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Başlık
    private var header: some View {
        HStack(spacing: 10) {
            Text("NOCTNOCT").font(.noct(34, .heavy)).foregroundColor(NoctTheme.text)
            Spacer()
            // Güvenli gece: açıkken yeşil yanar
            Button(action: { showSafety = true }) {
                Image(systemName: manager.mySafety != nil ? "shield.lefthalf.filled" : "shield")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundColor(manager.mySafety != nil ? .white : .green)
                    .frame(width: 40, height: 40)
                    .background(manager.mySafety != nil ? AnyShapeStyle(Color.green) : AnyShapeStyle(NoctTheme.surface), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(manager.mySafety != nil ? LocalizedStringKey("Safe night is on") : LocalizedStringKey("Start a safe night")))
            circleButton("dot.radiowaves.left.and.right") { showRadar = true }
            Button(action: { noctPresent { showNewSheet = true } }) {
                Image(systemName: "plus").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                    .frame(width: 40, height: 40).background(TonightStyle.grad, in: Circle())
            }.buttonStyle(.plain)
        }.padding(.horizontal)
    }

    private func circleButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundColor(NoctTheme.text)
                .frame(width: 40, height: 40).background(NoctTheme.surface, in: Circle())
        }.buttonStyle(.plain)
    }

    // MARK: Bu gece şeridi (ben + arkadaşlar)
    private var tonightStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 14) {
                myBubble
                ForEach(stripFriends) { f in friendBubble(f) }
                if stripFriends.isEmpty {
                    Button(action: { showContactsInbox = true }) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(manager.friends.isEmpty ? "Add your friends" : "Quiet so far").font(.noct(13, .bold)).foregroundColor(NoctTheme.text)
                            Text(manager.friends.isEmpty ? "See who's out and plan together." : "Friends going out tonight show up here.")
                                .font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(2)
                        }
                        .frame(width: 170, height: 64, alignment: .leading).padding(.horizontal, 12)
                        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }.buttonStyle(.plain).disabled(!manager.friends.isEmpty)
                }
            }
            .padding(.horizontal).padding(.vertical, 4)
        }
    }

    private func statusText(_ o: TonightOption?) -> String {
        switch o {
        case .out: return String(localized: "🔥 Out")
        case .plans: return String(localized: "✨ Free")
        case .chill: return String(localized: "🛋️ In")
        case nil: return String(localized: "Tonight?")
        }
    }

    /// Gerçekten check-in yaptığım mekân (plan değil)
    private var myHereName: String? {
        manager.currentVenueId.flatMap { v in manager.activeHotspots.first { $0.id == v }?.name }
    }

    private var myBubble: some View {
        let st = manager.currentUser?.activeTonightOption
        let plan = myPlanTonight
        let safe = manager.mySafety != nil
        let hot = plan != nil || st == .out || st == .plans
        return Button(action: { noctPresent { showMyStatus = true } }) {
            VStack(spacing: 5) {
                ProfileCircle(imgBase64: manager.currentUser?.profileImgBase64 ?? "", size: 58, fallbackIcon: "person.fill")
                    .padding(3)
                    .overlay(Circle().stroke(hot ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.18)),
                                             style: StrokeStyle(lineWidth: 2.5, dash: (plan == nil && st == nil) ? [4, 4] : [])))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: safe ? "shield.fill" : "plus")
                            .font(.noct(10, .heavy)).foregroundColor(.white)
                            .frame(width: 20, height: 20)
                            .background(safe ? AnyShapeStyle(Color.green) : AnyShapeStyle(TonightStyle.grad), in: Circle())
                            .overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                    }
                Text("You").font(.caption2).bold().foregroundColor(NoctTheme.text)
                Text(myHereName.map { "📍 " + $0 } ?? plan.map { "🗓 " + $0.venueName } ?? statusText(st)).font(.noct(10, .semibold))
                    .foregroundColor(hot ? TonightStyle.lilac : NoctTheme.secondaryText).lineLimit(1)
            }.frame(width: 70)
        }.buttonStyle(.plain)
    }

    private func friendBubble(_ f: User) -> some View {
        let venue = venueName(f)
        let plan = manager.tonightPlan(for: f.id)
        let st = f.activeTonightOption
        let sub = venue.map { "📍 " + $0 } ?? plan.map { "🗓 \($0.venueName)" } ?? (st == .out || st == .plans ? statusText(st) : String(localized: "Online"))
        let hot = venue != nil || plan != nil || st == .out || st == .plans
        return Button(action: { noctPresent { friendAction = f } }) {
            VStack(spacing: 5) {
                ProfileCircle(imgBase64: f.profileImgBase64, size: 58, fallbackIcon: "person.fill")
                    .padding(3)
                    .overlay(Circle().stroke(hot ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.green.opacity(0.7)), lineWidth: 2.5))
                    .overlay(alignment: .bottomTrailing) {
                        if !hot {
                            Circle().fill(Color.green).frame(width: 13, height: 13).overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2.5))
                        }
                    }
                Text(verbatim: f.shownName).font(.caption2).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                Text(sub).font(.noct(10, .regular)).foregroundColor(hot ? TonightStyle.lilac : .green).lineLimit(1)
            }.frame(width: 70)
        }.buttonStyle(.plain)
    }

    // MARK: Tek bağlam kartı (sadece gerektiğinde)
    @ViewBuilder private var contextCard: some View {
        VStack(spacing: 8) {
            SafetyBanner(manager: manager) { showSafety = true }
            SafetyWatchCard(manager: manager) { chatWith = $0 }
            if manager.mySafety == nil {
                let free = freeFriends
                let mine = manager.currentUser?.activeTonightOption
                if myPlanTonight == nil && (mine == .plans || mine == .out) {
                    myOpenCard(mine == .plans, free: free)
                } else if !free.isEmpty {
                    freeCard(free)
                } else if let last = manager.lastNightPlan {
                    LastNightCard(manager: manager, plan: last).onTapGesture { selectedPlan = last }
                }
            }
        }
        .padding(.horizontal)
    }

    /// Ben "plana açığım" / "dışarı çıkıyorum" dedim ama planım yok: tek dokunuşla plan kur
    private func myOpenCard(_ open: Bool, free: [User]) -> some View {
        HStack(spacing: 12) {
            Image(systemName: open ? "sparkles" : "flame.fill").font(.system(size: 17, weight: .bold)).foregroundColor(.white)
                .frame(width: 42, height: 42).background(TonightStyle.grad, in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(open ? "You're open to plans" : "You're going out").font(.noct(14, .bold)).foregroundColor(NoctTheme.text)
                Text(free.isEmpty
                     ? (open ? String(localized: "We let your friends know. Start one yourself?") : String(localized: "Where to? Make a plan so friends can join."))
                     : String(localized: "\(free.count) friends are free too"))
                    .font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(2)
            }
            Spacer(minLength: 4)
            Button(action: { planWith = free.map(\.id); showCreatePlan = true }) {
                Text("Make a plan").font(.caption).bold().foregroundColor(.white)
                    .padding(.horizontal, 14).frame(height: 34).background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain)
        }
        .padding(12)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(TonightStyle.lilac.opacity(0.35), lineWidth: 1))
    }

    private func freeCard(_ list: [User]) -> some View {
        HStack(spacing: 10) {
            HStack(spacing: -10) {
                ForEach(list.prefix(3)) { u in
                    ProfileCircle(imgBase64: u.profileImgBase64, size: 34, fallbackIcon: "person.fill")
                        .overlay(Circle().stroke(NoctTheme.surface, lineWidth: 2))
                }
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(list.count == 1 ? String(localized: "\(list[0].username) is free tonight") : String(localized: "\(list.count) friends are free tonight"))
                    .font(.noct(14, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                Text("Get everyone together in one tap").font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
            Spacer(minLength: 4)
            Button(action: { planWith = list.map(\.id); showCreatePlan = true }) {
                Text("Make a plan").font(.caption).bold().foregroundColor(.white)
                    .padding(.horizontal, 14).frame(height: 34).background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain)
        }
        .padding(12)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(TonightStyle.lilac.opacity(0.35), lineWidth: 1))
    }

    // MARK: Yaklaşan planlar (zengin kartlar)
    @ViewBuilder private var plansBlock: some View {
        let list = upcoming
        let resList = manager.myReservations.filter { $0.isActive && $0.isUpcoming }.sorted { $0.date < $1.date }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("UPCOMING PLANS").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                Spacer()
            }.padding(.horizontal)
            if list.isEmpty && resList.isEmpty {
                Button(action: { planWith = []; showCreatePlan = true }) {
                    HStack(spacing: 12) {
                        Image(systemName: "calendar.badge.plus").font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
                            .frame(width: 44, height: 44).background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("No plans yet").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                            Text("Pick a place and a time, invite friends").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                    .padding(12)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }.buttonStyle(.plain).padding(.horizontal)
            } else {
                VStack(spacing: 8) {
                    ForEach(resList.prefix(3)) { r in
                        Button(action: { openRes = NoctResRef(venueId: r.venueId, resId: r.id) }) { resCard(r) }.buttonStyle(.plain)
                    }
                    ForEach(list.prefix(max(1, 4 - min(3, resList.count)))) { p in
                        Button(action: { selectedPlan = p }) { planCard(p) }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
        }
    }

    private func planLogo(_ p: NoctPlan, size: CGFloat) -> some View {
        let img = manager.activeHotspots.first { $0.id == p.venueId }?.img ?? ""
        return ProfileCircle(imgBase64: img, size: size, fallbackIcon: "building.2.fill")
    }

    private func planCard(_ p: NoctPlan) -> some View {
        let joined = p.attendees.contains(me)
        let invited = !joined && (p.invited ?? []).contains(me)
        let tonight = p.date < manager.endOfTonight
        return HStack(spacing: 12) {
            planLogo(p, size: 48)
                .overlay(Circle().stroke(tonight ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.clear), lineWidth: 2).padding(-3))
            VStack(alignment: .leading, spacing: 4) {
                Text(p.isVoting ? String(localized: "Where are we going?") : p.venueName)
                    .font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                Text(p.whenText).font(.caption).bold().foregroundColor(tonight ? TonightStyle.hot : TonightStyle.lilac)
                HStack(spacing: 6) {
                    HStack(spacing: -7) {
                        ForEach(p.attendees.prefix(4), id: \.self) { uid in
                            ProfileCircle(imgBase64: manager.personInfo(uid, in: p).img, size: 20, fallbackIcon: "person.fill")
                                .overlay(Circle().stroke(NoctTheme.surface, lineWidth: 1.5))
                        }
                    }
                    Text(String(localized: "\(p.attendees.count) going")).font(.caption2).foregroundColor(NoctTheme.secondaryText)
                    if p.isVoting { Text("· Voting").font(.caption2).bold().foregroundColor(TonightStyle.lilac) }
                }
            }
            Spacer(minLength: 4)
            if invited {
                Text("Invited").font(.caption2).bold().foregroundColor(.white)
                    .padding(.horizontal, 10).frame(height: 26).background(TonightStyle.grad, in: Capsule())
            } else if !joined {
                Text(p.username).font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
            }
            Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
        }
        .padding(12)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(invited ? TonightStyle.lilac.opacity(0.5) : Color.clear, lineWidth: 1))
    }

    // MARK: Rezervasyon (plan kartı gibi)
    private func resCard(_ r: NoctReservation) -> some View {
        let img = manager.activeHotspots.first { $0.id == r.venueId }?.img ?? ""
        let tonight = r.date < manager.endOfTonight
        let unread = manager.resUnread(r, asVenue: false)
        return HStack(spacing: 12) {
            ProfileCircle(imgBase64: img, size: 48, fallbackIcon: "building.2.fill")
                .overlay(Circle().stroke(tonight ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.clear), lineWidth: 2).padding(-3))
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "fork.knife").font(.system(size: 8, weight: .bold)).foregroundColor(.white)
                        .frame(width: 18, height: 18).background(TonightStyle.grad, in: Circle())
                        .overlay(Circle().stroke(NoctTheme.surface, lineWidth: 2))
                }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: r.venueName).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                Text(verbatim: r.whenText).font(.caption).bold().foregroundColor(tonight ? TonightStyle.hot : TonightStyle.lilac)
                HStack(spacing: 6) {
                    Text("Reservation").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                    if r.userId != me { Text(verbatim: "· @\(r.username)").font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1) }
                    else if (r.guestIds ?? []).count > 0 { Text("· with \((r.guestIds ?? []).count) friends").font(.caption2).foregroundColor(NoctTheme.secondaryText) }
                    if let et = r.eventTitle, !et.isEmpty { Text(verbatim: "· \(et)").font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1) }
                }
            }
            Spacer(minLength: 4)
            if unread { Circle().fill(TonightStyle.grad).frame(width: 10, height: 10) }
            ReservationStatusPill(status: r.status, label: r.statusLabel)
            Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
        }
        .padding(12)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(r.status == "accepted" ? TonightStyle.lilac.opacity(0.35) : Color.clear, lineWidth: 1))
    }

    // MARK: Plan sohbeti satırı (kişi sohbetleriyle aynı listede)
    private func planChatRow(_ p: NoctPlan) -> some View {
        let unread = manager.planUnread(p)
        let mine = p.lastSenderId == me
        let who = mine ? String(localized: "You") : (p.lastSenderName ?? "")
        return HStack(spacing: 12) {
            planLogo(p, size: 54)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "calendar").font(.system(size: 9, weight: .bold)).foregroundColor(.white)
                        .frame(width: 20, height: 20).background(TonightStyle.grad, in: Circle())
                        .overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(p.venueName).font(.system(size: 16, weight: unread ? .bold : .semibold)).foregroundColor(NoctTheme.text).lineLimit(1)
                    Text("· \(p.whenText)").font(.caption2).foregroundColor(TonightStyle.lilac).lineLimit(1)
                }
                Text("\(who): \(p.lastPreview ?? "")")
                    .font(.subheadline).fontWeight(unread ? .semibold : .regular)
                    .foregroundColor(unread ? NoctTheme.text : NoctTheme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 6) {
                Text(chatTime(p.lastMessageAt)).font(.caption2).foregroundColor(unread ? NoctTheme.accent : NoctTheme.secondaryText)
                if unread { Circle().fill(TonightStyle.grad).frame(width: 10, height: 10) } else { Color.clear.frame(width: 10, height: 10) }
            }
        }
        .padding(.horizontal).padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    // MARK: Mesaj satırı
    private func inboxRow(_ f: User, _ s: ChatSummary) -> some View {
        let unread = manager.hasUnread(friendId: f.id)
        let mineLast = s.lastSenderId == me
        let venue = venueName(f)
        return HStack(spacing: 12) {
            ProfileCircle(imgBase64: f.profileImgBase64, size: 54, fallbackIcon: "person.fill")
                .overlay(alignment: .bottomTrailing) {
                    if f.isOnline || venue != nil {
                        Circle().fill(Color.green).frame(width: 14, height: 14).overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2.5))
                    }
                }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: f.shownName).font(.system(size: 16, weight: unread ? .bold : .semibold)).foregroundColor(NoctTheme.text).lineLimit(1)
                    if let v = venue {
                        Text("· \(v)").font(.caption2).foregroundColor(TonightStyle.lilac).lineLimit(1)
                    }
                }
                Text(previewText(s, mine: mineLast))
                    .font(.subheadline).fontWeight(unread ? .semibold : .regular)
                    .foregroundColor(unread ? NoctTheme.text : NoctTheme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 6) {
                Text(chatTime(s.lastMessageAt)).font(.caption2).foregroundColor(unread ? NoctTheme.accent : NoctTheme.secondaryText)
                if unread {
                    Circle().fill(TonightStyle.grad).frame(width: 10, height: 10)
                } else {
                    Color.clear.frame(width: 10, height: 10)
                }
            }
        }
        .padding(.horizontal).padding(.vertical, 9)
        .contentShape(Rectangle())
    }

    private func previewText(_ s: ChatSummary, mine: Bool) -> String {
        var p = s.lastPreview ?? ""
        if p == "Photo" { p = String(localized: "📷 Photo") }
        return mine ? String(localized: "You: \(p)") : p
    }

    private var emptyInbox: some View {
        VStack(spacing: 10) {
            Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 34))
                .foregroundStyle(TonightStyle.grad)
            Text("No messages yet").font(.subheadline).bold().foregroundColor(NoctTheme.text)
            Text(manager.friends.isEmpty ? "You can message your friends here. Find them from your contacts." : "Tap + to message a friend or make a plan.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
            if manager.friends.isEmpty {
                Button(action: { showContactsInbox = true }) {
                    Label("Find friends", systemImage: "person.crop.circle.badge.magnifyingglass").font(.caption).bold().foregroundColor(.white)
                        .padding(.horizontal, 16).frame(height: 36).background(TonightStyle.grad, in: Capsule())
                }.buttonStyle(.plain).padding(.top, 4)
            }
            if !manager.friends.isEmpty {
                Button(action: { showCompose = true }) {
                    Label("New message", systemImage: "square.and.pencil").font(.caption).bold().foregroundColor(.white)
                        .padding(.horizontal, 16).frame(height: 36).background(TonightStyle.grad, in: Capsule())
                }.buttonStyle(.plain).padding(.top, 4)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 30)
    }
}

/// Mesaj listesi saati: bugün → 22:14, dün → Dün, bu hafta → Pzt, daha eski → 3 Kas
func chatTime(_ d: Date?) -> String {
    guard let d = d else { return "" }
    let cal = Calendar.current
    if cal.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
    if cal.isDateInYesterday(d) { return String(localized: "Yesterday") }
    if let days = cal.dateComponents([.day], from: d, to: Date()).day, days < 7 { return d.formatted(.dateTime.weekday(.abbreviated)) }
    return d.formatted(.dateTime.day().month(.abbreviated))
}

private extension View {
    /// Liste satırını sade göster (ayraç yok, arka plan yok)
    func plainRow(top: CGFloat = 10, bottom: CGFloat = 10) -> some View {
        self.listRowInsets(EdgeInsets(top: top, leading: 0, bottom: bottom, trailing: 0))
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
    }
}

// MARK: - YENİ MESAJ: arkadaş seç
struct NewMessageSheet: View {
    @ObservedObject var manager: NoctManager
    let onPick: (User) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var showAll = false

    private var query: String { q.trimmingCharacters(in: .whitespaces) }
    /// Son konuştuklarım (en fazla 6)
    private var recent: [User] {
        let ids = Set(manager.friends.map(\.id))
        return Array(manager.inbox.map { $0.friend }.filter { ids.contains($0.id) }.prefix(6))
    }
    /// Şu an dışarıda olanlar (mekânda ya da bu gece planı olan)
    private var outNow: [User] {
        let r = Set(recent.map(\.id))
        return manager.friends.filter { !r.contains($0.id) && (place($0) != nil) }
    }
    private var everyone: [User] {
        manager.friends
            .filter { query.isEmpty || $0.username.localizedCaseInsensitiveContains(query) }
            .sorted { $0.username.lowercased() < $1.username.lowercased() }
    }
    private func place(_ u: User) -> String? {
        if u.showOnline != false, let v = u.activeVenueId, let s = manager.activeHotspots.first(where: { $0.id == v }) { return s.name }
        return nil
    }
    private func status(_ u: User) -> (String, Color) {
        if let p = place(u) { return ("📍 " + p, .green) }
        if let p = manager.tonightPlan(for: u.id) { return ("🗓 " + p.venueName, TonightStyle.lilac) }
        if u.showOnline != false && u.isOnline { return (String(localized: "Online"), .green) }
        if let t = u.activeTonightOption { return (t.short, TonightStyle.lilac) }
        return (u.lastSeenText ?? "", NoctTheme.secondaryText)
    }

    var body: some View {
        NoctPage(title: "New message", subtitle: manager.friends.isEmpty ? nil : String(localized: "\(manager.friends.count) friends"), onClose: { dismiss() }) {
            NoctSearchField(text: $q, prompt: "Search friends")
            if manager.friends.isEmpty {
                NoctListSection {
                    NoctEmptyState(icon: "bubble.left.and.bubble.right.fill", title: "No friends yet",
                                   text: "Add friends from your profile or contacts to start chatting.")
                }
            } else if !query.isEmpty {
                let list = everyone
                NoctListSection(title: "RESULTS", trailing: "\(list.count)") {
                    if list.isEmpty {
                        NoctEmptyState(icon: "magnifyingglass", title: "No one found", text: "Only your friends can be messaged.")
                    }
                    rows(Array(list.prefix(40)))
                }
            } else {
                if !recent.isEmpty {
                    // Hızlı seçim: son konuştukların yuvarlak olarak
                    VStack(alignment: .leading, spacing: 10) {
                        Text("RECENT").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 14) {
                                ForEach(recent) { u in
                                    Button(action: { pick(u) }) {
                                        VStack(spacing: 5) {
                                            ProfileCircle(imgBase64: u.profileImgBase64, size: 56, fallbackIcon: "person.fill")
                                                .padding(3).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2))
                                            Text(u.username).font(.caption2).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                                        }.frame(width: 68)
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.horizontal, 4).padding(.vertical, 4)
                        }
                    }
                }
                if !outNow.isEmpty {
                    NoctListSection(title: "OUT TONIGHT", trailing: "\(outNow.count)") { rows(Array(outNow.prefix(8))) }
                }
                let all = everyone
                NoctListSection(title: "ALL FRIENDS", trailing: "\(all.count)",
                                footer: all.count > 25 && !showAll ? "Search to find someone faster." : nil) {
                    rows(Array(showAll ? all.prefix(300) : all.prefix(25)))
                    if all.count > 25 && !showAll {
                        NoctRowDivider(inset: 0)
                        Button(action: { withAnimation { showAll = true } }) {
                            Text("Show all \(all.count)").font(.noct(14, .bold)).foregroundColor(TonightStyle.lilac)
                                .frame(maxWidth: .infinity).frame(height: 46)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    @ViewBuilder private func rows(_ list: [User]) -> some View {
        ForEach(Array(list.enumerated()), id: \.element.id) { i, u in
            if i > 0 { NoctRowDivider() }
            let st = status(u)
            NoctPersonRow(user: u, subtitle: st.0, subtitleColor: st.1, online: u.showOnline != false && u.isOnline, onTap: { pick(u) }) {
                Button(action: { pick(u) }) {
                    Image(systemName: "paperplane.fill").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                        .frame(width: 34, height: 34).background(TonightStyle.grad, in: Circle())
                }.buttonStyle(.plain)
            }
        }
    }
    private func pick(_ u: User) { onPick(u); dismiss() }
}

/// "Dock 9'da" / "Çevrimiçi" / "2 saat önce"
struct FriendStatusText: View {
    @ObservedObject var manager: NoctManager
    let user: User
    var body: some View {
        if user.showOnline != false, let v = user.activeVenueId, let s = manager.activeHotspots.first(where: { $0.id == v }) {
            Label("At \(s.name)", systemImage: "mappin.circle.fill").font(.caption2).bold().foregroundColor(.green)
        } else if user.isOnline {
            Text("Online").font(.caption2).bold().foregroundColor(.green)
        } else {
            Text(user.lastSeenText ?? String(localized: "Offline")).font(.caption2).foregroundColor(NoctTheme.secondaryText)
        }
    }
}

// MARK: - SOHBET
struct ChatView: View {
    @ObservedObject var manager: NoctManager
    let friend: User
    @State private var text = ""
    @State private var photoItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var pendingPhoto: PendingPhoto?
    @State private var viewing: ViewerItem?
    @State private var showProfile = false
    @State private var showReport = false
    @State private var confirmBlock = false
    @State private var reportedMessage: NoctMessage?
    @State private var confirmClear = false
    @State private var showAttach = false
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focused: Bool

    private var myId: String { manager.currentUser?.id ?? "" }
    private var live: User { manager.friends.first(where: { $0.id == friend.id }) ?? friend }
    private var summary: ChatSummary? { manager.chatSummaries[manager.chatId(with: friend.id)] }
    private var messages: [NoctMessage] {
        let cleared = manager.chatClearedAt(friendId: friend.id) ?? .distantPast
        return manager.activeChatMessages.filter { $0.timestamp > cleared }
    }
    private var friendSawLast: Bool {
        guard let s = summary, s.lastSenderId == myId,
              let at = s.lastMessageAt, let read = s.lastRead?[friend.id] else { return false }
        return read >= at
    }
    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    let msgs = messages
                    LazyVStack(spacing: 0) {
                        if msgs.isEmpty { emptyState }
                        ForEach(Array(msgs.enumerated()), id: \.element.id) { i, msg in
                            messageRow(msgs, i, msg).id(msg.id)
                        }
                        Color.clear.frame(height: 8).id("bottom")
                    }
                    .padding(.top, 8)
                }
                .scrollDismissesKeyboard(.interactively)
                .defaultScrollAnchor(.bottom)
                .onChange(of: messages.count) { _, _ in
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: focused) { _, f in
                    if f { DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } } }
                }
            }

            if let err = manager.chatError {
                Text(err).font(.caption2).foregroundColor(.red).padding(.horizontal).padding(.bottom, 4)
            }
            inputBar
        }
        .background(NoctTheme.bg)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        // Kendi üst çubuğumuz: her iPhone ve iOS sürümünde aynı görünür (geri kaydırma hareketi çalışmaya devam eder)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) { chatHeader }
        .sheet(isPresented: $showReport) { NoctSheetWrap { ReportSheet(manager: manager, target: friend, chatId: manager.chatId(with: friend.id)) } }
        .sheet(item: $reportedMessage) { m in NoctSheetWrap { ReportSheet(manager: manager, target: friend, message: m, chatId: manager.chatId(with: friend.id)) } }
        .confirmationDialog("Clear this chat?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Clear chat", role: .destructive) { manager.clearChat(friendId: friend.id) }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Messages are removed only for you.") }
        .confirmationDialog("Block \(friend.username)?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) { manager.blockUser(friend.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They'll be removed from your friends and won't be able to message you. They won't be notified.")
        }
        .onAppear {
            manager.chatError = nil
            manager.listenToChat(friendId: friend.id)
            manager.markChatReadIfNeeded(friendId: friend.id)
        }
        .onChange(of: summary?.lastMessageAt) { _, _ in manager.markChatReadIfNeeded(friendId: friend.id) }
        .onChange(of: photoItem) { _, item in
            guard let item = item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d) {
                    pendingPhoto = PendingPhoto(image: ui)
                }
                photoItem = nil
            }
        }
        // Kendi kameramız (9:16) — galeriden seçilen fotoğraf da aynı önizleme ekranında açılır
        .fullScreenCover(isPresented: $showCamera) {
            NoctCameraView(recipient: live.username) { img, caption, once in sendPhoto(img, caption, once) }
        }
        .fullScreenCover(item: $pendingPhoto) { p in
            NoctCameraView(initialImage: p.image, recipient: live.username) { img, caption, once in sendPhoto(img, caption, once) }
        }
        .fullScreenCover(item: $viewing) { item in PhotoViewer(image: item.image, seconds: item.seconds, name: live.username, avatar: live.profileImgBase64) }
        .sheet(isPresented: $showProfile) { NoctSheetWrap { UserProfileView(manager: manager, user: friend) } }
        .photosPicker(isPresented: $showAttach, selection: $photoItem, matching: .images)
    }

    private func sendPhoto(_ img: UIImage, _ caption: String, _ once: Bool) {
        guard let data = img.noctJPEG(maxDimension: 1600, maxBytes: 210_000) else {
            manager.chatError = String(localized: "Could not prepare this photo."); return
        }
        manager.sendMessage(to: friend.id, text: caption, imageBase64: data.base64EncodedString(), viewOnce: once)
    }

    // MARK: Üst çubuk: geri · fotoğraf + ad · menü
    private var chatHeader: some View {
        HStack(spacing: 10) {
            Button(action: { dismiss() }) {
                Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold)).foregroundColor(NoctTheme.text)
                    .frame(width: 40, height: 40).background(NoctTheme.surface, in: Circle())
            }.buttonStyle(.plain)
            Button(action: { showProfile = true }) { chatTitle }.buttonStyle(.plain)
            Spacer(minLength: 0)
            Menu {
                Button { showProfile = true } label: { Label("View profile", systemImage: "person.crop.circle") }
                Button { manager.toggleChatMute(friendId: friend.id) } label: {
                    manager.isChatMuted(friendId: friend.id)
                        ? Label("Unmute notifications", systemImage: "bell.fill")
                        : Label("Mute notifications", systemImage: "bell.slash.fill")
                }
                Button { confirmClear = true } label: { Label("Clear chat", systemImage: "trash") }
                Divider()
                Button { showReport = true } label: { Label("Report", systemImage: "exclamationmark.bubble") }
                if manager.iBlocked(friend.id) {
                    Button { manager.unblockUser(friend.id) } label: { Label("Unblock", systemImage: "hand.raised.slash") }
                } else {
                    Button(role: .destructive) { confirmBlock = true } label: { Label("Block", systemImage: "hand.raised.fill") }
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold)).foregroundColor(NoctTheme.text)
                    .frame(width: 40, height: 40).background(NoctTheme.surface, in: Circle())
            }
        }
        .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 8)
        .background(NoctTheme.bg.opacity(0.96).ignoresSafeArea(edges: .top))
    }

    // MARK: Başlık: geri butonunun yanında fotoğraf + ad. Çevrimiçi = yeşil halka; mekândaysa altta mekân adı
    private var chatTitle: some View {
        let venue = live.showOnline != false ? live.activeVenueId.flatMap { v in manager.activeHotspots.first { $0.id == v } } : nil
        let online = live.isOnline || venue != nil
        return HStack(spacing: 10) {
            ProfileCircle(imgBase64: live.profileImgBase64, size: 34, fallbackIcon: "person.fill")
                .padding(2)
                .overlay(Circle().stroke(online ? Color.green : Color.clear, lineWidth: 2))
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: live.shownName).font(.noct(16, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                if let v = venue {
                    Label(v.name, systemImage: "mappin").font(.noct(11, .semibold)).foregroundColor(.green).lineLimit(1)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: Boş sohbet
    private var emptyState: some View {
        VStack(spacing: 10) {
            ProfileCircle(imgBase64: live.profileImgBase64, size: 84, fallbackIcon: "person.fill")
            Text(verbatim: live.shownName).font(.title3).bold().foregroundColor(NoctTheme.text)
            Text("Say hi 👋 Plan the night together.").font(.caption).foregroundColor(NoctTheme.secondaryText)
            HStack(spacing: 8) {
                ForEach(["Hey! 👋", "Out tonight? 🌙", "Where are you? 👀"], id: \.self) { q in
                    Button(action: { manager.sendMessage(to: friend.id, text: String(localized: String.LocalizationValue(q))) }) {
                        Text(LocalizedStringKey(q)).font(.caption).bold().foregroundColor(NoctTheme.text)
                            .padding(.horizontal, 10).frame(height: 30).background(NoctTheme.surface, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }.padding(.top, 6)
        }
        .frame(maxWidth: .infinity).padding(.top, 60)
    }

    // MARK: Mesaj satırı (gruplama, gün ayıracı, kuyruklu baloncuk)
    @ViewBuilder
    private func messageRow(_ messages: [NoctMessage], _ i: Int, _ msg: NoctMessage) -> some View {
        let mine = msg.senderId == myId
        let prev = i > 0 ? messages[i - 1] : nil
        let next = i + 1 < messages.count ? messages[i + 1] : nil
        let newDay = prev == nil || !Calendar.current.isDate(prev!.timestamp, inSameDayAs: msg.timestamp)
        let firstInGroup = newDay || prev!.senderId != msg.senderId || msg.timestamp.timeIntervalSince(prev!.timestamp) > 300
        let lastInGroup = next == nil || next!.senderId != msg.senderId || next!.timestamp.timeIntervalSince(msg.timestamp) > 300
            || !Calendar.current.isDate(next!.timestamp, inSameDayAs: msg.timestamp)

        VStack(spacing: 0) {
            if newDay {
                Text(dayLabel(msg.timestamp)).font(.caption2).bold().foregroundColor(NoctTheme.secondaryText)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(NoctTheme.surface.opacity(0.7), in: Capsule())
                    .padding(.vertical, 12)
            }
            HStack(alignment: .bottom, spacing: 6) {
                if mine { Spacer(minLength: 60) }
                if !mine {
                    if lastInGroup {
                        ProfileCircle(imgBase64: live.profileImgBase64, size: 26, fallbackIcon: "person.fill")
                    } else {
                        Color.clear.frame(width: 26, height: 26)
                    }
                }
                bubble(msg, mine: mine, first: firstInGroup, last: lastInGroup)
                if !mine { Spacer(minLength: 60) }
            }
            .padding(.horizontal, 12)
            .padding(.top, firstInGroup ? 8 : 2)

            if lastInGroup {
                HStack(spacing: 4) {
                    if mine { Spacer() }
                    Text(msg.timestamp.formatted(date: .omitted, time: .shortened))
                    if mine && msg.id == messages.last?.id && friendSawLast {
                        Text("· Seen")
                    }
                    if !mine { Spacer() }
                }
                .font(.noct(10, .regular)).foregroundColor(NoctTheme.secondaryText)
                .padding(.horizontal, mine ? 16 : 50).padding(.top, 3)
            }
        }
    }

    private func dayLabel(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return String(localized: "Today") }
        if cal.isDateInYesterday(d) { return String(localized: "Yesterday") }
        return d.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }

    private func shape(mine: Bool, first: Bool, last: Bool) -> UnevenRoundedRectangle {
        let big: CGFloat = 20, small: CGFloat = 6
        if mine {
            return UnevenRoundedRectangle(topLeadingRadius: big, bottomLeadingRadius: big,
                                          bottomTrailingRadius: last ? small : small, topTrailingRadius: first ? big : small, style: .continuous)
        } else {
            return UnevenRoundedRectangle(topLeadingRadius: first ? big : small, bottomLeadingRadius: small,
                                          bottomTrailingRadius: big, topTrailingRadius: big, style: .continuous)
        }
    }

    @ViewBuilder
    private func bubble(_ msg: NoctMessage, mine: Bool, first: Bool, last: Bool) -> some View {
        let sh = shape(mine: mine, first: first, last: last)
        VStack(alignment: mine ? .trailing : .leading, spacing: 4) {
            photoContent(msg, mine: mine)
            if !msg.text.isEmpty {
                Text(noctLinked(msg.text))
                    .tint(mine ? .white : TonightStyle.lilac)
                    .font(.noct(16, .regular))
                    .foregroundColor(mine ? .white : NoctTheme.text)
                    .padding(.horizontal, 14).padding(.vertical, 9)
                    .background(mine ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: sh)
                    .textSelection(.enabled)
            }
        }
        .contextMenu {
            if !msg.text.isEmpty {
                Button { UIPasteboard.general.string = msg.text } label: { Label("Copy", systemImage: "doc.on.doc") }
            }
            if mine {
                Button(role: .destructive) { manager.deleteMessage(friendId: friend.id, messageId: msg.id) } label: { Label("Delete", systemImage: "trash") }
            } else {
                Button { reportedMessage = msg } label: { Label("Report message", systemImage: "exclamationmark.bubble") }
            }
        }
    }

    @ViewBuilder
    private func photoContent(_ msg: NoctMessage, mine: Bool) -> some View {
        if msg.viewOnce == true {
            if msg.viewedAt != nil || msg.imageBase64 == nil {
                pill("Photo opened", "eye.slash", strong: false)
            } else if mine {
                pill("Photo sent, not opened yet", "timer", strong: false)
            } else {
                Button(action: {
                    guard let b64 = msg.imageBase64, let ui = NoctImageCache.shared.image(for: b64) else { return }
                    viewing = ViewerItem(image: ui, seconds: 10)
                    manager.markPhotoViewed(friendId: friend.id, messageId: msg.id)
                }) { pill("Tap to view photo", "timer", strong: true) }.buttonStyle(.plain)
            }
        } else if let b64 = msg.imageBase64, let ui = NoctImageCache.shared.image(for: b64) {
            Button(action: { viewing = ViewerItem(image: ui, seconds: nil) }) {
                Image(uiImage: ui).resizable().scaledToFill()
                    .frame(width: 190, height: 190 * 16 / 9)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            }.buttonStyle(.plain)
        }
    }

    private func pill(_ title: LocalizedStringKey, _ icon: String, strong: Bool) -> some View {
        Label(title, systemImage: icon).font(.subheadline).bold()
            .padding(.horizontal, 14).padding(.vertical, 11)
            .background(strong ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .foregroundColor(strong ? .white : NoctTheme.secondaryText)
    }

    // MARK: Yazma alanı
    @ViewBuilder
    private var inputBar: some View {
        if manager.isBlockedEitherWay(friend) {
            Text(manager.iBlocked(friend.id) ? "You blocked this person. Unblock them to send messages." : "You can't message this person.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding()
        } else if manager.currentUser?.friends.contains(friend.id) != true {
            Text("You can only message friends.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
                .frame(maxWidth: .infinity).padding()
        } else {
            HStack(alignment: .bottom, spacing: 8) {
                // Ekle: kamera ya da fotoğraf
                Menu {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { showCamera = true } label: { Label("Camera", systemImage: "camera.fill") }
                    }
                    Button { showAttach = true } label: { Label("Photo library", systemImage: "photo.on.rectangle") }
                } label: {
                    Image(systemName: "plus").font(.system(size: 17, weight: .bold)).foregroundColor(NoctTheme.text)
                        .frame(width: 38, height: 38).background(NoctTheme.surface, in: Circle())
                }
                TextField("Message...", text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($focused)
                    .foregroundColor(NoctTheme.text)
                    .padding(.vertical, 9).padding(.horizontal, 14)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Button(action: {
                    guard canSend else { return }
                    manager.sendMessage(to: friend.id, text: text.trimmingCharacters(in: .whitespacesAndNewlines))
                    text = ""
                    HapticManager.shared.lightImpact()
                }) {
                    Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                        .frame(width: 38, height: 38)
                        .background(canSend ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.12)), in: Circle())
                }.buttonStyle(.plain).disabled(!canSend)
            }
            .animation(.spring(response: 0.25), value: canSend)
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
    }
}

// MARK: - KİMLİK → ARKADAŞLAR
struct FriendsView: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var showFind = false
    @State private var chatWith: User?
    @State private var profileUser: User?
    @State private var inviteUser: User?
    @State private var confirmRemove: User?
    @State private var confirmBlock: User?
    @State private var reportUser: User?
    @State private var showContacts = false

    private func match(_ u: User) -> Bool {
        let t = q.trimmingCharacters(in: .whitespaces)
        return t.isEmpty || u.username.localizedCaseInsensitiveContains(t)
    }
    private var outNow: [User] { manager.friends.filter { match($0) && $0.showOnline != false && ($0.activeVenueId != nil || $0.isOnline) } }
    private var others: [User] {
        let out = Set(outNow.map(\.id))
        return manager.friends.filter { match($0) && !out.contains($0.id) }.sorted { $0.username.lowercased() < $1.username.lowercased() }
    }

    var body: some View {
        NavigationStack {
            NoctPage(title: "Friends", subtitle: String(localized: "\(manager.friends.count) friends"), onClose: { dismiss() }) {
                HStack(spacing: 10) {
                    NoctActionTile(title: "Find friends", icon: "person.badge.plus", filled: true) { showFind = true }
                    NoctActionTile(title: "From contacts", icon: "person.crop.circle.badge.magnifyingglass") { showContacts = true }
                }
                if manager.friends.count > 6 { NoctSearchField(text: $q, prompt: "Search friends") }

                if !manager.pendingRequests.isEmpty {
                    NoctListSection(title: "FRIEND REQUESTS", trailing: "\(manager.pendingRequests.count)") {
                        ForEach(Array(manager.pendingRequests.enumerated()), id: \.element.id) { i, r in
                            NoctPersonRow(user: r, subtitle: String(localized: "Wants to be friends"), subtitleColor: TonightStyle.lilac,
                                          onTap: { profileUser = r }) {
                                Button(action: { manager.acceptFriendRequest(userId: r.id); HapticManager.shared.simpleSuccess() }) {
                                    Text("Accept").font(.caption).bold().foregroundColor(.white)
                                        .padding(.horizontal, 14).frame(height: 32).background(TonightStyle.grad, in: Capsule())
                                }.buttonStyle(.plain)
                                Button(action: { manager.rejectFriendRequest(userId: r.id) }) {
                                    Image(systemName: "xmark").font(.caption).bold().foregroundColor(NoctTheme.secondaryText)
                                        .frame(width: 32, height: 32).background(Color.white.opacity(0.08), in: Circle())
                                }.buttonStyle(.plain)
                            }
                            if i < manager.pendingRequests.count - 1 { NoctRowDivider() }
                        }
                    }
                }

                if !outNow.isEmpty {
                    NoctListSection(title: "OUT NOW", trailing: "\(outNow.count)") {
                        ForEach(Array(outNow.enumerated()), id: \.element.id) { i, f in
                            row(f)
                            if i < outNow.count - 1 { NoctRowDivider() }
                        }
                    }
                }

                NoctListSection(title: "ALL FRIENDS") {
                    if manager.friends.isEmpty {
                        NoctEmptyState(icon: "person.2.fill", title: "No friends yet",
                                       text: "Find people you know or check your contacts.")
                    } else if others.isEmpty && outNow.isEmpty {
                        NoctEmptyState(icon: "magnifyingglass", title: "No one with that name")
                    }
                    ForEach(Array(others.enumerated()), id: \.element.id) { i, f in
                        row(f)
                        if i < others.count - 1 { NoctRowDivider() }
                    }
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .sheet(isPresented: $showContacts) { NoctSheetWrap { ContactFriendsView(manager: manager) } }
            .navigationDestination(item: $chatWith) { f in ChatView(manager: manager, friend: f) }
            .onAppear { manager.refreshFriends() }
            .sheet(isPresented: $showFind) { NoctSheetWrap { FindFriendsView(manager: manager) } }
            .sheet(item: $profileUser) { u in NoctSheetWrap { UserProfileView(manager: manager, user: u) } }
            .sheet(item: $inviteUser) { u in NoctSheetWrap { InviteToPlanSheet(manager: manager, friend: u) } }
            .sheet(item: $reportUser) { u in NoctSheetWrap { ReportSheet(manager: manager, target: u) } }
            .confirmationDialog(confirmRemove.map { String(localized: "Remove \($0.username) from friends?") } ?? "",
                                isPresented: Binding(get: { confirmRemove != nil }, set: { if !$0 { confirmRemove = nil } }), titleVisibility: .visible) {
                Button("Remove friend", role: .destructive) { if let u = confirmRemove { manager.removeFriend(u.id) } }
                Button("Cancel", role: .cancel) {}
            }
            .confirmationDialog(confirmBlock.map { String(localized: "Block \($0.username)?") } ?? "",
                                isPresented: Binding(get: { confirmBlock != nil }, set: { if !$0 { confirmBlock = nil } }), titleVisibility: .visible) {
                Button("Block", role: .destructive) { if let u = confirmBlock { manager.blockUser(u.id) } }
                Button("Cancel", role: .cancel) {}
            } message: { Text("They'll be removed from your friends and won't be able to message you. They won't be notified.") }
        }
    }

    private func row(_ f: User) -> some View {
        HStack(spacing: 12) {
            Button(action: { profileUser = f }) {
                HStack(spacing: 12) {
                    ProfileCircle(imgBase64: f.profileImgBase64, size: 46, fallbackIcon: "person.fill")
                        .overlay(alignment: .bottomTrailing) {
                            if f.isOnline || (f.showOnline != false && f.activeVenueId != nil) {
                                Circle().fill(Color.green).frame(width: 12, height: 12).overlay(Circle().stroke(NoctTheme.surface, lineWidth: 2))
                            }
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: f.shownName).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                        if let t = f.activeTonightOption { Text(t.label).font(.caption2).bold().foregroundColor(NoctTheme.accent) }
                        FriendStatusText(manager: manager, user: f)
                    }
                }
            }.buttonStyle(.plain)
            Spacer(minLength: 4)
            Button(action: { chatWith = f }) {
                Image(systemName: "bubble.left.fill").font(.system(size: 14)).foregroundColor(.white)
                    .frame(width: 34, height: 34).background(TonightStyle.grad, in: Circle())
            }.buttonStyle(.plain)
            Menu {
                Button { profileUser = f } label: { Label("View profile", systemImage: "person.crop.circle") }
                Button { chatWith = f } label: { Label("Message", systemImage: "bubble.left") }
                Button { inviteUser = f } label: { Label("Invite to a plan", systemImage: "calendar.badge.plus") }
                Divider()
                Button(role: .destructive) { confirmRemove = f } label: { Label("Remove friend", systemImage: "person.badge.minus") }
                Button(role: .destructive) { confirmBlock = f } label: { Label("Block", systemImage: "hand.raised") }
                Button(role: .destructive) { reportUser = f } label: { Label("Report", systemImage: "exclamationmark.bubble") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundColor(NoctTheme.secondaryText)
                    .frame(width: 34, height: 34).background(Color.white.opacity(0.06), in: Circle())
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}

// MARK: - PLANA DAVET ET
struct InviteToPlanSheet: View {
    @ObservedObject var manager: NoctManager
    let friend: User
    @Environment(\.dismiss) private var dismiss
    @State private var showNew = false
    @State private var done: String?

    private var myPlans: [NoctPlan] {
        let me = manager.currentUser?.id ?? ""
        return manager.visiblePlans.filter { $0.attendees.contains(me) }
    }

    var body: some View {
        NoctPage(title: "Invite \(friend.username)", subtitle: String(localized: "Start something new or add them to a plan you're in."), onClose: { dismiss() }) {
            Button(action: { showNew = true }) {
                HStack(spacing: 12) {
                    ProfileCircle(imgBase64: friend.profileImgBase64, size: 46, fallbackIcon: "person.fill")
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "plus").font(.system(size: 9, weight: .heavy)).foregroundColor(.white)
                                .frame(width: 18, height: 18).background(Color.white.opacity(0.25), in: Circle())
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("New plan with \(friend.username)").font(.noct(16, .heavy)).foregroundColor(.white)
                        Text("Pick a place and a time").font(.caption).foregroundColor(.white.opacity(0.8))
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(.white)
                }
                .padding(14)
                .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }.buttonStyle(.plain)
            if !myPlans.isEmpty {
                NoctListSection(title: "ADD TO YOUR PLAN", trailing: "\(myPlans.count)") {
                    ForEach(Array(myPlans.enumerated()), id: \.element.id) { i, p in
                        if i > 0 { NoctRowDivider(inset: 68) }
                        let already = p.attendees.contains(friend.id) || (p.invited ?? []).contains(friend.id)
                        let ok = already || done == p.id
                        Button(action: {
                            manager.inviteToPlan(p, ids: [friend.id])
                            HapticManager.shared.simpleSuccess()
                            done = p.id
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { dismiss() }
                        }) {
                            HStack(spacing: 12) {
                                PlanOptionLabel(manager: manager, option: p.eventId.map { "\(p.venueId)#\($0)" } ?? p.venueId, size: 44)
                                Spacer(minLength: 4)
                                VStack(alignment: .trailing, spacing: 3) {
                                    Text(p.whenText).font(.caption2).bold().foregroundColor(TonightStyle.lilac)
                                    Text(ok ? LocalizedStringKey("Invited") : LocalizedStringKey("Invite"))
                                        .font(.noct(12, .bold)).foregroundColor(.white)
                                        .padding(.horizontal, 12).frame(height: 28)
                                        .background(ok ? AnyShapeStyle(Color.white.opacity(0.1)) : AnyShapeStyle(TonightStyle.grad), in: Capsule())
                                }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                        }.buttonStyle(.plain).disabled(already)
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showNew, onDismiss: { dismiss() }) { NoctSheetWrap { CreatePlanView(manager: manager, preInvited: [friend.id]) } }
    }
}

// MARK: - KİMLİK SEKMESİ SİMGESİ: profil fotoğrafı (küçük daire)
enum NoctTabAvatar {
    @MainActor private static var cache: (key: Int, img: UIImage)?
    @MainActor
    static func image(_ base64: String) -> UIImage? {
        guard !base64.isEmpty else { return nil }
        let key = base64.utf8.count
        if let c = cache, c.key == key { return c.img }
        guard let src = NoctImageCache.shared.thumbnail(for: base64, side: 90) else { return nil }
        let size = CGSize(width: 28, height: 28)
        let r = UIGraphicsImageRenderer(size: size)
        let out = r.image { _ in
            let rect = CGRect(origin: .zero, size: size)
            UIBezierPath(ovalIn: rect).addClip()
            let s = src.size, scale = max(size.width / s.width, size.height / s.height)
            let w = s.width * scale, h = s.height * scale
            src.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h))
        }.withRenderingMode(.alwaysOriginal)
        cache = (key, out)
        return out
    }
}


// MARK: - PLAN BAŞLADI: orada mısın?
/// Planın saati geldi ve henüz o mekânda check-in yoksa sorar: "Buradayım" (konumla check-in) ya da "Vazgeçtik" (plandan çık)
struct PlanStartedCard: View {
    @ObservedObject var manager: NoctManager
    @State private var message: String?
    @AppStorage("noct.planPromptDismissed") private var dismissedRaw = ""

    private var plan: NoctPlan? {
        guard let me = manager.currentUser?.id else { return nil }
        let dismissed = Set(dismissedRaw.split(separator: ",").map(String.init))
        return manager.visiblePlans.first { p in
            p.attendees.contains(me) && p.date <= Date() && p.date > Date().addingTimeInterval(-3 * 3600)
                && manager.currentVenueId != p.venueId && !dismissed.contains(p.id)
        }
    }

    var body: some View {
        if let p = plan {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "clock.badge.checkmark.fill").font(.title3).foregroundStyle(TonightStyle.grad)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(p.venueName) plan has started").font(.noct(15, .heavy)).foregroundColor(NoctTheme.text)
                        Text("Are you there? Check in so friends see you're out.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                    Button(action: { hide(p) }) {
                        Image(systemName: "xmark").font(.system(size: 11, weight: .bold)).foregroundColor(NoctTheme.secondaryText)
                            .frame(width: 26, height: 26).background(Color.white.opacity(0.08), in: Circle())
                    }.buttonStyle(.plain)
                }
                HStack(spacing: 8) {
                    Button(action: { here(p) }) {
                        Label("I'm here", systemImage: "mappin.and.ellipse").font(.noct(14, .bold)).foregroundColor(.white)
                            .frame(maxWidth: .infinity).frame(height: 42).background(TonightStyle.grad, in: Capsule())
                    }.buttonStyle(.plain)
                    Button(action: { manager.leavePlan(p); hide(p) }) {
                        Text("We changed plans").font(.noct(14, .bold)).foregroundColor(NoctTheme.text)
                            .frame(maxWidth: .infinity).frame(height: 42).background(Color.white.opacity(0.08), in: Capsule())
                    }.buttonStyle(.plain)
                }
                if let m = message { Text(m).font(.caption).foregroundColor(.orange) }
            }
            .padding(14)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(TonightStyle.lilac.opacity(0.35), lineWidth: 1))
            .padding(.horizontal)
        }
    }

    private func here(_ p: NoctPlan) {
        guard let spot = manager.activeHotspots.first(where: { $0.id == p.venueId }) else {
            message = String(localized: "This place isn't on the map right now."); return
        }
        let r = manager.manualCheckIn(spot)
        if manager.currentVenueId == p.venueId { message = nil; HapticManager.shared.simpleSuccess() }
        else { message = r }
    }

    private func hide(_ p: NoctPlan) {
        var d = dismissedRaw.split(separator: ",").map(String.init)
        d.append(p.id); dismissedRaw = d.suffix(30).joined(separator: ",")
    }
}


// MARK: - NOCT ALT PENCERESİ (sistem menüleri yerine kendi tasarımımız)
struct NoctSheetAction: Identifiable {
    let id = UUID()
    let icon: String
    let title: LocalizedStringKey
    var subtitle: LocalizedStringKey? = nil
    var tint: Color = TonightStyle.lilac
    var destructive: Bool = false
    var selected: Bool = false
    let action: () -> Void
}

struct NoctActionSheet<Header: View>: View {
    let close: () -> Void
    let actions: [NoctSheetAction]
    @ViewBuilder var header: () -> Header

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Capsule().fill(Color.white.opacity(0.25)).frame(width: 38, height: 5).frame(maxWidth: .infinity)
            header()
            VStack(spacing: 8) {
                ForEach(actions) { a in
                    Button(action: {
                        close()
                        // Pencere kapandıktan sonra (ardından başka pencere açılabilsin)
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { a.action() }
                    }) {
                        HStack(spacing: 12) {
                            Image(systemName: a.icon).font(.system(size: 16, weight: .bold))
                                .foregroundColor(a.destructive ? .red : (a.selected ? .white : a.tint))
                                .frame(width: 40, height: 40)
                                .background(a.selected ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle((a.destructive ? Color.red : a.tint).opacity(0.15)), in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(a.title).font(.noct(16, .bold)).foregroundColor(a.destructive ? .red : NoctTheme.text)
                                if let s = a.subtitle { Text(s).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1) }
                            }
                            Spacer()
                            Image(systemName: a.selected ? "checkmark" : "chevron.right").font(.system(size: 13, weight: .bold))
                                .foregroundColor(a.selected ? TonightStyle.lilac : NoctTheme.secondaryText)
                        }
                        .padding(10)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 22)
        .background(
            LinearGradient(colors: [Color(red: 0.16, green: 0.07, blue: 0.24), Color(red: 0.06, green: 0.03, blue: 0.10)], startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 30, style: .continuous)
        )
        .overlay(RoundedRectangle(cornerRadius: 30, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .padding(.horizontal, 8)
    }
}

// MARK: - Noct alt penceresi: her seferinde aynı boyda, alttan kayan kendi kartımız
/// Sistem sayfası yerine kullanılır (sistem sayfası bazen tam ekran açılıyordu).
func noctPresent(_ change: () -> Void) {
    var t = Transaction(); t.disablesAnimations = true
    withTransaction(t, change)
}

struct NoctSheetHost<Content: View>: View {
    let onClose: () -> Void
    @ViewBuilder var content: (_ close: @escaping () -> Void) -> Content
    @State private var shown = false
    @State private var drag: CGFloat = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.black.opacity(shown ? 0.55 : 0).ignoresSafeArea()
                .onTapGesture { close() }
            if shown {
                content(close)
                    .offset(y: max(0, drag))
                    .gesture(DragGesture()
                        .onChanged { drag = $0.translation.height }
                        .onEnded { v in
                            if v.translation.height > 90 || v.predictedEndTranslation.height > 200 { close() }
                            else { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { drag = 0 } }
                        })
                    .transition(.move(edge: .bottom))
            }
        }
        .onAppear { withAnimation(.spring(response: 0.38, dampingFraction: 0.88)) { shown = true } }
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.22)) { shown = false }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) { noctPresent { onClose() } }
    }
}

extension View {
    func noctSheet<Content: View>(isPresented: Binding<Bool>, @ViewBuilder content: @escaping (_ close: @escaping () -> Void) -> Content) -> some View {
        fullScreenCover(isPresented: isPresented) {
            NoctSheetHost(onClose: { isPresented.wrappedValue = false }, content: content)
                .presentationBackground(.clear)
        }
    }
    func noctSheet<Item: Identifiable, Content: View>(item: Binding<Item?>, @ViewBuilder content: @escaping (Item, _ close: @escaping () -> Void) -> Content) -> some View {
        fullScreenCover(item: item) { it in
            NoctSheetHost(onClose: { item.wrappedValue = nil }) { close in content(it, close) }
                .presentationBackground(.clear)
        }
    }
}
