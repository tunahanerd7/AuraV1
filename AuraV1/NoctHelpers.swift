import SwiftUI
import UserNotifications
import Combine
import PhotosUI
import MapKit
@preconcurrency import Contacts

// MARK: - 0. THEME & EXTENSIONS
struct NoctTheme {
    static let bg = Color.black
    static let surface = Color(red: 0.12, green: 0.12, blue: 0.12)
    static let text = Color.white
    static let secondaryText = Color.gray
    static let accent = Color(red: 0.6, green: 0.4, blue: 1.0)
    static let secondaryBackground = Color(red: 0.08, green: 0.08, blue: 0.08)
    static let shadow = Color.black.opacity(0.5)
    
    static func getRankName(score: Int) -> String {
        switch score {
        // Seviyeler sadece emojiyle gösterilir (isim yok)
        case 0..<100: return "✦"
        case 100..<500: return "🌙"
        case 500..<1000: return "⭐"
        case 1000..<2500: return "🌅"
        case 2500..<5000: return "🔥"
        default: return "👑"
        }
    }
    
    static func getRankIcon(score: Int) -> String {
        switch score {
        case 0..<100: return "sparkle"
        case 100..<500: return "moon.stars.fill"
        case 500..<1000: return "star.circle.fill"
        case 1000..<2500: return "sunrise.fill"
        case 2500..<5000: return "flame.fill"
        default: return "crown.fill"
        }
    }
}

// UI Yardımcıları
extension View {
    func cornerRadius(_ radius: CGFloat, corners: UIRectCorner) -> some View {
        clipShape(RoundedCorner(radius: radius, corners: corners))
    }
}

struct RoundedCorner: Shape {
    var radius: CGFloat = .infinity
    var corners: UIRectCorner = .allCorners
    func path(in rect: CGRect) -> Path {
        let path = UIBezierPath(roundedRect: rect, byRoundingCorners: corners, cornerRadii: CGSize(width: radius, height: radius))
        return Path(path.cgPath)
    }
}

// MARK: - INTEGER EXTENSIONS
extension Int {
    var roundedWithAbbreviations: String {
        let number = Double(self)
        let thousand = number / 1000
        let million = number / 1000000
        if million >= 1.0 { return String(format: "%.1fM", million) }
        else if thousand >= 1.0 { return String(format: "%.1fK", thousand) }
        else { return "\(self)" }
    }
}

// MARK: - 1. RADAR & MATCH HELPERS
struct UserPlanetView: View {
    let radarUser: RadarUser
    var size: CGFloat = 50
    var at: CGPoint? = nil          // halkadaki yeri (verilirse üst üste binmeyecek şekilde dağıtılmış)
    var isFriend: Bool = true
    let action: () -> Void
    var offsetPosition: (x: CGFloat, y: CGFloat) {
        if let p = at { return (p.x, p.y) }
        let dist = min(radarUser.distance, 5000)
        let radius = 70 + (CGFloat(dist) / 5000.0) * 130
        let x = radius * cos(radarUser.angle * .pi / 180)
        let y = radius * sin(radarUser.angle * .pi / 180)
        return (x, y)
    }
    var body: some View {
        Button(action: action) {
            ProfileCircle(imgBase64: radarUser.user.profileImgBase64, size: size, fallbackIcon: "person.fill")
                .overlay(Circle().stroke(isFriend ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.green), lineWidth: 2))
                .shadow(color: NoctTheme.shadow, radius: 5)
        }
        .offset(x: offsetPosition.x, y: offsetPosition.y)
    }
}

// 👇 GÜNCELLENEN KISIM: 2 BUTONLU YAPISIYLA 👇
struct RadarUserDetailView: View {
    @ObservedObject var manager: NoctManager
    let user: User
    /// Ad yerine gösterilecek (ör. "Seninle aynı mekânda", "Yakınında · 1 km'den az")
    var note: String? = nil
    @Environment(\.dismiss) var dismiss
    @State private var showReport = false
    @State private var confirmBlock = false
    
    var body: some View {
        ZStack {
            NoctTheme.bg.ignoresSafeArea()
            VStack(spacing: 20) {
                Text("NEARBY").font(.caption).bold().kerning(2).foregroundColor(NoctTheme.secondaryText)
                
                ProfileCircle(imgBase64: user.profileImgBase64, size: 100, fallbackIcon: "person.fill")
                    .shadow(color: NoctTheme.shadow, radius: 10)
                
                // Arkadaş olmayanın adı görünmez
                Text((manager.currentUser?.friends ?? []).contains(user.id) ? "@\(user.username)" : (note ?? String(localized: "At the same venue as you")))
                    .font(.title3)
                    .foregroundColor(NoctTheme.secondaryText)
                
                if !(manager.currentUser?.friends ?? []).contains(user.id) {
                HStack(spacing: 25) {
                    // ARKADAŞ EKLE
                    Button(action: {
                        manager.sendFriendRequest(to: user.id)
                        HapticManager.shared.simpleSuccess()
                        dismiss()
                    }) {
                        VStack {
                            Image(systemName: "person.badge.plus")
                                .font(.title)
                                .foregroundColor(.black)
                            Text("ADD")
                                .font(.caption2)
                                .bold()
                                .foregroundColor(.black)
                        }
                        .frame(width: 80, height: 80)
                        .background(Color.white)
                        .clipShape(Circle())
                        .shadow(color: .white.opacity(0.3), radius: 10)
                    }
                }
                .padding(.top, 10)
                }
                
                HStack(spacing: 24) {
                    Button(action: { showReport = true }) {
                        Label("Report", systemImage: "exclamationmark.bubble").font(.caption)
                    }
                    Button(action: { confirmBlock = true }) {
                        Label("Block", systemImage: "hand.raised.fill").font(.caption)
                    }
                }
                .foregroundColor(NoctTheme.secondaryText)
                .padding(.top, 4)
            }
            .padding()
        }
        .sheet(isPresented: $showReport) { NoctSheetWrap { ReportSheet(manager: manager, target: user) } }
        .confirmationDialog("Block this person?", isPresented: $confirmBlock, titleVisibility: .visible) {
            Button("Block", role: .destructive) { manager.blockUser(user.id); dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("You won't see each other on the radar anymore.")
        }
    }
}
// 👆 -------------------------------------- 👆

struct MatchesView: View {
    @ObservedObject var manager: NoctManager
    @State private var selectedMatch: NoctMatch?
    var body: some View {
        NavigationStack {
            ZStack {
                NoctTheme.bg.ignoresSafeArea()
                if manager.myMatches.isEmpty {
                    VStack(spacing: 20) { Image(systemName: "bolt.heart.fill").font(.system(size: 50)).foregroundColor(NoctTheme.secondaryText.opacity(0.3)); Text("NO SIGNALS YET").font(.headline).foregroundColor(NoctTheme.secondaryText) }
                } else {
                    List(manager.myMatches) { match in
                        Button(action: { selectedMatch = match }) {
                            HStack {
                                Circle().fill(NoctTheme.accent).frame(width: 50, height: 50).overlay(Image(systemName: "person.fill").foregroundColor(.white))
                                VStack(alignment: .leading) { Text("MATCHED NOCTER").bold().foregroundColor(NoctTheme.text); Text("Tap to send your ONE message.").font(.caption).foregroundColor(NoctTheme.secondaryText) }
                                Spacer(); Image(systemName: "chevron.right").foregroundColor(NoctTheme.secondaryText)
                            }.padding(.vertical, 8)
                        }.listRowBackground(NoctTheme.surface)
                    }.scrollContentBackground(.hidden)
                }
            }.navigationTitle("Signals").sheet(item: $selectedMatch) { match in NoctSheetWrap { OneShotChatView(manager: manager, match: match) } }
        }
    }
}

struct OneShotChatView: View {
    @ObservedObject var manager: NoctManager
    let match: NoctMatch
    @State private var messageText = ""
    @Environment(\.dismiss) var dismiss
    
    // Mesaj gönderince ekranın güncellenmesi için eşleşmenin canlı halini kullanırız
    private var live: NoctMatch { manager.myMatches.first(where: { $0.id == match.id }) ?? match }
    private var iAmFirst: Bool { live.user1Id == manager.currentUser?.id }
    var myMessage: String? { iAmFirst ? live.user1Message : live.user2Message }
    var theirMessage: String? { iAmFirst ? live.user2Message : live.user1Message }
    private var otherId: String { iAmFirst ? live.user2Id : live.user1Id }
    
    var body: some View {
        ZStack {
            NoctTheme.bg.ignoresSafeArea()
            VStack(spacing: 30) {
                Text("SECURE CHANNEL").font(.caption).bold().kerning(3).foregroundColor(NoctTheme.accent).padding(.top, 20)
                
                if let tm = theirMessage {
                    VStack(alignment: .leading) {
                        Text("THEY WROTE:").font(.caption).bold().foregroundColor(NoctTheme.secondaryText)
                        Text(tm).font(.title3).italic().foregroundColor(NoctTheme.text)
                            .padding().background(NoctTheme.surface).cornerRadius(15)
                    }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
                } else if myMessage != nil {
                    Text("Waiting for their message...").font(.caption).italic().foregroundColor(NoctTheme.secondaryText)
                }
                
                Spacer()
                
                if let mm = myMessage {
                    VStack(alignment: .trailing) {
                        Text("YOU WROTE:").font(.caption).bold().foregroundColor(NoctTheme.secondaryText)
                        Text(mm).font(.title3).foregroundColor(.white)
                            .padding().background(NoctTheme.accent).cornerRadius(15)
                    }.frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal)
                } else {
                    VStack(spacing: 15) {
                        Text("YOU HAVE 1 MESSAGE").font(.caption).bold().foregroundColor(NoctTheme.accent)
                        TextField("Make it count...", text: $messageText)
                            .padding().background(NoctTheme.surface).cornerRadius(10)
                            .shadow(color: NoctTheme.shadow, radius: 5).foregroundColor(NoctTheme.text)
                        Button(action: {
                            if !messageText.isEmpty {
                                manager.sendOneTimeMessage(matchId: match.id, message: messageText)
                                HapticManager.shared.simpleSuccess()
                            }
                        }) {
                            Text("TRANSMIT").bold().frame(maxWidth: .infinity).padding()
                                .background(messageText.isEmpty ? Color.gray : NoctTheme.accent)
                                .foregroundColor(.white).cornerRadius(10)
                        }
                    }.padding()
                }
                
                // İkisi de yazdıysa tanışma devam edebilsin: arkadaş ekle -> NoctNoct sohbeti
                if myMessage != nil && theirMessage != nil {
                    if manager.currentUser?.friends.contains(otherId) == true {
                        Text("You are friends now. Find them in NoctNoct.").font(.caption).foregroundColor(.green)
                    } else if manager.currentUser?.outgoingRequests.contains(otherId) == true {
                        Text("Friend request sent.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    } else {
                        Button(action: { manager.sendFriendRequest(to: otherId); HapticManager.shared.simpleSuccess() }) {
                            Label("ADD AS FRIEND", systemImage: "person.badge.plus").bold()
                                .frame(maxWidth: .infinity).padding()
                                .background(NoctTheme.surface).foregroundColor(NoctTheme.accent).cornerRadius(10)
                        }.padding(.horizontal)
                    }
                }
                Spacer()
            }
        }
    }
}

// MARK: - 2. VENUE & DETAIL

// MARK: - 3. AUTH & SETTINGS
struct AuthContainerView: View {
    @ObservedObject var manager: NoctManager
    @Binding var isPresented: Bool
    @State private var mode = 0          // 0 açılış, 1 giriş, 2 kayıt, 3 şifre sıfırlama
    @State private var email = ""
    @State private var pass = ""
    @State private var pass2 = ""
    @State private var user = ""
    @State private var birth = Calendar.current.date(byAdding: .year, value: -20, to: Date()) ?? Date()
    @State private var gender: Gender = .preferNotToSay
    @State private var agreed = false
    @State private var showPass = false
    @State private var localError = ""
    @State private var infoMessage = ""
    @State private var nameStatus: UsernameStatus = .empty
    @State private var legal: LegalKind?
    
    private var maxBirth: Date { Calendar.current.date(byAdding: .year, value: -17, to: Date()) ?? Date() }
    private var minBirth: Date { Calendar.current.date(byAdding: .year, value: -90, to: Date()) ?? Date() }
    private var errorText: String { manager.authError.isEmpty ? localError : manager.authError }
    private var emailLooksValid: Bool { email.range(of: "^[^@\\s]+@[^@\\s]+\\.[^@\\s]+$", options: .regularExpression) != nil }
    
    private var passwordProblem: String? {
        if pass.count < 8 { return "At least 8 characters" }
        if pass.rangeOfCharacter(from: .letters) == nil || pass.rangeOfCharacter(from: .decimalDigits) == nil { return "Use both letters and numbers" }
        return nil
    }
    private var canJoin: Bool {
        nameStatus == .available && emailLooksValid && passwordProblem == nil && pass == pass2 && agreed
    }
    
    // MARK: Görünüm parçaları
    private func inputRow<Content: View>(icon: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon).foregroundColor(NoctTheme.secondaryText).frame(width: 20)
            content()
        }
        .padding().background(NoctTheme.surface).cornerRadius(12).foregroundColor(NoctTheme.text)
    }
    
    private func emailRow() -> some View {
        inputRow(icon: "envelope") {
            TextField("Email", text: $email)
                .keyboardType(.emailAddress).textContentType(.emailAddress)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
        }
    }
    
    private func passwordRow(_ text: Binding<String>, _ placeholder: String, isNew: Bool) -> some View {
        inputRow(icon: "lock") {
            Group {
                if showPass { TextField(placeholder, text: text) } else { SecureField(placeholder, text: text) }
            }
            .textContentType(isNew ? .newPassword : .password)
            .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(action: { showPass.toggle() }) {
                Image(systemName: showPass ? "eye.slash" : "eye").foregroundColor(NoctTheme.secondaryText)
            }
        }
    }
    
    private func hint(_ text: String, ok: Bool = false) -> some View {
        Text(text).font(.caption).foregroundColor(ok ? .green : .red)
            .frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 6)
    }
    
    private func primaryButton(_ title: String, enabled: Bool = true, action: @escaping @MainActor () async -> Void) -> some View {
        Button(action: { Task { await action() } }) {
            HStack {
                if manager.isLoadingAuth { ProgressView().tint(.white).padding(.trailing, 4) }
                Text(noctLoc(title)).bold()
            }
            .frame(maxWidth: .infinity).padding()
            .background(enabled ? NoctTheme.accent : NoctTheme.accent.opacity(0.35))
            .foregroundColor(.white).cornerRadius(15)
        }
        .disabled(!enabled || manager.isLoadingAuth)
        .padding(.top, 6)
    }
    
    private func go(_ m: Int) {
        withAnimation { mode = m; localError = ""; infoMessage = ""; manager.authError = "" }
    }
    
    // MARK: Ekranlar
    private var loginView: some View {
        VStack(spacing: 14) {
            emailRow()
            passwordRow($pass, "Password", isNew: false)
            HStack {
                Spacer()
                Button("Forgot password?") { go(3) }.font(.caption).foregroundColor(NoctTheme.accent)
            }
            primaryButton("LOG IN", enabled: emailLooksValid && !pass.isEmpty) {
                await manager.signIn(email: email, pass: pass)
            }
            Button("New here? Join Noct") { go(2) }.font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.top, 8)
        }
    }
    
    private var signupView: some View {
        VStack(spacing: 12) {
            inputRow(icon: "person") {
                TextField("Username", text: $user)
                    .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                switch nameStatus {
                case .checking: ProgressView()
                case .available: Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                case .taken, .invalid: Image(systemName: "xmark.circle.fill").foregroundColor(.red)
                default: EmptyView()
                }
            }
            .task(id: user) {
                let candidate = user
                if candidate.isEmpty { nameStatus = .empty; return }
                nameStatus = .checking
                try? await Task.sleep(nanoseconds: 450_000_000)
                if Task.isCancelled { return }
                let status = await manager.checkUsername(candidate)
                if !Task.isCancelled && candidate == user { nameStatus = status }
            }
            if let m = nameStatus.message { hint(m, ok: nameStatus == .available) }
            
            emailRow()
            if !email.isEmpty && !emailLooksValid { hint("Enter a valid email address") }

            
            passwordRow($pass, "Password", isNew: true)
            if !pass.isEmpty, let p = passwordProblem { hint(p) }
            passwordRow($pass2, "Repeat password", isNew: true)
            if !pass2.isEmpty && pass2 != pass { hint("Passwords don't match") }
            
            VStack(alignment: .leading, spacing: 8) {
                Text("BIRTH DATE").font(.caption).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
                DatePicker("Birth date", selection: $birth, in: minBirth...maxBirth, displayedComponents: .date)
                    .labelsHidden()
                Text("You must be 17 or older. Your birth date is private.").font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding().background(NoctTheme.surface).cornerRadius(12)
            
            VStack(alignment: .leading, spacing: 8) {
                Text("GENDER").font(.caption).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
                Picker("Gender", selection: $gender) {
                    ForEach(Gender.allCases) { g in Text(g.displayName).tag(g) }
                }.pickerStyle(.segmented)
            }
            .padding().background(NoctTheme.surface).cornerRadius(12)
            
            Button(action: { agreed.toggle() }) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: agreed ? "checkmark.square.fill" : "square")
                        .foregroundColor(agreed ? NoctTheme.accent : NoctTheme.secondaryText).font(.title3)
                    Text("I'm 17 or older and I agree to the Terms of Use and Privacy Policy. Noct has zero tolerance for objectionable content and abusive users.")
                        .font(.caption).foregroundColor(NoctTheme.text).multilineTextAlignment(.leading)
                }
            }.buttonStyle(.plain).padding(.top, 4)
            HStack(spacing: 20) {
                Button("Terms of Use") { legal = .terms }
                Button("Privacy Policy") { legal = .privacy }
            }.font(.caption).bold().foregroundColor(NoctTheme.accent)
            
            primaryButton("JOIN NOCT", enabled: canJoin) {
                await manager.signUp(user: User(id: "", username: user, email: email, countryCode: "", phone: "",
                                                gender: gender, birthDate: birth, profileImgBase64: ""), pass: pass)
            }
            Button("Already have an account? Log in") { go(1) }.font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.top, 8)
        }
    }
    
    private var resetView: some View {
        VStack(spacing: 14) {
            Text("Enter the email you signed up with and we'll send you a link to reset your password.")
                .font(.subheadline).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
            emailRow()
            primaryButton("SEND RESET LINK", enabled: emailLooksValid) {
                localError = ""; infoMessage = ""
                if let err = await manager.sendPasswordReset(email: email) {
                    localError = err
                } else {
                    infoMessage = String(localized: "If an account exists for this email, a reset link is on its way. Check your inbox and spam folder.")
                }
            }
            Button("Back to log in") { go(1) }.font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.top, 8)
        }
    }
    
    var body: some View {
        ZStack {
            NoctTheme.bg.ignoresSafeArea()
            VStack(spacing: 16) {
                HStack {
                    if mode != 0 {
                        Button(action: { go(mode == 3 ? 1 : 0) }) { Image(systemName: "arrow.left").foregroundColor(NoctTheme.text) }
                    }
                    Spacer()
                    Button(action: { isPresented = false }) { Image(systemName: "xmark").foregroundColor(NoctTheme.text) }
                }.font(.title2).padding(.horizontal).padding(.top)
                
                Text("NOCT").font(.system(size: mode == 2 ? 40 : 60, weight: .black)).kerning(8).foregroundColor(NoctTheme.text)
                
                if !errorText.isEmpty {
                    Text(errorText).foregroundColor(.white).font(.caption).bold()
                        .padding().frame(maxWidth: .infinity).background(Color.red).cornerRadius(10).padding(.horizontal, 30)
                }
                if !infoMessage.isEmpty {
                    Text(infoMessage).foregroundColor(.white).font(.caption).bold()
                        .padding().frame(maxWidth: .infinity).background(Color.green.opacity(0.8)).cornerRadius(10).padding(.horizontal, 30)
                }
                
                if mode == 0 {
                    VStack(spacing: 16) {
                        Spacer()
                        SocialSignInButtons(manager: manager)
                        HStack(spacing: 10) {
                            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                            Text("or").font(.caption).foregroundColor(NoctTheme.secondaryText)
                            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
                        }.padding(.vertical, 4)
                        Button("LOG IN WITH EMAIL") { go(1) }.bold().frame(maxWidth: .infinity).padding()
                            .background(NoctTheme.bg).foregroundColor(NoctTheme.text)
                            .overlay(RoundedRectangle(cornerRadius: 15).stroke(NoctTheme.text.opacity(0.5), lineWidth: 1.5))
                        Button("New here? Sign up with email") { go(2) }.font(.subheadline).bold()
                            .foregroundColor(NoctTheme.secondaryText).padding(.top, 2)
                        Spacer()
                    }.padding(40)
                } else {
                    ScrollView {
                        Group {
                            if mode == 1 { loginView }
                            else if mode == 2 { signupView }
                            else { resetView }
                        }.padding(.horizontal, 30).padding(.bottom, 40)
                    }
                    .scrollDismissesKeyboard(.interactively)
                }
            }
        }
        .onChange(of: manager.currentUser) { _, newUser in if newUser != nil { isPresented = false } }
        .sheet(item: $legal) { it in NoctSheetWrap { LegalView(kind: it) } }
    }
}

// MARK: - FIXED GUEST LANDING VIEW (HIGH CONTRAST)
struct GuestLandingView: View {
    @Binding var showAuth: Bool
    
    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VStack(spacing: 40) {
                Spacer()
                Image(systemName: "moon.stars.fill")
                    .resizable()
                    .scaledToFit()
                    .frame(width: 100, height: 100)
                    .foregroundColor(Color(red: 0.6, green: 0.4, blue: 1.0))
                    .shadow(color: .purple.opacity(0.5), radius: 20)
                Text("NOCT").font(.noct(50, .black)).kerning(8).foregroundColor(.white)
                Text("The night calls.").font(.title3).italic().foregroundColor(.gray)
                Button(action: { showAuth = true }) {
                    Text("ENTER NOCT").font(.headline).bold().foregroundColor(.black).padding().frame(width: 220).background(Color.white).cornerRadius(25).shadow(color: .white.opacity(0.3), radius: 10)
                }.padding(.top, 20)
                Spacer()
            }
        }
    }
}

// MARK: - SETTINGS & OTHERS
struct SettingsView: View {
    @Environment(\.noctInSheet) private var noctInSheet
    @ObservedObject var manager: NoctManager; @Environment(\.dismiss) var dismiss
    @State private var showDeleteConfirm = false
    @State private var showCredits = false
    @State private var legal: LegalKind?
    @State private var findable = true
    @State private var notif: UNAuthorizationStatus = .notDetermined
    @State private var showArtistApply = false
    @State private var showArtistEdit = false
    @State private var showProfileEdit = false
    @ObservedObject private var brandStore = BrandStore.shared
    @Environment(\.openURL) private var openURL

    private var version: String {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "-"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "-"
        return "\(v) (\(b))"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .top) {
                        Text("Settings").font(.noct(30, .black)).foregroundColor(NoctTheme.text)
                        Spacer()
                        Button(action: { dismiss() }) {
                            Image(systemName: "xmark").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                                .frame(width: 36, height: 36).background(.ultraThinMaterial, in: Circle())
                        }.buttonStyle(.plain).opacity(noctInSheet ? 0 : 1).disabled(noctInSheet)
                    }.padding(.top, 18)

                    accountCard

                    // HESAP
                    NoctListSection(title: "ACCOUNT") {
                        NoctSheetLink(destination: { PersonalInfoView(manager: manager) }) {
                            SettingsRow(icon: "person.text.rectangle.fill", tint: .blue, title: "Personal info",
                                        value: manager.hasContactInfo ? String(localized: "Added") : String(localized: "Needed for reservations"))
                        }.buttonStyle(.plain)
                        NoctRowDivider(inset: 56)
                        // Başvuru satırı hep aynı; onaylı profil varsa içeride sadece marka başvurusu açık
                        Button(action: { showArtistApply = true }) {
                            SettingsRow(icon: "music.mic", tint: .pink, title: "Artist, organizer, manager or brand",
                                        value: manager.pendingCreatorClaim != nil && manager.myArtist == nil ? String(localized: "Application pending")
                                             : (manager.myArtist != nil ? String(localized: "Brand") : String(localized: "Apply")))
                        }.buttonStyle(.plain)
                        // İşletme profillerim
                        ForEach(manager.currentUser?.ownedBusinesses ?? []) { b in
                            NoctRowDivider(inset: 56)
                            NoctSheetLink(destination: { VenueSettingsView(manager: manager, bizId: b.id) }) {
                                let bn = brandStore.incoming("target").filter { $0.venueId == b.id }.count
                                SettingsRow(icon: "building.2.fill", tint: .orange, title: LocalizedStringKey(b.name),
                                            value: bn > 0 ? String(localized: "\(bn) waiting") : (manager.myRole(in: b.id) ?? .staff).title, alert: bn > 0)
                            }.buttonStyle(.plain)
                        }
                        // Stüdyo: seriler, marka işbirlikleri, ekip, menajer
                        if let a = manager.myArtist {
                            NoctRowDivider(inset: 56)
                            NoctSheetLink(destination: { CreatorStudioView(manager: manager, creatorId: a.id) }) {
                                let n = brandStore.incoming("target").filter { $0.creatorId == a.id }.count
                                SettingsRow(icon: "square.grid.2x2.fill", tint: .purple, title: "Studio",
                                            value: n > 0 ? String(localized: "\(n) waiting") : String(localized: "Series, brands, team"), alert: n > 0)
                            }.buttonStyle(.plain)
                        }
                        // Ekibinde olduğum / menajeri olduğum profiller
                        ForEach(manager.otherRunnableCreators) { c in
                            NoctRowDivider(inset: 56)
                            NoctSheetLink(destination: { CreatorStudioView(manager: manager, creatorId: c.id) }) {
                                SettingsRow(icon: c.kindIcon, tint: .indigo, title: LocalizedStringKey(c.name), value: c.kindLabel)
                            }.buttonStyle(.plain)
                        }
                        // Marka profillerim
                        ForEach(brandStore.myBrands) { b in
                            NoctRowDivider(inset: 56)
                            NoctSheetLink(destination: { BrandManageView(manager: manager, brandId: b.id) }) {
                                let n = brandStore.incoming("brand").filter { $0.brandId == b.id }.count
                                SettingsRow(icon: "seal.fill", tint: .orange, title: LocalizedStringKey(b.name),
                                            value: n > 0 ? String(localized: "\(n) waiting") : String(localized: "Brand"), alert: n > 0)
                            }.buttonStyle(.plain)
                        }
                        // Marka ekibi davetleri
                        ForEach(brandStore.myBrandInvites) { b in
                            NoctRowDivider(inset: 56)
                            BrandInviteRow(brand: b)
                        }
                        // Organizatör / menajer ekip davetleri
                        ForEach(manager.creatorTeamInvites) { c in
                            NoctRowDivider(inset: 56)
                            CreatorInviteRow(manager: manager, creator: c)
                        }
                    }

                    // GİZLİLİK
                    NoctListSection(title: "PRIVACY", footer: "These apply everywhere in Noct: NoctNoct, Today, venue pages and your profile.") {
                        SettingsToggle(icon: "eye.fill", tint: .green, title: "Show my online status",
                                       detail: "Off: friends don't see you online, your last seen or the venue you're at. You still see venues and plans.",
                                       isOn: Binding(get: { manager.currentUser?.showOnline != false }, set: { manager.setOnlineVisibility($0) }))
                        NoctRowDivider(inset: 56)
                        SettingsToggle(icon: "lock.fill", tint: .purple, title: "Friends-only profile",
                                       detail: "Only friends see your photos, nights, memories, badges and friends list. Others see your name, photo and friend count.",
                                       isOn: Binding(get: { manager.currentUser?.profilePrivate == true }, set: { manager.updatePrivacy(profilePrivate: $0, hideVenues: nil) }))
                        NoctRowDivider(inset: 56)
                        SettingsToggle(icon: "mappin.slash", tint: .orange, title: "Hide the venues I go to",
                                       detail: "Nobody sees where you are right now, not in chats, NoctNoct or on your profile. Your favorite spots and venue count are hidden too.",
                                       isOn: Binding(get: { manager.currentUser?.hideVenues == true }, set: { manager.updatePrivacy(profilePrivate: nil, hideVenues: $0) }))
                        NoctRowDivider(inset: 56)
                        SettingsToggle(icon: "person.crop.rectangle.stack.fill", tint: .teal, title: "Let contacts find me",
                                       detail: "People with your email or phone in their contacts can find you. Your number is never shown.",
                                       isOn: Binding(get: { findable }, set: { v in findable = v; Task { await manager.setContactFindable(v) } }))
                        NoctRowDivider(inset: 56)
                        NoctSheetLink(destination: { BlockedUsersView(manager: manager) }) {
                            SettingsRow(icon: "hand.raised.fill", tint: .red, title: "Blocked users", value: "\(manager.currentUser?.blocked?.count ?? 0)")
                        }.buttonStyle(.plain)
                    }

                    // BİLDİRİMLER
                    NoctListSection(title: "NOTIFICATIONS") {
                        NoctSheetLink(destination: { NoctInboxView(manager: manager) }) {
                            SettingsRow(icon: "bubble.left.and.text.bubble.right.fill", tint: .purple, title: "Messages from Noct",
                                        value: manager.supportUnread > 0 ? String(localized: "\(manager.supportUnread) new")
                                             : (manager.venueInvites.isEmpty ? "" : String(localized: "\(manager.venueInvites.count) invites")),
                                        alert: manager.supportUnread > 0 || !manager.venueInvites.isEmpty)
                        }.buttonStyle(.plain)
                        NoctRowDivider(inset: 56)
                        Button(action: openNotifications) {
                            SettingsRow(icon: "bell.fill", tint: .red, title: "Notifications",
                                        value: notif == .authorized || notif == .provisional ? String(localized: "On") : (notif == .denied ? String(localized: "Off") : String(localized: "Turn on")))
                        }.buttonStyle(.plain)
                    }

                    // ADMIN — sadece admin listesindeki hesaplar görür
                    if manager.isAdmin {
                        NoctListSection(title: "ADMIN") {
                            NoctSheetLink(destination: { AdminPanelView(manager: manager) }) {
                                SettingsRow(icon: "shield.lefthalf.filled", tint: .indigo, title: "Admin panel",
                                            value: manager.adminPendingCount > 0 ? String(localized: "\(manager.adminPendingCount) waiting") : "",
                                            alert: manager.adminPendingCount > 0)
                            }.buttonStyle(.plain)
                        }
                    }

                    // HAKKINDA
                    NoctListSection(title: "ABOUT") {
                        Button(action: { legal = .privacy }) { SettingsRow(icon: "lock.shield.fill", tint: .gray, title: "Privacy Policy") }.buttonStyle(.plain)
                        NoctRowDivider(inset: 56)
                        Button(action: { legal = .terms }) { SettingsRow(icon: "doc.text.fill", tint: .gray, title: "Terms of Use") }.buttonStyle(.plain)
                        NoctRowDivider(inset: 56)
                        Button(action: { showCredits = true }) { SettingsRow(icon: "map.fill", tint: .gray, title: "Map and photo credits") }.buttonStyle(.plain)
                            .sheet(isPresented: $showCredits) { NoctSheetWrap { NoctCreditsView() } }
                        NoctRowDivider(inset: 56)
                        Button(action: { if let u = URL(string: "https://tunahanerd7.github.io/noct/") { openURL(u) } }) {
                            SettingsRow(icon: "questionmark.bubble.fill", tint: .gray, title: "Help & support")
                        }.buttonStyle(.plain)
                    }

                    NoctListSection {
                        Button(action: { manager.logout(); dismiss() }) {
                            SettingsRow(icon: "rectangle.portrait.and.arrow.right", tint: .gray, title: "Log out", chevron: false)
                        }.buttonStyle(.plain)
                        NoctRowDivider(inset: 56)
                        Button(action: { showDeleteConfirm = true }) {
                            SettingsRow(icon: "trash.fill", tint: .red, title: "Delete account", chevron: false, destructive: true)
                        }.buttonStyle(.plain)
                    }

                    Text("Noct \(version)").font(.caption2).foregroundColor(NoctTheme.secondaryText).frame(maxWidth: .infinity)
                }
                .padding(.horizontal).padding(.bottom, 40)
            }
            .background(NoctFormBackground())
            .toolbar(.hidden, for: .navigationBar)
            .task {
                findable = await manager.contactFindable()
                notif = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                if manager.isAdmin { await manager.loadAdminData(); await manager.loadAdminCreatorClaims() }
            }
            .sheet(item: $legal) { it in NoctSheetWrap { LegalView(kind: it) } }
            .sheet(isPresented: $showArtistApply) { NoctSheetWrap { CreatorApplySheet(manager: manager) } }
            .sheet(isPresented: $showArtistEdit) { NoctSheetWrap { if let a = manager.myArtist { CreatorEditSheet(manager: manager, creator: a) } } }
            .sheet(isPresented: $showProfileEdit) { NoctSheetWrap { EditProfileSheet(manager: manager) } }
            .modifier(NoctDeleteAccountAlert(manager: manager, isPresented: $showDeleteConfirm, onDeleted: { dismiss() }))
        }
    }

    /// Hesap kartı: sanatçı / eğitmen / sporcu / organizatör / menajer profili varsa türü yazar ve dokununca o profili düzenler
    private var accountCard: some View {
        Button(action: { if manager.myArtist != nil { showArtistEdit = true } else { showProfileEdit = true } }) { accountCardBody }
            .buttonStyle(.plain)
            .accessibilityHint(Text("Edit profile"))
    }

    private var accountCardBody: some View {
        let me = manager.currentUser
        return HStack(spacing: 14) {
            ProfileCircle(imgBase64: me?.profileImgBase64 ?? "", size: 58, fallbackIcon: "person.fill")
                .padding(2).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2))
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: me?.shownName ?? "").font(.noct(18, .heavy)).foregroundColor(NoctTheme.text).lineLimit(1)
                if me?.hasDisplayName == true { Text(verbatim: "@" + (me?.username ?? "")).font(.caption).foregroundColor(NoctTheme.secondaryText) }
                // Sadece e-posta doğrulanmadıysa uyarı (doğrulanmış hesapta ayrıca yazmaya gerek yok)
                if !manager.emailVerified {
                    Label("Email not verified", systemImage: "exclamationmark.circle.fill")
                        .font(.caption).foregroundColor(.orange)
                }
                if let a = manager.myArtist {
                    Text(verbatim: a.name == me?.username ? a.kindLabel : "\(a.kindLabel) · \(a.name)")
                        .font(.noct(13, .bold)).foregroundColor(TonightStyle.lilac).lineLimit(1)
                }
            }
            Spacer()
            if manager.currentUser != nil {
                VStack(spacing: 3) {
                    Image(systemName: "pencil").font(.noct(15, .bold)).foregroundColor(.white)
                        .frame(width: 36, height: 36).background(TonightStyle.grad, in: Circle())
                    Text("Edit").font(.noct(10, .semibold)).foregroundColor(NoctTheme.secondaryText)
                }
            }
        }
        .contentShape(Rectangle())
        .padding(14)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(TonightStyle.lilac.opacity(0.25), lineWidth: 1))
    }

    private func openNotifications() {
        if notif == .notDetermined {
            Task {
                _ = await NoctReminders.shared.requestPermission()
                manager.registerPush()
                notif = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
            }
        } else if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) }
    }
}

/// Ayarlar satırı: renkli kare ikon + başlık + sağda değer
struct SettingsRow: View {
    let icon: String
    var tint: Color = .gray
    let title: LocalizedStringKey
    var value: String = ""
    var alert: Bool = false
    var chevron: Bool = true
    var destructive: Bool = false
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                .frame(width: 30, height: 30).background(tint.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(title).font(.noct(15, .semibold)).foregroundColor(destructive ? .red : NoctTheme.text)
            Spacer(minLength: 6)
            if !value.isEmpty {
                Text(value).font(.caption).foregroundColor(alert ? .white : NoctTheme.secondaryText).lineLimit(1)
                    .padding(.horizontal, alert ? 8 : 0).padding(.vertical, alert ? 3 : 0)
                    .background(alert ? AnyShapeStyle(Color.red) : AnyShapeStyle(Color.clear), in: Capsule())
            }
            if chevron { Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText.opacity(0.7)) }
        }
        .padding(.horizontal, 12).padding(.vertical, 11).contentShape(Rectangle())
    }
}

/// Ayarlar anahtarı: ikon + başlık + kısa açıklama + anahtar
struct SettingsToggle: View {
    let icon: String
    var tint: Color = .gray
    let title: LocalizedStringKey
    var detail: LocalizedStringKey? = nil
    @Binding var isOn: Bool
    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                .frame(width: 30, height: 30).background(tint.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.noct(15, .semibold)).foregroundColor(NoctTheme.text)
                if let d = detail { Text(d).font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true) }
            }
            Spacer(minLength: 6)
            Toggle("", isOn: $isOn).labelsHidden().tint(TonightStyle.lilac)
        }
        .padding(.horizontal, 12).padding(.vertical, 11)
    }
}

struct EventManagementSheet: View {
    @Binding var events: [NoctEvent]
    var venueId: String = ""
    var manager: NoctManager? = nil
    var onSave: ([NoctEvent]) -> Void
    var onCancelEvent: ((NoctEvent, String) -> Void)? = nil
    @Environment(\.dismiss) var dismiss
    @State private var isAdding = false
    @State private var editing: NoctEvent?
    @State private var cancelTarget: NoctEvent?
    @State private var deleteTarget: NoctEvent?
    @State private var cancelReason = ""
    @State private var statsFor: NoctEvent?

    private var upcoming: [NoctEvent] { events.filter { $0.endTime > Date() || $0.isRecurring }.sorted { $0.startTime < $1.startTime } }
    private var past: [NoctEvent] { events.filter { !($0.endTime > Date() || $0.isRecurring) }.sorted { $0.startTime > $1.startTime } }

    var body: some View {
        NoctPage(title: "Events", subtitle: String(localized: "Changes are saved right away and your followers see them."), onClose: { dismiss() }) {
            Button(action: { isAdding = true }) {
                HStack(spacing: 12) {
                    Image(systemName: "plus").font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                        .frame(width: 44, height: 44).background(Color.white.opacity(0.22), in: Circle())
                    VStack(alignment: .leading, spacing: 2) {
                        Text("New event").font(.noct(17, .heavy)).foregroundColor(.white)
                        Text("Poster, time, music, entry and tickets").font(.caption).foregroundColor(.white.opacity(0.85))
                    }
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(.white)
                }
                .padding(14).background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }.buttonStyle(.plain)

            if events.isEmpty {
                NoctListSection { NoctEmptyState(icon: "calendar.badge.plus", title: "No events yet", text: "Add your first event. It shows on Today, your venue page and to your followers.") }
            }
            if !upcoming.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("UPCOMING", "\(upcoming.count)")
                    ForEach(upcoming) { e in eventCard(e) }
                }
            }
            if !past.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("PAST", "\(past.count)")
                    ForEach(past.prefix(10)) { e in eventCard(e).opacity(0.6) }
                }
            }
        }
        .sheet(isPresented: $isAdding) { NoctSheetWrap { AddEventSheet(events: $events, venueId: venueId, manager: manager, onDone: { onSave(events) }) } }
        .sheet(item: $editing) { e in NoctSheetWrap { AddEventSheet(events: $events, editing: e, venueId: venueId, manager: manager, onDone: { onSave(events) }) } }
        .sheet(item: $statsFor) { e in NoctSheetWrap {
            if let m = manager, let sp = m.activeHotspots.first(where: { $0.id == venueId }) {
                NoctPage(title: "Statistics", subtitle: "\(e.title) · \(e.timeText)", onClose: { statsFor = nil }) {
                    EventStatsView(manager: m, spot: sp, event: e, showReservations: true)
                    Text("Going and interested update live. Featured events get far more of both.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                }.presentationDetents([.medium, .large])
            }
        } }
        .alert("Cancel this event?", isPresented: Binding(get: { cancelTarget != nil }, set: { if !$0 { cancelTarget = nil } })) {
            TextField("Reason (shown to guests)", text: $cancelReason)
            Button("Cancel event", role: .destructive) {
                if let t = cancelTarget, let i = events.firstIndex(where: { $0.id == t.id }) {
                    let reason = String(cancelReason.trimmingCharacters(in: .whitespacesAndNewlines).prefix(200))
                    events[i].isCancelled = true
                    events[i].cancelReason = reason.isEmpty ? nil : reason
                    events[i].reservable = nil
                    events[i].reservationRequired = nil
                    onSave(events)
                    onCancelEvent?(events[i], reason)
                }
                cancelTarget = nil
            }
            Button("Keep event", role: .cancel) { cancelTarget = nil }
        } message: {
            Text("Guests will see it as cancelled with your reason. Reservations for this event will be cancelled.")
        }
        .confirmationDialog("Delete this event?", isPresented: Binding(get: { deleteTarget != nil }, set: { if !$0 { deleteTarget = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let t = deleteTarget { events.removeAll { $0.id == t.id }; onSave(events) }
                deleteTarget = nil
            }
        } message: { Text("It disappears for everyone. If people are going, cancel it instead so they see why.") }
    }

    private func sectionTitle(_ t: LocalizedStringKey, _ n: String) -> some View {
        HStack(spacing: 6) {
            Text(t).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
            Text(n).font(.noct(12, .bold)).foregroundColor(TonightStyle.lilac)
        }.padding(.horizontal, 4)
    }

    private func eventCard(_ e: NoctEvent) -> some View {
        HStack(alignment: .top, spacing: 12) {
            EventPosterView(venueId: venueId, event: e, style: .thumb)
                .frame(width: 62, height: 78).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 5) {
                Text(e.title).font(.noct(16, .heavy)).foregroundColor(NoctTheme.text).lineLimit(2)
                Text(e.timeText).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                HStack(spacing: 6) {
                    if e.cancelled { pill(String(localized: "Cancelled"), .red) }
                    if let c = e.category { pill(noctLoc(c), TonightStyle.lilac) }
                    if e.isRecurring { pill(String(localized: "Weekly"), TonightStyle.lilac) }
                    if let l = e.entryLabel { pill(l, .green) }
                    if e.reservationRequired == true { pill(String(localized: "Reservation only"), .orange) }
                    else if e.reservable == true { pill(String(localized: "Reservations"), .orange) }
                    if e.ticketURL != nil { pill(String(localized: "Tickets"), .blue) }
                }
                if let m = manager, let sp = m.activeHotspots.first(where: { $0.id == venueId }) {
                    let g = m.rsvpCount(sp, e, .going), i = m.rsvpCount(sp, e, .interested)
                    Text("🔥 \(g) going · ⭐️ \(i) interested").font(.caption2).bold().foregroundColor(TonightStyle.lilac).lineLimit(1)
                    let left = m.artistLeft(sp, e)
                    if !left.isEmpty {
                        Label(String(localized: "\(left.map(\.name).joined(separator: ", ")) left this event"), systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2).bold().foregroundColor(.orange).lineLimit(2)
                    }
                }
            }
            Spacer(minLength: 0)
            Menu {
                Button { editing = e } label: { Label("Edit", systemImage: "pencil") }
                if manager != nil { Button { statsFor = e } label: { Label("Statistics", systemImage: "chart.bar.fill") } }
                Button {
                    if let i = events.firstIndex(where: { $0.id == e.id }) {
                        events[i].reservable = e.reservable == true ? nil : true
                        if events[i].reservable == nil { events[i].reservationRequired = nil }
                        onSave(events)
                    }
                } label: { Label(e.reservable == true ? "Turn off reservations" : "Accept reservations", systemImage: "fork.knife") }
                if e.cancelled {
                    Button {
                        if let i = events.firstIndex(where: { $0.id == e.id }) { events[i].isCancelled = nil; events[i].cancelReason = nil; onSave(events) }
                    } label: { Label("Restore event", systemImage: "arrow.uturn.backward") }
                } else {
                    Button(role: .destructive) { cancelReason = ""; cancelTarget = e } label: { Label("Cancel event…", systemImage: "xmark.circle") }
                }
                Button(role: .destructive) { deleteTarget = e } label: { Label("Delete", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundColor(NoctTheme.text)
                    .frame(width: 34, height: 34).background(Color.white.opacity(0.08), in: Circle())
            }
        }
        .padding(12)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .onTapGesture { editing = e }
    }

    private func pill(_ t: String, _ c: Color) -> some View {
        Text(t).font(.noct(10, .bold)).foregroundColor(c)
            .padding(.horizontal, 7).padding(.vertical, 3).background(c.opacity(0.14), in: Capsule()).lineLimit(1)
    }
}

/// Yeni etkinlik / etkinliği düzenle (Plan kur ile aynı dil: adım adım, büyük kartlar)
struct AddEventSheet: View {
    @Binding var events: [NoctEvent]
    var editing: NoctEvent? = nil
    var venueId: String = ""
    var manager: NoctManager? = nil
    var onDone: () -> Void = {}
    @Environment(\.dismiss) var dismiss
    @State private var title = ""
    @State private var desc = ""
    @State private var category: String?
    @State private var start = AddEventSheet.defaultStart()
    @State private var end = AddEventSheet.defaultStart().addingTimeInterval(4 * 3600)
    @State private var recurring = false
    @State private var posterBase64: String? = nil
    @State private var priceText = ""
    @State private var ticketURL = ""
    @State private var reservable = false
    @State private var resRequired = false
    @State private var entryTab = 0          // 0 belirtilmedi, 1 ücretsiz, 2 ücretli
    @State private var genres: [String] = []
    @State private var lineup = ""
    @State private var artistIds: [String] = []
    @State private var loaded = false

    /// Varsayılan: bir sonraki tam saat + 2 (gündüz de olabilir)
    static func defaultStart() -> Date {
        let cal = Calendar.current
        let d = cal.date(bySettingHour: 21, minute: 0, second: 0, of: Date()) ?? Date()
        return d > Date() ? d : (cal.date(byAdding: .day, value: 1, to: d) ?? d)
    }
    private var canSave: Bool { !title.trimmingCharacters(in: .whitespaces).isEmpty && (editing != nil || end > Date()) }
    private var hasPoster: Bool { posterBase64 != nil || editing?.hasPoster == true || editing?.posterBase64 != nil }
    private var entryText: String {
        entryTab == 1 ? String(localized: "Free entry") : (entryTab == 2 ? (priceText.isEmpty ? String(localized: "Paid entry") : priceText) : "")
    }

    var body: some View {
        NoctPage(title: editing == nil ? "New event" : "Edit event",
                 subtitle: String(localized: "Day or night: parties, concerts, theatre, exhibitions. Your followers see it right away."), onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 1, title: "WHAT KIND OF EVENT?", done: category != nil)
                NoctCategoryChips(selection: $category)
                Text("Not shown on the event. It only helps Noct suggest it to the right people.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                    .onChange(of: category) { _, c in noctDaytimeShift(c, &start, &end) }
            }
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 2, title: "NAME & POSTER", done: !title.trimmingCharacters(in: .whitespaces).isEmpty && hasPoster)
                NoctField(prompt: "Event name", text: $title, big: true)
                NoctPosterField(poster: $posterBase64, hasExisting: editing?.hasPoster == true || editing?.posterBase64 != nil) {
                    if let e = editing { EventPosterView(venueId: venueId, event: e, style: .full) }
                }
                NoctField(prompt: "Description (optional): what to expect, dress code, special guests…", text: $desc, multiline: true)
            }
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 3, title: "WHEN", done: true,
                              trailing: "\(start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())) – \(end.formatted(date: .omitted, time: .shortened))")
                NoctWhenPicker(start: $start, end: $end, allowPast: editing != nil)
                SettingsToggle(icon: "repeat", tint: .purple, title: "Repeats every week",
                               detail: "Same day and time each week. Each week's guests are counted separately.", isOn: $recurring)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 4, title: "WHO'S ON?", done: !artistIds.isEmpty || !lineup.isEmpty, trailing: artistIds.isEmpty ? nil : "\(artistIds.count)")
                if let m = manager {
                    NoctArtistPicker(manager: m, ids: $artistIds)
                }
                NoctField(prompt: "Other names (not on Noct): artists, cast, speakers…", text: $lineup, icon: "person.2.fill")
            }
            if noctCategoryHasMusic(category) {
                VStack(alignment: .leading, spacing: 10) {
                    NoctStepTitle(n: 5, title: "MUSIC", done: !genres.isEmpty, trailing: genres.isEmpty ? nil : "\(genres.count)/4")
                    Text("Pick up to 4. Noct shows your event to people who like these.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                    NoctGenrePicker(genres: $genres)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: noctCategoryHasMusic(category) ? 6 : 5, title: "ENTRY & TICKETS", done: entryTab != 0)
                NoctPillPicker(options: ["Not set", "Free", "Paid"], selection: $entryTab)
                if entryTab == 2 { NoctField(prompt: "Price, e.g. 400₺ / 300₺ incl. 1 drink", text: $priceText, icon: "banknote") }
                HStack(spacing: 10) {
                    Image(systemName: "ticket.fill").font(.system(size: 14, weight: .semibold)).foregroundColor(TonightStyle.lilac).frame(width: 20)
                    TextField("Ticket link (Biletix, Passo, your site)", text: $ticketURL)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled().foregroundColor(NoctTheme.text)
                }
                .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                Text("RESERVATIONS").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.top, 6).padding(.horizontal, 4)
                NoctReservationModePicker(mode: Binding(
                    get: { resRequired ? "required" : (reservable ? "optional" : "off") },
                    set: { reservable = $0 != "off"; resRequired = $0 == "required" }), forEvent: true)
            }
            previewCard
            Color.clear.frame(height: 70)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                Label(editing == nil ? "Publish event" : "Save changes", systemImage: "sparkles")
                    .font(.noct(16, .heavy)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).frame(height: 54)
                    .background(canSave ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
            }
            .buttonStyle(.plain).disabled(!canSave)
            .padding(.horizontal).padding(.top, 8).padding(.bottom, 6)
            .background(LinearGradient(colors: [NoctTheme.bg.opacity(0), NoctTheme.bg], startPoint: .top, endPoint: .center).ignoresSafeArea())
        }
        .presentationDragIndicator(.visible)
        .onAppear(perform: load)
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let e = editing else { return }
        title = e.title; desc = e.desc; start = e.startTime; end = e.endTime > e.startTime ? e.endTime : e.startTime.addingTimeInterval(3 * 3600)
        category = e.category
        recurring = e.isRecurring; priceText = e.priceText ?? ""; ticketURL = e.ticketURL ?? ""
        reservable = e.reservable == true
        resRequired = e.reservationRequired == true
        entryTab = e.entryType == "free" ? 1 : (e.entryType == "paid" ? 2 : 0)
        genres = e.genres ?? []; lineup = e.lineup ?? ""; artistIds = e.artistIds ?? []
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("PREVIEW").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            HStack(spacing: 12) {
                Group {
                    if let b64 = posterBase64, let ui = NoctImageCache.shared.thumbnail(for: b64, side: 160) { Image(uiImage: ui).resizable().scaledToFill() }
                    else if let e = editing { EventPosterView(venueId: venueId, event: e, style: .thumb) }
                    else { ZStack { TonightStyle.grad; Image(systemName: noctCategoryIcon(category)).foregroundColor(.white) } }
                }
                .frame(width: 60, height: 75).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    if let c = category { Text(noctLoc(c).uppercased()).font(.noct(9, .heavy)).kerning(1).foregroundColor(TonightStyle.lilac) }
                    Text(title.isEmpty ? String(localized: "Your event name") : title).font(.noct(15, .heavy))
                        .foregroundColor(title.isEmpty ? NoctTheme.secondaryText : NoctTheme.text).lineLimit(1)
                    Text([start.formatted(.dateTime.weekday(.abbreviated).hour().minute()), entryText].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.caption).foregroundColor(TonightStyle.lilac).lineLimit(1)
                    let names = artistIds.compactMap { manager?.creator($0)?.name } + (lineup.isEmpty ? [] : [lineup])
                    if !names.isEmpty || !genres.isEmpty {
                        Text(names.isEmpty ? genres.map { noctLoc($0) }.joined(separator: " · ") : names.joined(separator: ", "))
                            .font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(TonightStyle.lilac.opacity(0.3), lineWidth: 1))
        }
    }

    private func save() {
        guard canSave else { return }
        var e = editing ?? NoctEvent(title: "", desc: "", startTime: start, endTime: end, isRecurring: recurring, posterBase64: nil)
        e.title = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(80))
        e.desc = String(desc.trimmingCharacters(in: .whitespacesAndNewlines).prefix(600))
        e.startTime = start
        e.endTime = end > start ? end : start.addingTimeInterval(3 * 3600)
        e.isRecurring = recurring
        e.category = category
        if let p = posterBase64 { e.posterBase64 = p }
        let price = priceText.trimmingCharacters(in: .whitespaces)
        let link = ticketURL.trimmingCharacters(in: .whitespaces)
        e.entryType = entryTab == 1 ? "free" : (entryTab == 2 ? "paid" : nil)
        e.priceText = (entryTab == 2 && !price.isEmpty) ? String(price.prefix(60)) : nil
        e.ticketURL = link.isEmpty ? nil : (link.hasPrefix("http") ? link : "https://" + link)
        e.ticketMode = link.isEmpty ? nil : "external"
        e.reservable = (reservable || resRequired) ? true : nil
        e.reservationRequired = resRequired ? true : nil
        let lu = lineup.trimmingCharacters(in: .whitespacesAndNewlines)
        e.lineup = lu.isEmpty ? nil : String(lu.prefix(120))
        e.genres = (genres.isEmpty || !noctCategoryHasMusic(category)) ? nil : genres
        e.artistIds = artistIds.isEmpty ? nil : artistIds
        if let i = events.firstIndex(where: { $0.id == e.id }) { events[i] = e } else { events.append(e) }
        HapticManager.shared.simpleSuccess()
        onDone()
        dismiss()
    }
}
struct EventDetailModal: View {
    let event: NoctEvent
    var venueId: String = ""
    var featured: Bool = false
    var onTicketTap: (() -> Void)? = nil
    var onReserve: (() -> Void)? = nil
    var manager: NoctManager? = nil
    var spot: NoctSpot? = nil
    @Environment(\.dismiss) var dismiss
    @Environment(\.openURL) private var openURL
    @ObservedObject private var brands = BrandStore.shared
    @State private var openSeries = false
    @State private var descOpen = false
    @State private var calendarItem: NoctCalendarItem?

    private var ticketURL: URL? {
        guard let t = event.ticketURL?.trimmingCharacters(in: .whitespaces), !t.isEmpty else { return nil }
        return URL(string: t.lowercased().hasPrefix("http") ? t : "https://\(t)")
    }
    private var liveSpot: NoctSpot? { spot.map { s in manager?.activeHotspots.first(where: { $0.id == s.id }) ?? s } }
    private var sealKeys: [String] { BrandStore.shared.eventKeys(venueId: venueId, event: event) }
    private var sealCountry: String { BrandStore.shared.venueCountry(venueId) }
    private var hasActions: Bool { !event.cancelled && ((manager != nil && spot != nil && !(manager?.isGuest ?? true)) || ticketURL != nil || onReserve != nil) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                hero
                VStack(alignment: .leading, spacing: 20) {
                    if event.cancelled { cancelledBanner }
                    whenCard
                    if let m = manager, let s = liveSpot { EventVenueRow(manager: m, spot: s) }
                    if let sid = event.seriesId, !sid.isEmpty, let t = event.seriesTitle { seriesRow(sid, t) }
                    let seals = brands.seals(sealKeys, country: sealCountry, hideBrandIds: event.hideSeriesBrands ?? [])
                    if !seals.isEmpty {
                        block("SUPPORTED BY") {
                            BrandSealRow(keys: sealKeys, country: sealCountry, hideBrandIds: event.hideSeriesBrands ?? [])
                        }
                    }
                    if !event.desc.isEmpty {
                        block("ABOUT") {
                            Text(event.desc).font(.body).foregroundColor(NoctTheme.text.opacity(0.88))
                                .lineLimit(descOpen ? nil : 5).fixedSize(horizontal: false, vertical: true)
                            if event.desc.count > 220 {
                                Button(descOpen ? "Show less" : "Read more") { withAnimation { descOpen.toggle() } }
                                    .font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                            }
                        }
                    }
                    if let m = manager {
                        let ids = spot.map { m.eventArtistIds($0, event) } ?? (event.creatorId.map { [$0] } ?? [])
                        if !ids.isEmpty {
                            block("LINEUP") { ForEach(ids, id: \.self) { cid in EventArtistRow(manager: m, creatorId: cid) } }
                        }
                    }
                }
                .padding(.horizontal).padding(.top, 6).padding(.bottom, 30)
            }
        }
        .background(NoctTheme.bg)
        .ignoresSafeArea(edges: .top)
        .safeAreaInset(edge: .bottom, spacing: 0) { if hasActions { actionBar } }
        .overlay(alignment: .topLeading) {
            // Sağ üstte ✕ var: paylaş solda
            if let m = manager, let s = spot {
                NoctShareButton(link: .event(venueId: s.id, eventId: event.id.uuidString), text: m.shareText(event: event, spot: s)).padding(16)
            }
        }
        .sheet(isPresented: $openSeries) { NoctSheetWrap { if let m = manager, let sid = event.seriesId { SeriesPageView(manager: m, seriesId: sid) } } }
        .sheet(item: $calendarItem) { it in NoctCalendarSheet(item: it).ignoresSafeArea() }
    }

    // MARK: Afiş + başlık (afişin üzerinde)
    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            EventPosterFill(venueId: venueId, event: event, fallbackLogo: spot?.img ?? "", showSeals: false)
                .aspectRatio(noctPosterAspect, contentMode: .fit)
                .frame(maxWidth: .infinity)
            LinearGradient(colors: [.clear, .clear, NoctTheme.bg.opacity(0.75), NoctTheme.bg], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    if event.isLiveNow {
                        chip("LIVE NOW", icon: "dot.radiowaves.left.and.right", bg: AnyShapeStyle(TonightStyle.hot))
                    }
                    // Etkinlik türü afişte gösterilmez: sadece arka planda öneriler için kullanılır
                    if featured { chip("Promoted", icon: "sparkles", bg: AnyShapeStyle(TonightStyle.grad)) }
                }
                Text(event.title).font(.noct(34, .black)).foregroundColor(.white)
                    .lineLimit(3).minimumScaleFactor(0.7).shadow(color: .black.opacity(0.4), radius: 8)
                // Sanatçılar aşağıda "KADRO"da: burada tekrar yazılmaz
            }
            .padding(.horizontal).padding(.bottom, 2)
        }
    }

    private func chip(_ t: LocalizedStringKey, icon: String, bg: AnyShapeStyle) -> some View {
        Label(t, systemImage: icon).font(.noct(11, .heavy)).foregroundColor(.white)
            .padding(.horizontal, 10).padding(.vertical, 6).background(bg, in: Capsule())
    }

    // MARK: Ne zaman · giriş
    private var whenCard: some View {
        let cal = Calendar.current
        let nextDay = !cal.isDate(event.startTime, inSameDayAs: event.endTime)
        return VStack(spacing: 0) {
            HStack(spacing: 14) {
                VStack(spacing: 0) {
                    Text(event.startTime.formatted(.dateTime.month(.abbreviated)).uppercased()).font(.noct(11, .heavy)).foregroundColor(.white.opacity(0.85))
                    Text(event.startTime.formatted(.dateTime.day())).font(.noct(24, .black)).foregroundColor(.white)
                }
                .frame(width: 58, height: 62).background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(event.startTime.formatted(.dateTime.weekday(.wide))).font(.noct(17, .bold)).foregroundColor(NoctTheme.text)
                    Text(verbatim: event.startTime.formatted(date: .omitted, time: .shortened) + " – " + event.endTime.formatted(date: .omitted, time: .shortened))
                        .font(.noct(15, .semibold)).foregroundColor(TonightStyle.lilac)
                    if nextDay { Text("Ends the next day").font(.caption).foregroundColor(NoctTheme.secondaryText) }
                }
                Spacer(minLength: 0)
                if !event.cancelled && event.endTime > Date() {
                    Button(action: {
                        let place = [spot?.name ?? "", spot?.details.address ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
                        let link = spot.map { NoctLink.event(venueId: $0.id, eventId: event.id.uuidString).shareURL }
                        calendarItem = NoctCalendarItem(title: event.title, start: event.startTime, end: event.endTime,
                                                        location: place, notes: event.desc, url: link)
                    }) {
                        Image(systemName: "calendar.badge.plus").font(.system(size: 18, weight: .semibold)).foregroundColor(.white)
                            .frame(width: 44, height: 44).background(Color.white.opacity(0.1), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text("Add to calendar"))
                }
            }
            .padding(14)
            if event.entryLabel != nil || event.isRecurring {
                NoctRowDivider(inset: 14)
                HStack(spacing: 16) {
                    if let e = event.entryLabel {
                        Label(e, systemImage: "ticket.fill").font(.noct(14, .bold))
                            .foregroundColor(event.entryType == "free" ? .green : NoctTheme.text)
                    }
                    if event.isRecurring {
                        Label("Every week", systemImage: "repeat").font(.noct(13, .semibold)).foregroundColor(NoctTheme.secondaryText)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 14).padding(.vertical, 12)
            }
        }
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private var cancelledBanner: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("This event has been cancelled", systemImage: "xmark.octagon.fill").font(.headline).foregroundColor(.red)
            if let r = event.cancelReason, !r.isEmpty { Text(r).font(.subheadline).foregroundColor(NoctTheme.text) }
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.red.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func seriesRow(_ sid: String, _ title: String) -> some View {
        Button(action: { openSeries = true }) {
            HStack(spacing: 12) {
                Image(systemName: "point.3.connected.trianglepath.dotted").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                    .frame(width: 38, height: 38).background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Part of a series").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    Text(verbatim: title).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                }
                Spacer()
                Text("All dates").font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(TonightStyle.lilac)
            }
            .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }.buttonStyle(.plain).disabled(manager == nil)
    }

    private func block<C: View>(_ title: LocalizedStringKey, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
            content()
        }
    }

    // MARK: Alt eylem çubuğu (her zaman elinin altında)
    private var actionBar: some View {
        // Rezervasyon zorunluysa "Rezervasyon yap" zaten üstteki çubukta
        let gated = manager.map { m in spot.map { m.needsReservation($0, event) } ?? false } ?? false
        return VStack(spacing: 10) {
            if let m = manager, let s = spot, !m.isGuest { EventRSVPBar(manager: m, spot: s, event: event) }
            if ticketURL != nil || (onReserve != nil && !gated) {
                HStack(spacing: 10) {
                    if let u = ticketURL {
                        Button(action: { onTicketTap?(); openURL(u) }) {
                            Label("Get tickets", systemImage: "ticket.fill").font(.noct(15, .bold)).frame(maxWidth: .infinity).frame(height: 48)
                                .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 14, style: .continuous)).foregroundColor(.white)
                        }.buttonStyle(.plain)
                    }
                    if let reserve = onReserve, !gated {
                        Button(action: { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { reserve() } }) {
                            Label(event.reservable == true ? "Reserve" : "Request a table", systemImage: "fork.knife").font(.noct(15, .bold))
                                .frame(maxWidth: .infinity).frame(height: 48)
                                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous)).foregroundColor(NoctTheme.text)
                        }.buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.horizontal).padding(.top, 12).padding(.bottom, 8)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) { Rectangle().fill(Color.white.opacity(0.06)).frame(height: 1) }
    }
}
struct PersonalDashboard: View {
    @ObservedObject var manager: NoctManager
    @State private var avatarItem: PhotosPickerItem?
    @State private var galleryItem: PhotosPickerItem?
    @State private var showEdit = false
    @State private var viewerItem: ViewerItem?
    @State private var showPersonalInfo = false
    @State private var showFindFriends = false
    @State private var memoryPlan: NoctPlan?
    @State private var showFriends = false
    @State private var reservationToCancel: NoctReservation?
    
    var body: some View {
        if let me = manager.currentUser {
            VStack(spacing: 24) {
                if !manager.emailVerified {
                    EmailVerifyBanner(manager: manager).padding(.horizontal).padding(.top, 16)
                }
                
                // Avatar
                ZStack(alignment: .bottomTrailing) {
                    ProfileCircle(imgBase64: me.profileImgBase64, size: 120, fallbackIcon: "person.fill")
                        .shadow(color: NoctTheme.shadow, radius: 10)
                    PhotosPicker(selection: $avatarItem, matching: .images) {
                        Image(systemName: "camera.fill").padding(8).background(NoctTheme.accent).foregroundColor(.white).clipShape(Circle())
                    }
                }.padding(.top, 30)
                
                // İsim, rütbe, biyografi
                VStack(spacing: 6) {
                    Text(me.username).font(.noct(30, .black)).foregroundColor(NoctTheme.text)
                    Text(me.rankTitle).font(.title3)
                    if let bio = me.bio, !bio.isEmpty {
                        Text(bio).font(.subheadline).foregroundColor(NoctTheme.text).multilineTextAlignment(.center).padding(.horizontal, 30).padding(.top, 4)
                    }
                    Button(action: { showEdit = true }) {
                        Text((me.bio ?? "").isEmpty && (me.interests ?? []).isEmpty ? "Complete your profile" : "Edit profile")
                            .font(.caption).bold().padding(.horizontal, 16).padding(.vertical, 8)
                            .background(NoctTheme.surface).foregroundColor(NoctTheme.text).cornerRadius(16)
                    }.padding(.top, 6)
                }
                
                if let msg = manager.profileMessage {
                    Text(msg).font(.caption).foregroundColor(.red).padding(.horizontal)
                }
                
                // Seviye ilerlemesi
                LevelProgressCard(score: me.noctScore).padding(.horizontal)
                
                
                // Profil görevleri
                ProfileQuestsCard(manager: manager,
                                  onEdit: { showEdit = true },
                                  onPersonalInfo: { showPersonalInfo = true },
                                  onFindFriends: { showFindFriends = true })
                    .padding(.horizontal)
                
                // İstatistikler
                HStack(spacing: 12) {
                    StatCard(val: "\(me.noctScore)", title: "POINTS", icon: "star.fill")
                    Button(action: { showFriends = true }) {
                        StatCard(val: "\(me.friends.count)", title: "FRIENDS", icon: "person.2.fill")
                            .overlay(alignment: .topTrailing) {
                                if !manager.pendingRequests.isEmpty {
                                    Text("\(manager.pendingRequests.count)").font(.caption2).bold().foregroundColor(.white)
                                        .frame(minWidth: 20, minHeight: 20).background(Color.red, in: Circle()).offset(x: 4, y: -6)
                                }
                            }
                    }.buttonStyle(.plain)
                    StatCard(val: "\(me.visitedVenueIds?.count ?? 0)", title: "VENUES", icon: "mappin.and.ellipse")
                }.padding(.horizontal)
                
                // Arkadaşlar kısayolu
                Button(action: { showFriends = true }) {
                    HStack(spacing: 12) {
                        HStack(spacing: -10) {
                            ForEach(manager.friends.prefix(4)) { f in
                                ProfileCircle(imgBase64: f.profileImgBase64, size: 30, fallbackIcon: "person.fill")
                                    .overlay(Circle().stroke(NoctTheme.secondaryBackground, lineWidth: 2))
                            }
                            if manager.friends.isEmpty {
                                Image(systemName: "person.2.fill").foregroundColor(NoctTheme.accent).frame(width: 30, height: 30)
                            }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Friends").bold().foregroundColor(NoctTheme.text)
                            Text(manager.pendingRequests.isEmpty ? String(localized: "Message, invite to plans, manage") : String(localized: "\(manager.pendingRequests.count) new requests"))
                                .font(.caption).foregroundColor(manager.pendingRequests.isEmpty ? NoctTheme.secondaryText : .red)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }.padding().background(NoctTheme.surface).cornerRadius(14)
                }.buttonStyle(.plain).padding(.horizontal)
                
                // Rezervasyonlarım
                let myUpcoming = manager.myReservations.filter { $0.isUpcoming && ($0.status != "cancelled" || $0.ownerNote != nil) }
                if !myUpcoming.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ProfileSectionTitle(text: "YOUR RESERVATIONS").padding(.horizontal)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 12) {
                                ForEach(myUpcoming) { r in
                                    Button(action: { if r.isActive { reservationToCancel = r } }) {
                                        VStack(alignment: .leading, spacing: 6) {
                                            HStack {
                                                Image(systemName: "fork.knife").foregroundColor(NoctTheme.accent)
                                                Text(r.venueName).font(.subheadline).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                                            }
                                            Text(r.whenText).font(.caption).foregroundColor(NoctTheme.secondaryText)
                                            if let n = r.ownerNote { Text(n).font(.caption2).foregroundColor(.red).lineLimit(2) }
                                            ReservationStatusPill(status: r.status, label: r.statusLabel)
                                        }
                                        .frame(width: 220, alignment: .leading).padding(12)
                                        .background(NoctTheme.surface).cornerRadius(15)
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.horizontal)
                        }
                    }
                }
                
                // Gece istatistikleri
                NightsSummaryView(user: me, spots: manager.activeHotspots).padding(.horizontal)
                
                // Gece anıları + gece ekibi
                NightMemoriesSection(manager: manager) { memoryPlan = $0 }
                
                // İlgi alanları
                if let interests = me.interests, !interests.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ProfileSectionTitle(text: "INTERESTS")
                        NoctFlowLayout { ForEach(interests, id: \.self) { InterestChip(text: $0, selected: true) } }
                    }.padding(.horizontal)
                }
                
                // Fotoğraflar
                VStack(alignment: .leading, spacing: 10) {
                    ProfileSectionTitle(text: "PHOTOS  \(manager.myPhotos.count)/\(noctMaxProfilePhotos)")
                    ProfilePhotoGrid(photos: manager.myPhotos, pickerItem: $galleryItem,
                                     onDelete: { manager.deleteProfilePhoto($0) },
                                     onTap: { viewerItem = ViewerItem(image: $0, seconds: nil) })
                    if !manager.myPhotos.isEmpty {
                        Text("Long-press a photo to delete it.").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                    }
                }.padding(.horizontal)
                
                // Rozetler
                VStack(alignment: .leading, spacing: 10) {
                    ProfileSectionTitle(text: "BADGES")
                    BadgesView(items: BadgeStatus.evaluate(for: me, photoCount: manager.myPhotos.count, isMe: true))
                }.padding(.horizontal)
                
                // Gittiği mekânlar
                VStack(alignment: .leading, spacing: 10) {
                    ProfileSectionTitle(text: "VENUES VISITED")
                    VisitedVenuesView(venueIds: me.visitedVenueIds ?? [], spots: manager.activeHotspots)
                }.padding(.horizontal)
                
                Spacer(minLength: 40)
            }
            .sheet(isPresented: $showEdit) { NoctSheetWrap {
                // Sanatçı hesabında kişi ve sahne kimliği aynı: tek düzenleme ekranı
                if let a = manager.myArtist { CreatorEditSheet(manager: manager, creator: a) } else { EditProfileSheet(manager: manager) }
            } }
            .sheet(isPresented: $showPersonalInfo) { NoctSheetWrap { NavigationStack { PersonalInfoView(manager: manager) } } }
            .sheet(isPresented: $showFindFriends) { NoctSheetWrap { FindFriendsView(manager: manager) } }
            .sheet(item: $memoryPlan) { it in NoctSheetWrap { PlanDetailView(manager: manager, plan: it) } }
            .sheet(isPresented: $showFriends) { NoctSheetWrap { FriendsView(manager: manager) } }
            .confirmationDialog("Cancel this reservation?", isPresented: Binding(get: { reservationToCancel != nil }, set: { if !$0 { reservationToCancel = nil } }), titleVisibility: .visible, presenting: reservationToCancel) { r in
                Button("Cancel reservation", role: .destructive) { manager.cancelReservation(r) }
                Button("Keep it", role: .cancel) {}
            } message: { r in Text("\(r.venueName) · \(r.whenText)") }
            .onAppear { manager.loadPastPlans() }
            .fullScreenCover(item: $viewerItem) { PhotoViewer(image: $0.image, seconds: nil) }
            .onChange(of: avatarItem) { _, item in
                guard let item = item else { return }
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d),
                       let c = ui.noctJPEG(maxDimension: 400, maxBytes: 80_000) {
                        manager.updateProfileImage(base64: c.base64EncodedString())
                    }
                    avatarItem = nil
                }
            }
            .onChange(of: galleryItem) { _, item in
                guard let item = item else { return }
                Task {
                    if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d),
                       let c = ui.noctJPEG(maxDimension: 1080, maxBytes: 200_000) {
                        manager.addProfilePhoto(c)
                    } else {
                        manager.profileMessage = "Could not prepare this photo."
                    }
                    galleryItem = nil
                }
            }
        }
    }
}
struct BusinessDashboard: View {
    @ObservedObject var manager: NoctManager
    let biz: BusinessProfile
    @State private var statViews: Int?
    @State private var statTickets: Int?
    @State private var events: [NoctEvent] = []
    @State private var showEventSheet = false
    @State private var showEdit = false
    @State private var photos: [NoctPhoto] = []
    @State private var photoItem: PhotosPickerItem?
    @State private var viewerItem: ViewerItem?
    @State private var photoError: String?
    @State private var showReservations = false
    @State private var showInsights = false
    @State private var showTeam = false
    @State private var showFeature = false
    @State private var showPost = false
    @State private var showPerks = false
    @State private var showScanner = false
    @State private var showGigs = false
    @State private var gigCount = 0
    @State private var showBrands = false
    @ObservedObject private var brandStore = BrandStore.shared
    @State private var showAnnounce = false
    @State private var showFollowers = false
    @State private var showPublicPage = false
    @State private var confirmClose = false
    @State private var closeError: String?
    
    private var current: BusinessProfile { manager.currentUser?.ownedBusinesses.first(where: { $0.id == biz.id }) ?? biz }
    private var live: NoctSpot? { manager.activeHotspots.first(where: { $0.id == biz.id }) }
    private var role: VenueRole { manager.myRole(in: biz.id) ?? .staff }
    
    var body: some View {
        VStack(spacing: 22) {
            // NOCT VENUE kartı (profil ile aynı dil) + rol + düzenle
            VStack(spacing: 10) {
                VenuePassCard(manager: manager, spot: live ?? NoctSpot(fromBusiness: current), liveCount: manager.insideCount(biz.id))
                HStack(spacing: 8) {
                    Label("Your role: \(role.title)", systemImage: role.icon).font(.caption).bold()
                        .padding(.horizontal, 10).frame(height: 32).background(NoctTheme.surface, in: Capsule()).foregroundColor(NoctTheme.accent)
                    Spacer()
                    Button(action: { showPublicPage = true }) {
                        Label("View page", systemImage: "eye").font(.caption).bold().foregroundColor(NoctTheme.text)
                            .padding(.horizontal, 12).frame(height: 32).background(NoctTheme.surface, in: Capsule())
                    }.buttonStyle(.plain)
                    if role.canEditProfile {
                        Button(action: { showEdit = true }) {
                            Label("Edit", systemImage: "pencil").font(.caption).bold().foregroundColor(.white)
                                .padding(.horizontal, 14).frame(height: 32).background(TonightStyle.grad, in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal).padding(.top, 10)
            
            // BU GECE paneli
            VenueTonightPanel(manager: manager, bizId: biz.id, role: role,
                              onAddEvent: { manager.venueMessage = nil; events = current.events; showEventSheet = true },
                              onPost: { if live != nil { showPost = true } },
                              onReservations: { showReservations = true })
            
            // Profil doluluğu
            if role.canEditProfile && current.completeness < 1 {
                Button(action: { showEdit = true }) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().stroke(Color.white.opacity(0.1), lineWidth: 5)
                            Circle().trim(from: 0, to: current.completeness).stroke(TonightStyle.grad, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                            Text("\(Int(current.completeness * 100))%").font(.noct(11, .heavy)).foregroundColor(NoctTheme.text)
                        }.frame(width: 46, height: 46)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Finish your venue profile").font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                            Text(String(localized: "Missing: \(current.profileChecks.filter { !$0.done }.map { $0.title }.joined(separator: " · "))"))
                                .font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(2)
                        }
                        Spacer(minLength: 4)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                    }
                    .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }.buttonStyle(.plain).padding(.horizontal)
            }

            if let msg = manager.venueMessage {
                Text(msg).font(.caption).foregroundColor(manager.venueMessageIsError ? .red : .green)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal)
            }

            // YÖNET: tüm işler tek ızgarada (rolüne göre)
            VStack(alignment: .leading, spacing: 10) {
                ProfileSectionTitle(text: "MANAGE")
                let pendingRes = manager.venueReservations.filter { $0.venueId == biz.id && (($0.status == "pending" && $0.isUpcoming) || manager.resUnread($0, asVenue: true)) }.count
                let teamCount = current.team.count + (current.ownerId.isEmpty ? 0 : 1)
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    if role.canManageEvents {
                        manageTile("calendar", "Events", String(localized: "\(current.events.activeEvents.count) upcoming"), badge: 0) {
                            manager.venueMessage = nil; events = current.events; showEventSheet = true
                        }
                        manageTile("megaphone.fill", "Announce", String(localized: "Message all followers"), badge: 0) { showAnnounce = true }
                    }
                    manageTile("fork.knife", "Reservations", current.details.acceptsReservations ? String(localized: "\(pendingRes) waiting") : String(localized: "Off"), badge: pendingRes) { showReservations = true }
                    if role.canManageEvents {
                        manageTile("music.mic", "Artist requests", gigCount > 0 ? String(localized: "\(gigCount) new") : String(localized: "Artists propose events"), badge: gigCount) { showGigs = true }
                        let bn = brandStore.incoming("target").filter { $0.venueId == biz.id }.count
                        manageTile("seal.fill", "Brand partnerships", bn > 0 ? String(localized: "\(bn) waiting") : String(localized: "Sponsors and partners"), badge: bn) { showBrands = true }
                    }
                    if role.canManageEvents && live != nil {
                        manageTile("camera.fill", "Post a moment", String(localized: "Shows on the map 24h"), badge: 0) { showPost = true }
                    }
                    if role.canEditProfile {
                        manageTile("gift.fill", "Noct perks", String(localized: "\(current.perks.filter(\.isLive).count) active"), badge: 0) { manager.venueMessage = nil; showPerks = true }
                    }
                    manageTile("qrcode.viewfinder", "Scan at the door", String(localized: "Check perk codes"), badge: 0) { showScanner = true }
                    manageTile("heart.fill", "Followers", String(localized: "\(noctCount(max(0, live?.followerCount ?? current.followerCount))) people"), badge: 0) { showFollowers = true }
                    manageTile("person.3.fill", "Team", teamCount == 1 ? String(localized: "1 person") : String(localized: "\(teamCount) people"), badge: 0) { showTeam = true }
                    if role.canEditProfile {
                        manageTile("sparkles", "Get featured", current.featuredUntil.map { $0 > Date() } == true ? String(localized: "Featured now") : String(localized: "Show up first"), badge: 0) { showFeature = true }
                    }
                }
            }
            .padding(.horizontal)
            .task(id: biz.id) { if role.canManageEvents { gigCount = await manager.fetchVenueGigRequests(biz.id).count } }
            .sheet(isPresented: $showFollowers) { NoctSheetWrap { VenueFollowersSheet(manager: manager, venueId: biz.id) } }
            .sheet(isPresented: $showFeature) { NoctSheetWrap {
                FeatureRequestSheet(manager: manager, options:
                    [FeatureOption(kind: "venue", title: current.name, subtitle: String(localized: "Your venue"), venueId: biz.id)]
                    + current.events.activeEvents.filter { !$0.cancelled && $0.endTime > Date() }.sorted { $0.startTime < $1.startTime }.prefix(12).map {
                        FeatureOption(kind: "event", title: $0.title, subtitle: $0.startTime.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()),
                                      venueId: biz.id, eventId: $0.id.uuidString)
                    })
            } }
            .sheet(isPresented: $showPublicPage) { NoctSheetWrap { VenueDetailView(manager: manager, spot: live ?? NoctSpot(fromBusiness: current), showAuthFlow: .constant(false)) } }
            .sheet(isPresented: $showAnnounce) { NoctSheetWrap { AnnounceSheet(manager: manager, source: .venue(id: biz.id, name: current.name), followerCount: max(0, live?.followerCount ?? current.followerCount)) } }
            .sheet(isPresented: $showBrands) { NoctSheetWrap { NavigationStack { BrandCollabsView(manager: manager, scope: .venue(biz.id)) } } }
            .task(id: biz.id) { await brandStore.loadMine() }
            .sheet(isPresented: $showGigs, onDismiss: { Task { gigCount = await manager.fetchVenueGigRequests(biz.id).count } }) { NoctSheetWrap {
                VenueGigRequestsSheet(manager: manager, bizId: biz.id)
            } }
            .sheet(isPresented: $showPerks) { NoctSheetWrap { PerkManagementSheet(manager: manager, bizId: biz.id, events: current.events.activeEvents, perks: current.perks) } }
            .fullScreenCover(isPresented: $showScanner) { PerkScannerSheet(manager: manager, venueId: biz.id) }
            .fullScreenCover(isPresented: $showPost) { if let s = live { ShareMomentSheet(manager: manager, spot: s, asVenue: true) } }

            // İstatistikler
            if role.canSeeInsights {
                VStack(alignment: .leading, spacing: 10) {
                    ProfileSectionTitle(text: "INSIGHTS")
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                        miniStat(noctCount(max(statViews ?? 0, live?.viewCount ?? current.viewCount)), "Views", "eye.fill")
                        miniStat("\(live?.checkInTotal ?? current.checkInTotal)", "Check-ins", "mappin.and.ellipse")
                        miniStat("\(manager.insideCount(biz.id))", "Inside now", "person.3.fill")
                        miniStat(noctCount(max(statTickets ?? 0, live?.ticketClicks ?? current.ticketClicks)), "Ticket taps", "ticket.fill")
                        miniStat("\(manager.venueReservations.filter { $0.venueId == biz.id && $0.status == "accepted" }.count)", "Bookings", "fork.knife")
                        miniStat("\(live?.followerCount ?? current.followerCount)", "Followers", "heart.fill")
                    }
                    PeakHoursView(hours: live?.checkInHours ?? current.checkInHours)
                        .padding().background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    Button(action: { showInsights = true }) {
                        Label("See detailed insights", systemImage: "chart.bar.xaxis").font(.subheadline).bold()
                            .frame(maxWidth: .infinity).frame(height: 46)
                            .background(Color.white.opacity(0.06), in: Capsule()).foregroundColor(TonightStyle.lilac)
                    }.buttonStyle(.plain)
                }
                .padding(.horizontal)
                .task(id: biz.id) {
                    let days = await manager.fetchVenueStats(biz.id)
                    statViews = days.reduce(0) { $0 + $1.views }
                    statTickets = days.reduce(0) { $0 + $1.ticketClicks }
                }
            }

            // Mekân fotoğrafları
            if role.canEditProfile {
            VStack(alignment: .leading, spacing: 10) {
                ProfileSectionTitle(text: "VENUE PHOTOS  \(photos.count)/\(noctMaxVenuePhotos)")
                if let e = photoError { Text(e).font(.caption).foregroundColor(.red) }
                ProfilePhotoGrid(photos: photos, pickerItem: $photoItem,
                                 onDelete: { p in Task { await manager.deleteVenuePhoto(bizId: biz.id, photoId: p.id); photos = await manager.fetchVenuePhotos(biz.id) } },
                                 onTap: { viewerItem = ViewerItem(image: $0, seconds: nil) },
                                 maxCount: noctMaxVenuePhotos)
                if !photos.isEmpty { Text("Long-press a photo to delete it.").font(.caption2).foregroundColor(NoctTheme.secondaryText) }
            }.padding(.horizontal)
            }
            
            // Mekânı kapatma / ekipten ayrılma: Ayarlar → (mekânın adı)
            Spacer(minLength: 40)
        }
        .task(id: biz.id) { photos = await manager.fetchVenuePhotos(biz.id) }
        .sheet(isPresented: $showTeam) { NoctSheetWrap { TeamSheet(manager: manager, bizId: biz.id) } }
        .sheet(isPresented: $showEdit) { NoctSheetWrap { VenueEditSheet(manager: manager, biz: current) } }
        .sheet(isPresented: $showReservations) { NoctSheetWrap { VenueReservationsSheet(manager: manager, venueId: biz.id, accepts: current.details.acceptsReservations) } }
        .onAppear { manager.listenToVenueReservations(); manager.fetchInsideUsers(venueId: biz.id) }
        .sheet(isPresented: $showInsights) { NoctSheetWrap { VenueInsightsView(manager: manager, venueId: biz.id, venueName: current.name, hours: live?.checkInHours ?? current.checkInHours) } }
        .sheet(isPresented: $showEventSheet) { NoctSheetWrap { EventManagementSheet(events: $events, venueId: biz.id, manager: manager, onSave: { manager.updateVenueEvents(bizId: biz.id, events: $0) }, onCancelEvent: { ev, reason in
            manager.cancelEventReservations(venueId: biz.id, eventId: ev.id.uuidString, reason: reason)
            manager.notifyEventCancelled(venueId: biz.id, event: ev)
        }) } }
        .fullScreenCover(item: $viewerItem) { PhotoViewer(image: $0.image, seconds: nil) }
        .onChange(of: photoItem) { _, item in
            guard let item = item else { return }
            Task {
                photoError = nil
                if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d),
                   let c = ui.noctJPEG(maxDimension: 1080, maxBytes: 200_000) {
                    photoError = await manager.addVenuePhoto(bizId: biz.id, jpeg: c)
                    photos = await manager.fetchVenuePhotos(biz.id)
                } else {
                    photoError = "Could not prepare this photo."
                }
                photoItem = nil
            }
        }
    }

    private func manageTile(_ icon: String, _ title: LocalizedStringKey, _ sub: String, badge: Int, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                        .frame(width: 34, height: 34).background(TonightStyle.grad, in: Circle())
                    Spacer()
                    if badge > 0 {
                        Text("\(badge)").font(.noct(11, .heavy)).foregroundColor(.white)
                            .padding(.horizontal, 7).frame(minWidth: 22, minHeight: 22).background(Color.red, in: Capsule())
                    }
                }
                Text(title).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                Text(sub).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
            }
            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }.buttonStyle(.plain)
    }

    private func miniStat(_ v: String, _ t: LocalizedStringKey, _ icon: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: icon).font(.system(size: 11, weight: .bold)).foregroundColor(TonightStyle.lilac)
            Text(v).font(.noct(20, .black, design: .rounded)).foregroundColor(NoctTheme.text).lineLimit(1).minimumScaleFactor(0.7)
            Text(t).font(.caption2).bold().foregroundColor(NoctTheme.secondaryText).lineLimit(1)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
// MARK: - PLANA KATILIRKEN ÇAKIŞMA KONTROLÜ
/// Aynı saatlerde başka bir plandaysam "o plandan çıkıp buna geç" diye sorar; yoksa hemen katılır.
struct PlanJoinGuard: ViewModifier {
    @ObservedObject var manager: NoctManager
    @Binding var request: NoctPlan?
    var onJoined: (() -> Void)? = nil
    @State private var conflict: NoctPlan?

    func body(content: Content) -> some View {
        content
            .onChange(of: request?.id) { _, id in
                guard id != nil, let p = request else { return }
                if let c = manager.conflictingPlan(at: p.date, excluding: p.id) {
                    conflict = c
                } else {
                    manager.joinPlan(plan: p); HapticManager.shared.simpleSuccess(); onJoined?(); request = nil
                }
            }
            .confirmationDialog(Text("You already have a plan then"),
                                isPresented: Binding(get: { conflict != nil }, set: { if !$0 { conflict = nil; request = nil } }),
                                titleVisibility: .visible) {
                if let c = conflict, let p = request {
                    Button("Leave \(c.venueName) and join") {
                        manager.leaveOtherPlan(c); manager.joinPlan(plan: p)
                        HapticManager.shared.simpleSuccess(); onJoined?()
                        conflict = nil; request = nil
                    }
                }
                Button("Cancel", role: .cancel) { conflict = nil; request = nil }
            } message: {
                if let c = conflict { Text("You're in \(c.venueName) · \(c.whenText). You can't be in two places at once.") }
            }
    }
}
extension View {
    func planJoinGuard(_ manager: NoctManager, request: Binding<NoctPlan?>, onJoined: (() -> Void)? = nil) -> some View {
        modifier(PlanJoinGuard(manager: manager, request: request, onJoined: onJoined))
    }
}

struct PlanCardView: View {
    @ObservedObject var manager: NoctManager
    let plan: NoctPlan
    
    private var me: String { manager.currentUser?.id ?? "" }
    private var going: Bool { plan.attendees.contains(me) }
    private var invitedMe: Bool { (plan.invited ?? []).contains(me) && !going }
    @State private var joinRequest: NoctPlan?
    private func avatar(for uid: String) -> String {
        // Her zaman güncel fotoğraf: önce ben, sonra arkadaşlar, en son plandaki eski kopya
        if uid == me { return manager.currentUser?.profileImgBase64 ?? "" }
        if let f = manager.friends.first(where: { $0.id == uid }) { return f.profileImgBase64 }
        return uid == plan.userId ? plan.userImg : ""
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                ProfileCircle(imgBase64: avatar(for: plan.userId), size: 36, fallbackIcon: "person.fill")
                VStack(alignment: .leading, spacing: 2) {
                    Text(plan.userId == me ? String(localized: "You") : plan.username).font(.caption).bold().foregroundColor(.white)
                    Text(invitedMe ? "invited you to" : (plan.userId == me ? "are going to" : "is going to")).font(.caption2).foregroundColor(.white.opacity(0.75))
                }
                Spacer()
                Text(plan.whenText).font(.caption2).bold().padding(6).background(.white.opacity(0.2)).cornerRadius(6).foregroundColor(.white)
            }
            if plan.isVoting {
                Label("Voting · \(plan.options?.count ?? 0) options", systemImage: "checklist").font(.title3).fontWeight(.black).foregroundColor(.white).lineLimit(1)
            } else {
                Text(plan.venueName).font(.title3).fontWeight(.black).foregroundColor(.white).lineLimit(1)
            }
            if let eid = plan.eventId,
               let ev = manager.activeHotspots.first(where: { $0.id == plan.venueId })?.events.first(where: { $0.id.uuidString == eid }),
               ev.cancelled {
                Label("Event cancelled", systemImage: "exclamationmark.triangle.fill").font(.caption).bold()
                    .padding(6).background(Color.red).foregroundColor(.white).cornerRadius(6)
            }
            if !plan.isVoting, let et = plan.eventTitle {
                Label(et, systemImage: "star.fill").font(.caption).foregroundColor(.white).lineLimit(1)
            }
            if let n = plan.note, !n.isEmpty {
                Text(n).font(.caption).italic().foregroundColor(.white.opacity(0.85)).lineLimit(2)
            }
            HStack {
                HStack(spacing: -8) {
                    ForEach(Array(plan.attendees.prefix(4)), id: \.self) { uid in
                        ProfileCircle(imgBase64: avatar(for: uid), size: 26, fallbackIcon: "person.fill")
                            .overlay(Circle().stroke(Color.black.opacity(0.6), lineWidth: 1))
                    }
                }
                if plan.attendees.count > 4 { Text("+\(plan.attendees.count - 4)").font(.caption2).foregroundColor(.white) }
                Spacer()
                Button(action: { if !going { joinRequest = plan } }) {
                    Text(going ? "GOING" : (invitedMe ? "I'M IN" : "JOIN")).font(.caption).bold()
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(going ? Color.white.opacity(0.25) : Color.white)
                        .foregroundColor(going ? .white : .black).cornerRadius(20)
                }.buttonStyle(.plain)
            }
        }
        .padding().frame(width: 240)
        .background(LinearGradient(colors: invitedMe ? [Color.orange, NoctTheme.accent] : [NoctTheme.accent, Color.purple],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
        .cornerRadius(20)
        .shadow(color: NoctTheme.accent.opacity(0.4), radius: 10, x: 0, y: 5)
        .planJoinGuard(manager, request: $joinRequest)
    }
}
struct PlanDetailView: View {
    @ObservedObject var manager: NoctManager
    let plan: NoctPlan
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var venueToShow: NoctSpot?
    @State private var showInvite = false
    @State private var confirmCancel = false
    @State private var confirmLeave = false
    @State private var joinRequest: NoctPlan?
    @FocusState private var inputFocused: Bool
    
    static let quickReplies = ["On my way 🚶", "Running late ⏰", "I'm here 📍", "Where are you? 👀", "Let's go! 🔥"]
    
    private var livePlan: NoctPlan { manager.friendPlans.first(where: { $0.id == plan.id }) ?? plan }
    private var me: String { manager.currentUser?.id ?? "" }
    private var isIn: Bool { livePlan.attendees.contains(me) }
    private var isHost: Bool { livePlan.userId == me }
    private var spot: NoctSpot? { manager.activeHotspots.first(where: { $0.id == livePlan.venueId }) }
    private var pendingInvites: [String] { (livePlan.invited ?? []).filter { !livePlan.attendees.contains($0) } }
    private var eventCancelled: Bool {
        guard let eid = livePlan.eventId else { return false }
        return spot?.events.first(where: { $0.id.uuidString == eid })?.cancelled ?? false
    }
    
    private func person(_ uid: String) -> (name: String, img: String) {
        if uid == me { return ("You", manager.currentUser?.profileImgBase64 ?? "") }
        if let f = manager.friends.first(where: { $0.id == uid }) { return (f.username, f.profileImgBase64) }
        if uid == livePlan.userId { return (livePlan.username, livePlan.userImg) }
        return ("Guest", "")
    }
    
    private func send(_ t: String) {
        let clean = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        manager.sendPlanMessage(planId: plan.id, text: clean)
        HapticManager.shared.lightImpact()
    }
    
    private func smallButton(_ title: String, _ icon: String, filled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(noctLoc(title), systemImage: icon).font(.caption).bold()
                .frame(maxWidth: .infinity).padding(.vertical, 10)
                .background(filled ? NoctTheme.accent : NoctTheme.bg.opacity(0.6))
                .foregroundColor(filled ? .white : NoctTheme.text)
                .cornerRadius(12)
        }.buttonStyle(.plain)
    }
    
    // MARK: Üst bilgi kartı
    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                ProfileCircle(imgBase64: spot?.img ?? "", size: 54, fallbackIcon: "building.2.fill")
                VStack(alignment: .leading, spacing: 4) {
                    Text(livePlan.isVoting ? String(localized: "Where are we going?") : livePlan.venueName).font(.title3).fontWeight(.black).foregroundColor(NoctTheme.text).lineLimit(1)
                    Label(livePlan.whenText, systemImage: "clock.fill").font(.caption).bold().foregroundColor(NoctTheme.accent)
                    if !livePlan.isVoting, let et = livePlan.eventTitle {
                        Label(et, systemImage: "star.fill").font(.caption).foregroundColor(NoctTheme.text).lineLimit(1)
                    }
                }
                Spacer()
            }
            if eventCancelled {
                Label("The event for this plan was cancelled", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption).bold().foregroundColor(.red)
            }
            if let n = livePlan.note, !n.isEmpty {
                Text("“\(n)”").font(.caption).italic().foregroundColor(NoctTheme.secondaryText)
            }
            if livePlan.isVoting {
                PlanVoteCard(manager: manager, plan: livePlan, canVote: isIn || (livePlan.invited ?? []).contains(me), isHost: isHost)
            }
            
            // Ekip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(livePlan.attendees, id: \.self) { uid in
                        let p = person(uid)
                        VStack(spacing: 4) {
                            ProfileCircle(imgBase64: p.img, size: 40, fallbackIcon: "person.fill")
                                .overlay(alignment: .bottomTrailing) {
                                    if uid == livePlan.userId {
                                        Image(systemName: "crown.fill").font(.system(size: 10)).foregroundColor(.yellow)
                                            .padding(3).background(Circle().fill(NoctTheme.bg))
                                    }
                                }
                            Text(p.name).font(.caption2).foregroundColor(NoctTheme.text).lineLimit(1).frame(width: 54)
                        }
                    }
                    ForEach(pendingInvites, id: \.self) { uid in
                        let p = person(uid)
                        VStack(spacing: 4) {
                            ProfileCircle(imgBase64: p.img, size: 40, fallbackIcon: "person.fill").opacity(0.45)
                            Text("invited").font(.caption2).foregroundColor(NoctTheme.secondaryText).frame(width: 54)
                        }
                    }
                }
            }
            
            HStack(spacing: 10) {
                if !isIn {
                    smallButton("I'm in", "hand.thumbsup.fill", filled: true) {
                        joinRequest = livePlan
                    }
                }
                if let s = spot {
                    smallButton("Venue", "building.2.fill", filled: false) { venueToShow = s }
                }
                if isIn {
                    smallButton("Invite", "person.badge.plus", filled: false) { showInvite = true }
                }
            }
        }
        .padding()
        .background(LinearGradient(colors: [NoctTheme.accent.opacity(0.25), NoctTheme.surface], startPoint: .topLeading, endPoint: .bottomTrailing))
    }
    
    // MARK: Sohbet
    private var chat: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 4) {
                    if manager.planChatMessages.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "bubble.left.and.bubble.right.fill").font(.largeTitle).foregroundColor(NoctTheme.secondaryText.opacity(0.4))
                            Text("No messages yet").font(.subheadline).bold().foregroundColor(NoctTheme.text)
                            Text("Say hi to the crew and sort out the details.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }.padding(.top, 40)
                    }
                    ForEach(Array(manager.planChatMessages.enumerated()), id: \.element.id) { i, msg in
                        let mine = msg.senderId == me
                        let firstOfGroup = i == 0 || manager.planChatMessages[i - 1].senderId != msg.senderId
                        HStack(alignment: .bottom, spacing: 8) {
                            if mine {
                                Spacer(minLength: 50)
                            } else if firstOfGroup {
                                ProfileCircle(imgBase64: person(msg.senderId).img, size: 28, fallbackIcon: "person.fill")
                            } else {
                                Color.clear.frame(width: 28, height: 28)
                            }
                            VStack(alignment: mine ? .trailing : .leading, spacing: 2) {
                                if !mine && firstOfGroup {
                                    Text(msg.senderName ?? person(msg.senderId).name).font(.caption2).bold().foregroundColor(NoctTheme.secondaryText)
                                }
                                Text(noctLinked(msg.text))
                                    .tint(mine ? .white : TonightStyle.lilac)
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .background(mine ? NoctTheme.accent : NoctTheme.surface)
                                    .foregroundColor(mine ? .white : NoctTheme.text)
                                    .cornerRadius(16)
                                Text(msg.timestamp.formatted(date: .omitted, time: .shortened))
                                    .font(.noct(9, .regular)).foregroundColor(NoctTheme.secondaryText)
                            }
                            .contextMenu {
                                if mine {
                                    Button(role: .destructive) { manager.deletePlanMessage(planId: plan.id, messageId: msg.id) } label: { Label("Delete", systemImage: "trash") }
                                }
                            }
                            if !mine { Spacer(minLength: 50) }
                        }
                        .padding(.top, firstOfGroup ? 8 : 0)
                        .id(msg.id)
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, 8)
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear { if let last = manager.planChatMessages.last { proxy.scrollTo(last.id, anchor: .bottom) } }
            .onChange(of: manager.planChatMessages) { _, msgs in
                if let last = msgs.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
            }
        }
    }
    
    // MARK: Yazma alanı
    private var inputBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Self.quickReplies, id: \.self) { q in
                        Button(action: { send(String(localized: String.LocalizationValue(q))) }) {
                            Text(LocalizedStringKey(q)).font(.caption).padding(.horizontal, 12).padding(.vertical, 7)
                                .background(NoctTheme.surface).foregroundColor(NoctTheme.text).cornerRadius(14)
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
            HStack(spacing: 10) {
                TextField("Message the crew...", text: $text, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($inputFocused)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(NoctTheme.surface).cornerRadius(20)
                    .foregroundColor(NoctTheme.text)
                Button(action: { send(text); text = "" }) {
                    Image(systemName: "arrow.up.circle.fill").font(.system(size: 32))
                        .foregroundColor(text.trimmingCharacters(in: .whitespaces).isEmpty ? NoctTheme.secondaryText : NoctTheme.accent)
                }
                .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
            }.padding(.horizontal)
        }
        .padding(.vertical, 8)
        .background(NoctTheme.bg)
    }
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                header
                if isIn {
                    chat
                    inputBar
                } else {
                    Spacer()
                    VStack(spacing: 8) {
                        Image(systemName: "lock.fill").font(.title).foregroundColor(NoctTheme.secondaryText)
                        Text("Join the plan to chat with the crew").font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                    }
                    Spacer()
                }
            }
            .background(NoctTheme.bg)
            .navigationTitle("Plan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if isHost || isIn {
                    ToolbarItem(placement: .topBarLeading) {
                        Menu {
                            ShareLink(item: NoctLink.plan(livePlan.id).shareURL, message: Text(manager.shareText(plan: livePlan))) {
                                Label("Share invite link", systemImage: "link")
                            }
                            if isHost {
                                Button(role: .destructive) { confirmCancel = true } label: { Label("Cancel plan", systemImage: "xmark.circle") }
                            } else {
                                Button(role: .destructive) { confirmLeave = true } label: { Label("Leave plan", systemImage: "rectangle.portrait.and.arrow.right") }
                            }
                        } label: { Image(systemName: "ellipsis.circle") }
                    }
                }
            }
            .confirmationDialog("Cancel this plan for everyone?", isPresented: $confirmCancel, titleVisibility: .visible) {
                Button("Cancel plan", role: .destructive) { manager.cancelPlan(livePlan); dismiss() }
                Button("Keep plan", role: .cancel) {}
            }
            .confirmationDialog("Leave this plan?", isPresented: $confirmLeave, titleVisibility: .visible) {
                Button("Leave", role: .destructive) { manager.leavePlan(livePlan); dismiss() }
                Button("Stay", role: .cancel) {}
            }
            .sheet(item: $venueToShow) { s in NoctSheetWrap {
                VenueDetailView(manager: manager, spot: s, showAuthFlow: .constant(false))
                    .presentationDetents([.fraction(0.85), .large])
            } }
            .sheet(isPresented: $showInvite) { NoctSheetWrap { InviteFriendsSheet(manager: manager, plan: livePlan) } }
            .onAppear { if isIn { manager.listenToPlanChat(planId: plan.id) } }
            .onChange(of: isIn) { _, joined in if joined { manager.listenToPlanChat(planId: plan.id) } }
            // Sayfa kapanınca sohbeti dinlemeyi bırak (yoksa "okunmamış" hiç görünmez)
            .onDisappear { manager.stopPlanChat(); manager.markPlanSeen(plan.id) }
            .planJoinGuard(manager, request: $joinRequest)
        }
    }
}

// MARK: - PLANA ARKADAŞ DAVET ET
struct InviteFriendsSheet: View {
    @ObservedObject var manager: NoctManager
    let plan: NoctPlan
    @Environment(\.dismiss) private var dismiss
    @State private var selected: [String] = []
    @State private var q = ""
    @State private var showAll = false

    private var candidates: [User] {
        let already = Set(plan.attendees + (plan.invited ?? []))
        let t = q.trimmingCharacters(in: .whitespaces)
        func score(_ u: User) -> Int {
            var s = 0
            if u.activeTonightOption == .plans { s += 50 } else if u.activeTonightOption == .out { s += 35 }
            if manager.tonightPlan(for: u.id) != nil { s -= 20 }
            if u.activeTonightOption == .chill { s -= 30 }
            if u.isOnline { s += 10 }
            return s
        }
        return manager.friends.filter { !already.contains($0.id) && (t.isEmpty || $0.username.localizedCaseInsensitiveContains(t)) }
            .sorted { let a = score($0), b = score($1); return a != b ? a > b : $0.username.lowercased() < $1.username.lowercased() }
    }
    private func toggle(_ id: String) {
        withAnimation(.easeInOut(duration: 0.15)) { if let i = selected.firstIndex(of: id) { selected.remove(at: i) } else { selected.append(id) } }
        HapticManager.shared.lightImpact()
    }

    var body: some View {
        let list = candidates
        let shown = Array(list.prefix(q.isEmpty && !showAll ? 8 : 40))
        NoctPage(title: "Invite friends", subtitle: "\(plan.isVoting ? String(localized: "Voting") : plan.venueName) · \(plan.whenText)", onClose: { dismiss() }) {
            if !selected.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(selected, id: \.self) { uid in
                            if let u = manager.friends.first(where: { $0.id == uid }) {
                                Button(action: { toggle(uid) }) {
                                    VStack(spacing: 4) {
                                        ProfileCircle(imgBase64: u.profileImgBase64, size: 46, fallbackIcon: "person.fill")
                                            .padding(2).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2))
                                            .overlay(alignment: .topTrailing) {
                                                Image(systemName: "xmark").font(.system(size: 8, weight: .heavy)).foregroundColor(.white)
                                                    .frame(width: 18, height: 18).background(Color.black.opacity(0.75), in: Circle())
                                            }
                                        Text(u.username).font(.noct(10, .semibold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                    }.frame(width: 58)
                                }.buttonStyle(.plain)
                            }
                        }
                    }.padding(.vertical, 6).padding(.horizontal, 4)
                }
            }
            NoctSearchField(text: $q, prompt: "Search friends")
            NoctListSection(title: q.isEmpty ? "SUGGESTED" : nil, footer: q.isEmpty ? "Free tonight come first." : nil) {
                if list.isEmpty {
                    NoctEmptyState(icon: "person.2.fill", title: manager.friends.isEmpty ? "No friends yet" : "Everyone's already in or invited")
                }
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, f in
                    if i > 0 { NoctRowDivider() }
                    let on = selected.contains(f.id)
                    NoctPersonRow(user: f, subtitle: manager.tonightPlan(for: f.id).map { String(localized: "Already in a plan · \($0.venueName)") } ?? f.activeTonightOption?.short,
                                  subtitleColor: TonightStyle.lilac, online: f.isOnline, onTap: { toggle(f.id) }) {
                        Button(action: { toggle(f.id) }) {
                            Image(systemName: on ? "checkmark" : "plus").font(.system(size: 13, weight: .heavy)).foregroundColor(.white)
                                .frame(width: 32, height: 32)
                                .background(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Circle())
                        }.buttonStyle(.plain)
                    }
                }
                if q.isEmpty && list.count > shown.count {
                    NoctRowDivider(inset: 0)
                    Button(action: { withAnimation { showAll = true } }) {
                        Text(showAll ? "Search to find more" : "See more friends").font(.noct(14, .bold)).foregroundColor(TonightStyle.lilac)
                            .frame(maxWidth: .infinity).frame(height: 44)
                    }.buttonStyle(.plain).disabled(showAll)
                }
            }
            Color.clear.frame(height: 60)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: { manager.inviteToPlan(plan, ids: selected); HapticManager.shared.simpleSuccess(); dismiss() }) {
                Text(selected.isEmpty ? LocalizedStringKey("Pick friends to invite") : LocalizedStringKey("Invite \(selected.count)"))
                    .font(.noct(16, .heavy)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(selected.isEmpty ? AnyShapeStyle(Color.white.opacity(0.1)) : AnyShapeStyle(TonightStyle.grad), in: Capsule())
            }.buttonStyle(.plain).disabled(selected.isEmpty).padding(.horizontal).padding(.bottom, 6)
        }
        .presentationDragIndicator(.visible)
    }
}

struct PendingPhoto: Identifiable {
    let id = UUID()
    let image: UIImage
}

struct ViewerItem: Identifiable {
    let id = UUID()
    let image: UIImage
    let seconds: Int?   // nil = süresiz, sayı = geri sayım (saniye)
}

// MARK: - PHOTO SEND SHEET (önizleme + açıklama + "kaybolan fotoğraf")
struct PhotoSendSheet: View {
    let photo: PendingPhoto
    let onSend: (String, Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var caption = ""
    @State private var disappearing = true
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(uiImage: photo.image).resizable().scaledToFit().cornerRadius(14).padding(.horizontal)
                TextField("Add a caption...", text: $caption)
                    .padding().background(NoctTheme.surface).cornerRadius(12)
                    .foregroundColor(NoctTheme.text).padding(.horizontal)
                Toggle(isOn: $disappearing) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Disappearing photo").bold().foregroundColor(NoctTheme.text)
                        Text("Can be opened once, for 10 seconds").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                }.tint(NoctTheme.accent).padding(.horizontal)
                Spacer()
            }
            .padding(.top)
            .background(NoctTheme.bg)
            .navigationTitle("Send photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { Button("Send") { onSend(caption, disappearing); dismiss() }.bold() }
            }
        }
    }
}

// MARK: - FULLSCREEN PHOTO VIEWER (isteğe bağlı geri sayım)
struct PhotoViewer: View {
    @Environment(\.noctInSheet) private var noctInSheet
    let image: UIImage
    let seconds: Int?
    var name: String? = nil
    var avatar: String? = nil
    var date: Date? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var progress: CGFloat = 0
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var dragY: CGFloat = 0
    @State private var appeared = false

    init(image: UIImage, seconds: Int?, name: String? = nil, avatar: String? = nil, date: Date? = nil) {
        self.image = image; self.seconds = seconds; self.name = name; self.avatar = avatar; self.date = date
    }

    private var isOnce: Bool { seconds != nil }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            // Fotoğrafın renkleriyle yumuşak arka plan (tek görümlükte ekran görüntüsünde de görünmez)
            NoctScreenshotShield(enabled: isOnce) {
                Image(uiImage: image).resizable().scaledToFill().blur(radius: 70).opacity(0.55)
            }
                .ignoresSafeArea()
                .overlay(Color.black.opacity(0.35).ignoresSafeArea())

            NoctScreenshotShield(enabled: isOnce) {
                Image(uiImage: image).resizable().scaledToFit()
            }
                .aspectRatio(image.size.width / max(image.size.height, 1), contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 1))
                .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
                .padding(.horizontal, 10)
                .scaleEffect(scale * (appeared ? 1 : 0.92))
                .opacity(appeared ? 1 : 0)
                .offset(y: dragY)
                .gesture(isOnce ? nil : MagnificationGesture()
                    .onChanged { v in scale = max(1, min(4, lastScale * v)) }
                    .onEnded { _ in lastScale = scale; if scale < 1.05 { withAnimation(.spring()) { scale = 1; lastScale = 1 } } })
                .onTapGesture(count: 2) { if !isOnce { withAnimation(.spring()) { scale = scale > 1 ? 1 : 2; lastScale = scale } } }

            VStack(spacing: 12) {
                if isOnce {
                    GeometryReader { g in
                        Capsule().fill(Color.white.opacity(0.22))
                            .overlay(alignment: .leading) { Capsule().fill(Color.white).frame(width: g.size.width * (1 - progress)) }
                    }
                    .frame(height: 3)
                }
                HStack(spacing: 10) {
                    if name != nil || avatar != nil {
                        ProfileCircle(imgBase64: avatar ?? "", size: 36, fallbackIcon: "person.fill")
                        VStack(alignment: .leading, spacing: 1) {
                            if let n = name { Text(n).font(.noct(15, .bold)).foregroundColor(.white) }
                            if isOnce {
                                Label("View once", systemImage: "eye.circle.fill").font(.noct(11, .semibold)).foregroundColor(.white.opacity(0.75))
                            } else if let d = date {
                                Text(d.formatted(date: .abbreviated, time: .shortened)).font(.noct(11, .regular)).foregroundColor(.white.opacity(0.7))
                            }
                        }
                    }
                    Spacer()
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            .frame(width: 38, height: 38).background(.ultraThinMaterial, in: Circle())
                    }.buttonStyle(.plain).opacity(noctInSheet ? 0 : 1).disabled(noctInSheet)
                }
                Spacer()
                if isOnce {
                    Label("Once you close it, it's gone", systemImage: "eye.slash.fill")
                        .font(.noct(13, .semibold)).foregroundColor(.white)
                        .padding(.horizontal, 16).frame(height: 38).background(.ultraThinMaterial, in: Capsule())
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 14)
        }
        .statusBarHidden()
        // Aşağı çekince kapanır
        .simultaneousGesture(DragGesture()
            .onChanged { v in if scale <= 1.01 { dragY = max(0, v.translation.height) } }
            .onEnded { v in if v.translation.height > 120 { dismiss() } else { withAnimation(.spring()) { dragY = 0 } } })
        .onAppear {
            withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { appeared = true }
            if let s = seconds {
                withAnimation(.linear(duration: Double(s))) { progress = 1 }
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(s)) { dismiss() }
            }
        }
    }
}

// MARK: - CAMERA
struct CameraPicker: UIViewControllerRepresentable {
    let onImage: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraPicker
        init(_ parent: CameraPicker) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.onImage(img) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
struct FindFriendsView: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) var dismiss
    @State private var query = ""
    @State private var profileUser: User?
    @State private var showContacts = false
    @State private var recent: [User] = []
    @State private var showScan = false

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NoctPage(title: "Find friends", subtitle: String(localized: "Search by name or username, check your contacts or send your link."), onClose: { dismiss() }) {
            NoctSearchField(text: $query, prompt: "Name or username")
                .onSubmit { manager.searchUser(username: query) }
            HStack(spacing: 10) {
                NoctActionTile(title: "From contacts", icon: "person.crop.circle.badge.magnifyingglass", filled: true) { showContacts = true }
                NoctActionTile(title: "Scan pass", icon: "barcode.viewfinder", filled: false) { showScan = true }
                if let me = manager.currentUser {
                    ShareLink(item: NoctLink.user(me.id).shareURL, message: Text(String(localized: "Find me on Noct: @\(me.username)"))) {
                        VStack(alignment: .leading, spacing: 10) {
                            Image(systemName: "square.and.arrow.up").font(.system(size: 17, weight: .semibold)).foregroundColor(.white)
                                .frame(width: 38, height: 38).background(TonightStyle.grad, in: Circle())
                            Text("Share my link").font(.noct(14, .bold)).foregroundColor(.white).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
                        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }
                }
            }
            if let msg = manager.friendMessage {
                Text(msg).font(.caption).foregroundColor(.orange).padding(.horizontal, 4)
            }
            if !trimmed.isEmpty {
                NoctListSection(title: "RESULTS", trailing: manager.hasSearchedUsers ? "\(manager.userSearchResults.count)" : nil) {
                    if !manager.hasSearchedUsers {
                        HStack { Spacer(); ProgressView(); Spacer() }.padding(.vertical, 20)
                    } else if manager.userSearchResults.isEmpty {
                        NoctEmptyState(icon: "magnifyingglass", title: "No one found", text: "Try their name or username, or find them in your contacts.")
                    }
                    ForEach(Array(manager.userSearchResults.enumerated()), id: \.element.id) { i, u in
                        if i > 0 { NoctRowDivider() }
                        NoctPersonRow(user: u, subtitle: manager.mutualCountText(u), onTap: { NoctSearch.remember(u.id); profileUser = u }) { friendButton(u) }
                    }
                }
            } else if !recent.isEmpty && manager.pendingRequests.isEmpty {
                NoctListSection(title: "RECENT SEARCHES") {
                    ForEach(Array(recent.enumerated()), id: \.element.id) { i, u in
                        if i > 0 { NoctRowDivider() }
                        NoctPersonRow(user: u, subtitle: manager.mutualCountText(u), onTap: { NoctSearch.remember(u.id); profileUser = u }) {
                            Button(action: { NoctSearch.forget(u.id); recent.removeAll { $0.id == u.id } }) {
                                Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(NoctTheme.secondaryText)
                                    .frame(width: 32, height: 32)
                            }.buttonStyle(.plain).accessibilityLabel(Text("Remove"))
                        }
                    }
                }
            } else if !manager.pendingRequests.isEmpty {
                NoctListSection(title: "FRIEND REQUESTS", trailing: "\(manager.pendingRequests.count)") {
                    ForEach(Array(manager.pendingRequests.enumerated()), id: \.element.id) { i, u in
                        if i > 0 { NoctRowDivider() }
                        NoctPersonRow(user: u, subtitle: String(localized: "Wants to be friends"), onTap: { profileUser = u }) { friendButton(u) }
                    }
                }
            } else {
                NoctListSection {
                    NoctEmptyState(icon: "person.2.fill", title: "Search by name or username",
                                   text: "Type a name or username, or find people in your contacts.")
                }
            }
        }
        .task(id: trimmed) {
            // Yazmayı bırakınca ara (her harfte değil; okuma kotası için)
            guard trimmed.count >= 1 else { if trimmed.isEmpty { manager.clearUserSearch() }; return }
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled else { return }
            manager.searchUser(username: trimmed)
        }
        .onDisappear { manager.clearUserSearch() }
        .task {
            let ids = NoctSearch.recent()
            guard !ids.isEmpty else { return }
            let m = await manager.publicUsers(ids)
            recent = ids.compactMap { m[$0] }.filter { !manager.isBlockedEitherWay($0) }
        }
        .presentationDragIndicator(.visible)
        .sheet(item: $profileUser) { u in NoctSheetWrap { UserProfileView(manager: manager, user: u) } }
        .sheet(isPresented: $showContacts) { NoctSheetWrap { ContactFriendsView(manager: manager) } }
        .fullScreenCover(isPresented: $showScan) { PassScannerSheet(manager: manager) }
    }

    @ViewBuilder private func friendButton(_ user: User) -> some View {
        let me = manager.currentUser
        if me?.friends.contains(user.id) == true {
            pill("Friends", icon: "checkmark", filled: false) {}
        } else if me?.outgoingRequests.contains(user.id) == true {
            pill("Requested", icon: "clock", filled: false) {}
        } else if me?.incomingRequests.contains(user.id) == true {
            HStack(spacing: 6) {
                Button(action: { manager.rejectFriendRequest(userId: user.id) }) {
                    Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).foregroundColor(.white)
                        .frame(width: 32, height: 32).background(Color.white.opacity(0.1), in: Circle())
                }.buttonStyle(.plain)
                pill("Accept", icon: "checkmark", filled: true) { manager.acceptFriendRequest(userId: user.id); HapticManager.shared.simpleSuccess() }
            }
        } else {
            pill("Add", icon: "person.badge.plus", filled: true) { manager.sendFriendRequest(to: user.id); HapticManager.shared.lightImpact() }
        }
    }
    private func pill(_ t: LocalizedStringKey, icon: String, filled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(t, systemImage: icon).font(.caption).bold().foregroundColor(filled ? .white : NoctTheme.secondaryText)
                .padding(.horizontal, 12).frame(height: 32)
                .background(filled ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
        }.buttonStyle(.plain).disabled(!filled)
    }
}

extension NoctManager {
    /// "3 ortak arkadaş" (yoksa nil)
    func mutualCountText(_ u: User) -> String? {
        let mine = Set(currentUser?.friends ?? [])
        let n = u.friends.filter { mine.contains($0) }.count
        return n == 0 ? nil : (n == 1 ? String(localized: "1 mutual friend") : String(localized: "\(n) mutual friends"))
    }
}
struct CreatePlanView: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) var dismiss
    var preselected: NoctSpot? = nil
    var preInvited: [String] = []
    var preselectedEvent: NoctEvent? = nil

    @State private var whatTab = 0               // 0 = etkinlik, 1 = mekân
    @State private var venue: NoctSpot?
    @State private var eventId = ""
    @State private var planDate: Date = CreatePlanView.defaultPlanDate()
    @State private var customTime = false
    @State private var note = ""
    @State private var invited: [String] = []    // seçim sırası korunur
    @State private var onlyInvited = false
    @State private var joinHours: Double = 3      // 0 = plan saatine kadar
    @State private var placeQuery = ""
    @State private var friendQuery = ""
    @State private var showAllPlaces = false
    @State private var showAllFriends = false
    @State private var extraOptions: [String] = []
    @State private var showAddOption = false
    @State private var started = false

    static func defaultPlanDate() -> Date {
        let tonight = Calendar.current.date(bySettingHour: 22, minute: 0, second: 0, of: Date()) ?? Date()
        return tonight > Date() ? tonight : Date().addingTimeInterval(3600)
    }

    private var me: User? { manager.currentUser }
    private var event: NoctEvent? { venue?.events.first { $0.id.uuidString == eventId } }
    private var mainOption: String? {
        guard let v = venue else { return nil }
        return eventId.isEmpty ? v.id : "\(v.id)#\(eventId)"
    }
    private var conflict: NoctPlan? { manager.conflictingPlan(at: planDate) }
    private var canCreate: Bool { venue != nil && conflict == nil && planDate > Date().addingTimeInterval(-1800) }

    // MARK: Öneriler
    /// Etkinlikler (önümüzdeki 7 gün): arkadaşı gidenler > benim ilgilendiklerim > takip ettiğim mekânlar > bu gece > yakın
    private struct EventPick: Identifiable { let spot: NoctSpot; let event: NoctEvent; let reason: String?; let score: Double; var id: String { spot.id + "#" + event.id.uuidString } }
    private var eventPicks: [EventPick] {
        let followed = Set(me?.followedVenues ?? [])
        return manager.upcomingEventOptions(query: placeQuery).map { it in
            let fg = manager.friendsGoing(it.spot, it.event).count
            let fi = manager.friendsInterested(it.spot, it.event).count
            let mine = manager.rsvp(it.spot, it.event)
            var sc = Double(fg) * 30 + Double(fi) * 12
            var reason: String? = nil
            if fg > 0 { reason = fg == 1 ? String(localized: "1 friend going") : String(localized: "\(fg) friends going") }
            else if fi > 0 { reason = String(localized: "\(fi) friends interested") }
            if mine == .going { sc += 25; reason = reason ?? String(localized: "You're going") }
            else if mine == .interested { sc += 15; reason = reason ?? String(localized: "You're interested") }
            if followed.contains(it.spot.id) { sc += 15; reason = reason ?? String(localized: "You follow \(it.spot.name)") }
            if it.event.startTime < manager.endOfTonight { sc += 10 }
            if let d = km(it.spot) { sc += max(0, 8 - d); if reason == nil && d < 3 { reason = String(format: "%.1f km", d) } }
            sc -= it.event.startTime.timeIntervalSinceNow / 86400 * 4      // yakın tarih önce
            return EventPick(spot: it.spot, event: it.event, reason: reason, score: sc)
        }.sorted { $0.score > $1.score }
    }
    /// Mekânlar: arkadaşların şu an orada > takip ettiğim > daha önce gittiğim > bu gece etkinliği var > yakın
    private struct VenuePick: Identifiable { let spot: NoctSpot; let reason: String?; let score: Double; var id: String { spot.id } }
    private var venuePicks: [VenuePick] {
        let q = placeQuery.trimmingCharacters(in: .whitespaces)
        let followed = Set(me?.followedVenues ?? [])
        let visits = me?.venueVisits ?? [:]
        var here: [String: Int] = [:]
        for f in manager.friends where f.showOnline != false { if let v = f.activeVenueId { here[v, default: 0] += 1 } }
        return manager.activeHotspots
            .filter { q.isEmpty || $0.name.localizedCaseInsensitiveContains(q) || $0.displayType.localizedCaseInsensitiveContains(q) }
            .map { s in
                var sc = 0.0; var reason: String? = nil
                if let n = here[s.id] { sc += Double(n) * 25; reason = n == 1 ? String(localized: "1 friend there now") : String(localized: "\(n) friends there now") }
                if followed.contains(s.id) { sc += 20; reason = reason ?? String(localized: "You follow it") }
                if let v = visits[s.id], v > 0 { sc += Double(min(v, 3)) * 8; reason = reason ?? String(localized: "You've been \(v)×") }
                if let e = s.events.activeEvents.first(where: { !$0.cancelled && $0.startTime < manager.endOfTonight && $0.endTime > Date() }) {
                    sc += 8; reason = reason ?? String(localized: "Tonight: \(e.title)")
                }
                if let d = km(s) { sc += max(0, 10 - d * 2); if reason == nil && d < 5 { reason = String(format: "%.1f km", d) } }
                return VenuePick(spot: s, reason: reason, score: sc)
            }
            .sorted { $0.score != $1.score ? $0.score > $1.score : $0.spot.name < $1.spot.name }
    }
    private func km(_ s: NoctSpot) -> Double? {
        guard let l = manager.userLocation else { return nil }
        return CLLocation(latitude: s.lat, longitude: s.lon).distance(from: l) / 1000
    }

    /// Davet önerileri: müsait olanlar > bu etkinliğe gidenler > en çok birlikte çıktıklarım > çevrimiçi > diğerleri
    private var friendList: [User] {
        let q = friendQuery.trimmingCharacters(in: .whitespaces)
        let crew = Dictionary(manager.nightCrew.map { ($0.user.id, $0.nights) }, uniquingKeysWith: { a, _ in a })
        let goingIds: Set<String> = {
            guard let v = venue, let e = event else { return [] }
            return Set((manager.friendsGoing(v, e) + manager.friendsInterested(v, e)).map(\.id))
        }()
        func score(_ u: User) -> Int {
            var sc = 0
            if u.activeTonightOption == .plans { sc += 50 } else if u.activeTonightOption == .out { sc += 35 }
            if goingIds.contains(u.id) { sc += 40 }
            sc += min(crew[u.id] ?? 0, 5) * 6
            if u.showOnline != false && u.isOnline { sc += 10 }
            if u.activeTonightOption == .chill { sc -= 30 }
            if manager.tonightPlan(for: u.id) != nil { sc -= 20 }
            return sc
        }
        return manager.friends
            .filter { q.isEmpty || $0.username.localizedCaseInsensitiveContains(q) }
            .sorted { let a = score($0), b = score($1); return a != b ? a > b : $0.username.lowercased() < $1.username.lowercased() }
    }
    private func friendNote(_ u: User) -> (String, Color)? {
        if let v = venue, let e = event {
            if manager.friendsGoing(v, e).contains(where: { $0.id == u.id }) { return (String(localized: "Going to this 🔥"), TonightStyle.lilac) }
            if manager.friendsInterested(v, e).contains(where: { $0.id == u.id }) { return (String(localized: "Interested in this"), TonightStyle.lilac) }
        }
        if let p = manager.tonightPlan(for: u.id) { return (String(localized: "Already in a plan · \(p.venueName)"), NoctTheme.secondaryText) }
        if let o = u.activeTonightOption { return (o.short, o == .chill ? NoctTheme.secondaryText : TonightStyle.lilac) }
        if let c = manager.nightCrew.first(where: { $0.user.id == u.id }) { return (String(localized: "\(c.nights) nights together"), NoctTheme.secondaryText) }
        if u.showOnline != false && u.isOnline { return (String(localized: "Online"), .green) }
        return nil
    }

    // MARK: Zaman seçenekleri
    private var quickTimes: [(String, Date)] {
        let cal = Calendar.current
        let now = Date()
        let night = cal.component(.hour, from: now) < 6 ? (cal.date(byAdding: .day, value: -1, to: now) ?? now) : now
        func at(_ h: Int, _ add: Int) -> Date {
            let base = cal.date(byAdding: .day, value: add, to: night) ?? night
            return cal.date(bySettingHour: h, minute: 0, second: 0, of: base) ?? base
        }
        func t(_ d: Date) -> String { d.formatted(date: .omitted, time: .shortened) }
        var list: [(String, Date)] = []
        for (h, add) in [(21, 0), (22, 0), (23, 0), (0, 1)] {
            let d = at(h, add); list.append((String(localized: "Tonight \(t(d))"), d))
        }
        let tm = at(22, 1); list.append((String(localized: "Tomorrow \(t(tm))"), tm))
        if let sat = cal.nextDate(after: at(12, 1), matching: DateComponents(hour: 23, minute: 0, weekday: 7), matchingPolicy: .nextTime) {
            list.append((sat.formatted(.dateTime.weekday(.wide)) + " " + t(sat), sat))
        }
        return list.filter { $0.1 > now.addingTimeInterval(-600) }
    }

    // MARK: Gövde
    var body: some View {
        NoctPage(title: "Make a plan", subtitle: String(localized: "Where, when, who. Your friends see it in NoctNoct."), onClose: { dismiss() }) {
            whereStep
            if venue != nil { voteStep }
            whenStep
            whoStep
            noteStep
            Color.clear.frame(height: 70)
        }
        .safeAreaInset(edge: .bottom) { createBar }
        .presentationDragIndicator(.visible)
        .onAppear(perform: setup)
        .sheet(isPresented: $showAddOption) { NoctSheetWrap {
            PlanOptionPickerSheet(manager: manager, exclude: Set(extraOptions + [mainOption ?? ""])) { o in extraOptions.append(o) }
        } }
    }

    private func setup() {
        guard !started else { return }
        started = true
        if let p = preselected {
            venue = p
            if let e = preselectedEvent { eventId = e.id.uuidString; if e.startTime > Date() { planDate = e.startTime } }
        }
        if invited.isEmpty { invited = preInvited }
        // Önümüzde etkinlik yoksa mekân sekmesiyle başla
        if manager.upcomingEventOptions().isEmpty { whatTab = 1 }
    }

    private func step(_ n: Int, _ title: LocalizedStringKey, done: Bool, trailing: String? = nil) -> some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().fill(done ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface)).frame(width: 22, height: 22)
                if done { Image(systemName: "checkmark").font(.system(size: 10, weight: .heavy)).foregroundColor(.white) }
                else { Text("\(n)").font(.noct(11, .heavy)).foregroundColor(NoctTheme.secondaryText) }
            }
            Text(title).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
            if let t = trailing { Text(t).font(.noct(12, .bold)).foregroundColor(TonightStyle.lilac) }
            Spacer()
        }.padding(.horizontal, 4)
    }

    // MARK: 1 · NEREYE
    @ViewBuilder private var whereStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            step(1, "WHERE", done: venue != nil)
            if let v = venue {
                selectedPlaceCard(v)
            } else {
                NoctPillPicker(options: ["Events", "Venues"], selection: $whatTab)
                NoctSearchField(text: $placeQuery, prompt: whatTab == 0 ? "Search events, artists, venues" : "Search venues")
                if whatTab == 0 { eventList } else { venueList }
            }
        }
        .onChange(of: whatTab) { _, _ in showAllPlaces = false }
    }

    private var eventList: some View {
        let all = eventPicks
        let shown = Array(all.prefix(showAllPlaces ? 30 : 6))
        return VStack(spacing: 10) {
            if all.isEmpty {
                NoctListSection {
                    NoctEmptyState(icon: "calendar", title: "No events in the next 7 days",
                                   text: "Pick a venue instead. You can still make the plan.")
                }
            }
            ForEach(shown) { p in
                Button(action: { pickEvent(p.spot, p.event) }) { eventRow(p) }.buttonStyle(.plain)
            }
            if all.count > shown.count { moreButton(all.count - shown.count) { showAllPlaces = true } }
        }
    }

    private func eventRow(_ p: EventPick) -> some View {
        let fg = manager.friendsGoing(p.spot, p.event)
        return HStack(spacing: 12) {
            EventPosterFill(venueId: p.spot.id, event: p.event, fallbackLogo: p.spot.img)
                .frame(width: 54, height: 68).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(p.event.title).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                Text("\(p.spot.name) · \(p.event.startTime.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                if let r = p.reason {
                    HStack(spacing: 6) {
                        if !fg.isEmpty {
                            HStack(spacing: -6) {
                                ForEach(fg.prefix(3)) { u in
                                    ProfileCircle(imgBase64: u.profileImgBase64, size: 18, fallbackIcon: "person.fill")
                                        .overlay(Circle().stroke(NoctTheme.surface, lineWidth: 1.5))
                                }
                            }
                        }
                        Text(r).font(.noct(11, .bold)).foregroundColor(TonightStyle.lilac).lineLimit(1)
                    }
                }
            }
            Spacer(minLength: 4)
            Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(TonightStyle.grad)
        }
        .padding(10)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var venueList: some View {
        let all = venuePicks
        let shown = Array(all.prefix(showAllPlaces ? 30 : 6))
        return VStack(spacing: 10) {
            NoctListSection {
                if all.isEmpty { NoctEmptyState(icon: "magnifyingglass", title: "No venue found") }
                ForEach(Array(shown.enumerated()), id: \.element.id) { i, p in
                    if i > 0 { NoctRowDivider(inset: 68) }
                    Button(action: { pickVenue(p.spot) }) {
                        HStack(spacing: 12) {
                            ProfileCircle(imgBase64: p.spot.img, size: 44, fallbackIcon: "building.2.fill")
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.spot.name).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                Text(p.reason ?? p.spot.displayType).font(.caption)
                                    .foregroundColor(p.reason == nil ? NoctTheme.secondaryText : TonightStyle.lilac).lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "plus.circle.fill").font(.title3).foregroundStyle(TonightStyle.grad)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            if all.count > shown.count { moreButton(all.count - shown.count) { showAllPlaces = true } }
        }
    }

    private func moreButton(_ n: Int, _ action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation { action() } }) {
            Text("Show \(min(n, 24)) more").font(.noct(13, .bold)).foregroundColor(TonightStyle.lilac)
                .frame(maxWidth: .infinity).frame(height: 40)
                .background(NoctTheme.surface.opacity(0.6), in: Capsule())
        }.buttonStyle(.plain)
    }

    private func selectedPlaceCard(_ v: NoctSpot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                if let e = event {
                    EventPosterFill(venueId: v.id, event: e, fallbackLogo: v.img)
                        .frame(width: 58, height: 74).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else {
                    ProfileCircle(imgBase64: v.img, size: 54, fallbackIcon: "building.2.fill")
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(event?.title ?? v.name).font(.noct(17, .heavy)).foregroundColor(NoctTheme.text).lineLimit(2)
                    if let e = event {
                        Text("\(v.name) · \(e.startTime.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                            .font(.caption).foregroundColor(TonightStyle.lilac).lineLimit(1)
                    } else if let st = v.details.openStatus() {
                        Text(st.text).font(.caption).foregroundColor(st.isOpen ? .green : NoctTheme.secondaryText)
                    } else {
                        Text(v.displayType).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if preselected == nil {
                    Button(action: { withAnimation { venue = nil; eventId = ""; extraOptions = [] } }) {
                        Text("Change").font(.caption).bold().foregroundColor(.white)
                            .padding(.horizontal, 12).frame(height: 30).background(Color.white.opacity(0.12), in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            // Mekân seçildiyse ve o mekânda etkinlik varsa: "bir etkinliğe mi gidiyorsunuz?"
            let evs = v.events.activeEvents.filter { !$0.cancelled && $0.endTime > Date() && $0.startTime < Date().addingTimeInterval(7 * 86400) }
            if !evs.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip(String(localized: "Just going"), on: eventId.isEmpty) { eventId = "" }
                        ForEach(evs.prefix(6)) { e in
                            chip("\(e.title) · \(e.startTime.formatted(.dateTime.weekday(.abbreviated).hour()))", on: eventId == e.id.uuidString) {
                                eventId = e.id.uuidString; if e.startTime > Date() { planDate = e.startTime; customTime = false }
                            }
                        }
                    }.padding(.vertical, 2)
                }
            }
        }
        .padding(12)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(TonightStyle.lilac.opacity(0.4), lineWidth: 1))
    }

    private func chip(_ text: String, on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.easeInOut(duration: 0.15)) { action() }; HapticManager.shared.lightImpact() }) {
            Text(text).font(.noct(13, .semibold)).lineLimit(1)
                .padding(.horizontal, 14).frame(height: 34)
                .background(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.08)), in: Capsule())
                .foregroundColor(.white)
        }.buttonStyle(.plain)
    }

    private func pickEvent(_ s: NoctSpot, _ e: NoctEvent) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
            venue = s; eventId = e.id.uuidString
            if e.startTime > Date() { planDate = e.startTime; customTime = false }
            placeQuery = ""
        }
        HapticManager.shared.lightImpact()
    }
    private func pickVenue(_ s: NoctSpot) {
        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { venue = s; eventId = ""; placeQuery = "" }
        HapticManager.shared.lightImpact()
    }

    // MARK: Oylama
    private var voteStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checklist").font(.system(size: 12, weight: .bold)).foregroundColor(TonightStyle.lilac)
                Text("CAN'T DECIDE? LET THEM VOTE").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                Spacer()
            }.padding(.horizontal, 4)
            NoctListSection(footer: extraOptions.isEmpty ? "Add up to 4 more events or venues. Everyone votes, you lock in the winner."
                                                         : "Your crew votes in the plan. You lock in the winner.") {
                if !extraOptions.isEmpty, let m = mainOption {
                    HStack { PlanOptionLabel(manager: manager, option: m, size: 34); Spacer()
                        Text("1").font(.caption2).bold().foregroundColor(NoctTheme.secondaryText) }
                        .padding(.horizontal, 12).padding(.vertical, 8)
                    ForEach(extraOptions, id: \.self) { o in
                        NoctRowDivider(inset: 56)
                        HStack {
                            PlanOptionLabel(manager: manager, option: o, size: 34)
                            Spacer()
                            Button(action: { withAnimation { extraOptions.removeAll { $0 == o } } }) {
                                Image(systemName: "xmark.circle.fill").foregroundColor(NoctTheme.secondaryText)
                            }.buttonStyle(.plain)
                        }.padding(.horizontal, 12).padding(.vertical, 8)
                    }
                    NoctRowDivider(inset: 0)
                }
                if extraOptions.count < 4 {
                    Button(action: { showAddOption = true }) {
                        HStack(spacing: 10) {
                            Image(systemName: "plus").font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                                .frame(width: 30, height: 30).background(TonightStyle.grad, in: Circle())
                            Text(extraOptions.isEmpty ? "Add an option to vote on" : "Add another option")
                                .font(.noct(14, .bold)).foregroundColor(NoctTheme.text)
                            Spacer()
                        }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
        }
    }

    // MARK: 2 · NE ZAMAN
    private var whenStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            step(2, "WHEN", done: venue != nil, trailing: planDate.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let e = event, e.startTime > Date() {
                        chip(String(localized: "Event starts \(e.startTime.formatted(date: .omitted, time: .shortened))"),
                             on: !customTime && abs(planDate.timeIntervalSince(e.startTime)) < 60) { planDate = e.startTime; customTime = false }
                    }
                    ForEach(Array(quickTimes.enumerated()), id: \.offset) { _, q in
                        chip(q.0, on: !customTime && abs(planDate.timeIntervalSince(q.1)) < 60) { planDate = q.1; customTime = false }
                    }
                    chip(String(localized: "Other…"), on: customTime) { customTime = true }
                }.padding(.horizontal, 2).padding(.vertical, 2)
            }
            if customTime {
                DatePicker("Time", selection: $planDate, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    .tint(TonightStyle.lilac).foregroundColor(NoctTheme.text)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            if let c = conflict {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundColor(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("You already have a plan then").font(.noct(14, .bold)).foregroundColor(NoctTheme.text)
                        Text("\(c.venueName) · \(c.whenText). You can't be in two places at once. Pick a time at least 2.5 hours apart, or invite friends to that plan.")
                            .font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                }
                .padding(12)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    // MARK: 3 · KİMLERLE
    private var whoStep: some View {
        let all = friendList
        let limit = friendQuery.isEmpty ? (showAllFriends ? 40 : 6) : 30
        let shown = Array(all.prefix(limit))
        return VStack(alignment: .leading, spacing: 10) {
            step(3, "WHO", done: !invited.isEmpty, trailing: invited.isEmpty ? nil : "\(invited.count)")
            if manager.friends.isEmpty {
                NoctListSection { NoctEmptyState(icon: "person.2.fill", title: "No friends yet", text: "You can still make the plan and share the link.") }
            } else {
                if !invited.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(invited, id: \.self) { uid in
                                if let u = manager.friends.first(where: { $0.id == uid }) {
                                    Button(action: { toggle(uid) }) {
                                        VStack(spacing: 4) {
                                            ProfileCircle(imgBase64: u.profileImgBase64, size: 46, fallbackIcon: "person.fill")
                                                .padding(2).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2))
                                                .overlay(alignment: .topTrailing) {
                                                    Image(systemName: "xmark").font(.system(size: 8, weight: .heavy)).foregroundColor(.white)
                                                        .frame(width: 18, height: 18).background(Color.black.opacity(0.75), in: Circle())
                                                        .overlay(Circle().stroke(NoctTheme.bg, lineWidth: 1.5))
                                                }
                                            Text(u.username).font(.noct(10, .semibold)).foregroundColor(NoctTheme.text).lineLimit(1)
                                        }.frame(width: 58)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }.padding(.horizontal, 4).padding(.vertical, 6)
                    }
                }
                NoctSearchField(text: $friendQuery, prompt: "Search friends")
                NoctListSection(title: friendQuery.isEmpty ? "SUGGESTED" : nil,
                                footer: friendQuery.isEmpty && !showAllFriends && all.count > 6 ? "Free tonight and your usual crew come first." : nil) {
                    if shown.isEmpty { NoctEmptyState(icon: "magnifyingglass", title: "No one found") }
                    ForEach(Array(shown.enumerated()), id: \.element.id) { i, u in
                        if i > 0 { NoctRowDivider() }
                        let on = invited.contains(u.id)
                        let n = friendNote(u)
                        NoctPersonRow(user: u, subtitle: n?.0, subtitleColor: n?.1 ?? NoctTheme.secondaryText,
                                      online: u.showOnline != false && u.isOnline, onTap: { toggle(u.id) }) {
                            Button(action: { toggle(u.id) }) {
                                Image(systemName: on ? "checkmark" : "plus").font(.system(size: 13, weight: .heavy)).foregroundColor(.white)
                                    .frame(width: 32, height: 32)
                                    .background(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Circle())
                            }.buttonStyle(.plain)
                        }
                    }
                    if friendQuery.isEmpty && all.count > shown.count {
                        NoctRowDivider(inset: 0)
                        Button(action: { withAnimation { showAllFriends = true } }) {
                            Text(showAllFriends ? "Search to find more" : "See more friends")
                                .font(.noct(14, .bold)).foregroundColor(TonightStyle.lilac)
                                .frame(maxWidth: .infinity).frame(height: 44)
                        }.buttonStyle(.plain).disabled(showAllFriends)
                    }
                }
                if !invited.isEmpty {
                    Toggle(isOn: $onlyInvited) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Only invited friends").font(.noct(14, .bold)).foregroundColor(NoctTheme.text)
                            Text(onlyInvited ? "Others won't see this plan." : "All your friends can see and join.")
                                .font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                    }
                    .tint(TonightStyle.lilac)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                // Katılım süresi (herkese açık planlarda)
                if !(onlyInvited && !invited.isEmpty) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("OPEN TO JOIN FOR").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                        HStack(spacing: 8) {
                            ForEach([1.0, 3.0, 6.0, 0.0], id: \.self) { h in
                                NoctChip(text: h == 0 ? String(localized: "Until it starts") : String(localized: "\(Int(h)) h"), on: joinHours == h) { joinHours = h }
                            }
                        }
                        Text("If nobody joins in this time, the plan stays just yours and stops showing up for your friends.")
                            .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                    }.padding(.top, 4)
                }
            }
        }
    }
    private func toggle(_ uid: String) {
        withAnimation(.easeInOut(duration: 0.15)) {
            if let i = invited.firstIndex(of: uid) { invited.remove(at: i) } else { invited.append(uid) }
        }
        HapticManager.shared.lightImpact()
    }

    // MARK: Not
    private var noteStep: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("NOTE (OPTIONAL)").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            TextField("e.g. Pre-drinks at mine at 21:00", text: $note, axis: .vertical).lineLimit(1...3)
                .foregroundColor(NoctTheme.text)
                .padding(14)
                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    // MARK: Oluştur
    private var createBar: some View {
        Button(action: create) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                Text(venue == nil ? LocalizedStringKey("Pick a place first")
                     : (invited.isEmpty ? LocalizedStringKey("Create plan") : LocalizedStringKey("Create & invite \(invited.count)")))
            }
            .font(.noct(16, .heavy)).foregroundColor(.white)
            .frame(maxWidth: .infinity).frame(height: 54)
            .background(canCreate ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
        }
        .buttonStyle(.plain).disabled(!canCreate)
        .padding(.horizontal).padding(.top, 8).padding(.bottom, 6)
        .background(LinearGradient(colors: [NoctTheme.bg.opacity(0), NoctTheme.bg], startPoint: .top, endPoint: .center).ignoresSafeArea())
    }

    private func create() {
        guard let v = venue, canCreate else { return }
        let ev = event
        manager.createPlan(venueId: v.id, venueName: v.name, date: planDate, eventId: ev?.id.uuidString, eventTitle: ev?.title,
                           note: note, invited: invited, onlyInvited: onlyInvited && !invited.isEmpty,
                           options: extraOptions.isEmpty ? [] : [mainOption ?? v.id] + extraOptions,
                           joinWindow: (onlyInvited && !invited.isEmpty) || joinHours == 0 ? nil : joinHours * 3600)
        if manager.currentUser?.activeTonightOption == .chill { manager.setTonightStatus(nil) }
        HapticManager.shared.simpleSuccess()
        dismiss()
    }
}


// MARK: - IMAGE HELPERS
extension UIImage {
    /// En uzun kenarı maxDimension PİKSELE küçültür (ekran ölçeğinden bağımsız)
    func noctResized(maxDimension: CGFloat) -> UIImage {
        let longest = max(size.width, size.height)
        let factor = longest > maxDimension ? maxDimension / longest : 1
        let newSize = CGSize(width: max(1, (size.width * factor).rounded()), height: max(1, (size.height * factor).rounded()))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1      // 1 nokta = 1 piksel (aksi halde telefonda 3 kat büyük çıkar)
        format.opaque = true
        return UIGraphicsImageRenderer(size: newSize, format: format).image { _ in
            self.draw(in: CGRect(origin: .zero, size: newSize))
        }
    }
    
    /// Verilen bayt sınırına sığan bir JPEG üretir: önce kaliteyi, gerekirse boyutu düşürür.
    /// Her fotoğraf, ne kadar büyük olursa olsun, sınırın altına indirilir.
    func noctJPEG(maxDimension: CGFloat, maxBytes: Int) -> Data? {
        var dimension = maxDimension
        while dimension >= 240 {
            let resized = noctResized(maxDimension: dimension)
            var quality: CGFloat = 0.7
            while quality >= 0.25 {
                if let data = resized.jpegData(compressionQuality: quality), data.count <= maxBytes { return data }
                quality -= 0.15
            }
            dimension *= 0.8
        }
        return nil
    }
}


// MARK: - PROFİL BİLEŞENLERİ
struct ProfileSectionTitle: View {
    let text: String
    var body: some View {
        Text(noctLoc(text)).font(.caption).bold().kerning(2).foregroundColor(NoctTheme.secondaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct InterestChip: View {
    let text: String
    let selected: Bool
    var body: some View {
        Text(noctLoc(text)).font(.caption).bold()
            .padding(.horizontal, 12).padding(.vertical, 8)
            .background(selected ? NoctTheme.accent : NoctTheme.surface)
            .foregroundColor(selected ? .white : NoctTheme.text)
            .clipShape(Capsule())
    }
}

/// Etiketleri satır satır dizen basit yerleşim
struct NoctFlowLayout: Layout {
    var spacing: CGFloat = 8
    
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > maxWidth { x = 0; y += rowHeight + spacing; rowHeight = 0 }
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }
    
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > bounds.minX && x + s.width > bounds.maxX { x = bounds.minX; y += rowHeight + spacing; rowHeight = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(s))
            x += s.width + spacing
            rowHeight = max(rowHeight, s.height)
        }
    }
}

struct ProfilePhotoGrid: View {
    let photos: [NoctPhoto]
    var pickerItem: Binding<PhotosPickerItem?>? = nil
    var onDelete: ((NoctPhoto) -> Void)? = nil
    let onTap: (UIImage) -> Void
    var maxCount: Int = noctMaxProfilePhotos
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 3)
    
    var body: some View {
        if photos.isEmpty && pickerItem == nil {
            Text("No photos yet.").font(.caption).foregroundColor(NoctTheme.secondaryText)
        } else {
            LazyVGrid(columns: columns, spacing: 6) {
                ForEach(photos) { p in
                    if let ui = NoctImageCache.shared.image(for: p.imageBase64) {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay(Image(uiImage: ui).resizable().scaledToFill())
                            .clipped().cornerRadius(10)
                            .contentShape(Rectangle())
                            .onTapGesture { onTap(ui) }
                            .contextMenu {
                                if let onDelete = onDelete {
                                    Button(role: .destructive) { onDelete(p) } label: { Label("Delete photo", systemImage: "trash") }
                                }
                            }
                    }
                }
                if let pickerItem = pickerItem, photos.count < maxCount {
                    PhotosPicker(selection: pickerItem, matching: .images) {
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay(VStack(spacing: 4) { Image(systemName: "plus").font(.title2); Text("Add").font(.caption) }.foregroundColor(NoctTheme.secondaryText))
                            .background(NoctTheme.surface).cornerRadius(10)
                    }
                }
            }
        }
    }
}

struct BadgesView: View {
    let items: [BadgeStatus]
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 3)
    var body: some View {
        if items.isEmpty {
            Text("No badges yet.").font(.caption).foregroundColor(NoctTheme.secondaryText)
        } else {
            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(items) { item in
                    VStack(spacing: 6) {
                        Image(systemName: item.badge.icon).font(.title2)
                            .foregroundColor(item.earned ? NoctTheme.accent : NoctTheme.secondaryText.opacity(0.4))
                        Text(noctLoc(item.badge.title)).font(.caption).bold()
                            .foregroundColor(item.earned ? NoctTheme.text : NoctTheme.secondaryText)
                        Text(noctLoc(item.badge.detail)).font(.caption2).foregroundColor(NoctTheme.secondaryText)
                            .multilineTextAlignment(.center).lineLimit(2)
                    }
                    .frame(maxWidth: .infinity).padding(10)
                    .background(NoctTheme.surface).cornerRadius(12)
                    .opacity(item.earned ? 1 : 0.55)
                }
            }
        }
    }
}

struct VisitedVenuesView: View {
    let venueIds: [String]
    let spots: [NoctSpot]
    var body: some View {
        let known = venueIds.reversed().compactMap { id in spots.first(where: { $0.id == id }) }
        if known.isEmpty {
            Text("No venues yet. Check in somewhere tonight!").font(.caption).foregroundColor(NoctTheme.secondaryText)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 14) {
                    ForEach(Array(known.prefix(15))) { spot in
                        VStack(spacing: 6) {
                            ProfileCircle(imgBase64: spot.img, size: 56, fallbackIcon: "building.2.fill")
                            Text(spot.name).font(.caption2).foregroundColor(NoctTheme.text).lineLimit(1).frame(width: 72)
                        }
                    }
                }
            }
        }
    }
}

struct FriendActionButton: View {
    @ObservedObject var manager: NoctManager
    let userId: String
    @State private var confirmUnfriend = false
    
    private func pill(_ text: String, icon: String, filled: Bool) -> some View {
        Label(text, systemImage: icon).font(.subheadline).bold()
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(filled ? NoctTheme.accent : NoctTheme.surface)
            .foregroundColor(filled ? .white : NoctTheme.text)
            .cornerRadius(20)
    }
    
    var body: some View {
        let me = manager.currentUser
        if me == nil || me?.id == userId {
            EmptyView()
        } else if manager.iBlocked(userId) {
            Button(action: { manager.unblockUser(userId) }) { pill("Unblock", icon: "hand.raised.slash", filled: false) }
        } else if me?.friends.contains(userId) == true {
            Menu {
                Button(role: .destructive) { confirmUnfriend = true } label: { Label("Remove friend", systemImage: "person.badge.minus") }
            } label: { pill("Friends", icon: "checkmark", filled: false) }
            .confirmationDialog("Remove this friend?", isPresented: $confirmUnfriend, titleVisibility: .visible) {
                Button("Remove friend", role: .destructive) { manager.removeFriend(userId) }
                Button("Cancel", role: .cancel) {}
            }
        } else if me?.outgoingRequests.contains(userId) == true {
            Menu {
                Button(role: .destructive) { manager.cancelFriendRequest(userId) } label: { Label("Cancel request", systemImage: "xmark") }
            } label: { pill("Requested", icon: "clock", filled: false) }
        } else if me?.incomingRequests.contains(userId) == true {
            Button(action: { manager.acceptFriendRequest(userId: userId) }) { pill("Accept request", icon: "person.crop.circle.badge.checkmark", filled: true) }
        } else {
            Button(action: { manager.sendFriendRequest(to: userId) }) { pill("Add friend", icon: "person.badge.plus", filled: true) }
        }
    }
}

/// Profil/sohbet "…" menüsü: şikâyet et, engelle / engeli kaldır
struct SafetyMenu: View {
    @ObservedObject var manager: NoctManager
    let user: User
    @Binding var showReport: Bool
    @Binding var confirmBlock: Bool
    
    var body: some View {
        Menu {
            Button { showReport = true } label: { Label("Report", systemImage: "exclamationmark.bubble") }
            if manager.iBlocked(user.id) {
                Button { manager.unblockUser(user.id) } label: { Label("Unblock", systemImage: "hand.raised.slash") }
            } else {
                Button(role: .destructive) { confirmBlock = true } label: { Label("Block", systemImage: "hand.raised.fill") }
            }
        } label: {
            Image(systemName: "ellipsis.circle").font(.title3).foregroundColor(NoctTheme.text)
        }
    }
}

// MARK: - BAŞKASININ PROFİLİ
// MARK: - ŞİKÂYET
struct ReportSheet: View {
    @ObservedObject var manager: NoctManager
    let target: User
    var message: NoctMessage? = nil
    var chatId: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var reason = ""
    @State private var details = ""
    @State private var alsoBlock = true
    @State private var sent = false
    
    static let reasons = ["Spam or scam", "Inappropriate photos", "Harassment or bullying", "Hate speech", "Fake profile", "May be under 18", "Something else"]
    
    var body: some View {
        NavigationStack {
            Form {
                if sent {
                    Section {
                        VStack(spacing: 12) {
                            Image(systemName: "checkmark.shield.fill").font(.system(size: 44)).foregroundColor(.green)
                            Text("Thanks, your report was sent.").font(.headline)
                            Text("We'll review it. The person won't know who reported them.")
                                .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
                        }.frame(maxWidth: .infinity).padding(.vertical, 20)
                    }
.listRowBackground(NoctRowBG())
                } else {
                    Section(header: NoctSectionHeader("WHY ARE YOU REPORTING?")) {
                        ForEach(Self.reasons, id: \.self) { r in
                            Button(action: { reason = r }) {
                                HStack {
                                    Text(LocalizedStringKey(r)).foregroundColor(NoctTheme.text)
                                    Spacer()
                                    if reason == r { Image(systemName: "checkmark").foregroundColor(NoctTheme.accent) }
                                }
                            }
                        }
                    }
.listRowBackground(NoctRowBG())
                    if let m = message {
                        Section(header: NoctSectionHeader("REPORTED MESSAGE")) {
                            Text(m.text.isEmpty ? String(localized: "[Photo]") : m.text).font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
.listRowBackground(NoctRowBG())
                    }
                    Section(header: NoctSectionHeader("DETAILS (OPTIONAL)")) {
                        TextField("Tell us more...", text: $details, axis: .vertical).lineLimit(2...5)
                    }
.listRowBackground(NoctRowBG())
                    if !manager.iBlocked(target.id) {
                        Section {
                            Toggle("Also block \(target.username)", isOn: $alsoBlock).tint(NoctTheme.accent)
                        }
.listRowBackground(NoctRowBG())
                    }
                }
            }
.noctFormStyle()
            .noctKeyboardDone()
            .navigationTitle("Report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !sent {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Send") {
                            var text: String? = nil
                            if let m = message { text = m.text.isEmpty ? "[Photo]" : m.text }
                            manager.reportUser(targetId: target.id, reason: reason, details: details,
                                               messageText: text, messageId: message?.id, chatId: chatId)
                            if alsoBlock && !manager.iBlocked(target.id) { manager.blockUser(target.id) }
                            sent = true
                        }.bold().disabled(reason.isEmpty)
                    }
                }
            }
        }
    }
}

// MARK: - ENGELLENENLER
struct BlockedUsersView: View {
    @ObservedObject var manager: NoctManager

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Blocked users").font(.noct(28, .black)).foregroundColor(NoctTheme.text).padding(.top, 8)
                Text("Blocked people can't see you on the radar, message you, add you or see your plans.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText)
                NoctListSection {
                    if (manager.currentUser?.blocked ?? []).isEmpty {
                        NoctEmptyState(icon: "hand.raised", title: "You haven't blocked anyone")
                    } else {
                        ForEach(Array(manager.blockedUsers.enumerated()), id: \.element.id) { i, u in
                            if i > 0 { NoctRowDivider() }
                            NoctPersonRow(user: u, onTap: {}) {
                                Button(action: { manager.unblockUser(u.id) }) {
                                    Text("Unblock").font(.caption).bold().foregroundColor(.white)
                                        .padding(.horizontal, 14).frame(height: 30).background(Color.white.opacity(0.12), in: Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
            }.padding(.horizontal).padding(.bottom, 40)
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .onAppear { manager.loadBlockedUsers() }
    }
}

// MARK: - PROFİL DÜZENLE
struct EditProfileSheet: View {
    @ObservedObject var manager: NoctManager
    @Environment(\.dismiss) private var dismiss
    @State private var username = ""
    @State private var nameStatus: UsernameStatus = .current
    @State private var displayName = ""
    @State private var bio = ""
    @State private var selected: [String] = []
    @State private var saving = false
    @State private var errorText: String?
    @State private var showAreas = false
    @State private var avatarItem: PhotosPickerItem?
    @State private var loaded = false

    /// İlgi alanları: müzik + dışarı çıkma tarzı + kültür ve gündüz
    static let interestGroups: [(String, [String])] = [
        ("Music", ["Techno", "House", "Deep House", "Afro House", "Hip-Hop", "Turkish Rap", "R&B", "Pop", "Turkish Pop", "Rock", "Indie", "Jazz", "Latin", "Electronic", "Live Music"]),
        ("Going out", ["Clubbing", "Dancing", "Rooftops", "Chill Bars", "Cocktails", "Wine", "Craft Beer", "Karaoke", "Concerts", "Festivals"]),
        ("Day & culture", ["Beach Clubs", "Day Parties", "Brunch", "Coffee", "Markets", "Picnics", "Theatre", "Stand-up", "Art & Exhibitions", "Cinema", "Workshops"]),
        ("Wellness", ["Yoga", "Pilates", "Meditation", "Breathwork", "Sound Bath", "Sauna & Spa", "Dance Classes"]),
        ("Sport & outdoor", ["Running", "Run Clubs", "Beach Runs", "Cycling", "Hiking", "Surfing", "Kitesurfing", "Climbing", "Padel", "Tennis", "Football", "Basketball", "Swimming", "Skating"])
    ]
    static let allInterests: [String] = interestGroups.flatMap { $0.1 }
    static let maxInterests = 10

    private var canSave: Bool { !saving && (nameStatus == .current || nameStatus == .available) }
    private var nameColor: Color { nameStatus == .available ? .green : (nameStatus == .taken || nameStatus == .invalid ? .red : NoctTheme.secondaryText) }

    var body: some View {
        NoctPage(title: "Edit profile", subtitle: String(localized: "This is what people see on your profile."), onClose: { dismiss() }) {
            if let err = errorText {
                Text(err).font(.caption).foregroundColor(.red).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
            // Fotoğraf
            PhotosPicker(selection: $avatarItem, matching: .images) {
                HStack(spacing: 14) {
                    ProfileCircle(imgBase64: manager.currentUser?.profileImgBase64 ?? "", size: 76, fallbackIcon: "person.fill")
                        .padding(3).overlay(Circle().stroke(TonightStyle.grad, lineWidth: 2.5))
                        .overlay(alignment: .bottomTrailing) {
                            Image(systemName: "camera.fill").font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                                .frame(width: 26, height: 26).background(TonightStyle.grad, in: Circle()).overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Change profile photo").font(.noct(16, .heavy)).foregroundColor(NoctTheme.text)
                        Text("A clear photo of you gets more friend requests accepted.").font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }.buttonStyle(.plain)

            // Görünen ad (herkese açık, isteğe bağlı)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("NAME").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    Spacer()
                    Text("\(displayName.count)/30").font(.caption2).monospacedDigit().foregroundColor(displayName.count > 30 ? .red : NoctTheme.secondaryText)
                }.padding(.horizontal, 4)
                NoctField(prompt: "Your name", text: $displayName)
                    .onChange(of: displayName) { _, v in if v.count > 30 { displayName = String(v.prefix(30)) } }
                Text("Shown big on your Noct Pass, with your @username under it. Friends can find you by this name. It doesn't have to be your real name, and your name for reservations stays private.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
            }

            // Kullanıcı adı
            VStack(alignment: .leading, spacing: 8) {
                Text("USERNAME").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                HStack(spacing: 6) {
                    Text("@").font(.noct(18, .heavy)).foregroundColor(TonightStyle.lilac)
                    TextField("username", text: $username).font(.noct(18, .heavy))
                        .textInputAutocapitalization(.never).autocorrectionDisabled().foregroundColor(NoctTheme.text)
                    if nameStatus == .checking { ProgressView() }
                    else if nameStatus == .available { Image(systemName: "checkmark.circle.fill").foregroundColor(.green) }
                    else if nameStatus == .taken || nameStatus == .invalid { Image(systemName: "xmark.circle.fill").foregroundColor(.red) }
                }
                .padding(14).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .task(id: username) {
                    guard loaded else { return }
                    let candidate = username
                    nameStatus = .checking
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    if Task.isCancelled { return }
                    let status = await manager.checkUsername(candidate)
                    if !Task.isCancelled && candidate == username { nameStatus = status }
                }
                Text(nameStatus.message ?? String(localized: "Your friends find you by this name.")).font(.caption).foregroundColor(nameColor).padding(.horizontal, 4)
            }

            // Bio
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("BIO").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    Spacer()
                    Text("\(bio.count)/300").font(.caption2).monospacedDigit().foregroundColor(bio.count > 270 ? .orange : NoctTheme.secondaryText)
                }.padding(.horizontal, 4)
                NoctField(prompt: "What are you into? Where do people find you on a Saturday?", text: $bio, multiline: true)
                    .onChange(of: bio) { _, v in if v.count > 300 { bio = String(v.prefix(300)) } }
            }

            // Semtler
            VStack(alignment: .leading, spacing: 8) {
                Text("YOUR AREAS").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                Button(action: { showAreas = true }) {
                    HStack(spacing: 12) {
                        Image(systemName: "mappin.and.ellipse").font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                            .frame(width: 34, height: 34).background(TonightStyle.grad, in: Circle())
                        Text((manager.currentUser?.areas ?? []).isEmpty ? String(localized: "Pick the areas you go to")
                             : (manager.currentUser?.areas ?? []).map(NoctAreas.label).joined(separator: ", "))
                            .font(.noct(15, .semibold)).foregroundColor(NoctTheme.text).lineLimit(2).multilineTextAlignment(.leading)
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                    }
                    .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                }.buttonStyle(.plain)
                Text("We show events and venues from these areas first.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            }

            // İlgi alanları
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("WHAT YOU'RE INTO").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    Spacer()
                    Text("\(selected.count)/\(Self.maxInterests)").font(.noct(12, .bold)).foregroundColor(TonightStyle.lilac)
                }.padding(.horizontal, 4)
                Text("Shapes “For you” and artist suggestions.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                NoctTagPicker(category: "interest", groups: Self.interestGroups, selected: $selected, max: Self.maxInterests)
            }
            Color.clear.frame(height: 70)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                HStack(spacing: 8) {
                    if saving { ProgressView().tint(.white) }
                    Text("Save").font(.noct(16, .heavy))
                }
                .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 54)
                .background(canSave ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
            }
            .buttonStyle(.plain).disabled(!canSave)
            .padding(.horizontal).padding(.top, 8).padding(.bottom, 6)
            .background(LinearGradient(colors: [NoctTheme.bg.opacity(0), NoctTheme.bg], startPoint: .top, endPoint: .center).ignoresSafeArea())
        }
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $showAreas) { NoctSheetWrap { NavigationStack { AreaSettingsView(manager: manager) } } }
        .onAppear {
            guard !loaded else { return }
            username = manager.currentUser?.username ?? ""
            displayName = manager.currentUser?.displayName ?? ""
            bio = manager.currentUser?.bio ?? ""
            selected = manager.currentUser?.interests ?? []
            DispatchQueue.main.async { loaded = true }
        }
        .onChange(of: avatarItem) { _, item in
            guard let item = item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d),
                   let c = ui.noctJPEG(maxDimension: 400, maxBytes: 80_000) {
                    manager.updateProfileImage(base64: c.base64EncodedString())
                }
                avatarItem = nil
            }
        }
    }

    private func save() {
        saving = true
        errorText = nil
        Task {
            if nameStatus == .available, let err = await manager.changeUsername(to: username) {
                errorText = err
                saving = false
                return
            }
            if let err = await manager.updateDisplayName(displayName) {
                errorText = err
                saving = false
                return
            }
            manager.updateProfileDetails(bio: bio, interests: selected)
            saving = false
            HapticManager.shared.simpleSuccess()
            dismiss()
        }
    }
}


// MARK: - E-POSTA DOĞRULAMA BANDI
struct EmailVerifyBanner: View {
    @ObservedObject var manager: NoctManager
    @State private var note: String?
    @State private var busy = false
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "envelope.badge.fill").foregroundColor(.orange)
                Text("Verify your email").font(.subheadline).bold().foregroundColor(NoctTheme.text)
            }
            Text("We sent a link to \(manager.accountEmail). Tap it to verify your account, then come back here.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText)
            if let n = note { Text(n).font(.caption2).foregroundColor(NoctTheme.accent) }
            HStack(spacing: 12) {
                Button("I've verified") {
                    busy = true
                    Task {
                        await manager.refreshEmailVerification()
                        if !manager.emailVerified { note = "Not verified yet. Check your inbox and spam folder." }
                        busy = false
                    }
                }
                .font(.caption).bold().padding(.horizontal, 12).padding(.vertical, 8)
                .background(NoctTheme.accent).foregroundColor(.white).cornerRadius(10)
                Button("Resend email") {
                    busy = true
                    Task {
                        note = await manager.resendVerificationEmail() ?? "Sent to \(manager.accountEmail). It can take a few minutes. Check your spam folder too."
                        busy = false
                    }
                }
                .font(.caption).bold().foregroundColor(NoctTheme.accent)
            }.disabled(busy)
        }
        .padding().frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.orange.opacity(0.4), lineWidth: 1))
        .cornerRadius(14)
        .task { await manager.refreshEmailVerification() }
    }
}

// MARK: - KONUM İZNİ KARTI
struct LocationPromptCard: View {
    @ObservedObject var manager: NoctManager
    
    var body: some View {
        let denied = manager.locationStatus == .denied || manager.locationStatus == .restricted
        HStack(spacing: 12) {
            Image(systemName: denied ? "location.slash.fill" : "location.fill").foregroundColor(NoctTheme.accent)
            VStack(alignment: .leading, spacing: 2) {
                Text(denied ? "Location is off" : "See what's around you").font(.subheadline).bold().foregroundColor(NoctTheme.text)
                Text(denied ? "Turn it on in Settings to see nearby venues and use the radar." : "Allow location to find venues near you and check in.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
            Spacer()
            Button(denied ? "Settings" : "Allow") {
                if denied {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                } else {
                    manager.requestLocationPermission()
                }
            }
            .font(.caption).bold().padding(.horizontal, 12).padding(.vertical, 8)
            .background(NoctTheme.accent).foregroundColor(.white).cornerRadius(12)
        }
        .padding(12).background(NoctTheme.surface).cornerRadius(16).shadow(color: NoctTheme.shadow, radius: 8)
    }
}

// MARK: - KAYIT SONRASI TANITIM
/// Kayıt sonrası: 3 kısa adım, her biri birkaç dokunuş (toplam ~20 saniye). Her adım geçilebilir.
/// 1) Neleri seversin (büyük kutular)  2) Nerede çıkıyorsun (konumdan otomatik)  3) Fotoğraf + arkadaşlar
struct OnboardingView: View {
    @ObservedObject var manager: NoctManager
    @State private var step = 0
    @State private var avatarItem: PhotosPickerItem?
    @State private var selected: [String] = []
    @State private var areas: Set<String> = []
    @State private var detected: String?          // "İstanbul · Kadıköy"
    @State private var detecting = false
    @State private var pickManually = false
    @State private var obName = ""
    @State private var obPhone = ""

    /// Hızlı seçim kutuları (anahtar = ilgi alanı adı, profildekiyle aynı)
    private static let tiles: [(String, String)] = [
        ("Techno", "🎛️"), ("House", "🪩"), ("Hip-Hop", "🎤"), ("Pop", "🎶"), ("Turkish Pop", "🎙️"), ("Rock", "🎸"),
        ("Jazz", "🎷"), ("Live Music", "🎵"), ("Concerts", "🎫"), ("Festivals", "🎪"), ("Clubbing", "🌃"), ("Cocktails", "🍸"),
        ("Rooftops", "🌇"), ("Beach Clubs", "🏖️"), ("Day Parties", "☀️"), ("Theatre", "🎭"), ("Stand-up", "😂"), ("Art & Exhibitions", "🖼️")
    ]
    private var locationOn: Bool { manager.locationStatus == .authorizedWhenInUse || manager.locationStatus == .authorizedAlways }

    // MARK: 1 · Zevk
    private var tasteStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                title("What are you into?", "Tap a few. Your home page fills with events that fit.")
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                    ForEach(Self.tiles, id: \.0) { t in
                        let on = selected.contains(t.0)
                        Button(action: {
                            HapticManager.shared.lightImpact()
                            withAnimation(.spring(response: 0.25, dampingFraction: 0.7)) {
                                if let i = selected.firstIndex(of: t.0) { selected.remove(at: i) } else if selected.count < 10 { selected.append(t.0) }
                            }
                        }) {
                            VStack(spacing: 6) {
                                Text(t.1).font(.noct(28, .regular))
                                Text(noctLoc(t.0)).font(.noct(12, .bold)).foregroundColor(.white)
                                    .lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center)
                            }
                            .frame(maxWidth: .infinity).frame(height: 88)
                            .background(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(on ? 0.35 : 0.06), lineWidth: 1))
                            .scaleEffect(on ? 1.03 : 1)
                        }.buttonStyle(.plain)
                    }
                }
                Color.clear.frame(height: 10)
            }
        }
    }

    // MARK: 2 · Nerede
    private var placeStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                title("Where do you usually go?", "We show what's close to you first. One tap is enough.")
                if let d = detected {
                    HStack(spacing: 12) {
                        Image(systemName: "checkmark.circle.fill").font(.title2).foregroundColor(.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d).font(.noct(18, .heavy)).foregroundColor(NoctTheme.text)
                            Text("We'll show you what's on around here first.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                        Spacer()
                    }
                    .padding(16).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                } else {
                    Button(action: useMyLocation) {
                        HStack(spacing: 12) {
                            if detecting { ProgressView().tint(.white) } else { Image(systemName: "location.fill").font(.title3) }
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Use my location").font(.noct(17, .heavy))
                                Text("Only to find what's near you").font(.caption).opacity(0.85)
                            }
                            Spacer()
                        }
                        .foregroundColor(.white).padding(16)
                        .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    }.buttonStyle(.plain).disabled(detecting)
                }
                VStack(alignment: .leading, spacing: 10) {
                    Label("Check in at a venue with one tap", systemImage: "mappin.and.ellipse")
                    Label("Radar shares only an approximate location, and only while it's open", systemImage: "dot.radiowaves.left.and.right")
                }.font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                Button(action: { withAnimation { pickManually.toggle() } }) {
                    Label(pickManually ? "Hide" : "Pick my city and areas myself", systemImage: pickManually ? "chevron.up" : "list.bullet")
                        .font(.noct(14, .bold)).foregroundColor(TonightStyle.lilac)
                }.buttonStyle(.plain)
                if pickManually { AreaPicker(manager: manager, selected: $areas) }
            }
        }
        .onChange(of: manager.userLocation?.coordinate.latitude) { _, _ in if detecting { detectArea() } }
        .onChange(of: manager.locationStatus) { _, st in
            if detecting && st != .authorizedWhenInUse && st != .authorizedAlways && st != .notDetermined { detecting = false; withAnimation { pickManually = true } }
        }
    }

    // MARK: 3 · Son dokunuş
    private var finishStep: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                title("Last touch", "A photo and your friends. Both optional.")
                PhotosPicker(selection: $avatarItem, matching: .images) {
                    HStack(spacing: 14) {
                        ProfileCircle(imgBase64: manager.currentUser?.profileImgBase64 ?? "", size: 64, fallbackIcon: "person.fill")
                            .overlay(alignment: .bottomTrailing) {
                                Image(systemName: "camera.fill").font(.system(size: 10, weight: .bold)).foregroundColor(.white)
                                    .frame(width: 24, height: 24).background(TonightStyle.grad, in: Circle()).overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                            }
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Add a profile photo").font(.noct(16, .heavy)).foregroundColor(NoctTheme.text)
                            Text("Friends recognize you on the radar by your photo. Your name stays hidden there.")
                                .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.leading)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                }.buttonStyle(.plain)
                // Arkadaşların seni bulsun: görünen ad + telefon (ikisi de isteğe bağlı)
                VStack(alignment: .leading, spacing: 10) {
                    Text("LET FRIENDS FIND YOU").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                    NoctField(prompt: "Your name", text: $obName, icon: "person.fill")
                        .onChange(of: obName) { _, v in if v.count > 30 { obName = String(v.prefix(30)) } }
                    NoctPhoneField(phone: $obPhone)
                    Text("Friends find you by your name, and from their contacts by your number. Your number is never shown.")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                }
                .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                ContactFriendsPanel(manager: manager, compact: true)
            }
        }
    }

    private func title(_ t: LocalizedStringKey, _ sub: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(t).font(.noct(30, .black)).foregroundColor(NoctTheme.text)
            Text(sub).font(.subheadline).foregroundColor(NoctTheme.secondaryText)
        }
    }

    private func useMyLocation() {
        detecting = true
        if locationOn { if manager.userLocation != nil { detectArea() } }
        else { manager.requestLocationPermission() }
        // Konum gelmezse 8 sn sonra elle seçime geç
        DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
            if detecting && detected == nil { detecting = false; withAnimation { pickManually = true } }
        }
    }
    private func detectArea() {
        guard let loc = manager.userLocation else { return }
        Task {
            if let a = await VenueAreaStore.lookup(lat: loc.coordinate.latitude, lon: loc.coordinate.longitude), !a.province.isEmpty {
                var set: Set<String> = ["\(a.province)|*"]
                if !a.district.isEmpty { set.insert("\(a.province)|\(a.district)") }
                areas.formUnion(set)
                withAnimation { detected = [a.province, a.district].filter { !$0.isEmpty }.joined(separator: " · ") }
            }
            detecting = false
        }
    }

    private var canContinue: Bool { step != 0 || !selected.isEmpty }
    private func next() {
        HapticManager.shared.lightImpact()
        if step == 0 && !selected.isEmpty {
            manager.updateProfileDetails(bio: manager.currentUser?.bio ?? "", interests: selected)
            UserDefaults.standard.set(true, forKey: "noct.tasteDone")
        }
        if step == 1 && !areas.isEmpty {
            manager.updateAreas(areas.sorted())
            UserDefaults.standard.set(true, forKey: "noct.areaDone")
        }
        if step == 2 {
            let n = obName.trimmingCharacters(in: .whitespaces), p = obPhone.trimmingCharacters(in: .whitespaces)
            Task {
                if !n.isEmpty { _ = await manager.updateDisplayName(n) }
                if !p.isEmpty && noctPhoneLooksValid(p) { _ = await manager.savePersonal(name: "", phone: p) }
            }
        }
        if step < 2 { withAnimation(.easeInOut(duration: 0.25)) { step += 1 } } else { manager.showOnboarding = false }
    }

    var body: some View {
        ZStack {
            NoctTheme.bg.ignoresSafeArea()
            VStack(spacing: 18) {
                HStack {
                    HStack(spacing: 6) {
                        ForEach(0..<3, id: \.self) { i in
                            Capsule().fill(i <= step ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface))
                                .frame(width: i == step ? 28 : 10, height: 6)
                        }
                    }
                    Spacer()
                    Button(step < 2 ? LocalizedStringKey("Skip") : LocalizedStringKey("Later")) {
                        if step < 2 { withAnimation { step += 1 } } else { manager.showOnboarding = false }
                    }.font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                }
                Group {
                    switch step {
                    case 0: tasteStep
                    case 1: placeStep
                    default: finishStep
                    }
                }
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
                Button(action: next) {
                    Text(step == 0 ? (selected.isEmpty ? String(localized: "Pick at least one") : String(localized: "Continue · \(selected.count) picked"))
                         : (step == 1 ? String(localized: "Continue") : String(localized: "Let's go")))
                        .font(.noct(17, .heavy)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).frame(height: 56)
                        .background(canContinue ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
                }.buttonStyle(.plain).disabled(!canContinue)
            }
            .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 10)
        }
        .onChange(of: avatarItem) { _, item in
            guard let item = item else { return }
            Task {
                if let d = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: d),
                   let c = ui.noctJPEG(maxDimension: 400, maxBytes: 80_000) {
                    manager.updateProfileImage(base64: c.base64EncodedString())
                }
                avatarItem = nil
            }
        }
    }
}

// MARK: - KULLANIM KOŞULLARI / GİZLİLİK
/// İletişim adresi: değişirse sadece burayı değiştir
let noctContactEmail = "tunahanerd7@gmail.com"

enum LegalKind: String, Identifiable {
    case terms, privacy
    var id: String { rawValue }
    var title: String { self == .terms ? String(localized: "Terms of Use") : String(localized: "Privacy Policy") }
    
    /// Telefon dili Türkçeyse Türkçe metin, değilse İngilizce
    private var isTR: Bool { Locale.current.language.languageCode?.identifier == "tr" }

    var body: String {
        switch self {
        case .terms: return isTR ? termsTR : termsEN
        case .privacy: return isTR ? privacyTR : privacyEN
        }
    }

    private var termsEN: String {
        """
        Last updated: November 2026

        1. Who can use Noct
        You must be at least 17 years old to use Noct. Laws about alcohol and venue entry still apply to you; Noct does not change them.

        2. Your account
        You are responsible for your account and for keeping your password safe. Give accurate information, including your birth date. One person, one account.

        3. Zero tolerance for objectionable content and abusive users
        You may not post or send content that is sexual, violent, hateful, harassing, threatening, illegal, spam or that impersonates someone. You may not bully, stalk or abuse other users. Users can report and block anyone. We review reports and may remove content and suspend or delete accounts that break these rules, without notice.

        4. Your content
        You keep ownership of the photos and text you post. You give Noct permission to store and show them inside the app as needed to run the service. Moments you share at a venue are visible to everyone for 24 hours. Don't post content you don't have the right to share, and don't post photos of people who don't want to be shown.

        5. Location features
        Check-in only happens when you confirm it, and only near the venue. Your friends can see the venue you're checked in at unless you hide it in Privacy settings. The radar is for meeting new people. While Noct is open on your screen, people checked in at the same venue as you see your photo on their radar; if you turn on "Show me on the radar", Nocters within about 3 km who also turned it on see you too. They see only your photo and an approximate distance (about 500 meters), never your name or exact location, until you become friends. Turn off "Show my online status" in Privacy to stay hidden. Strangers elsewhere never see you on it. "Safe night" shares your location only with the friends you pick, also while Noct is in the background, until you end it.

        6. Meeting people
        Noct helps you find venues and people nearby. Use good judgment, meet in public places and look out for each other. In an emergency, call 112. Noct is not an emergency service and is not responsible for the conduct of users or venues.

        7. Venues and artists
        Venue information, events, perks and announcements are provided by the people who manage each venue and may change. Check with the venue directly. To manage a venue you must actually work there; to have an artist profile you must be that artist or creator. We review every request and may ask you to verify. Venue teams may only use guests' reservation details to handle that reservation.

        8. Managers, organizers and teams
        An artist can let a manager act for them on Noct. The artist chooses exactly what the manager can do (for example edit the profile and photos, send events, run series, handle brand partnerships or see statistics) and can change or end this at any time. Venue and organizer teams work the same way with roles. You are responsible for what people you give access to do on your behalf.

        9. Brand partnerships and promotion
        Verified brands can show that they sponsor or support a venue, artist, event or series. A brand seal only appears after both sides approve, only for the agreed dates, and either side can end it at any time. Seals and paid placements are commercial communication and are labelled as such ("Promoted"). Brands, venues and artists are responsible for following advertising rules. In Türkiye, alcohol, tobacco and betting brands can't show sponsorships, and venues can't offer free or discounted alcohol as perks.

        10. Ending your account
        You can delete your account at any time in Settings. We may suspend accounts that break these terms.

        11. Changes
        We may update these terms. If changes are important, we'll let you know in the app.

        12. Contact
        Questions or reports: \(noctContactEmail)
        """
    }

    private var termsTR: String {
        """
        Son güncelleme: Kasım 2026

        1. Noct'u kimler kullanabilir
        Noct'u kullanmak için en az 17 yaşında olmalısın. Alkol ve mekâna giriş ile ilgili yasalar senin için geçerliliğini korur; Noct bunları değiştirmez.

        2. Hesabın
        Hesabından ve şifreni güvende tutmaktan sen sorumlusun. Doğum tarihin dahil doğru bilgi ver. Bir kişi, bir hesap.

        3. Uygunsuz içerik ve taciz eden kullanıcılara sıfır tolerans
        Cinsel, şiddet içeren, nefret söylemi, taciz, tehdit, yasa dışı, spam ya da başkasını taklit eden içerik paylaşamaz veya gönderemezsin. Diğer kullanıcılara zorbalık yapamaz, onları takip edemez veya rahatsız edemezsin. Kullanıcılar herkesi bildirebilir ve engelleyebilir. Bildirimleri inceleriz; kurallara uymayan içerikleri kaldırabilir, hesapları haber vermeden askıya alabilir veya silebiliriz.

        4. İçeriğin
        Paylaştığın fotoğraf ve yazılar sana aittir. Hizmetin çalışması için bunları uygulama içinde saklamamıza ve göstermemize izin verirsin. Bir mekânda paylaştığın anlıklar 24 saat boyunca herkese görünür. Paylaşma hakkın olmayan içerikleri ve görünmek istemeyen kişilerin fotoğraflarını paylaşma.

        5. Konum özellikleri
        Check-in sadece sen onaylarsan ve sadece mekânın yakınındayken yapılır. Gizlilik ayarlarından gizlemediğin sürece arkadaşların check-in yaptığın mekânı görebilir. Radar yeni insanlarla tanışmak içindir. Noct ekranında açıkken seninle aynı mekânda check-in yapmış kişiler seni radarlarında fotoğrafınla görür; "Radarda görün"ü açarsan, onu açmış yaklaşık 3 km içindeki Nocter'lar da seni görür. Arkadaş olana kadar sadece fotoğrafını ve yaklaşık mesafeyi (yaklaşık 500 metre) görürler; adını ve tam konumunu asla görmezler. Gizli kalmak için Gizlilik'ten "Çevrimiçi durumumu göster"i kapat. Başka yerlerdeki yabancılar seni radarda asla görmez. "Güvenli gece" konumunu sadece seçtiğin arkadaşlarla, Noct arka plandayken de, sen bitirene kadar paylaşır.

        6. İnsanlarla tanışmak
        Noct yakındaki mekânları ve insanları bulmana yardım eder. Sağduyulu ol, kalabalık yerlerde buluş ve birbirinize göz kulak olun. Acil durumda 112'yi ara. Noct bir acil durum hizmeti değildir ve kullanıcıların ya da mekânların davranışlarından sorumlu değildir.

        7. Mekânlar ve sanatçılar
        Mekân bilgileri, etkinlikler, fırsatlar ve duyurular o mekânı yöneten kişiler tarafından girilir ve değişebilir. Kesin bilgi için mekânla iletişime geç. Bir mekânı yönetmek için gerçekten orada çalışıyor olmalısın; sanatçı profili için o sanatçı ya da içerik üreticisi olmalısın. Her talebi inceleriz ve doğrulama isteyebiliriz. Mekân ekipleri misafirlerin rezervasyon bilgilerini sadece o rezervasyon için kullanabilir.

        8. Menajerler, organizatörler ve ekipler
        Bir sanatçı, menajerinin Noct'ta kendi adına işlem yapmasına izin verebilir. Menajerin neleri yapabileceğini (ör. profil ve fotoğrafları düzenlemek, etkinlik göndermek, seri yönetmek, marka işbirliklerini yürütmek ya da istatistikleri görmek) sanatçı seçer; istediği an değiştirebilir ya da sona erdirebilir. Mekân ve organizatör ekipleri de rollerle aynı şekilde çalışır. Yetki verdiğin kişilerin senin adına yaptıklarından sen sorumlusun.

        9. Marka işbirlikleri ve tanıtım
        Doğrulanmış markalar bir mekâna, sanatçıya, etkinliğe ya da seriye sponsor olduklarını veya destek verdiklerini gösterebilir. Marka damgası ancak iki taraf da onaylarsa, sadece anlaşılan tarihler boyunca görünür ve taraflardan biri istediği an bitirebilir. Damgalar ve ücretli öne çıkarmalar ticari iletişimdir ve böyle etiketlenir ("Reklam"). Reklam kurallarına uymaktan markalar, mekânlar ve sanatçılar sorumludur. Türkiye'de alkol, tütün ve bahis markaları sponsorluk gösteremez; mekânlar ücretsiz ya da indirimli alkolü fırsat olarak sunamaz.

        10. Hesabını kapatmak
        Hesabını istediğin zaman Ayarlar'dan silebilirsin. Bu koşullara uymayan hesapları askıya alabiliriz.

        11. Değişiklikler
        Bu koşulları güncelleyebiliriz. Önemli bir değişiklik olursa uygulama içinde haber veririz.

        12. İletişim
        Sorular ve bildirimler: \(noctContactEmail)
        """
    }

    private var privacyEN: String {
        """
        Last updated: November 2026

        What we collect
        • Account: email, username, birth date, gender. Your email, birth date and gender are private and not shown to other users.
        • Personal info (optional): your name and phone number, if you add them or enter them for a reservation or venue request. Only you can see them in your profile.
        • Profile: photos, bio, music taste and the areas you pick.
        • Location: only while the app is open, except during a Safe night you start: then it also updates in the background until you end it, and your iPhone shows a blue location sign. Used to show nearby venues, to ask whether you're at a venue (check-in), for the radar if you open it, and for "Safe night" if you start it.
        • Activity: friends, follows (venues, artists and brands), plans and votes, check-ins, events you're going to, venue ratings, moments, messages and photos you send, perks you use, reports and blocks.
        • Your last 90 days: a private list of events you checked in to. Only you see it, unless you choose to show it on your profile.

        How we use it
        To run Noct's features (Tonight, the map, check-ins, friends, chat, plans, venue and artist pages), to suggest events you might like, to keep the community safe, and to fix problems. Reminders are scheduled on your phone; we don't send marketing messages.

        Who can see what
        • Everyone signed in: your username, profile photo, bio, music taste, photos and badges (if your profile is private, only friends see the details). Moments you share at a venue are public for 24 hours.
        • Your friends: your online status, last seen, the venue you're at, venues you've visited and events you're going to (you can hide these in Privacy settings).
        • Venues: only total numbers (followers, check-ins, people going, ratings), never who. A venue you send a reservation request to sees the name and phone number you enter, only for that booking. When you use a perk, the venue sees your username for that night.
        • Friends you add to "Safe night": your live location until you end it.
        • If you apply to manage a venue or to become an artist: the Noct team sees what you enter, to verify you.
        • A manager you approve: only what you allow (for example your profile and photos, your events, brand partnerships or your statistics). You can change or end this any time.
        • Brands: only total numbers (seal opens, page visits, and going or followers for a partnership if the partner chose to share them), never who.
        • People you block can't see you on the radar or message you.
        • We don't sell your data. Paid placements are labelled "Promoted" and brand partnerships show the brand's seal; neither is targeted with your personal data, and we never give your personal data to brands or advertisers.

        Where it's stored
        Data is stored with Google Firebase (Google Cloud), on servers that may be outside your country.

        Deleting your data
        Delete your account in Settings → Delete account. This removes your profile, personal info, photos, moments, plans, reservations, venue and artist requests, your artist profile and Safe night data, and removes you from any venue team. Messages you sent may remain visible to the person you sent them to. Venue totals (like how many people checked in) are not changed.

        Your rights
        You can ask us what data we hold about you, ask us to correct or delete it, and object to how we use it, by writing to the address below.

        Children
        Noct is not for anyone under 17.

        Contact
        \(noctContactEmail)
        """
    }

    private var privacyTR: String {
        """
        Son güncelleme: Kasım 2026

        Bu metin, 6698 sayılı Kişisel Verilerin Korunması Kanunu (KVKK) kapsamında aydınlatma metnidir.

        Hangi verileri topluyoruz
        • Hesap: e-posta, kullanıcı adı, doğum tarihi, cinsiyet. E-postan, doğum tarihin ve cinsiyetin gizlidir, diğer kullanıcılara gösterilmez.
        • Kişisel bilgiler (isteğe bağlı): profiline eklediğin ya da rezervasyon veya mekân talebinde girdiğin ad soyad ve telefon. Profilinde bunları sadece sen görürsün.
        • Profil: fotoğraflar, biyografi, müzik zevkin ve seçtiğin bölgeler.
        • Konum: sadece uygulama açıkken. Tek istisna, senin başlattığın Güvenli gece: bitirene kadar uygulama arka plandayken de güncellenir ve iPhone'un üstte mavi konum işareti gösterir. Yakındaki mekânları göstermek, bir mekânda olup olmadığını sormak (check-in), açarsan radar ve başlatırsan "Güvenli gece" için kullanılır.
        • Etkinlik: arkadaşlar, takipler (mekân, sanatçı ve marka), planlar ve oylar, check-in'ler, gideceğin etkinlikler, mekân puanların, anlıklar, gönderdiğin mesaj ve fotoğraflar, kullandığın fırsatlar, şikâyet ve engellemeler.
        • Son 90 günün: check-in yaptığın etkinliklerin gizli listesi. Profilinde göstermeyi seçmedikçe sadece sen görürsün.

        Verileri ne için kullanıyoruz
        Noct'un özelliklerini çalıştırmak (Bu Gece, harita, check-in, arkadaşlar, mesajlar, planlar, mekân ve sanatçı sayfaları), sana uygun etkinlikler önermek, topluluğu güvende tutmak ve sorunları gidermek için. Hukuki sebep: üyelik sözleşmesinin kurulması ve ifası ile meşru menfaatimiz. Hatırlatmalar telefonunda planlanır; pazarlama mesajı göndermeyiz.

        Kim neyi görebilir
        • Giriş yapmış herkes: kullanıcı adın, profil fotoğrafın, biyografin, müzik zevkin, fotoğrafların ve rozetlerin (profilin gizliyse ayrıntıları sadece arkadaşların görür). Bir mekânda paylaştığın anlıklar 24 saat herkese açıktır.
        • Arkadaşların: çevrim içi durumun, son görülmen, bulunduğun mekân, gittiğin mekânlar ve gideceğin etkinlikler (Gizlilik ayarlarından gizleyebilirsin).
        • Mekânlar: sadece toplam sayılar (takipçi, check-in, gidecek kişi, puan), kim olduğu asla. Rezervasyon talebi gönderdiğin mekân, sadece o rezervasyon için girdiğin ad ve telefonu görür. Bir fırsat kullandığında mekân o gece için kullanıcı adını görür.
        • "Güvenli gece"ye eklediğin arkadaşlar: sen bitirene kadar canlı konumun.
        • Mekân yönetmek ya da sanatçı olmak için başvurursan: Noct ekibi seni doğrulamak için girdiklerini görür.
        • Onay verdiğin menajer: sadece izin verdiklerin (ör. profilin ve fotoğrafların, etkinliklerin, marka işbirliklerin ya da istatistiklerin). İstediğin an değiştirebilir ya da bitirebilirsin.
        • Markalar: sadece toplam sayılar (damga açılışı, sayfa ziyareti ve partner paylaşmayı seçtiyse işbirliğine ait gidiyor/takipçi sayıları), kim olduğu asla.
        • Engellediğin kişiler seni radarda göremez ve sana mesaj gönderemez.
        • Verilerini satmayız. Ücretli öne çıkarmalar "Reklam" olarak etiketlenir, marka işbirlikleri markanın damgasıyla görünür; ikisi de kişisel verilerine göre hedeflenmez ve kişisel verilerini markalara ya da reklam verenlere asla vermeyiz.

        Veriler nerede saklanıyor
        Veriler Google Firebase (Google Cloud) üzerinde, yurt dışında bulunabilecek sunucularda saklanır. Uygulamayı kullanarak verilerinin bu amaçla yurt dışına aktarılmasına açık rıza vermiş olursun.

        Verilerini silmek
        Ayarlar → Hesabı sil ile hesabını silebilirsin. Bu işlem profilini, kişisel bilgilerini, fotoğraflarını, anlıklarını, planlarını, rezervasyonlarını, mekân ve sanatçı taleplerini, sanatçı profilini ve Güvenli gece verilerini siler ve seni mekân ekiplerinden çıkarır. Gönderdiğin mesajlar karşı tarafta görünmeye devam edebilir. Mekânların toplam sayıları (ör. kaç kişinin check-in yaptığı) değişmez.

        KVKK kapsamındaki hakların
        KVKK'nın 11. maddesi uyarınca verilerinin işlenip işlenmediğini öğrenme, bilgi talep etme, düzeltilmesini veya silinmesini isteme, aktarıldığı kişileri öğrenme, itiraz etme ve zarara uğradıysan tazminat talep etme hakkın vardır. Taleplerini aşağıdaki adrese yazabilirsin.

        Çocuklar
        Noct 17 yaşından küçükler için değildir.

        İletişim
        \(noctContactEmail)
        """
    }
}

struct LegalView: View {
    let kind: LegalKind
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ScrollView {
                Text(kind.body).font(.callout).foregroundColor(NoctTheme.text).padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(NoctTheme.bg)
            .navigationTitle(kind.title)
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}


// MARK: - İŞLETME: YOĞUN SAATLER GRAFİĞİ
struct PeakHoursView: View {
    let hours: [String: Int]
    /// 06:00'dan ertesi 05:00'e (gündüz mekânları da görünsün)
    private let order = Array(6...23) + Array(0...5)
    
    var body: some View {
        let values = order.map { hours["\($0)"] ?? 0 }
        let maxV = max(1, values.max() ?? 1)
        if values.allSatisfy({ $0 == 0 }) {
            Text("Check-in times will appear here once people start visiting.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText).frame(maxWidth: .infinity, alignment: .leading)
        } else {
            HStack(alignment: .bottom, spacing: 2) {
                ForEach(Array(order.enumerated()), id: \.offset) { i, hr in
                    let v = values[i]
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(v == maxV ? NoctTheme.accent : NoctTheme.accent.opacity(0.4))
                            .frame(height: max(3, CGFloat(v) / CGFloat(maxV) * 80))
                        Text(hr % 3 == 0 ? String(format: "%02d", hr) : " ").font(.noct(9, .regular)).foregroundColor(NoctTheme.secondaryText).fixedSize()
                    }.frame(maxWidth: .infinity)
                }
            }.frame(height: 100, alignment: .bottom)
        }
    }
}

// MARK: - MEKÂN SAYFASI: BİLGİ BÖLÜMÜ
struct VenueInfoSection: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    @Environment(\.openURL) private var openURL
    @State private var photos: [NoctPhoto] = []
    @State private var showHours = false
    @State private var showMenu = false
    @State private var showReserve = false
    @State private var viewerItem: ViewerItem?
    
    private var d: VenueDetails { spot.details }
    
    private func pill(_ text: String, color: Color) -> some View {
        Text(text).font(.caption).bold()
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(color.opacity(0.15)).foregroundColor(color).cornerRadius(8)
    }
    
    private func row(_ icon: String, _ title: String, _ value: String, action: (() -> Void)? = nil) -> some View {
        Button(action: { action?() }) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundColor(NoctTheme.accent).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(noctLoc(title)).font(.caption2).foregroundColor(NoctTheme.secondaryText)
                    Text(value).font(.subheadline).foregroundColor(NoctTheme.text).multilineTextAlignment(.leading)
                }
                Spacer()
                if action != nil { Image(systemName: "arrow.up.right").font(.caption).foregroundColor(NoctTheme.secondaryText) }
            }.padding(12)
        }
        .buttonStyle(.plain)
        .disabled(action == nil)
    }
    
    private var webURL: URL? {
        let w = d.website.trimmingCharacters(in: .whitespaces)
        if w.isEmpty { return nil }
        return URL(string: w.lowercased().hasPrefix("http") ? w : "https://\(w)")
    }
    private var instaHandle: String {
        spot.instagram.replacingOccurrences(of: "@", with: "").trimmingCharacters(in: .whitespaces)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            // Durum satırı + takip
            HStack(spacing: 8) {
                if let st = d.openStatus() { pill(st.text, color: st.isOpen ? .green : .gray) }
                if d.minAge > 0 { pill("\(d.minAge)+", color: .orange) }
                Spacer()
            }
            
            if !d.about.isEmpty {
                Text(d.about).font(.subheadline).foregroundColor(NoctTheme.text)
            }
            
            if !d.features.isEmpty {
                NoctFlowLayout { ForEach(d.features, id: \.self) { InterestChip(text: $0, selected: false) } }
            }
            
            // Bilgiler
            let hasInfo = !d.dressCode.isEmpty || !d.address.isEmpty || !d.phone.isEmpty || webURL != nil || !instaHandle.isEmpty
            if hasInfo {
                VStack(spacing: 0) {
                    if !d.dressCode.isEmpty { row("tshirt.fill", "Dress code", d.dressCode) }
                    if !d.address.isEmpty {
                        row("mappin.circle.fill", "Address", d.address) {
                            let q = spot.name.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
                            if let u = URL(string: "http://maps.apple.com/?ll=\(spot.lat),\(spot.lon)&q=\(q)") { openURL(u) }
                        }
                    }
                    if !d.phone.isEmpty {
                        row("phone.fill", "Phone", d.phone) {
                            let digits = d.phone.filter { $0.isNumber || $0 == "+" }
                            if let u = URL(string: "tel:\(digits)") { openURL(u) }
                        }
                    }
                    if let u = webURL { row("globe", "Website", d.website) { openURL(u) } }
                    if !instaHandle.isEmpty {
                        row("camera.fill", "Instagram", "@\(instaHandle)") {
                            if let u = URL(string: "https://instagram.com/\(instaHandle)") { openURL(u) }
                        }
                    }
                }
                .background(NoctTheme.surface).cornerRadius(12)
            }
            
            // Çalışma saatleri
            if !d.hours.isEmpty {
                DisclosureGroup(isExpanded: $showHours) {
                    VStack(spacing: 6) {
                        ForEach(d.hours.sorted { $0.day < $1.day }) { h in
                            HStack {
                                Text(VenueHours.dayName(h.day)).foregroundColor(NoctTheme.text)
                                Spacer()
                                Text(h.closed ? "Closed" : "\(h.open) – \(h.close)").foregroundColor(h.closed ? NoctTheme.secondaryText : NoctTheme.text)
                            }.font(.subheadline)
                        }
                    }.padding(.top, 8)
                } label: {
                    Label("Opening hours", systemImage: "clock.fill").font(.subheadline).bold().foregroundColor(NoctTheme.text)
                }
                .tint(NoctTheme.accent)
                .padding().background(NoctTheme.surface).cornerRadius(12)
            }
            
            // Rezervasyon
            if !manager.isGuest && !manager.isStaff(spot) {
                let mine = manager.myReservations.filter { $0.venueId == spot.id && $0.isActive && $0.isUpcoming }.first
                if let r = mine {
                    HStack(spacing: 12) {
                        Image(systemName: "calendar.badge.checkmark").font(.title3).foregroundColor(NoctTheme.accent)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Your reservation").font(.subheadline).bold().foregroundColor(NoctTheme.text)
                            Text(r.whenText).font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                        Spacer()
                        ReservationStatusPill(status: r.status, label: r.statusLabel)
                    }
                    .padding().background(NoctTheme.surface).cornerRadius(12)
                }
                if d.acceptsReservations && !d.reservationInfo.isEmpty {
                    Text(d.reservationInfo).font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
            }
            
            // Fotoğraflar
            if !photos.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("PHOTOS").font(.headline.smallCaps()).foregroundColor(NoctTheme.secondaryText)
                    ProfilePhotoGrid(photos: photos, onTap: { viewerItem = ViewerItem(image: $0, seconds: nil) })
                }
            }
        }
        .sheet(isPresented: $showReserve) { NoctSheetWrap { ReservationRequestSheet(manager: manager, spot: spot) } }
        .task(id: spot.id) {
            photos = await manager.fetchVenuePhotos(spot.id)
            manager.recordVenueView(spot)
        }
        .fullScreenCover(item: $viewerItem) { PhotoViewer(image: $0.image, seconds: nil) }
    }
}

// MARK: - İŞLETME: PROFİL DÜZENLEME
struct VenueHoursRow: View {
    @Binding var h: VenueHours
    
    private func timeBinding(_ kp: WritableKeyPath<VenueHours, String>) -> Binding<Date> {
        Binding(get: { VenueHours.date(from: h[keyPath: kp]) },
                set: { h[keyPath: kp] = VenueHours.string(from: $0) })
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(VenueHours.dayName(h.day), isOn: Binding(get: { !h.closed }, set: { h.closed = !$0 }))
                .tint(NoctTheme.accent)
            if !h.closed {
                HStack {
                    DatePicker("Opens", selection: timeBinding(\.open), displayedComponents: .hourAndMinute).labelsHidden()
                    Text("–").foregroundColor(NoctTheme.secondaryText)
                    DatePicker("Closes", selection: timeBinding(\.close), displayedComponents: .hourAndMinute).labelsHidden()
                    Spacer()
                }
            }
        }
    }
}

struct VenueEditSheet: View {
    @ObservedObject var manager: NoctManager
    let biz: BusinessProfile
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var instagram = ""
    @State private var tagsStr = ""
    @State private var music = "Pop"
    @State private var d = VenueDetails()
    @State private var logoItem: PhotosPickerItem?
    @State private var newLogo: String?
    @State private var saving = false
    @State private var errorText: String?
    @State private var newItemName = ""
    @State private var coord: CLLocationCoordinate2D?
    @State private var addressOK = true
    @State private var newItemPrice = ""
    
    static let musicTypes = ["Mixed", "Pop", "Turkish Pop", "Techno", "House", "Deep House", "Afro House", "Electronic", "R&B", "Hip-Hop",
                             "Jazz", "Rock", "Live Music", "Latin", "Acoustic", "Lounge", "No music"]
    static let allFeatures = ["DJ", "Live Music", "Stage", "Dance Floor", "Seated", "Terrace", "Rooftop", "Sea View", "Beach", "Pool", "Garden", "Outdoor",
                              "Smoking Area", "Reservations", "VIP Tables", "Cocktails", "Craft Beer", "Wine", "Food", "Brunch", "Hookah",
                              "Kids Welcome", "Pet Friendly", "Parking", "Card Payment", "Wheelchair Access"]
    static let ageOptions = [0, 17, 18, 19, 20, 21, 22, 23, 24, 25]
    
    private var canSave: Bool {
        !saving && !name.trimmingCharacters(in: .whitespaces).isEmpty && addressOK
            && (d.phone.isEmpty || noctPhoneLooksValid(d.phone))
    }
    private var pickedTypes: [String] { tagsStr.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    private var pickedMusic: [String] { music.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty } }
    private func title(_ t: LocalizedStringKey, _ trailing: String? = nil) -> some View {
        HStack {
            Text(t).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
            Spacer()
            if let tr = trailing { Text(tr).font(.noct(12, .bold)).foregroundColor(TonightStyle.lilac) }
        }.padding(.horizontal, 4)
    }
    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 12) { c() }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
    private func hint(_ t: LocalizedStringKey) -> some View {
        Text(t).font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
    }

    private var checks: [VenueProfileCheck] {
        noctVenueChecks(hasLogo: newLogo != nil || !biz.logoBase64.isEmpty, about: d.about, tags: pickedTypes, phone: d.phone,
                        website: d.website, instagram: instagram, hours: d.hours, features: d.features)
    }
    private func doneMark(_ id: String) -> String? { checks.first { $0.id == id }?.done == true ? "✓" : nil }

    /// Üstte: profil ne kadar dolu, neler eksik (yazdıkça güncellenir)
    private var progressHeader: some View {
        let c = checks
        let done = c.filter { $0.done }.count
        let pct = Double(done) / Double(max(1, c.count))
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    Circle().stroke(Color.white.opacity(0.1), lineWidth: 5)
                    Circle().trim(from: 0, to: pct).stroke(TonightStyle.grad, style: StrokeStyle(lineWidth: 5, lineCap: .round)).rotationEffect(.degrees(-90))
                    Text(verbatim: "\(Int((pct * 100).rounded()))%").font(.noct(12, .heavy)).foregroundColor(NoctTheme.text)
                }
                .frame(width: 50, height: 50)
                .animation(.spring(response: 0.4), value: pct)
                VStack(alignment: .leading, spacing: 2) {
                    Text(done == c.count ? LocalizedStringKey("Your profile is complete") : LocalizedStringKey("Complete your profile"))
                        .font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                    Text(done == c.count ? LocalizedStringKey("Guests see everything they need.") : LocalizedStringKey("Complete profiles get more visits. Don't forget to save."))
                        .font(.caption).foregroundColor(NoctTheme.secondaryText)
                }
                Spacer(minLength: 0)
            }
            FlowChips(items: c)
        }
        .padding(14)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    var body: some View {
        NoctPage(title: "Venue profile", subtitle: String(localized: "This is what guests see on your venue page."), onClose: { dismiss() }) {
            progressHeader
            if let e = errorText {
                Text(e).font(.caption).foregroundColor(.red).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            // Logo
            PhotosPicker(selection: $logoItem, matching: .images) {
                HStack(spacing: 14) {
                    let shape = RoundedRectangle(cornerRadius: 20, style: .continuous)
                    Group {
                        if let ui = NoctImageCache.shared.image(for: newLogo ?? biz.logoBase64) { Image(uiImage: ui).resizable().scaledToFill() }
                        else { ZStack { Color.white.opacity(0.08); Image(systemName: "building.2.fill").font(.title2).foregroundColor(.white.opacity(0.6)) } }
                    }
                    .frame(width: 76, height: 76).clipShape(shape)
                    .overlay(shape.stroke(TonightStyle.grad, lineWidth: 2.5))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "camera.fill").font(.system(size: 11, weight: .bold)).foregroundColor(.white)
                            .frame(width: 26, height: 26).background(TonightStyle.grad, in: Circle()).overlay(Circle().stroke(NoctTheme.bg, lineWidth: 2))
                            .offset(x: 6, y: 6)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Change logo").font(.noct(16, .heavy)).foregroundColor(NoctTheme.text)
                        Text("A square logo or a photo of the place. It shows on the map too.").font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .padding(12).background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            }.buttonStyle(.plain)

            // Ad
            VStack(alignment: .leading, spacing: 8) {
                title("NAME")
                NoctField(prompt: "Venue name", text: $name, big: true, icon: "building.2")
            }

            // Tür
            VStack(alignment: .leading, spacing: 10) {
                title("WHAT KIND OF PLACE", pickedTypes.isEmpty ? "0/3" : "✓ \(pickedTypes.count)/3")
                NoctTagPicker(category: "venueType", groups: [("", noctVenueTypes)],
                              selected: Binding(get: { pickedTypes }, set: { tagsStr = $0.joined(separator: ", ") }), max: 3)
            }

            // Müzik (birden fazla seçilebilir)
            VStack(alignment: .leading, spacing: 10) {
                title("MUSIC", "\(pickedMusic.count)/3")
                NoctTagPicker(category: "music", groups: [("", Self.musicTypes)],
                              selected: Binding(get: { pickedMusic }, set: { music = $0.isEmpty ? "Mixed" : $0.joined(separator: ", ") }), max: 3)
            }

            // Hakkında
            VStack(alignment: .leading, spacing: 8) {
                title("ABOUT", doneMark("about").map { "\($0) \(d.about.count)/600" } ?? "\(d.about.count)/600")
                NoctField(prompt: "What makes your place special? Vibe, crowd, signature nights…", text: $d.about, multiline: true)
                    .onChange(of: d.about) { _, v in if v.count > 600 { d.about = String(v.prefix(600)) } }
                if doneMark("about") == nil { hint("At least 20 characters.") }
            }

            // İletişim
            VStack(alignment: .leading, spacing: 8) {
                title("CONTACT", doneMark("contact"))
                VenueAddressCard(manager: manager, biz: biz)
                NoctPhoneField(phone: $d.phone)
                NoctField(prompt: "Website", text: $d.website, icon: "globe").keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                NoctField(prompt: "Instagram username", text: $instagram, icon: "camera").textInputAutocapitalization(.never).autocorrectionDisabled()
            }

            // Kapı: kıyafet ve yaş sınırı
            VStack(alignment: .leading, spacing: 10) {
                title("AT THE DOOR")
                NoctField(prompt: "Dress code, e.g. Smart casual", text: $d.dressCode, icon: "tshirt")
                hint("Minimum age")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Self.ageOptions, id: \.self) { a in
                            NoctChip(text: a == 0 ? String(localized: "None") : "\(a)+", on: d.minAge == a) { d.minAge = a }
                        }
                    }.padding(.vertical, 2)
                }
            }

            // Özellikler
            VStack(alignment: .leading, spacing: 10) {
                title("FEATURES", d.features.count >= 3 ? "✓ \(d.features.count)" : "\(d.features.count)/3")
                NoctTagPicker(category: "feature", groups: [("", Self.allFeatures)], selected: $d.features, max: 25)
                if d.features.count < 3 { hint("Pick at least 3. Guests filter by these.") }
            }

            // Rezervasyon
            VStack(alignment: .leading, spacing: 8) {
                title("RESERVATIONS")
                NoctReservationModePicker(mode: $d.reservationMode)
                if d.acceptsReservations {
                    NoctField(prompt: "Info for guests, e.g. Min. spend 2000₺ per table", text: $d.reservationInfo, multiline: true)
                }
            }

            // Çalışma saatleri
            VStack(alignment: .leading, spacing: 8) {
                title("OPENING HOURS", doneMark("hours"))
                card {
                    if d.hours.isEmpty {
                        Button(action: { withAnimation { d.hours = VenueDetails.defaultHours } }) {
                            Label("Add opening hours", systemImage: "clock").font(.noct(15, .bold)).foregroundColor(TonightStyle.lilac)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.buttonStyle(.plain)
                    } else {
                        ForEach(d.hours.indices, id: \.self) { i in
                            if i > 0 { Divider().overlay(Color.white.opacity(0.06)) }
                            VenueHoursRow(h: $d.hours[i])
                        }
                        Button(role: .destructive, action: { withAnimation { d.hours = [] } }) {
                            Text("Remove opening hours").font(.caption).bold()
                        }.buttonStyle(.plain).foregroundColor(.red)
                    }
                }
                hint("A closing time earlier than the opening time means it closes after midnight.")
            }

            Color.clear.frame(height: 70)
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                HStack(spacing: 8) {
                    if saving { ProgressView().tint(.white) }
                    Text("Save").font(.noct(16, .heavy))
                }
                .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 54)
                .background(canSave ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
            }
            .buttonStyle(.plain).disabled(!canSave)
            .padding(.horizontal).padding(.top, 8).padding(.bottom, 6)
            .background(LinearGradient(colors: [NoctTheme.bg.opacity(0), NoctTheme.bg], startPoint: .top, endPoint: .center).ignoresSafeArea())
        }
        .scrollDismissesKeyboard(.interactively)
        .presentationDragIndicator(.visible)
        .onAppear {
            name = biz.name
            instagram = biz.instagram
            tagsStr = biz.tags.joined(separator: ", ")
            music = biz.musicStyle.isEmpty ? "Mixed" : biz.musicStyle
            d = biz.details
            coord = CLLocationCoordinate2D(latitude: biz.coordinateLat, longitude: biz.coordinateLon)
        }
        .onChange(of: logoItem) { _, item in
            guard let item = item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let ui = UIImage(data: data),
                   let c = ui.noctJPEG(maxDimension: 400, maxBytes: 60_000) {
                    newLogo = c.base64EncodedString()
                }
                logoItem = nil
            }
        }
    }

    /// Adres haritadan yeni seçildiyse ve konum değiştiyse mekânın yeri de güncellenir
    private var coordMoved: Bool {
        guard let c = coord else { return false }
        return abs(c.latitude - biz.coordinateLat) > 0.00005 || abs(c.longitude - biz.coordinateLon) > 0.00005
    }
    private func save() {
        saving = true
        errorText = nil
        let tags = pickedTypes
        let insta = instagram.replacingOccurrences(of: "@", with: "")
            .replacingOccurrences(of: "https://instagram.com/", with: "")
            .replacingOccurrences(of: "https://www.instagram.com/", with: "")
            .trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        Task {
            // Adres burada değişmez (değişiklik Noct onayına gider): kayıtlı adres korunur
            var det = d
            det.address = biz.details.address
            // Fiyat ve giriş ücreti artık kullanılmıyor
            det.priceLevel = 0
            det.entryFee = ""
            errorText = await manager.saveVenueProfile(bizId: biz.id, name: name, instagram: insta, tags: tags,
                                                       musicStyle: music, logo: newLogo, details: det, location: nil)
            saving = false
            if errorText == nil { dismiss() }
        }
    }
}


// MARK: - MEKÂNDA ŞU AN KİMLER VAR
struct CrowdSheet: View {
    @ObservedObject var manager: NoctManager
    let venueName: String
    let amIHere: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var profileUser: User?
    @State private var anonUser: User?
    
    // Son 3 saatte görünmüş ve durumunu gizlememiş kişiler
    private var others: [User] {
        let cutoff = Date().addingTimeInterval(-3 * 3600)
        return manager.insideUsers.filter { $0.id != manager.currentUser?.id && $0.showOnline != false && ($0.lastSeenAt ?? .distantPast) > cutoff }
    }
    private var friendsHere: [User] { others.filter { manager.currentUser?.friends.contains($0.id) == true } }
    private var strangers: [User] { others.filter { manager.currentUser?.friends.contains($0.id) != true } }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(spacing: 8) {
                        Circle().fill(Color.green).frame(width: 8, height: 8).shadow(color: .green, radius: 4)
                        Text("\(others.count + (amIHere ? 1 : 0)) here now").font(.headline).foregroundColor(NoctTheme.text)
                    }
                    
                    if amIHere, let me = manager.currentUser {
                        HStack(spacing: 12) {
                            ProfileCircle(imgBase64: me.profileImgBase64, size: 44, fallbackIcon: "person.fill")
                                .overlay(Circle().stroke(Color.green, lineWidth: 2))
                            Text("You're here").bold().foregroundColor(NoctTheme.text)
                        }
                    }
                    
                    if !friendsHere.isEmpty {
                        ProfileSectionTitle(text: "FRIENDS HERE")
                        ForEach(friendsHere) { u in
                            Button(action: { profileUser = u }) {
                                HStack(spacing: 12) {
                                    ProfileCircle(imgBase64: u.profileImgBase64, size: 44, fallbackIcon: "person.fill")
                                    Text(u.username).bold().foregroundColor(NoctTheme.text)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
                                }.padding(10).background(NoctTheme.surface).cornerRadius(12)
                            }.buttonStyle(.plain)
                        }
                    }
                    
                    if !strangers.isEmpty {
                        ProfileSectionTitle(text: "OTHERS")
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(strangers) { u in
                                Button(action: { anonUser = u }) {
                                    ProfileCircle(imgBase64: u.profileImgBase64, size: 64, fallbackIcon: "person.fill")
                                }.buttonStyle(.plain)
                            }
                        }
                        Text("Tap a photo to add them. Names stay hidden until you're friends.")
                            .font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                    
                    if others.isEmpty && !amIHere {
                        Text("No one has checked in here yet tonight.").font(.subheadline).italic().foregroundColor(NoctTheme.secondaryText)
                    }
                }
                .padding()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(NoctTheme.bg)
            .navigationTitle(venueName)
            .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $profileUser) { it in NoctSheetWrap { UserProfileView(manager: manager, user: it) } }
            .sheet(item: $anonUser) { RadarUserDetailView(manager: manager, user: $0).presentationDetents([.fraction(0.45)]) }
        }
    }
}


// MARK: - ÖNE ÇIKAN ETKİNLİKLER ŞERİDİ (HARİTA)
struct FeaturedStrip: View {
    let items: [FollowedEvent]
    let onTap: (NoctSpot) -> Void
    
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(items) { it in
                    Button(action: { onTap(it.spot) }) {
                        HStack(spacing: 10) {
                            if it.event.posterBase64 != nil || it.event.hasPoster == true {
                                EventPosterView(venueId: it.spot.id, event: it.event, style: .thumb)
                            } else {
                                ProfileCircle(imgBase64: it.spot.img, size: 46, fallbackIcon: "building.2.fill")
                            }
                            VStack(alignment: .leading, spacing: 3) {
                                Text(it.event.title).font(.subheadline).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                                Text("\(it.spot.name) · \(it.event.timeText)").font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .frame(width: 250, alignment: .leading).padding(10)
                        .background(NoctTheme.surface.opacity(0.97)).cornerRadius(14)
                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.yellow.opacity(0.5), lineWidth: 1))
                        .shadow(color: NoctTheme.shadow, radius: 8)
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal)
        }
    }
}

// MARK: - REZERVASYON GÖRÜNÜMLERİ
struct ReservationStatusPill: View {
    let status: String
    let label: String
    private var color: Color {
        switch status {
        case "accepted": return .green
        case "pending": return .orange
        default: return .gray
        }
    }
    var body: some View {
        Text(label).font(.caption2).bold()
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(color.opacity(0.18)).foregroundColor(color).cornerRadius(8)
    }
}

struct ReservationRequestSheet: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    var preselectedEventId: String? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var day: Date = Calendar.current.startOfDay(for: Date())
    @State private var time: Date? = nil
    @State private var customTime = Date()
    @State private var useCustom = false
    @State private var partySize = 2
    @State private var eventId = ""
    @State private var note = ""
    @State private var sending = false
    @State private var errorText: String?
    @State private var sent = false
    @State private var contactName = ""
    @State private var contactPhone = ""
    @State private var hasSavedContact = false
    @State private var editingContact = false
    @State private var loaded = false

    private var live: NoctSpot { manager.activeHotspots.first { $0.id == spot.id } ?? spot }
    private var d: VenueDetails { live.details }
    /// Mekân genel rezervasyon alıyorsa tüm etkinlikler, almıyorsa sadece rezervasyona açık olanlar
    private var events: [NoctEvent] {
        let all = live.events.activeEvents.filter { !$0.cancelled && $0.endTime > Date() }
        return d.acceptsReservations ? all : all.filter { $0.reservable == true }
    }
    private var selectedEvent: NoctEvent? { events.first { $0.id.uuidString == eventId } }
    private let cal = Calendar.current

    // MARK: Günler
    private var days: [Date] {
        let today = cal.startOfDay(for: Date())
        return (0..<21).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
    }
    /// Gecenin günü (sabah 6'ya kadar önceki gün sayılır)
    private func nightDay(_ t: Date) -> Date { cal.startOfDay(for: t.addingTimeInterval(-6 * 3600)) }
    private func eventsOn(_ day: Date) -> [NoctEvent] {
        events.filter { cal.isDate(nightDay($0.startTime), inSameDayAs: day) }.sorted { $0.startTime < $1.startTime }
    }
    private func hours(_ day: Date) -> VenueHours? {
        let wd = cal.component(.weekday, from: day)          // 1 = Pazar
        let ours = (wd + 5) % 7 + 1                           // 1 = Pazartesi
        return d.hours.first { $0.day == ours }
    }
    private func closed(_ day: Date) -> Bool { hours(day)?.closed == true }
    /// O gün rezervasyon yapılabilir mi: mekân alıyorsa (kapalı değilse) ya da o gün rezervasyonlu etkinlik varsa
    private func open(_ day: Date) -> Bool {
        if !eventsOn(day).isEmpty { return true }
        return d.acceptsReservations && !closed(day)
    }

    // MARK: Saatler
    private func at(_ day: Date, _ minutes: Int) -> Date {
        cal.date(byAdding: .minute, value: minutes, to: day) ?? day
    }
    private var slots: [Date] {
        var out: [Date] = []
        if let e = selectedEvent {
            var t = max(e.startTime.addingTimeInterval(-3600), Date().addingTimeInterval(900))
            let m = cal.component(.minute, from: t); t = t.addingTimeInterval(Double((30 - m % 30) % 30) * 60)
            while t <= e.endTime.addingTimeInterval(-1800) && out.count < 12 { out.append(t); t = t.addingTimeInterval(1800) }
            return out
        }
        var from = 19 * 60, to = 26 * 60
        if let h = hours(day), !h.closed, let o = VenueHours.minutes(h.open), let c = VenueHours.minutes(h.close) {
            from = o; to = c <= o ? c + 24 * 60 : c
        }
        var m = from
        while m <= to - 30 && out.count < 16 {
            let t = at(day, m)
            if t > Date().addingTimeInterval(900) { out.append(t) }
            m += 30
        }
        return out
    }
    private var finalDate: Date? { useCustom ? combined : time }
    private var combined: Date {
        let c = cal.dateComponents([.hour, .minute], from: customTime)
        let mins = (c.hour ?? 22) * 60 + (c.minute ?? 0)
        return at(day, mins < 6 * 60 ? mins + 24 * 60 : mins)
    }
    private var canSend: Bool {
        guard !sending, let t = finalDate, t > Date() else { return false }
        return (d.acceptsReservations || selectedEvent != nil)
            && contactName.trimmingCharacters(in: .whitespaces).count >= 2 && noctPhoneLooksValid(contactPhone)
    }

    var body: some View {
        NoctPage(title: sent ? LocalizedStringKey("Request sent") : LocalizedStringKey("Book a table"), subtitle: nil, onClose: { dismiss() }) {
            if sent { doneView } else { form }
        }
        .noctKeyboardDone()
        .task {
            let saved = await manager.loadSavedContact()
            if contactName.isEmpty { contactName = saved.name }
            if contactPhone.isEmpty { contactPhone = saved.phone }
            hasSavedContact = saved.name.count >= 2 && noctPhoneLooksValid(saved.phone)
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            if let p = preselectedEventId, let e = events.first(where: { $0.id.uuidString == p }) {
                pick(day: nightDay(e.startTime)); eventId = p
            } else if let first = days.first(where: { open($0) }) {
                pick(day: first)
            }
        }
    }

    private func pick(day newDay: Date) {
        day = newDay; time = nil; useCustom = false
        // Mekân etkinliksiz rezervasyon almıyorsa o günün etkinliği seçili gelir
        eventId = d.acceptsReservations ? "" : (eventsOn(newDay).first?.id.uuidString ?? "")
    }

    // MARK: Form
    @ViewBuilder private var form: some View {
        venueHeader

        // 1. GÜN
        VStack(alignment: .leading, spacing: 10) {
            NoctStepTitle(n: 1, title: "WHICH DAY?", done: true, trailing: day.formatted(.dateTime.weekday(.wide).day().month(.wide)))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(days, id: \.self) { dd in dayChip(dd) }
                }.padding(.horizontal, 2)
            }
            if closed(day) && eventsOn(day).isEmpty {
                Label("The venue is closed this day.", systemImage: "moon.zzz.fill").font(.caption).foregroundColor(.orange).padding(.horizontal, 4)
            }
        }

        // 2. NE İÇİN: sadece mekân ya da o günün etkinliği
        let evs = eventsOn(day)
        if !evs.isEmpty || d.acceptsReservations {
            VStack(alignment: .leading, spacing: 10) {
                NoctStepTitle(n: 2, title: "WHAT FOR?", done: true)
                if d.acceptsReservations {
                    choiceRow(on: eventId.isEmpty, icon: "fork.knife", title: "Just a table",
                              detail: evs.isEmpty ? LocalizedStringKey("No event that night. You book the venue.") : LocalizedStringKey("Come for the venue, not a specific event.")) {
                        eventId = ""; time = nil
                    }
                }
                ForEach(evs) { e in
                    eventRow(e)
                }
            }
        }

        // 3. SAAT
        VStack(alignment: .leading, spacing: 10) {
            NoctStepTitle(n: 3, title: selectedEvent == nil ? LocalizedStringKey("WHAT TIME?") : LocalizedStringKey("ARRIVAL TIME"), done: finalDate != nil,
                          trailing: finalDate.map { $0.formatted(date: .omitted, time: .shortened) })
            let s = slots
            if s.isEmpty && !useCustom {
                Text("No times left this day. Pick another day.").font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) {
                    ForEach(s, id: \.self) { t in
                        let on = !useCustom && time == t
                        Button(action: { withAnimation(.spring(response: 0.25)) { time = t; useCustom = false }; HapticManager.shared.lightImpact() }) {
                            Text(t.formatted(date: .omitted, time: .shortened))
                                .font(.noct(14, .bold)).monospacedDigit()
                                .frame(maxWidth: .infinity).frame(height: 40)
                                .background(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .foregroundColor(on ? .white : NoctTheme.text)
                        }.buttonStyle(.plain)
                    }
                }
            }
            if selectedEvent == nil {
                HStack(spacing: 10) {
                    Button(action: { withAnimation { useCustom.toggle(); if useCustom { time = nil } } }) {
                        Label("Another time", systemImage: useCustom ? "checkmark.circle.fill" : "clock")
                            .font(.noct(13, .bold)).foregroundColor(useCustom ? .white : TonightStyle.lilac)
                            .padding(.horizontal, 12).frame(height: 34)
                            .background(useCustom ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(TonightStyle.lilac.opacity(0.12)), in: Capsule())
                    }.buttonStyle(.plain)
                    if useCustom {
                        DatePicker("", selection: $customTime, displayedComponents: .hourAndMinute)
                            .labelsHidden().colorScheme(.dark)
                    }
                    Spacer()
                }
            }
        }

        // 4. KİŞİ
        VStack(alignment: .leading, spacing: 10) {
            NoctStepTitle(n: 4, title: "HOW MANY?", done: true)
            HStack(spacing: 16) {
                stepButton("minus", enabled: partySize > 1) { partySize -= 1 }
                VStack(spacing: 0) {
                    Text("\(partySize)").font(.noct(34, .black, design: .rounded)).foregroundColor(NoctTheme.text).monospacedDigit()
                        .contentTransition(.numericText())
                    Text(partySize == 1 ? LocalizedStringKey("person") : LocalizedStringKey("people")).font(.caption).foregroundColor(NoctTheme.secondaryText)
                }.frame(maxWidth: .infinity)
                stepButton("plus", enabled: partySize < 20) { partySize += 1 }
            }
            .padding(12)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            if partySize > 1 {
                Text("After sending, you can add the friends coming with you in the reservation chat.")
                    .font(.caption2).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
            }
        }

        // 5. BİLGİLER
        VStack(alignment: .leading, spacing: 10) {
            NoctStepTitle(n: 5, title: "YOUR DETAILS",
                          done: contactName.trimmingCharacters(in: .whitespaces).count >= 2 && noctPhoneLooksValid(contactPhone))
            if hasSavedContact && !editingContact {
                HStack(spacing: 12) {
                    Image(systemName: "person.text.rectangle.fill").font(.system(size: 18)).foregroundStyle(TonightStyle.grad)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: contactName).font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                        Text(verbatim: contactPhone).font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                    Spacer()
                    Button("Edit") { withAnimation { editingContact = true } }.font(.noct(13, .bold)).foregroundColor(TonightStyle.lilac)
                }
                .padding(14)
                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else {
                NoctField(prompt: "Name and surname", text: $contactName, icon: "person.fill")
                NoctPhoneField(phone: $contactPhone)
                if !contactPhone.isEmpty && !noctPhoneLooksValid(contactPhone) {
                    Text("Enter a valid phone number").font(.caption).foregroundColor(.red).padding(.horizontal, 4)
                }
            }
            Text("Only \(live.name) sees your name and phone, to confirm your booking.")
                .font(.caption2).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
        }

        // 6. NOT
        VStack(alignment: .leading, spacing: 10) {
            NoctStepTitle(n: 6, title: "NOTE (OPTIONAL)", done: !note.isEmpty)
            NoctField(prompt: "Birthday, table preference...", text: $note, multiline: true)
        }

        if let e = errorText {
            Label(e, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundColor(.red).padding(.horizontal, 4)
        }

        Button(action: send) {
            HStack(spacing: 8) {
                if sending { ProgressView().tint(.white) } else { Image(systemName: "paperplane.fill") }
                Text(sending ? LocalizedStringKey("Sending...") : LocalizedStringKey("Send request")).font(.noct(16, .bold))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity).frame(height: 54)
            .background(canSend ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
        }
        .buttonStyle(.plain).disabled(!canSend)
        Text("It's not confirmed until the venue accepts. You'll chat with them in NoctNoct.")
            .font(.caption2).foregroundColor(NoctTheme.secondaryText).frame(maxWidth: .infinity).multilineTextAlignment(.center)
        Color.clear.frame(height: 30)
    }

    // MARK: Parçalar
    private var venueHeader: some View {
        HStack(spacing: 12) {
            ProfileCircle(imgBase64: live.img, size: 52, fallbackIcon: "building.2.fill")
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: live.name).font(.noct(18, .heavy)).foregroundColor(NoctTheme.text).lineLimit(1)
                HStack(spacing: 6) {
                    if d.reservationRequired {
                        Label("Reservation only", systemImage: "lock.fill").font(.noct(11, .bold)).foregroundColor(.orange)
                    } else if d.acceptsReservations {
                        Label("Takes reservations", systemImage: "fork.knife").font(.noct(11, .bold)).foregroundColor(TonightStyle.lilac)
                    } else {
                        Label("Event reservations", systemImage: "star.fill").font(.noct(11, .bold)).foregroundColor(TonightStyle.lilac)
                    }
                }
            }
            Spacer()
        }
        .padding(14)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .modifier(ReservationInfoNote(text: d.reservationInfo))
    }

    private func dayChip(_ dd: Date) -> some View {
        let on = cal.isDate(dd, inSameDayAs: day)
        let ok = open(dd)
        let hasEvent = !eventsOn(dd).isEmpty
        return Button(action: { withAnimation(.spring(response: 0.25)) { pick(day: dd) }; HapticManager.shared.lightImpact() }) {
            VStack(spacing: 3) {
                Text(cal.isDateInToday(dd) ? String(localized: "Today") : (cal.isDateInTomorrow(dd) ? String(localized: "Tmrw") : dd.formatted(.dateTime.weekday(.abbreviated))))
                    .font(.noct(11, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                Text(dd.formatted(.dateTime.day())).font(.noct(20, .heavy, design: .rounded))
                Circle().fill(hasEvent ? (on ? Color.white : TonightStyle.hot) : Color.clear).frame(width: 5, height: 5)
            }
            .foregroundColor(on ? .white : (ok ? NoctTheme.text : NoctTheme.secondaryText.opacity(0.5)))
            .frame(width: 54, height: 72)
            .background(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(on ? 0 : 0.05), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .disabled(!ok)
    }

    private func choiceRow(on: Bool, icon: String, title: LocalizedStringKey, detail: LocalizedStringKey, _ action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.spring(response: 0.25)) { action() }; HapticManager.shared.lightImpact() }) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16, weight: .bold)).foregroundColor(.white)
                    .frame(width: 46, height: 46)
                    .background(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                    Text(detail).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(2)
                }
                Spacer(minLength: 4)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText.opacity(0.5)))
            }
            .padding(10)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(on ? TonightStyle.lilac.opacity(0.6) : Color.clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func eventRow(_ e: NoctEvent) -> some View {
        let on = eventId == e.id.uuidString
        return Button(action: { withAnimation(.spring(response: 0.25)) { eventId = e.id.uuidString; time = nil; useCustom = false }; HapticManager.shared.lightImpact() }) {
            HStack(spacing: 12) {
                EventPosterFill(venueId: live.id, event: e, fallbackLogo: live.img)
                    .frame(width: 46, height: 58).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: e.title).font(.noct(15, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                    Text(verbatim: e.timeText).font(.caption).bold().foregroundColor(TonightStyle.lilac)
                    HStack(spacing: 6) {
                        if e.reservationRequired == true || d.reservationRequired {
                            Label("Reservation only", systemImage: "lock.fill").font(.caption2).foregroundColor(.orange)
                        }
                        if let p = e.priceText, !p.isEmpty { Text(verbatim: p).font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1) }
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: on ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText.opacity(0.5)))
            }
            .padding(10)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(on ? TonightStyle.lilac.opacity(0.6) : Color.clear, lineWidth: 1.5))
            .contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func stepButton(_ icon: String, enabled: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation(.spring(response: 0.25)) { action() }; HapticManager.shared.lightImpact() }) {
            Image(systemName: icon).font(.system(size: 18, weight: .bold)).foregroundColor(.white)
                .frame(width: 50, height: 50)
                .background(enabled ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.08)), in: Circle())
        }.buttonStyle(.plain).disabled(!enabled)
    }

    private var doneView: some View {
        VStack(spacing: 14) {
            Image(systemName: "paperplane.circle.fill").font(.system(size: 64)).foregroundStyle(TonightStyle.grad).padding(.top, 30)
            Text("Request sent to \(live.name)").font(.noct(20, .heavy)).foregroundColor(NoctTheme.text).multilineTextAlignment(.center)
            if let t = finalDate {
                Text(verbatim: "\(t.formatted(.dateTime.weekday(.wide).day().month(.wide).hour().minute())) · \(String(localized: "\(partySize) people"))")
                    .font(.noct(14, .bold)).foregroundColor(TonightStyle.lilac)
            }
            Text("It's not confirmed until the venue accepts. Your chat with the venue is in NoctNoct; you can add friends there too.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center).padding(.horizontal, 20)
            Button(action: { dismiss() }) {
                Text("Done").font(.noct(16, .bold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).frame(height: 52).background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain).padding(.top, 10)
        }
        .frame(maxWidth: .infinity)
    }

    private func send() {
        guard let t = finalDate else { return }
        sending = true; errorText = nil
        Task {
            errorText = await manager.requestReservation(spot: live, date: t, partySize: partySize, note: note, event: selectedEvent,
                                                         contactName: contactName, contactPhone: contactPhone, saveContact: true)
            sending = false
            if errorText == nil { withAnimation { sent = true }; HapticManager.shared.simpleSuccess() }
        }
    }
}

/// Mekânın rezervasyon notu (ör. "Masa başı min. 2000₺") başlık kartının altında
struct ReservationInfoNote: ViewModifier {
    let text: String
    func body(content: Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            content
            if !text.isEmpty {
                Label(text, systemImage: "info.circle.fill")
                    .font(.caption).foregroundColor(NoctTheme.text)
                    .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(TonightStyle.lilac.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }
}

struct VenueReservationsSheet: View {
    @ObservedObject var manager: NoctManager
    let venueId: String
    let accepts: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var tab = 0
    @State private var chatRes: NoctResRef?

    private var all: [NoctReservation] { manager.venueReservations.filter { $0.venueId == venueId } }
    private var pending: [NoctReservation] { all.filter { $0.status == "pending" && $0.isUpcoming }.sorted { $0.date < $1.date } }
    private var upcoming: [NoctReservation] { all.filter { $0.status == "accepted" && $0.isUpcoming }.sorted { $0.date < $1.date } }
    private var past: [NoctReservation] { all.filter { !$0.isUpcoming || $0.status == "declined" || $0.status == "cancelled" }.sorted { $0.date > $1.date } }
    private var tonightGuests: Int {
        upcoming.filter { $0.date < Date().addingTimeInterval(18 * 3600) }.reduce(0) { $0 + $1.partySize }
    }

    var body: some View {
        let list = tab == 0 ? pending : (tab == 1 ? upcoming : Array(past.prefix(50)))
        NoctPage(title: "Reservations", subtitle: accepts ? String(localized: "Accept or decline. Guests get a notification right away.")
                                                          : String(localized: "Venue reservations are off. Event reservations still come in here."), onClose: { dismiss() }) {
            HStack(spacing: 10) {
                stat("\(pending.count)", "Waiting", hot: !pending.isEmpty)
                stat("\(upcoming.count)", "Confirmed", hot: false)
                stat("\(tonightGuests)", "Guests today", hot: false)
            }
            NoctPillPicker(options: ["Waiting (\(pending.count))", "Confirmed", "Past"], selection: $tab)
            if list.isEmpty {
                NoctListSection {
                    NoctEmptyState(icon: tab == 0 ? "tray" : "calendar", title: tab == 0 ? "No requests waiting" : "Nothing here yet",
                                   text: tab == 0 ? "New requests show up here and you get a notification." : nil)
                }
            }
            // Gün gün grupla
            let days = Dictionary(grouping: list) { Calendar.current.startOfDay(for: $0.date.addingTimeInterval(-6 * 3600)) }
            let keys: [Date] = tab == 2 ? days.keys.sorted(by: >) : days.keys.sorted()
            ForEach(keys, id: \.self) { d in
                VStack(alignment: .leading, spacing: 10) {
                    Text(dayTitle(d).uppercased()).font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                    ForEach(days[d] ?? []) { r in card(r) }
                }
            }
        }
        .presentationDragIndicator(.visible)
        .sheet(item: $chatRes) { x in NoctSheetWrap { ReservationChatView(manager: manager, venueId: x.venueId, resId: x.resId, asVenue: true) } }
    }

    private func dayTitle(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return String(localized: "Tonight") }
        if cal.isDateInTomorrow(d) { return String(localized: "Tomorrow") }
        if cal.isDateInYesterday(d) { return String(localized: "Last night") }
        return d.formatted(.dateTime.weekday(.wide).day().month(.abbreviated))
    }

    private func stat(_ v: String, _ t: LocalizedStringKey, hot: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(v).font(.noct(24, .black, design: .rounded)).foregroundColor(hot ? .white : NoctTheme.text)
            Text(t).font(.caption2).bold().foregroundColor(hot ? .white.opacity(0.85) : NoctTheme.secondaryText).lineLimit(1)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(hot ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func card(_ r: NoctReservation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                VStack(spacing: 0) {
                    Text(r.date.formatted(date: .omitted, time: .shortened)).font(.noct(15, .heavy)).foregroundColor(.white)
                    Text("\(r.partySize)").font(.noct(20, .black, design: .rounded)).foregroundColor(.white)
                    Image(systemName: "person.2.fill").font(.system(size: 9)).foregroundColor(.white.opacity(0.8))
                }
                .frame(width: 62).padding(.vertical, 8)
                .background(r.status == "pending" ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.08)),
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text(r.contactName ?? r.username).font(.noct(16, .heavy)).foregroundColor(NoctTheme.text).lineLimit(1)
                        Spacer()
                        ReservationStatusPill(status: r.status, label: r.statusLabel)
                    }
                    Text("@\(r.username)").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    if let g = r.guestIds, !g.isEmpty { Label("+\(g.count) on Noct", systemImage: "person.2.fill").font(.caption2).foregroundColor(NoctTheme.secondaryText) }
                    if let et = r.eventTitle { Label(et, systemImage: "star.fill").font(.caption).bold().foregroundColor(TonightStyle.lilac).lineLimit(1) }
                    if !r.note.isEmpty { Text("“\(r.note)”").font(.caption).italic().foregroundColor(NoctTheme.secondaryText).lineLimit(3) }
                    if let n = r.ownerNote, !n.isEmpty { Text(n).font(.caption2).foregroundColor(.orange).lineLimit(2) }
                }
            }
            if let p = r.contactPhone, let url = URL(string: "tel:\(p)") {
                Link(destination: url) {
                    Label(p, systemImage: "phone.fill").font(.caption).bold().foregroundColor(.white)
                        .padding(.horizontal, 12).frame(height: 30).background(Color.white.opacity(0.1), in: Capsule())
                }
            }
            if r.status == "pending" && r.isUpcoming {
                HStack(spacing: 10) {
                    Button(action: { manager.respondToReservation(r, status: "declined") }) {
                        Text("Decline").font(.noct(14, .bold)).foregroundColor(.red)
                            .frame(maxWidth: .infinity).frame(height: 40).background(Color.red.opacity(0.12), in: Capsule())
                    }.buttonStyle(.plain)
                    Button(action: { manager.respondToReservation(r, status: "accepted"); HapticManager.shared.simpleSuccess() }) {
                        Text("Accept").font(.noct(14, .bold)).foregroundColor(.white)
                            .frame(maxWidth: .infinity).frame(height: 40).background(TonightStyle.grad, in: Capsule())
                    }.buttonStyle(.plain)
                }
            } else if r.status == "accepted" && r.isUpcoming {
                Button(action: { manager.respondToReservation(r, status: "cancelled") }) {
                    Text("Cancel booking").font(.caption).bold().foregroundColor(.red)
                }.buttonStyle(.plain)
            }
            // Misafirle mesajlaş: talep bir sohbet gibi açılır
            Button(action: { chatRes = NoctResRef(venueId: r.venueId, resId: r.id) }) {
                let unread = manager.resUnread(r, asVenue: true)
                HStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.bubble.right.fill").font(.system(size: 12, weight: .bold))
                        .foregroundColor(unread ? .white : TonightStyle.lilac)
                    Text(verbatim: r.lastMessageAt == nil ? String(localized: "Message the guest") : manager.resPreview(r, asVenue: true))
                        .font(.noct(13, unread ? .bold : .semibold)).foregroundColor(unread ? .white : NoctTheme.text).lineLimit(1)
                    Spacer(minLength: 4)
                    if unread { Circle().fill(Color.white).frame(width: 8, height: 8) }
                    Image(systemName: "chevron.right").font(.caption2).foregroundColor(unread ? .white : NoctTheme.secondaryText)
                }
                .padding(.horizontal, 12).frame(height: 38)
                .background(unread ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.06)), in: Capsule())
            }.buttonStyle(.plain)
        }
        .padding(12)
        .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}


// MARK: - MEKÂN SAYFASI: ÜST EYLEM ÇUBUĞU
struct VenueActionBar: View {
    @ObservedObject var manager: NoctManager
    let spot: NoctSpot
    let onPlan: () -> Void
    let onReserve: () -> Void
    @State private var checkInMessage: String?
    
    private var isOwner: Bool { manager.isStaff(spot) }
    @State private var showClaim = false
    private var amIHere: Bool { manager.currentVenueId == spot.id }
    private var distance: Double? {
        guard let l = manager.userLocation else { return nil }
        return l.distance(from: CLLocation(latitude: spot.lat, longitude: spot.lon))
    }
    private var canReserve: Bool { spot.details.acceptsReservations || spot.events.activeEvents.contains { $0.reservable == true } }
    
    private func actionButton(_ title: String, _ icon: String, filled: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 6) {
                Image(systemName: icon).font(.title3)
                Text(noctLoc(title)).font(.caption2).bold().lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 12)
            .background(filled ? NoctTheme.accent : NoctTheme.surface)
            .foregroundColor(filled ? .white : NoctTheme.text)
            .cornerRadius(14)
        }.buttonStyle(.plain)
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            mainBar
            if spot.isPublic {
                Label("Public place · events are added by organizers and artists", systemImage: "building.columns.fill")
                    .font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
            if !manager.isGuest && !isOwner {
                Button(action: { showClaim = true }) {
                    Text(spot.isManaged ? "Work here? Ask for access" : (spot.isPublic ? "Do you run this place? Apply to manage it" : "Do you run this place? Claim it"))
                        .font(.caption2).underline().foregroundColor(NoctTheme.secondaryText)
                }.buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $showClaim) { NoctSheetWrap { ClaimVenueSheet(manager: manager, preset: spot) } }
    }
    
    private var mainBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isOwner {
                Label("You're on this venue's team (\(manager.myRole(in: spot.id)?.title ?? "Staff")) · \(spot.followerCount) followers", systemImage: "building.2.fill")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText)
            } else {
                HStack(spacing: 10) {
                    let following = manager.isFollowing(spot.id)
                    actionButton(following ? "Following" : "Follow", following ? "heart.fill" : "heart", filled: !following) {
                        manager.toggleFollow(spot.id)
                        HapticManager.shared.lightImpact()
                    }
                    actionButton("Plan", "calendar.badge.plus", filled: false, onPlan)
                    if canReserve { actionButton("Reserve", "fork.knife", filled: false, onReserve) }
                    if amIHere {
                        actionButton("You're here", "checkmark.circle.fill", filled: false) {}
                    } else if let d = distance, d < 150 {
                        actionButton("Check in", "mappin.and.ellipse", filled: false) {
                            checkInMessage = manager.manualCheckIn(spot)
                            HapticManager.shared.simpleSuccess()
                        }
                    }
                }
                HStack(spacing: 10) {
                    if spot.followerCount > 0 {
                        Text("\(spot.followerCount) followers").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                    }
                    if let m = checkInMessage { Text(m).font(.caption2).bold().foregroundColor(NoctTheme.accent) }
                }
            }
        }
    }
}

// MARK: - İŞLETME: DETAYLI İSTATİSTİK
struct VenueInsightsView: View {
    @ObservedObject var manager: NoctManager
    let venueId: String
    let venueName: String
    let hours: [String: Int]
    @Environment(\.dismiss) private var dismiss
    @State private var stats: [VenueStatDay] = []
    @State private var range = 7
    @State private var loaded = false
    
    private func dayKeys(_ count: Int, offset: Int) -> [String] {
        (0..<count).map { noctDayKey(Date().addingTimeInterval(-Double($0 + offset) * 86400)) }
    }
    private func total(_ kp: KeyPath<VenueStatDay, Int>, offset: Int) -> Int {
        let keys = Set(dayKeys(range, offset: offset))
        return stats.filter { keys.contains($0.day) }.reduce(0) { $0 + $1[keyPath: kp] }
    }
    private func change(_ kp: KeyPath<VenueStatDay, Int>) -> String? {
        let now = total(kp, offset: 0), before = total(kp, offset: range)
        guard before > 0 else { return now > 0 ? "New" : nil }
        let pct = Int((Double(now - before) / Double(before) * 100).rounded())
        return pct >= 0 ? "▲ \(pct)%" : "▼ \(-pct)%"
    }
    
    private func metric(_ title: String, _ icon: String, _ kp: KeyPath<VenueStatDay, Int>, _ explain: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: icon).foregroundColor(NoctTheme.accent)
                Spacer()
                if let c = change(kp) {
                    Text(c).font(.caption2).bold().foregroundColor(c.hasPrefix("▼") ? .red : .green)
                }
            }
            Text("\(total(kp, offset: 0))").font(.title).bold().foregroundColor(NoctTheme.text)
            Text(noctLoc(title)).font(.caption).bold().foregroundColor(NoctTheme.text)
            Text(noctLoc(explain)).font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding()
        .background(NoctTheme.surface).cornerRadius(14)
    }
    
    private var dailyViews: [(String, Int)] {
        dayKeys(range, offset: 0).reversed().map { key in (key, stats.first(where: { $0.day == key })?.views ?? 0) }
    }
    
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Picker("", selection: $range) {
                        Text("Last 7 days").tag(7)
                        Text("Last 30 days").tag(30)
                    }.pickerStyle(.segmented)
                    
                    if !loaded {
                        ProgressView().frame(maxWidth: .infinity).padding()
                    } else {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                            metric("Profile views", "eye.fill", \.views, "People who opened your venue page")
                            metric("Check-ins", "mappin.and.ellipse", \.checkIns, "Visits confirmed at your venue")
                            metric("Ticket clicks", "ticket.fill", \.ticketClicks, "Taps on Get tickets")
                            metric("Reservation requests", "fork.knife", \.reservations, "Table and event requests")
                            metric("New followers", "heart.fill", \.follows, "People who started following you")
                            metric("Unfollows", "heart.slash", \.unfollows, "People who stopped following")
                        }
                        Text("Arrows compare with the previous \(range) days.").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                        
                        Text("DAILY PROFILE VIEWS").font(.caption).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
                        let maxV = max(1, dailyViews.map { $0.1 }.max() ?? 1)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .bottom, spacing: range == 7 ? 10 : 3) {
                                ForEach(Array(dailyViews.enumerated()), id: \.offset) { _, item in
                                    RoundedRectangle(cornerRadius: 3)
                                        .fill(item.1 == maxV && item.1 > 0 ? NoctTheme.accent : NoctTheme.accent.opacity(0.4))
                                        .frame(height: max(3, CGFloat(item.1) / CGFloat(maxV) * 100))
                                        .frame(maxWidth: .infinity)
                                }
                            }.frame(height: 110, alignment: .bottom)
                            HStack {
                                Text(range == 7 ? "7 days ago" : "30 days ago")
                                Spacer()
                                Text("Today")
                            }.font(.caption2).foregroundColor(NoctTheme.secondaryText)
                        }
                        .padding().background(NoctTheme.surface).cornerRadius(14)
                        
                        Text("PEAK CHECK-IN HOURS (ALL TIME)").font(.caption).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
                        PeakHoursView(hours: hours).padding().background(NoctTheme.surface).cornerRadius(14)
                        
                        Text("When a guest with Noct open stays at your venue for a few minutes, Noct asks if they're here. It only counts once they confirm, or tap Check in on your page.")
                            .font(.caption2).foregroundColor(NoctTheme.secondaryText)
                    }
                }.padding()
            }
            .background(NoctTheme.bg)
            .navigationTitle(venueName)
            .navigationBarTitleDisplayMode(.inline)
            .task {
                stats = await manager.fetchVenueStats(venueId)
                loaded = true
            }
        }
    }
}


// MARK: - AYARLAR: KİŞİSEL BİLGİLER (GİZLİ)
struct PersonalInfoView: View {
    @ObservedObject var manager: NoctManager
    @State private var name = ""
    @State private var phone = ""
    @State private var birth: Date?
    @State private var saving = false
    @State private var message: String?
    @State private var saved = false
    @State private var legal: LegalKind?

    private var canSave: Bool {
        let n = name.trimmingCharacters(in: .whitespaces), p = phone.trimmingCharacters(in: .whitespaces)
        return !saving && (n.isEmpty || n.count >= 2) && (p.isEmpty || noctPhoneLooksValid(p))
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Personal info").font(.noct(28, .black)).foregroundColor(NoctTheme.text)
                    Text("What Noct knows about you, who can see it, and why we ask.").font(.subheadline).foregroundColor(NoctTheme.secondaryText)
                }.padding(.top, 8)

                // Kayıtta alınanlar (değiştirilemez)
                NoctListSection(title: "FROM SIGN-UP", footer: "Only you see your email and birth date. Birth date is used once, to check the age limit. Tap your username to change it.") {
                    infoRow("envelope.fill", .blue, "Email", manager.accountEmail, lock: true)
                    NoctRowDivider(inset: 56)
                    infoRow("gift.fill", .pink, "Birth date", birth?.formatted(date: .long, time: .omitted) ?? "-", lock: true)
                    NoctRowDivider(inset: 56)
                    NavigationLink(destination: UsernameChangeView(manager: manager)) {
                        HStack(spacing: 0) {
                            infoRow("at", .purple, "Username", "@\(manager.currentUser?.username ?? "")", lock: false)
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText).padding(.trailing, 14)
                        }
                    }.buttonStyle(.plain)
                    // Şifre: sadece e-posta ile giriş yapan hesaplarda (Apple / Google hesaplarında şifre yok)
                    if manager.hasPasswordLogin {
                        NoctRowDivider(inset: 56)
                        NavigationLink(destination: PasswordChangeView(manager: manager)) {
                            HStack(spacing: 0) {
                                infoRow("key.fill", .orange, "Password", String(localized: "Change"), lock: false)
                                Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText).padding(.trailing, 14)
                            }
                        }.buttonStyle(.plain)
                    }
                }

                // Sonradan eklenen: ad soyad ve telefon
                VStack(alignment: .leading, spacing: 10) {
                    Text("NAME AND PHONE").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                    NoctField(prompt: "Name and surname", text: $name, icon: "person.fill").textContentType(.name)
                    NoctPhoneField(phone: $phone)
                    if !phone.isEmpty && !noctPhoneLooksValid(phone) {
                        Text("Enter a valid phone number").font(.caption).foregroundColor(.red).padding(.horizontal, 4)
                    }
                    Label("Friends who have your number in their contacts can find you on Noct. It's matched as a scrambled code; your number is never shown to anyone.", systemImage: "person.2.fill")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
                    Label("For reservations, your name and phone are shared only with the venue you book, so they can confirm it.", systemImage: "fork.knife")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4).fixedSize(horizontal: false, vertical: true)
                    Text("Both are optional and private. You can turn off being found by contacts in Settings → Privacy.")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                    if let m = message { Text(m).font(.caption).bold().foregroundColor(saved ? .green : .red).padding(.horizontal, 4) }
                    Button(action: save) {
                        HStack(spacing: 8) {
                            if saving { ProgressView().tint(.white) }
                            Text("Save").font(.noct(16, .heavy))
                        }
                        .foregroundColor(.white).frame(maxWidth: .infinity).frame(height: 50)
                        .background(canSave ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Capsule())
                    }.buttonStyle(.plain).disabled(!canSave)
                }

                // Kim ne görür
                NoctListSection(title: "WHO SEES WHAT") {
                    seeRow("eye.fill", "Everyone", "Username, profile photo, bio, interests, level.")
                    NoctRowDivider(inset: 56)
                    seeRow("person.2.fill", "Friends", "Online status, the venue you're at, your plans. You can turn these off in Settings → Privacy.")
                    NoctRowDivider(inset: 56)
                    seeRow("building.2.fill", "A venue you book", "Name and phone, only for that reservation.")
                    NoctRowDivider(inset: 56)
                    seeRow("person.crop.circle.badge.checkmark", "People with your number", "They can find you from their contacts. They don't see your number.")
                    NoctRowDivider(inset: 56)
                    seeRow("lock.fill", "Only you", "Email, birth date, gender, phone, contacts. Contacts are matched on Noct's server using scrambled codes; your contact list is never uploaded.")
                }
                Button(action: { legal = .privacy }) {
                    Label("Read the full privacy policy", systemImage: "lock.shield.fill").font(.noct(14, .bold)).foregroundColor(TonightStyle.lilac)
                        .frame(maxWidth: .infinity).frame(height: 44).background(Color.white.opacity(0.06), in: Capsule())
                }.buttonStyle(.plain)
                Text("You can delete your account and all of this in Settings at any time.").font(.caption2).foregroundColor(NoctTheme.secondaryText).frame(maxWidth: .infinity)
            }
            .padding(.horizontal).padding(.bottom, 40)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .sheet(item: $legal) { it in NoctSheetWrap { LegalView(kind: it) } }
        .task {
            let s = await manager.loadSavedContact()
            name = s.name; phone = s.phone
            birth = await manager.loadPrivateBirthDate()
        }
    }

    private func save() {
        saving = true
        Task {
            let err = await manager.savePersonal(name: name, phone: phone)
            saved = err == nil
            message = err ?? String(localized: "Saved.")
            saving = false
            if saved { HapticManager.shared.simpleSuccess() }
        }
    }

    private func infoRow(_ icon: String, _ tint: Color, _ title: LocalizedStringKey, _ value: String, lock: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .semibold)).foregroundColor(.white)
                .frame(width: 30, height: 30).background(tint.gradient, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption).foregroundColor(NoctTheme.secondaryText)
                Text(value).font(.noct(15, .semibold)).foregroundColor(NoctTheme.text).lineLimit(1)
            }
            Spacer()
            if lock { Image(systemName: "lock.fill").font(.caption2).foregroundColor(NoctTheme.secondaryText) }
        }.padding(.horizontal, 12).padding(.vertical, 10)
    }
    private func seeRow(_ icon: String, _ who: LocalizedStringKey, _ what: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                .frame(width: 30, height: 30).background(Color.white.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(who).font(.noct(14, .bold)).foregroundColor(NoctTheme.text)
                Text(what).font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.padding(.horizontal, 12).padding(.vertical, 10)
    }
}

// MARK: - PROFİL: SEVİYE İLERLEMESİ
struct LevelProgressCard: View {
    let score: Int
    var body: some View {
        let r = NoctLevels.range(for: score)
        let lower = r.0
        let next = r.1
        let fraction = next.map { Double(score - lower) / Double($0 - lower) } ?? 1
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(NoctTheme.getRankName(score: score)).font(.noct(22, .regular))
                Spacer()
                if let n = next {
                    Text("\(n - score) pts to \(NoctTheme.getRankName(score: n))").font(.caption).foregroundColor(NoctTheme.secondaryText)
                } else {
                    Text("Max level").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                }
            }
            ProgressView(value: min(max(fraction, 0), 1)).tint(NoctTheme.accent)
            Text("Earn points by checking in, adding photos and completing your profile.")
                .font(.caption2).foregroundColor(NoctTheme.secondaryText)
        }
        .padding().background(NoctTheme.surface).cornerRadius(14)
    }
}

// MARK: - PROFİL: BU GECE DURUMU
struct TonightStatusPicker: View {
    @ObservedObject var manager: NoctManager
    /// "Plan kur": müsait arkadaşlar davetli olarak plan ekranı açılır
    var onPlan: (([String]) -> Void)? = nil

    /// Bu gece dışarı çıkacak ya da plana açık arkadaşlar (önce plana açık olanlar)
    private var available: [User] {
        manager.friends.filter { $0.activeTonightOption == .out || $0.activeTonightOption == .plans }
            .sorted { ($0.activeTonightOption == .plans ? 0 : 1) < ($1.activeTonightOption == .plans ? 0 : 1) }
    }

    private func icon(_ o: TonightOption) -> String {
        switch o { case .out: return "flame.fill"; case .plans: return "sparkles"; case .chill: return "sofa.fill" }
    }
    private func title(_ o: TonightOption) -> LocalizedStringKey {
        switch o { case .out: return "Going out"; case .plans: return "Open to plans"; case .chill: return "Staying in" }
    }

    var body: some View {
        let current = manager.currentUser?.activeTonightOption
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("TONIGHT I'M").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                Spacer()
                Text("Friends see it until 6 AM").font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
            HStack(spacing: 8) {
                ForEach(TonightOption.allCases) { opt in
                    let on = current == opt
                    Button(action: {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { manager.setTonightStatus(on ? nil : opt) }
                        HapticManager.shared.lightImpact()
                    }) {
                        VStack(spacing: 7) {
                            Image(systemName: icon(opt)).font(.system(size: 18, weight: .semibold))
                                .foregroundColor(on ? .white : NoctTheme.secondaryText)
                                .frame(width: 38, height: 38)
                                .background(on ? AnyShapeStyle(Color.white.opacity(0.18)) : AnyShapeStyle(Color.white.opacity(0.06)), in: Circle())
                            Text(title(opt)).font(.noct(12, .bold)).lineLimit(1).minimumScaleFactor(0.8)
                                .foregroundColor(on ? .white : NoctTheme.text)
                        }
                        .frame(maxWidth: .infinity).padding(.vertical, 12)
                        .background(on ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface),
                                    in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .scaleEffect(on ? 1.02 : 1)
                    }.buttonStyle(.plain)
                }
            }
            availableRow(current)
        }
    }

    /// Müsait arkadaşlar → tek dokunuşla plan
    @ViewBuilder private func availableRow(_ current: TonightOption?) -> some View {
        let list = available
        if !list.isEmpty {
            HStack(spacing: 10) {
                HStack(spacing: -10) {
                    ForEach(list.prefix(4)) { u in
                        ProfileCircle(imgBase64: u.profileImgBase64, size: 32, fallbackIcon: "person.fill")
                            .overlay(Circle().stroke(NoctTheme.surface, lineWidth: 2))
                            .overlay(alignment: .bottomTrailing) {
                                Text(u.activeTonightOption == .plans ? "✨" : "🔥").font(.noct(10, .regular))
                            }
                    }
                }
                VStack(alignment: .leading, spacing: 1) {
                    let names = list.prefix(2).map(\.username).joined(separator: ", ")
                    let more = list.count - min(2, list.count)
                    Text(more > 0 ? String(localized: "\(names) +\(more)") : names)
                        .font(.noct(13, .bold)).foregroundColor(NoctTheme.text).lineLimit(1)
                    Text("Free tonight").font(.caption2).foregroundColor(TonightStyle.lilac)
                }
                Spacer(minLength: 4)
                if let p = onPlan {
                    Button(action: { p(list.map(\.id)) }) {
                        Text("Make a plan").font(.caption).bold().foregroundColor(.white)
                            .padding(.horizontal, 14).frame(height: 32).background(TonightStyle.grad, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        } else if current == .out || current == .plans {
            Text("Your friends now see you're free tonight. When they are too, they'll show up here.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText)
        } else if current == .chill {
            Text("Friends see you're staying in tonight.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText)
        }
    }
}

// MARK: - PROFİL: GÖREVLER (adım adım profil tamamlama)
struct ProfileQuestsCard: View {
    @ObservedObject var manager: NoctManager
    let onEdit: () -> Void
    let onPersonalInfo: () -> Void
    let onFindFriends: () -> Void
    @State private var expanded = true
    
    private struct Quest: Identifiable {
        let id: String
        let title: String
        let detail: String
        let points: Int
        let done: Bool
        let action: (() -> Void)?
    }
    
    private var quests: [Quest] {
        guard let me = manager.currentUser else { return [] }
        return [
            Quest(id: "q_photo", title: "Add a profile photo", detail: "Tap the camera on your photo", points: 25, done: !me.profileImgBase64.isEmpty, action: nil),
            Quest(id: "q_bio", title: "Write a short bio", detail: "Tell people about your nights", points: 25, done: !(me.bio ?? "").isEmpty, action: onEdit),
            Quest(id: "q_interests", title: "Pick 3 interests", detail: "Music, places, vibes", points: 25, done: (me.interests ?? []).count >= 3, action: onEdit),
            Quest(id: "q_contact", title: "Add your name and phone", detail: "Friends can find you. Used for reservations. Private.", points: 50, done: manager.hasContactInfo, action: onPersonalInfo),
            Quest(id: "q_email", title: "Verify your email", detail: "Check your inbox (and spam)", points: 25, done: manager.emailVerified, action: nil),
            Quest(id: "q_gallery", title: "Add 3 photos", detail: "Show your style", points: 50, done: manager.myPhotos.count >= 3, action: nil),
            Quest(id: "q_friend", title: "Add your first friend", detail: "Find them by username", points: 50, done: !me.friends.isEmpty, action: onFindFriends),
            Quest(id: "q_checkin", title: "Check in somewhere", detail: "Visit a venue on Noct", points: 50, done: (me.checkInCount ?? 0) >= 1, action: nil)
        ]
    }
    private var claimed: Set<String> { Set(manager.currentUser?.rewardsClaimed ?? []) }
    
    var body: some View {
        let list = quests
        let done = list.filter { $0.done }.count
        if done < list.count {
            VStack(alignment: .leading, spacing: 12) {
                Button(action: { withAnimation(.spring(response: 0.3)) { expanded.toggle() } }) {
                    HStack(spacing: 8) {
                        Text("COMPLETE YOUR PROFILE").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText)
                        Spacer()
                        Text(verbatim: "\(done)/\(list.count)").font(.noct(13, .heavy, design: .rounded)).foregroundStyle(TonightStyle.grad)
                        Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption.bold()).foregroundColor(NoctTheme.secondaryText)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.08))
                        Capsule().fill(TonightStyle.grad).frame(width: max(8, g.size.width * CGFloat(done) / CGFloat(max(1, list.count))))
                    }
                }.frame(height: 6)
                if expanded {
                    VStack(spacing: 2) {
                        // Yapılmamışlar önce; yapılanlar kendiliğinden tiklenir
                        ForEach(list.filter { !$0.done } + list.filter { $0.done }) { q in
                            Button(action: { q.action?() }) {
                                HStack(spacing: 12) {
                                    Image(systemName: q.done ? "checkmark.circle.fill" : "circle")
                                        .font(.system(size: 20, weight: .semibold))
                                        .foregroundStyle(q.done ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText.opacity(0.6)))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(noctLoc(q.title)).font(.noct(14, .bold))
                                            .foregroundColor(q.done ? NoctTheme.secondaryText : NoctTheme.text)
                                            .strikethrough(q.done, color: NoctTheme.secondaryText)
                                        if !q.done {
                                            Text(noctLoc(q.detail)).font(.caption2).foregroundColor(NoctTheme.secondaryText)
                                        }
                                    }
                                    Spacer(minLength: 4)
                                    if !q.done && q.action != nil {
                                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundColor(TonightStyle.lilac)
                                    }
                                }
                                .padding(.vertical, 7).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .disabled(q.done || q.action == nil)
                        }
                    }
                }
            }
            .padding(14)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
    }
}

// MARK: - PROFİL: GECE ÖZETİ
struct NightsSummaryView: View {
    let user: User
    let spots: [NoctSpot]
    
    private func tile(_ value: String, _ title: String, _ icon: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: icon).foregroundColor(NoctTheme.accent)
            Text(value).font(.title3).bold().foregroundColor(NoctTheme.text).lineLimit(1).minimumScaleFactor(0.6)
            Text(title).font(.caption2).bold().foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.vertical, 12)
        .background(NoctTheme.surface).cornerRadius(14)
    }
    
    var body: some View {
        let favorite = user.favoriteVenueId.flatMap { id in spots.first(where: { $0.id == id }) }
        VStack(alignment: .leading, spacing: 10) {
            ProfileSectionTitle(text: "YOUR NIGHTS")
            HStack(spacing: 10) {
                tile("\(user.weekStreak)", user.weekStreak == 1 ? "WEEK STREAK" : "WEEKS STREAK", "bolt.fill")
                tile("\(user.nightsThisMonth)", "NIGHTS THIS MONTH", "moon.stars.fill")
                tile(favorite?.name ?? "—", "FAVORITE SPOT", "heart.fill")
            }
            if user.weekStreak > 0 {
                Text("Go out this week to keep your \(user.weekStreak)-week streak alive.")
                    .font(.caption2).foregroundColor(NoctTheme.secondaryText)
            } else {
                Text("Check in at a venue to start your streak.")
                    .font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
        }
    }
}


// MARK: - "DÜN GECE" KARTI (NoctNoct)
struct LastNightCard: View {
    @ObservedObject var manager: NoctManager
    let plan: NoctPlan
    
    private var others: [String] { plan.attendees.filter { $0 != manager.currentUser?.id } }
    private var withText: String {
        let names = others.map { manager.personInfo($0, in: plan).name }
        if names.isEmpty { return "a solo night" }
        if names.count <= 2 { return "with " + names.joined(separator: " & ") }
        return "with \(names[0]), \(names[1]) +\(names.count - 2)"
    }
    
    var body: some View {
        HStack(spacing: 14) {
            ZStack(alignment: .bottomTrailing) {
                ProfileCircle(imgBase64: manager.activeHotspots.first(where: { $0.id == plan.venueId })?.img ?? "", size: 54, fallbackIcon: "building.2.fill")
                Text("🌙").font(.title3).offset(x: 6, y: 6)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("LAST NIGHT").font(.caption2).bold().kerning(2).foregroundColor(.white.opacity(0.8))
                Text(plan.venueName).font(.headline).fontWeight(.black).foregroundColor(.white).lineLimit(1)
                Text(withText).font(.caption).foregroundColor(.white.opacity(0.9)).lineLimit(1)
            }
            Spacer()
            HStack(spacing: -10) {
                ForEach(Array(others.prefix(3)), id: \.self) { uid in
                    ProfileCircle(imgBase64: manager.personInfo(uid, in: plan).img, size: 30, fallbackIcon: "person.fill")
                        .overlay(Circle().stroke(Color.black.opacity(0.5), lineWidth: 1))
                }
            }
        }
        .padding()
        .background(LinearGradient(colors: [Color.indigo, NoctTheme.accent], startPoint: .topLeading, endPoint: .bottomTrailing))
        .cornerRadius(20)
    }
}

// MARK: - PROFİL: GECE ANILARI + GECE EKİBİ
struct NightMemoriesSection: View {
    @ObservedObject var manager: NoctManager
    let onOpen: (NoctPlan) -> Void
    
    private func dateText(_ d: Date) -> String {
        d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ProfileSectionTitle(text: "NIGHT MEMORIES").padding(.horizontal)
            if manager.pastPlans.isEmpty {
                Text("Plans you join become memories here: where you went and who you were with.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 12) {
                        ForEach(manager.pastPlans) { p in
                            Button(action: { onOpen(p) }) {
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(dateText(p.date)).font(.caption2).bold().foregroundColor(NoctTheme.accent)
                                    Text(p.venueName).font(.subheadline).fontWeight(.black).foregroundColor(NoctTheme.text).lineLimit(1)
                                    if let et = p.eventTitle {
                                        Text(et).font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                                    }
                                    HStack(spacing: -8) {
                                        ForEach(Array(p.attendees.prefix(5)), id: \.self) { uid in
                                            ProfileCircle(imgBase64: manager.personInfo(uid, in: p).img, size: 24, fallbackIcon: "person.fill")
                                                .overlay(Circle().stroke(NoctTheme.surface, lineWidth: 1.5))
                                        }
                                    }
                                    Text(p.attendees.count == 1 ? "Solo night" : "\(p.attendees.count) people")
                                        .font(.caption2).foregroundColor(NoctTheme.secondaryText)
                                }
                                .frame(width: 150, alignment: .leading).padding(12)
                                .background(NoctTheme.surface).cornerRadius(16)
                            }.buttonStyle(.plain)
                        }
                    }.padding(.horizontal)
                }
            }
            
            let crew = manager.nightCrew
            if !crew.isEmpty {
                ProfileSectionTitle(text: "YOUR NIGHT CREW").padding(.horizontal)
                VStack(spacing: 8) {
                    ForEach(Array(crew.prefix(3).enumerated()), id: \.element.id) { i, c in
                        HStack(spacing: 12) {
                            Text(["🥇", "🥈", "🥉"][i]).font(.title3)
                            ProfileCircle(imgBase64: c.user.profileImgBase64, size: 36, fallbackIcon: "person.fill")
                            Text(c.user.username).bold().foregroundColor(NoctTheme.text)
                            Spacer()
                            Text(c.nights == 1 ? String(localized: "1 night out") : String(localized: "\(c.nights) nights out")).font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                        .padding(10).background(NoctTheme.surface).cornerRadius(12)
                    }
                }.padding(.horizontal)
            }
        }
    }
}


// MARK: - ETKİNLİK AFİŞİ GÖRÜNÜMÜ
struct EventPosterView: View {
    enum Style { case card, full, thumb }
    let venueId: String
    let event: NoctEvent
    let style: Style
    @ObservedObject private var store = PosterStore.shared
    
    private var base64: String? { event.posterBase64 ?? store.images[event.id.uuidString] }
    
    var body: some View {
        Group {
            if let b64 = base64, let ui = NoctImageCache.shared.image(for: b64) {
                switch style {
                case .card:
                    Image(uiImage: ui).resizable().scaledToFill().frame(height: 120).clipped()
                case .full:
                    Image(uiImage: ui).resizable().scaledToFit().cornerRadius(15).shadow(color: NoctTheme.shadow, radius: 10)
                case .thumb:
                    Image(uiImage: ui).resizable().scaledToFill().frame(width: 46, height: 62).clipped().cornerRadius(8)
                }
            } else {
                switch style {
                case .card:
                    Rectangle().fill(NoctTheme.surface).frame(height: 120)
                        .overlay(Image(systemName: "calendar").font(.title2).foregroundColor(NoctTheme.secondaryText.opacity(0.4)))
                case .full:
                    EmptyView()
                case .thumb:
                    RoundedRectangle(cornerRadius: 8).fill(NoctTheme.secondaryBackground).frame(width: 46, height: 62)
                }
            }
        }
        .task(id: event.id) {
            if event.posterBase64 == nil && event.hasPoster == true {
                await store.load(venueId: venueId, eventId: event.id.uuidString)
            }
        }
    }
}


// MARK: - MEKÂN BAŞVURUSU (sahip / müdür / etkinlik müdürü / personel)
struct ClaimVenueSheet: View {
    @ObservedObject var manager: NoctManager
    var preset: NoctSpot? = nil
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var target: ClaimTarget?
    @State private var role: VenueRole = .owner
    @State private var resMode = "off"
    @State private var fullName = ""
    @State private var phone = ""
    @State private var note = ""
    @State private var error: String?
    @State private var sending = false
    @State private var sent = false
    @State private var docs: [ClaimDocument] = []
    
    private var noctMatches: [NoctSpot] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        return Array(manager.activeHotspots.filter { $0.name.localizedCaseInsensitiveContains(q) }.prefix(8))
    }
    
    var body: some View {
        NavigationStack {
            Group {
                if sent { doneView }
                else if let t = target { formView(t) }
                else { searchView }
            }
            .background(NoctTheme.bg)
            .navigationTitle(sent ? "" : "Manage a venue")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if target != nil && preset == nil && !sent {
                        Button("Back") { target = nil }.foregroundColor(NoctTheme.accent)
                    }
                }
            }
        }
        .task {
            if let p = preset, target == nil { target = manager.claimTarget(for: p) }
            let c = await manager.loadSavedContact()
            if fullName.isEmpty { fullName = c.name }
            if phone.isEmpty { phone = c.phone }
        }
    }
    
    // 1) Mekânı bul
    private var searchView: some View {
        List {
            Section {
                TextField("Search your venue…", text: $query)
                    .foregroundColor(NoctTheme.text)
                    .onChange(of: query) { _, n in if n.count >= 2 { manager.searchAppleMapsForNewVenue(query: n) } }
            } footer: {
                Text("Owners, managers, event managers and door staff can all manage a venue on Noct. Every request is reviewed by our team.")
                    .foregroundColor(NoctTheme.secondaryText)
            }.listRowBackground(NoctTheme.surface)
            
            if !noctMatches.isEmpty {
                Section(header: Text("ALREADY ON NOCT").foregroundColor(NoctTheme.secondaryText)) {
                    ForEach(noctMatches) { s in
                        Button(action: { target = manager.claimTarget(for: s) }) {
                            HStack(spacing: 12) {
                                ProfileCircle(imgBase64: s.img, size: 40, fallbackIcon: "building.2.fill")
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(s.name).bold().foregroundColor(NoctTheme.text)
                                    Text(s.isManaged ? "Has a team" : "No manager yet").font(.caption).foregroundColor(NoctTheme.secondaryText)
                                }
                            }
                        }
                    }
                }.listRowBackground(NoctTheme.surface)
            }
            if query.count >= 2 && !manager.appleMapsResults.isEmpty {
                Section(header: Text("FROM MAPS").foregroundColor(NoctTheme.secondaryText)) {
                    ForEach(manager.appleMapsResults, id: \.self) { item in
                        Button(action: { target = manager.claimTarget(for: item) }) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.name ?? "Venue").bold().foregroundColor(NoctTheme.text)
                                Text(item.placemark.title ?? "").font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(2)
                            }
                        }
                    }
                }.listRowBackground(NoctTheme.surface)
            }
        }
        .scrollContentBackground(.hidden)
    }
    
    // 2) Rol ve iletişim bilgisi
    private func formView(_ t: ClaimTarget) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.name).font(.title3).bold().foregroundColor(NoctTheme.text)
                    if !t.address.isEmpty { Text(t.address).font(.caption).foregroundColor(NoctTheme.secondaryText) }
                    if t.isManaged {
                        Label("This venue already has a team. You can also ask its manager to invite you from the app.", systemImage: "person.3.fill")
                            .font(.caption).foregroundColor(.orange).padding(.top, 4)
                    }
                }
            }.listRowBackground(NoctTheme.surface)
            
            Section(header: Text("WHAT'S YOUR ROLE?").foregroundColor(NoctTheme.secondaryText)) {
                ForEach(VenueRole.allCases) { r in
                    Button(action: { role = r }) {
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: r.icon).font(.title3).frame(width: 28)
                                .foregroundColor(role == r ? NoctTheme.accent : NoctTheme.secondaryText)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(r.title).bold().foregroundColor(NoctTheme.text)
                                Text(r.summary).font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Image(systemName: role == r ? "checkmark.circle.fill" : "circle")
                                .foregroundColor(role == r ? NoctTheme.accent : NoctTheme.secondaryText)
                        }.padding(.vertical, 4)
                    }.buttonStyle(.plain)
                }
            }.listRowBackground(NoctTheme.surface)
            
            // Sahip / müdür: mekân rezervasyonla mı çalışıyor (onaylanınca mekân sayfasına işlenir)
            if role == .owner || role == .manager {
                Section(header: Text("DO YOU TAKE RESERVATIONS?").foregroundColor(NoctTheme.secondaryText),
                        footer: Text("You can change this later in your venue settings.").foregroundColor(NoctTheme.secondaryText)) {
                    NoctReservationModePicker(mode: $resMode).padding(.vertical, 4)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
            }

            Section(header: Text("YOUR DETAILS").foregroundColor(NoctTheme.secondaryText),
                    footer: Text("Only our team sees these. We may call you to verify. They're also saved to your personal info.").foregroundColor(NoctTheme.secondaryText)) {
                TextField("Name and surname", text: $fullName).textContentType(.name).foregroundColor(NoctTheme.text)
                NoctPhoneField(phone: $phone)
                TextField("Anything that helps us verify (e.g. venue Instagram, your position)", text: $note, axis: .vertical)
                    .lineLimit(2...5).foregroundColor(NoctTheme.text)
            }.listRowBackground(NoctTheme.surface)
            
            Section(header: Text("DOCUMENTS").foregroundColor(NoctTheme.secondaryText)) {
                ClaimDocsPicker(manager: manager, docs: $docs).padding(.vertical, 6)
            }.listRowBackground(NoctTheme.surface)

            Section {
                if let e = error { Text(e).font(.caption).foregroundColor(.red) }
                Button(action: send) {
                    HStack { Spacer(); if sending { ProgressView() } else { Text(docs.isEmpty ? "Add a document to send" : "Send request").bold() }; Spacer() }
                }
                .disabled(sending || docs.isEmpty)
                .foregroundColor(.white)
                .listRowBackground(NoctTheme.accent)
            }
        }
        .scrollContentBackground(.hidden)
    }
    
    private var doneView: some View {
        VStack(spacing: 16) {
            Spacer()
            Image(systemName: "checkmark.seal.fill").font(.system(size: 64)).foregroundColor(NoctTheme.accent)
            Text("Request sent").font(.title2).bold().foregroundColor(NoctTheme.text)
            Text("We'll review it soon. You'll get a notification, and the result and the reason appear in Settings → Messages from Noct.")
                .font(.subheadline).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center).padding(.horizontal, 32)
            Spacer()
        }
        .frame(maxWidth: .infinity)
    }
    
    private func send() {
        guard let t = target else { return }
        error = nil; sending = true
        Task {
            let e = await manager.submitVenueClaim(target: t, role: role, fullName: fullName, phone: phone, note: note, docs: docs, reservationMode: resMode)
            sending = false
            if let e = e { error = e } else { withAnimation { sent = true }; HapticManager.shared.simpleSuccess() }
        }
    }
}

// MARK: - PROFİLDE: EKİP DAVETLERİ + BAŞVURU DURUMLARI
struct VenueRequestsCard: View {
    @ObservedObject var manager: NoctManager
    @State private var message: String?
    
    var body: some View {
        // Onaylanmış başvuru: mekân zaten profilimde görünüyorsa kart gereksiz, hiç gösterilmez.
        // Sonuçlanmış eski başvurular (3 günden eski) da gösterilmez.
        let owned = Set(manager.currentUser?.ownedBusinesses.map(\.id) ?? [])
        let claims = manager.myClaims.filter { c in
            if c.status == "pending" { return true }
            // Onaylanan başvuru hiç kart olarak gösterilmez: bildirim zaten geliyor, mekân da hesap değiştiricide görünüyor
            if c.status == "approved" { return false }
            if c.status == "approved" && owned.contains(c.venueId) { return false }
            return (c.reviewedAt ?? c.createdAt) > Date().addingTimeInterval(-3 * 86400)
        }
        if !manager.venueInvites.isEmpty || !claims.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                ProfileSectionTitle(text: "VENUE TEAM")
                if let m = message { Text(m).font(.caption).foregroundColor(.red) }
                ForEach(manager.venueInvites) { biz in
                    let role = manager.currentUser.flatMap { biz.invitedRole(of: $0.id) } ?? .staff
                    HStack(spacing: 12) {
                        ProfileCircle(imgBase64: biz.logoBase64, size: 44, fallbackIcon: "building.2.fill")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(biz.name).bold().foregroundColor(NoctTheme.text)
                            Text("Invited you as \(role.title)").font(.caption).foregroundColor(NoctTheme.secondaryText)
                        }
                        Spacer()
                        Button("Decline") { Task { message = await manager.declineTeamInvite(biz) } }
                            .font(.caption).foregroundColor(NoctTheme.secondaryText).buttonStyle(.borderless)
                        Button("Join") { Task { message = await manager.acceptTeamInvite(biz); if message == nil { HapticManager.shared.simpleSuccess() } } }
                            .font(.caption).bold().padding(.horizontal, 12).padding(.vertical, 6)
                            .background(NoctTheme.accent).foregroundColor(.white).cornerRadius(10).buttonStyle(.borderless)
                    }
                    .padding().background(NoctTheme.surface).cornerRadius(12)
                }
                ForEach(claims) { c in
                    HStack(spacing: 12) {
                        Image(systemName: c.status == "approved" ? "checkmark.seal.fill" : (c.status == "rejected" ? "xmark.seal.fill" : "hourglass"))
                            .font(.title3)
                            .foregroundColor(c.status == "approved" ? .green : (c.status == "rejected" ? .red : .orange))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.venueName).bold().foregroundColor(NoctTheme.text)
                            Text(statusText(c)).font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer()
                        Button(action: { HapticManager.shared.lightImpact(); withAnimation { manager.deleteClaim(c) } }) {
                            Text(c.status == "pending" ? "Withdraw" : "OK").font(.noct(13, .bold)).foregroundColor(.white)
                                .padding(.horizontal, 14).frame(height: 34)
                                .background(c.status == "pending" ? AnyShapeStyle(Color.white.opacity(0.12)) : AnyShapeStyle(TonightStyle.grad), in: Capsule())
                                .contentShape(Capsule())
                        }.buttonStyle(.plain)
                    }
                    .padding().background(NoctTheme.surface).cornerRadius(12)
                }
            }
            .padding(.horizontal)
        }
    }
    
    private func statusText(_ c: VenueClaim) -> String {
        switch c.status {
        case "approved": return String(localized: "Approved · you're the \(c.roleValue.title). Find it at the top of your profile.")
        case "rejected": return (c.adminNote ?? "").isEmpty ? String(localized: "Not approved") : String(localized: "Not approved · \(c.adminNote ?? "")")
        default: return String(localized: "\(c.roleValue.title) request · waiting for review")
        }
    }
}

// MARK: - EKİP YÖNETİMİ
struct TeamSheet: View {
    @ObservedObject var manager: NoctManager
    let bizId: String
    @Environment(\.dismiss) private var dismiss
    @State private var people: [String: User] = [:]
    @State private var inviteName = ""
    @State private var inviteRole: VenueRole = .staff
    @State private var message: String?
    @State private var isError = false
    @State private var confirmLeave = false
    @State private var removeTarget: String?
    
    private var biz: BusinessProfile? { manager.currentUser?.ownedBusinesses.first(where: { $0.id == bizId }) }
    private var myRole: VenueRole { manager.myRole(in: bizId) ?? .staff }
    private var myId: String { manager.currentUser?.id ?? "" }
    
    private func name(_ uid: String) -> String { people[uid].map { "@\($0.username)" } ?? "…" }
    
    var body: some View {
        NoctPage(title: "Team", subtitle: biz.map { String(localized: "\($0.name) · \(1 + $0.team.count) people") }, onClose: { dismiss() }) {
            if let b = biz {
                if let m = message {
                    Text(m).font(.caption).foregroundColor(isError ? .red : .green)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background((isError ? Color.red : Color.green).opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                NoctListSection(title: "TEAM", trailing: "\((b.ownerId.isEmpty ? 0 : 1) + b.team.count)") {
                    if !b.ownerId.isEmpty { row(uid: b.ownerId, role: .owner, b: b) }
                    ForEach(b.team.keys.sorted { (b.role(of: $0)?.rank ?? 0) > (b.role(of: $1)?.rank ?? 0) }, id: \.self) { uid in
                        if let r = b.role(of: uid) { NoctRowDivider(); row(uid: uid, role: r, b: b) }
                    }
                }
                if !b.teamInvites.isEmpty {
                    NoctListSection(title: "INVITED", trailing: "\(b.teamInvites.count)") {
                        ForEach(Array(b.teamInvites.keys.sorted().enumerated()), id: \.element) { i, uid in
                            if i > 0 { NoctRowDivider() }
                            let r = b.invitedRole(of: uid) ?? .staff
                            HStack(spacing: 12) {
                                ProfileCircle(imgBase64: people[uid]?.profileImgBase64 ?? "", size: 44, fallbackIcon: "person.fill").opacity(0.6)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(name(uid)).font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                                    Text("\(r.title) · waiting to accept").font(.caption).foregroundColor(NoctTheme.secondaryText)
                                }
                                Spacer()
                                if myRole.assignableRoles.contains(r) {
                                    Button(action: { Task { show(await manager.cancelTeamInvite(bizId: bizId, uid: uid), ok: String(localized: "Invite cancelled.")) } }) {
                                        Text("Cancel").font(.caption).bold().foregroundColor(.red)
                                            .padding(.horizontal, 12).frame(height: 28).background(Color.red.opacity(0.12), in: Capsule())
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.horizontal, 12).padding(.vertical, 10)
                        }
                    }
                }
                if myRole.canManageTeam {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("ADD SOMEONE").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                        NoctUserPicker(text: $inviteName, prompt: "username")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(myRole.assignableRoles) { r in
                                    Button(action: { inviteRole = r }) {
                                        Label(r.title, systemImage: r.icon).font(.noct(13, .semibold)).foregroundColor(.white)
                                            .padding(.horizontal, 14).frame(height: 34)
                                            .background(inviteRole == r ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: Capsule())
                                    }.buttonStyle(.plain)
                                }
                            }.padding(.vertical, 2)
                        }
                        Text(inviteRole.summary).font(.caption).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                        Button(action: {
                            Task {
                                let e = await manager.inviteTeamMember(bizId: bizId, username: inviteName, role: inviteRole)
                                show(e, ok: String(localized: "Invite sent. They'll see it on their profile."))
                                if e == nil { inviteName = "" }
                            }
                        }) {
                            Label("Send invite", systemImage: "paperplane.fill").font(.noct(15, .bold)).foregroundColor(.white)
                                .frame(maxWidth: .infinity).frame(height: 46)
                                .background(inviteName.trimmingCharacters(in: .whitespaces).isEmpty ? AnyShapeStyle(Color.white.opacity(0.1)) : AnyShapeStyle(TonightStyle.grad), in: Capsule())
                        }.buttonStyle(.plain).disabled(inviteName.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                NoctListSection(title: "WHO CAN DO WHAT") {
                    ForEach(Array(VenueRole.allCases.enumerated()), id: \.element.id) { i, r in
                        if i > 0 { NoctRowDivider(inset: 52) }
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: r.icon).font(.system(size: 13, weight: .bold)).foregroundColor(.white)
                                .frame(width: 28, height: 28).background(Color.white.opacity(0.1), in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(r.title).font(.noct(14, .bold)).foregroundColor(NoctTheme.text)
                                Text(r.summary).font(.caption).foregroundColor(NoctTheme.secondaryText).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 0)
                        }.padding(.horizontal, 12).padding(.vertical, 10)
                    }
                }
                if !b.isMainOwner(myId) {
                    Button(action: { confirmLeave = true }) {
                        Text("Leave this venue").font(.noct(14, .bold)).foregroundColor(.red)
                            .frame(maxWidth: .infinity).frame(height: 44).background(Color.red.opacity(0.1), in: Capsule())
                    }.buttonStyle(.plain)
                }
            } else {
                NoctListSection { NoctEmptyState(icon: "person.2.slash", title: "You're no longer on this team") }
            }
        }
        .presentationDragIndicator(.visible)
        .task(id: idsKey) { await loadPeople() }
        .onAppear { if let first = myRole.assignableRoles.last { inviteRole = first } }
        .confirmationDialog("Leave this venue?", isPresented: $confirmLeave, titleVisibility: .visible) {
            Button("Leave", role: .destructive) {
                Task {
                    let e = await manager.leaveVenue(bizId: bizId)
                    if e == nil { dismiss() } else { show(e, ok: "") }
                }
            }
        } message: { Text("You'll lose access to this venue until someone invites you again.") }
        .confirmationDialog("Remove from team?", isPresented: Binding(get: { removeTarget != nil }, set: { if !$0 { removeTarget = nil } }), titleVisibility: .visible, presenting: removeTarget) { uid in
            Button("Remove \(name(uid))", role: .destructive) { Task { show(await manager.removeTeamMember(bizId: bizId, uid: uid), ok: String(localized: "Removed.")) } }
        }
    }

    private var idsKey: String {
        guard let b = biz else { return "" }
        return ([b.ownerId] + b.team.keys.sorted() + b.teamInvites.keys.sorted()).joined(separator: ",")
    }
    
    @MainActor private func loadPeople() async {
        guard let b = biz else { return }
        let ids = [b.ownerId] + Array(b.team.keys) + Array(b.teamInvites.keys)
        let missing = ids.filter { !$0.isEmpty && people[$0] == nil }
        if missing.isEmpty { return }
        let fetched = await manager.fetchUsers(missing)
        people.merge(fetched) { _, new in new }
    }
    
    private func show(_ error: String?, ok: String) {
        isError = error != nil
        message = error ?? (ok.isEmpty ? nil : ok)
    }
    
    @ViewBuilder
    private func row(uid: String, role: VenueRole, b: BusinessProfile) -> some View {
        let canEdit = b.canEditMember(uid, by: myId)
        HStack(spacing: 12) {
            ProfileCircle(imgBase64: people[uid]?.profileImgBase64 ?? "", size: 44, fallbackIcon: "person.fill")
            VStack(alignment: .leading, spacing: 2) {
                Text(name(uid) + (uid == myId ? String(localized: " (you)") : "")).font(.noct(15, .bold)).foregroundColor(NoctTheme.text)
                Label(b.isMainOwner(uid) ? "Main owner" : role.title, systemImage: role.icon).font(.caption).foregroundColor(role == .owner ? NoctTheme.accent : NoctTheme.secondaryText)
            }
            Spacer()
            if canEdit {
                Menu {
                    ForEach(myRole.assignableRoles.filter { $0 != role }) { r in
                        Button("Make \(r.title)") { Task { show(await manager.changeTeamRole(bizId: bizId, uid: uid, to: r), ok: "Role updated.") } }
                    }
                    Button("Remove from team", role: .destructive) { removeTarget = uid }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold)).foregroundColor(NoctTheme.text)
                        .frame(width: 32, height: 32).background(Color.white.opacity(0.08), in: Circle())
                }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
    }
}

// MARK: - ASKIYA ALINMIŞ HESAP
struct SuspendedView: View {
    @ObservedObject var manager: NoctManager
    var body: some View {
        ZStack {
            NoctTheme.bg.ignoresSafeArea()
            VStack(spacing: 16) {
                Image(systemName: "hand.raised.slash.fill").font(.system(size: 56)).foregroundColor(.red)
                Text("Account suspended").font(.title2).bold().foregroundColor(NoctTheme.text)
                Text(manager.banReason.isEmpty ? String(localized: "Your account was suspended for breaking our community rules.") : manager.banReason)
                    .font(.subheadline).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center).padding(.horizontal, 32)
                Text("If you think this is a mistake, contact us.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                Button(action: { manager.logout() }) {
                    Text("Log out").bold().padding(.horizontal, 32).padding(.vertical, 12)
                        .background(NoctTheme.surface).foregroundColor(NoctTheme.text).cornerRadius(14)
                }.padding(.top, 8)
            }
        }
    }
}

// MARK: - ADMIN PANELİ
struct AdminPanelView: View {
    @ObservedObject var manager: NoctManager
    @State private var tab = 0
    @State private var reqTab = 0
    @State private var loading = false
    @State private var message: String?
    @State private var rejectTarget: VenueClaim?
    @State private var rejectArtist: CreatorClaim?
    @State private var rejectReason = ""
    @State private var banTarget: NoctReport?
    @State private var banReason = ""
    @State private var people: [String: User] = [:]
    @State private var profileUser: User?
    @State private var featureKind: Int?
    @State private var featTab = 0
    @State private var showPublicGigs = false
    @State private var showAddPublic = false
    @Environment(\.openURL) private var openURL

    private var featuredVenues: [NoctSpot] { manager.activeHotspots.filter { $0.isFeaturedVenue }.sorted { ($0.featuredUntil ?? .distantPast) < ($1.featuredUntil ?? .distantPast) } }
    private var featuredArtists: [NoctCreator] { manager.creators.filter { $0.isFeatured }.sorted { ($0.featuredUntil ?? .distantPast) < ($1.featuredUntil ?? .distantPast) } }
    private var requestCount: Int { manager.adminClaims.count + manager.adminCreatorClaims.count }
    private var featuredCount: Int { manager.featuredItems.count + featuredVenues.count + featuredArtists.count }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Image(systemName: "shield.lefthalf.filled").foregroundStyle(TonightStyle.grad)
                        Text("Admin").font(.noct(30, .black)).foregroundColor(NoctTheme.text)
                    }
                    Text("Only accounts in the admin list can open this. Every action here is also checked by the server.")
                        .font(.caption).foregroundColor(NoctTheme.secondaryText)
                }.padding(.top, 8)

                // Özet
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                    tile("Applications", "\(requestCount)", "person.badge.clock.fill", hot: requestCount > 0) { tab = 0 }
                    tile("Open reports", "\(manager.adminReports.count)", "exclamationmark.bubble.fill", hot: !manager.adminReports.isEmpty) { tab = 1 }
                    tile("Featured now", "\(featuredCount)", "sparkles", hot: false) { tab = 2 }
                    tile("Suspended", "\(manager.adminBanned.count)", "hand.raised.fill", hot: false) { tab = 3 }
                }

                NoctPillPicker(options: ["Requests", "Reports", "Featured", "More"], selection: $tab)

                if let m = message {
                    Text(m).font(.caption).foregroundColor(.orange)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                if loading { ProgressView().frame(maxWidth: .infinity) }

                switch tab {
                case 0: requests
                case 1: reports
                case 2: featured
                default: accounts; tools
                }
            }
            .padding(.horizontal).padding(.bottom, 40)
        }
        .background(NoctFormBackground())
        .navigationTitle("").navigationBarTitleDisplayMode(.inline)
        .refreshable { await reload() }
        .task { await reload() }
        .sheet(item: $profileUser) { u in NoctSheetWrap { UserProfileView(manager: manager, user: u) } }
        .sheet(isPresented: $showPublicGigs) { NoctSheetWrap { VenueGigRequestsSheet(manager: manager, bizId: "", publicMode: true) } }
        .sheet(isPresented: $showAddPublic) { NoctSheetWrap { PublicPlacesView(manager: manager) } }
        .sheet(item: Binding(get: { featureKind.map { IdBox(id: "\($0)") } }, set: { featureKind = $0.flatMap { Int($0.id) } })) { b in NoctSheetWrap {
            AdminFeaturePicker(manager: manager, kind: Int(b.id) ?? 0)
        } }
        .alert("Reject venue request", isPresented: Binding(get: { rejectTarget != nil }, set: { if !$0 { rejectTarget = nil } })) {
            TextField("Reason (the person sees this)", text: $rejectReason)
            Button("Reject", role: .destructive) { if let c = rejectTarget { Task { message = await manager.rejectClaim(c, reason: rejectReason) } } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Decline application", isPresented: Binding(get: { rejectArtist != nil }, set: { if !$0 { rejectArtist = nil } })) {
            TextField("Reason (they see this)", text: $rejectReason)
            Button("Decline", role: .destructive) { if let c = rejectArtist { Task { await manager.rejectCreatorClaim(c, reason: rejectReason) } } }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Suspend account", isPresented: Binding(get: { banTarget != nil }, set: { if !$0 { banTarget = nil } })) {
            TextField("Reason (the person sees this)", text: $banReason)
            Button("Suspend", role: .destructive) {
                if let r = banTarget {
                    Task {
                        message = await manager.banUser(uid: r.targetUserId, username: people[r.targetUserId]?.username ?? "", reason: banReason)
                        if message == nil { manager.resolveReport(r) }
                    }
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    @MainActor private func reload() async {
        loading = true
        await manager.loadAdminData()
        await manager.loadAdminCreatorClaims()
        let ids = (manager.adminReports.flatMap { [$0.reporterId, $0.targetUserId] }
                   + manager.adminCreatorClaims.map(\.userId) + manager.adminClaims.map(\.userId)).filter { people[$0] == nil }
        if !ids.isEmpty { people.merge(await manager.fetchUsers(Array(Set(ids)))) { _, n in n } }
        loading = false
    }

    // MARK: Parçalar
    private func tile(_ title: LocalizedStringKey, _ value: String, _ icon: String, hot: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: { withAnimation { action() } }) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: icon).font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                        .frame(width: 32, height: 32).background(hot ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.1)), in: Circle())
                    Spacer()
                    if hot { Circle().fill(Color.red).frame(width: 8, height: 8) }
                }
                Text(value).font(.noct(26, .black, design: .rounded)).foregroundColor(NoctTheme.text)
                Text(title).font(.caption).bold().foregroundColor(NoctTheme.secondaryText)
            }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }.buttonStyle(.plain)
    }

    private func card<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) { c() }
            .padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.white.opacity(0.05), lineWidth: 1))
    }

    private func actions(reject: LocalizedStringKey, approve: LocalizedStringKey, onReject: @escaping () -> Void, onApprove: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Button(action: onReject) {
                Text(reject).font(.noct(14, .bold)).foregroundColor(.red)
                    .frame(maxWidth: .infinity).frame(height: 40).background(Color.red.opacity(0.12), in: Capsule())
            }.buttonStyle(.plain)
            Button(action: onApprove) {
                Text(approve).font(.noct(14, .bold)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).frame(height: 40).background(TonightStyle.grad, in: Capsule())
            }.buttonStyle(.plain)
        }.padding(.top, 2)
    }

    private func personLine(_ uid: String, _ fallback: String) -> some View {
        Button(action: { if let u = people[uid] { profileUser = u } }) {
            HStack(spacing: 8) {
                ProfileCircle(imgBase64: people[uid]?.profileImgBase64 ?? "", size: 26, fallbackIcon: "person.fill")
                Text("@\(people[uid]?.username ?? fallback)").font(.caption).bold().foregroundColor(NoctTheme.text)
                if let u = people[uid] {
                    Text("· \(u.shownFriendCount) friends · joined \(u.joinDate.formatted(.dateTime.month(.abbreviated).year()))")
                        .font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
        }.buttonStyle(.plain)
    }

    private func linkButton(_ title: String, _ icon: String, _ raw: String) -> some View {
        Button(action: { if let u = URL(string: raw.hasPrefix("http") ? raw : "https://" + raw) { openURL(u) } }) {
            Label(title, systemImage: icon).font(.caption).bold().lineLimit(1)
                .padding(.horizontal, 12).frame(height: 30).foregroundColor(.white)
                .background(Color.white.opacity(0.1), in: Capsule())
        }.buttonStyle(.plain)
    }

    private func empty(_ icon: String, _ t: LocalizedStringKey, _ d: LocalizedStringKey? = nil) -> some View {
        card { NoctEmptyState(icon: icon, title: t, text: d) }
    }

    // MARK: Başvurular
    @ViewBuilder private var requests: some View {
        NoctPillPicker(options: ["Artists (\(manager.adminCreatorClaims.count))", "Venues (\(manager.adminClaims.count))", "Events"], selection: $reqTab)
        if reqTab == 2 {
            card {
                Text("Events at public places").font(.noct(16, .heavy)).foregroundColor(NoctTheme.text)
                Text("Stadiums, squares and open-air stages have no owner, so their event proposals come to you. Check the organizer, the date and the poster, then approve.")
                    .font(.caption).foregroundColor(NoctTheme.secondaryText)
                Button(action: { showPublicGigs = true }) {
                    Label("Open requests", systemImage: "tray.full.fill").font(.noct(14, .bold)).foregroundColor(.white)
                        .frame(maxWidth: .infinity).frame(height: 42).background(TonightStyle.grad, in: Capsule())
                }.buttonStyle(.plain)
            }
        } else if reqTab == 0 {
            if manager.adminCreatorClaims.isEmpty {
                empty("music.mic", "No artist applications", "When someone applies for an artist, organizer or manager profile, it shows up here and you get a notification.")
            }
            ForEach(manager.adminCreatorClaims) { c in
                card {
                    HStack(spacing: 12) {
                        ProfileCircle(imgBase64: people[c.userId]?.profileImgBase64 ?? "", size: 48, fallbackIcon: "music.mic")
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).font(.noct(17, .heavy)).foregroundColor(NoctTheme.text)
                            Text("\(NoctCreator(ownerId: "", name: "", kind: c.kind).kindLabel)\((c.city ?? "").isEmpty ? "" : " · " + (c.city ?? ""))")
                                .font(.caption).foregroundColor(TonightStyle.lilac)
                        }
                        Spacer()
                        Text(c.createdAt.formatted(.relative(presentation: .named))).font(.caption2).foregroundColor(NoctTheme.secondaryText)
                    }
                    personLine(c.userId, c.username)
                    if let g = c.genres, !g.isEmpty {
                        Text(g.map { noctLoc($0) }.joined(separator: " · ")).font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }
                    // Kanıt: Instagram'ı aç, kişinin gerçekten o olduğuna bak
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            if !c.instagram.isEmpty, let u = c.instagramURL {
                                Button(action: { openURL(u) }) {
                                    Label("@\(c.instagram.replacingOccurrences(of: "@", with: ""))", systemImage: "camera.fill").font(.caption).bold()
                                        .padding(.horizontal, 12).frame(height: 30).foregroundColor(.white).background(TonightStyle.grad, in: Capsule())
                                }.buttonStyle(.plain)
                            }
                            if let m = c.musicLink, !m.isEmpty { linkButton(String(localized: "Music"), "music.note", m) }
                            if let x = c.extraLink, !x.isEmpty { linkButton(String(localized: "Link"), "link", x) }
                        }
                    }
                    if let f = c.followers, !f.isEmpty { Text("Says: \(f) followers").font(.caption).foregroundColor(NoctTheme.text) }
                    if let n = c.note, !n.isEmpty { Text("“\(n)”").font(.caption).italic().foregroundColor(NoctTheme.secondaryText) }
                    Text("Check: is the Instagram account real and does its bio or DMs match this person?").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                    actions(reject: "Decline", approve: "Approve artist", onReject: { rejectReason = ""; rejectArtist = c }) {
                        Task { message = await manager.approveCreatorClaim(c); HapticManager.shared.simpleSuccess() }
                    }
                }
            }
        } else {
            if manager.adminClaims.isEmpty {
                empty("building.2", "No venue requests", "Venue owners and staff who ask to manage a venue show up here.")
            }
            ForEach(manager.adminClaims) { c in
                card {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.venueName).font(.noct(17, .heavy)).foregroundColor(NoctTheme.text)
                            if !c.venueAddress.isEmpty { Text(c.venueAddress).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(2) }
                        }
                        Spacer()
                        Label(c.roleValue.title, systemImage: c.roleValue.icon).font(.caption).bold().foregroundColor(TonightStyle.lilac)
                    }
                    Text(venueState(c)).font(.caption).bold().foregroundColor(.orange)
                    personLine(c.userId, c.username)
                    HStack(spacing: 8) {
                        Text(c.fullName).font(.caption).foregroundColor(NoctTheme.text)
                        if let url = URL(string: "tel:\(c.phone)") {
                            Link(destination: url) {
                                Label(c.phone, systemImage: "phone.fill").font(.caption).bold()
                                    .padding(.horizontal, 10).frame(height: 28).foregroundColor(.white).background(Color.white.opacity(0.1), in: Capsule())
                            }
                        }
                    }
                    if !c.note.isEmpty { Text("“\(c.note)”").font(.caption).italic().foregroundColor(NoctTheme.secondaryText) }
                    Text("Call the venue's public number to confirm this person works there.").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                    actions(reject: "Reject", approve: "Approve", onReject: { rejectReason = ""; rejectTarget = c }) {
                        Task { message = await manager.approveClaim(c); if message == nil { HapticManager.shared.simpleSuccess() } }
                    }
                }
            }
        }
    }

    private func venueState(_ c: VenueClaim) -> String {
        guard !c.venueId.isEmpty, let s = manager.activeHotspots.first(where: { $0.id == c.venueId }) else {
            return String(localized: "New venue · approving adds it to the map")
        }
        if c.roleValue == .owner && !s.ownerId.isEmpty { return String(localized: "Already has an owner · approving adds a co-owner") }
        return s.isManaged ? String(localized: "On Noct · has a team") : String(localized: "On Noct · no manager yet")
    }

    // MARK: Şikâyetler
    @ViewBuilder private var reports: some View {
        if manager.adminReports.isEmpty { empty("checkmark.shield", "No open reports", "Reports from users about people or messages land here.") }
        ForEach(manager.adminReports) { r in
            card {
                HStack {
                    Text(r.reason).font(.noct(16, .heavy)).foregroundColor(NoctTheme.text)
                    Spacer()
                    if let d = r.createdAt { Text(d.formatted(.relative(presentation: .named))).font(.caption2).foregroundColor(NoctTheme.secondaryText) }
                }
                Text("REPORTED").font(.noct(10, .bold)).kerning(1.2).foregroundColor(.red)
                personLine(r.targetUserId, r.targetUserId)
                Text("BY").font(.noct(10, .bold)).kerning(1.2).foregroundColor(NoctTheme.secondaryText)
                personLine(r.reporterId, r.reporterId)
                if !r.details.isEmpty { Text(r.details).font(.caption).foregroundColor(NoctTheme.text) }
                if let m = r.messageText, !m.isEmpty {
                    Text("“\(m)”").font(.caption).italic().foregroundColor(NoctTheme.secondaryText)
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                actions(reject: "Dismiss", approve: "Suspend account", onReject: { manager.resolveReport(r) }) { banReason = r.reason; banTarget = r }
            }
        }
    }

    // MARK: Öne çıkanlar
    @ViewBuilder private var featured: some View {
        AdminFeatureRequestsList(manager: manager)
        card {
            Text("How featuring works").font(.noct(15, .heavy)).foregroundColor(NoctTheme.text)
            Text("Events: first in “For you” on Today and in the strip on the map. Venues: a bigger purple marker on the map, first in “Places to discover” and in search. Artists: first in “Artists to follow”. Featured items get a glowing frame; the venue page also says it's promoted. It ends by itself on the date you pick. Venues and artists can request it from their panel; requests show up here.")
                .font(.caption).foregroundColor(NoctTheme.secondaryText)
        }
        NoctPillPicker(options: ["Events", "Venues", "Artists"], selection: $featTab)
        Button(action: { featureKind = featTab }) {
            Label(featTab == 0 ? "Feature an event" : (featTab == 1 ? "Feature a venue" : "Feature an artist"), systemImage: "plus")
                .font(.noct(15, .bold)).foregroundColor(.white)
                .frame(maxWidth: .infinity).frame(height: 46).background(TonightStyle.grad, in: Capsule())
        }.buttonStyle(.plain)
        NoctListSection(title: "LIVE NOW") {
            switch featTab {
            case 0:
                let items = manager.featuredItems
                if items.isEmpty { NoctEmptyState(icon: "sparkles", title: "No featured events") }
                ForEach(Array(items.enumerated()), id: \.element.id) { i, f in
                    if i > 0 { NoctRowDivider(inset: 60) }
                    featuredRow(PlanOptionLabel(manager: manager, option: "\(f.spot.id)#\(f.event.id.uuidString)", size: 40),
                                until: f.spot.featuredEvents[f.event.id.uuidString]) {
                        manager.setEventFeatured(venueId: f.spot.id, eventId: f.event.id.uuidString, days: nil)
                    }
                }
            case 1:
                if featuredVenues.isEmpty { NoctEmptyState(icon: "building.2", title: "No featured venues") }
                ForEach(Array(featuredVenues.enumerated()), id: \.element.id) { i, s in
                    if i > 0 { NoctRowDivider(inset: 60) }
                    featuredRow(PlanOptionLabel(manager: manager, option: s.id, size: 40), until: s.featuredUntil) {
                        manager.setVenueFeatured(venueId: s.id, days: nil)
                    }
                }
            default:
                if featuredArtists.isEmpty { NoctEmptyState(icon: "music.mic", title: "No featured artists") }
                ForEach(Array(featuredArtists.enumerated()), id: \.element.id) { i, c in
                    if i > 0 { NoctRowDivider(inset: 60) }
                    featuredRow(HStack(spacing: 10) {
                        ProfileCircle(imgBase64: c.img ?? "", size: 40, fallbackIcon: c.kindIcon)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(c.name).font(.subheadline).bold().foregroundColor(NoctTheme.text)
                            Text(c.kindLabel).font(.caption2).foregroundColor(NoctTheme.secondaryText)
                        }
                    }, until: c.featuredUntil) { manager.setCreatorFeatured(creatorId: c.id, days: nil) }
                }
            }
        }
    }

    private func featuredRow<L: View>(_ label: L, until: Date?, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            label
            Spacer(minLength: 4)
            VStack(alignment: .trailing, spacing: 4) {
                if let u = until { Text("until \(u.formatted(.dateTime.day().month(.abbreviated).hour().minute()))").font(.caption2).foregroundColor(TonightStyle.lilac) }
                Button(action: onRemove) {
                    Text("End").font(.caption).bold().foregroundColor(.red)
                        .padding(.horizontal, 12).frame(height: 26).background(Color.red.opacity(0.12), in: Capsule())
                }.buttonStyle(.plain)
            }
        }.padding(.horizontal, 12).padding(.vertical, 10)
    }

    // MARK: Hesaplar
    @ViewBuilder private var accounts: some View {
        NoctListSection(title: "SUSPENDED", footer: "Suspended people can't post, message or plan. They see the reason when they open the app.") {
            if manager.adminBanned.isEmpty { NoctEmptyState(icon: "hand.raised", title: "No suspended accounts") }
            ForEach(Array(manager.adminBanned.enumerated()), id: \.element.id) { i, b in
                if i > 0 { NoctRowDivider(inset: 12) }
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(b.username.isEmpty ? b.id : "@\(b.username)").font(.subheadline).bold().foregroundColor(NoctTheme.text)
                        if !b.reason.isEmpty { Text(b.reason).font(.caption).foregroundColor(NoctTheme.secondaryText).lineLimit(2) }
                        if let d = b.createdAt { Text(d.formatted(date: .abbreviated, time: .omitted)).font(.caption2).foregroundColor(NoctTheme.secondaryText) }
                    }
                    Spacer()
                    Button(action: { manager.unbanUser(b.id) }) {
                        Text("Restore").font(.caption).bold().foregroundColor(.white)
                            .padding(.horizontal, 12).frame(height: 28).background(TonightStyle.grad, in: Capsule())
                    }.buttonStyle(.plain)
                }.padding(.horizontal, 12).padding(.vertical, 10)
            }
        }
    }

    // MARK: Araçlar
    @ViewBuilder private var tools: some View {
        NoctListSection(title: "PUBLIC PLACES", footer: "Stadiums, theatres, museums, squares and beaches. Most appear on the map by themselves; events at places nobody manages come to you for approval.") {
            Button(action: { showAddPublic = true }) {
                toolRow("building.columns.fill", "Public places", "\(manager.publicBusinesses.count) on the map · add, browse, event requests")
            }.buttonStyle(.plain)
        }
        NoctListSection(title: "TOOLS") {
            NavigationLink(destination: PushDiagnosticsView(manager: manager)) {
                toolRow("bell.badge.fill", "Notification test", "Check this phone gets push notifications")
            }.buttonStyle(.plain)
            NoctRowDivider(inset: 56)
            Button(action: {
                Task {
                    message = String(localized: "Updating venue locations…")
                    let n = await manager.backfillVenueAreas { i, total in message = String(localized: "Updating venue locations… \(i)/\(total)") }
                    message = String(localized: "Venue locations updated: \(n)")
                }
            }) { toolRow("map.fill", "Update venue locations", "Fills city / district for map bubbles") }.buttonStyle(.plain)
            NoctRowDivider(inset: 56)
            Button(action: {
                Task { message = String(localized: "Cleaning up…"); message = await manager.runServerCleanup() }
            }) { toolRow("sparkles", "Clean up now", "Closes old check-ins, fixes venue counters, deletes expired moments. Also runs by itself every hour.") }.buttonStyle(.plain)
        }
    }

    private func toolRow(_ icon: String, _ title: LocalizedStringKey, _ sub: LocalizedStringKey) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 14, weight: .bold)).foregroundColor(.white)
                .frame(width: 32, height: 32).background(Color.white.opacity(0.1), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.noct(15, .semibold)).foregroundColor(NoctTheme.text)
                Text(sub).font(.caption).foregroundColor(NoctTheme.secondaryText)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundColor(NoctTheme.secondaryText)
        }.padding(.horizontal, 12).padding(.vertical, 11).contentShape(Rectangle())
    }
}

/// Admin: öne çıkarılacak etkinlik / mekân / sanatçı seç + süre
struct AdminFeaturePicker: View {
    @ObservedObject var manager: NoctManager
    let kind: Int     // 0 etkinlik, 1 mekân, 2 sanatçı
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var days = 7
    @State private var picked: String?

    private var query: String { q.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        NoctPage(title: kind == 0 ? "Feature an event" : (kind == 1 ? "Feature a venue" : "Feature an artist"),
                 subtitle: String(localized: "Pick one and how long. It stops by itself."), onClose: { dismiss() }) {
            VStack(alignment: .leading, spacing: 10) {
                Text("HOW LONG").font(.noct(12, .bold)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).padding(.horizontal, 4)
                HStack(spacing: 8) {
                    ForEach([1, 3, 7, 14, 30], id: \.self) { d in
                        Button(action: { days = d }) {
                            Text(d == 1 ? String(localized: "1 day") : String(localized: "\(d) days")).font(.noct(13, .bold))
                                .frame(maxWidth: .infinity).frame(height: 36).foregroundColor(.white)
                                .background(days == d ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.surface), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
            }
            NoctSearchField(text: $q, prompt: "Search")
            NoctListSection {
                switch kind {
                case 0:
                    let items = manager.upcomingEventOptions(query: q).filter { !$0.spot.isFeatured($0.event) }.prefix(40)
                    if items.isEmpty { NoctEmptyState(icon: "calendar", title: "No upcoming events") }
                    ForEach(Array(items.enumerated()), id: \.offset) { i, it in
                        if i > 0 { NoctRowDivider(inset: 60) }
                        row(it.key) { PlanOptionLabel(manager: manager, option: it.key, size: 40) }
                    }
                case 1:
                    let items = manager.activeHotspots.filter { !$0.isFeaturedVenue && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
                        .sorted { $0.name < $1.name }.prefix(40)
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { NoctRowDivider(inset: 60) }
                        row(s.id) { PlanOptionLabel(manager: manager, option: s.id, size: 40) }
                    }
                default:
                    let items = manager.creators.filter { !$0.isFeatured && (query.isEmpty || $0.name.localizedCaseInsensitiveContains(query)) }
                        .sorted { $0.name < $1.name }.prefix(40)
                    if items.isEmpty { NoctEmptyState(icon: "music.mic", title: "No artists yet") }
                    ForEach(Array(items.enumerated()), id: \.element.id) { i, c in
                        if i > 0 { NoctRowDivider(inset: 60) }
                        row(c.id) {
                            HStack(spacing: 10) {
                                ProfileCircle(imgBase64: c.img ?? "", size: 40, fallbackIcon: c.kindIcon)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(c.name).font(.subheadline).bold().foregroundColor(NoctTheme.text)
                                    Text("\(c.kindLabel) · \(c.followers) followers").font(.caption2).foregroundColor(NoctTheme.secondaryText)
                                }
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button(action: apply) {
                Text(picked == nil ? LocalizedStringKey("Pick something above") : LocalizedStringKey("Feature for \(days) days"))
                    .font(.noct(16, .heavy)).foregroundColor(.white)
                    .frame(maxWidth: .infinity).frame(height: 52)
                    .background(picked == nil ? AnyShapeStyle(Color.white.opacity(0.1)) : AnyShapeStyle(TonightStyle.grad), in: Capsule())
            }.buttonStyle(.plain).disabled(picked == nil).padding(.horizontal).padding(.bottom, 6)
        }
    }

    private func row<L: View>(_ id: String, @ViewBuilder _ label: () -> L) -> some View {
        Button(action: { picked = id; HapticManager.shared.lightImpact() }) {
            HStack {
                label()
                Spacer()
                Image(systemName: picked == id ? "checkmark.circle.fill" : "circle").font(.title3)
                    .foregroundStyle(picked == id ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.secondaryText))
            }.padding(.horizontal, 12).padding(.vertical, 10).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func apply() {
        guard let id = picked else { return }
        switch kind {
        case 0:
            let p = NoctPlan.optionParts(id)
            if let e = p.event { manager.setEventFeatured(venueId: p.venue, eventId: e, days: days) }
        case 1: manager.setVenueFeatured(venueId: id, days: days)
        default: manager.setCreatorFeatured(creatorId: id, days: days)
        }
        HapticManager.shared.simpleSuccess()
        dismiss()
    }
}

/// Tam ekran akışı belirli bir andan başlatmak için
struct MomentStart: Identifiable { let id: String? }


// MARK: - PLAN OYLAMASI KARTI
/// Oylama seçeneği: mekân ya da etkinlik (afiş/logo + başlık + alt bilgi)
struct PlanOptionLabel: View {
    @ObservedObject var manager: NoctManager
    let option: String
    var size: CGFloat = 38
    @ObservedObject private var posters = PosterStore.shared
    
    private var parts: (venue: String, event: String?) { NoctPlan.optionParts(option) }
    private var spot: NoctSpot? { manager.activeHotspots.first { $0.id == parts.venue } }
    private var event: NoctEvent? { parts.event.flatMap { eid in spot?.events.first { $0.id.uuidString == eid } } }
    
    var body: some View {
        HStack(spacing: 10) {
            if let e = event {
                let img = posters.images[e.id.uuidString] ?? e.posterBase64 ?? spot?.img ?? ""
                ProfileCircle(imgBase64: img, size: size, fallbackIcon: "star.fill")
                    .task { if let s = spot { await PosterStore.shared.load(venueId: s.id, eventId: e.id.uuidString) } }
            } else {
                ProfileCircle(imgBase64: spot?.img ?? "", size: size, fallbackIcon: "building.2.fill")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(event?.title ?? spot?.name ?? String(localized: "Venue"))
                    .font(.subheadline).bold().foregroundColor(NoctTheme.text).lineLimit(1)
                if let e = event {
                    Text("\(spot?.name ?? "") · \(e.startTime.formatted(.dateTime.weekday(.abbreviated).hour().minute()))")
                        .font(.caption2).foregroundColor(TonightStyle.lilac).lineLimit(1)
                } else if let s = spot {
                    Text(s.displayType).font(.caption2).foregroundColor(NoctTheme.secondaryText).lineLimit(1)
                }
            }
        }
    }
}

struct PlanVoteCard: View {
    @ObservedObject var manager: NoctManager
    let plan: NoctPlan
    let canVote: Bool
    let isHost: Bool
    @State private var showSuggest = false
    @State private var confirmLock: String?
    
    private var me: String { manager.currentUser?.id ?? "" }
    private var totalVotes: Int { plan.votes?.count ?? 0 }
    private func voters(_ o: String) -> [String] { (plan.votes ?? [:]).filter { $0.value == o }.map(\.key).sorted() }
    private func title(_ o: String) -> String {
        let p = NoctPlan.optionParts(o)
        let s = manager.activeHotspots.first { $0.id == p.venue }
        if let eid = p.event, let e = s?.events.first(where: { $0.id.uuidString == eid }) { return e.title }
        return s?.name ?? String(localized: "Venue")
    }
    
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("VOTE", systemImage: "checklist").font(.caption2).bold().kerning(1.5).foregroundColor(NoctTheme.accent)
                Spacer()
                Text("\(totalVotes) votes").font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
            ForEach(plan.options ?? [], id: \.self) { o in row(o) }
            HStack(spacing: 10) {
                if canVote && (plan.options?.count ?? 0) < 5 {
                    Button(action: { showSuggest = true }) {
                        Label("Suggest", systemImage: "plus").font(.caption).bold()
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
                            .foregroundColor(NoctTheme.text)
                    }.buttonStyle(.plain)
                }
                if isHost, let lead = plan.leadingOption {
                    Button(action: { confirmLock = lead }) {
                        Label("Lock in", systemImage: "lock.fill").font(.caption).bold()
                            .frame(maxWidth: .infinity).padding(.vertical, 9)
                            .background(TonightStyle.grad, in: RoundedRectangle(cornerRadius: 11))
                            .foregroundColor(.white)
                    }.buttonStyle(.plain)
                }
            }
            if isHost {
                Text("Tap a lock to pick that option, or lock in the leader.").font(.caption2).foregroundColor(NoctTheme.secondaryText)
            }
        }
        .padding(12)
        .background(NoctTheme.bg.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .sheet(isPresented: $showSuggest) { NoctSheetWrap {
            PlanOptionPickerSheet(manager: manager, exclude: Set(plan.options ?? [])) { o in
                manager.suggestPlanOption(plan, option: o)
            }
        } }
        .confirmationDialog(confirmLock.map { String(localized: "Lock in \(title($0))?") } ?? "",
                            isPresented: Binding(get: { confirmLock != nil }, set: { if !$0 { confirmLock = nil } }),
                            titleVisibility: .visible) {
            Button("Lock in") { if let o = confirmLock { manager.lockPlanOption(plan, option: o) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Voting closes and everyone sees the final choice.") }
    }
    
    private func row(_ o: String) -> some View {
        let n = plan.voteCount(o)
        let mine = plan.votes?[me] == o
        let lead = plan.leadingOption == o && n > 0
        let share = totalVotes == 0 ? 0 : CGFloat(n) / CGFloat(totalVotes)
        return Button(action: { if canVote { manager.votePlan(plan, venueId: o) } }) {
            HStack(spacing: 8) {
                PlanOptionLabel(manager: manager, option: o, size: 36)
                if lead { Image(systemName: "crown.fill").font(.system(size: 11)).foregroundColor(.yellow) }
                Spacer(minLength: 4)
                HStack(spacing: -6) {
                    ForEach(voters(o).prefix(3), id: \.self) { uid in
                        ProfileCircle(imgBase64: manager.personInfo(uid, in: plan).img, size: 20, fallbackIcon: "person.fill")
                            .overlay(Circle().stroke(NoctTheme.surface, lineWidth: 1.5))
                    }
                }
                Text("\(n)").font(.subheadline).bold().foregroundColor(NoctTheme.text).frame(minWidth: 16)
                if isHost {
                    Button(action: { confirmLock = o }) {
                        Image(systemName: "lock").font(.caption).foregroundColor(NoctTheme.secondaryText)
                    }.buttonStyle(.plain)
                }
            }
            .padding(10)
            .background(alignment: .leading) {
                GeometryReader { g in
                    RoundedRectangle(cornerRadius: 12).fill(mine ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white)).opacity(mine ? 0.35 : 0.07)
                        .frame(width: max(0, g.size.width * share))
                }
            }
            .background(Color.white.opacity(0.04), in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(mine ? NoctTheme.accent : Color.clear, lineWidth: 1.5))
            .animation(.spring(response: 0.35), value: n)
        }
        .buttonStyle(.plain)
    }
}

/// Oylamaya etkinlik ya da mekân ekleme
struct PlanOptionPickerSheet: View {
    @ObservedObject var manager: NoctManager
    let exclude: Set<String>
    let onPick: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var q = ""
    @State private var tab = 0
    
    private var venues: [NoctSpot] {
        let all = manager.activeHotspots.filter { !exclude.contains($0.id) }.sorted { $0.name < $1.name }
        let t = q.trimmingCharacters(in: .whitespaces)
        return Array((t.isEmpty ? all : all.filter { $0.name.localizedCaseInsensitiveContains(t) }).prefix(40))
    }
    
    private func pick(_ o: String) { onPick(o); HapticManager.shared.simpleSuccess(); dismiss() }
    
    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $tab) {
                    Text("Events").tag(0)
                    Text("Venues").tag(1)
                }.pickerStyle(.segmented).padding(.horizontal).padding(.vertical, 8)
                List {
                    if tab == 0 {
                        let items = manager.upcomingEventOptions(query: q, exclude: exclude)
                        if items.isEmpty {
                            Text("No events in the next 7 days.").font(.caption).foregroundColor(NoctTheme.secondaryText)
                                .listRowBackground(NoctTheme.surface)
                        }
                        ForEach(items.prefix(40), id: \.key) { it in
                            Button(action: { pick(it.key) }) {
                                PlanOptionLabel(manager: manager, option: it.key, size: 40)
                            }.listRowBackground(NoctTheme.surface)
                        }
                    } else {
                        ForEach(venues) { s in
                            Button(action: { pick(s.id) }) {
                                PlanOptionLabel(manager: manager, option: s.id, size: 40)
                            }.listRowBackground(NoctTheme.surface)
                        }
                    }
                }
                .scrollContentBackground(.hidden)
            }
            .background(NoctTheme.bg)
            .searchable(text: $q, prompt: Text(tab == 0 ? LocalizedStringKey("Search events, artists, venues") : LocalizedStringKey("Search venues")))
            .navigationTitle("Add an option").navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
    }
}


// MARK: - KLAVYEYİ KAPATMA (formlarda kaydırınca ya da "Bitti" ile)
extension View {
    func noctKeyboardDone() -> some View {
        self.scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") {
                        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                    }.bold()
                }
            }
    }
}

// MARK: - NOCT FORM STİLİ (tüm düzenleme / oluşturma ekranları aynı dilde)
struct NoctFormBackground: View {
    var body: some View {
        ZStack {
            NoctTheme.bg
            Circle().fill(Color(red: 0.48, green: 0.36, blue: 1).opacity(0.22)).frame(width: 420).blur(radius: 120).offset(x: -140, y: -320)
            Circle().fill(Color(red: 1, green: 0.37, blue: 0.64).opacity(0.14)).frame(width: 360).blur(radius: 120).offset(x: 170, y: -200)
        }.ignoresSafeArea()
    }
}

/// Satır arka planı: hafif mor tonlu cam
struct NoctRowBG: View {
    var body: some View {
        ZStack {
            Color(red: 0.10, green: 0.09, blue: 0.14).opacity(0.92)
            LinearGradient(colors: [Color.white.opacity(0.05), .clear], startPoint: .top, endPoint: .bottom)
        }
    }
}

/// Bölüm başlığı: gradyan çizgi + aralıklı büyük harf
struct NoctSectionHeader: View {
    let key: LocalizedStringKey
    init(_ key: LocalizedStringKey) { self.key = key }
    var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(TonightStyle.grad).frame(width: 14, height: 3)
            Text(key).font(.noct(12, .heavy)).kerning(1.6).foregroundColor(NoctTheme.secondaryText).textCase(.uppercase)
        }
        .padding(.leading, -4).padding(.bottom, 2)
    }
}

extension View {
    func noctFormStyle() -> some View {
        self.scrollContentBackground(.hidden)
            .background(NoctFormBackground())
            .tint(NoctTheme.accent)
            .environment(\.defaultMinListRowHeight, 50)
    }
}

// MARK: - FOTOĞRAF GÖRÜNTÜLEYİCİ (Noct tasarımı: bulanık arka plan, kart, kaydırma, yakınlaştırma)
struct GalleryItem: Identifiable {
    let id = UUID()
    let images: [UIImage]
    var index: Int = 0
    var title: String = ""
    var subtitle: String? = nil
}

struct NoctPhotoViewer: View {
    @Environment(\.noctInSheet) private var noctInSheet
    let item: GalleryItem
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0
    @State private var zoom: CGFloat = 1
    @State private var pull: CGFloat = 0
    
    var body: some View {
        ZStack {
            // Bulanık arka plan (görselin kendisi)
            GeometryReader { g in
                Image(uiImage: item.images[min(page, item.images.count - 1)]).resizable().scaledToFill()
                    .frame(width: g.size.width, height: g.size.height).clipped()
                    .blur(radius: 50).overlay(Color.black.opacity(0.55))
            }.ignoresSafeArea()
            
            VStack(spacing: 16) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        if !item.title.isEmpty { Text(item.title).font(.headline).foregroundColor(.white) }
                        if let s = item.subtitle { Text(s).font(.caption).foregroundColor(.white.opacity(0.7)) }
                    }
                    Spacer()
                    Button(action: { dismiss() }) {
                        Image(systemName: "xmark").font(.system(size: 15, weight: .bold)).foregroundColor(.white)
                            .frame(width: 40, height: 40).background(.ultraThinMaterial, in: Circle())
                    }.buttonStyle(.plain).opacity(noctInSheet ? 0 : 1).disabled(noctInSheet)
                }
                .padding(.horizontal, 20).padding(.top, 8)
                
                TabView(selection: $page) {
                    ForEach(Array(item.images.enumerated()), id: \.offset) { i, ui in
                        Image(uiImage: ui).resizable().scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
                            .shadow(color: .black.opacity(0.5), radius: 30, y: 12)
                            .scaleEffect(i == page ? zoom : 1)
                            .gesture(MagnificationGesture()
                                .onChanged { zoom = max(1, min(4, $0)) }
                                .onEnded { _ in withAnimation(.spring()) { zoom = 1 } })
                            .onTapGesture(count: 2) { withAnimation(.spring()) { zoom = zoom > 1 ? 1 : 2.2 } }
                            .padding(.horizontal, 18)
                            .tag(i)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                
                if item.images.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(0..<item.images.count, id: \.self) { i in
                            Capsule().fill(i == page ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(Color.white.opacity(0.3)))
                                .frame(width: i == page ? 20 : 7, height: 7)
                        }
                    }
                    .animation(.spring(response: 0.3), value: page)
                }
                Spacer(minLength: 10)
            }
            .offset(y: pull)
            .opacity(1 - Double(min(pull, 300)) / 500)
        }
        .gesture(DragGesture().onChanged { v in if zoom == 1 && v.translation.height > 0 { pull = v.translation.height } }
            .onEnded { v in if v.translation.height > 140 { dismiss() } else { withAnimation(.spring()) { pull = 0 } } })
        .onAppear { page = min(item.index, max(0, item.images.count - 1)) }
        .statusBarHidden()
    }
}


// MARK: - HESAP SİLME (Ayarlar ve e-posta kilidi ortak)
/// Şifreli hesaplarda şifre sorar; silinince uygulama ilk açılış ekranına döner
struct NoctDeleteAccountAlert: ViewModifier {
    @ObservedObject var manager: NoctManager
    @Binding var isPresented: Bool
    var onDeleted: () -> Void = {}
    @State private var password = ""
    @State private var error: String?
    @State private var busy = false

    func body(content: Content) -> some View {
        content
            .alert("Delete account?", isPresented: $isPresented) {
                if manager.usesPasswordSignIn { SecureField("Password", text: $password) }
                Button("Delete", role: .destructive) {
                    let pw = password
                    password = ""
                    Task {
                        busy = true
                        let e = await manager.deleteAccount(password: pw)
                        busy = false
                        if let e { error = e } else { onDeleted() }
                    }
                }
                Button("Cancel", role: .cancel) { password = "" }
            } message: {
                Text(manager.usesPasswordSignIn
                     ? String(localized: "This permanently deletes your profile and everything in it. Enter your password to confirm.")
                     : String(localized: "This permanently deletes your profile. This cannot be undone."))
            }
            .alert("Account not deleted", isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
            .overlay {
                if busy {
                    ZStack {
                        Color.black.opacity(0.55).ignoresSafeArea()
                        ProgressView("Deleting…").tint(.white).foregroundColor(.white)
                    }
                }
            }
    }
}

// MARK: - E-POSTA KİLİDİ
/// Kayıttan 3 gün sonra e-postası hâlâ doğrulanmamış hesaplar: doğrulayana kadar uygulama kullanılamaz
struct EmailGateView: View {
    @ObservedObject var manager: NoctManager
    @State private var showDelete = false

    var body: some View {
        ZStack {
            NoctTheme.bg.ignoresSafeArea()
            ScrollView {
                VStack(spacing: 18) {
                    Image(systemName: "envelope.badge.shield.half.filled").font(.system(size: 54)).foregroundStyle(TonightStyle.grad)
                        .padding(.top, 60)
                    Text("Verify your email to continue").font(.title2).bold().foregroundColor(NoctTheme.text).multilineTextAlignment(.center)
                    Text("To keep Noct safe, accounts need a verified email. Verify yours to keep using Noct. Nothing in your account has been deleted.")
                        .font(.subheadline).foregroundColor(NoctTheme.secondaryText).multilineTextAlignment(.center)
                    EmailVerifyBanner(manager: manager)
                    Button(action: { manager.logout() }) {
                        Text("Log out").bold().frame(maxWidth: .infinity).padding(.vertical, 13)
                            .background(NoctTheme.surface).foregroundColor(NoctTheme.text).cornerRadius(14)
                    }.padding(.top, 6)
                    Button(action: { showDelete = true }) {
                        Text("Delete account").font(.subheadline).foregroundColor(.red)
                    }
                }
                .padding(.horizontal, 24).padding(.bottom, 40)
            }
        }
        .modifier(NoctDeleteAccountAlert(manager: manager, isPresented: $showDelete))
    }
}


// MARK: - EKRAN GÖRÜNTÜSÜ KORUMASI (tek görümlük fotoğraflar)
/// İçeriği iOS'un "güvenli metin" katmanında çizer: ekran görüntüsünde ve ekran kaydında boş görünür.
/// (Şifre alanlarının kullandığı sistem davranışı; desteklenmeyen bir iOS sürümünde içerik normal gösterilir.)
struct NoctScreenshotShield<Content: View>: UIViewRepresentable {
    var enabled: Bool = true
    @ViewBuilder var content: () -> Content

    func makeUIView(context: Context) -> UIView {
        let host = UIHostingController(rootView: content())
        host.view.backgroundColor = .clear
        host.view.translatesAutoresizingMaskIntoConstraints = false
        context.coordinator.host = host
        var container: UIView = UIView()
        if enabled {
            let field = UITextField()
            field.isSecureTextEntry = true
            if let secure = field.layer.sublayers?.first?.delegate as? UIView {
                secure.subviews.forEach { $0.removeFromSuperview() }
                secure.isUserInteractionEnabled = true
                container = secure
            }
        }
        container.backgroundColor = .clear
        container.addSubview(host.view)
        NSLayoutConstraint.activate([
            host.view.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.view.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.view.topAnchor.constraint(equalTo: container.topAnchor),
            host.view.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        return container
    }
    func updateUIView(_ uiView: UIView, context: Context) { context.coordinator.host?.rootView = content() }
    func makeCoordinator() -> Coordinator { Coordinator() }
    final class Coordinator { var host: UIHostingController<Content>? }
}


// MARK: - Gezinme çubuğu gizli ekranlarda da kenardan kaydırarak geri dönülebilsin
extension UINavigationController: @retroactive UIGestureRecognizerDelegate {
    override open func viewDidLoad() {
        super.viewDidLoad()
        interactivePopGestureRecognizer?.delegate = self
    }
    public func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        viewControllers.count > 1
    }
}
