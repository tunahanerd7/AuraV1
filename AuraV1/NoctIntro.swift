import SwiftUI

// MARK: - İLK AÇILIŞ TANITIMI (bir kez, giriş yapmamışken)
struct NoctIntroView: View {
    let onJoin: () -> Void
    let onLook: () -> Void
    @State private var page = 0
    @State private var pulse = false

    private let pink = Color(red: 1, green: 0.37, blue: 0.64)
    private let violet = Color(red: 0.48, green: 0.36, blue: 1)

    var body: some View {
        ZStack {
            NoctTheme.bg.ignoresSafeArea()
            // Arka plan ışıltısı (sayfaya göre kayar)
            Circle().fill(violet.opacity(0.35)).frame(width: 420).blur(radius: 120)
                .offset(x: page == 1 ? 120 : -120, y: -260)
            Circle().fill(pink.opacity(0.25)).frame(width: 360).blur(radius: 120)
                .offset(x: page == 2 ? -100 : 140, y: 220)

            VStack(spacing: 0) {
                HStack {
                    Text("NOCT").font(.noct(22, .black)).kerning(6).foregroundColor(.white)
                    Spacer()
                    Button("Skip") { onLook() }.font(.subheadline).foregroundColor(.white.opacity(0.6))
                }
                .padding(.horizontal, 24).padding(.top, 12)

                TabView(selection: $page) {
                    pageView(visual: AnyView(tonightVisual), title: "Where to tonight?",
                             text: "Events near you, picked for your taste, and which ones your friends are going to.").tag(0)
                    pageView(visual: AnyView(cityVisual), title: "See the city live",
                             text: "Photos shared from inside venues, right now. Know the vibe before you go.").tag(1)
                    pageView(visual: AnyView(crewVisual), title: "Get the crew together",
                             text: "Make a plan, vote on where to go, and look out for each other on the way home.").tag(2)
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .animation(.easeInOut, value: page)

                HStack(spacing: 6) {
                    ForEach(0..<3, id: \.self) { i in
                        Capsule().fill(i == page ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.25)))
                            .frame(width: i == page ? 22 : 7, height: 7)
                    }
                }
                .animation(.spring(response: 0.3), value: page)
                .padding(.bottom, 22)

                VStack(spacing: 12) {
                    Button(action: { if page < 2 { withAnimation { page += 1 } } else { onJoin() } }) {
                        Text(page < 2 ? "Next" : "Join Noct").font(.headline).foregroundColor(.white)
                            .frame(maxWidth: .infinity).frame(height: 54)
                            .background(TonightStyle.grad, in: Capsule())
                            .shadow(color: pink.opacity(0.4), radius: 16, y: 8)
                    }.buttonStyle(.plain)
                    Button(action: page < 2 ? onJoin : onLook) {
                        Text(page < 2 ? "I already have an account" : "Look around first")
                            .font(.subheadline).bold().foregroundColor(.white.opacity(0.7))
                            .frame(maxWidth: .infinity).frame(height: 40)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal, 24).padding(.bottom, 16)
            }
        }
        .preferredColorScheme(.dark)
        .onAppear { pulse = true }
    }

    private func pageView(visual: AnyView, title: LocalizedStringKey, text: LocalizedStringKey) -> some View {
        VStack(spacing: 26) {
            Spacer(minLength: 10)
            visual.frame(height: 320)
            VStack(spacing: 10) {
                Text(title).font(.noct(32, .black)).foregroundColor(.white).multilineTextAlignment(.center)
                Text(text).font(.body).foregroundColor(.white.opacity(0.7)).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)
            Spacer(minLength: 0)
        }
    }

    // 1) Afişler + giden arkadaşlar
    private var tonightVisual: some View {
        ZStack {
            poster(colors: [violet, Color(red: 0.2, green: 0.1, blue: 0.4)], icon: "waveform", title: "TECHNO NIGHT")
                .rotationEffect(.degrees(-9)).offset(x: -70, y: 10)
            poster(colors: [Color(red: 0.1, green: 0.5, blue: 0.6), Color(red: 0.05, green: 0.15, blue: 0.25)], icon: "music.mic", title: "LIVE SET")
                .rotationEffect(.degrees(8)).offset(x: 72, y: 18)
            poster(colors: [pink, Color(red: 0.35, green: 0.08, blue: 0.25)], icon: "sparkles", title: "TONIGHT 23:00")
                .scaleEffect(1.08)
            // Arkadaşlar gidiyor
            HStack(spacing: 8) {
                HStack(spacing: -8) {
                    ForEach(0..<3, id: \.self) { i in
                        Circle().fill([violet, pink, Color(red: 0.3, green: 0.8, blue: 0.9)][i]).frame(width: 26, height: 26)
                            .overlay(Image(systemName: "person.fill").font(.system(size: 12)).foregroundColor(.white))
                            .overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                    }
                }
                Text("3 friends going").font(.noct(13, .bold)).foregroundColor(.white)
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            .offset(y: 140)
        }
    }

    private func poster(colors: [Color], icon: String, title: String) -> some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing)
            Image(systemName: icon).font(.system(size: 54, weight: .bold)).foregroundColor(.white.opacity(0.25))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(title).font(.noct(13, .black)).foregroundColor(.white).padding(12)
        }
        .frame(width: 150, height: 210)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
    }

    // 2) Canlı harita
    private var cityVisual: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 30, style: .continuous).fill(Color(red: 0.09, green: 0.1, blue: 0.16))
                .overlay(
                    Canvas { ctx, size in
                        var p = Path()
                        for i in 0...8 { let x = size.width * CGFloat(i) / 8; p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x + 40, y: size.height)) }
                        for i in 0...6 { let y = size.height * CGFloat(i) / 6; p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: size.width, y: y - 30)) }
                        ctx.stroke(p, with: .color(.white.opacity(0.05)), lineWidth: 1)
                    }
                )
                .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
                .frame(width: 290, height: 300)
            liveBubble(size: 74).offset(x: -60, y: -50)
            liveBubble(size: 58).offset(x: 75, y: -10)
            liveBubble(size: 48).offset(x: -10, y: 90)
            Circle().fill(Color.white).frame(width: 14, height: 14)
                .overlay(Circle().stroke(violet, lineWidth: 4)).offset(x: 40, y: 70)
        }
    }

    private func liveBubble(size: CGFloat) -> some View {
        ZStack {
            Circle().stroke(pink.opacity(0.6), lineWidth: 2).frame(width: size + 18, height: size + 18)
                .scaleEffect(pulse ? 1.3 : 0.95).opacity(pulse ? 0 : 1)
                .animation(.easeOut(duration: 1.8).repeatForever(autoreverses: false), value: pulse)
            Circle().fill(AngularGradient(colors: [violet, pink, violet], center: .center)).frame(width: size, height: size)
            Circle().fill(LinearGradient(colors: [Color(red: 0.25, green: 0.2, blue: 0.4), Color(red: 0.5, green: 0.2, blue: 0.35)],
                                         startPoint: .top, endPoint: .bottom))
                .frame(width: size - 7, height: size - 7)
                .overlay(Image(systemName: "camera.fill").font(.system(size: size * 0.28)).foregroundColor(.white.opacity(0.7)))
        }
    }

    // 3) Plan + oylama
    private var crewVisual: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "calendar.badge.clock").foregroundColor(.white)
                    .frame(width: 34, height: 34).background(TonightStyle.grad, in: Circle())
                VStack(alignment: .leading, spacing: 1) {
                    Text("Saturday night").font(.noct(15, .heavy)).foregroundColor(.white)
                    Text("Where are we going?").font(.caption).foregroundColor(.white.opacity(0.6))
                }
                Spacer()
            }
            voteRow("Venue A", 0.75, lead: true)
            voteRow("Venue B", 0.45, lead: false)
            voteRow("Venue C", 0.2, lead: false)
            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled").foregroundColor(.green)
                Text("Safe night is on").font(.caption).bold().foregroundColor(.white.opacity(0.8))
            }
            .padding(.top, 4)
        }
        .padding(18)
        .frame(width: 290)
        .background(Color(red: 0.11, green: 0.11, blue: 0.17), in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 24, y: 12)
    }

    private func voteRow(_ name: String, _ v: CGFloat, lead: Bool) -> some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.06))
                Capsule().fill(lead ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.15)))
                    .frame(width: g.size.width * v)
                HStack {
                    Text(name).font(.noct(13, .bold)).foregroundColor(.white)
                    Spacer()
                    if lead { Image(systemName: "crown.fill").font(.caption).foregroundColor(.yellow) }
                }.padding(.horizontal, 12)
            }
        }
        .frame(height: 36)
    }
}
