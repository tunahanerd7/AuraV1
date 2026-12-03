import SwiftUI
import PhotosUI
import FirebaseFirestore

// MARK: - MENAJER: sanatçının profilini ve fotoğraflarını düzenle ("profile" izni)
struct ManagedArtistProfileView: View {
    @ObservedObject var manager: NoctManager
    let artistId: String
    @State private var owner: User?
    @State private var bio = ""
    @State private var instagram = ""
    @State private var spotify = ""
    @State private var soundcloud = ""
    @State private var youtube = ""
    @State private var genres: [String] = []
    @State private var photos: [NoctPhoto] = []
    @State private var avatarItem: PhotosPickerItem?
    @State private var galleryItem: PhotosPickerItem?
    @State private var avatar: String = ""
    @State private var busy = false
    @State private var msg: String?
    @State private var deleting: NoctPhoto?
    @State private var loaded = false

    private var a: NoctCreator? { manager.creator(artistId) }
    private var db: Firestore { Firestore.firestore() }

    var body: some View {
        ScrollView {
            if let a = a {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Profile and photos").font(.noct(30, .black)).foregroundColor(NoctTheme.text)
                        Text("You're editing \(a.name)'s profile as their manager.").font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                    }.padding(.top, 8)

                    HStack(spacing: 14) {
                        PhotosPicker(selection: $avatarItem, matching: .images) {
                            ProfileCircle(imgBase64: avatar, size: 84, fallbackIcon: a.kindIcon)
                                .padding(3).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2.5))
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "camera.fill").font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                                        .frame(width: 26, height: 26).background(TonightStyle.grad, in: Circle()).overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                                }
                        }.buttonStyle(.plain)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: a.name).font(.noct(20, .heavy)).foregroundColor(NoctTheme.text)
                            Text(verbatim: a.kindLabel).font(.caption).foregroundColor(TonightStyle.lilac)
                            Text("Tap the photo to change it").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                        }
                    }

                    NoctListSection(title: "PHOTOS", trailing: "\(photos.count)/\(noctMaxProfilePhotos)") {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                            ForEach(photos) { p in
                                ZStack(alignment: .topTrailing) {
                                    if let ui = NoctImageCache.shared.thumbnail(for: p.imageBase64, side: 300) {
                                        Image(uiImage: ui).resizable().scaledToFill()
                                    } else { Color.white.opacity(0.05) }
                                    Button(action: { noctPresent { deleting = p } }) {
                                        Image(systemName: "xmark").font(.system(size: 10, weight: .heavy)).foregroundColor(.white)
                                            .frame(width: 24, height: 24).background(Color.black.opacity(0.6), in: Circle())
                                    }.buttonStyle(.plain).padding(5)
                                }
                                .frame(height: 130).clipped().clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            if photos.count < noctMaxProfilePhotos {
                                PhotosPicker(selection: $galleryItem, matching: .images) {
                                    ZStack {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.05))
                                        Image(systemName: "plus").font(.title2.bold()).foregroundStyle(TonightStyle.grad)
                                    }.frame(height: 130)
                                }.buttonStyle(.plain)
                            }
                        }.padding(8)
                    }

                    NoctListSection(title: "ABOUT") {
                        VStack(alignment: .leading, spacing: 10) {
                            NoctField(prompt: "About", text: $bio, multiline: true)
                            Text("\(bio.count)/300").font(.caption2).foregroundColor(bio.count > 300 ? .red : NoctTheme.secondaryText)
                            if let t = noctKindTags(a.kind) {
                                Text(t.title).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                                NoctTagPicker(category: t.category, groups: t.groups, selected: $genres, max: 5)
                            }
                        }.padding(12)
                    }
                    NoctListSection(title: "LINKS") {
                        VStack(spacing: 10) {
                            NoctField(prompt: "Instagram", text: $instagram, icon: "camera")
                            NoctField(prompt: "Spotify", text: $spotify, icon: "music.note")
                            NoctField(prompt: "SoundCloud", text: $soundcloud, icon: "cloud.fill")
                            NoctField(prompt: "YouTube", text: $youtube, icon: "play.rectangle.fill")
                        }.padding(12)
                    }
                    if let m = msg { Text(verbatim: m).font(.caption).foregroundColor(NoctTheme.secondaryText) }
                    Button(action: saveText) {
                        HStack { if busy { ProgressView().tint(.white) }; Text("Save").font(.subheadline.bold()) }
                            .frame(maxWidth: .infinity).frame(height: 48)
                            .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.white)
                    }.buttonStyle(.plain).disabled(busy || bio.count > 300)
                }
                .padding(.horizontal).padding(.bottom, 40)
            }
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .onChange(of: avatarItem) { _, it in if let it { Task { await setAvatar(it) } } }
        .onChange(of: galleryItem) { _, it in if let it { Task { await addPhoto(it) } } }
        .noctSheet(item: $deleting) { p, close in
            NoctActionSheet(close: close, actions: [
                NoctSheetAction(icon: "trash.fill", title: "Delete photo", destructive: true) { Task { await deletePhoto(p) } }
            ]) {
                Text("Delete this photo?").font(.noct(22, .heavy)).foregroundColor(NoctTheme.text).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func load() async {
        guard !loaded, let a = a else { return }
        loaded = true
        owner = await manager.fetchUsers([a.ownerId])[a.ownerId]
        avatar = owner?.profileImgBase64 ?? a.img ?? ""
        bio = owner?.bio ?? a.bio ?? ""
        instagram = a.instagram ?? ""; spotify = a.spotify ?? ""; soundcloud = a.soundcloud ?? ""; youtube = a.youtube ?? ""
        genres = a.genres ?? []
        photos = await manager.fetchPhotos(for: a.ownerId)
    }

    private func jpeg(_ it: PhotosPickerItem, side: CGFloat, bytes: Int) async -> String? {
        guard let d = try? await it.loadTransferable(type: Data.self), let ui = UIImage(data: d),
              let j = ui.noctJPEG(maxDimension: side, maxBytes: bytes) else { return nil }
        return j.base64EncodedString()
    }

    private func setAvatar(_ it: PhotosPickerItem) async {
        guard let a = a, let b64 = await jpeg(it, side: 720, bytes: 140_000) else { msg = String(localized: "Couldn't read the photo."); return }
        busy = true; defer { busy = false; avatarItem = nil }
        do {
            try await db.collection("users").document(a.ownerId).updateData(["profileImgBase64": b64])
            try await db.collection("creators").document(a.id).updateData(["img": b64])
            avatar = b64; msg = String(localized: "Photo updated")
            if let i = manager.creators.firstIndex(where: { $0.id == a.id }) { manager.creators[i].img = b64 }
            HapticManager.shared.simpleSuccess()
        } catch { msg = String(localized: "Not saved: \(error.localizedDescription)") }
    }

    private func addPhoto(_ it: PhotosPickerItem) async {
        guard let a = a, let b64 = await jpeg(it, side: 1440, bytes: 280_000) else { msg = String(localized: "Couldn't read the photo."); return }
        busy = true; defer { busy = false; galleryItem = nil }
        let p = NoctPhoto(imageBase64: b64, createdAt: Date())
        do {
            try db.collection("users").document(a.ownerId).collection("photos").document(p.id).setData(from: p)
            photos.insert(p, at: 0)
            HapticManager.shared.simpleSuccess()
        } catch { msg = String(localized: "Not saved: \(error.localizedDescription)") }
    }

    private func deletePhoto(_ p: NoctPhoto) async {
        guard let a = a else { return }
        do {
            try await db.collection("users").document(a.ownerId).collection("photos").document(p.id).delete()
            photos.removeAll { $0.id == p.id }
        } catch { msg = String(localized: "Couldn't delete: \(error.localizedDescription)") }
    }

    private func saveText() {
        guard let a = a else { return }
        busy = true
        Task {
            defer { busy = false }
            let clean = NoctFilter.clean(String(bio.prefix(300)))
            func opt(_ s: String) -> Any { let t = s.trimmingCharacters(in: .whitespaces); return t.isEmpty ? FieldValue.delete() : String(t.prefix(200)) }
            do {
                try await db.collection("users").document(a.ownerId).updateData(["bio": clean])
                try await db.collection("creators").document(a.id).updateData([
                    "bio": clean.isEmpty ? FieldValue.delete() : clean, "instagram": opt(instagram), "spotify": opt(spotify),
                    "soundcloud": opt(soundcloud), "youtube": opt(youtube), "genres": genres.isEmpty ? FieldValue.delete() : genres
                ])
                msg = String(localized: "Saved")
                HapticManager.shared.simpleSuccess()
            } catch { msg = String(localized: "Not saved: \(error.localizedDescription)") }
        }
    }
}

// MARK: - SANATÇI İSTATİSTİKLERİ ("insights" izni ya da sanatçının kendisi)
struct ArtistInsightsView: View {
    @ObservedObject var manager: NoctManager
    let artistId: String
    @ObservedObject private var brands = BrandStore.shared
    @ObservedObject private var series = SeriesStore.shared
    @State private var statsEvent: FollowedEvent?
    @State private var sealStats: [String: (Int, Int)] = [:]

    var body: some View {
        ScrollView {
            if let a = manager.creator(artistId) {
                let events = manager.creatorEvents(a.id)
                let going = events.reduce(0) { $0 + manager.rsvpCount($1.spot, $1.event, .going) }
                let interested = events.reduce(0) { $0 + manager.rsvpCount($1.spot, $1.event, .interested) }
                VStack(alignment: .leading, spacing: 20) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Statistics").font(.noct(30, .black)).foregroundColor(NoctTheme.text)
                        Text(verbatim: a.name).font(.subheadline.bold()).foregroundColor(TonightStyle.lilac)
                    }.padding(.top, 8)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        tile("\(a.followers)", "Followers", "heart.fill")
                        tile("\(events.count)", "Upcoming events", "calendar")
                        tile("\(going)", "Going", "flame.fill")
                        tile("\(interested)", "Interested", "star.fill")
                    }
                    if !events.isEmpty {
                        NoctListSection(title: "EVENTS") {
                            ForEach(Array(events.enumerated()), id: \.element.id) { i, f in
                                if i > 0 { NoctRowDivider(inset: 14) }
                                Button(action: { statsEvent = f }) {
                                    HStack {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(verbatim: f.event.title).font(.subheadline.bold()).foregroundColor(NoctTheme.text).lineLimit(1)
                                            Text(verbatim: f.spot.name + " · " + f.event.startTime.formatted(.dateTime.day().month(.abbreviated))).font(.caption).foregroundColor(NoctTheme.secondaryText)
                                        }
                                        Spacer()
                                        Text("\(manager.rsvpCount(f.spot, f.event, .going)) going").font(.caption.bold()).foregroundColor(TonightStyle.hot)
                                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                                    }.padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    let links = brands.mine.filter { $0.creatorId == a.id && $0.isLiveNow }
                    if !links.isEmpty {
                        NoctListSection(title: "BRAND SEALS", footer: "How many times people opened the brand seal on your profile or series.") {
                            ForEach(Array(links.enumerated()), id: \.element.id) { i, l in
                                if i > 0 { NoctRowDivider(inset: 14) }
                                HStack {
                                    Text(verbatim: l.brandName).font(.subheadline.bold()).foregroundColor(NoctTheme.text)
                                    Spacer()
                                    let s = sealStats[l.id] ?? (0, 0)
                                    Text("\(s.0) opens · \(s.1) this week").font(.caption).foregroundColor(NoctTheme.secondaryText)
                                }.padding(.horizontal, 14).padding(.vertical, 10)
                            }
                        }
                        .task { for l in links { sealStats[l.id] = await brands.stats(l.id) } }
                    }
                    Text("Only totals are shown. Noct never shows who exactly is going or following in statistics.").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                }
                .padding(.horizontal).padding(.bottom, 40)
            }
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .task { await brands.loadMine() }
        .sheet(item: $statsEvent) { f in NoctSheetWrap { NavigationStack { ScrollView { EventStatsView(manager: manager, spot: f.spot, event: f.event).padding() }.background(NoctFormBackground()) } } }
    }

    private func tile(_ v: String, _ t: LocalizedStringKey, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: icon).foregroundStyle(TonightStyle.grad)
            Text(verbatim: v).font(.noct(26, .black)).foregroundColor(NoctTheme.text)
            Text(t).font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

// MARK: - MARKA İSTATİSTİKLERİ (bağlantı detayında)
struct BrandLinkStatsSection: View {
    @ObservedObject var manager: NoctManager
    let link: NoctBrandLink
    let perspective: String
    @ObservedObject private var store = BrandStore.shared
    @ObservedObject private var series = SeriesStore.shared
    @State private var seal: (Int, Int) = (0, 0)
    @State private var busy = false

    private var showPartner: Bool { perspective == "target" || link.shareStats }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            NoctListSection(title: "STATISTICS", footer: "Totals only. No personal data about who saw, went or followed is ever shared.") {
                row("Seal opened", "\(seal.0)", sub: String(localized: "\(seal.1) in the last 7 days"))
                if showPartner {
                    ForEach(Array(partnerRows().enumerated()), id: \.offset) { _, r in
                        NoctRowDivider(inset: 14)
                        row(r.0, r.1)
                    }
                } else {
                    NoctRowDivider(inset: 14)
                    Text("The partner hasn't shared their numbers. You see your seal statistics only.")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(14).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            if perspective == "target" && (link.status == "active" || link.status == "pending") {
                Toggle(isOn: Binding(get: { link.shareStats }, set: { on in
                    busy = true
                    Task { _ = await store.call("brandLinkShare", ["linkId": link.id, "on": on]); busy = false }
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Share my numbers with the brand").font(.subheadline.bold())
                        Text("Totals like going, interested and followers for this partnership, while it lasts.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                }
                .tint(TonightStyle.lilac).foregroundColor(NoctTheme.text).disabled(busy)
                .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
        }
        .task(id: link.id) { seal = await store.stats(link.id); if link.targetType == "series" { await series.loadStops(link.seriesId) } }
    }

    private func row(_ k: LocalizedStringKey, _ v: String, sub: String? = nil) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(k).font(.subheadline).foregroundColor(NoctTheme.text)
                if let s = sub { Text(verbatim: s).font(.caption2).foregroundColor(NoctTheme.secondaryText) }
            }
            Spacer()
            Text(verbatim: v).font(.noct(17, .black)).foregroundColor(NoctTheme.text)
        }.padding(.horizontal, 14).padding(.vertical, 10)
    }

    private func partnerRows() -> [(LocalizedStringKey, String)] {
        switch link.targetType {
        case "event":
            guard let s = manager.activeHotspots.first(where: { $0.id == link.venueId }), let e = s.events.first(where: { $0.id.uuidString == link.eventId }) else { return [] }
            return [("Going", "\(manager.rsvpCount(s, e, .going))"), ("Interested", "\(manager.rsvpCount(s, e, .interested))"), ("Venue page views", "\(s.viewCount)")]
        case "venue":
            guard let s = manager.activeHotspots.first(where: { $0.id == link.venueId }) else { return [] }
            return [("Followers", "\(s.followerCount)"), ("Venue page views", "\(s.viewCount)"), ("Check-ins", "\(s.checkInTotal)")]
        case "artist":
            guard let c = manager.creator(link.creatorId) else { return [] }
            let evs = manager.creatorEvents(c.id)
            return [("Followers", "\(c.followers)"), ("Upcoming events", "\(evs.count)"), ("Going", "\(evs.reduce(0) { $0 + manager.rsvpCount($1.spot, $1.event, .going) })")]
        default:
            let stops = (series.stops[link.seriesId] ?? []).filter(\.isPublic)
            var going = 0
            for st in stops where st.status == "confirmed" {
                if let s = manager.activeHotspots.first(where: { $0.id == st.venueId }), let e = s.events.first(where: { $0.id.uuidString == st.eventId }) { going += manager.rsvpCount(s, e, .going) }
            }
            return [("Dates", "\(stops.count)"), ("Cities", "\(Set(stops.map { $0.city.lowercased() }).count)"), ("Going", "\(going)")]
        }
    }
}
