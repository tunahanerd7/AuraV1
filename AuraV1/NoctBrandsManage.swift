import SwiftUI
import Combine
import PhotosUI
import FirebaseAuth

// MARK: - MARKA PROFİLİ (herkese açık)
struct BrandProfileView: View {
    @ObservedObject var manager: NoctManager
    let brandId: String
    @ObservedObject private var store = BrandStore.shared
    @ObservedObject private var seriesStore = SeriesStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var openEvent: FollowedEvent?
    @State private var openVenue: NoctSpot?
    @State private var openCreator: IdBox?
    @State private var openSeries: IdBox?
    @State private var past: [NoctBrandLink] = []
    @State private var aboutOpen = false

    var body: some View {
        NoctPage(title: "", onClose: { dismiss() }) {
            if let b = store.brand(brandId), b.verified, b.status == "active" {
                if !store.allowedInViewer(b) {
                    NoctEmptyState(icon: "globe", title: "This brand isn't shown in your region").padding(.top, 60)
                } else {
                    let links = store.active.filter { $0.brandId == b.id && $0.endAt > Date() }.filter { store.allowed(b, targetCountry: country($0)) }
                    let events = eventItems(links)
                    let artists = links.filter { $0.targetType == "artist" }.sorted { ($0.kind == .artistAmbassador ? 0 : 1) < ($1.kind == .artistAmbassador ? 0 : 1) }
                    let venues = links.filter { $0.targetType == "venue" }
                    let series = links.filter { $0.targetType == "series" }
                    let done = past.filter { store.allowed(b, targetCountry: country($0)) }
                    hero(b)
                    actions(b)
                    if !b.about.isEmpty { about(b.about) }
                    stats(events: events.count, venues: venues.count, artists: artists.count, series: series.count)
                    if links.isEmpty && done.isEmpty {
                        NoctEmptyState(icon: "seal", title: "No partnerships yet", text: "Partnerships appear here once both sides approve them.").padding(.top, 10)
                    }
                    if !events.isEmpty { eventsRail(events) }
                    if !artists.isEmpty { artistsRail(artists) }
                    if !series.isEmpty { seriesRail(series) }
                    if !venues.isEmpty { venuesList(venues) }
                    if !done.isEmpty { pastList(done) }
                    Text("Verification only confirms this account is the brand. Each partnership was approved separately by the brand and the partner.")
                        .font(.caption2).foregroundColor(NoctTheme.secondaryText)
                }
            } else {
                NoctEmptyState(icon: "seal", title: "Brand not found").padding(.top, 60)
            }
        }
        .task {
            await store.loadIfNeeded(); await seriesStore.loadPublished(); store.recordView(brandId)
            past = await store.past(brandId)
        }
        .sheet(item: $openEvent) { f in NoctSheetWrap {
            EventDetailModal(event: f.event, venueId: f.spot.id, featured: f.spot.isFeatured(f.event), onTicketTap: { manager.recordTicketClick(f.spot.id) }, manager: manager, spot: f.spot)
        } }
        .sheet(item: $openVenue) { s in NoctSheetWrap { VenueDetailView(manager: manager, spot: s, showAuthFlow: .constant(false)) } }
        .sheet(item: $openCreator) { c in NoctSheetWrap { CreatorProfileView(manager: manager, creatorId: c.id) } }
        .sheet(item: $openSeries) { s in NoctSheetWrap { SeriesPageView(manager: manager, seriesId: s.id) } }
    }

    private func country(_ l: NoctBrandLink) -> String {
        guard !l.venueId.isEmpty else { return l.countryCode }
        let c = store.venueCountry(l.venueId)
        return c.isEmpty ? l.countryCode : c
    }

    /// Doğrudan sponsor olunan, henüz bitmemiş etkinlikler (tarih sırasıyla)
    private func eventItems(_ links: [NoctBrandLink]) -> [(NoctBrandLink, FollowedEvent)] {
        links.filter { $0.targetType == "event" }.compactMap { l in
            guard let s = manager.activeHotspots.first(where: { $0.id == l.venueId }),
                  let e = s.events.first(where: { $0.id.uuidString == l.eventId }), e.endTime > Date() else { return nil }
            return (l, FollowedEvent(spot: s, event: e))
        }.sorted { $0.1.event.startTime < $1.1.event.startTime }
    }

    /// Kurucu sanatçılar: admin'in işaretledikleri + markanın sahibi olan sanatçılar
    private func founders(_ b: NoctBrand) -> [String] {
        var out = b.founderCreatorIds
        for u in b.owners where b.isFounderOwner(u) {
            if let a = manager.artist(of: u), !a.isManager, !out.contains(a.id) { out.append(a.id) }
        }
        return out
    }

    // Kapak + taşan mühür + ad + slogan
    private func hero(_ b: NoctBrand) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .bottom) {
                Group {
                    if !b.cover.isEmpty, let ui = NoctImageCache.shared.thumbnail(for: b.cover, side: 1000) {
                        Image(uiImage: ui).resizable().scaledToFill()
                    } else {
                        ZStack {
                            TonightStyle.grad.opacity(0.55)
                            Image(systemName: "seal.fill").font(.system(size: 160)).foregroundColor(.white.opacity(0.06)).offset(x: 110, y: 20)
                        }
                    }
                }
                .frame(height: 170).frame(maxWidth: .infinity).clipped()
                LinearGradient(colors: [.clear, Color.black.opacity(0.55)], startPoint: .center, endPoint: .bottom).frame(height: 170)
            }
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .accessibilityHidden(true)

            HStack(alignment: .bottom, spacing: 14) {
                NoctBrandSeal(brand: b, size: .hero)
                    .padding(4).background(Circle().fill(NoctTheme.bg))
                Spacer()
            }
            .padding(.leading, 14).padding(.top, -56)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(verbatim: b.name).font(.noct(30, .black)).foregroundColor(NoctTheme.text).lineLimit(2).minimumScaleFactor(0.7)
                    Image(systemName: "checkmark.seal.fill").font(.title3).foregroundStyle(TonightStyle.grad)
                        .accessibilityLabel(Text("Verified brand"))
                }
                if !b.tagline.isEmpty {
                    Text(verbatim: b.tagline).font(.noct(16, .medium)).foregroundColor(NoctTheme.text.opacity(0.85))
                }
                ForEach(founders(b), id: \.self) { cid in
                    if let c = manager.creator(cid) {
                        Button(action: { openCreator = IdBox(id: cid) }) {
                            HStack(spacing: 6) {
                                ProfileCircle(imgBase64: c.img ?? "", size: 22, fallbackIcon: "person.fill")
                                Text("Founded by \(c.name)").font(.noct(13, .semibold)).foregroundColor(TonightStyle.lilac)
                            }
                        }.buttonStyle(.plain)
                    }
                }
            }.padding(.top, 8)
        }
    }

    private func actions(_ b: NoctBrand) -> some View {
        let on = store.isFollowing(b.id)
        return HStack(spacing: 8) {
            Button(action: { store.toggleFollow(b.id) }) {
                Label(on ? String(localized: "Following") : String(localized: "Follow"), systemImage: on ? "checkmark" : "bell")
                    .font(.subheadline.bold()).foregroundColor(.white)
                    .padding(.horizontal, 18).frame(height: 40)
                    .background(Group { if on { Capsule().fill(NoctTheme.surface) } else { Capsule().fill(TonightStyle.grad) } })
            }.buttonStyle(.plain)
            .accessibilityHint(Text("Get notified about this brand's new partnerships"))
            if let u = url(b.website) { Link(destination: u) { chip("globe", String(localized: "Website")) } }
            if !b.instagram.isEmpty, let u = url(b.instagram.hasPrefix("http") ? b.instagram : "instagram.com/" + b.instagram.replacingOccurrences(of: "@", with: "")) {
                Link(destination: u) { chip("camera", "Instagram") }
            }
            Spacer(minLength: 0)
        }
    }

    private func about(_ t: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: t).font(.subheadline).foregroundColor(NoctTheme.text.opacity(0.9))
                .lineLimit(aboutOpen ? nil : 3).fixedSize(horizontal: false, vertical: true)
            if t.count > 140 {
                Button(aboutOpen ? String(localized: "Less") : String(localized: "Read more")) { withAnimation { aboutOpen.toggle() } }
                    .font(.caption.bold()).foregroundColor(TonightStyle.lilac)
            }
        }
    }

    private func stats(events: Int, venues: Int, artists: Int, series: Int) -> some View {
        HStack(spacing: 0) {
            stat(events, "Events"); stat(artists, "Artists"); stat(series, "Series"); stat(venues, "Venues")
        }
        .padding(.vertical, 12)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    private func stat(_ n: Int, _ t: LocalizedStringKey) -> some View {
        VStack(spacing: 2) {
            Text("\(n)").font(.noct(20, .black)).foregroundColor(n > 0 ? NoctTheme.text : NoctTheme.secondaryText)
            Text(t).font(.caption2.bold()).foregroundColor(NoctTheme.secondaryText)
        }.frame(maxWidth: .infinity)
    }

    private func railTitle(_ t: LocalizedStringKey) -> some View {
        Text(t).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
    }

    private func eventsRail(_ items: [(NoctBrandLink, FollowedEvent)]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            railTitle("UPCOMING EVENTS")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                        Button(action: { openEvent = it.1 }) {
                            VStack(alignment: .leading, spacing: 6) {
                                EventPosterFill(venueId: it.1.spot.id, event: it.1.event, fallbackLogo: it.1.spot.img)
                                    .frame(width: 150, height: 188).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                Text(verbatim: it.1.event.title).font(.noct(14, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                Text(verbatim: it.1.event.startTime.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " · " + it.1.spot.name)
                                    .font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                                Text(verbatim: it.0.kind?.label ?? "").font(.caption2.bold()).foregroundColor(TonightStyle.lilac)
                            }.frame(width: 150)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func artistsRail(_ links: [NoctBrandLink]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            railTitle("ARTISTS")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(links) { l in
                        let c = manager.creator(l.creatorId)
                        Button(action: { openCreator = IdBox(id: l.creatorId) }) {
                            VStack(spacing: 5) {
                                ProfileCircle(imgBase64: c?.img ?? "", size: 64, fallbackIcon: c?.kindIcon ?? "music.mic")
                                    .padding(2).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2))
                                Text(verbatim: c?.name ?? l.targetName).font(.caption.bold()).foregroundColor(NoctTheme.text).lineLimit(1)
                                Text(verbatim: l.kind?.label ?? "").font(.caption2.bold())
                                    .foregroundColor(l.kind == .artistAmbassador ? TonightStyle.lilac : NoctTheme.secondaryText).lineLimit(1)
                            }.frame(width: 88)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func seriesRail(_ links: [NoctBrandLink]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            railTitle("SERIES & TOURS")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(links) { l in
                        let s = seriesStore.series(l.seriesId)
                        Button(action: { openSeries = IdBox(id: l.seriesId) }) {
                            ZStack(alignment: .bottomLeading) {
                                Group {
                                    if let p = s?.poster, !p.isEmpty, let ui = NoctImageCache.shared.thumbnail(for: p, side: 320) { Image(uiImage: ui).resizable().scaledToFill() }
                                    else { TonightStyle.grad }
                                }.frame(width: 170, height: 120).clipped()
                                LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: (s?.kind.label ?? "").uppercased()).font(.noct(9, .heavy)).foregroundColor(TonightStyle.lilac)
                                    Text(verbatim: s?.title ?? l.targetName).font(.noct(14, .black)).foregroundColor(.white).lineLimit(2)
                                    if let o = s?.ownerName, !o.isEmpty { Text(verbatim: o).font(.caption2).foregroundColor(.white.opacity(0.8)) }
                                }.padding(10)
                            }
                            .frame(width: 170, height: 120)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private func venuesList(_ links: [NoctBrandLink]) -> some View {
        NoctListSection(title: "PARTNER VENUES") {
            ForEach(Array(links.enumerated()), id: \.element.id) { i, l in
                if i > 0 { NoctRowDivider(inset: 62) }
                let s = manager.activeHotspots.first { $0.id == l.venueId }
                Button(action: { if let s = s { openVenue = s } }) {
                    HStack(spacing: 12) {
                        ProfileCircle(imgBase64: s?.img ?? "", size: 38, fallbackIcon: "building.2.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: s?.name ?? l.targetName).font(.noct(15, .semibold)).foregroundColor(NoctTheme.text).lineLimit(1)
                            Text(verbatim: [s?.displayType ?? "", s?.areaDistrict ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                                .font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                    }.padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    // Geçmiş işbirlikleri: süresi dolan, iki tarafın onayladığı işler (marka için referans listesi)
    private func pastList(_ links: [NoctBrandLink]) -> some View {
        NoctListSection(title: "PAST PARTNERSHIPS", trailing: "\(links.count)") {
            ForEach(Array(links.prefix(12).enumerated()), id: \.element.id) { i, l in
                if i > 0 { NoctRowDivider(inset: 50) }
                HStack(spacing: 12) {
                    Image(systemName: icon(l.targetType)).font(.system(size: 14, weight: .semibold))
                        .foregroundColor(NoctTheme.secondaryText).frame(width: 24)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: l.targetName).font(.noct(15, .semibold)).foregroundColor(NoctTheme.text).lineLimit(1)
                        Text(verbatim: [l.kind?.label ?? "", l.endAt.formatted(.dateTime.month(.abbreviated).year())].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                    }
                    Spacer()
                }.padding(.horizontal, 14).padding(.vertical, 10)
                .accessibilityElement(children: .combine)
            }
        }
    }
    private func icon(_ t: String) -> String {
        switch t { case "venue": return "building.2"; case "artist": return "music.mic"; case "series": return "point.3.connected.trianglepath.dotted"; default: return "calendar" }
    }

    private func chip(_ icon: String, _ t: String) -> some View {
        Label(t, systemImage: icon).font(.caption.bold()).foregroundColor(NoctTheme.text)
            .padding(.horizontal, 12).frame(height: 40).background(NoctTheme.surface, in: Capsule())
    }
    private func url(_ s: String) -> URL? {
        let t = s.trimmingCharacters(in: .whitespaces); guard !t.isEmpty else { return nil }
        return URL(string: t.hasPrefix("http") ? t : "https://" + t)
    }
}

// MARK: - MARKA YÖNETİMİ (marka yöneticileri)
struct BrandManageView: View {
    @ObservedObject var manager: NoctManager
    let brandId: String
    @ObservedObject private var store = BrandStore.shared
    @State private var about = ""
    @State private var website = ""
    @State private var instagram = ""
    @State private var tagline = ""
    @State private var cover = ""
    @State private var coverItem: PhotosPickerItem?
    @State private var didInit = false
    @State private var saveMsg: String?
    @State private var showRequest = false
    @State private var showPublic = false

    var body: some View {
        ScrollView {
            if let b = store.brand(brandId) {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 14) {
                        NoctBrandSeal(brand: b, size: .large)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: b.name).font(.noct(24, .black)).foregroundColor(NoctTheme.text)
                            Text(b.verified ? "Verified brand" : "Not verified yet").font(.subheadline).foregroundColor(b.verified ? TonightStyle.lilac : .orange)
                        }
                    }.padding(.top, 8)
                    if b.status == "closed" {
                        Label("This brand profile is closed. Its seals and page are hidden. Write to Noct to open it again.", systemImage: "lock.fill").font(.caption).foregroundColor(.orange)
                    } else if b.status != "active" {
                        Label("This brand profile is suspended. Its seals are hidden.", systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundColor(.orange)
                    }
                    Button(action: { showRequest = true }) {
                        Label("New partnership request", systemImage: "plus").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 46)
                            .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.white)
                    }.buttonStyle(.plain).disabled(!b.isLive)

                    BrandPageStatsRow(brandId: b.id)
                    BrandLinkLists(manager: manager, links: store.mine.filter { $0.brandId == b.id }, perspective: "brand")

                    BrandTeamSection(manager: manager, brand: b)

                    BrandLookSection(brand: b)

                    NoctListSection(title: "BRAND PROFILE", footer: "The brand name is set by Noct. Write to us from Messages from Noct to change it.") {
                        VStack(alignment: .leading, spacing: 10) {
                            PhotosPicker(selection: $coverItem, matching: .images) {
                                ZStack {
                                    if !cover.isEmpty, let ui = NoctImageCache.shared.thumbnail(for: cover, side: 800) {
                                        Image(uiImage: ui).resizable().scaledToFill()
                                    } else { TonightStyle.grad.opacity(0.4) }
                                    Label(cover.isEmpty ? String(localized: "Add cover photo") : String(localized: "Change cover photo"), systemImage: "photo")
                                        .font(.caption.bold()).foregroundColor(.white).padding(.horizontal, 12).frame(height: 32)
                                        .background(.black.opacity(0.45), in: Capsule())
                                }
                                .frame(height: 120).frame(maxWidth: .infinity).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            NoctField(prompt: "Short line under your name (e.g. Since 1987, Istanbul)", text: $tagline)
                            NoctField(prompt: "About", text: $about, multiline: true)
                            NoctField(prompt: "Website", text: $website, icon: "globe")
                            NoctField(prompt: "Instagram", text: $instagram, icon: "camera")
                            Button(action: { Task { saveMsg = await store.saveBrandProfile(b.id, about: about, website: website, instagram: instagram, tagline: tagline, cover: cover) ?? String(localized: "Saved") } }) {
                                Text("Save").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 42)
                                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 12)).foregroundColor(NoctTheme.text)
                            }.buttonStyle(.plain)
                            if let m = saveMsg { Text(verbatim: m).font(.caption).foregroundColor(NoctTheme.secondaryText) }
                        }.padding(12)
                    }
                    Button(action: { showPublic = true }) {
                        Label("View public brand page", systemImage: "eye").font(.subheadline.bold()).foregroundColor(TonightStyle.lilac)
                    }.buttonStyle(.plain)
                    BrandDangerZone(manager: manager, brand: b)
                }
                .padding(.horizontal).padding(.bottom, 40)
                .onAppear { if !didInit { didInit = true; about = b.about; website = b.website; instagram = b.instagram; tagline = b.tagline; cover = b.cover } }
                .onChange(of: coverItem) { _, it in
                    guard let it = it else { return }
                    Task {
                        if let d = try? await it.loadTransferable(type: Data.self), let ui = UIImage(data: d),
                           let j = ui.noctJPEG(maxDimension: 1200, maxBytes: 260_000) { cover = j.base64EncodedString() }
                        else { saveMsg = String(localized: "Couldn't read the photo.") }
                        coverItem = nil
                    }
                }
                .sheet(isPresented: $showRequest) { NoctSheetWrap { BrandLinkRequestSheet(manager: manager, side: .brand(b.id)) } }
                .sheet(isPresented: $showPublic) { NoctSheetWrap { BrandProfileView(manager: manager, brandId: b.id) } }
            } else {
                ProgressView().padding(.top, 80).frame(maxWidth: .infinity)
            }
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .task { await store.load() }
        .refreshable { await store.load() }
    }
}

// MARK: - MEKÂN / SANATÇI: MARKA İŞBİRLİKLERİ
enum BrandScope: Equatable {
    case venue(String), creator(String)
}

struct BrandCollabsView: View {
    @ObservedObject var manager: NoctManager
    let scope: BrandScope
    @ObservedObject private var store = BrandStore.shared
    @State private var showRequest = false

    private var links: [NoctBrandLink] {
        switch scope {
        case .venue(let v): return store.mine.filter { $0.venueId == v && ($0.targetType == "venue" || $0.targetType == "event") }
        case .creator(let c): return store.mine.filter { $0.creatorId == c }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Brand partnerships").font(.noct(30, .black)).foregroundColor(NoctTheme.text)
                    Text("Brands that support you show as a seal with their logo. Nothing is shown until you approve it, and you can end it any time.")
                        .font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                }.padding(.top, 8)
                Button(action: { showRequest = true }) {
                    Label("Add a brand", systemImage: "plus").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 46)
                        .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.white)
                }.buttonStyle(.plain)
                BrandPinPicker(scope: scope)
                BrandLinkLists(manager: manager, links: links, perspective: "target")
                if case .venue(let v) = scope { SeriesBrandsAtVenue(manager: manager, venueId: v) }
            }
            .padding(.horizontal).padding(.bottom, 40)
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .task { await store.load() }
        .refreshable { await store.load() }
        .sheet(isPresented: $showRequest) { NoctSheetWrap { BrandLinkRequestSheet(manager: manager, side: .target(scope)) } }
    }
}

/// Mekân: kendi etkinliklerindeki seri markalarını bu durakta gösterme
private struct SeriesBrandsAtVenue: View {
    @ObservedObject var manager: NoctManager
    let venueId: String
    @ObservedObject private var store = BrandStore.shared
    var body: some View {
        let biz = manager.currentUser?.ownedBusinesses.first { $0.id == venueId }
        let events = (biz?.events ?? []).filter { ($0.seriesId ?? "").isEmpty == false && $0.endTime > Date() }
        let sids = Set(events.compactMap(\.seriesId))
        let links = store.active.filter { $0.targetType == "series" && sids.contains($0.seriesId) }
        if let b = biz, !links.isEmpty {
            NoctListSection(title: "SERIES BRANDS ON YOUR EVENTS", footer: "These brands support a series that plays at your venue. Turn one off to hide its seal on your events.") {
                ForEach(Array(links.enumerated()), id: \.element.id) { i, l in
                    if i > 0 { NoctRowDivider(inset: 14) }
                    let evs = events.filter { $0.seriesId == l.seriesId }
                    let shown = evs.contains { !($0.hideSeriesBrands ?? []).contains(l.brandId) }
                    Toggle(isOn: Binding(get: { shown }, set: { on in
                        let updated = b.events.map { e -> NoctEvent in
                            guard e.seriesId == l.seriesId else { return e }
                            var x = e
                            var h = Set(x.hideSeriesBrands ?? [])
                            if on { h.remove(l.brandId) } else { h.insert(l.brandId) }
                            x.hideSeriesBrands = h.isEmpty ? nil : Array(h)
                            return x
                        }
                        manager.updateVenueEvents(bizId: b.id, events: updated)
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: l.brandName).font(.subheadline.bold()).foregroundColor(NoctTheme.text)
                            Text(verbatim: "\(l.kind?.label ?? "") · \(l.targetName)").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                    }.tint(TonightStyle.lilac).padding(.horizontal, 14).padding(.vertical, 10)
                }
            }
        }
    }
}

/// Bekleyen (bana gelen / gönderilen), aktif ve geçmiş bağlantılar
struct BrandLinkLists: View {
    @ObservedObject var manager: NoctManager
    let links: [NoctBrandLink]
    let perspective: String        // "brand" / "target"
    @ObservedObject private var store = BrandStore.shared
    @State private var open: IdBox?

    var body: some View {
        let incoming = Set(store.incoming(perspective).map(\.id))
        let waiting = links.filter { incoming.contains($0.id) }
        let sent = links.filter { $0.status == "pending" && !incoming.contains($0.id) }
        let live = links.filter { $0.status == "active" && $0.endAt > Date() }
        let past = links.filter { !($0.status == "pending" || ($0.status == "active" && $0.endAt > Date())) }
        VStack(alignment: .leading, spacing: 20) {
            section("WAITING FOR YOU", waiting)
            section("SENT", sent)
            section("ACTIVE", live)
            section("PAST", past)
            if links.isEmpty {
                NoctEmptyState(icon: "seal", title: "No partnerships yet").padding(.top, 10)
            }
        }
        .navigationDestination(item: $open) { l in BrandLinkDetailView(manager: manager, linkId: l.id, perspective: perspective) }
    }

    @ViewBuilder
    private func section(_ t: LocalizedStringKey, _ list: [NoctBrandLink]) -> some View {
        if !list.isEmpty {
            NoctListSection(title: t, trailing: "\(list.count)") {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, l in
                    if i > 0 { NoctRowDivider(inset: 60) }
                    Button(action: { open = IdBox(id: l.id) }) {
                        HStack(spacing: 12) {
                            if let b = store.brand(l.brandId) { NoctBrandSeal(brand: b, size: .small) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: "\(l.brandName) → \(l.targetName)").font(.noct(15, .semibold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                Text(verbatim: "\(l.kind?.label ?? "") · \(l.dateText)").font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                            }
                            Spacer()
                            Text(verbatim: l.statusLabel).font(.noct(10, .heavy)).foregroundColor(l.statusColor)
                        }.padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - BAĞLANTI DETAYI: onay / ret / bitir + denetim kaydı
struct BrandLinkDetailView: View {
    @ObservedObject var manager: NoctManager
    let linkId: String
    let perspective: String
    @ObservedObject private var store = BrandStore.shared
    @State private var log: [NoctBrandLogEntry] = []
    @State private var users: [String: User] = [:]
    @State private var note = ""
    @State private var busy = false
    @State private var error: String?
    @State private var confirmEnd = false

    private var l: NoctBrandLink? { store.mine.first { $0.id == linkId } }

    var body: some View {
        ScrollView {
            if let l = l {
                let b = store.brand(l.brandId)
                let incoming = l.status == "pending" && l.createdSide != perspective
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 14) {
                        if let b = b { NoctBrandSeal(brand: b, kind: l.kind, size: .large) }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(verbatim: "\(l.brandName) — \(l.kind?.sentence ?? "")").font(.noct(19, .black)).foregroundColor(NoctTheme.text)
                                .fixedSize(horizontal: false, vertical: true)
                            Text(verbatim: l.targetName).font(.subheadline.bold()).foregroundColor(TonightStyle.lilac)
                        }
                    }.padding(.top, 8)
                    NoctListSection(title: "DETAILS") {
                        kv("Status", l.statusLabel, color: l.statusColor)
                        NoctRowDivider(inset: 14)
                        kv("Dates", l.dateText)
                        NoctRowDivider(inset: 14)
                        kv("Requested by", l.createdSide == "brand" ? l.brandName : l.targetName)
                        if !l.note.isEmpty { NoctRowDivider(inset: 14); kv("Note", l.note) }
                        if !l.endReason.isEmpty { NoctRowDivider(inset: 14); kv("End note", l.endReason) }
                    }
                    if l.status == "pending" && incoming {
                        NoctField(prompt: "Reason (optional, if you decline)", text: $note)
                        HStack(spacing: 8) {
                            Button(action: { act("brandLinkRespond", ["linkId": l.id, "accept": true]) }) {
                                Text("Approve").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 46)
                                    .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.white)
                            }.buttonStyle(.plain)
                            Button(action: { act("brandLinkRespond", ["linkId": l.id, "accept": false, "note": note]) }) {
                                Text("Decline").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 46)
                                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.red)
                            }.buttonStyle(.plain)
                        }.disabled(busy)
                        Text("Once approved, the seal shows on the cards for these dates as a commercial partnership.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    } else if l.status == "pending" || (l.status == "active" && l.endAt > Date()) {
                        Button(action: { noctPresent { confirmEnd = true } }) {
                            Text(l.status == "pending" ? "Withdraw request" : "End partnership").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 46)
                                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.red)
                        }.buttonStyle(.plain).disabled(busy)
                    }
                    if let e = error { Text(verbatim: e).font(.caption).foregroundColor(.red) }

                    if l.status == "pending" || l.status == "active" { BrandSealCheck(manager: manager, link: l) }
                    if l.status != "rejected" { BrandLinkStatsSection(manager: manager, link: l, perspective: perspective) }

                    NoctListSection(title: "HISTORY", footer: "This record can't be edited or deleted.") {
                        ForEach(Array(log.enumerated()), id: \.element.id) { i, e in
                            if i > 0 { NoctRowDivider(inset: 14) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: e.actionLabel).font(.subheadline.bold()).foregroundColor(NoctTheme.text)
                                Text(verbatim: "\(e.at.formatted(.dateTime.day().month(.abbreviated).year().hour().minute())) · \(e.by.isEmpty ? "Noct" : "@" + (users[e.by]?.username ?? "…")) (\(e.sideLabel))")
                                    .font(.caption).foregroundColor(NoctTheme.secondaryText)
                                if !e.note.isEmpty { Text(verbatim: "“\(e.note)”").font(.caption).italic().foregroundColor(NoctTheme.secondaryText) }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).padding(.vertical, 10)
                        }
                        if log.isEmpty { Text("Loading…").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(14) }
                    }
                }
                .padding(.horizontal).padding(.bottom, 40)
                .noctSheet(isPresented: $confirmEnd) { close in
                    NoctActionSheet(close: close, actions: [
                        NoctSheetAction(icon: "xmark.seal.fill", title: l.status == "pending" ? "Withdraw request" : "End partnership",
                                        subtitle: "The seal disappears right away", destructive: true) {
                            act("brandLinkEnd", ["linkId": l.id, "note": note])
                        }
                    ]) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(l.status == "pending" ? "Withdraw this request?" : "End this partnership?").font(.noct(22, .heavy)).foregroundColor(NoctTheme.text)
                            TextField("Note for the other side (optional)", text: $note).foregroundColor(NoctTheme.text)
                                .padding(12).background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                NoctEmptyState(icon: "seal", title: "Not found").padding(.top, 60)
            }
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .task(id: l?.status) {
            log = await store.log(linkId)
            users = await manager.fetchUsers(log.map(\.by).filter { !$0.isEmpty })
        }
    }

    private func kv(_ k: LocalizedStringKey, _ v: String, color: Color = NoctTheme.text) -> some View {
        HStack(alignment: .top) {
            Text(k).font(.subheadline).foregroundColor(NoctTheme.secondaryText)
            Spacer(minLength: 12)
            Text(verbatim: v).font(.subheadline.bold()).foregroundColor(color).multilineTextAlignment(.trailing)
        }.padding(.horizontal, 14).padding(.vertical, 11)
    }

    private func act(_ type: String, _ ref: [String: Any]) {
        busy = true; error = nil
        Task {
            error = await store.call(type, ref)
            busy = false
            if error == nil { HapticManager.shared.simpleSuccess(); note = "" }
        }
    }
}

// MARK: - YENİ BAĞLANTI TALEBİ
enum BrandRequestSide: Equatable {
    case brand(String)          // marka yöneticisi gönderiyor
    case target(BrandScope)     // mekân / sanatçı gönderiyor
}

struct BrandLinkRequestSheet: View {
    @ObservedObject var manager: NoctManager
    let side: BrandRequestSide
    @ObservedObject private var store = BrandStore.shared
    @ObservedObject private var seriesStore = SeriesStore.shared
    @Environment(\.dismiss) private var dismiss

    @State private var targetType = "event"
    @State private var q = ""
    @State private var venue: NoctSpot?
    @State private var event: NoctEvent?
    @State private var creator: NoctCreator?
    @State private var series: NoctSeries?
    @State private var brandId: String?
    @State private var kind: BrandLinkKind = .eventSponsor
    @State private var start = Calendar.current.startOfDay(for: Date())
    @State private var end = Calendar.current.date(byAdding: .month, value: 3, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    @State private var note = ""
    @State private var sending = false
    @State private var error: String?
    @State private var didInit = false

    private var types: [(String, String, String)] {
        switch side {
        case .brand: return [("event", String(localized: "Event"), "calendar"), ("venue", String(localized: "Venue"), "building.2.fill"),
                             ("artist", String(localized: "Artist"), "music.mic"), ("series", String(localized: "Series"), "point.3.connected.trianglepath.dotted")]
        case .target(.venue): return [("event", String(localized: "One event"), "calendar"), ("venue", String(localized: "The venue"), "building.2.fill")]
        case .target(.creator): return [("artist", String(localized: "My profile"), "music.mic"), ("series", String(localized: "A series"), "point.3.connected.trianglepath.dotted")]
        }
    }

    var body: some View {
        NoctPage(title: "Partnership request", onClose: { dismiss() }) {
            if case .target = side { brandPicker }
            else if case .brand(let id) = side, let b = store.brand(id) {
                HStack(spacing: 10) { NoctBrandSeal(brand: b, size: .small); Text(verbatim: b.name).font(.headline).foregroundColor(NoctTheme.text) }
            }

            NoctStepTitle(n: 2, title: "WHAT DOES THE BRAND SUPPORT?", done: targetReady)
            NoctFlowLayout {
                ForEach(types, id: \.0) { t in
                    NoctChip(text: t.1, icon: t.2, on: targetType == t.0) {
                        targetType = t.0; event = nil; series = nil
                        if case .brand = side { venue = nil; creator = nil }
                        kind = BrandLinkKind.kinds(for: t.0).first ?? .eventSponsor
                    }
                }
            }
            targetPicker

            NoctStepTitle(n: 3, title: "TYPE", done: true)
            NoctFlowLayout {
                ForEach(BrandLinkKind.kinds(for: targetType)) { k in NoctChip(text: k.label, on: kind == k) { kind = k } }
            }

            NoctStepTitle(n: 4, title: "DATES", done: end > start)
            VStack(spacing: 0) {
                DatePicker("Starts", selection: $start, displayedComponents: [.date]).padding(.horizontal, 14).padding(.vertical, 8)
                NoctRowDivider(inset: 14)
                DatePicker("Ends", selection: $end, in: start..., displayedComponents: [.date]).padding(.horizontal, 14).padding(.vertical, 8)
            }
            .tint(TonightStyle.lilac).foregroundColor(NoctTheme.text)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text("At most 12 months. The seal is removed automatically at the end.").font(.caption).foregroundColor(NoctTheme.secondaryText)

            NoctField(prompt: "Note for the other side (optional)", text: $note, multiline: true)
            if let e = error { Text(verbatim: e).font(.caption).foregroundColor(.red) }
            Button(action: send) {
                HStack { if sending { ProgressView().tint(.white) }; Text("Send for approval").font(.subheadline.bold()) }
                    .frame(maxWidth: .infinity).frame(height: 46)
                    .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14)).foregroundColor(.white)
                    .opacity(canSend ? 1 : 0.4)
            }.buttonStyle(.plain).disabled(!canSend)
            Text("Nothing is shown until the other side approves. It's labelled as a commercial partnership.").font(.caption).foregroundColor(NoctTheme.secondaryText)
        }
        .task {
            await store.loadIfNeeded(); await seriesStore.loadPublished()
            guard !didInit else { return }
            didInit = true
            targetType = types.first?.0 ?? "event"
            kind = BrandLinkKind.kinds(for: targetType).first ?? .eventSponsor
            switch side {
            case .target(.venue(let v)): venue = manager.activeHotspots.first { $0.id == v }
            case .target(.creator(let c)): creator = manager.creator(c); await seriesStore.loadFor(c)
            default: break
            }
        }
    }

    private var brandPicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoctStepTitle(n: 1, title: "BRAND", done: brandId != nil)
            if let id = brandId, let b = store.brand(id) {
                HStack(spacing: 12) {
                    NoctBrandSeal(brand: b, size: .medium)
                    Text(verbatim: b.name).font(.headline).foregroundColor(NoctTheme.text)
                    Spacer()
                    Button("Change") { brandId = nil }.font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                }.padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16))
            } else {
                NoctSearchField(text: $q, prompt: "Search verified brands")
                let t = q.trimmingCharacters(in: .whitespaces)
                let list = store.liveBrands.filter { t.isEmpty || $0.name.localizedCaseInsensitiveContains(t) }.prefix(12)
                VStack(spacing: 0) {
                    ForEach(Array(list)) { b in
                        Button(action: { brandId = b.id; q = "" }) {
                            HStack(spacing: 10) {
                                NoctBrandSeal(brand: b, size: .small)
                                Text(verbatim: b.name).font(.subheadline.bold()).foregroundColor(NoctTheme.text)
                                Spacer()
                            }.padding(.horizontal, 12).padding(.vertical, 8).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                    if list.isEmpty { Text("No verified brands found. Brands join Noct by writing to us.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(12) }
                }.background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16))
            }
        }
    }

    @ViewBuilder
    private var targetPicker: some View {
        let t = q.trimmingCharacters(in: .whitespaces)
        switch targetType {
        case "event", "venue":
            if let v = venue {
                selected(v.name, sub: [v.areaDistrict, v.areaProvince].filter { !$0.isEmpty }.joined(separator: ", "), img: v.img) {
                    if case .brand = side { venue = nil; event = nil }
                }
                if targetType == "event" {
                    let evs = v.events.activeEvents.filter { !$0.cancelled && $0.endTime > Date() }.sorted { $0.startTime < $1.startTime }
                    VStack(spacing: 0) {
                        ForEach(evs) { e in
                            Button(action: { event = e; start = Calendar.current.startOfDay(for: Date()); end = e.endTime }) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(verbatim: e.title).font(.subheadline.bold()).foregroundColor(NoctTheme.text).lineLimit(1)
                                        Text(verbatim: e.timeText).font(.caption2).foregroundColor(NoctTheme.secondaryText)
                                    }
                                    Spacer()
                                    if event?.id == e.id { Image(systemName: "checkmark.circle.fill").foregroundColor(TonightStyle.lilac) }
                                }.padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if evs.isEmpty { Text("No upcoming events here.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(12) }
                    }.background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16))
                }
            } else {
                NoctSearchField(text: $q, prompt: "Search venues")
                let list = manager.activeHotspots.filter { $0.isManaged && (t.isEmpty || $0.name.localizedCaseInsensitiveContains(t)) }
                    .sorted { $0.name < $1.name }.prefix(t.isEmpty ? 6 : 20)
                pickList(Array(list).map { ($0.id, $0.name, $0.areaProvince, $0.img) }) { id in venue = manager.activeHotspots.first { $0.id == id }; q = "" }
            }
        case "artist":
            if let c = creator {
                selected(c.name, sub: c.kindLabel, img: c.img ?? "") { if case .brand = side { creator = nil } }
            } else {
                NoctSearchField(text: $q, prompt: "Search artists")
                let list = manager.creators.filter { !$0.isManager && (t.isEmpty || $0.name.localizedCaseInsensitiveContains(t)) }.sorted { $0.name < $1.name }.prefix(t.isEmpty ? 6 : 20)
                pickList(Array(list).map { ($0.id, $0.name, $0.kindLabel, $0.img ?? "") }) { id in creator = manager.creator(id); q = "" }
            }
        default:
            if let s = series {
                selected(s.title, sub: s.ownerName, img: s.poster) { series = nil }
            } else {
                let pool: [NoctSeries] = {
                    if case .target(.creator(let c)) = side { return seriesStore.forCreator(c) }
                    return seriesStore.published
                }()
                NoctSearchField(text: $q, prompt: "Search series")
                let list = pool.filter { t.isEmpty || $0.title.localizedCaseInsensitiveContains(t) }.prefix(20)
                pickList(Array(list).map { ($0.id, $0.title, $0.ownerName, $0.poster) }) { id in series = pool.first { $0.id == id }; q = "" }
            }
        }
    }

    private func selected(_ name: String, sub: String, img: String, onChange: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            ProfileCircle(imgBase64: img, size: 40, fallbackIcon: "star.fill")
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: name).font(.headline).foregroundColor(NoctTheme.text).lineLimit(1)
                if !sub.isEmpty { Text(verbatim: sub).font(.caption).foregroundColor(NoctTheme.secondaryText) }
            }
            Spacer()
            if case .brand = side { Button("Change", action: onChange).font(.caption.bold()).foregroundColor(TonightStyle.lilac) }
            else if targetType == "series" { Button("Change", action: onChange).font(.caption.bold()).foregroundColor(TonightStyle.lilac) }
        }.padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private func pickList(_ items: [(String, String, String, String)], pick: @escaping (String) -> Void) -> some View {
        VStack(spacing: 0) {
            ForEach(items, id: \.0) { it in
                Button(action: { pick(it.0) }) {
                    HStack(spacing: 10) {
                        ProfileCircle(imgBase64: it.3, size: 32, fallbackIcon: "star.fill")
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: it.1).font(.subheadline.bold()).foregroundColor(NoctTheme.text).lineLimit(1)
                            if !it.2.isEmpty { Text(verbatim: it.2).font(.caption2).foregroundColor(NoctTheme.secondaryText) }
                        }
                        Spacer()
                    }.padding(.horizontal, 12).padding(.vertical, 8).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
            if items.isEmpty { Text("Nothing found.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(12) }
        }.background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16))
    }

    private var targetReady: Bool {
        switch targetType {
        case "event": return venue != nil && event != nil
        case "venue": return venue != nil
        case "artist": return creator != nil
        default: return series != nil
        }
    }
    private var canSend: Bool {
        guard !sending, targetReady, end > start, end > Date() else { return false }
        if case .target = side { return brandId != nil }
        return true
    }

    private func send() {
        var ref: [String: Any] = ["kind": kind.rawValue, "startAt": start.timeIntervalSince1970 * 1000, "endAt": end.timeIntervalSince1970 * 1000,
                                  "note": String(note.prefix(200))]
        switch side {
        case .brand(let id): ref["side"] = "brand"; ref["brandId"] = id
        case .target: ref["side"] = "target"; ref["brandId"] = brandId ?? ""
        }
        switch targetType {
        case "event": ref["venueId"] = venue?.id ?? ""; ref["eventId"] = event?.id.uuidString ?? ""
        case "venue": ref["venueId"] = venue?.id ?? ""
        case "artist": ref["creatorId"] = creator?.id ?? ""
        default: ref["seriesId"] = series?.id ?? ""
        }
        sending = true; error = nil
        Task {
            error = await store.call("brandLinkRequest", ref)
            sending = false
            if error == nil { HapticManager.shared.simpleSuccess(); dismiss() }
        }
    }
}


/// Marka yöneticisi: marka sayfası ziyaretleri
private struct BrandPageStatsRow: View {
    let brandId: String
    @State private var v: (Int, Int) = (0, 0)
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "chart.bar.fill").foregroundStyle(TonightStyle.grad)
            VStack(alignment: .leading, spacing: 1) {
                Text("Brand page visits").font(.subheadline.bold()).foregroundColor(NoctTheme.text)
                Text("\(v.1) in the last 7 days").font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
            Spacer()
            Text(verbatim: "\(v.0)").font(.noct(22, .black)).foregroundColor(NoctTheme.text)
        }
        .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .task { v = await BrandStore.shared.stats("b_" + brandId) }
    }
}


/// Damga görünüyor mu, görünmüyorsa neden: tek tek kontrol
struct BrandSealCheck: View {
    @ObservedObject var manager: NoctManager
    let link: NoctBrandLink
    @ObservedObject private var store = BrandStore.shared

    var body: some View {
        let b = store.brand(link.brandId)
        let country = link.venueId.isEmpty ? link.countryCode : (store.venueCountry(link.venueId).isEmpty ? link.countryCode : store.venueCountry(link.venueId))
        let checks: [(Bool, String)] = [
            (link.status == "active", link.status == "active" ? String(localized: "Approved by both sides") : String(localized: "Waiting for the other side to approve")),
            (b?.verified == true && b?.status == "active", b?.verified == true && b?.status == "active" ? String(localized: "Brand is verified") : String(localized: "Brand isn't verified or is suspended (Noct)")),
            (!(b?.logo.isEmpty ?? true), !(b?.logo.isEmpty ?? true) ? String(localized: "Logo uploaded") : String(localized: "Brand logo is missing (Noct)")),
            (link.isLiveNow || link.status != "active", link.endAt <= Date() ? String(localized: "The end date has passed")
                : (link.isLiveNow || link.status != "active" ? String(localized: "Dates are fine") : String(localized: "Starts on \(link.startAt.formatted(.dateTime.day().month(.wide)))"))),
            (b.map { store.allowed($0, targetCountry: country) } ?? true, String(localized: "Allowed in this country"))
        ]
        let ok = checks.allSatisfy(\.0)
        NoctListSection(title: "SEAL", footer: ok ? "The seal is on the cards now. Pull down to refresh if you don't see it." : nil) {
            ForEach(Array(checks.enumerated()), id: \.offset) { i, c in
                if i > 0 { NoctRowDivider(inset: 44) }
                HStack(spacing: 10) {
                    Image(systemName: c.0 ? "checkmark.circle.fill" : "xmark.circle.fill").foregroundColor(c.0 ? .green : .orange)
                    Text(verbatim: c.1).font(.subheadline).foregroundColor(NoctTheme.text)
                    Spacer()
                }.padding(.horizontal, 14).padding(.vertical, 9)
            }
        }
    }
}


/// Profilde (sanatçı kartı / mekân sayfası) öne çıkacak 2 damgayı sahibi seçer
private struct BrandPinPicker: View {
    let scope: BrandScope
    @ObservedObject private var store = BrandStore.shared
    @State private var error: String?
    private var key: String {
        switch scope { case .venue(let v): return "venue:" + v; case .creator(let c): return "artist:" + c }
    }
    var body: some View {
        let live = store.active.filter { $0.targetKey == key && $0.isLiveNow }
        let liveIds = Set(live.map(\.id))
        let pinned = (BrandStore.pinId(key).flatMap { store.pins[$0] } ?? []).filter { liveIds.contains($0) }
        if live.count > 1 {
            NoctListSection(title: "SHOWN ON YOUR PROFILE", trailing: "\(pinned.count)/2",
                            footer: "Pick the 2 seals that show first. The others are behind “+”, all of them open with a tap.") {
                ForEach(Array(live.enumerated()), id: \.element.id) { i, l in
                    if i > 0 { NoctRowDivider(inset: 60) }
                    let on = pinned.contains(l.id)
                    Button(action: {
                        var next = pinned
                        if on { next.removeAll { $0 == l.id } } else { next.append(l.id); if next.count > 2 { next.removeFirst() } }
                        Task { error = await store.setPins(key, next) }
                    }) {
                        HStack(spacing: 12) {
                            if let b = store.brand(l.brandId) { NoctBrandSeal(brand: b, size: .small) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: l.brandName).font(.noct(15, .semibold)).foregroundColor(NoctTheme.text)
                                Text(verbatim: l.kind?.label ?? "").font(.caption).foregroundColor(NoctTheme.secondaryText)
                            }
                            Spacer()
                            Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                                .foregroundStyle(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText.opacity(0.5)))
                        }.padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if let e = error { Text(verbatim: e).font(.caption).foregroundColor(.red) }
        }
    }
}


/// Sanatçı profilinde: kendi markaları (sponsor değil, kurucusu olduğu markalar)
struct CreatorOwnBrandsStrip: View {
    @ObservedObject var manager: NoctManager
    let creatorId: String
    @ObservedObject private var store = BrandStore.shared
    @State private var open: IdBox?
    var body: some View {
        let list = store.ownBrands(creatorId, ownerUid: manager.creator(creatorId)?.ownerId)
        Group {
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("OWN BRANDS").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(list) { b in
                                Button(action: { open = IdBox(id: b.id) }) {
                                    HStack(spacing: 10) {
                                        NoctBrandSeal(brand: b, size: .small)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(verbatim: b.name).font(.noct(14, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                            Text(b.tagline.isEmpty ? String(localized: "Own brand") : b.tagline)
                                                .font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                                        }
                                    }
                                    .padding(.leading, 8).padding(.trailing, 14).padding(.vertical, 8)
                                    .background(NoctTheme.surface, in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(Text(verbatim: b.name))
                                .accessibilityHint(Text("Own brand"))
                            }
                        }
                    }
                }
                .sheet(item: $open) { x in NoctSheetWrap { BrandProfileView(manager: manager, brandId: x.id) } }
            }
        }
        .task { await store.loadIfNeeded() }
    }
}


// MARK: - MARKA EKİBİ (sahipler yöneticileri ekler / çıkarır; markanın kendi çalışanları)
struct BrandTeamSection: View {
    @ObservedObject var manager: NoctManager
    let brand: NoctBrand
    @ObservedObject private var store = BrandStore.shared
    @State private var users: [String: User] = [:]
    @State private var username = ""
    @State private var inviteRole = "employee"
    @State private var busy = false
    @State private var msg: String?
    @State private var menuFor: IdBox?
    private var me: String? { Auth.auth().currentUser?.uid }
    private var iOwn: Bool { brand.isOwner(me) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            NoctListSection(title: "BRAND TEAM", trailing: "\(brand.managerIds.count)",
                            footer: "Owners add and remove people and can close the brand. Managers handle partnerships, the brand page and statistics.") {
                ForEach(Array(brand.managerIds.enumerated()), id: \.element) { i, uid in
                    if i > 0 { NoctRowDivider(inset: 60) }
                    Button(action: { if iOwn || uid == me { menuFor = IdBox(id: uid) } }) {
                        HStack(spacing: 12) {
                            ProfileCircle(imgBase64: users[uid]?.profileImgBase64 ?? "", size: 36, fallbackIcon: "person.fill")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: users[uid].map { "@" + $0.username } ?? "…").font(.noct(15, .semibold)).foregroundColor(NoctTheme.text)
                                Text(verbatim: brand.roleLabel(uid)).font(.caption).foregroundColor(brand.isOwner(uid) ? TonightStyle.lilac : NoctTheme.secondaryText)
                            }
                            Spacer()
                            if uid == me { Text("You").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText) }
                            if iOwn || uid == me { Image(systemName: "ellipsis").foregroundColor(NoctTheme.secondaryText) }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                ForEach(brand.inviteIds, id: \.self) { uid in
                    NoctRowDivider(inset: 60)
                    HStack(spacing: 12) {
                        ProfileCircle(imgBase64: users[uid]?.profileImgBase64 ?? "", size: 36, fallbackIcon: "person.fill").opacity(0.6)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: users[uid].map { "@" + $0.username } ?? "…").font(.noct(15, .semibold)).foregroundColor(NoctTheme.text.opacity(0.7))
                            Text(verbatim: NoctBrand.roleName(brand.inviteRoles[uid] ?? "employee") + " · " + String(localized: "waiting to accept")).font(.caption).foregroundColor(.orange)
                        }
                        Spacer()
                        if iOwn {
                            Button("Withdraw") { run("cancelInvite", ["uid": uid]) }.font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 10)
                }
            }
            if iOwn && brand.status != "closed" {
                VStack(alignment: .leading, spacing: 10) {
                    NoctUserPicker(text: $username, prompt: "username", excludeIds: brand.managerIds + brand.inviteIds)
                    Text("THEIR ROLE AT THE BRAND").font(.noct(11, .heavy)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    NoctFlowLayout {
                        ForEach(CreatorApplySheet.brandRoles, id: \.0) { r in
                            NoctChip(text: r.1, on: inviteRole == r.0) { inviteRole = r.0 }
                        }
                    }
                    Text(inviteRole == "owner" ? "Owners can also add and remove people and close the brand." : "Handles partnerships, the brand page and statistics.")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText)
                    Button(action: { run("invite", ["username": username, "role": inviteRole]) { username = ""; inviteRole = "employee" } }) {
                        Text("Send invite").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 44)
                            .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 12)).foregroundColor(.white)
                    }.buttonStyle(.plain).disabled(busy || username.trimmingCharacters(in: .whitespaces).isEmpty)
                    .opacity(username.trimmingCharacters(in: .whitespaces).isEmpty ? 0.5 : 1)
                    Text("They get a notification and join once they accept.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
                .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            if let m = msg { Text(verbatim: m).font(.caption).foregroundColor(.orange) }
        }
        .task(id: brand.managerIds + brand.inviteIds) { users = await manager.publicUsers(brand.managerIds + brand.inviteIds) }
        .noctSheet(item: $menuFor) { box, close in
            let uid = box.id
            let isMe = uid == me
            NoctActionSheet(close: close, actions: actions(uid, isMe)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: users[uid].map { "@" + $0.username } ?? "").font(.noct(20, .black)).foregroundColor(NoctTheme.text)
                    Text(verbatim: brand.roleLabel(uid)).font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
            }
        }
    }

    private func actions(_ uid: String, _ isMe: Bool) -> [NoctSheetAction] {
        var a: [NoctSheetAction] = []
        if iOwn {
            let current = brand.isOwner(uid) ? "owner" : (brand.memberRoles[uid] ?? "")
            for r in CreatorApplySheet.brandRoles {
                a.append(NoctSheetAction(icon: r.0 == "owner" ? "crown.fill" : "person.fill", title: LocalizedStringKey(r.1),
                                         subtitle: r.0 == "owner" ? "Can add people and close the brand" : nil,
                                         selected: current == r.0) {
                    if current != r.0 { run("setRole", ["uid": uid, "role": r.0]) }
                })
            }
            if !isMe { a.append(NoctSheetAction(icon: "person.fill.xmark", title: "Remove from team", destructive: true) { run("remove", ["uid": uid]) }) }
        }
        if isMe {
            a.append(NoctSheetAction(icon: "rectangle.portrait.and.arrow.right", title: "Leave this brand", destructive: true) { run("remove", ["uid": uid]) })
        }
        return a
    }

    private func run(_ action: String, _ extra: [String: Any], done: (() -> Void)? = nil) {
        busy = true; msg = nil
        Task {
            if let e = await store.team(brand.id, action, extra) { msg = e } else { done?(); HapticManager.shared.lightImpact() }
            busy = false
        }
    }
}

/// Markayı kapat (sadece sahip): damgalar ve sayfa kalkar, tüm işbirlikleri biter
struct BrandDangerZone: View {
    @ObservedObject var manager: NoctManager
    let brand: NoctBrand
    @ObservedObject private var store = BrandStore.shared
    @State private var ask = false
    @State private var msg: String?
    var body: some View {
        if brand.isOwner(Auth.auth().currentUser?.uid) && brand.status != "closed" {
            VStack(alignment: .leading, spacing: 8) {
                Button(action: { noctPresent { ask = true } }) {
                    Label("Close brand profile", systemImage: "lock.fill").font(.subheadline.bold()).foregroundColor(.red)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain)
                if let m = msg { Text(verbatim: m).font(.caption).foregroundColor(.orange) }
            }
            .noctSheet(isPresented: $ask) { close in
                NoctActionSheet(close: close, actions: [
                    NoctSheetAction(icon: "lock.fill", title: "Close brand profile", subtitle: "This ends every partnership", destructive: true) {
                        Task { msg = await store.team(brand.id, "close") }
                    }
                ]) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Close \(brand.name)?").font(.noct(20, .black)).foregroundColor(NoctTheme.text)
                        Text("Its seals and page disappear right away, every active or waiting partnership ends and partners are told. To open it again, write to Noct.")
                            .font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
    }
}

/// Ayarlar: marka ekibi daveti (kabul / ret)
struct BrandInviteRow: View {
    let brand: NoctBrand
    @ObservedObject private var store = BrandStore.shared
    @State private var busy = false
    var body: some View {
        HStack(spacing: 12) {
            NoctBrandSeal(brand: brand, size: .small)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: brand.name).font(.noct(15, .semibold)).foregroundColor(NoctTheme.text)
                Text(verbatim: String(localized: "Brand team invite") + " · " + NoctBrand.roleName(brand.inviteRoles[Auth.auth().currentUser?.uid ?? ""] ?? "employee")).font(.caption).foregroundColor(.orange)
            }
            Spacer()
            Button("Decline") { busy = true; Task { _ = await store.team(brand.id, "decline"); busy = false } }
                .font(.caption.bold()).foregroundColor(NoctTheme.secondaryText).disabled(busy)
            Button("Join") { busy = true; Task { _ = await store.team(brand.id, "accept"); busy = false } }
                .font(.caption.bold()).foregroundColor(.white).padding(.horizontal, 12).frame(height: 30)
                .background(TonightStyle.grad, in: Capsule()).disabled(busy)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}


/// Marka yönetimi: logo, zemin, damga şekli ve sektör.
/// Zemin ve damga şekli hemen değişir; yeni logo ve sektör Noct onaylayınca geçer (başka markanın logosu kullanılmasın, kısıtlı sektörler atlatılmasın).
struct BrandLookSection: View {
    let brand: NoctBrand
    @ObservedObject private var store = BrandStore.shared
    @State private var logo = ""
    @State private var bg = "light"
    @State private var shape = "round"
    @State private var sector = ""
    @State private var showSectors = false
    @State private var didInit = false
    @State private var busy = false
    @State private var msg: String?

    var body: some View {
        NoctListSection(title: "LOGO AND SEAL", footer: "Background and seal shape change right away. A new logo or sector shows after Noct checks it, usually within a day.") {
            VStack(alignment: .leading, spacing: 14) {
                if let cr = brand.changeRequest {
                    Label((cr["logo"] as? String).map { _ in String(localized: "New logo waiting for Noct's check") } ?? String(localized: "Sector change waiting for Noct's check"),
                          systemImage: "hourglass").font(.caption.bold()).foregroundColor(.orange)
                }
                BrandLogoEditor(name: brand.name, logo: $logo, logoBg: $bg, logoShape: $shape)
                Button(action: { withAnimation { showSectors.toggle() } }) {
                    HStack {
                        Text("Sector").font(.noct(14, .semibold)).foregroundColor(NoctTheme.secondaryText)
                        Spacer()
                        Text(verbatim: NoctBrandSectors.label(sector)).font(.noct(14, .bold)).foregroundColor(NoctTheme.text)
                        Image(systemName: showSectors ? "chevron.up" : "chevron.down").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                    }
                }.buttonStyle(.plain)
                if showSectors {
                    NoctFlowLayout {
                        ForEach(NoctBrandSectors.all, id: \.key) { s in
                            NoctChip(text: s.label, on: sector == s.key) { sector = s.key; withAnimation { showSectors = false } }
                        }
                    }
                }
                Button(action: save) {
                    Text(busy ? "Saving…" : "Save").font(.subheadline.bold()).frame(maxWidth: .infinity).frame(height: 42)
                        .background(changed ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: RoundedRectangle(cornerRadius: 12))
                        .foregroundColor(.white)
                }.buttonStyle(.plain).disabled(!changed || busy)
                if let m = msg { Text(verbatim: m).font(.caption).foregroundColor(NoctTheme.secondaryText) }
            }.padding(12)
        }
        .onAppear {
            guard !didInit else { return }
            didInit = true; logo = brand.logo; bg = brand.logoBg; shape = brand.logoShape; sector = brand.sector
        }
    }

    private var changed: Bool { logo != brand.logo || bg != brand.logoBg || shape != brand.logoShape || sector != brand.sector }

    private func save() {
        busy = true; msg = nil
        Task {
            let e = await store.saveLook(brand.id, logoBg: bg, logoShape: shape,
                                         newLogo: logo != brand.logo ? logo : nil,
                                         newSector: sector != brand.sector ? sector : nil)
            msg = e ?? ((logo != brand.logo || sector != brand.sector) ? String(localized: "Saved. The new logo or sector shows after Noct checks it.") : String(localized: "Saved"))
            busy = false
        }
    }
}


/// Profil kartının altında: kurucusu olduğu markalar sadece damgalarıyla (çerçevesiz, kartın altına basılmış gibi).
/// 6'dan fazlaysa yana kayar. Dokununca marka sayfası açılır.
struct CreatorFounderLine: View {
    @ObservedObject var manager: NoctManager
    let creatorId: String
    @ObservedObject private var store = BrandStore.shared
    @State private var open: IdBox?
    var body: some View {
        let list = store.ownBrands(creatorId, ownerUid: manager.creator(creatorId)?.ownerId)
        Group {
            if !list.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, b in
                            Button(action: { HapticManager.shared.lightImpact(); open = IdBox(id: b.id) }) {
                                NoctBrandSeal(brand: b, size: .medium)
                                    // Elle basılmış gibi: her damga hafif farklı açıyla
                                    .rotationEffect(.degrees([-4, 3, -2, 5, -3, 2][i % 6]))
                                    .padding(4)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(Text("Founder of \(b.name)"))
                        }
                    }
                    .padding(.horizontal, 2)
                }
                .scrollDisabled(list.count <= 6)
                .sheet(item: $open) { x in NoctSheetWrap { BrandProfileView(manager: manager, brandId: x.id) } }
            }
        }
        .task { await store.loadIfNeeded() }
    }
}


/// Marka sahibi sanatçıysa: "Bu benim markam" → sanatçı profilinde "Kurucusu olduğu marka" olarak görünür
struct BrandFounderToggle: View {
    @ObservedObject var manager: NoctManager
    let brand: NoctBrand
    @ObservedObject private var store = BrandStore.shared
    @State private var busy = false
    @State private var msg: String?
    var body: some View {
        if let a = manager.myArtist, !a.isManager, brand.isOwner(Auth.auth().currentUser?.uid) {
            let on = brand.founderCreatorIds.contains(a.id)
            VStack(alignment: .leading, spacing: 6) {
                Button(action: {
                    busy = true; msg = nil
                    Task {
                        msg = await store.team(brand.id, "founder", ["creatorId": a.id, "on": !on])
                        busy = false
                    }
                }) {
                    HStack(spacing: 12) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                            .foregroundStyle(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText.opacity(0.5)))
                        VStack(alignment: .leading, spacing: 2) {
                            Text("This is my own brand").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                            Text("It shows on \(a.name)'s profile under the Noct Pass, not as a sponsor.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                        Spacer(minLength: 0)
                        if busy { ProgressView() }
                    }
                    .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }.buttonStyle(.plain).disabled(busy)
                if !brand.isLive {
                    Text("It shows once Noct verifies the brand and its logo.").font(.caption).foregroundColor(.orange).padding(.horizontal, 4)
                }
                if let m = msg { Text(verbatim: m).font(.caption).foregroundColor(.orange).padding(.horizontal, 4) }
            }
        }
    }
}
