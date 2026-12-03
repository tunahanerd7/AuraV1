import SwiftUI
import Combine
import MapKit
import FirebaseFirestore

// MARK: - SEÇMELİ ALANLAR: ARA, SEÇ, YOKSA KENDİN EKLE
// Her seçmeli alanda (mekân türü, müzik, özellikler, ilgi alanları, türler) kullanıcı yazar;
// listede varsa altta önerilir, yoksa "+ Ekle" ile kendi etiketini ekler.
// Eklenen etiket topluluğa kaydedilir; en az 2 kişi aynı şeyi eklediğinde herkese öneri olarak çıkar
// (tek kişinin yazdığı uygunsuz bir şey başkalarına görünmesin diye).

@MainActor
final class NoctTagStore: ObservableObject {
    static let shared = NoctTagStore()
    @Published private(set) var counts: [String: [String: Int]] = [:]
    private var loaded: Set<String> = []

    func load(_ category: String) {
        guard !loaded.contains(category) else { return }
        loaded.insert(category)
        Firestore.firestore().collection("tagSuggestions").document(category).getDocument { [weak self] snap, _ in
            let c = (snap?.data()?["counts"] as? [String: Any])?.compactMapValues { ($0 as? NSNumber)?.intValue } ?? [:]
            Task { @MainActor in self?.counts[category] = c }
        }
    }
    func add(_ category: String, _ tag: String) {
        counts[category, default: [:]][tag, default: 0] += 1
        Firestore.firestore().collection("tagSuggestions").document(category)
            .setData(["counts": [tag: FieldValue.increment(Int64(1))], "tagTouch": tag], merge: true) { _ in }
    }
    /// Topluluğun eklediği (en az 2 kişi) etiketler, en çok kullanılan önce
    func community(_ category: String) -> [String] {
        (counts[category] ?? [:]).filter { $0.value >= 2 }.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.map { $0.key }
    }

    /// Yazılanı düzgün bir etikete çevir: boşlukları sadeleştir, ilk harfi büyük, en fazla 30 harf
    static func clean(_ raw: String) -> String {
        let t = raw.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        guard let f = t.first else { return "" }
        return String((String(f).uppercased(with: Locale.current) + t.dropFirst()).prefix(30))
    }
}

private func noctFold(_ s: String) -> String {
    s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale.current)
}

struct NoctTagPicker: View {
    let category: String
    /// (başlık, öneriler). Başlık boşsa başlıksız tek grup.
    var groups: [(String, [String])]
    @Binding var selected: [String]
    var max: Int = 0            // 0 = sınırsız
    var single: Bool = false    // tek seçim (ör. mekânın müziği)
    var prompt: LocalizedStringKey = "Search or add your own"
    @ObservedObject private var store = NoctTagStore.shared
    @State private var q = ""
    @State private var showAll = false   // yazmadan önce tüm listeyi görmek isterse

    private var builtIn: [String] { groups.flatMap { $0.1 } }
    private var full: Bool { max > 0 && selected.count >= max && !single }
    private var extras: [String] {
        // Listede olmayan seçilmişler + topluluğun ekledikleri
        let known = Set(builtIn.map(noctFold))
        var out: [String] = []
        var seen = known
        for t in selected + store.community(category) where !seen.contains(noctFold(t)) { seen.insert(noctFold(t)); out.append(t) }
        return out
    }
    private var query: String { q.trimmingCharacters(in: .whitespaces) }
    private var matches: [String] {
        let f = noctFold(query)
        var seen = Set<String>()
        return (builtIn + extras).filter { t in
            (noctFold(t).contains(f) || noctFold(noctLoc(t)).contains(f)) && seen.insert(noctFold(t)).inserted
        }
    }
    private var exactExists: Bool {
        let f = noctFold(NoctTagStore.clean(query))
        return (builtIn + extras).contains { noctFold($0) == f || noctFold(noctLoc($0)) == f }
    }

    private func toggle(_ t: String) {
        if single { selected = [t]; return }
        if let i = selected.firstIndex(of: t) { selected.remove(at: i) }
        else if !full { selected.append(t) }
    }
    private func addCustom() {
        let t = NoctTagStore.clean(query)
        guard t.count >= 2, !full || single else { return }
        if let existing = (builtIn + extras).first(where: { noctFold($0) == noctFold(t) || noctFold(noctLoc($0)) == noctFold(t) }) {
            if !selected.contains(existing) { toggle(existing) }
        } else {
            store.add(category, t)
            toggle(t)
        }
        q = ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundColor(NoctTheme.secondaryText)
                TextField(prompt, text: $q).foregroundColor(NoctTheme.text).submitLabel(.done).onSubmit(addCustom)
                if !query.isEmpty {
                    Button(action: { q = "" }) { Image(systemName: "xmark.circle.fill").foregroundColor(NoctTheme.secondaryText) }.buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 12).frame(height: 44)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            if !query.isEmpty {
                NoctFlowLayout {
                    ForEach(matches.prefix(24), id: \.self) { t in
                        NoctChip(text: noctLoc(t), on: selected.contains(t), dim: full && !selected.contains(t)) { toggle(t); q = "" }
                    }
                    if !exactExists && NoctTagStore.clean(query).count >= 2 {
                        Button(action: addCustom) {
                            HStack(spacing: 5) {
                                Image(systemName: "plus").font(.system(size: 12, weight: .heavy))
                                Text("Add “\(NoctTagStore.clean(query))”").font(.noct(13, .bold))
                            }
                            .foregroundColor(.white).padding(.horizontal, 14).frame(height: 34)
                            .background(TonightStyle.grad, in: Capsule())
                        }.buttonStyle(.plain).disabled(full).opacity(full ? 0.4 : 1)
                    }
                }
                if matches.isEmpty && !exactExists {
                    Text("Not in the list yet. Add it and it becomes an option.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
            } else if !showAll {
                // Sade görünüm: sadece seçtiklerin (dokununca çıkar) + tüm listeyi aç
                NoctFlowLayout {
                    ForEach(selected, id: \.self) { t in
                        Button(action: { if !single { selected.removeAll { $0 == t } } }) {
                            HStack(spacing: 5) {
                                Text(noctLoc(t)).font(.noct(13, .semibold))
                                if !single { Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).opacity(0.8) }
                            }
                            .foregroundColor(.white).padding(.horizontal, 12).frame(height: 32)
                            .background(TonightStyle.grad, in: Capsule())
                        }.buttonStyle(.plain)
                    }
                    Button(action: { withAnimation(.easeInOut(duration: 0.2)) { showAll = true } }) {
                        HStack(spacing: 4) {
                            Image(systemName: "list.bullet").font(.system(size: 11, weight: .bold))
                            Text(selected.isEmpty ? "See all options" : "See all").font(.noct(13, .semibold))
                        }
                        .foregroundColor(TonightStyle.lilac).padding(.horizontal, 12).frame(height: 32)
                        .overlay(Capsule().stroke(TonightStyle.lilac.opacity(0.5), lineWidth: 1))
                    }.buttonStyle(.plain)
                }
            } else {
                Button(action: { withAnimation(.easeInOut(duration: 0.2)) { showAll = false } }) {
                    Label("Hide the list", systemImage: "chevron.up").font(.caption).bold().foregroundColor(TonightStyle.lilac)
                }.buttonStyle(.plain)
                ForEach(groups.indices, id: \.self) { gi in
                    let g = groups[gi]
                    VStack(alignment: .leading, spacing: 8) {
                        if !g.0.isEmpty {
                            Text(noctLoc(g.0).uppercased()).font(.noct(10, .bold)).kerning(1.2).foregroundColor(TonightStyle.lilac).padding(.horizontal, 4)
                        }
                        NoctFlowLayout {
                            ForEach(g.1, id: \.self) { t in
                                NoctChip(text: noctLoc(t), on: selected.contains(t), dim: full && !selected.contains(t)) { toggle(t) }
                            }
                        }
                    }
                }
                if !extras.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(String(localized: "MORE").uppercased()).font(.noct(10, .bold)).kerning(1.2).foregroundColor(TonightStyle.lilac).padding(.horizontal, 4)
                        NoctFlowLayout {
                            ForEach(Array(extras.prefix(20)), id: \.self) { t in
                                NoctChip(text: noctLoc(t), on: selected.contains(t), dim: full && !selected.contains(t)) { toggle(t) }
                            }
                        }
                    }
                }
            }
        }
        .onAppear { store.load(category) }
    }
}

// MARK: - TELEFON: ÜLKE KODU + NUMARA (dünya çapında)
struct NoctDialCountry: Identifiable, Hashable {
    let iso: String; let dial: String
    var id: String { iso }
    var flag: String { iso.unicodeScalars.compactMap { UnicodeScalar(127397 + $0.value) }.map { String($0) }.joined() }
    var name: String { Locale.current.localizedString(forRegionCode: iso) ?? iso }
}

enum NoctDial {
    // ISO → arama kodu
    static let table: [String: String] = [
        "TR": "90", "US": "1", "CA": "1", "GB": "44", "DE": "49", "FR": "33", "IT": "39", "ES": "34", "PT": "351", "NL": "31", "BE": "32",
        "CH": "41", "AT": "43", "IE": "353", "LU": "352", "DK": "45", "SE": "46", "NO": "47", "FI": "358", "IS": "354", "PL": "48",
        "CZ": "420", "SK": "421", "HU": "36", "RO": "40", "BG": "359", "GR": "30", "CY": "357", "MT": "356", "HR": "385", "SI": "386",
        "RS": "381", "BA": "387", "ME": "382", "MK": "389", "AL": "355", "XK": "383", "EE": "372", "LV": "371", "LT": "370", "UA": "380",
        "MD": "373", "BY": "375", "RU": "7", "KZ": "7", "GE": "995", "AM": "374", "AZ": "994", "UZ": "998", "TM": "993", "KG": "996",
        "TJ": "992", "IR": "98", "IQ": "964", "SY": "963", "LB": "961", "JO": "962", "IL": "972", "PS": "970", "SA": "966", "AE": "971",
        "QA": "974", "KW": "965", "BH": "973", "OM": "968", "YE": "967", "EG": "20", "LY": "218", "TN": "216", "DZ": "213", "MA": "212",
        "NG": "234", "GH": "233", "KE": "254", "ET": "251", "TZ": "255", "UG": "256", "ZA": "27", "SN": "221", "CI": "225", "CM": "237",
        "IN": "91", "PK": "92", "BD": "880", "LK": "94", "NP": "977", "AF": "93", "CN": "86", "HK": "852", "TW": "886", "JP": "81",
        "KR": "82", "MN": "976", "TH": "66", "VN": "84", "MY": "60", "SG": "65", "ID": "62", "PH": "63", "KH": "855", "MM": "95",
        "AU": "61", "NZ": "64", "MX": "52", "BR": "55", "AR": "54", "CL": "56", "CO": "57", "PE": "51", "VE": "58", "EC": "593",
        "UY": "598", "PY": "595", "BO": "591", "CR": "506", "PA": "507", "DO": "1", "CU": "53", "JM": "1", "GT": "502", "HN": "504",
        "SV": "503", "NI": "505", "MC": "377", "AD": "376", "SM": "378", "LI": "423", "MV": "960", "MU": "230", "SC": "248"
    ]
    static var all: [NoctDialCountry] {
        table.map { NoctDialCountry(iso: $0.key, dial: $0.value) }.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
    }
    static var defaultCountry: NoctDialCountry {
        let iso = Locale.current.region?.identifier ?? "TR"
        return NoctDialCountry(iso: table[iso] != nil ? iso : "TR", dial: table[iso] ?? "90")
    }
    /// "+90 532..." → (ülke, numara)
    static func split(_ full: String) -> (NoctDialCountry, String) {
        let clean = noctCleanPhone(full)
        guard clean.hasPrefix("+") else {
            var digits = clean.filter { $0.isNumber }
            if digits.hasPrefix("0") { digits.removeFirst() }
            return (defaultCountry, digits)
        }
        let digits = String(clean.dropFirst())
        // En uzun eşleşen kod; aynı kodda telefonun ülkesi tercih edilir
        for len in stride(from: 4, through: 1, by: -1) where digits.count > len {
            let code = String(digits.prefix(len))
            let cands = table.filter { $0.value == code }.map { $0.key }
            if !cands.isEmpty {
                let iso = cands.contains(defaultCountry.iso) ? defaultCountry.iso : (code == "1" ? "US" : (code == "7" ? "RU" : cands.sorted().first!))
                return (NoctDialCountry(iso: iso, dial: code), String(digits.dropFirst(len)))
            }
        }
        return (defaultCountry, digits)
    }
}

struct NoctPhoneField: View {
    @Binding var phone: String          // "+90 5321234567" biçiminde saklanır
    var prompt: LocalizedStringKey = "Phone number"
    @State private var country = NoctDial.defaultCountry
    @State private var number = ""
    @State private var showPicker = false
    @State private var loaded = false

    private func push() {
        var n = number.filter { $0.isNumber }
        if n.hasPrefix("0") { n.removeFirst() }   // yerel baştaki 0 atılır
        phone = n.isEmpty ? "" : "+\(country.dial) \(n)"
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: { showPicker = true }) {
                HStack(spacing: 5) {
                    Text(country.flag).font(.noct(18, .regular))
                    Text("+\(country.dial)").font(.noct(15, .bold)).monospacedDigit().foregroundColor(NoctTheme.text)
                    Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundColor(NoctTheme.secondaryText)
                }
                .padding(.horizontal, 10).frame(height: 36)
                .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }.buttonStyle(.plain)
            TextField(prompt, text: $number)
                .keyboardType(.phonePad).textContentType(.telephoneNumber).foregroundColor(NoctTheme.text)
                .onChange(of: number) { _, _ in push() }
            if noctPhoneLooksValid(phone) { Image(systemName: "checkmark.circle.fill").foregroundColor(.green) }
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if !phone.isEmpty { let p = NoctDial.split(phone); country = p.0; number = p.1 }
        }
        .onChange(of: phone) { _, v in
            // Numara sonradan yüklendiyse (ör. kişisel bilgiler) alanı doldur
            if number.isEmpty && !v.isEmpty { let p = NoctDial.split(v); country = p.0; number = p.1 }
        }
        .sheet(isPresented: $showPicker) { NoctSheetWrap {
            NoctCountryPicker(selected: country) { c in country = c; push() }
        } }
    }
}

struct NoctCountryPicker: View {
    let selected: NoctDialCountry
    let onPick: (NoctDialCountry) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    private var list: [NoctDialCountry] {
        let t = q.trimmingCharacters(in: .whitespaces)
        let all = NoctDial.all
        guard !t.isEmpty else { return [NoctDial.defaultCountry] + all.filter { $0.iso != NoctDial.defaultCountry.iso } }
        let f = noctFold(t).replacingOccurrences(of: "+", with: "")
        return all.filter { noctFold($0.name).contains(f) || $0.dial.hasPrefix(f) || $0.iso.lowercased() == f }
    }
    var body: some View {
        NoctPage(title: "Country code", subtitle: nil, onClose: { dismiss() }) {
            NoctSearchField(text: $q, prompt: "Search country or code")
            NoctListSection {
                ForEach(Array(list.enumerated()), id: \.element.id) { i, c in
                    if i > 0 { NoctRowDivider(inset: 52) }
                    Button(action: { onPick(c); dismiss() }) {
                        HStack(spacing: 12) {
                            Text(c.flag).font(.noct(24, .regular))
                            Text(c.name).font(.noct(15, .semibold)).foregroundColor(NoctTheme.text)
                            Spacer()
                            Text("+\(c.dial)").font(.noct(14, .bold)).monospacedDigit().foregroundColor(NoctTheme.secondaryText)
                            if c.iso == selected.iso { Image(systemName: "checkmark").foregroundColor(TonightStyle.lilac) }
                        }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

// MARK: - ADRES: HARİTADAN SEÇİLİR (rastgele adres yazılamaz)
@MainActor
final class NoctAddressSearch: NSObject, ObservableObject, MKLocalSearchCompleterDelegate {
    @Published var results: [MKLocalSearchCompletion] = []
    private let completer = MKLocalSearchCompleter()
    override init() {
        super.init()
        completer.delegate = self
        completer.resultTypes = [.address, .pointOfInterest]
    }
    func update(_ q: String, near: CLLocationCoordinate2D?) {
        if let c = near { completer.region = MKCoordinateRegion(center: c, latitudinalMeters: 50_000, longitudinalMeters: 50_000) }
        if q.trimmingCharacters(in: .whitespaces).count < 3 { results = []; completer.cancel(); return }
        completer.queryFragment = q
    }
    nonisolated func completerDidUpdateResults(_ c: MKLocalSearchCompleter) {
        let r = Array(c.results.prefix(6))
        Task { @MainActor in self.results = r }
    }
    nonisolated func completer(_ c: MKLocalSearchCompleter, didFailWithError error: Error) {}
}

struct NoctAddressField: View {
    @Binding var address: String
    @Binding var coordinate: CLLocationCoordinate2D?
    /// Adres listeden seçildi mi (ya da hiç değiştirilmedi mi)
    @Binding var verified: Bool
    @StateObject private var search = NoctAddressSearch()
    @State private var editing = false
    @State private var resolving = false
    @State private var lastSet: String?   // seçimle yazılan adres (onChange onu kullanıcı yazısı saymasın)
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "mappin.and.ellipse").font(.system(size: 14, weight: .semibold)).foregroundColor(TonightStyle.lilac).frame(width: 20).padding(.top, 2)
                TextField("Start typing the address", text: $address, axis: .vertical)
                    .lineLimit(1...3).foregroundColor(NoctTheme.text)
                    .focused($focused)
                    .onChange(of: address) { old, v in
                        // Kayıtlı adresin ekrana yüklenmesi değişiklik sayılmaz; sadece kullanıcı yazarken
                        if v == lastSet || !focused { return }
                        editing = true
                        verified = false
                        search.update(v, near: coordinate)
                    }
                if resolving { ProgressView() }
                else if verified && !address.isEmpty { Image(systemName: "checkmark.seal.fill").foregroundColor(.green) }
            }
            .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(!verified && !address.isEmpty ? Color.orange.opacity(0.6) : .clear, lineWidth: 1))

            if editing && !verified && !search.results.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(search.results.enumerated()), id: \.offset) { i, r in
                        if i > 0 { Divider().overlay(Color.white.opacity(0.06)).padding(.leading, 44) }
                        Button(action: { pick(r) }) {
                            HStack(spacing: 12) {
                                Image(systemName: "mappin.circle.fill").font(.title3).foregroundStyle(TonightStyle.grad)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.title).font(.noct(14, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                    if !r.subtitle.isEmpty { Text(r.subtitle).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(2) }
                                }
                                Spacer(minLength: 0)
                            }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(TonightStyle.lilac.opacity(0.35), lineWidth: 1))
            }
            if !verified && !address.isEmpty {
                Text("Pick the address from the list so guests find the right place on the map.")
                    .font(.caption).foregroundColor(.orange).padding(.horizontal, 4)
            }
        }
    }

    private func pick(_ r: MKLocalSearchCompletion) {
        resolving = true
        MKLocalSearch(request: MKLocalSearch.Request(completion: r)).start { res, _ in
            Task { @MainActor in
                resolving = false
                guard let item = res?.mapItems.first else { return }
                editing = false
                let pm = item.placemark
                let parts = [r.title, r.subtitle].filter { !$0.isEmpty }
                var a = parts.joined(separator: ", ")
                if a.isEmpty { a = pm.title ?? "" }
                lastSet = a
                address = a
                coordinate = pm.coordinate
                verified = true
                search.results = []
            }
        }
    }
}
