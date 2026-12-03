import SwiftUI
import FirebaseCore
import FirebaseAppCheck
#if canImport(FirebaseCrashlytics)
import FirebaseCrashlytics
#endif
#if canImport(FirebaseMessaging)
import FirebaseMessaging
#endif
import UserNotifications

/// App Check: veritabanına sadece GERÇEK Noct uygulamasından gelen istekler kabul edilir.
/// - App Store / TestFlight sürümü: Apple App Attest (cihaz doğrulaması)
/// - Xcode'dan çalıştırma ve simülatör: "debug" anahtarı (Xcode konsolunda yazar, Firebase'e bir kez eklenir)
final class NoctAppCheckFactory: NSObject, AppCheckProviderFactory {
    func createProvider(with app: FirebaseApp) -> AppCheckProvider? {
        #if DEBUG || targetEnvironment(simulator)
        return AppCheckDebugProvider(app: app)
        #else
        return AppAttestProvider(app: app)
        #endif
    }
}

class AppDelegate: NSObject, UIApplicationDelegate {
  func application(_ application: UIApplication,
                   didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey : Any]? = nil) -> Bool {
    
    // Firebase ayarları GoogleService-Info.plist dosyasından (Firebase'deki "aurav1" uygulaması, com.tunahan.aura.test.app.2025)
    let options: FirebaseOptions = {
        if let path = Bundle.main.path(forResource: "GoogleService-Info", ofType: "plist"),
           let o = FirebaseOptions(contentsOfFile: path) { return o }
        // Dosya bulunamazsa (olmamalı) eski elle girilmiş ayarlar
        let o = FirebaseOptions(googleAppID: "1:360997024792:ios:f6e070529f52bac9ae3f6d", gcmSenderID: "360997024792")
        o.apiKey = "AIzaSyDutWy1ZkjkuysJm9JqTQvpzGR59yiGJ88"
        o.projectID = "auraapp-75d0c"
        o.bundleID = Bundle.main.bundleIdentifier ?? "com.tunahan.aura.test.app.2025"
        return o
    }()
    // App Check, Firebase başlamadan ÖNCE kurulmalı
      AppCheck.setAppCheckProviderFactory(NoctAppCheckFactory())
    // Firebase'i dosya aramadan, bu bilgilerle başlat:
      FirebaseApp.configure(options: options)
      #if canImport(FirebaseCrashlytics)
      // Çökme raporları: sadece App Store / TestFlight sürümünde toplanır (Xcode'dan çalıştırırken değil)
      #if DEBUG
      Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(false)
      #else
      Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)
      #endif
      #endif
      
      // Anlık bildirimler: dokunulunca ilgili sayfayı aç, uygulama açıkken de göster
      UNUserNotificationCenter.current().delegate = self
      #if canImport(FirebaseMessaging)
      Messaging.messaging().delegate = self
      #endif

      // Not: Eskiden burada her açılışta zorla çıkış yapılıyordu. Kaldırıldı,
      // artık kullanıcı oturumu açık kalır.
      return true
  }

  // Apple cihaz jetonunu Firebase'e ver (FirebaseAppDelegateProxyEnabled kapalı olduğu için elle)
  func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
      #if canImport(FirebaseMessaging)
      // Ortamı açıkça bildir: Xcode'dan çalışan sürüm Apple'ın test (sandbox) ortamını kullanır
      #if DEBUG
      Messaging.messaging().setAPNSToken(deviceToken, type: .sandbox)
      #else
      Messaging.messaging().setAPNSToken(deviceToken, type: .prod)
      #endif
      #endif
      NoctPush.shared.apnsOK = true
      NoctPush.shared.apnsError = nil
  }

  func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
      NoctPush.shared.apnsOK = false
      NoctPush.shared.apnsError = error.localizedDescription
  }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    // Not: "async" sürümleri kullanılmıyor; bildirime dokununca arka plan iş parçacığında bitip uygulamayı çökertiyordu
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let link = response.notification.request.content.userInfo["link"] as? String
        DispatchQueue.main.async {
            if let s = link, !s.isEmpty, let url = URL(string: s) { NoctPush.shared.open(url) }
            completionHandler()
        }
    }
}

#if canImport(FirebaseMessaging)
extension AppDelegate: MessagingDelegate {
    nonisolated func messaging(_ messaging: Messaging, didReceiveRegistrationToken fcmToken: String?) {
        Task { @MainActor in NoctPush.shared.setToken(fcmToken) }
    }
}
#endif

@main
struct NoctApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var delegate
    
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
