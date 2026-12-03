import SwiftUI
import PhotosUI
import MapKit
import FirebaseAuth
import FirebaseFirestore

// MARK: - NOCT LİSTE SAYFALARI: ortak tasarım
// Arkadaşlar, takipçiler, takip edilenler, bölgedeki mekânlar gibi sayfalar
// sistemin düz listesi yerine aynı Noct diliyle görünsün diye.

/// Büyük başlık + kapat düğmesi + arkada hafif mor/pembe parıltı
struct NoctPage<Content: View>: View {
    let title: LocalizedStringKey
    var subtitle: String? = nil
    var onClose: (() -> Void)? = nil
    @ViewBuilder var content: () -> Content
    @Environment(\.noctInSheet) private var noctInSheet

    var body: some View {
        ZStack(alignment: .top) {
            NoctTheme.bg.ignoresSafeArea()
            Circle().fill(Color(red: 0.48, green: 0.36, blue: 1).opacity(0.22)).frame(width: 340).blur(radius: 110)
                .offset(x: -130, y: -230).allowsHitTesting(false)
            Circle().fill(Color(red: 1, green: 0.37, blue: 0.64).opacity(0.14)).frame(width: 280).blur(radius: 110)
                .offset(x: 150, y: -180).allowsHitTesting(false)
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(title).font(.noct(30, .black)).foregroundColor(NoctTheme.text)
                            if let s = subtitle, !s.isEmpty {
                                Text(s).font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                            }
                        }
                        Spacer(minLength: 8)
                        // ✕ için yer (sabit ✕ sağ üstte durur)
                        if onClose != nil || noctInSheet { Color.clear.frame(width: 40, height: 36) }
                    }
                    .padding(.top, 18)
                    content()
                }
                .padding(.horizontal)
                .padding(.bottom, 40)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        // Alttan açılan sayfada ✕'i kök gösterir; değilse sayfanın kendi ✕'i (kaydırınca kaybolmaz)
        .overlay(alignment: .topTrailing) {
            if let c = onClose, !noctInSheet {
                NoctCloseX(action: c).padding(.top, 10).padding(.trailing, 10)
            }
        }
    }
}

/// Küçük başlıklı, köşeleri yuvarlak kart (satırlar arasında ince çizgi)
struct NoctListSection<Content: View>: View {
    var title: LocalizedStringKey? = nil
    var trailing: String? = nil
    var footer: LocalizedStringKey? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let t = title {
                HStack(spacing: 6) {
                    Text(t).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    if let tr = trailing {
                        Text(tr).font(.noct(12, .bold)).foregroundColor(TonightStyle.lilac)
                    }
                    Spacer()
                }
                .padding(.horizontal, 4)
            }
            VStack(spacing: 0) { content() }
                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.05), lineWidth: 1))
            if let f = footer {
                Text(f).font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            }
        }
    }
}

struct NoctRowDivider: View {
    var inset: CGFloat = 70
    var body: some View { Divider().overlay(Color.white.opacity(0.06)).padding(.leading, inset) }
}

/// Arama kutusu (kapsül)
struct NoctSearchField: View {
    @Binding var text: String
    let prompt: LocalizedStringKey
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundColor(NoctTheme.secondaryText)
            TextField(prompt, text: $text)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .foregroundColor(NoctTheme.text)
            if !text.isEmpty {
                Button(action: { text = "" }) {
                    Image(systemName: "xmark.circle.fill").foregroundColor(NoctTheme.secondaryText)
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 14).frame(height: 44)
        .background(NoctTheme.surface, in: Capsule())
    }
}

/// Boş liste: ikon + başlık + açıklama
struct NoctEmptyState: View {
    let icon: String
    let title: LocalizedStringKey
    var text: LocalizedStringKey? = nil
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 30)).foregroundStyle(TonightStyle.grad)
            Text(title).font(.subheadline).bold().foregroundColor(NoctTheme.text)
            if let t = text {
                Text(t).font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity).padding(.vertical, 26).padding(.horizontal, 20)
    }
}

/// Kişi satırı (profil fotoğrafı + ad + alt bilgi + sağda isteğe bağlı içerik)
struct NoctPersonRow<Trailing: View>: View {
    let user: User
    var subtitle: String? = nil
    var subtitleColor: Color = NoctTheme.secondaryText
    var online: Bool = false
    var onTap: () -> Void
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            Button(action: onTap) {
                HStack(spacing: 12) {
                    ProfileCircle(imgBase64: user.profileImgBase64, size: 46, fallbackIcon: "person.fill")
                        .overlay(alignment: .bottomTrailing) {
                            if online {
                                Circle().fill(Color.green).frame(width: 12, height: 12)
                                    .overlay(Circle().stroke(NoctTheme.surface, lineWidth: 2))
                            }
                        }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: user.shownName).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                        let handle = user.hasDisplayName ? "@" + user.username : ""
                        let sub = [handle, subtitle ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                        if !sub.isEmpty {
                            Text(verbatim: sub).font(.caption).foregroundColor(subtitleColor).lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
            trailing()
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}

/// Üstte büyük, ikonlu eylem kutusu (ör. "Arkadaş bul", "Rehberden")
struct NoctActionTile: View {
    let title: LocalizedStringKey
    let icon: String
    var filled: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon).font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
                    .frame(width: 38, height: 38)
                    .background(filled ? AnyShapeStyle(Color.white.opacity(0.18)) : AnyShapeStyle(TonightStyle.grad), in: Circle())
                Text(title).font(.noct(14, .bold)).foregroundColor(.white).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14)
            .background(filled ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface),
                        in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }.buttonStyle(.plain)
    }
}

/// İki seçenekli kapsül seçici (ör. Sanatçılar | Mekânlar)
struct NoctPillPicker: View {
    let options: [LocalizedStringKey]
    @Binding var selection: Int
    @Namespace private var ns
    var body: some View {
        HStack(spacing: 4) {
            ForEach(options.indices, id: \.self) { i in
                Button(action: { withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { selection = i } }) {
                    Text(options[i]).font(.noct(14, .bold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundColor(selection == i ? .white : NoctTheme.secondaryText)
                        .frame(maxWidth: .infinity).frame(height: 36)
                        .background {
                            if selection == i { Capsule().fill(TonightStyle.grad).matchedGeometryEffect(id: "pill", in: ns) }
                        }
                        .contentShape(Capsule())
                }.buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(NoctTheme.surface, in: Capsule())
    }
}

// MARK: - ETKİNLİK YAPI TAŞLARI (mekân ve sanatçı aynı sayfayı kullanır)

/// Etkinlik türleri: Noct sadece gece değil; konser, tiyatro, sergi, gündüz/plaj partisi de var
let noctEventCategories: [(key: String, icon: String)] = [
    ("Party", "sparkles"), ("Concert", "music.mic"), ("DJ Set", "headphones"), ("Festival", "flag.2.crossed.fill"),
    ("Day & Beach", "sun.max.fill"), ("Yoga & Wellness", "figure.mind.and.body"), ("Run", "figure.run"), ("Sport", "sportscourt.fill"),
    ("Outdoor", "figure.hiking"), ("Theatre", "theatermasks.fill"), ("Stand-up", "mic.fill"),
    ("Art & Exhibition", "paintpalette.fill"), ("Film", "film.fill"), ("Workshop", "pencil.and.ruler.fill"),
    ("Food & Drink", "fork.knife"), ("Market", "basket.fill"), ("Other", "circle.grid.2x2.fill")
]
/// Gündüz etkinlikleri: oluştururken saat sabaha alınır
let noctDaytimeCategories: Set<String> = ["Day & Beach", "Yoga & Wellness", "Run", "Sport", "Outdoor", "Market"]
func noctCategoryIcon(_ key: String?) -> String { noctEventCategories.first { $0.key == key }?.icon ?? "star.fill" }
/// Müzik türü sorulacak türler
func noctCategoryHasMusic(_ key: String?) -> Bool { key == nil || ["Party", "Concert", "DJ Set", "Festival", "Day & Beach", "Other"].contains(key!) }

/// Mekân türleri: gece hayatı + gündüz + kültür sanat
let noctVenueTypes: [String] = [
    "Club", "Bar", "Cocktail Bar", "Pub", "Lounge", "Rooftop", "Beach Club", "Restaurant", "Cafe",
    "Live Music Venue", "Concert Hall", "Theatre", "Stand-up Club", "Art Gallery", "Museum", "Cinema",
    "Cultural Center", "Open-air Venue", "Festival Area", "Event Space", "Hotel", "Winery", "Brewery",
    "Yoga Studio", "Pilates Studio", "Gym & Fitness", "Sports Club", "Climbing Gym", "Padel & Tennis", "Running Track",
    "Surf & Kite School", "Wellness & Spa", "Park", "Beach", "Market"
]

/// Afiş standardı: dikey 4:5 (Instagram gönderisi ile aynı; hazır afişler kesilmeden sığar)
let noctPosterAspect: CGFloat = 4.0 / 5.0

struct NoctStepTitle: View {
    let n: Int
    let title: LocalizedStringKey
    var done: Bool = false
    var trailing: String? = nil
    var body: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(done ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface)).frame(width: 22, height: 22)
                if done { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundColor(.white) }
                else { Text("\(n)").font(.noct(11, .heavy)).foregroundColor(NoctTheme.secondaryText) }
            }
            Text(title).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
            if let t = trailing { Text(t).font(.noct(12, .bold)).foregroundColor(TonightStyle.lilac).lineLimit(1).minimumScaleFactor(0.7) }
            Spacer(minLength: 0)
        }.padding(.horizontal, 4)
    }
}

struct NoctChip: View {
    let text: String
    var icon: String? = nil
    let on: Bool
    var dim: Bool = false
    let action: () -> Void
    var body: some View {
        Button(action: { withAnimation(.easeInOut(duration: 0.15)) { action() }; HapticManager.shared.lightImpact() }) {
            HStack(spacing: 6) {
                if let i = icon { Image(systemName: i).font(.system(size: 11, weight: .bold)) }
                Text(text).font(.noct(13, .semibold)).lineLimit(1)
            }
            .padding(.horizontal, 13).frame(height: 34)
            .background(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
            .foregroundColor(.white).opacity(dim && !on ? 0.4 : 1)
        }.buttonStyle(.plain)
    }
}

/// Noct tarzı metin kutusu
struct NoctField: View {
    let prompt: LocalizedStringKey
    @Binding var text: String
    var multiline: Bool = false
    var big: Bool = false
    var icon: String? = nil
    var body: some View {
        HStack(alignment: multiline ? .top : .center, spacing: 10) {
            if let i = icon { Image(systemName: i).font(.system(size: 14, weight: .semibold)).foregroundColor(TonightStyle.lilac).frame(width: 20) }
            TextField(prompt, text: $text, axis: multiline ? .vertical : .horizontal)
                .font(big ? .system(size: 20, weight: .heavy) : .body)
                .foregroundColor(NoctTheme.text)
                .lineLimit(multiline ? 3...7 : 1...1)
        }
        .padding(14)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Tür seçimi
struct NoctCategoryChips: View {
    @Binding var selection: String?
    var body: some View {
        NoctFlowLayout {
            ForEach(noctEventCategories, id: \.key) { c in
                NoctChip(text: noctLoc(c.key), on: selection == c.key) { selection = selection == c.key ? nil : c.key }
            }
        }
    }
}

/// Müzik türleri (gruplu)
struct NoctGenrePicker: View {
    @Binding var genres: [String]
    var max: Int = 4
    var body: some View {
        // Ara, seç; listede yoksa kendi türünü ekle
        NoctTagPicker(category: "genre", groups: noctGenreGroups, selected: $genres, max: max)
    }
}

/// Gün + başlangıç ve bitiş saati (günün her saati; bitiş başlangıçtan önceyse ertesi güne geçer)
struct NoctWhenPicker: View {
    @Binding var start: Date
    @Binding var end: Date
    var allowPast: Bool = false
    @State private var customDay = false
    private var cal: Calendar { Calendar.current }

    private var days: [Date] { (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: cal.startOfDay(for: Date())) } }
    private func combine(_ day: Date, _ time: Date) -> Date {
        let hm = cal.dateComponents([.hour, .minute], from: time)
        return cal.date(bySettingHour: hm.hour ?? 0, minute: hm.minute ?? 0, second: 0, of: day) ?? day
    }
    /// Bitişi başlangıcın gününe taşı; başlangıçtan önce/aynıysa ertesi gün
    private func fixEnd(keeping time: Date) {
        var e = combine(start, time)
        if e <= start { e = cal.date(byAdding: .day, value: 1, to: e) ?? e }
        end = e
    }
    private var length: String {
        let m = Int(end.timeIntervalSince(start) / 60)
        return m % 60 == 0 ? String(localized: "\(m / 60) h") : String(localized: "\(m / 60) h \(m % 60) min")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(days, id: \.self) { d in
                        let label = cal.isDateInToday(d) ? String(localized: "Today")
                            : (cal.isDateInTomorrow(d) ? String(localized: "Tomorrow") : d.formatted(.dateTime.weekday(.abbreviated).day()))
                        NoctChip(text: label, on: !customDay && cal.isDate(start, inSameDayAs: d)) {
                            customDay = false
                            let endTime = end
                            start = combine(d, start); fixEnd(keeping: endTime)
                        }
                    }
                    NoctChip(text: String(localized: "Other date…"), icon: "calendar", on: customDay) { customDay = true }
                }.padding(.vertical, 2)
            }
            VStack(spacing: 0) {
                if customDay {
                    DatePicker("Date", selection: Binding(get: { start }, set: { d in let t = end; start = combine(d, start); fixEnd(keeping: t) }),
                               in: (allowPast ? Date.distantPast : cal.startOfDay(for: Date()))..., displayedComponents: [.date])
                        .padding(.horizontal, 14).padding(.vertical, 8)
                    NoctRowDivider(inset: 14)
                }
                DatePicker(selection: Binding(get: { start }, set: { t in let e = end; start = combine(start, t); fixEnd(keeping: e) }), displayedComponents: [.hourAndMinute]) {
                    Label("Starts", systemImage: "play.fill").font(.noct(15, .semibold))
                }.padding(.horizontal, 14).padding(.vertical, 8)
                NoctRowDivider(inset: 14)
                DatePicker(selection: Binding(get: { end }, set: { t in fixEnd(keeping: t) }), displayedComponents: [.hourAndMinute]) {
                    Label("Ends", systemImage: "stop.fill").font(.noct(15, .semibold))
                }.padding(.horizontal, 14).padding(.vertical, 8)
            }
            .tint(TonightStyle.lilac).foregroundColor(NoctTheme.text)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            HStack(spacing: 6) {
                Image(systemName: "clock").font(.caption2)
                Text(cal.isDate(start, inSameDayAs: end) ? length : String(localized: "\(length) · ends the next day"))
            }.font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
        }
    }
}

/// Afiş seç + 4:5 kırp
struct NoctPosterField<Existing: View>: View {
    @Binding var poster: String?
    var maxBytes: Int = 110_000
    @ViewBuilder var existing: () -> Existing
    @State private var item: PhotosPickerItem?
    @State private var toCrop: ViewerItem?
    private let hasExisting: Bool

    init(poster: Binding<String?>, maxBytes: Int = 110_000, hasExisting: Bool, @ViewBuilder existing: @escaping () -> Existing) {
        _poster = poster; self.maxBytes = maxBytes; self.hasExisting = hasExisting; self.existing = existing
    }

    var body: some View {
        let has = poster != nil || hasExisting
        PhotosPicker(selection: $item, matching: .images) {
            HStack(spacing: 14) {
                ZStack {
                    if let b = poster, let ui = NoctImageCache.shared.image(for: b) {
                        Image(uiImage: ui).resizable().scaledToFill()
                    } else if hasExisting {
                        existing()
                    } else {
                        LinearGradient(colors: [Color(red: 0.48, green: 0.36, blue: 1).opacity(0.4), Color(red: 1, green: 0.37, blue: 0.64).opacity(0.3)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "photo.badge.plus").font(.system(size: 28, weight: .semibold)).foregroundColor(.white)
                    }
                }
                .frame(width: 128, height: 128 / noctPosterAspect).clipped()
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 6) {
                    Text(has ? "Change poster" : "Add a poster").font(.noct(16, .heavy)).foregroundColor(NoctTheme.text)
                    Text("One standard size everywhere: vertical 4:5. You'll frame it in the next step.")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.leading)
                    Text("Events with a poster get far more taps").font(.caption2).bold().foregroundColor(TonightStyle.lilac)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .onChange(of: item) { _, it in
            guard let it = it else { return }
            Task {
                if let d = try? await it.loadTransferable(type: Data.self), let ui = UIImage(data: d) {
                    toCrop = ViewerItem(image: ui.noctResized(maxDimension: 1600), seconds: nil)
                }
                item = nil
            }
        }
        .fullScreenCover(item: $toCrop) { v in
            NoctPosterCropper(image: v.image, onCancel: { toCrop = nil }) { out in
                if let c = out.noctJPEG(maxDimension: 1000, maxBytes: maxBytes) { poster = c.base64EncodedString() }
                toCrop = nil
            }
        }
    }
}

/// Afişi 4:5 çerçeveye oturt: sürükle, iki parmakla yakınlaştır
struct NoctPosterCropper: View {
    let image: UIImage
    let onCancel: () -> Void
    let onDone: (UIImage) -> Void
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero

    private func clamp(_ o: CGSize, w: CGFloat, h: CGFloat) -> CGSize {
        let ia = image.size.width / max(1, image.size.height)
        let bw = ia > w / h ? h * ia : w
        let bh = ia > w / h ? h : w / ia
        let mx = max(0, (bw * scale - w) / 2), my = max(0, (bh * scale - h) / 2)
        return CGSize(width: min(mx, max(-mx, o.width)), height: min(my, max(-my, o.height)))
    }
    private func content(_ w: CGFloat, _ h: CGFloat) -> some View {
        Image(uiImage: image).resizable().scaledToFill().frame(width: w, height: h)
            .scaleEffect(scale).offset(offset).frame(width: w, height: h).clipped()
    }

    var body: some View {
        GeometryReader { g in
            let w = min(g.size.width - 32, (g.size.height - 210) * noctPosterAspect)
            let h = w / noctPosterAspect
            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 18) {
                    Text("Frame your poster").font(.noct(20, .heavy)).foregroundColor(.white)
                    content(w, h)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(TonightStyle.grad, lineWidth: 2))
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture()
                                .onChanged { v in offset = clamp(CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height), w: w, h: h) }
                                .onEnded { _ in lastOffset = offset }
                                .simultaneously(with: MagnificationGesture()
                                    .onChanged { v in scale = min(4, max(1, lastScale * v)); offset = clamp(offset, w: w, h: h) }
                                    .onEnded { _ in lastScale = scale; lastOffset = offset })
                        )
                    Text("Drag to move · pinch to zoom").font(.caption).foregroundColor(.white.opacity(0.6))
                    HStack(spacing: 12) {
                        Button(action: onCancel) {
                            Text("Cancel").font(.noct(15, .bold)).foregroundColor(.white)
                                .frame(maxWidth: .infinity).frame(height: 48).background(Color.white.opacity(0.12), in: Capsule())
                        }.buttonStyle(.plain)
                        Button(action: {
                            let r = ImageRenderer(content: content(w, h))
                            r.scale = max(1, 1000 / h)
                            onDone(r.uiImage ?? image)
                        }) {
                            Text("Use poster").font(.noct(15, .bold)).foregroundColor(.white)
                                .frame(maxWidth: .infinity).frame(height: 48).background(TonightStyle.grad, in: Capsule())
                        }.buttonStyle(.plain)
                    }.padding(.horizontal, 16)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }
}

/// Noct'taki sanatçılardan kadro seç (arama + seçilenler)
struct NoctArtistPicker: View {
    @ObservedObject var manager: NoctManager
    @Binding var ids: [String]
    var exclude: String? = nil
    /// Etkinliği kuran sanatçı: listede durur, çıkarılamaz ama sırası değişir
    var pinned: String? = nil
    var pinnedPos: Binding<Int>? = nil
    @State private var q = ""

    private var results: [NoctCreator] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return [] }
        return Array(manager.creators.filter { $0.id != exclude && $0.id != pinned && !ids.contains($0.id) && !$0.isManager && $0.name.localizedCaseInsensitiveContains(t) }
            .sorted { $0.followers > $1.followers }.prefix(6))
    }

    /// Görünen sıra: kurucu, seçtiği yere yerleşir
    private var order: [String] {
        var o = ids
        if let p = pinned, manager.creator(p) != nil {
            o.insert(p, at: min(max(0, pinnedPos?.wrappedValue ?? 0), o.count))
        }
        return o
    }

    private func move(_ id: String, by d: Int) {
        var o = order
        guard let i = o.firstIndex(of: id) else { return }
        let j = i + d
        guard j >= 0, j < o.count else { return }
        o.swapAt(i, j)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            if let p = pinned, let k = o.firstIndex(of: p) { pinnedPos?.wrappedValue = k; o.remove(at: k) }
            ids = o
        }
        HapticManager.shared.lightImpact()
    }

    var body: some View {
        let list = order
        VStack(alignment: .leading, spacing: 10) {
            if list.count > 1 {
                Text("Headliner on top. Use the arrows to set the running order.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            }
            ForEach(Array(list.enumerated()), id: \.element) { i, id in
                if let c = manager.creator(id) {
                    let isPinned = id == pinned
                    HStack(spacing: 10) {
                        if list.count > 1 {
                            Text("\(i + 1)")
                                .font(.noct(13, .heavy, design: .rounded))
                                .foregroundColor(i == 0 ? .white : NoctTheme.secondaryText)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(i == 0 ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.08))))
                        }
                        ProfileCircle(imgBase64: c.img ?? "", size: 38, fallbackIcon: c.kindIcon)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 4) {
                                Text(c.name).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                if c.isVerified { Image(systemName: "checkmark.seal.fill").font(.caption2).foregroundColor(TonightStyle.lilac) }
                            }
                            if isPinned {
                                Text(i == 0 ? LocalizedStringKey("You · headliner") : LocalizedStringKey("You")).font(.caption2).foregroundColor(TonightStyle.lilac)
                            } else {
                                Text(i == 0 ? LocalizedStringKey("Headliner · gets an invite") : LocalizedStringKey("Gets an invite · shows on their page once they accept"))
                                    .font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 4)
                        if list.count > 1 {
                            VStack(spacing: 2) {
                                Button(action: { move(id, by: -1) }) {
                                    Image(systemName: "chevron.up").font(.system(size: 12, weight: .bold))
                                        .frame(width: 30, height: 20).contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(i == 0).opacity(i == 0 ? 0.25 : 1)
                                Button(action: { move(id, by: 1) }) {
                                    Image(systemName: "chevron.down").font(.system(size: 12, weight: .bold))
                                        .frame(width: 30, height: 20).contentShape(Rectangle())
                                }.buttonStyle(.plain).disabled(i == list.count - 1).opacity(i == list.count - 1 ? 0.25 : 1)
                            }.foregroundColor(NoctTheme.text)
                        }
                        if !isPinned {
                            Button(action: {
                                withAnimation {
                                    let o = list.filter { $0 != id }
                                    if let p = pinned, let k = o.firstIndex(of: p) { pinnedPos?.wrappedValue = k }
                                    ids = o.filter { $0 != pinned }
                                }
                            }) {
                                Image(systemName: "xmark.circle.fill").foregroundColor(NoctTheme.secondaryText)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(10)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(TonightStyle.lilac.opacity(i == 0 && list.count > 1 ? 0.7 : 0.35), lineWidth: 1))
                }
            }
            if ids.count < 6 {
                NoctSearchField(text: $q, prompt: "Search artists on Noct")
                if !results.isEmpty {
                    NoctListSection {
                        ForEach(Array(results.enumerated()), id: \.element.id) { i, c in
                            if i > 0 { NoctRowDivider(inset: 60) }
                            Button(action: { withAnimation { ids.append(c.id); q = "" }; HapticManager.shared.lightImpact() }) {
                                HStack(spacing: 10) {
                                    ProfileCircle(imgBase64: c.img ?? "", size: 38, fallbackIcon: c.kindIcon)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(c.name).font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                                        Text("\(c.kindLabel) · \(noctCount(c.followers)) followers").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                                    }
                                    Spacer()
                                    Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(TonightStyle.grad)
                                }.padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                } else if q.trimmingCharacters(in: .whitespaces).count >= 2 {
                    Text("Not on Noct yet. Write their name in the line below instead.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                }
            }
        }
    }
}

// MARK: - KAMUYA AÇIK ALANLAR (admin ekler)
/// Türler: büyük açık/kapalı alanlar, sahneler, kültür, AVM, plaj
let noctPublicPlaceTypes: [(key: String, icon: String)] = [
    ("Stadium", "sportscourt.fill"), ("Arena", "building.columns.fill"), ("Sports Hall", "basketball.fill"),
    ("Concert Hall", "music.note.house.fill"), ("Theatre Hall", "theatermasks.fill"), ("Opera House", "music.quarternote.3"),
    ("Open-air Theatre", "theatermasks"), ("Ancient Theatre", "building.columns"), ("Culture Center", "books.vertical.fill"),
    ("Museum", "building.2.crop.circle"), ("Exhibition Center", "rectangle.3.group.fill"), ("Convention Center", "person.3.sequence.fill"),
    ("Shopping Mall", "bag.fill"), ("Square", "square.grid.3x3.fill"), ("Park", "tree.fill"), ("Festival Area", "flag.2.crossed.fill"),
    ("Public Beach", "beach.umbrella.fill"), ("Pier & Waterfront", "ferry.fill"), ("Event Venue", "ticket.fill")
]
func noctPublicTypeIcon(_ t: String) -> String { noctPublicPlaceTypes.first { $0.key == t }?.icon ?? "mappin" }

struct NoctPlaceSeed: Identifiable, Hashable { let name: String; let type: String; let city: String; var id: String { name } }
/// Türkiye geneli öneri listesi: dokununca Apple Haritalar'da aranır, konum oradan gelir
let noctPublicPlaceSuggestions: [NoctPlaceSeed] = {
    func g(_ city: String, _ items: [(String, String)]) -> [NoctPlaceSeed] { items.map { NoctPlaceSeed(name: $0.0, type: $0.1, city: city) } }
    return
    g("İstanbul", [
        ("RAMS Park", "Stadium"), ("Atatürk Olimpiyat Stadyumu", "Stadium"), ("Tüpraş Stadyumu", "Stadium"), ("Başakşehir Fatih Terim Stadyumu", "Stadium"), ("Chobani Stadyumu Fenerbahçe Şükrü Saracoğlu", "Stadium"),
        ("Volkswagen Arena", "Arena"), ("Sinan Erdem Spor Salonu", "Arena"), ("Ülker Spor ve Etkinlik Salonu", "Arena"),
        ("Zorlu PSM", "Concert Hall"), ("Cemal Reşit Rey Konser Salonu", "Concert Hall"), ("Bostancı Gösteri Merkezi", "Concert Hall"),
        ("Atatürk Kültür Merkezi", "Opera House"), ("Süreyya Operası", "Opera House"),
        ("Harbiye Muhsin Ertuğrul Sahnesi", "Theatre Hall"), ("Kadıköy Haldun Taner Sahnesi", "Theatre Hall"), ("İş Sanat Konser Salonu", "Concert Hall"),
        ("Cemil Topuzlu Açıkhava Tiyatrosu", "Open-air Theatre"), ("Rumeli Hisarı", "Open-air Theatre"),
        ("KüçükÇiftlik Park", "Festival Area"), ("Parkorman", "Festival Area"), ("Life Park", "Festival Area"), ("Yenikapı Miting ve Etkinlik Alanı", "Festival Area"),
        ("Maçka Demokrasi Parkı", "Park"), ("Göztepe 60. Yıl Parkı", "Park"), ("Emirgan Korusu", "Park"),
        ("Kadıköy Rıhtım", "Pier & Waterfront"), ("Galataport İstanbul", "Pier & Waterfront"),
        ("İstanbul Modern", "Museum"), ("Pera Müzesi", "Museum"), ("Santralistanbul", "Culture Center"),
        ("Tüyap Fuar ve Kongre Merkezi", "Exhibition Center"), ("İstanbul Fuar Merkezi", "Exhibition Center"), ("Lütfi Kırdar Kongre Merkezi", "Convention Center"), ("Haliç Kongre Merkezi", "Convention Center"),
        ("Zorlu Center", "Shopping Mall"), ("İstinyePark", "Shopping Mall"), ("Kanyon AVM", "Shopping Mall"), ("Emaar Square Mall", "Shopping Mall"), ("Mall of İstanbul", "Shopping Mall"), ("Vadistanbul", "Shopping Mall"),
        ("Caddebostan Plajı", "Public Beach"), ("Florya Güneş Plajı", "Public Beach"), ("Kilyos Halk Plajı", "Public Beach")
    ]) +
    g("Ankara", [
        ("Eryaman Stadyumu", "Stadium"), ("Ankara Spor Salonu", "Arena"), ("CSO Ada Ankara", "Concert Hall"), ("Ankara Opera Sahnesi", "Opera House"),
        ("Büyük Tiyatro Ankara", "Theatre Hall"), ("Congresium Ankara", "Convention Center"), ("Gençlik Parkı Ankara", "Park"), ("Kuğulu Park", "Park"),
        ("Ankamall", "Shopping Mall"), ("Panora AVM", "Shopping Mall"), ("Anıtkabir", "")
    ]) +
    g("İzmir", [
        ("Gürsel Aksel Stadyumu", "Stadium"), ("Halkapınar Spor Salonu", "Arena"), ("Ahmed Adnan Saygun Sanat Merkezi", "Concert Hall"),
        ("İzmir Kültürpark Açıkhava Tiyatrosu", "Open-air Theatre"), ("Kültürpark İzmir", "Festival Area"), ("Fuar İzmir", "Exhibition Center"),
        ("Gündoğdu Meydanı", "Square"), ("Konak Meydanı", "Square"), ("Kordon İzmir", "Pier & Waterfront"),
        ("Optimum İzmir", "Shopping Mall"), ("Forum Bornova", "Shopping Mall"),
        ("Ilıca Plajı Çeşme", "Public Beach"), ("Altınkum Plajı Çeşme", "Public Beach"), ("Pırlanta Plajı Çeşme", "Public Beach")
    ]) +
    g("Antalya", [
        ("Corendon Airlines Park Antalya Stadyumu", "Stadium"), ("Aspendos Antik Tiyatrosu", "Ancient Theatre"), ("Antalya Expo Alanı", "Festival Area"),
        ("Antalya Kültür Merkezi", "Culture Center"), ("MarkAntalya", "Shopping Mall"), ("TerraCity", "Shopping Mall"),
        ("Konyaaltı Plajı", "Public Beach"), ("Lara Halk Plajı", "Public Beach"), ("Kleopatra Plajı Alanya", "Public Beach"),
        ("Kemer Halk Plajı", "Public Beach"), ("Side Halk Plajı", "Public Beach"), ("Patara Plajı", "Public Beach"), ("Çıralı Plajı", "Public Beach")
    ]) +
    g("Muğla", [
        ("Bodrum Antik Tiyatrosu", "Ancient Theatre"), ("Bodrum Marina", "Pier & Waterfront"), ("Gümbet Plajı", "Public Beach"),
        ("Ölüdeniz Halk Plajı", "Public Beach"), ("İztuzu Plajı", "Public Beach"), ("Akyaka Plajı", "Public Beach"), ("Marmaris Halk Plajı", "Public Beach")
    ]) +
    g("Aydın", [("Efes Antik Tiyatrosu", "Ancient Theatre"), ("Kadınlar Plajı Kuşadası", "Public Beach"), ("Pamucak Plajı", "Public Beach")]) +
    g("Bursa", [("Bursa Büyükşehir Belediye Stadyumu (Timsah Arena)", "Stadium"), ("TOFAŞ Spor Salonu", "Arena"), ("Merinos Atatürk Kongre Kültür Merkezi", "Convention Center")]) +
    g("Eskişehir", [("Odunpazarı Modern Müze", "Museum"), ("Sazova Parkı", "Park")]) +
    g("Trabzon", [("Papara Park Trabzon", "Stadium")]) +
    g("Konya", [("MEDAŞ Konya Büyükşehir Stadyumu", "Stadium"), ("Mevlana Kültür Merkezi", "Culture Center")]) +
    g("Mersin", [("Kızkalesi Plajı", "Public Beach"), ("Mersin Marina", "Pier & Waterfront")]) +
    g("Balıkesir", [("Sarımsaklı Plajı", "Public Beach"), ("Ayvalık Cunda", "Pier & Waterfront")]) +
    g("Çanakkale", [("Çanakkale Kordon", "Pier & Waterfront")]) +
    g("Gaziantep", [("Gaziantep Stadyumu", "Stadium"), ("Zeugma Mozaik Müzesi", "Museum")]) +
    g("Kocaeli", [("Kocaeli Stadyumu", "Stadium")])
}()

struct PublicPlacesView: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var type: String?
    @State private var showAdd = false
    @State private var showRequests = false
    @State private var open: NoctSpot?
    @State private var editing: BusinessProfile?
    @State private var syncing = false
    @State private var syncResult: String?
    @State private var testResult: String?
    @State private var warming = false
    @State private var warmText: String?
    @State private var testing = false

    private func sync() {
        guard !syncing else { return }
        syncing = true; syncResult = nil
        Task { syncResult = await manager.syncPublicPlacesWithOSM(); syncing = false }
    }

    private var list: [BusinessProfile] {
        let t = q.trimmingCharacters(in: .whitespaces)
        return manager.publicBusinesses
            .filter { (type == nil || $0.type == type) && (t.isEmpty || $0.name.localizedCaseInsensitiveContains(t) || $0.province.localizedCaseInsensitiveContains(t)) }
            .sorted { $0.province != $1.province ? $0.province < $1.province : $0.name < $1.name }
    }

    var body: some View {
        NoctPage(title: "Public places", subtitle: String(localized: "\(manager.publicBusinesses.count) places saved on Noct. Events at places nobody manages come to you for approval."), onClose: { dismiss() }) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "globe.europe.africa.fill").font(.title3).foregroundStyle(TonightStyle.grad)
                Text("Stadiums, theatres, museums, squares, beaches and malls all over the world now appear on the map by themselves (OpenStreetMap). A place is saved here when someone proposes an event there or applies to manage it. You only add places that are missing.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            HStack(spacing: 10) {
                NoctActionTile(title: "Add a place", icon: "plus", filled: true) { showAdd = true }
                NoctActionTile(title: "Event requests", icon: "tray.full.fill") { showRequests = true }
            }
            Button(action: sync) {
                HStack(spacing: 10) {
                    if syncing { ProgressView().tint(TonightStyle.lilac) } else { Image(systemName: "arrow.triangle.2.circlepath").foregroundColor(TonightStyle.lilac) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text(syncing ? "Syncing with OpenStreetMap…" : "Sync with OpenStreetMap").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                        Text(syncResult ?? String(localized: "Updates names to their current ones and finds the right photo. Runs by itself once a day."))
                            .font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }.buttonStyle(.plain).disabled(syncing)
            Button(action: {
                testing = true; testResult = nil
                Task { testResult = await NoctOSM.diagnose(); testing = false }
            }) {
                HStack(alignment: .top, spacing: 10) {
                    if testing { ProgressView().tint(TonightStyle.lilac) } else { Image(systemName: "stethoscope").foregroundColor(TonightStyle.lilac) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Test the map connection").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                        Text(testResult ?? String(localized: "Checks the place servers and clears the saved list."))
                            .font(.noct(11, .regular, design: .monospaced)).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                            .textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }.buttonStyle(.plain).disabled(testing)
            Button(action: {
                warming = true
                Task {
                    let n = await manager.warmPublicPlaces { i, total, name in
                        Task { @MainActor in warmText = name.isEmpty ? nil : "\(i + 1)/\(total) · \(name)" }
                    }
                    warmText = String(localized: "Done · \(n) cities prepared")
                    warming = false
                }
            }) {
                HStack(alignment: .top, spacing: 10) {
                    if warming { ProgressView().tint(TonightStyle.lilac) } else { Image(systemName: "bolt.fill").foregroundColor(TonightStyle.lilac) }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Prepare the map for everyone").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                        Text(warmText ?? String(localized: "Loads the big cities of Turkey and a few world cities once, so every user sees them instantly. Takes a few minutes; keep this page open."))
                            .font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }.buttonStyle(.plain).disabled(warming)
            NoctSearchField(text: $q, prompt: "Search by name or city")
            let used = Array(Set(manager.publicBusinesses.map(\.type))).filter { !$0.isEmpty }.sorted()
            if used.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        NoctChip(text: String(localized: "All"), on: type == nil) { type = nil }
                        ForEach(used, id: \.self) { t in NoctChip(text: noctLoc(t), icon: noctPublicTypeIcon(t), on: type == t) { type = type == t ? nil : t } }
                    }.padding(.vertical, 2)
                }
            }
            NoctListSection(title: "ON NOCT", trailing: "\(list.count)") {
                if list.isEmpty { NoctEmptyState(icon: "building.columns", title: "Nothing here yet", text: "Most places appear on the map by themselves. Add the ones that are missing.") }
                ForEach(Array(list.prefix(200).enumerated()), id: \.element.id) { i, b in
                    if i > 0 { NoctRowDivider(inset: 60) }
                    Button(action: { editing = b }) {
                        HStack(spacing: 12) {
                            Image(systemName: noctPublicTypeIcon(b.type)).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                                .frame(width: 36, height: 36).background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(b.name).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                Text([noctLoc(b.type), b.province, String(localized: "\(b.events.activeEvents.count) events")].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "pencil").font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                        }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
        .presentationDragIndicator(.visible)
        .sheet(item: $editing) { b in NoctSheetWrap { EditPublicPlaceSheet(manager: manager, biz: b) } }
        .sheet(isPresented: $showAdd) { NoctSheetWrap { AddPublicPlaceSheet(manager: manager) } }
        .onAppear {
            let last = UserDefaults.standard.object(forKey: "noct.placeSyncAt") as? Date ?? .distantPast
            if Date().timeIntervalSince(last) > 86400 { sync() }
        }
        .sheet(isPresented: $showRequests) { NoctSheetWrap { VenueGigRequestsSheet(manager: manager, bizId: "", publicMode: true) } }
        .sheet(item: $open) { s in NoctSheetWrap { VenueDetailView(manager: manager, spot: s, showAuthFlow: .constant(false)) } }
    }
}

struct AddPublicPlaceSheet: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var type: String?
    @State private var seed: NoctPlaceSeed?
    @State private var city: String?
    @State private var results: [MKMapItem] = []
    @State private var picked: MKMapItem?
    @State private var searching = false
    @State private var saving = false
    @State private var message: String?
    @State private var addedNow: Set<String> = []

    /// Eklenmiş olanlar listede bir daha görünmez (öneri adı ya da gerçek ad eşleşirse)
    private var taken: Set<String> {
        var out = Set<String>()
        for b in manager.publicBusinesses {
            out.insert(b.name.lowercased())
            if let s = b.seedName { out.insert(s.lowercased()) }
            for a in b.seedAliases { out.insert(a.lowercased()) }
        }
        return out.union(addedNow.map { $0.lowercased() })
    }
    private var suggestions: [NoctPlaceSeed] {
        let t = taken
        return noctPublicPlaceSuggestions.filter { s in
            (city == nil || s.city == city) && !t.contains(s.name.lowercased())
                && !t.contains { $0.contains(s.name.lowercased()) || s.name.lowercased().contains($0) }
        }
    }
    private var cities: [String] {
        var seen = Set<String>(); return noctPublicPlaceSuggestions.map(\.city).filter { seen.insert($0).inserted }
    }

    var body: some View {
        NoctPage(title: "Add a public place", subtitle: String(localized: "Pick from the list or search the map. Check the pin, choose the type, add."), onClose: { dismiss() }) {
            if let m = message {
                Text(m).font(.caption).bold().foregroundColor(m.hasPrefix("✓") ? .green : .orange)
                    .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 1, title: "FIND IT ON THE MAP", done: picked != nil)
                NoctSearchField(text: $q, prompt: "Search, e.g. Harbiye Açıkhava")
                    .onSubmit { seed = nil; search() }
                if searching { ProgressView().frame(maxWidth: .infinity) }
                if !results.isEmpty {
                    NoctListSection {
                        ForEach(Array(results.prefix(8).enumerated()), id: \.offset) { i, it in
                            if i > 0 { NoctRowDivider(inset: 12) }
                            Button(action: { picked = it }) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(it.name ?? "").font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                        Text(address(it)).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                                    }
                                    Spacer()
                                    Image(systemName: picked == it ? "checkmark.circle.fill" : "circle").font(.title3)
                                        .foregroundStyle(picked == it ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText))
                                }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                } else if !searching && !q.isEmpty && picked == nil {
                    Text("Press search on the keyboard. If nothing comes up, try a shorter name.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 2, title: "WHAT KIND OF PLACE?", done: type != nil)
                NoctFlowLayout {
                    ForEach(noctPublicPlaceTypes, id: \.key) { t in
                        NoctChip(text: noctLoc(t.key), icon: t.icon, on: type == t.key) { type = t.key }
                    }
                    NoctChip(text: String(localized: "No type"), on: type == "") { type = "" }
                }
            }
            Button(action: save) {
                HStack(spacing: 8) {
                    if saving { ProgressView().tint(.white) } else { Image(systemName: "plus") }
                    Text("Add to Noct").font(.noct(16, .heavy))
                }
                .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 50)
                .background(picked != nil && type != nil ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
            }.buttonStyle(.plain).disabled(picked == nil || type == nil || saving)

            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("SUGGESTED IN TURKEY").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    Text("\(suggestions.count)").font(.noct(12, .bold)).foregroundColor(TonightStyle.lilac)
                    Spacer()
                }.padding(.horizontal, 4)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        NoctChip(text: String(localized: "All"), on: city == nil) { city = nil }
                        ForEach(cities, id: \.self) { c in NoctChip(text: c, on: city == c) { city = city == c ? nil : c } }
                    }.padding(.vertical, 2)
                }
                NoctListSection(footer: "Places you've added disappear from this list.") {
                    if suggestions.isEmpty { NoctEmptyState(icon: "checkmark.seal.fill", title: "All added here") }
                    ForEach(Array(suggestions.enumerated()), id: \.element.id) { i, sg in
                        if i > 0 { NoctRowDivider(inset: 52) }
                        Button(action: { q = sg.name; type = sg.type; seed = sg; search() }) {
                            HStack(spacing: 12) {
                                Image(systemName: noctPublicTypeIcon(sg.type)).font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                                    .frame(width: 30, height: 30).background(Color.white.opacity(0.1), in: Circle())
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(sg.name).font(.noct(14, .semibold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                    Text(sg.type.isEmpty ? sg.city : "\(noctLoc(sg.type)) · \(sg.city)").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                                }
                                Spacer()
                                Image(systemName: seed == sg ? "checkmark.circle.fill" : "magnifyingglass").font(.caption).foregroundColor(TonightStyle.lilac)
                            }.padding(.horizontal, 12).padding(.vertical, 9).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func address(_ it: MKMapItem) -> String {
        let p = it.placemark
        return [p.thoroughfare, p.subLocality, p.locality, p.administrativeArea].compactMap { $0 }.joined(separator: ", ")
    }
    private func search() {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return }
        searching = true; picked = nil
        let r = MKLocalSearch.Request()
        r.naturalLanguageQuery = seed.map { "\($0.name) \($0.city)" } ?? t
        MKLocalSearch(request: r).start { res, _ in
            Task { @MainActor in
                results = res?.mapItems ?? []
                searching = false
                // Öneri zaten eklenmiş bir yerse (başka adla): bağla, listeden kaldır
                if let sg = seed, let first = results.first {
                    let c = first.placemark.coordinate
                    if let near = manager.publicPlaceNear(lat: c.latitude, lon: c.longitude) {
                        manager.linkSeed(sg.name, to: near.id)
                        addedNow.insert(sg.name)
                        message = String(localized: "Already on Noct as “\(near.name)”. Removed from the list.")
                        results = []; seed = nil; q = ""; type = nil
                        return
                    }
                }
                if results.count == 1 { picked = results.first }
            }
        }
    }
    private func save() {
        guard let it = picked, let t = type else { return }
        saving = true
        let c = it.placemark.coordinate
        let name = it.name ?? q
        let mapId = "\(name.lowercased())_\(String(format: "%.4f", c.latitude))_\(String(format: "%.4f", c.longitude))"
        let seedName = seed?.name
        Task {
            let e = await manager.createPublicVenue(name: name, type: t, lat: c.latitude, lon: c.longitude, address: address(it), mapId: mapId, seedName: seedName)
            saving = false
            if let e = e { message = e } else {
                message = "✓ " + String(localized: "\(name) is on the map. Organizers can now propose events there.")
                addedNow.insert(name); if let s = seedName { addedNow.insert(s) }
                picked = nil; results = []; q = ""; type = nil; seed = nil
                HapticManager.shared.simpleSuccess()
            }
        }
    }
}


/// Kamuya açık alanı düzenle: ad, tür, adres, konum; ya da sil
struct EditPublicPlaceSheet: View {
    @ObservedObject var manager: NoctManager
    let biz: BusinessProfile
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var type = ""
    @State private var address = ""
    @State private var q = ""
    @State private var results: [MKMapItem] = []
    @State private var newPin: MKMapItem?
    @State private var saving = false
    @State private var message: String?
    @State private var confirmDelete = false
    @State private var showPage = false
    @State private var loaded = false

    private var eventCount: Int { biz.events.activeEvents.count }

    var body: some View {
        NoctPage(title: "Edit place", subtitle: biz.name, onClose: { dismiss() }) {
            if let m = message {
                Text(m).font(.caption).bold().foregroundColor(.orange).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("NAME").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                NoctField(prompt: "Place name", text: $name, big: true)
                NoctField(prompt: "Address", text: $address, icon: "mappin.and.ellipse")
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("TYPE").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                NoctFlowLayout {
                    ForEach(noctPublicPlaceTypes, id: \.key) { t in
                        NoctChip(text: noctLoc(t.key), icon: t.icon, on: type == t.key) { type = t.key }
                    }
                    NoctChip(text: String(localized: "No type"), on: type.isEmpty) { type = "" }
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                Text("WRONG PIN? MOVE IT").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                NoctSearchField(text: $q, prompt: "Search the right place on the map").onSubmit(search)
                if let p = newPin {
                    Label(String(localized: "New pin: \(p.name ?? "")"), systemImage: "mappin.circle.fill").font(.caption).bold().foregroundColor(.green).padding(.horizontal, 4)
                }
                if !results.isEmpty {
                    NoctListSection {
                        ForEach(Array(results.prefix(6).enumerated()), id: \.offset) { i, it in
                            if i > 0 { NoctRowDivider(inset: 12) }
                            Button(action: { newPin = it; if let n = it.name, name.isEmpty { name = n }; results = [] }) {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(it.name ?? "").font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                        Text([it.placemark.thoroughfare, it.placemark.locality].compactMap { $0 }.joined(separator: ", ")).font(.caption).foregroundColor(NoctTheme.secondaryText)
                                    }
                                    Spacer()
                                    Image(systemName: "mappin.and.ellipse").foregroundColor(TonightStyle.lilac)
                                }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
            }
            Button(action: save) {
                HStack(spacing: 8) {
                    if saving { ProgressView().tint(.white) }
                    Text("Save changes").font(.noct(16, .heavy))
                }
                .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 50).background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain).disabled(saving)
            Button(action: { showPage = true }) {
                Label("See the place page", systemImage: "eye").font(.noct(14, .bold)).foregroundColor(TonightStyle.lilac)
                    .frame(maxWidth: .infinity).frame(height: 44).background(Color.white.opacity(0.06), in: Capsule())
            }.buttonStyle(.plain)
            Button(action: { confirmDelete = true }) {
                Text("Delete this place").font(.noct(14, .bold)).foregroundColor(.red)
                    .frame(maxWidth: .infinity).frame(height: 44).background(Color.red.opacity(0.1), in: Capsule())
            }.buttonStyle(.plain)
        }
        .presentationDragIndicator(.visible)
        .onAppear { if !loaded { loaded = true; name = biz.name; type = biz.type; address = biz.details.address } }
        .sheet(isPresented: $showPage) { NoctSheetWrap {
            if let s = manager.activeHotspots.first(where: { $0.id == biz.id }) { VenueDetailView(manager: manager, spot: s, showAuthFlow: .constant(false)) }
        } }
        .confirmationDialog("Delete \(biz.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Task { if let e = await manager.deletePublicVenue(biz.id) { message = e } else { dismiss() } }
            }
        } message: {
            Text(eventCount > 0 ? String(localized: "It has \(eventCount) upcoming events. They disappear too.") : String(localized: "It's removed from the map. You can add it again later."))
        }
    }

    private func search() {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard t.count >= 2 else { return }
        let r = MKLocalSearch.Request(); r.naturalLanguageQuery = t
        MKLocalSearch(request: r).start { res, _ in Task { @MainActor in results = res?.mapItems ?? [] } }
    }
    private func save() {
        saving = true; message = nil
        let c = newPin?.placemark.coordinate
        if let c = c, let near = manager.publicPlaceNear(lat: c.latitude, lon: c.longitude, excluding: biz.id) {
            message = String(localized: "“\(near.name)” is already at that spot.")
            saving = false; return
        }
        let addr = newPin.map { [$0.placemark.thoroughfare, $0.placemark.subLocality, $0.placemark.locality].compactMap { $0 }.joined(separator: ", ") } ?? address
        Task {
            let e = await manager.updatePublicVenue(biz.id, name: name, type: type, address: addr, lat: c?.latitude, lon: c?.longitude)
            saving = false
            if let e = e { message = e } else { HapticManager.shared.simpleSuccess(); dismiss() }
        }
    }
}


/// Gündüz etkinliği seçilince akşam saati sabaha alınır (yoga, koşu, spor, plaj…): 09:00–11:00 (plaj / market: 12:00–18:00)
func noctDaytimeShift(_ category: String?, _ start: inout Date, _ end: inout Date) {
    guard let c = category, noctDaytimeCategories.contains(c) else { return }
    let cal = Calendar.current
    guard cal.component(.hour, from: start) >= 17 || cal.component(.hour, from: start) < 6 else { return }
    let long = c == "Day & Beach" || c == "Market"
    let s = cal.date(bySettingHour: long ? 12 : 9, minute: 0, second: 0, of: start) ?? start
    start = s.addingTimeInterval(s < Date() ? 86400 : 0)
    end = start.addingTimeInterval(long ? 6 * 3600 : 2 * 3600)
}

// MARK: - KULLANICI SEÇİCİ: başta sabit "@", yazdıkça profil fotoğraflı öneriler
/// Davetlerde yanlış kişiye gitmesin diye: kişi listeden seçilir, seçilen kişi fotoğrafıyla görünür.
struct NoctUserPicker: View {
    @Binding var text: String
    var prompt: LocalizedStringKey = "username"
    var excludeIds: [String] = []
    @State private var results: [User] = []
    @State private var picked: User?
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let p = picked {
                    ProfileCircle(imgBase64: p.profileImgBase64, size: 28, fallbackIcon: "person.fill")
                }
                Text(verbatim: "@").font(.noct(17, .heavy)).foregroundColor(TonightStyle.lilac)
                TextField(prompt, text: $text)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .foregroundColor(NoctTheme.text).focused($focused)
                if picked != nil {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                }
                if !text.isEmpty {
                    Button(action: { text = ""; picked = nil; results = [] }) {
                        Image(systemName: "xmark.circle.fill").foregroundColor(NoctTheme.secondaryText)
                    }.buttonStyle(.plain).accessibilityLabel(Text("Clear"))
                }
            }
            .padding(.horizontal, 14).frame(height: 46)
            .background(NoctTheme.surface, in: Capsule())
            .overlay(Capsule().stroke(picked != nil ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.clear), lineWidth: 1.5))

            if picked == nil && !results.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(results.enumerated()), id: \.element.id) { i, u in
                        if i > 0 { NoctRowDivider(inset: 56) }
                        Button(action: { picked = u; text = u.username; results = []; focused = false; HapticManager.shared.lightImpact() }) {
                            HStack(spacing: 12) {
                                ProfileCircle(imgBase64: u.profileImgBase64, size: 36, fallbackIcon: "person.fill")
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: u.shownName).font(.noct(15, .semibold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                    if u.hasDisplayName { Text(verbatim: "@" + u.username).font(.caption).foregroundColor(NoctTheme.secondaryText) }
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .onChange(of: text) { _, v in
            if v.hasPrefix("@") { text = String(v.drop(while: { $0 == "@" })); return }
            if let p = picked, p.username != v { picked = nil }
        }
        .task(id: text) {
            let q = text.trimmingCharacters(in: .whitespaces).lowercased()
            guard picked == nil, q.count >= 1 else { results = []; return }
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            let me = Auth.auth().currentUser?.uid
            let found = await NoctSearch.people(q, limit: 12)
            guard !Task.isCancelled else { return }
            let list = Array(NoctSearch.rank(found.filter { $0.id != me && !excludeIds.contains($0.id) }, query: q, me: nil).prefix(6))
            // Tam eşleşme varsa otomatik seç
            if let exact = list.first(where: { $0.usernameLower == q || $0.username.lowercased() == q }), list.count == 1 {
                picked = exact; results = []
            } else {
                results = list
            }
        }
    }
}
