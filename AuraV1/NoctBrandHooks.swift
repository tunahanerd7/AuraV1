import SwiftUI

/// Etkinlik detayında: seri bağlantısı + marka damgaları (adıyla)
struct EventBrandSeriesBlock: View {
    var manager: NoctManager?
    let venueId: String
    let event: NoctEvent
    @State private var openSeries = false
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let sid = event.seriesId, !sid.isEmpty, let t = event.seriesTitle {
                Button(action: { openSeries = true }) {
                    HStack(spacing: 8) {
                        Image(systemName: "point.3.connected.trianglepath.dotted").font(.caption.bold()).foregroundStyle(TonightStyle.grad)
                        Text("Part of \(t)").font(.subheadline.bold()).foregroundColor(NoctTheme.text).lineLimit(1)
                        Text("All dates").font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                        Image(systemName: "chevron.right").font(.caption2.bold()).foregroundColor(TonightStyle.lilac)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(NoctTheme.surface, in: Capsule())
                }.buttonStyle(.plain).disabled(manager == nil)
                .sheet(isPresented: $openSeries) { NoctSheetWrap { if let m = manager { SeriesPageView(manager: m, seriesId: sid) } } }
            }
            BrandSealRow(keys: BrandStore.shared.eventKeys(venueId: venueId, event: event), country: BrandStore.shared.venueCountry(venueId),
                         hideBrandIds: event.hideSeriesBrands ?? [])
        }
    }
}

/// Ayarlar: organizatör / menajer ekibine davet
struct CreatorInviteRow: View {
    @ObservedObject var manager: NoctManager
    let creator: NoctCreator
    @State private var busy = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "person.3.fill").font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                .frame(width: 30, height: 30).background(Color.indigo.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: creator.name).font(.noct(15, .semibold)).foregroundColor(NoctTheme.text)
                Text("Team invite").font(.caption).foregroundColor(.orange)
            }
            Spacer()
            Button("Decline") { busy = true; Task { _ = await manager.declineCreatorInvite(creator); busy = false } }
                .font(.caption.bold()).foregroundColor(NoctTheme.secondaryText).disabled(busy)
            Button("Join") { busy = true; Task { _ = await manager.acceptCreatorInvite(creator); busy = false } }
                .font(.caption.bold()).foregroundColor(.white).padding(.horizontal, 12).frame(height: 30)
                .background(TonightStyle.grad, in: Capsule()).disabled(busy)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

/// Menajer profili: temsil ettiği sanatçılar (sanatçının kabul ettiği)
struct ManagerRosterStrip: View {
    @ObservedObject var manager: NoctManager
    let managerId: String
    @State private var open: IdBox?
    var body: some View {
        let list = manager.creators.filter { ($0.managerIds ?? []).contains(managerId) }
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("REPRESENTS").font(.noct(11, .heavy)).kerning(2).foregroundColor(NoctTheme.secondaryText)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(list) { a in
                            Button(action: { open = IdBox(id: a.id) }) {
                                VStack(spacing: 4) {
                                    ProfileCircle(imgBase64: a.img ?? "", size: 54, fallbackIcon: a.kindIcon)
                                    Text(verbatim: a.name).font(.caption2.bold()).foregroundColor(NoctTheme.text).lineLimit(1).frame(width: 70)
                                }
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            .sheet(item: $open) { a in NoctSheetWrap { CreatorProfileView(manager: manager, creatorId: a.id) } }
        }
    }
}
