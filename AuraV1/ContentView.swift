import SwiftUI
import MapKit
import PhotosUI
import Firebase
import FirebaseFirestore
import FirebaseAuth
#if canImport(GoogleSignIn)
import GoogleSignIn
#endif
import Contacts

// MARK: - ROOT VIEW
struct ContentView: View {
    @StateObject var manager = NoctManager()
    @State private var showAuthFlow = false
    @AppStorage("noct.introSeen") private var introSeen = false
    @Environment(\.scenePhase) private var scenePhase
    
    var body: some View {
        ZStack {
            // Arka plan rengi
            NoctTheme.bg.ignoresSafeArea()
            
            // 1. ANA EKRANLAR
            MainAppView(manager: manager, showAuthFlow: $showAuthFlow)
            
            // 2. GİRİŞ EKRANI (Auth Flow)
            if showAuthFlow {
                AuthContainerView(manager: manager, isPresented: $showAuthFlow)
                    .zIndex(500)
                    .transition(.move(edge: .bottom))
            }
            
            // 3. EŞLEŞME EKRANI (Match Overlay)
            if manager.showMatchOverlay {
                MatchOverlayView(name: manager.matchedName) {
                    withAnimation {
                        manager.showMatchOverlay = false
                    }
                }
                .zIndex(600)
                .transition(.opacity)
            }
            
            // 4. ASKIYA ALINMIŞ HESAP
            if manager.isBanned && !manager.isGuest {
                SuspendedView(manager: manager).zIndex(700)
            } else if manager.emailGateActive {
                // 5. E-POSTA 3 GÜNDE DOĞRULANMADI
                EmailGateView(manager: manager).zIndex(650)
            }
        }
        .preferredColorScheme(.dark)
        // Sunucu check-in'i kabul etmezse (mekândan uzak / çok sık)
        .alert("Check-in", isPresented: Binding(get: { manager.checkInError != nil }, set: { if !$0 { manager.checkInError = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(manager.checkInError ?? "") }
        .onOpenURL { url in
            #if canImport(GoogleSignIn)
            if GIDSignIn.sharedInstance.handle(url) { return }
            #endif
            if let l = NoctLink(url: url) { manager.deepLink = l }
        }
        // Apple/Google ile ilk giriş: kullanıcı adı ve doğum tarihi
        .fullScreenCover(isPresented: $manager.needsProfileSetup) { SocialProfileSetupView(manager: manager) }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { manager.setAppPresence(false) }
            if phase == .active {
                manager.sendPresence(); manager.expireStaleCheckIn()
                manager.setAppPresence(true)
                Task { await BrandStore.shared.loadIfNeeded() }
                if !manager.emailVerified { Task { await manager.refreshEmailVerification() } }
            }
        }
        // Kayıt sonrası tanıtım ekranları
        .fullScreenCover(isPresented: $manager.showOnboarding) { OnboardingView(manager: manager) }
        // İlk açılış: Noct nedir (bir kez)
        .fullScreenCover(isPresented: Binding(get: { !introSeen && Auth.auth().currentUser == nil && !showAuthFlow }, set: { _ in })) {
            NoctIntroView(onJoin: { introSeen = true; showAuthFlow = true }, onLook: { introSeen = true })
        }
        // Rehberden bulunabilmek için kendi kodlarımı güncel tut + anlık bildirim kaydı
        .task(id: manager.currentUser?.id) {
            BrandStore.shared.manager = manager
            await BrandStore.shared.load()
            await manager.syncContactIndex()
            guard manager.currentUser != nil else { return }
            manager.syncSearchKeys()
            await manager.ensureMemberNo()
            NoctPush.shared.onToken = { t in Task { await manager.savePushToken(t); manager.syncTopics() } }
            NoctPush.shared.onOpenLink = { url in if let l = NoctLink(url: url) { manager.deepLink = l } }
            NoctPush.shared.flushPending()
            if let t = NoctPush.shared.fcmToken { await manager.savePushToken(t); manager.syncTopics() }
            manager.registerPush()
        }
    }
}
