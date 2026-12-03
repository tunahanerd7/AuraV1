import SwiftUI
import AuthenticationServices
import CryptoKit
import FirebaseAuth
import FirebaseFirestore
#if canImport(GoogleSignIn)
import GoogleSignIn
#endif

// MARK: - APPLE / GOOGLE İLE GİRİŞ
// İlk girişte Noct profili yoksa "Son bir adım" ekranı açılır (kullanıcı adı, doğum tarihi, cinsiyet, koşullar).

nonisolated enum NoctNonce {
    static func random(_ length: Int = 32) -> String {
        let chars = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        var g = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in chars[Int.random(in: 0..<chars.count, using: &g)] })
    }
    static func sha256(_ s: String) -> String {
        SHA256.hash(data: Data(s.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}

func noctTopViewController() -> UIViewController? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    var vc = scene?.windows.first { $0.isKeyWindow }?.rootViewController ?? scene?.windows.first?.rootViewController
    while let p = vc?.presentedViewController { vc = p }
    return vc
}

/// Apple penceresini async/await ile açar (hesap silmeden önce yeniden doğrulama için de kullanılır)
final class AppleAuthCoordinator: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding {
    private var cont: CheckedContinuation<ASAuthorizationAppleIDCredential, Error>?
    private var controller: ASAuthorizationController?

    func run(nonce: String, scopes: [ASAuthorization.Scope] = [.fullName, .email]) async throws -> ASAuthorizationAppleIDCredential {
        let req = ASAuthorizationAppleIDProvider().createRequest()
        req.requestedScopes = scopes
        req.nonce = NoctNonce.sha256(nonce)
        let c = ASAuthorizationController(authorizationRequests: [req])
        c.delegate = self
        c.presentationContextProvider = self
        controller = c
        return try await withCheckedThrowingContinuation { k in
            cont = k
            c.performRequests()
        }
    }

    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization authorization: ASAuthorization) {
        let cred = authorization.credential as? ASAuthorizationAppleIDCredential
        MainActor.assumeIsolated {
            if let cred = cred { cont?.resume(returning: cred) } else { cont?.resume(throwing: NSError(domain: "noct.apple", code: 1)) }
            cont = nil; self.controller = nil
        }
    }
    nonisolated func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        MainActor.assumeIsolated { cont?.resume(throwing: error); cont = nil; self.controller = nil }
    }
    nonisolated func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor {
        MainActor.assumeIsolated { noctTopViewController()?.view.window ?? ASPresentationAnchor() }
    }
}

extension NoctManager {
    /// "apple.com", "google.com", "password"
    var signInProviders: [String] { Auth.auth().currentUser?.providerData.map(\.providerID) ?? [] }
    /// E-posta + şifreyle giriş yapılabilen hesap (Apple / Google hesaplarında şifre yok)
    var hasPasswordLogin: Bool { signInProviders.contains("password") }

    enum PasswordChangeResult { case changed, wrongCurrent, failed(String) }

    /// Şifre değiştir: güvenlik için önce mevcut şifreyle kimlik doğrulanır (oturum açık kalır)
    func changePassword(current: String, new: String) async -> PasswordChangeResult {
        guard let user = Auth.auth().currentUser, let email = user.email else {
            return .failed(String(localized: "For security, please log out and log in again, then retry."))
        }
        do {
            try await user.reauthenticate(with: EmailAuthProvider.credential(withEmail: email, password: current))
        } catch {
            let code = (error as NSError).code
            if code == 17009 || code == 17004 { return .wrongCurrent }
            return .failed(friendlyAuthError(error))
        }
        do {
            try await user.updatePassword(to: new)
            return .changed
        } catch {
            return .failed(friendlyAuthError(error))
        }
    }

    private func isCancel(_ error: Error) -> Bool {
        let e = error as NSError
        if e.domain == ASAuthorizationError.errorDomain && e.code == ASAuthorizationError.canceled.rawValue { return true }
        #if canImport(GoogleSignIn)
        if e.domain == kGIDSignInErrorDomain && e.code == GIDSignInError.Code.canceled.rawValue { return true }
        #endif
        return false
    }

    func signInWithApple() async {
        authError = ""
        let nonce = NoctNonce.random()
        do {
            let cred = try await AppleAuthCoordinator().run(nonce: nonce)
            guard let data = cred.identityToken, let token = String(data: data, encoding: .utf8) else {
                authError = String(localized: "Something went wrong. Please try again."); return
            }
            isLoadingAuth = true
            // Apple adı sadece ilk girişte verir: profil kurulumunda kullanmak için sakla
            if let n = cred.fullName {
                let full = [n.givenName, n.familyName].compactMap { $0 }.joined(separator: " ")
                if !full.isEmpty { UserDefaults.standard.set(full, forKey: "noct.socialFullName") }
            }
            let fc = OAuthProvider.appleCredential(withIDToken: token, rawNonce: nonce, fullName: cred.fullName)
            _ = try await Auth.auth().signIn(with: fc)
            // Gerisini kullanıcı dinleyicisi yapar: profil varsa giriş, yoksa "Son bir adım"
        } catch {
            isLoadingAuth = false
            if !isCancel(error) { authError = friendlyAuthError(error) }
        }
    }

    private var googleClientID: String? {
        guard let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
              let d = NSDictionary(contentsOfFile: path) else { return nil }
        return d["CLIENT_ID"] as? String
    }

    func signInWithGoogle() async {
        #if canImport(GoogleSignIn)
        authError = ""
        guard let id = googleClientID, let vc = noctTopViewController() else {
            authError = String(localized: "Google sign-in isn't available right now."); return
        }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: id)
        do {
            let r = try await GIDSignIn.sharedInstance.signIn(withPresenting: vc)
            guard let idToken = r.user.idToken?.tokenString else {
                authError = String(localized: "Something went wrong. Please try again."); return
            }
            isLoadingAuth = true
            if let n = r.user.profile?.name, !n.isEmpty { UserDefaults.standard.set(n, forKey: "noct.socialFullName") }
            let c = GoogleAuthProvider.credential(withIDToken: idToken, accessToken: r.user.accessToken.tokenString)
            _ = try await Auth.auth().signIn(with: c)
        } catch {
            isLoadingAuth = false
            if !isCancel(error) { authError = friendlyAuthError(error) }
        }
        #else
        authError = String(localized: "Google sign-in isn't available right now.")
        #endif
    }

    /// "Son bir adım"dan vazgeçti: yarım kalan hesabı sil, çıkış yap
    func cancelSocialSignUp() async {
        try? await Auth.auth().currentUser?.delete()
        try? Auth.auth().signOut()
        #if canImport(GoogleSignIn)
        GIDSignIn.sharedInstance.signOut()
        #endif
        UserDefaults.standard.removeObject(forKey: "noct.socialFullName")
        needsProfileSetup = false
        isLoadingAuth = false
    }

    /// Hesap silmeden önce Apple/Google ile yeniden doğrula (Firebase "yakın zamanda giriş" ister;
    /// Apple ayrıca hesabın bağlantısının kaldırılmasını şart koşar). false = kullanıcı vazgeçti / hata.
    func reauthenticateForDeletion(password: String? = nil) async -> Bool {
        guard let user = Auth.auth().currentUser else { return false }
        let p = signInProviders
        do {
            if let pw = password, !pw.isEmpty, p.contains("password"), let email = user.email {
                try await user.reauthenticate(with: EmailAuthProvider.credential(withEmail: email, password: pw))
            } else if p.contains("apple.com") {
                let nonce = NoctNonce.random()
                let cred = try await AppleAuthCoordinator().run(nonce: nonce, scopes: [])
                guard let data = cred.identityToken, let token = String(data: data, encoding: .utf8) else { return false }
                let fc = OAuthProvider.appleCredential(withIDToken: token, rawNonce: nonce, fullName: nil)
                try await user.reauthenticate(with: fc)
                if let code = cred.authorizationCode, let s = String(data: code, encoding: .utf8) {
                    try? await Auth.auth().revokeToken(withAuthorizationCode: s)
                }
            } else if p.contains("google.com") {
                #if canImport(GoogleSignIn)
                guard let id = googleClientID, let vc = noctTopViewController() else { return false }
                GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: id)
                let r = try await GIDSignIn.sharedInstance.signIn(withPresenting: vc)
                guard let idToken = r.user.idToken?.tokenString else { return false }
                let c = GoogleAuthProvider.credential(withIDToken: idToken, accessToken: r.user.accessToken.tokenString)
                try await user.reauthenticate(with: c)
                try? await GIDSignIn.sharedInstance.disconnect()
                #endif
            }
            return true
        } catch {
            if !isCancel(error) { authError = friendlyAuthError(error) }
            return false
        }
    }
}

// MARK: - Giriş düğmeleri (Apple + Google)
struct SocialSignInButtons: View {
    @ObservedObject var manager: NoctManager

    var body: some View {
        VStack(spacing: 12) {
            Button(action: { Task { await manager.signInWithApple() } }) {
                HStack(spacing: 8) {
                    Image(systemName: "applelogo").font(.system(size: 18, weight: .semibold))
                    Text("Continue with Apple").font(.noct(17, .semibold))
                }
                .foregroundColor(.black).frame(maxWidth: .infinity).frame(height: 54)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            }.buttonStyle(.plain)

            Button(action: { Task { await manager.signInWithGoogle() } }) {
                HStack(spacing: 10) {
                    Text("G").font(.noct(20, .bold))
                        .foregroundStyle(AngularGradient(colors: [Color(red: 0.26, green: 0.52, blue: 0.96), Color(red: 0.2, green: 0.66, blue: 0.33),
                                                                  Color(red: 0.98, green: 0.74, blue: 0.02), Color(red: 0.92, green: 0.26, blue: 0.21),
                                                                  Color(red: 0.26, green: 0.52, blue: 0.96)], center: .center))
                    Text("Continue with Google").font(.noct(17, .semibold)).foregroundColor(NoctTheme.text)
                }
                .frame(maxWidth: .infinity).frame(height: 54)
                .background(NoctTheme.surface, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 15, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
            }.buttonStyle(.plain)
        }
        .disabled(manager.isLoadingAuth)
    }
}

// MARK: - "Son bir adım": Apple/Google ile ilk girişte Noct profili
struct SocialProfileSetupView: View {
    @ObservedObject var manager: NoctManager
    @State private var user = ""
    @State private var nameStatus: UsernameStatus = .empty
    @State private var birth = Calendar.current.date(byAdding: .year, value: -20, to: Date()) ?? Date()
    @State private var gender: Gender = .preferNotToSay
    @State private var agreed = false
    @State private var error = ""
    @State private var saving = false
    @State private var legal: LegalKind?

    private var maxBirth: Date { Calendar.current.date(byAdding: .year, value: -17, to: Date()) ?? Date() }
    private var minBirth: Date { Calendar.current.date(byAdding: .year, value: -90, to: Date()) ?? Date() }
    private var canSave: Bool { nameStatus == .available && agreed && !saving }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("One last step").font(.noct(30, .black)).foregroundColor(NoctTheme.text)
                    Text("Pick your username so your friends can find you.").font(.subheadline).foregroundColor(NoctTheme.secondaryText)

                    HStack(spacing: 10) {
                        Image(systemName: "person").foregroundColor(NoctTheme.secondaryText).frame(width: 20)
                        TextField("Username", text: $user)
                            .textContentType(.username).textInputAutocapitalization(.never).autocorrectionDisabled()
                        switch nameStatus {
                        case .checking: ProgressView()
                        case .available: Image(systemName: "checkmark.circle.fill").foregroundColor(.green)
                        case .taken, .invalid: Image(systemName: "xmark.circle.fill").foregroundColor(.red)
                        default: EmptyView()
                        }
                    }
                    .padding().background(NoctTheme.surface).cornerRadius(12).foregroundColor(NoctTheme.text)
                    .task(id: user) {
                        let c = user
                        if c.isEmpty { nameStatus = .empty; return }
                        nameStatus = .checking
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        if Task.isCancelled { return }
                        let s = await manager.checkUsername(c)
                        if !Task.isCancelled && c == user { nameStatus = s }
                    }
                    if let m = nameStatus.message {
                        Text(m).font(.caption).foregroundColor(nameStatus == .available ? .green : .red).padding(.leading, 6)
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        Text("BIRTH DATE").font(.caption).bold().kerning(1.5).foregroundColor(NoctTheme.secondaryText)
                        DatePicker("Birth date", selection: $birth, in: minBirth...maxBirth, displayedComponents: .date).labelsHidden()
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
                    }.buttonStyle(.plain)
                    HStack(spacing: 20) {
                        Button("Terms of Use") { legal = .terms }
                        Button("Privacy Policy") { legal = .privacy }
                    }.font(.caption).bold().foregroundColor(NoctTheme.accent)

                    if !error.isEmpty {
                        Text(error).font(.caption).bold().foregroundColor(.white)
                            .padding().frame(maxWidth: .infinity).background(Color.red, in: RoundedRectangle(cornerRadius: 10))
                    }

                    Button(action: save) {
                        HStack {
                            if saving { ProgressView().tint(.white) }
                            Text("JOIN NOCT").bold()
                        }
                        .frame(maxWidth: .infinity).frame(height: 54)
                        .background(canSave ? AnyShapeStyle(TonightStyle.grad) : AnyShapeStyle(NoctTheme.accent.opacity(0.35)),
                                    in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                        .foregroundColor(.white)
                    }
                    .buttonStyle(.plain).disabled(!canSave).padding(.top, 6)
                }
                .padding(24)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(NoctTheme.bg.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Cancel") { Task { await manager.cancelSocialSignUp() } }.foregroundColor(NoctTheme.secondaryText)
                }
            }
            .sheet(item: $legal) { it in NoctSheetWrap { LegalView(kind: it) } }
        }
        .preferredColorScheme(.dark)
        .interactiveDismissDisabled()
    }

    private func save() {
        saving = true; error = ""
        Task {
            if let e = await manager.completeSocialProfile(username: user, birth: birth, gender: gender) { error = e }
            saving = false
        }
    }
}
