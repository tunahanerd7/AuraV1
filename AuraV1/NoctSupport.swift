import SwiftUI
import PhotosUI
import PDFKit
import Vision
import UniformTypeIdentifiers
import FirebaseFirestore
import CoreLocation

// MARK: - NOCT EKİBİNDEN MESAJLAR
// support/{uid}                → konuşma özeti (okunmamış sayıları)
// support/{uid}/messages/{id}  → mesajlar ("noct" = ekibimiz, "user" = kullanıcı)
// Mekân başvurusunun sonucu, nedeni ve ek belge istekleri buradan gelir. Kullanıcı yanıt yazabilir.

struct SupportMessage: Identifiable, Equatable {
    var id: String
    var from: String          // "noct" / "user"
    var text: String
    var createdAt: Date?
    var claimId: String?
    var action: String?       // "docs" = ek belge istendi
    var isNoct: Bool { from == "noct" }

    init(id: String, data: [String: Any]) {
        self.id = id
        from = data["from"] as? String ?? "noct"
        text = data["text"] as? String ?? ""
        createdAt = (data["createdAt"] as? Timestamp)?.dateValue()
        claimId = data["claimId"] as? String
        action = data["action"] as? String
    }
}

/// Başvuruya eklenecek belge (sıkıştırılmış JPEG)
struct ClaimDocument: Identifiable, Equatable {
    let id = UUID()
    var kind: String
    var jpeg: Data
    var preview: UIImage?
    static func == (a: ClaimDocument, b: ClaimDocument) -> Bool { a.id == b.id }
}

/// Belge türleri (Türkiye öncelikli, dünya geneli için genel adlar)
let noctClaimDocKinds: [(key: String, label: LocalizedStringKey)] = [
    ("tax", "Tax plate (vergi levhası)"),
    ("license", "Business license"),
    ("registry", "Trade registry / activity certificate"),
    ("authorization", "Letter of authorization"),
    ("other", "Other document")
]

// MARK: Belge hazırlama + okunurluk kontrolü
nonisolated enum NoctDocScan {
    /// Fotoğraftaki okunabilir yazı karakteri sayısı (Apple Vision, cihaz üzerinde)
    static func readableCharacters(_ data: Data) async -> Int {
        await withCheckedContinuation { cont in
            DispatchQueue.global(qos: .userInitiated).async {
                guard let src = CGImageSourceCreateWithData(data as CFData, nil),
                      let cg = CGImageSourceCreateImageAtIndex(src, 0, nil) else { cont.resume(returning: 0); return }
                let req = VNRecognizeTextRequest()
                req.recognitionLevel = .accurate
                req.usesLanguageCorrection = false
                req.recognitionLanguages = ["tr-TR", "en-US"]
                do { try VNImageRequestHandler(cgImage: cg, options: [:]).perform([req]) } catch { cont.resume(returning: 0); return }
                let n = (req.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence > 0.4 }
                    .reduce(0) { $0 + $1.string.filter { $0.isLetter || $0.isNumber }.count }
                cont.resume(returning: n)
            }
        }
    }
}

extension NoctManager {
    /// PDF'in ilk 3 sayfasını görüntüye çevirir
    func pdfPages(_ url: URL) -> [UIImage] {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let pdf = PDFDocument(url: url) else { return [] }
        var out: [UIImage] = []
        for i in 0..<min(pdf.pageCount, 3) {
            guard let page = pdf.page(at: i) else { continue }
            let box = page.bounds(for: .mediaBox)
            let scale = 1800 / max(box.width, box.height, 1)
            out.append(page.thumbnail(of: CGSize(width: box.width * scale, height: box.height * scale), for: .mediaBox))
        }
        return out
    }

    /// Belgeyi hazırla: küçült, sıkıştır, okunur mu bak. nil = okunamadı
    func prepareClaimDocument(_ image: UIImage, kind: String) async -> ClaimDocument? {
        guard let jpeg = image.noctJPEG(maxDimension: 1800, maxBytes: 620_000) else { return nil }
        let chars = await NoctDocScan.readableCharacters(jpeg)
        guard chars >= 25 else { return nil }
        return ClaimDocument(kind: kind, jpeg: jpeg, preview: image.noctResized(maxDimension: 300))
    }

    /// Belgeleri başvuruya ekle (başvuru oluşturulurken ya da ekip ek belge istediğinde)
    func uploadClaimDocuments(claimId: String, docs: [ClaimDocument], markProvided: Bool) async -> String? {
        let fs = Firestore.firestore()
        let claimRef = fs.collection("venueClaims").document(claimId)
        let batch = fs.batch()
        for (i, d) in docs.enumerated() {
            batch.setData(["img": d.jpeg.base64EncodedString(), "type": d.kind, "page": i, "createdAt": FieldValue.serverTimestamp()],
                          forDocument: claimRef.collection("docs").document(UUID().uuidString))
        }
        if markProvided { batch.updateData(["needsDocs": false, "docCount": FieldValue.increment(Int64(docs.count))], forDocument: claimRef) }
        do { try await batch.commit(); return nil }
        catch { return String(localized: "Documents not uploaded: \(error.localizedDescription)") }
    }

    // MARK: Mesajlar
    func listenToSupport(uid: String) {
        supportListener?.remove()
        supportListener = Firestore.firestore().collection("support").document(uid).addSnapshotListener { [weak self] snap, _ in
            let n = (snap?.data()?["unreadUser"] as? NSNumber)?.intValue ?? 0
            Task { @MainActor [weak self] in self?.supportUnread = n }
        }
    }

    func sendSupportMessage(_ raw: String) async -> String? {
        guard let me = currentUser else { return String(localized: "Sign in first.") }
        let text = NoctFilter.clean(String(raw.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1000)))
        guard !text.isEmpty else { return nil }
        let fs = Firestore.firestore()
        let thread = fs.collection("support").document(me.id)
        let batch = fs.batch()
        batch.setData(["from": "user", "text": text, "createdAt": FieldValue.serverTimestamp()], forDocument: thread.collection("messages").document())
        batch.setData(["uid": me.id, "username": me.username, "lastAt": FieldValue.serverTimestamp(), "lastFrom": "user",
                       "lastText": String(text.prefix(120)), "unreadAdmin": FieldValue.increment(Int64(1))], forDocument: thread, merge: true)
        do {
            try await batch.commit()
            notify("supportToNoct")
            return nil
        } catch { return String(localized: "Message not sent: \(error.localizedDescription)") }
    }

    func markSupportRead() {
        guard let uid = currentUser?.id, supportUnread > 0 else { return }
        supportUnread = 0
        Firestore.firestore().collection("support").document(uid).setData(["unreadUser": 0], merge: true) { _ in }
    }

    /// Bekleyen başvurumu geri çek (belgeleri de silinir)
    func withdrawClaim(_ c: VenueClaim) {
        let ref = Firestore.firestore().collection("venueClaims").document(c.id)
        myClaims.removeAll { $0.id == c.id }
        Task {
            if let s = try? await ref.collection("docs").getDocuments() { for d in s.documents { try? await d.reference.delete() } }
            try? await ref.delete()
        }
    }
}

// MARK: - Belge seçici (fotoğraf / PDF)
struct ClaimDocsPicker: View {
    @ObservedObject var manager: NoctManager
    @Binding var docs: [ClaimDocument]
    @State private var kind = "tax"
    @State private var photoItem: PhotosPickerItem?
    @State private var showPDF = false
    @State private var showCamera = false
    @State private var working = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Add at least one document that shows your link to the venue. In Türkiye: tax plate (vergi levhası), business license or activity certificate. If you work there, a letter of authorization from the owner works too.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
            NoctFlowLayout {
                ForEach(noctClaimDocKinds, id: \.key) { k in
                    Button(action: { kind = k.key }) {
                        Text(k.label).font(.noct(13, .semibold))
                            .foregroundColor(kind == k.key ? .white : NoctTheme.text)
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(kind == k.key ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            if !docs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(docs) { d in
                            ZStack(alignment: .topTrailing) {
                                Group {
                                    if let p = d.preview { Image(uiImage: p).resizable().scaledToFill() } else { Color.white.opacity(0.1) }
                                }
                                .frame(width: 84, height: 108).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                Button(action: { docs.removeAll { $0.id == d.id } }) {
                                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                                        .frame(width: 22, height: 22).background(Color.black.opacity(0.6), in: Circle())
                                }.buttonStyle(.plain).padding(4)
                            }
                        }
                    }
                }
            }
            HStack(spacing: 8) {
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label("Photo", systemImage: "photo.fill").font(.noct(14, .bold)).frame(maxWidth: .infinity).frame(height: 44)
                        .background(Color.white.opacity(0.08), in: Capsule()).foregroundColor(NoctTheme.text)
                }.buttonStyle(.plain)
                Button(action: { showPDF = true }) {
                    Label("PDF", systemImage: "doc.richtext.fill").font(.noct(14, .bold)).frame(maxWidth: .infinity).frame(height: 44)
                        .background(Color.white.opacity(0.08), in: Capsule()).foregroundColor(NoctTheme.text)
                }.buttonStyle(.plain)
            }
            .disabled(working || docs.count >= 6).opacity(docs.count >= 6 ? 0.5 : 1)
            if working { HStack(spacing: 8) { ProgressView(); Text("Checking the document…").font(.caption).foregroundColor(NoctTheme.secondaryText) } }
            if let e = error { Text(e).font(.caption).foregroundColor(.red).fixedSize(horizontal: false, vertical: true) }
            Text("Make sure the text is sharp and readable: flat surface, good light, no glare. Only our team sees your documents, and they're deleted after review.")
                .font(.caption2).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: photoItem) { _, item in
            guard let item = item else { return }
            photoItem = nil
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d) { await add([ui]) }
            }
        }
        .fileImporter(isPresented: $showPDF, allowedContentTypes: [.pdf]) { result in
            if case .success(let url) = result {
                let pages = manager.pdfPages(url)
                if pages.isEmpty { error = String(localized: "This PDF couldn't be opened.") } else { Task { await add(pages) } }
            }
        }
    }

    private func add(_ images: [UIImage]) async {
        working = true; error = nil
        var unreadable = 0
        for img in images.prefix(6 - docs.count) {
            if let d = await manager.prepareClaimDocument(img, kind: kind) { docs.append(d) } else { unreadable += 1 }
        }
        working = false
        if unreadable > 0 {
            error = String(localized: "We couldn't read this document. Take a sharper photo: flat, well lit, the whole page in frame.")
            HapticManager.shared.lightImpact()
        }
    }
}

// MARK: - Ek belge yükle (ekip istediğinde)
struct ClaimExtraDocsSheet: View {
    @ObservedObject var manager: NoctManager
    let claim: VenueClaim
    @Environment(\.dismiss) private var dismiss
    @State private var docs: [ClaimDocument] = []
    @State private var sending = false
    @State private var error: String?

    var body: some View {
        NoctPage(title: "Add documents", subtitle: claim.venueName, onClose: { dismiss() }) {
            ClaimDocsPicker(manager: manager, docs: $docs)
                .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            if let e = error { Text(e).font(.caption).foregroundColor(.red) }
            Color.clear.frame(height: 70)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: send) {
                HStack(spacing: 8) { if sending { ProgressView().tint(.white) }; Text("Send documents").font(.noct(16, .heavy)) }
                    .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 54)
                    .background(docs.isEmpty ? AnyShapeStyle(Color.white.opacity(0.1)) : AnyShapeStyle(TonightStyle.grad), in: Capsule())
            }
            .buttonStyle(.plain).disabled(docs.isEmpty || sending)
            .padding(.horizontal).padding(.bottom, 6)
        }
    }

    private func send() {
        sending = true
        Task {
            error = await manager.uploadClaimDocuments(claimId: claim.id, docs: docs, markProvided: true)
            if error == nil {
                _ = await manager.sendSupportMessage(String(localized: "I added new documents for \(claim.venueName)."))
                HapticManager.shared.simpleSuccess(); dismiss()
            }
            sending = false
        }
    }
}

// MARK: - Ayarlar → Noct'tan mesajlar
struct NoctInboxView: View {
    @ObservedObject var manager: NoctManager
    @State private var messages: [SupportMessage] = []
    @State private var listener: ListenerRegistration?
    @State private var draft = ""
    @State private var sending = false
    @State private var error: String?
    @State private var docsFor: VenueClaim?
    @State private var inviteMessage: String?

    private var openClaims: [VenueClaim] {
        manager.myClaims.filter { $0.status == "pending" || ($0.reviewedAt ?? $0.createdAt) > Date().addingTimeInterval(-14 * 86400) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Messages from Noct").font(.noct(28, .black)).foregroundColor(NoctTheme.text)
                        Text("Our team writes here about your venue and artist requests. You can reply anytime.")
                            .font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                    }.padding(.top, 8)

                    // Ekip davetleri
                    if !manager.venueInvites.isEmpty {
                        NoctListSection(title: "TEAM INVITES") {
                            ForEach(manager.venueInvites) { biz in
                                let role = manager.currentUser.flatMap { biz.invitedRole(of: $0.id) } ?? .staff
                                HStack(spacing: 12) {
                                    ProfileCircle(imgBase64: biz.logoBase64, size: 40, fallbackIcon: "building.2.fill")
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(biz.name).bold().foregroundColor(NoctTheme.text)
                                        Text("Invited you as \(role.title)").font(.caption).foregroundColor(NoctTheme.secondaryText)
                                    }
                                    Spacer()
                                    Button("Decline") { Task { inviteMessage = await manager.declineTeamInvite(biz) } }
                                        .font(.caption).foregroundColor(NoctTheme.secondaryText).buttonStyle(.borderless)
                                    Button("Join") { Task { inviteMessage = await manager.acceptTeamInvite(biz); if inviteMessage == nil { HapticManager.shared.simpleSuccess() } } }
                                        .font(.caption).bold().padding(.horizontal, 12).padding(.vertical, 6)
                                        .background(TonightStyle.grad, in: Capsule()).foregroundColor(.white).buttonStyle(.borderless)
                                }.padding(12)
                            }
                            if let m = inviteMessage { Text(m).font(.caption).foregroundColor(.red).padding(12) }
                        }
                    }

                    // Başvurularım
                    if !openClaims.isEmpty {
                        NoctListSection(title: "MY VENUE REQUESTS") {
                            ForEach(Array(openClaims.enumerated()), id: \.element.id) { i, c in
                                claimRow(c)
                                if i < openClaims.count - 1 { NoctRowDivider(inset: 56) }
                            }
                        }
                    }

                    // Mesajlar
                    VStack(alignment: .leading, spacing: 10) {
                        Text("CONVERSATION").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                        if messages.isEmpty {
                            NoctEmptyState(icon: "bubble.left.and.bubble.right.fill", title: "No messages yet",
                                           text: "When our team reviews a request, the result and the reason appear here.")
                        }
                        ForEach(messages) { m in bubble(m).id(m.id) }
                    }
                    Color.clear.frame(height: 80).id("bottom")
                }
                .padding(.horizontal)
            }
            .onChange(of: messages.count) { _, _ in withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
        }
        .scrollDismissesKeyboard(.interactively)
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) { composer }
        .sheet(item: $docsFor) { it in NoctSheetWrap { ClaimExtraDocsSheet(manager: manager, claim: it) } }
        .onAppear(perform: listen)
        .onDisappear { listener?.remove(); listener = nil; manager.markSupportRead() }
    }

    private func listen() {
        guard let uid = manager.currentUser?.id, listener == nil else { return }
        listener = Firestore.firestore().collection("support").document(uid).collection("messages")
            .order(by: "createdAt").limit(toLast: 200)
            .addSnapshotListener { snap, _ in
                let list = (snap?.documents ?? []).map { SupportMessage(id: $0.documentID, data: $0.data()) }
                Task { @MainActor in messages = list; manager.markSupportRead() }
            }
    }

    private func claimRow(_ c: VenueClaim) -> some View {
        HStack(spacing: 12) {
            Image(systemName: c.status == "approved" ? "checkmark.seal.fill" : (c.status == "rejected" ? "xmark.seal.fill" : (c.needsDocs == true ? "doc.badge.plus" : "hourglass")))
                .font(.title3).frame(width: 30)
                .foregroundColor(c.status == "approved" ? .green : (c.status == "rejected" ? .red : .orange))
            VStack(alignment: .leading, spacing: 2) {
                Text(c.venueName).bold().foregroundColor(NoctTheme.text)
                Text(statusText(c)).font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
            if c.status == "pending" && c.needsDocs == true {
                Button("Add documents") { docsFor = c }
                    .font(.caption).bold().padding(.horizontal, 12).padding(.vertical, 7)
                    .background(TonightStyle.grad, in: Capsule()).foregroundColor(.white).buttonStyle(.borderless)
            } else if c.status == "pending" {
                Button("Withdraw") { manager.withdrawClaim(c) }
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).buttonStyle(.borderless)
            }
        }.padding(12)
    }

    private func statusText(_ c: VenueClaim) -> String {
        switch c.status {
        case "approved": return String(localized: "Approved · you're the \(c.roleValue.title).")
        case "rejected": return (c.adminNote ?? "").isEmpty ? String(localized: "Not approved") : String(localized: "Not approved · \(c.adminNote ?? "")")
        default: return c.needsDocs == true ? String(localized: "Our team needs more documents") : String(localized: "\(c.roleValue.title) request · waiting for review")
        }
    }

    private func bubble(_ m: SupportMessage) -> some View {
        HStack {
            if !m.isNoct { Spacer(minLength: 40) }
            VStack(alignment: m.isNoct ? .leading : .trailing, spacing: 6) {
                if m.isNoct {
                    Label("Noct team", systemImage: "checkmark.seal.fill").font(.caption2.bold()).foregroundColor(TonightStyle.lilac)
                }
                Text(m.text).font(.subheadline).foregroundColor(NoctTheme.text).fixedSize(horizontal: false, vertical: true)
                if m.action == "docs", let cid = m.claimId, let c = manager.myClaims.first(where: { $0.id == cid }), c.status == "pending" {
                    Button(action: { docsFor = c }) {
                        Label("Add documents", systemImage: "doc.badge.plus").font(.caption.bold()).foregroundColor(.white)
                            .padding(.horizontal, 12).frame(height: 32).background(TonightStyle.grad, in: Capsule())
                    }.buttonStyle(.plain)
                }
                if let d = m.createdAt { Text(d.formatted(date: .abbreviated, time: .shortened)).font(.caption2).foregroundColor(NoctTheme.secondaryText) }
            }
            .padding(12)
            .background(m.isNoct ? AnyShapeStyle(NoctTheme.surface) : AnyShapeStyle(TonightStyle.lilac.opacity(0.22)),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            if m.isNoct { Spacer(minLength: 40) }
        }
    }

    private var composer: some View {
        VStack(spacing: 4) {
            if let e = error { Text(e).font(.caption).foregroundColor(.red) }
            HStack(spacing: 8) {
                TextField("Write to the Noct team…", text: $draft, axis: .vertical).lineLimit(1...4)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .foregroundColor(NoctTheme.text)
                Button(action: send) {
                    Image(systemName: sending ? "ellipsis" : "arrow.up").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                        .frame(width: 40, height: 40).background(TonightStyle.grad, in: Circle())
                }.buttonStyle(.plain).disabled(draft.trimmingCharacters(in: .whitespaces).isEmpty || sending)
            }
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(NoctTheme.bg.opacity(0.95).ignoresSafeArea())
    }

    private func send() {
        let t = draft; sending = true; error = nil
        Task {
            error = await manager.sendSupportMessage(t)
            if error == nil { draft = "" }
            sending = false
        }
    }
}

// MARK: - Ayarlar → İşletme (mekân profili, ekip, mekânı kapat)
struct VenueSettingsView: View {
    @ObservedObject var manager: NoctManager
    let bizId: String
    @Environment(\.dismiss) private var dismiss
    @State private var showEdit = false
    @State private var showTeam = false
    @State private var confirmClose = false
    @State private var closeError: String?

    private var biz: BusinessProfile? { manager.currentUser?.ownedBusinesses.first { $0.id == bizId } }
    private var role: VenueRole { manager.myRole(in: bizId) ?? .staff }
    private var isOwner: Bool { biz?.isMainOwner(manager.currentUser?.id ?? "") == true }

    var body: some View {
        ScrollView {
            if let b = biz {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) {
                        ProfileCircle(imgBase64: b.logoBase64, size: 64, fallbackIcon: "building.2.fill")
                            .padding(3).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2.5))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(b.name).font(.noct(24, .black)).foregroundColor(NoctTheme.text).lineLimit(2)
                            Text(isOwner ? String(localized: "You're the owner") : String(localized: "You're on the team · \(role.title)"))
                                .font(.subheadline).foregroundColor(TonightStyle.lilac)
                        }
                    }.padding(.top, 8)

                    NoctListSection(title: "VENUE PROFILE") {
                        if role.canEditProfile {
                            Button(action: { showEdit = true }) {
                                SettingsRow(icon: "pencil", tint: .purple, title: "Edit venue profile", value: String(localized: "Name, photos, address, hours"))
                            }.buttonStyle(.plain)
                            NoctRowDivider(inset: 56)
                        }
                        Button(action: { showTeam = true }) {
                            SettingsRow(icon: "person.3.fill", tint: .blue, title: "Team", value: "\(1 + b.team.count)")
                        }.buttonStyle(.plain)
                        if role.canManageEvents {
                            NoctRowDivider(inset: 56)
                            NavigationLink(destination: BrandCollabsView(manager: manager, scope: .venue(bizId))) {
                                let n = BrandStore.shared.incoming("target").filter { $0.venueId == bizId }.count
                                SettingsRow(icon: "seal.fill", tint: .orange, title: "Brand partnerships",
                                            value: n > 0 ? String(localized: "\(n) waiting") : "", alert: n > 0)
                            }.buttonStyle(.plain)
                        }
                    }

                    // Mekânı kapat (sadece ana sahip) / ekipten ayrıl
                    NoctListSection(title: "DANGER ZONE", footer: isOwner
                        ? (b.isPublic ? "The place stays on the map; events there go back to Noct for approval."
                                      : "The venue page, events, photos and team are deleted for good. This can't be undone.")
                        : "You lose access to this venue's dashboard. The venue stays on Noct.") {
                        Button(action: { confirmClose = true }) {
                            SettingsRow(icon: isOwner && !b.isPublic ? "xmark.octagon.fill" : "rectangle.portrait.and.arrow.right", tint: .red,
                                        title: isOwner ? (b.isPublic ? "Stop managing this place" : "Close venue and remove from Noct") : "Leave this venue's team",
                                        chevron: false, destructive: true)
                        }.buttonStyle(.plain)
                    }
                    if let e = closeError { Text(e).font(.caption).foregroundColor(.red).padding(.horizontal, 4) }
                }
                .padding(.horizontal).padding(.bottom, 40)
                .confirmationDialog(isOwner ? (b.isPublic ? String(localized: "Stop managing \(b.name)?") : String(localized: "Close \(b.name)?"))
                                            : String(localized: "Leave \(b.name)?"), isPresented: $confirmClose, titleVisibility: .visible) {
                    Button(isOwner ? (b.isPublic ? String(localized: "Stop managing") : String(localized: "Close for good")) : String(localized: "Leave"), role: .destructive) {
                        Task {
                            if isOwner { closeError = await manager.closeVenue(bizId: bizId) }
                            else { closeError = await manager.leaveVenue(bizId: bizId) }
                            if closeError == nil { dismiss() }
                        }
                    }
                    Button("Cancel", role: .cancel) {}
                }
                .sheet(isPresented: $showEdit) { NoctSheetWrap { VenueEditSheet(manager: manager, biz: b) } }
                .sheet(isPresented: $showTeam) { NoctSheetWrap { TeamSheet(manager: manager, bizId: bizId) } }
            } else {
                NoctEmptyState(icon: "building.2", title: "Venue not found").padding(.top, 60)
            }
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Kişisel bilgiler → Kullanıcı adını değiştir
struct UsernameChangeView: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var status: UsernameStatus = .current
    @State private var saving = false
    @State private var error: String?

    private var color: Color {
        switch status { case .available: return .green; case .taken, .invalid: return .red; default: return NoctTheme.secondaryText }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Username").font(.noct(28, .black)).foregroundColor(NoctTheme.text)
                    Text("Friends find you by this name. If you change it, your old name becomes free for others.")
                        .font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                }.padding(.top, 8)
                HStack(spacing: 6) {
                    Text("@").font(.noct(20, .heavy)).foregroundColor(TonightStyle.lilac)
                    TextField("username", text: $username).font(.noct(20, .heavy))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().foregroundColor(NoctTheme.text)
                    if status == .checking { ProgressView() }
                    else if status == .available { Image(systemName: "checkmark.circle.fill").foregroundColor(.green) }
                    else if status == .taken || status == .invalid { Image(systemName: "xmark.circle.fill").foregroundColor(.red) }
                }
                .padding(16).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                Text(status.message ?? (status == .current ? String(localized: "This is your current username.") : " "))
                    .font(.caption).foregroundColor(color).padding(.horizontal, 4)
                if let e = error { Text(e).font(.caption).foregroundColor(.red).padding(.horizontal, 4) }
                Text("3-20 characters: letters, numbers, _ and . only").font(.caption2).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            }
            .padding(.horizontal).padding(.bottom, 40)
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                HStack(spacing: 8) { if saving { ProgressView().tint(.white) }; Text("Save").font(.noct(16, .heavy)) }
                    .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 54)
                    .background(status == .available ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
            }
            .buttonStyle(.plain).disabled(status != .available || saving)
            .padding(.horizontal).padding(.bottom, 6)
        }
        .onAppear { if username.isEmpty { username = manager.currentUser?.username ?? "" } }
        .task(id: username) {
            let candidate = username
            guard !candidate.isEmpty else { status = .empty; return }
            status = .checking
            try? await Task.sleep(nanoseconds: 450_000_000)
            if Task.isCancelled { return }
            let s = await manager.checkUsername(candidate)
            if !Task.isCancelled && candidate == username { status = s }
        }
    }

    private func save() {
        saving = true; error = nil
        Task {
            error = await manager.changeUsername(to: username)
            saving = false
            if error == nil { HapticManager.shared.simpleSuccess(); dismiss() }
        }
    }
}

// MARK: - ŞİFRE DEĞİŞTİR (sadece e-posta ile giriş yapan hesaplar)
// Mevcut şifre → yeni şifre. Kurallar yazarken işaretlenir; hepsi tamamlanınca buton açılır.
struct PasswordChangeView: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var current = ""
    @State private var new = ""
    @State private var showCurrent = false
    @State private var showNew = false
    @State private var saving = false
    @State private var wrongCurrent = false
    @State private var error: String?
    @State private var resetInfo: String?
    @State private var done = false

    private var longEnough: Bool { new.count >= 8 }
    private var lettersAndNumbers: Bool { new.rangeOfCharacter(from: .letters) != nil && new.rangeOfCharacter(from: .decimalDigits) != nil }
    private var different: Bool { !new.isEmpty && new != current }
    private var canSave: Bool { !saving && !current.isEmpty && longEnough && lettersAndNumbers && different }

    var body: some View {
        ScrollView {
            if done { success } else { form }
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: { done ? dismiss() : save() }) {
                HStack(spacing: 8) {
                    if saving { ProgressView().tint(.white) }
                    Text(done ? LocalizedStringKey("Done") : LocalizedStringKey("Change password")).font(.noct(16, .heavy))
                }
                .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 54)
                .background(done || canSave ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
            }
            .buttonStyle(.plain).disabled(!done && !canSave)
            .padding(.horizontal).padding(.bottom, 6)
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Password").font(.noct(28, .black)).foregroundColor(NoctTheme.text)
                Text("Enter your current password, then choose a new one.")
                    .font(.subheadline).foregroundColor(NoctTheme.secondaryText)
            }.padding(.top, 8)

            field("Current password", text: $current, shown: $showCurrent, content: .password, error: wrongCurrent)
                .onChange(of: current) { _, _ in wrongCurrent = false; error = nil }
            if wrongCurrent {
                Text("Current password is incorrect.").font(.caption).foregroundColor(.red).padding(.horizontal, 4)
            }
            Button(action: sendReset) {
                Text("Forgot your current password?").font(.caption.bold()).foregroundColor(TonightStyle.lilac)
            }.buttonStyle(.plain).padding(.horizontal, 4)
            if let r = resetInfo { Text(r).font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4) }

            field("New password", text: $new, shown: $showNew, content: .newPassword, error: false)
                .padding(.top, 6)
                .onChange(of: new) { _, _ in error = nil }
            VStack(alignment: .leading, spacing: 6) {
                rule("At least 8 characters", ok: longEnough)
                rule("Letters and numbers", ok: lettersAndNumbers)
                rule("Different from your current password", ok: different && !current.isEmpty)
            }.padding(.horizontal, 4)

            if let e = error { Text(e).font(.caption).foregroundColor(.red).padding(.horizontal, 4) }
        }
        .padding(.horizontal).padding(.bottom, 40)
        .disabled(saving)
    }

    private var success: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle.fill").font(.system(size: 64)).foregroundStyle(TonightStyle.grad)
            Text("Password changed").font(.noct(24, .black)).foregroundColor(NoctTheme.text)
            Text("Next time you log in, use your new password.")
                .font(.subheadline).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.top, 80).padding(.horizontal)
    }

    private func field(_ prompt: LocalizedStringKey, text: Binding<String>, shown: Binding<Bool>, content: UITextContentType, error: Bool) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "lock.fill").font(.system(size: 14, weight: .semibold)).foregroundColor(TonightStyle.lilac).frame(width: 20)
            Group {
                if shown.wrappedValue { TextField(prompt, text: text) } else { SecureField(prompt, text: text) }
            }
            .textContentType(content).textInputAutocapitalization(.never).autocorrectionDisabled()
            .foregroundColor(NoctTheme.text)
            Button(action: { shown.wrappedValue.toggle() }) {
                Image(systemName: shown.wrappedValue ? "eye.slash" : "eye").foregroundColor(NoctTheme.secondaryText)
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(shown.wrappedValue ? Text("Hide password") : Text("Show password"))
        }
        .padding(.leading, 14).padding(.trailing, 4)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(error ? Color.red.opacity(0.8) : .clear, lineWidth: 1.5))
    }

    private func rule(_ t: LocalizedStringKey, ok: Bool) -> some View {
        Label { Text(t) } icon: { Image(systemName: ok ? "checkmark.circle.fill" : "circle") }
            .font(.caption).foregroundColor(ok ? .green : NoctTheme.secondaryText)
    }

    private func save() {
        saving = true; error = nil; wrongCurrent = false
        Task {
            let result = await manager.changePassword(current: current, new: new)
            saving = false
            switch result {
            case .changed:
                current = ""; new = ""
                HapticManager.shared.simpleSuccess()
                withAnimation(.easeOut(duration: 0.25)) { done = true }
            case .wrongCurrent:
                wrongCurrent = true
            case .failed(let m):
                error = m
            }
        }
    }

    private func sendReset() {
        let email = manager.accountEmail
        Task {
            if let e = await manager.sendPasswordReset(email: email) { resetInfo = e }
            else { resetInfo = String(localized: "Reset link sent to \(email).") }
        }
    }
}

// MARK: - MEKÂN ADRESİ: değişiklik Noct onayına gider (kanıt belgesiyle)
// venueChanges/{id}       → istek (eski / yeni adres, konum, not, durum)
// venueChanges/{id}/docs  → kanıt belgeleri (sadece isteyen ve Noct ekibi görür, karar sonrası silinir)
struct VenueChangeRequest: Identifiable {
    var id: String
    var bizId: String
    var newAddress: String
    var status: String
    var createdAt: Date?
    init(id: String, data: [String: Any]) {
        self.id = id
        bizId = data["bizId"] as? String ?? ""
        newAddress = data["newAddress"] as? String ?? ""
        status = data["status"] as? String ?? "pending"
        createdAt = (data["createdAt"] as? Timestamp)?.dateValue()
    }
}

extension NoctManager {
    /// Bu mekân için bekleyen adres değişikliğim
    func pendingAddressChange(bizId: String) async -> VenueChangeRequest? {
        guard let uid = currentUser?.id else { return nil }
        let s = try? await Firestore.firestore().collection("venueChanges")
            .whereField("userId", isEqualTo: uid).whereField("bizId", isEqualTo: bizId).whereField("status", isEqualTo: "pending")
            .limit(to: 1).getDocuments()
        return s?.documents.first.map { VenueChangeRequest(id: $0.documentID, data: $0.data()) }
    }

    func submitAddressChange(biz: BusinessProfile, address: String, coordinate: CLLocationCoordinate2D, note: String, docs: [ClaimDocument]) async -> String? {
        guard let me = currentUser else { return String(localized: "Sign in first.") }
        guard (myRole(in: biz.id)?.rank ?? 0) >= 3 else { return String(localized: "Only the owner or a manager can change the address.") }
        guard !docs.isEmpty else { return String(localized: "Add at least one document.") }
        let fs = Firestore.firestore()
        let ref = fs.collection("venueChanges").document()
        let batch = fs.batch()
        batch.setData([
            "id": ref.documentID, "kind": "address", "bizId": biz.id, "venueName": biz.name,
            "userId": me.id, "username": me.username,
            "oldAddress": biz.details.address, "newAddress": String(address.prefix(200)),
            "lat": coordinate.latitude, "lon": coordinate.longitude,
            "note": String(NoctFilter.clean(note.trimmingCharacters(in: .whitespacesAndNewlines)).prefix(500)),
            "status": "pending", "docCount": docs.count, "createdAt": FieldValue.serverTimestamp()
        ], forDocument: ref)
        for (i, d) in docs.enumerated() {
            batch.setData(["img": d.jpeg.base64EncodedString(), "type": d.kind, "page": i, "createdAt": FieldValue.serverTimestamp()],
                          forDocument: ref.collection("docs").document(UUID().uuidString))
        }
        do {
            try await batch.commit()
            notify("adminAddressChange", ref: ["id": ref.documentID])
            return nil
        } catch { return String(localized: "Request not sent: \(error.localizedDescription)") }
    }
}

/// Mekân profilinde adres: kayıtlı adres görünür, değişiklik onaya gider
struct VenueAddressCard: View {
    @ObservedObject var manager: NoctManager
    let biz: BusinessProfile
    @State private var pending: VenueChangeRequest?
    @State private var showChange = false
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "mappin.and.ellipse").font(.system(size: 14, weight: .semibold)).foregroundColor(TonightStyle.lilac).frame(width: 20).padding(.top, 2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(biz.details.address.isEmpty ? String(localized: "No address yet") : biz.details.address)
                        .font(.noct(15, .semibold)).foregroundColor(biz.details.address.isEmpty ? NoctTheme.secondaryText : NoctTheme.text)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Verified by Noct · shown on the map").font(.caption2).foregroundColor(.green)
                }
                Spacer(minLength: 0)
                Button(action: {
                    if let u = URL(string: "https://maps.apple.com/?ll=\(biz.coordinateLat),\(biz.coordinateLon)&q=\(biz.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")") { openURL(u) }
                }) {
                    Image(systemName: "map.fill").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                        .frame(width: 32, height: 32).background(Color.white.opacity(0.1), in: Circle())
                }.buttonStyle(.plain)
            }
            if let p = pending {
                Label("Address change waiting for Noct's review: \(p.newAddress)", systemImage: "hourglass")
                    .font(.caption).foregroundColor(.orange).fixedSize(horizontal: false, vertical: true)
            } else if (manager.myRole(in: biz.id)?.rank ?? 0) >= 3 {
                Button(action: { showChange = true }) {
                    Label(biz.details.address.isEmpty ? "Add the address" : "Request an address change", systemImage: "arrow.triangle.2.circlepath")
                        .font(.noct(13, .bold)).foregroundColor(TonightStyle.lilac)
                }.buttonStyle(.plain)
            }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .task { pending = await manager.pendingAddressChange(bizId: biz.id) }
        .sheet(isPresented: $showChange, onDismiss: { Task { pending = await manager.pendingAddressChange(bizId: biz.id) } }) { NoctSheetWrap {
            AddressChangeSheet(manager: manager, biz: biz)
        } }
    }
}

struct AddressChangeSheet: View {
    @ObservedObject var manager: NoctManager
    let biz: BusinessProfile
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var coord: CLLocationCoordinate2D?
    @State private var verified = false
    @State private var note = ""
    @State private var docs: [ClaimDocument] = []
    @State private var sending = false
    @State private var error: String?

    private var ok: Bool { verified && coord != nil && !docs.isEmpty && !sending && address != biz.details.address }

    var body: some View {
        NoctPage(title: "New address", subtitle: biz.name, onClose: { dismiss() }) {
            Text("To keep the map right for everyone, our team checks every address change. Pick the new address from the list and add a document that shows it (tax plate, license, rental contract or a utility bill).")
                .font(.subheadline).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                Text("NEW ADDRESS").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                NoctAddressField(address: $address, coordinate: $coord, verified: $verified)
                NoctField(prompt: "Note for our team (optional), e.g. we moved in June", text: $note, multiline: true)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("PROOF").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                ClaimDocsPicker(manager: manager, docs: $docs)
                    .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            if let e = error { Text(e).font(.caption).foregroundColor(.red) }
            Color.clear.frame(height: 70)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: send) {
                HStack(spacing: 8) { if sending { ProgressView().tint(.white) }; Text("Send for review").font(.noct(16, .heavy)) }
                    .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 54)
                    .background(ok ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
            }
            .buttonStyle(.plain).disabled(!ok)
            .padding(.horizontal).padding(.bottom, 6)
        }
    }

    private func send() {
        guard let c = coord else { return }
        sending = true; error = nil
        Task {
            error = await manager.submitAddressChange(biz: biz, address: address, coordinate: c, note: note, docs: docs)
            sending = false
            if error == nil { HapticManager.shared.simpleSuccess(); dismiss() }
        }
    }
}
