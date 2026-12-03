import SwiftUI
import UserNotifications
import PhotosUI

// MARK: - ORTAMI PAYLAŞ: kamera direkt açılır → fotoğrafın üstüne yazı → paylaş (hikâye düzenleyicisi gibi)
struct TextOverlay: Identifiable, Equatable {
    var id = UUID()
    var text: String
    var color: Color
    var filled: Bool
    var pos: CGSize = .zero
}

struct ShareMomentSheet: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    var asVenue: Bool = false
    @Environment(\.dismiss) private var dismiss

    @State private var image: UIImage?
    @State private var showCamera = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var overlays: [TextOverlay] = []
    @State private var dragStart: [UUID: CGSize] = [:]
    @State private var editing: TextOverlay?
    @State private var draft = ""
    @State private var draftColor: Color = .white
    @State private var draftFilled = false
    @State private var eventTitle: String?
    @State private var canvas: CGSize = .zero
    @State private var sending = false
    @State private var error: String?
    @State private var askedCamera = false
    @FocusState private var typing: Bool

    private let colors: [Color] = [.white, .black, Color(red: 1, green: 0.37, blue: 0.64), Color(red: 0.48, green: 0.36, blue: 1),
                                   Color(red: 0.3, green: 0.85, blue: 0.95), Color(red: 1, green: 0.8, blue: 0.2)]
    private var events: [NoctEvent] { spot.events.activeEvents.filter { !$0.cancelled && $0.startTime < manager.endOfTonight } }

    var body: some View {
        if image == nil && UIImagePickerController.isSourceTypeAvailable(.camera) {
            // Anı bırak → doğrudan Noct kamerası (ara ekran yok). Çekince düzenleyiciye geçer.
            NoctCameraView(recipient: spot.name, captureOnly: true, allowLibrary: asVenue, embedded: true) { img, _, _ in
                withAnimation(.easeOut(duration: 0.2)) { image = img }
            }
        } else {
            editorBody
        }
    }

    private var editorBody: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 12) {
                topBar
                if let img = image {
                    canvasView(img, interactive: true)
                        .aspectRatio(9 / 16, contentMode: .fit)
                        .background(GeometryReader { g in Color.clear.onAppear { canvas = g.size }.onChange(of: g.size) { _, s in canvas = s } })
                        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .onTapGesture { startText(nil) }
                } else {
                    emptyState.frame(maxHeight: .infinity)
                }
                bottomBar
            }
            .padding(.horizontal, 10)
            if editing != nil { textEditor }
        }
        .statusBarHidden()
        // Kamera butonu: fotoğrafı bırakıp kameraya geri döner
        .onChange(of: showCamera) { _, v in
            if v { showCamera = false; overlays = []; withAnimation { image = nil } }
        }
        .onChange(of: pickerItem) { _, item in
            guard let item = item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d) { image = noctCrop916(ui) }
                pickerItem = nil
            }
        }
    }

    // MARK: Üst çubuk
    private var topBar: some View {
        HStack(spacing: 10) {
            roundButton("xmark") { dismiss() }
            Spacer()
            if image != nil {
                roundButton("textformat") { startText(nil) }
            }
            if UIImagePickerController.isSourceTypeAvailable(.camera) {
                roundButton("camera.fill") { showCamera = true }
            }
            // Galeri sadece mekân hesabında: kişiler o anı kendi gözünden, kamerayla bırakır
            if asVenue || !UIImagePickerController.isSourceTypeAvailable(.camera) {
                PhotosPicker(selection: $pickerItem, matching: .images) {
                    Image(systemName: "photo.on.rectangle").font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                        .frame(width: 42, height: 42).background(.ultraThinMaterial, in: Circle())
                }
            }
        }
        .overlay {
            // Hangi mekânda, ne zaman: anın kimliği
            HStack(spacing: 6) {
                Circle().fill(Color(red: 1, green: 0.23, blue: 0.36)).frame(width: 7, height: 7)
                Text("\(spot.name) · \(Date().formatted(date: .omitted, time: .shortened))").font(.noct(13, .bold)).foregroundColor(.white).lineLimit(1)
            }
            .padding(.horizontal, 12).frame(height: 32).background(.ultraThinMaterial, in: Capsule())
            .padding(.horizontal, 60)
            .allowsHitTesting(false)
        }
        .padding(.top, 6)
    }

    private func roundButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundColor(.white)
                .frame(width: 42, height: 42).background(.ultraThinMaterial, in: Circle())
        }.buttonStyle(.plain)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "camera.aperture").font(.system(size: 54)).foregroundStyle(TonightStyle.grad)
            Text(asVenue ? String(localized: "Show people what tonight looks like") : String(localized: "How is \(spot.name) right now?"))
                .font(.noct(22, .heavy)).foregroundColor(.white).multilineTextAlignment(.center)
            Text(asVenue ? String(localized: "Posts from the venue are marked as the venue's own.")
                         : String(localized: "Leave a moment through your own eyes: the crowd, the DJ, your table. Camera only, so it's real and it's now."))
                .font(.subheadline).foregroundColor(.white.opacity(0.7)).multilineTextAlignment(.center).padding(.horizontal, 30)
            HStack(spacing: 10) {
                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                    Button(action: { showCamera = true }) {
                        Label("Open camera", systemImage: "camera.fill").bold().foregroundColor(.white)
                            .padding(.horizontal, 20).frame(height: 46).background(TonightStyle.grad, in: Capsule())
                    }.buttonStyle(.plain)
                }
                if asVenue || !UIImagePickerController.isSourceTypeAvailable(.camera) {
                    PhotosPicker(selection: $pickerItem, matching: .images) {
                        Label("Library", systemImage: "photo").bold().foregroundColor(.white)
                            .padding(.horizontal, 18).frame(height: 46).background(Color.white.opacity(0.15), in: Capsule())
                    }
                }
            }
            if !asVenue {
                Text("Stays 24 hours · people nearby and your friends see it · +20 points")
                    .font(.caption2).foregroundColor(.white.opacity(0.5)).padding(.top, 4)
            }
        }
    }

    // MARK: Tuval (görsel + yazılar)
    @ViewBuilder
    private func canvasView(_ img: UIImage, interactive: Bool) -> some View {
        GeometryReader { g in
            ZStack {
                Image(uiImage: img).resizable().scaledToFill().frame(width: g.size.width, height: g.size.height).clipped()
                ForEach(overlays) { o in
                    if interactive {
                        overlayText(o)
                            .offset(o.pos)
                            .opacity(editing?.id == o.id ? 0 : 1)
                            .gesture(
                                DragGesture()
                                    .onChanged { v in
                                        guard let i = overlays.firstIndex(where: { $0.id == o.id }) else { return }
                                        if dragStart[o.id] == nil { dragStart[o.id] = overlays[i].pos }
                                        let s = dragStart[o.id] ?? .zero
                                        overlays[i].pos = CGSize(width: s.width + v.translation.width, height: s.height + v.translation.height)
                                    }
                                    .onEnded { _ in dragStart[o.id] = nil }
                            )
                            .onTapGesture { startText(o) }
                    } else {
                        overlayText(o).offset(o.pos)
                    }
                }
            }
        }
    }

    private func overlayText(_ o: TextOverlay) -> some View {
        Text(o.text)
            .font(.noct(28, .heavy))
            .multilineTextAlignment(.center)
            .foregroundColor(o.filled ? (o.color == .white || o.color == Color(red: 1, green: 0.8, blue: 0.2) ? .black : .white) : o.color)
            .padding(.horizontal, o.filled ? 12 : 0).padding(.vertical, o.filled ? 6 : 0)
            .background(o.filled ? o.color : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .shadow(color: o.filled ? .clear : .black.opacity(0.6), radius: 4)
            .frame(maxWidth: 300)
    }

    // MARK: Yazı düzenleyici
    private func startText(_ o: TextOverlay?) {
        guard image != nil else { return }
        if let o = o {
            editing = o; draft = o.text; draftColor = o.color; draftFilled = o.filled
        } else {
            editing = TextOverlay(text: "", color: .white, filled: false); draft = ""; draftColor = .white; draftFilled = false
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { typing = true }
    }

    private func finishText() {
        guard let e = editing else { return }
        let t = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if let i = overlays.firstIndex(where: { $0.id == e.id }) {
            if t.isEmpty { overlays.remove(at: i) } else { overlays[i].text = t; overlays[i].color = draftColor; overlays[i].filled = draftFilled }
        } else if !t.isEmpty {
            overlays.append(TextOverlay(text: t, color: draftColor, filled: draftFilled))
        }
        editing = nil; typing = false
    }

    private var textEditor: some View {
        ZStack {
            Color.black.opacity(0.6).ignoresSafeArea().onTapGesture { finishText() }
            VStack {
                HStack {
                    Button(action: { draftFilled.toggle() }) {
                        Image(systemName: draftFilled ? "a.square.fill" : "a.square").font(.system(size: 22)).foregroundColor(.white)
                    }.buttonStyle(.plain)
                    Spacer()
                    Button("Done") { finishText() }.font(.headline).foregroundColor(.white)
                }.padding(.horizontal, 20).padding(.top, 14)
                Spacer()
                TextField("", text: $draft, axis: .vertical)
                    .focused($typing)
                    .font(.noct(30, .heavy))
                    .multilineTextAlignment(.center)
                    .foregroundColor(draftFilled ? (draftColor == .white || draftColor == Color(red: 1, green: 0.8, blue: 0.2) ? .black : .white) : draftColor)
                    .padding(.horizontal, draftFilled ? 12 : 0).padding(.vertical, draftFilled ? 6 : 0)
                    .background(draftFilled ? draftColor : Color.clear, in: RoundedRectangle(cornerRadius: 10))
                    .tint(.white)
                    .padding(.horizontal, 30)
                Spacer()
                HStack(spacing: 14) {
                    ForEach(Array(colors.enumerated()), id: \.offset) { _, c in
                        Button(action: { draftColor = c }) {
                            Circle().fill(c).frame(width: 30, height: 30)
                                .overlay(Circle().stroke(Color.white, lineWidth: draftColor == c ? 3 : 1.5))
                        }.buttonStyle(.plain)
                    }
                }.padding(.bottom, 20)
            }
        }
    }

    // MARK: Alt çubuk: etkinlik + paylaş
    private var bottomBar: some View {
        VStack(spacing: 10) {
            if image != nil && !events.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip(nil, String(localized: "No event"))
                        ForEach(events) { e in chip(e.title, e.title) }
                    }
                }
            }
            if let e = error { Text(e).font(.caption).foregroundColor(.red) }
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(asVenue ? spot.name : String(localized: "Live at \(spot.name)")).font(.caption).bold().foregroundColor(.white).lineLimit(1)
                    Text("Visible to everyone for 24 hours").font(.caption2).foregroundColor(.white.opacity(0.6))
                }
                Spacer()
                Button(action: send) {
                    HStack(spacing: 6) {
                        if sending { ProgressView().tint(.white) } else { Text(asVenue ? "Share" : "Leave it").bold(); Image(systemName: "arrow.right") }
                    }
                    .foregroundColor(.white).padding(.horizontal, 22).frame(height: 46)
                    .background(image == nil ? AnyShapeStyle(Color.white.opacity(0.15)) : AnyShapeStyle(TonightStyle.grad), in: Capsule())
                }.buttonStyle(.plain).disabled(image == nil || sending)
            }
        }
        .padding(.bottom, 8)
    }

    private func chip(_ value: String?, _ label: String) -> some View {
        Button(action: { eventTitle = value }) {
            Text(label).font(.caption).bold().lineLimit(1)
                .padding(.horizontal, 12).frame(height: 32)
                .background(eventTitle == value ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.12)), in: Capsule())
                .foregroundColor(.white)
        }.buttonStyle(.plain)
    }

    // MARK: Gönder: yazıları fotoğrafa işleyip paylaş
    @MainActor
    private func send() {
        guard let img = image else { return }
        sending = true; error = nil
        var final = img
        if !overlays.isEmpty && canvas.width > 0 {
            let r = ImageRenderer(content: canvasView(img, interactive: false).frame(width: canvas.width, height: canvas.height))
            r.scale = 3
            if let ui = r.uiImage { final = ui }
        }
        Task {
            // Yazılar fotoğrafın üstünde; ayrıca alt yazı eklemiyoruz (iki kez görünmesin)
            let e = await manager.postMoment(image: final, caption: "", spot: spot, asVenue: asVenue, eventTitle: eventTitle)
            sending = false
            if let e = e { error = e } else {
                if !asVenue { NoctMomentNudge.cancel() }   // anı bıraktı: hatırlatma gereksiz
                HapticManager.shared.simpleSuccess(); dismiss()
            }
        }
    }
}


// MARK: - "BİR AN BIRAK" HATIRLATMASI
// Check-in'den 40 dakika sonra (hâlâ oradaysan ve an bırakmadıysan) tek bir yerel bildirim. Ücretsiz, sunucu yok.
enum NoctMomentNudge {
    static let id = "noct.momentNudge"
    static func schedule(venueId: String, venueName: String) {
        let c = UNMutableNotificationContent()
        c.title = String(localized: "📸 How's \(venueName)?")
        c.body = String(localized: "Leave a moment through your own eyes. Your friends will see what tonight looks like.")
        c.sound = .default
        c.userInfo = ["link": "noct://share/\(venueId)"]
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.add(UNNotificationRequest(identifier: id, content: c, trigger: UNTimeIntervalNotificationTrigger(timeInterval: 40 * 60, repeats: false)))
    }
    static func cancel() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [id])
    }
}
