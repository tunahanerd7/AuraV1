import SwiftUI
import Combine

// MARK: - REZERVASYON MODU
// Mekân ya da etkinlik: rezervasyon almıyor / isteğe bağlı / zorunlu.
// Zorunluysa "Gidiyorum" yerine "Rezervasyon yap" çıkar; rezervasyon onaylanınca kişi "gidiyor" olur.

extension NoctManager {
    /// Bu etkinliğe gitmek için rezervasyon şart mı (etkinlik ya da mekân öyle istiyor)
    func needsReservation(_ spot: NoctSpot, _ e: NoctEvent) -> Bool {
        e.reservationRequired == true || spot.details.reservationRequired
    }

    /// Bu etkinlik için benim (ya da eklendiğim) geçerli rezervasyonum: önce onaylı, sonra bekleyen
    func reservation(for spot: NoctSpot, _ e: NoctEvent) -> NoctReservation? {
        let eid = e.id.uuidString
        let list = myReservations.filter { r in
            r.venueId == spot.id && r.isActive && r.isUpcoming
                && (r.eventId == eid || (r.eventId == nil && abs(r.date.timeIntervalSince(e.startTime)) < 12 * 3600))
        }
        return list.first { $0.status == "accepted" } ?? list.first
    }

    /// Mekâna (etkinliksiz) geçerli rezervasyonum
    func venueReservation(_ spot: NoctSpot) -> NoctReservation? {
        let list = myReservations.filter { $0.venueId == spot.id && $0.isActive && $0.isUpcoming }
        return list.first { $0.status == "accepted" } ?? list.first
    }

    /// Rezervasyon onaylanınca o etkinlikte "gidiyorum"; reddedilir / iptal olursa düşer
    func syncReservationRSVPs() {
        for r in myReservations where r.isUpcoming {
            guard let eid = r.eventId,
                  let s = activeHotspots.first(where: { $0.id == r.venueId }),
                  let e = s.events.first(where: { $0.id.uuidString == eid }),
                  needsReservation(s, e) else { continue }
            let st = rsvp(s, e)
            if r.status == "accepted" {
                if st != .going { setRSVP(.going, spot: s, event: e) }
            } else if (r.status == "declined" || r.status == "cancelled") && st == .going && reservation(for: s, e)?.status != "accepted" {
                setRSVP(nil, spot: s, event: e)
            }
        }
    }
}

/// Üç seçenek: almıyoruz / isteğe bağlı / zorunlu
struct NoctReservationModePicker: View {
    @Binding var mode: String
    var forEvent: Bool = false

    private var options: [(key: String, icon: String, title: LocalizedStringKey, detail: LocalizedStringKey)] {
        [
            ("off", "xmark.circle", "No reservations",
             forEvent ? "Guests just come. \"I'm going\" works as usual." : "Guests just walk in."),
            ("optional", "fork.knife", "Optional",
             forEvent ? "Guests can book a table or just say they're going." : "Guests can book a table, walk-ins are welcome too."),
            ("required", "lock.fill", "Required",
             forEvent ? "Only booked guests come. They show as going once you confirm."
                      : "You work by reservation only. Guests see it and book before coming.")
        ]
    }

    var body: some View {
        VStack(spacing: 8) {
            ForEach(options, id: \.key) { o in
                let on = mode == o.key
                Button(action: { withAnimation(.spring(response: 0.25)) { mode = o.key }; HapticManager.shared.lightImpact() }) {
                    HStack(spacing: 12) {
                        Image(systemName: o.icon).font(.system(size: 15, weight: .bold))
                            .foregroundColor(on ? .white : TonightStyle.lilac)
                            .frame(width: 38, height: 38)
                            .background(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(TonightStyle.lilac.opacity(0.14)), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text(o.title).font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                            Text(o.detail).font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                            .foregroundStyle(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText.opacity(0.5)))
                    }
                    .padding(12)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(on ? TonightStyle.lilac.opacity(0.6) : Color.clear, lineWidth: 1.5))
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}

/// "Gidiyorum" yerine: rezervasyon durumu ya da "Rezervasyon yap"
struct ReservationGateButton: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    let event: NoctEvent
    @State private var showReserve = false
    @State private var chat: NoctResRef?

    var body: some View {
        let r = manager.reservation(for: spot, event)
        VStack(alignment: .leading, spacing: 6) {
            Button(action: {
                if let r = r { chat = NoctResRef(venueId: r.venueId, resId: r.id) } else { showReserve = true }
            }) {
                HStack(spacing: 8) {
                    Image(systemName: r?.status == "accepted" ? "checkmark.seal.fill" : (r != nil ? "hourglass" : "fork.knife"))
                    Text(r?.status == "accepted" ? LocalizedStringKey("You're going · booked")
                         : (r != nil ? LocalizedStringKey("Waiting for the venue") : LocalizedStringKey("Book to go")))
                }
                .font(.noct(15, .bold)).frame(maxWidth: .infinity).frame(height: 46)
                .background(r?.status == "pending" ? AnyShapeStyle(Color.white.opacity(0.1)) : AnyShapeStyle(TonightStyle.grad),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .foregroundColor(.white)
            }.buttonStyle(.plain)
            if r == nil {
                Label("Reservation required. You show as going once the venue confirms.", systemImage: "lock.fill")
                    .font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
        }
        .sheet(isPresented: $showReserve) { NoctSheetWrap { ReservationRequestSheet(manager: manager, spot: spot, preselectedEventId: event.id.uuidString) } }
        .sheet(item: $chat) { x in NoctSheetWrap { ReservationChatView(manager: manager, venueId: x.venueId, resId: x.resId, asVenue: false) } }
    }
}

/// Mekân profili kontrol listesi: yapılanlar mor tik, eksikler soluk
struct FlowChips: View {
    let items: [VenueProfileCheck]
    var body: some View {
        NoctFlowLayout {
            ForEach(items) { c in
                HStack(spacing: 5) {
                    Image(systemName: c.done ? "checkmark.circle.fill" : "circle").font(.system(size: 11, weight: .bold))
                    Text(verbatim: c.title).font(.noct(12, .semibold))
                }
                .padding(.horizontal, 10).frame(height: 28)
                .foregroundColor(c.done ? .white : NoctTheme.secondaryText)
                .background(c.done ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.06)), in: Capsule())
            }
        }
    }
}
