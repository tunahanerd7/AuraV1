import SwiftUI
import PhotosUI
import FirebaseFirestore

// MARK: - BAŞVURU: sanatçı / organizatör / menajer (türe göre değişen sayfa)
struct CreatorApplySheet: View {
    @Environment(\.noctInSheet) private var noctInSheet
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var group: String? = nil          // artist / organizer / manager
    @State private var name = ""
    @State private var kind = "dj"
    @State private var genres: [String] = []
    @State private var city = ""
    @State private var instagram = ""
    @State private var mainLink = ""
    @State private var followers = ""
    @State private var extraLink = ""
    @State private var roster = ""
    @State private var sector = ""
    @State private var sectorChosen = false
    @State private var showSectors = false
    @State private var ownBrand = false
    @State private var brandLogo = ""
    @State private var logoBg = "light"
    @State private var logoShape = "round"
    @State private var tagline = ""
    @State private var about = ""
    @State private var cover = ""
    @State private var coverItem: PhotosPickerItem?
    @State private var role = ""
    @State private var contact = ""
    @State private var note = ""
    @State private var code = CreatorClaim.newCode()
    @State private var sending = false
    @State private var error: String?
    @State private var sent = false

    private let musicKinds: Set<String> = ["dj", "band", "singer", "musician", "producer"]
    private var isInfluencer: Bool { group == "artist" && kind == "influencer" }
    private var isMusic: Bool { group == "artist" && musicKinds.contains(kind) }

    private var canSend: Bool {
        guard let g = group, !sending else { return false }
        let n = !name.trimmingCharacters(in: .whitespaces).isEmpty, ig = !instagram.trimmingCharacters(in: .whitespaces).isEmpty
        switch g {
        case "artist": return n && ig && (isInfluencer ? !followers.isEmpty : !mainLink.isEmpty)
        case "organizer": return n && ig && !mainLink.isEmpty
        case "brand": return n && ig && !mainLink.isEmpty && sectorChosen && !brandLogo.isEmpty && !role.isEmpty
            && !contact.trimmingCharacters(in: .whitespaces).isEmpty
        default: return n && ig && !roster.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                NoctFormBackground()
                if let p = manager.pendingCreatorClaim, !sent, approvedGroup == nil { pendingView(p) }
                else if sent { sentView }
                else { form }
            }
            .toolbar(.hidden, for: .navigationBar)
        }
        .task { await manager.loadMyCreatorClaims() }

    }

    // MARK: Gönderildi / bekliyor
    private var sentView: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.seal.fill").font(.system(size: 64)).foregroundStyle(TonightStyle.grad)
            Text("Application sent").font(.noct(26, .black)).foregroundColor(NoctTheme.text)
            Text(group == "brand" ? "We'll check that you work for this brand and write to you in Messages from Noct." : "We check your Instagram and links, usually within a day. You'll get a notification.")
                .font(.subheadline).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center).padding(.horizontal, 30)
            bigButton("Done", filled: true) { dismiss() }.padding(.horizontal, 30).padding(.top, 10)
        }
    }

    private func pendingView(_ p: CreatorClaim) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "hourglass").font(.system(size: 52, weight: .bold)).foregroundStyle(TonightStyle.grad)
            Text("Your application is being reviewed").font(.noct(24, .black)).foregroundColor(NoctTheme.text).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Image(systemName: NoctCreator(ownerId: "", name: "", kind: p.kind).kindIcon)
                Text(verbatim: "\(p.name) · @\(p.instagram.replacingOccurrences(of: "@", with: ""))")
            }.font(.subheadline.bold()).foregroundColor(TonightStyle.lilac)
            Text("You'll get a notification when it's reviewed.").font(.caption).foregroundColor(NoctTheme.secondaryText)
            bigButton("Close", filled: true) { dismiss() }.padding(.horizontal, 30).padding(.top, 10)
            Button("Withdraw application", role: .destructive) { manager.withdrawCreatorClaim(p) }.font(.caption.bold())
        }.padding()
    }

    // MARK: Form
    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(approvedGroup != nil ? LocalizedStringKey("Your profiles") : LocalizedStringKey("Apply for a profile")).font(.noct(30, .black)).foregroundColor(NoctTheme.text)
                        Text(approvedGroup != nil ? LocalizedStringKey("Your profile is approved. You can also open a brand profile.")
                             : LocalizedStringKey("Verified profiles get the blue tick and can work with venues on Noct.")).font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                    }
                    Spacer()
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                            .frame(width: 36, height: 36).background(.ultraThinMaterial, in: Circle())
                    }.buttonStyle(.plain).opacity(noctInSheet ? 0 : 1).disabled(noctInSheet)
                }.padding(.top, 18)

                if let last = manager.myCreatorClaims.first(where: { $0.status == "rejected" }) {
                    Label(last.rejectReason.map { String(localized: "Last application declined: \($0)") } ?? String(localized: "Last application declined"), systemImage: "xmark.circle")
                        .font(.caption).foregroundColor(.red)
                }

                VStack(spacing: 10) {
                    typeCard("artist", "music.mic", "Artist, instructor or athlete", "DJ, band, comedian, dancer, yoga or pilates instructor, run coach, athlete… People come to see you.")
                    typeCard("organizer", "flag.2.crossed.fill", "Organizer", "You put on parties, concerts, festivals or event series.")
                    typeCard("manager", "person.badge.key.fill", "Artist manager", "You represent artists and handle their bookings, profile and partners.")
                    typeCard("brand", "seal.fill", "Brand", "Your brand wants to sponsor venues, artists, events or series on Noct.")
                }

                if let g = group {
                    switch g {
                    case "artist": artistForm
                    case "organizer": organizerForm
                    case "brand": brandForm
                    default: managerForm
                    }
                    if let e = error { Text(verbatim: e).font(.caption).foregroundColor(.red) }
                    bigButton(sending ? "Sending…" : "Send application", filled: true, action: send).disabled(!canSend).opacity(canSend ? 1 : 0.4)
                    Text("We only use these to check it's really you. Your Instagram is shown on your profile.")
                        .font(.caption2).foregroundColor(NoctTheme.secondaryText).frame(maxWidth: .infinity, alignment: .center)
                }
            }
            .padding(.horizontal).padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    /// Onaylı bir sanatçı / organizatör / menajer profili varsa sadece marka başvurusu açık kalır
    private var approvedGroup: String? { manager.myArtist?.group }

    private func typeCard(_ g: String, _ icon: String, _ title: LocalizedStringKey, _ sub: LocalizedStringKey) -> some View {
        let on = group == g
        let locked = approvedGroup != nil && g != "brand"
        if locked {
            return AnyView(HStack(spacing: 14) {
                Image(systemName: icon).font(.noct(20, .bold)).foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .opacity(0.75)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.noct(17, .heavy)).foregroundColor(NoctTheme.text)
                    Text(approvedGroup == g ? LocalizedStringKey("Approved · this is your profile") : LocalizedStringKey("Your account already has a Noct profile"))
                        .font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
                Spacer(minLength: 4)
                Image(systemName: "checkmark.seal.fill").font(.title2).foregroundStyle(TonightStyle.grad)
            }
            .padding(14)
            .background(NoctTheme.surface.opacity(0.6), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(TonightStyle.lilac.opacity(0.35), lineWidth: 1))
            .accessibilityElement(children: .combine))
        }
        return AnyView(Button(action: {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                // Seçili karta tekrar dokununca kapanır
                if group == g && approvedGroup != nil { group = nil; return }
                group = g; error = nil
                kind = g == "artist" ? (NoctCreator.artistKinds.contains { $0.0 == kind } ? kind : "dj") : (g == "brand" ? "dj" : g)
            }
            HapticManager.shared.lightImpact()
        }) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.system(size: 20, weight: .bold)).foregroundColor(.white)
                    .frame(width: 48, height: 48)
                    .background(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.08)), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.noct(17, .heavy)).foregroundColor(NoctTheme.text)
                    Text(sub).font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                // Onaylı profili olan için marka kartı "+" ile açılır (form sürekli açık durmasın)
                Image(systemName: on ? "checkmark.circle.fill" : (approvedGroup != nil && g == "brand" ? "plus.circle.fill" : "circle")).font(.title3)
                    .foregroundStyle(on || (approvedGroup != nil && g == "brand") ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText.opacity(0.5)))
            }
            .padding(14)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.05)), lineWidth: on ? 2 : 1))
            .opacity(group == nil || on ? 1 : 0.55)
        }.buttonStyle(.plain))
    }

    // MARK: Sanatçı
    private var artistForm: some View {
        VStack(alignment: .leading, spacing: 18) {
            NoctStepTitle(n: 1, title: "WHO YOU ARE", done: !name.isEmpty)
            NoctField(prompt: "Stage name", text: $name, big: true)
            NoctFlowLayout {
                ForEach(NoctCreator.artistKinds.indices, id: \.self) { i in
                    let k = NoctCreator.artistKinds[i]
                    NoctChip(text: NoctCreator(ownerId: "", name: "", kind: k.0).kindLabel, on: kind == k.0) {
                        if kind != k.0 {
                            let allowed = Set((noctKindTags(k.0)?.groups ?? []).flatMap { $0.1 })
                            genres = genres.filter { allowed.contains($0) }
                        }
                        kind = k.0
                    }
                }
            }
            NoctField(prompt: "City", text: $city, icon: "mappin.and.ellipse")
            if let t = noctKindTags(kind) {
                Text(t.title).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                NoctTagPicker(category: t.category, groups: t.groups, selected: $genres, max: 5)
                    .id(kind)   // tür değişince liste yenilensin
            }
            NoctStepTitle(n: 2, title: "SHOW IT'S YOU", done: !instagram.isEmpty && (isInfluencer ? !followers.isEmpty : !mainLink.isEmpty))
            NoctField(prompt: "Instagram username", text: $instagram, icon: "camera")
            if isInfluencer {
                NoctField(prompt: "Followers, e.g. 25K", text: $followers, icon: "person.3")
            } else {
                NoctField(prompt: isMusic ? "Spotify / SoundCloud / YouTube link" : "Video, portfolio or website link", text: $mainLink, icon: isMusic ? "music.note" : "link")
            }
            Text(isMusic ? "A link with your music or sets." : (isInfluencer ? "Roughly how many followers you have. We compare it with your Instagram."
                 : (kind == "instructor" || kind == "athlete" ? "Your classes, races, a certificate or a club page." : "A video of you on stage or your portfolio.")))
                .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            NoctStepTitle(n: 3, title: "EXTRA (OPTIONAL)", done: !extraLink.isEmpty || !note.isEmpty)
            NoctField(prompt: "Event poster / press / website link", text: $extraLink, icon: "doc.richtext")
            NoctField(prompt: "Venues you've played, your manager's contact…", text: $note, multiline: true)
        }
    }

    // MARK: Organizatör
    private var organizerForm: some View {
        VStack(alignment: .leading, spacing: 18) {
            NoctStepTitle(n: 1, title: "YOUR ORGANIZATION", done: !name.isEmpty)
            NoctField(prompt: "Organization or event brand name", text: $name, big: true)
            NoctField(prompt: "City", text: $city, icon: "mappin.and.ellipse")
            if let t = noctKindTags("organizer") {
                Text(t.title).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                NoctTagPicker(category: t.category, groups: t.groups, selected: $genres, max: 5)
            }
            NoctStepTitle(n: 2, title: "SHOW IT'S YOU", done: !instagram.isEmpty && !mainLink.isEmpty)
            NoctField(prompt: "Instagram username", text: $instagram, icon: "camera")
            NoctField(prompt: "Website or ticket page", text: $mainLink, icon: "globe")
            NoctField(prompt: "A past event: poster, ticket page or press link (optional)", text: $extraLink, icon: "ticket")
            NoctStepTitle(n: 3, title: "WHAT YOU DO", done: !note.isEmpty)
            NoctField(prompt: "Events you organise, venues you work with…", text: $note, multiline: true)
            infoBox("person.3.fill", "After approval you can add your team, send events to venues and run tours or festivals as series.")
        }
    }

    // MARK: Menajer
    private var managerForm: some View {
        VStack(alignment: .leading, spacing: 18) {
            NoctStepTitle(n: 1, title: "WHO YOU ARE", done: !name.isEmpty)
            NoctField(prompt: "Your name or agency name", text: $name, big: true)
            NoctField(prompt: "City", text: $city, icon: "mappin.and.ellipse")
            NoctStepTitle(n: 2, title: "SHOW IT'S YOU", done: !instagram.isEmpty)
            NoctField(prompt: "Instagram username", text: $instagram, icon: "camera")
            NoctField(prompt: "Agency website or LinkedIn (optional)", text: $mainLink, icon: "globe")
            NoctStepTitle(n: 3, title: "ARTISTS YOU REPRESENT", done: !roster.isEmpty)
            NoctField(prompt: "Artist names, separated by commas", text: $roster, multiline: true)
            NoctField(prompt: "Anything else? (optional)", text: $note, multiline: true)
            infoBox("person.badge.key.fill", "A manager profile isn't an artist profile. After approval you invite your artists from Studio; each artist accepts and chooses what you can manage for them.")
        }
    }

    // MARK: Marka
    static let brandRoles: [(String, String)] = [
        ("owner", String(localized: "Owner or founder")),
        ("marketing", String(localized: "Marketing or brand manager")),
        ("partnerships", String(localized: "Sponsorship and partnerships")),
        ("agency", String(localized: "Agency working for the brand")),
        ("employee", String(localized: "Employee")),
        ("other", String(localized: "Other"))
    ]

    private var brandForm: some View {
        VStack(alignment: .leading, spacing: 18) {
            NoctStepTitle(n: 1, title: "YOUR BRAND", done: !name.isEmpty && sectorChosen)
            NoctField(prompt: "Brand name", text: $name, big: true)
            // Sektör
            Button(action: { withAnimation { showSectors.toggle() } }) {
                HStack(spacing: 10) {
                    Image(systemName: "tag").foregroundColor(TonightStyle.lilac)
                    Text(sectorChosen ? NoctBrandSectors.label(sector) : String(localized: "Pick a sector"))
                        .font(.noct(15, .semibold)).foregroundColor(sectorChosen ? NoctTheme.text : NoctTheme.secondaryText)
                    Spacer()
                    Image(systemName: showSectors ? "chevron.up" : "chevron.down").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                }
                .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }.buttonStyle(.plain)
            if showSectors {
                NoctFlowLayout {
                    ForEach(NoctBrandSectors.all, id: \.key) { s in
                        NoctChip(text: s.label, on: sectorChosen && sector == s.key) {
                            sector = s.key; sectorChosen = true; withAnimation { showSectors = false }
                        }
                    }
                }
            }
            if sectorChosen && NoctBrandSectors.restricted.contains(sector) {
                infoBox("exclamationmark.triangle.fill", "You can open a brand profile, but in Türkiye this sector can't show sponsorships or seals.")
            }

            NoctStepTitle(n: 2, title: "LOGO AND SEAL", done: !brandLogo.isEmpty)
            BrandLogoEditor(name: name, logo: $brandLogo, logoBg: $logoBg, logoShape: $logoShape)

            NoctStepTitle(n: 3, title: "BRAND PAGE", done: !tagline.isEmpty || !cover.isEmpty)
            PhotosPicker(selection: $coverItem, matching: .images) {
                ZStack {
                    if !cover.isEmpty, let ui = NoctImageCache.shared.thumbnail(for: cover, side: 800) {
                        Image(uiImage: ui).resizable().scaledToFill()
                    } else { TonightStyle.grad.opacity(0.35) }
                    Label(cover.isEmpty ? String(localized: "Add cover photo") : String(localized: "Change cover photo"), systemImage: "photo")
                        .font(.caption.bold()).foregroundColor(.white).padding(.horizontal, 12).frame(height: 32)
                        .background(.black.opacity(0.45), in: Capsule())
                }
                .frame(height: 120).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            NoctField(prompt: "Short line under your name (e.g. Since 1987, Istanbul)", text: $tagline)
            NoctField(prompt: "About the brand (optional)", text: $about, multiline: true)

            NoctStepTitle(n: 4, title: "SHOW IT'S YOU", done: !instagram.isEmpty && !mainLink.isEmpty)
            NoctField(prompt: "Brand website", text: $mainLink, icon: "globe")
            NoctField(prompt: "Brand Instagram", text: $instagram, icon: "camera")

            NoctStepTitle(n: 5, title: "YOUR ROLE", done: !role.isEmpty && !contact.isEmpty)
            NoctFlowLayout {
                ForEach(CreatorApplySheet.brandRoles, id: \.0) { r in
                    NoctChip(text: r.1, on: role == r.0) { role = r.0 }
                }
            }
            NoctField(prompt: "Work email or phone", text: $contact, icon: "envelope")
            NoctField(prompt: "Anything else? (optional)", text: $note, multiline: true)
            if let a = manager.myArtist, a.isArtist {
                Button(action: { ownBrand.toggle(); HapticManager.shared.lightImpact() }) {
                    HStack(spacing: 12) {
                        Image(systemName: ownBrand ? "checkmark.circle.fill" : "circle").font(.title3)
                            .foregroundStyle(ownBrand ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText.opacity(0.5)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("This is my own brand").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                            Text("It shows on \(a.name)'s profile under Brands, not as a sponsor.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }.buttonStyle(.plain)
            }
            infoBox("seal.fill", "Noct checks that you work for the brand and that it may use its logo. Verification only shows the account is the brand; every partnership still needs both sides to approve. In Türkiye, alcohol, tobacco and betting brands can't show sponsorships.")
        }
        .onChange(of: coverItem) { _, it in
            guard let it = it else { return }
            Task {
                if let d = try? await it.loadTransferable(type: Data.self), let ui = UIImage(data: d),
                   let j = ui.noctJPEG(maxDimension: 1200, maxBytes: 260_000) { cover = j.base64EncodedString() }
                coverItem = nil
            }
        }
    }

    private func infoBox(_ icon: String, _ t: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon).foregroundStyle(TonightStyle.grad)
            Text(t).font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(TonightStyle.lilac.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func bigButton(_ t: LocalizedStringKey, filled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.noct(16, .bold)).frame(maxWidth: .infinity).frame(height: 52)
                .background(filled ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .foregroundColor(.white)
        }.buttonStyle(.plain)
    }

    private func send() {
        guard let me = manager.currentUser, let g = group else { return }
        sending = true; error = nil
        if g == "brand" {
            let data: [String: Any] = [
                "userId": me.id, "username": me.username,
                "name": String(name.trimmingCharacters(in: .whitespaces).prefix(60)),
                "website": String(mainLink.trimmingCharacters(in: .whitespaces).prefix(200)),
                "instagram": String(instagram.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespaces).prefix(80)),
                "sector": sector,
                "note": String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600)),
                "logo": brandLogo, "logoBg": logoBg, "logoShape": logoShape,
                "tagline": String(tagline.trimmingCharacters(in: .whitespaces).prefix(80)),
                "about": String(about.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600)),
                "cover": cover, "role": role,
                "contact": String(contact.trimmingCharacters(in: .whitespaces).prefix(120)),
                "status": "pending", "createdAt": FieldValue.serverTimestamp(),
                "own": ownBrand && manager.myArtist != nil, "creatorId": ownBrand ? (manager.myArtist?.id ?? "") : ""
            ]
            Task {
                do { try await Firestore.firestore().collection("brandApplications").addDocument(data: data); withAnimation { sent = true } }
                catch { self.error = String(localized: "Not sent: \(error.localizedDescription)") }
                sending = false
            }
            return
        }
        var c = CreatorClaim(userId: me.id, username: me.username, name: String(name.trimmingCharacters(in: .whitespaces).prefix(40)), kind: g == "artist" ? kind : g,
                             instagram: instagram.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespaces), code: code)
        c.genres = (noctKindTags(c.kind) != nil && !genres.isEmpty) ? genres : nil
        c.city = city.isEmpty ? nil : city
        c.musicLink = mainLink.isEmpty ? nil : mainLink
        c.followers = followers.isEmpty ? nil : followers
        c.extraLink = extraLink.isEmpty ? nil : extraLink
        var n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if g == "manager" { n = String(localized: "Represents: \(roster.trimmingCharacters(in: .whitespacesAndNewlines))") + (n.isEmpty ? "" : "\n" + n) }
        c.note = n.isEmpty ? nil : String(n.prefix(600))
        Task {
            error = await manager.applyCreator(c)
            sending = false
            if error == nil { withAnimation { sent = true } }
        }
    }
}
