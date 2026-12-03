import SwiftUI
import Combine
import FirebaseFirestore

// MARK: - REZERVASYON SOHBETİ
// Rezervasyon talebi, misafir ile mekân arasında bir sohbet olarak açılır.
// En üstte rezervasyon kartı (detaylar + durum + kabul/ret), altında mesajlar.
// Yer: businesses/{mekân}/reservations/{id}/messages/{mesaj}

struct NoctResMessage: Identifiable, Codable, Hashable {
    var id: String = UUID().uuidString
    var senderId: String
    var text: String
    var timestamp: Date
    var fromVenue: Bool
    var kind: String? = nil        // nil = yazı, "status" = durum değişikliği (text = accepted / declined / cancelled)
    var senderName: String? = nil
}

/// Sohbete düşen durum satırı
func noctResStatusLine(_ status: String) -> String {
    switch status {
    case "accepted": return String(localized: "Reservation confirmed")
    case "declined": return String(localized: "Request declined")
    case "cancelled": return String(localized: "Reservation cancelled")
    default: return status
    }
}

struct NoctResRef: Identifiable, Hashable {
    let venueId: String
    let resId: String
    var id: String { resId }
}

extension NoctManager {
    func resDocRef(_ venueId: String, _ resId: String) -> DocumentReference {
        Firestore.firestore().collection("businesses").document(venueId).collection("reservations").document(resId)
    }

    /// NoctNoct'ta görünen rezervasyonlarım: yaklaşan ya da son 2 gün
    var reservationChats: [NoctReservation] {
        myReservations.filter { $0.chatOpen }.sorted { $0.activityAt > $1.activityAt }
    }

    /// Okunmamış mı (karşı taraftan gelen son mesaj, bu cihazda görülmedi)
    func resUnread(_ r: NoctReservation, asVenue: Bool) -> Bool {
        guard let at = r.lastMessageAt else { return false }
        // Mekân: misafir tarafından gelen · Misafir: başkasının yazdığı (mekân ya da birlikte gelen arkadaş)
        if asVenue { guard r.lastFromVenue != true else { return false } }
        else { guard r.lastSenderId != currentUser?.id else { return false } }
        return at > (resSeen[r.id] ?? .distantPast)
    }

    func venueResUnread(_ venueId: String) -> Int {
        venueReservations.filter { $0.venueId == venueId && $0.chatOpen && resUnread($0, asVenue: true) }.count
    }

    func markResSeen(_ id: String) {
        resSeen[id] = Date()
        if resSeen.count > 120 { resSeen = Dictionary(uniqueKeysWithValues: resSeen.sorted { $0.value > $1.value }.prefix(80).map { ($0.key, $0.value) }) }
        UserDefaults.standard.set(resSeen, forKey: "noct.resSeen")
    }

    /// Liste satırında son mesaj
    func resPreview(_ r: NoctReservation, asVenue: Bool) -> String {
        guard let p = r.lastPreview, !p.isEmpty else {
            return asVenue ? String(localized: "New reservation request") : String(localized: "Request sent · \(r.statusLabel)")
        }
        if p.hasPrefix("#status:") { return noctResStatusLine(String(p.dropFirst(8))) }
        let mine = asVenue ? r.lastFromVenue == true : r.lastSenderId == currentUser?.id
        if mine { return String(localized: "You: \(p)") }
        // Misafir tarafında birden fazla kişi olabilir: kimin yazdığı
        if r.lastFromVenue != true, let n = r.lastSenderName, !n.isEmpty, asVenue ? r.people.count > 1 : true { return "\(n): \(p)" }
        return p
    }

    func sendResMessage(_ r: NoctReservation, text: String, asVenue: Bool) {
        guard let me = currentUser, r.chatOpen else { return }
        let myId = me.id
        let myName = String(me.shownName.prefix(40))
        let t = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000))
        guard !t.isEmpty else { return }
        let ref = resDocRef(r.venueId, r.id)
        let msg = NoctResMessage(senderId: myId, text: t, timestamp: Date(), fromVenue: asVenue,
                                 senderName: me.shownName)
        do {
            try ref.collection("messages").document(msg.id).setData(from: msg) { [weak self] error in
                Task { @MainActor [weak self] in
                    guard let self = self else { return }
                    if let error = error { self.chatError = String(localized: "Not sent: \(error.localizedDescription)"); return }
                    ref.updateData(["lastMessageAt": FieldValue.serverTimestamp(), "lastSenderId": myId,
                                    "lastPreview": String(t.prefix(80)), "lastFromVenue": asVenue,
                                    "lastSenderName": myName]) { [weak self] e in
                        guard e == nil else { return }
                        Task { @MainActor [weak self] in self?.notify("reservationMsg", ref: ["venueId": r.venueId, "resId": r.id]) }
                    }
                }
            }
        } catch {
            chatError = String(localized: "Not sent: \(error.localizedDescription)")
        }
        markResSeen(r.id)
    }
}

/// Bir rezervasyon sohbetinin mesajlarını dinler
final class ResChatStore: ObservableObject {
    @Published var messages: [NoctResMessage] = []
    private var listener: ListenerRegistration?

    func start(venueId: String, resId: String) {
        guard listener == nil else { return }
        listener = Firestore.firestore().collection("businesses").document(venueId).collection("reservations").document(resId)
            .collection("messages").order(by: "timestamp").limit(toLast: 300)
            .addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor [weak self] in
                    guard let docs = snap?.documents else { return }
                    self?.messages = docs.compactMap { try? $0.data(as: NoctResMessage.self) }
                }
            }
    }
    func stop() { listener?.remove(); listener = nil }
}

// MARK: - Rezervasyon kartı (sohbetin en üstünde)
struct ReservationDetailsCard: View {
    @ObservedObject var manager: NoctManager
    let r: NoctReservation
    let asVenue: Bool
    var people: [String: User] = [:]
    @State private var confirmCancel = false
    @State private var showGuests = false
    @State private var confirmLeave = false

    private var myId: String { manager.currentUser?.id ?? "" }
    private var isOwner: Bool { !asVenue && r.userId == myId }
    private func info(_ uid: String) -> (name: String, img: String) {
        if uid == myId { return (String(localized: "You"), manager.currentUser?.profileImgBase64 ?? "") }
        if let u = people[uid] ?? manager.friends.first(where: { $0.id == uid }) { return (u.shownName, u.profileImgBase64) }
        if uid == r.userId { return (r.contactName ?? r.username, "") }
        return ("…", "")
    }

    private var title: LocalizedStringKey {
        switch r.status {
        case "accepted": return "RESERVATION CONFIRMED"
        case "pending": return "RESERVATION REQUEST"
        default: return "RESERVATION"
        }
    }

    private func row(_ icon: String, _ text: String, tint: Color = NoctTheme.text) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).font(.system(size: 13, weight: .semibold)).foregroundColor(TonightStyle.lilac).frame(width: 18)
            Text(verbatim: text).font(.noct(14, .semibold)).foregroundColor(tint).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: "fork.knife").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(r.status == "declined" || r.status == "cancelled" ? AnyShapeStyle(Color.white.opacity(0.12)) : AnyShapeStyle(TonightStyle.grad),
                                in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.noct(11, .bold)).kerning(1.4).foregroundColor(NoctTheme.secondaryText)
                    Text(verbatim: asVenue ? (r.contactName ?? r.username) : r.venueName)
                        .font(.noct(17, .heavy)).foregroundColor(NoctTheme.text).lineLimit(1)
                }
                Spacer(minLength: 4)
                ReservationStatusPill(status: r.status, label: r.statusLabel)
            }
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            VStack(alignment: .leading, spacing: 9) {
                row("calendar", r.date.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute()))
                row("person.2.fill", String(localized: "\(r.partySize) people"))
                if let et = r.eventTitle, !et.isEmpty { row("star.fill", et) }
                if asVenue { row("at", "@\(r.username)", tint: NoctTheme.secondaryText) }
                if !r.note.isEmpty { row("text.quote", "“\(r.note)”", tint: NoctTheme.secondaryText) }
                if let n = r.ownerNote, !n.isEmpty { row("exclamationmark.circle.fill", n, tint: .orange) }
            }
            whoIsComing
            if asVenue, let p = r.contactPhone, let url = URL(string: "tel:\(p)") {
                Link(destination: url) {
                    Label(p, systemImage: "phone.fill").font(.noct(13, .bold)).foregroundColor(.white)
                        .padding(.horizontal, 14).frame(height: 34).background(Color.white.opacity(0.1), in: Capsule())
                }
            }
            actions
        }
        .padding(14)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous)
            .stroke(r.status == "pending" || r.status == "accepted" ? TonightStyle.lilac.opacity(0.45) : Color.white.opacity(0.06), lineWidth: 1))
        .sheet(isPresented: $showGuests) { NoctSheetWrap { ReservationGuestsSheet(manager: manager, r: r) } }
    }

    /// Kimler geliyor: rezervasyonu yapan + eklediği arkadaşlar
    @ViewBuilder private var whoIsComing: some View {
        let ids = r.people
        let canEdit = isOwner && r.isActive && r.isUpcoming && r.guestLimit > 0
        if ids.count > 1 || canEdit {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("WHO'S COMING").font(.noct(11, .bold)).kerning(1.4).foregroundColor(NoctTheme.secondaryText)
                    Spacer()
                    Text(verbatim: "\(ids.count)/\(r.partySize)").font(.noct(11, .bold)).foregroundColor(NoctTheme.secondaryText)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(ids, id: \.self) { uid in
                            let p = info(uid)
                            VStack(spacing: 4) {
                                ProfileCircle(imgBase64: p.img, size: 40, fallbackIcon: "person.fill")
                                    .overlay(alignment: .bottomTrailing) {
                                        if uid == r.userId {
                                            Image(systemName: "star.fill").font(.system(size: 7, weight: .bold)).foregroundColor(.white)
                                                .frame(width: 15, height: 15).background(TonightStyle.grad, in: Circle())
                                                .overlay(Circle().stroke(NoctTheme.surface, lineWidth: 1.5))
                                        }
                                    }
                                Text(verbatim: p.name).font(.noct(10, .semibold)).foregroundColor(NoctTheme.text).lineLimit(1).frame(width: 56)
                            }
                        }
                        if canEdit && ids.count - 1 < r.guestLimit {
                            Button(action: { showGuests = true }) {
                                VStack(spacing: 4) {
                                    Image(systemName: "plus").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                                        .frame(width: 40, height: 40).background(TonightStyle.grad, in: Circle())
                                    Text("Add").font(.noct(10, .semibold)).foregroundColor(TonightStyle.lilac).frame(width: 56)
                                }
                            }.buttonStyle(.plain)
                        } else if canEdit {
                            Button(action: { showGuests = true }) {
                                VStack(spacing: 4) {
                                    Image(systemName: "pencil").font(.system(size: 14, weight: .bold)).foregroundColor(NoctTheme.text)
                                        .frame(width: 40, height: 40).background(Color.white.opacity(0.08), in: Circle())
                                    Text("Edit").font(.noct(10, .semibold)).foregroundColor(NoctTheme.secondaryText).frame(width: 56)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }
                if canEdit && ids.count == 1 {
                    Text("Add the friends coming with you. It shows in their plans and they join this chat.")
                        .font(.caption2).foregroundColor(NoctTheme.secondaryText)
                }
            }
        }
    }

    @ViewBuilder private var actions: some View {
        if asVenue && r.status == "pending" && r.isUpcoming {
            HStack(spacing: 10) {
                Button(action: { manager.respondToReservation(r, status: "declined") }) {
                    Text("Decline").font(.noct(14, .bold)).foregroundColor(.red)
                        .frame(maxWidth: .infinity).frame(height: 42).background(Color.red.opacity(0.12), in: Capsule())
                }.buttonStyle(.plain)
                Button(action: { manager.respondToReservation(r, status: "accepted"); HapticManager.shared.simpleSuccess() }) {
                    Text("Accept").font(.noct(14, .bold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).frame(height: 42).background(TonightStyle.grad, in: Capsule())
                }.buttonStyle(.plain)
            }
        } else if !asVenue && !isOwner && r.isUpcoming {
            Button(action: {
                if confirmLeave { manager.leaveReservation(r); confirmLeave = false }
                else {
                    withAnimation { confirmLeave = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { withAnimation { confirmLeave = false } }
                }
            }) {
                Text(confirmLeave ? LocalizedStringKey("Tap again to leave") : LocalizedStringKey("I'm not coming"))
                    .font(.noct(13, .bold)).foregroundColor(confirmLeave ? .white : .red)
                    .frame(maxWidth: .infinity).frame(height: 38)
                    .background(confirmLeave ? AnyShapeStyle(Color.red) : AnyShapeStyle(Color.red.opacity(0.1)), in: Capsule())
            }.buttonStyle(.plain)
        } else if r.isActive && r.isUpcoming && (asVenue ? r.status == "accepted" : isOwner) {
            Button(action: {
                if confirmCancel {
                    if asVenue { manager.respondToReservation(r, status: "cancelled") } else { manager.cancelReservation(r) }
                    confirmCancel = false
                } else {
                    withAnimation { confirmCancel = true }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 4) { withAnimation { confirmCancel = false } }
                }
            }) {
                Text(confirmCancel ? LocalizedStringKey("Tap again to cancel") : (asVenue ? LocalizedStringKey("Cancel booking") : LocalizedStringKey("Cancel reservation")))
                    .font(.noct(13, .bold)).foregroundColor(confirmCancel ? .white : .red)
                    .frame(maxWidth: .infinity).frame(height: 38)
                    .background(confirmCancel ? AnyShapeStyle(Color.red) : AnyShapeStyle(Color.red.opacity(0.1)), in: Capsule())
            }.buttonStyle(.plain)
        }
    }
}

// MARK: - Sohbet ekranı
struct ReservationChatView: View {
    @ObservedObject var manager: NoctManager
    let venueId: String
    let resId: String
    let asVenue: Bool
    @StateObject private var store = ResChatStore()
    @State private var text = ""
    @State private var people: [String: User] = [:]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.noctInSheet) private var inSheet
    @FocusState private var focused: Bool

    private var r: NoctReservation? {
        (asVenue ? manager.venueReservations : manager.myReservations).first { $0.id == resId }
    }
    private var myId: String { manager.currentUser?.id ?? "" }
    private var venueImg: String { manager.activeHotspots.first { $0.id == venueId }?.img ?? "" }
    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 0) {
            if let r = r {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ReservationDetailsCard(manager: manager, r: r, asVenue: asVenue, people: people)
                                .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 6)
                            Text(asVenue ? LocalizedStringKey("Messages here go to the guest.") : LocalizedStringKey("Write to the venue here. Their team answers."))
                                .font(.caption2).foregroundColor(NoctTheme.secondaryText).padding(.bottom, 6)
                            let msgs = store.messages
                            ForEach(Array(msgs.enumerated()), id: \.element.id) { i, m in
                                messageRow(msgs, i, m).id(m.id)
                            }
                            Color.clear.frame(height: 8).id("bottom")
                        }
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .defaultScrollAnchor(.bottom)
                    .onChange(of: store.messages.count) { _, _ in
                        withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                    }
                }
                if let err = manager.chatError {
                    Text(err).font(.caption2).foregroundColor(.red).padding(.horizontal).padding(.bottom, 4)
                }
                inputBar(r)
            } else {
                Spacer()
                NoctEmptyState(icon: "fork.knife", title: "Reservation not found", text: nil)
                Spacer()
            }
        }
        .background(NoctTheme.bg)
        .toolbar(.hidden, for: .tabBar)
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .top, spacing: 0) { header }
        .onAppear {
            manager.chatError = nil
            store.start(venueId: venueId, resId: resId)
            manager.markResSeen(resId)
            loadPeople()
        }
        .onDisappear { store.stop() }
        .onChange(of: r?.guestIds ?? []) { _, _ in loadPeople() }
        .onChange(of: r?.lastMessageAt) { _, _ in manager.markResSeen(resId) }
    }

    /// Misafir tarafındaki kişilerin adı ve fotoğrafı (arkadaş olmayanlar için)
    private func loadPeople() {
        guard let r = r else { return }
        let need = r.people.filter { uid in uid != myId && people[uid] == nil && !manager.friends.contains(where: { f in f.id == uid }) }
        let known = Dictionary(uniqueKeysWithValues: manager.friends.filter { r.people.contains($0.id) }.map { ($0.id, $0) })
        people.merge(known) { a, _ in a }
        guard !need.isEmpty else { return }
        Task { let got = await manager.fetchUsers(need); people.merge(got) { a, _ in a } }
    }

    /// Mesajı yazanın fotoğrafı ve adı: mekân mesajlarında mekânın logosu ve adı
    private func sender(_ m: NoctResMessage) -> (img: String, icon: String, name: String) {
        if m.fromVenue {
            let vn = r?.venueName ?? ""
            // Mekân tarafında ekipten kimin yazdığı da görünür
            if asVenue, let n = m.senderName, !n.isEmpty { return (venueImg, "building.2.fill", "\(vn) · \(m.senderId == myId ? String(localized: "You") : n)") }
            return (venueImg, "building.2.fill", vn)
        }
        if m.senderId == myId {
            return (manager.currentUser?.profileImgBase64 ?? "", "person.fill", manager.currentUser?.shownName ?? String(localized: "You"))
        }
        let u = people[m.senderId]
        return (u?.profileImgBase64 ?? "", "person.fill", u?.shownName ?? m.senderName ?? "…")
    }

    private var header: some View {
        HStack(spacing: 10) {
            if !inSheet {
                Button(action: { dismiss() }) {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .bold)).foregroundColor(NoctTheme.text)
                        .frame(width: 40, height: 40).background(NoctTheme.surface, in: Circle())
                }.buttonStyle(.plain)
            }
            ProfileCircle(imgBase64: asVenue ? "" : venueImg, size: 36, fallbackIcon: asVenue ? "person.fill" : "building.2.fill")
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: asVenue ? (r?.contactName ?? r?.username ?? "") : (r?.venueName ?? ""))
                    .font(.noct(16, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                if let r = r {
                    Text(verbatim: r.whenText).font(.noct(11, .semibold)).foregroundColor(TonightStyle.lilac).lineLimit(1)
                }
            }
            Spacer(minLength: inSheet ? 50 : 0)
        }
        .padding(.horizontal, 12).padding(.top, inSheet ? 14 : 6).padding(.bottom, 8)
        .background(NoctTheme.bg.opacity(0.96).ignoresSafeArea(edges: .top))
    }

    @ViewBuilder
    private func messageRow(_ msgs: [NoctResMessage], _ i: Int, _ m: NoctResMessage) -> some View {
        if m.kind == "status" {
            Label(noctResStatusLine(m.text) + " · " + m.timestamp.formatted(date: .omitted, time: .shortened),
                  systemImage: m.text == "accepted" ? "checkmark.circle.fill" : "xmark.circle.fill")
                .font(.noct(12, .bold))
                .foregroundColor(m.text == "accepted" ? .green : NoctTheme.secondaryText)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(NoctTheme.surface, in: Capsule())
                .padding(.vertical, 10)
        } else {
            // Grup sohbeti gibi: fotoğraf · ad: mesaj (aynı kişinin art arda mesajlarında ad bir kez)
            let mine = asVenue ? m.fromVenue : m.senderId == myId
            let prev = i > 0 ? msgs[i - 1] : nil
            let first = prev == nil || prev!.senderId != m.senderId || prev!.kind == "status" || m.timestamp.timeIntervalSince(prev!.timestamp) > 300
            let who = sender(m)
            HStack(alignment: .top, spacing: 10) {
                if first { ProfileCircle(imgBase64: who.img, size: 34, fallbackIcon: who.icon) }
                else { Color.clear.frame(width: 34, height: 1) }
                VStack(alignment: .leading, spacing: 4) {
                    if first {
                        HStack(spacing: 6) {
                            Text(verbatim: who.name).font(.noct(13, .bold))
                                .foregroundColor(m.fromVenue ? TonightStyle.lilac : (mine ? NoctTheme.text : NoctTheme.text))
                                .lineLimit(1)
                            if m.fromVenue {
                                Image(systemName: "building.2.fill").font(.system(size: 9, weight: .bold)).foregroundColor(TonightStyle.lilac)
                            }
                            Text(m.timestamp.formatted(date: .omitted, time: .shortened)).font(.noct(10, .regular)).foregroundColor(NoctTheme.secondaryText)
                        }
                    }
                    Text(noctLinked(m.text))
                        .tint(mine ? .white : TonightStyle.lilac)
                        .font(.noct(15, .regular))
                        .foregroundColor(mine ? .white : NoctTheme.text)
                        .padding(.horizontal, 13).padding(.vertical, 8)
                        .background(mine ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(m.fromVenue ? TonightStyle.lilac.opacity(0.16) : NoctTheme.surface),
                                    in: UnevenRoundedRectangle(topLeadingRadius: first ? 6 : 18, bottomLeadingRadius: 18, bottomTrailingRadius: 18, topTrailingRadius: 18, style: .continuous))
                        .textSelection(.enabled)
                }
                Spacer(minLength: 40)
            }
            .padding(.horizontal, 12).padding(.top, first ? 10 : 3)
        }
    }

    @ViewBuilder
    private func inputBar(_ r: NoctReservation) -> some View {
        if !r.chatOpen {
            Text("This conversation is closed.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText).frame(maxWidth: .infinity).padding()
        } else {
            HStack(alignment: .bottom, spacing: 8) {
                TextField(asVenue ? LocalizedStringKey("Message the guest...") : LocalizedStringKey("Message the venue..."), text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($focused)
                    .foregroundColor(NoctTheme.text)
                    .padding(.vertical, 9).padding(.horizontal, 14)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Button(action: {
                    guard canSend else { return }
                    manager.sendResMessage(r, text: text, asVenue: asVenue)
                    text = ""
                    HapticManager.shared.lightImpact()
                }) {
                    Image(systemName: "arrow.up").font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                        .frame(width: 38, height: 38)
                        .background(canSend ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.12)), in: Circle())
                }.buttonStyle(.plain).disabled(!canSend)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
    }
}

// MARK: - Liste satırı (NoctNoct sohbetleri ve mekânın rezervasyon listesi)
struct ReservationChatRow: View {
    @ObservedObject var manager: NoctManager
    let r: NoctReservation
    let asVenue: Bool

    var body: some View {
        let unread = manager.resUnread(r, asVenue: asVenue)
        let img = asVenue ? "" : (manager.activeHotspots.first { $0.id == r.venueId }?.img ?? "")
        HStack(spacing: 12) {
            ProfileCircle(imgBase64: img, size: 54, fallbackIcon: asVenue ? "person.fill" : "building.2.fill")
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "fork.knife").font(.system(size: 9, weight: .bold)).foregroundColor(.white)
                        .frame(width: 20, height: 20).background(TonightStyle.grad, in: Circle())
                        .overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(verbatim: asVenue ? (r.contactName ?? r.username) : r.venueName)
                        .font(.system(size: 16, weight: unread ? .bold : .semibold)).foregroundColor(NoctTheme.text).lineLimit(1)
                    Text(verbatim: "· \(r.whenText)").font(.caption2).foregroundColor(TonightStyle.lilac).lineLimit(1)
                }
                Text(verbatim: manager.resPreview(r, asVenue: asVenue))
                    .font(.subheadline).fontWeight(unread ? .semibold : .regular)
                    .foregroundColor(unread ? NoctTheme.text : NoctTheme.secondaryText).lineLimit(1)
            }
            Spacer(minLength: 6)
            VStack(alignment: .trailing, spacing: 6) {
                Text(chatTime(r.activityAt)).font(.caption2).foregroundColor(unread ? NoctTheme.accent : NoctTheme.secondaryText)
                if unread { Circle().fill(TonightStyle.grad).frame(width: 10, height: 10) }
                else { ReservationStatusDot(status: r.status) }
            }
        }
        .padding(.horizontal).padding(.vertical, 9)
        .contentShape(Rectangle())
    }
}

struct ReservationStatusDot: View {
    let status: String
    var body: some View {
        Circle().fill(status == "accepted" ? Color.green : (status == "pending" ? Color.orange : Color.gray.opacity(0.5)))
            .frame(width: 8, height: 8).frame(width: 10, height: 10)
    }
}

// MARK: - Rezervasyona arkadaş ekle
struct ReservationGuestsSheet: View {
    @ObservedObject var manager: NoctManager
    let r: NoctReservation
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [String] = []
    @State private var q = ""
    @State private var loaded = false

    private var friends: [User] {
        let t = NoctSearch.fold(q.trimmingCharacters(in: .whitespaces))
        return manager.friends
            .filter { t.isEmpty || NoctSearch.fold($0.shownName).contains(t) || NoctSearch.fold($0.username).contains(t) }
            .sorted { (picked.contains($0.id) ? 0 : 1, $0.shownName) < (picked.contains($1.id) ? 0 : 1, $1.shownName) }
    }

    var body: some View {
        NoctPage(title: "Who's coming?",
                 subtitle: String(localized: "Up to \(r.guestLimit) friends for \(r.partySize) people. They see it in their plans and can write in the chat."),
                 onClose: { dismiss() }) {
            if manager.friends.isEmpty {
                NoctListSection { NoctEmptyState(icon: "person.2", title: "No friends yet", text: "Add friends on Noct first.") }
            } else {
                NoctSearchField(text: $q, prompt: "Search friends")
                NoctListSection {
                    ForEach(Array(friends.enumerated()), id: \.element.id) { i, f in
                        if i > 0 { NoctRowDivider(inset: 64) }
                        let on = picked.contains(f.id)
                        let full = !on && picked.count >= r.guestLimit
                        Button(action: {
                            withAnimation(.spring(response: 0.25)) {
                                if on { picked.removeAll { $0 == f.id } } else if !full { picked.append(f.id) }
                            }
                            HapticManager.shared.lightImpact()
                        }) {
                            HStack(spacing: 12) {
                                ProfileCircle(imgBase64: f.profileImgBase64, size: 42, fallbackIcon: "person.fill")
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: f.shownName).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                    Text(verbatim: "@\(f.username)").font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                                }
                                Spacer()
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText.opacity(full ? 0.25 : 0.6)))
                            }
                            .padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
                            .opacity(full ? 0.5 : 1)
                        }.buttonStyle(.plain)
                    }
                }
                Button(action: {
                    manager.setReservationGuests(r, picked)
                    HapticManager.shared.simpleSuccess()
                    dismiss()
                }) {
                    Text(picked.isEmpty ? LocalizedStringKey("Save") : LocalizedStringKey("Save · \(picked.count)/\(r.guestLimit)"))
                        .font(.noct(16, .bold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).frame(height: 52)
                        .background(TonightStyle.grad, in: Capsule())
                }.buttonStyle(.plain).padding(.top, 4)
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            picked = r.guestIds ?? []
        }
    }
}
