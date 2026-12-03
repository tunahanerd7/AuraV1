import UserNotifications
import Foundation
import SwiftUI
import Combine
import CoreLocation
import MapKit
import Firebase
import FirebaseAuth
import FirebaseFirestore
@preconcurrency import Contacts
#if canImport(GoogleSignIn)
import GoogleSignIn
#endif

@MainActor
class NoctManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    // MARK: - PRIVATE PROPERTIES
    private let locationManager = CLLocationManager()
    let db = Firestore.firestore()
    private let auth = Auth.auth()
    
    // Timerlar
    private var globalCountTimer: Timer?
    private var checkInTimer: Timer?
    
    private var authListener: AuthStateDidChangeListenerHandle?
    
    // Firestore dinleyicileri (tekrar tekrar eklenmesin diye saklıyoruz)
    private var userListener: ListenerRegistration?
    private var radarListener: ListenerRegistration?
    private var radarFriendListeners: [ListenerRegistration] = []
    private var radarRaw: [String: [(String, [String: Any])]] = [:]
    /// Radar ekranı açık mı (liste sadece o zaman dinlenir; görünürlük uygulama açıkken hep açık)
    private var radarScreenOpen = false
    private var lastRadarCell: String?
    /// Radarda yakındakilere görün (bu telefonda saklanır; açık değilse sadece aynı mekândakiler)
    @Published var radarVisible: Bool = UserDefaults.standard.bool(forKey: "noct.radarVisible")
    private var matchesListener: ListenerRegistration?
    private var plansListener: ListenerRegistration?
    private var plansListener2: ListenerRegistration?
    private var planRaw: [String: [NoctPlan]] = [:]   // "v": görebildiğim planlar, "a": katıldığım planlar
    private var momentsListener: ListenerRegistration?
    private var chatListener: ListenerRegistration?
    private var planChatListener: ListenerRegistration?
    private var insideUsersListener: ListenerRegistration?
    private var chatSummariesListener: ListenerRegistration?
    private var friendsListeners: [ListenerRegistration] = []
    private var listenedFriendIds: [String] = []
    /// Ücretsiz kota: aynı veriyi kısa sürede tekrar tekrar çekmemek için son çekiliş zamanları
    private var lastRun: [String: Date] = [:]
    /// key için son çalışmadan bu yana "every" saniye geçtiyse true döner ve zamanı günceller
    func throttle(_ key: String, every: TimeInterval, force: Bool = false) -> Bool {
        if !force, let t = lastRun[key], Date().timeIntervalSince(t) < every { return false }
        lastRun[key] = Date()
        return true
    }
    private var myPhotosListener: ListenerRegistration?
    private var viewedVenues: Set<String> = []
    private var myReservationsListener: ListenerRegistration?
    private var guestReservationsListener: ListenerRegistration?
    private var ownResCache: [NoctReservation] = []
    private var guestResCache: [NoctReservation] = []
    private var venueResListeners: [String: ListenerRegistration] = [:]
    private var venueResByVenue: [String: [NoctReservation]] = [:]
    private var myClaimsListener: ListenerRegistration?
    private var allBusinesses: [BusinessProfile] = []
    private var maintainedVenues: Set<String> = []
    private var friendsByChunk: [Int: [User]] = [:]
    private var listenedUid: String?
    // GİZLİLİK: hassas alanlar ayrı kayıtlarda (presence / private/state / friendsView / blocks)
    private var selfPresenceRaw: [String: Any]?
    private var selfStateRaw: [String: Any]?
    private var selfPresenceListener: ListenerRegistration?
    private var selfStateListener: ListenerRegistration?
    private var selfSocialRaw: [String: Any]?
    private var selfCardRaw: [String: Any]?
    private var selfCardListener: ListenerRegistration?
    private var cardMigratedUid: String?
    private var friendListCache: [String: [String]] = [:]   // aramada görülen kişilerin arkadaş listeleri
    private var selfSocialListener: ListenerRegistration?
    private var blocksListener: ListenerRegistration?
    private var friendPresence: [String: [String: Any]] = [:]
    private var friendViews: [String: [String: Any]] = [:]
    private var friendViewListener: ListenerRegistration?
    private var friendsViewTask: Task<Void, Never>?
    private var lastFriendsViewSig: String?
    private var splitMigratedUid: String?
    private var publicUserCache: [String: User] = [:]
    private var recentCheckout: (venueId: String, at: Date)?
    @Published var blockedByIds: Set<String> = []
    
    // Durum bayrakları
    private var isSigningUp = false
    private var pendingVenueId: String?
    private var lastPresencePublish: Date?
    private var lastPublishedLocation: CLLocation?
    private var timerTick = 0
    private var migratedUid: String?
    private static let privateKeys = ["email", "countryCode", "phone", "birthDate", "gender"]
    // Radar'da "çevrimiçi" sayılmak için en fazla bu kadar saniye önce sinyal vermiş olmak gerekir
    private let presenceTimeout: TimeInterval = 300
    
    // MARK: - PUBLISHED VARIABLES
    @Published var currentUser: User? = nil
    @Published var isGuest: Bool = true
    @Published var authError: String = ""
    @Published var isLoadingAuth: Bool = false
    /// Apple/Google ile ilk giriş: Noct profili henüz yok ("Son bir adım" ekranı)
    @Published var needsProfileSetup: Bool = false
    
    @Published var activeHotspots: [NoctSpot] = []
    @Published var osmSpots: [NoctSpot] = []   // haritada canlı görünen kamuya açık alanlar (OpenStreetMap, kaydedilmemiş)
    var placeTask: Task<Void, Never>?
    var lastMapRegion: MKCoordinateRegion?
    @Published var myFeatureRequests: [FeatureRequest] = []
    var localCache: (key: String, spots: [NoctSpot], radiusKm: Int)?   // Bugün için yakın mekânlar (önbellek)
    @Published var adminFeatureRequests: [FeatureRequest] = []
    @Published var placeStatus = ""   // admin: kaç yer geldi / hata
    var realSpots: [NoctSpot] = []
    // Bölgeye göre mekân yükleme (NoctVenueLoad.swift)
    var venueLoadMode: NoctVenueLoadMode = .notStarted
    var venueIndexProvinces: [String: Int] = [:]
    var loadedVenueCells: Set<String> = []
    var loadedVenueProvinces: Set<String> = []
    var requestedVenueIds: Set<String> = []
    var venueSources: [String: [String: [String: Any]]] = [:]
    var venueListeners: [String: ListenerRegistration] = [:]
    var venueRebuildToken = 0
    var venueSearchTask: Task<Void, Never>?
    /// Sunucudan gelen mekânları haritaya yayınla
    func publishSpots() { activeHotspots = realSpots }
    @Published var visibleSpots: [NoctSpot] = []
    @Published var userLocation: CLLocation?
    @Published var searchText: String = ""
    @Published var currentVenueId: String? = nil
    @Published var searchResults: [NoctSpot] = []
    @Published var appleMapsResults: [MKMapItem] = []
    @Published var moments: [NoctMoment] = []
    @Published var insideUsers: [User] = []
    
    @Published var totalOnlineSouls: Int = 0
    @Published var matchedName = ""
    @Published var showMatchOverlay = false
    @Published var isRadarActive: Bool = false
    @Published var nearbyRadarUsers: [RadarUser] = []
    @Published var myMatches: [NoctMatch] = []
    
    @Published var friends: [User] = []
    @Published var pendingRequests: [User] = []
    @Published var friendPlans: [NoctPlan] = []
    /// Plan sohbetlerini en son ne zaman okudum (sadece bu telefonda)
    @Published var resSeen: [String: Date] = (UserDefaults.standard.dictionary(forKey: "noct.resSeen") as? [String: Date]) ?? [:]
    @Published var planSeen: [String: Date] = (UserDefaults.standard.dictionary(forKey: "noct.planSeen") as? [String: Date]) ?? [:]
    /// Son 24 saatteki tüm planlar (işletme paneli için sadece sayı olarak kullanılır)
    @Published var recentPlans: [NoctPlan] = []
    /// Oy verilmeyi bekleyen ziyaretler (sadece bu telefonda)
    @Published var pendingVibes: [PendingVibe] = PendingVibe.load()
    /// Yan yana mekânlar: hangisinde olduğunu kullanıcıya sor
    @Published var checkInChoices: [NoctSpot] = []
    /// Paylaşılan linkle açılacak ekran
    @Published var deepLink: NoctLink? {
        didSet {
            // Bağlantıdaki mekân başka şehirde olabilir: yüklü değilse getir
            switch deepLink {
            case .venue(let v), .share(let v), .event(let v, _), .reservation(let v, _): ensureVenuesLoaded([v])
            default: break
            }
        }
    }
    /// Güvenli gece: benim paylaşımım ve benimle paylaşanlar
    @Published var mySafety: SafetyShare?
    @Published var watchingSafety: [SafetyShare] = []
    /// Gecesini benimle paylaşan her arkadaşın güvenli gece kaydına canlı dinleyici
    var safetyWatchListeners: [String: ListenerRegistration] = [:]
    /// Sanatçı / DJ / influencer profilleri
    @Published var creators: [NoctCreator] = []
    var creatorsListener: ListenerRegistration?
    @Published var myCreatorClaims: [CreatorClaim] = []
    /// Takip ettiğim mekân/sanatçıların duyuruları
    @Published var updates: [NoctAnnouncement] = []
    @Published var adminCreatorClaims: [CreatorClaim] = []
    var lastSafetyPush: Date?
    private var dismissedChoices: Set<String> = []
    @Published var activeChatMessages: [NoctMessage] = []
    @Published var planChatMessages: [NoctMessage] = []
    @Published var userSearchResults: [User] = []
    @Published var chatSummaries: [String: ChatSummary] = [:]
    @Published var chatError: String? = nil
    @Published var myPhotos: [NoctPhoto] = []
    @Published var profileMessage: String? = nil
    @Published var blockedUsers: [User] = []
    @Published var showOnboarding = false
    @Published var hasContactInfo = false
    @Published var pastPlans: [NoctPlan] = []
    @Published var venueMessage: String? = nil
    @Published var venueMessageIsError = false
    @Published var isAdmin = false
    @Published var myReservations: [NoctReservation] = []
    @Published var venueReservations: [NoctReservation] = []
    @Published var emailVerified = true
    @Published var locationStatus: CLAuthorizationStatus = .notDetermined
    @Published var hasSearchedUsers: Bool = false
    @Published var friendMessage: String? = nil
    @Published var checkInError: String? = nil
    @Published var supportUnread = 0
    var supportListener: ListenerRegistration?
    @Published var venueInvites: [BusinessProfile] = []
    @Published var myClaims: [VenueClaim] = []
    @Published var isBanned = false
    @Published var banReason = ""
    @Published var adminClaims: [VenueClaim] = []
    @Published var adminReports: [NoctReport] = []
    @Published var adminBanned: [NoctBan] = []

    // MARK: - INIT
    override init() {
        super.init()
        setupLocation()
        
        authListener = auth.addStateDidChangeListener { [weak self] _, user in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if let user = user {
                    self.listenToUser(uid: user.uid)
                } else {
                    self.detachUserListeners()
                    self.isGuest = true
                    self.currentUser = nil
                    self.fetchGlobalMapData()
                    self.isLoadingAuth = false
                }
            }
        }
        
        startGlobalCounter()
    }
    
    // MARK: - GLOBAL SOUL COUNTER
    func startGlobalCounter() {
        fetchGlobalCount()
        globalCountTimer?.invalidate()
        globalCountTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.timerTick += 1
                // Çevrimiçi sayısı 5 dakikada bir (her sorgu okuma kotasından düşer)
                // Radar ekranı açıkken her dakika (sayı canlı kalsın)
                if (self?.timerTick ?? 0) % 5 == 0 || self?.radarScreenOpen == true { self?.fetchGlobalCount() }
                // Ücretsiz plan kotası için: "buradayım" sinyali 2 dakikada bir
                if (self?.timerTick ?? 0) % 2 == 0 { self?.sendRadarHeartbeat() }
                if (self?.timerTick ?? 0) % 4 == 0 { self?.sendPresence() }
                self?.pruneStaleRadarUsers()
            }
        }
    }
    
    func fetchGlobalCount() {
        // Sadece son dakikalarda radarda sinyal vermiş kullanıcılar sayılır
        let cutoff = Timestamp(date: Date().addingTimeInterval(-presenceTimeout))
        let query = db.collection("presence").whereField("lastActiveAt", isGreaterThan: cutoff)
        query.count.getAggregation(source: .server) { [weak self] snapshot, error in
            Task { @MainActor [weak self] in
                guard let self = self, let snapshot = snapshot else { return }
                self.totalOnlineSouls = Int(truncating: snapshot.count)
            }
        }
    }
    
    // Radar açıkken "buradayım" sinyali (60 sn'de bir)
    func sendRadarHeartbeat() {
        guard isRadarActive, currentUser != nil else { return }
        writeMe(["lastActiveAt": FieldValue.serverTimestamp()])
    }
    
    // Uzun süredir sinyal vermeyen (uygulaması kapanmış) kişileri radardan sil
    func pruneStaleRadarUsers() {
        let cutoff = Date().addingTimeInterval(-presenceTimeout)
        nearbyRadarUsers.removeAll { ($0.user.lastActiveAt ?? Date.distantPast) < cutoff }
    }
    
    // Kişi id'sinden sabit bir açı üretir (radarda noktalar zıplamasın)
    private func stableAngle(for id: String) -> Double {
        var hash: UInt64 = 5381
        for b in id.utf8 { hash = (hash &* 33) &+ UInt64(b) }
        return Double(hash % 360)
    }
    
    // Kullanıcıya özel tüm dinleyicileri kapat (çıkış yapınca / hesap değişince)
    private func detachUserListeners() {
        userListener?.remove(); userListener = nil
        stopVenueListeners()
        stopRadarListening()
        matchesListener?.remove(); matchesListener = nil
        plansListener?.remove(); plansListener = nil
        plansListener2?.remove(); plansListener2 = nil; planRaw = [:]
        chatListener?.remove(); chatListener = nil
        planChatListener?.remove(); planChatListener = nil
        insideUsersListener?.remove(); insideUsersListener = nil
        chatSummariesListener?.remove(); chatSummariesListener = nil
        friendsListeners.forEach { $0.remove() }; friendsListeners = []; friendsByChunk = [:]
        selfPresenceListener?.remove(); selfPresenceListener = nil; selfStateListener?.remove(); selfStateListener = nil
        selfPresenceRaw = nil; selfStateRaw = nil
        selfSocialListener?.remove(); selfSocialListener = nil; selfSocialRaw = nil; friendListCache = [:]
        selfCardListener?.remove(); selfCardListener = nil; selfCardRaw = nil
        blocksListener?.remove(); blocksListener = nil; blockedByIds = []
        friendViewListener?.remove(); friendViewListener = nil; friendPresence = [:]; friendViews = [:]
        friendsViewTask?.cancel(); lastFriendsViewSig = nil; splitMigratedUid = nil
        supportListener?.remove(); supportListener = nil; supportUnread = 0
        myPhotosListener?.remove(); myPhotosListener = nil; myPhotos = []
        myReservationsListener?.remove(); myReservationsListener = nil; myReservations = []
        guestReservationsListener?.remove(); guestReservationsListener = nil; ownResCache = []; guestResCache = []
        venueResListeners.values.forEach { $0.remove() }; venueResListeners = [:]; venueResByVenue = [:]; venueReservations = []
        myClaimsListener?.remove(); myClaimsListener = nil; myClaims = []
        venueInvites = []; maintainedVenues = []
        isAdmin = false; isBanned = false; banReason = ""
        adminClaims = []; adminReports = []; adminBanned = []
        chatSummaries = [:]
        momentsListener?.remove(); momentsListener = nil
        moments = []
        listenedUid = nil
        migratedUid = nil
        isRadarActive = false
        nearbyRadarUsers = []
        myMatches = []
        friends = []
        pendingRequests = []
        friendPlans = []
    }
    
    
    // MARK: - AUTH METHODS
    func signIn(email: String, pass: String) async {
        authError = ""
        isLoadingAuth = true
        do {
            _ = try await auth.signIn(withEmail: email.trimmingCharacters(in: .whitespacesAndNewlines), password: pass)
        } catch {
            authError = friendlyAuthError(error)
            isLoadingAuth = false
        }
    }
    
    /// Firebase hata kodlarını anlaşılır İngilizce mesajlara çevirir
    func friendlyAuthError(_ error: Error) -> String {
        switch (error as NSError).code {
        case 17011: return String(localized: "There's no Noct account with this email. Sign up to create one.")
        case 17009: return String(localized: "Wrong password. Try again or reset your password.")
        case 17004: return String(localized: "Email or password is incorrect. No account yet? Sign up.")
        case 17008: return String(localized: "That email address doesn't look right.")
        case 17007: return String(localized: "An account with this email already exists. Try logging in.")
        case 17026: return String(localized: "Password is too weak. Use at least 8 characters with letters and numbers.")
        case 17010: return String(localized: "Too many attempts. Please wait a few minutes and try again.")
        case 17020: return String(localized: "No internet connection. Check your connection and try again.")
        case 17005: return String(localized: "This account has been disabled.")
        case 17014: return String(localized: "For security, please log out and log in again, then retry.")
        case 17012: return String(localized: "An account with this email already exists. Log in with your email and password.")
        default: return String(localized: "Something went wrong. Please try again.")
        }
    }
    
    func isValidUsername(_ name: String) -> Bool {
        name.range(of: "^[A-Za-z0-9_.]{3,20}$", options: .regularExpression) != nil
            && !NoctFilter.hasObjectionable(name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: ".", with: " "))
            && !NoctFilter.hasObjectionable(name)
    }
    
    /// Kullanıcı adı müsait mi? (kayıtta ve profil düzenlemede canlı kontrol)
    func checkUsername(_ raw: String) async -> UsernameStatus {
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return .empty }
        if !isValidUsername(name) { return .invalid }
        let lower = name.lowercased()
        if let me = currentUser, me.username.lowercased() == lower { return .current }
        guard let doc = try? await db.collection("usernames").document(lower).getDocument() else { return .checking }
        return doc.exists ? .taken : .available
    }
    
    /// Kullanıcı adını değiştir (eski rezervasyon bırakılır, yenisi alınır)
    func changeUsername(to raw: String) async -> String? {
        guard let me = currentUser else { return String(localized: "You're not signed in.") }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isValidUsername(name) else { return String(localized: "Username must be 3-20 characters: letters, numbers, _ and . only.") }
        if name == me.username { return nil }
        let lower = name.lowercased()
        let oldLower = me.username.lowercased()
        let batch = db.batch()
        if lower != oldLower {
            if let d = try? await db.collection("usernames").document(lower).getDocument(), d.exists {
                return String(localized: "This username is taken.")
            }
            batch.setData(["uid": me.id], forDocument: db.collection("usernames").document(lower))
            // Eski rezervasyon bana aitse bırak
            if let old = try? await db.collection("usernames").document(oldLower).getDocument(), old.exists,
               (old.data()?["uid"] as? String) == me.id {
                batch.deleteDocument(old.reference)
            }
        }
        batch.updateData(["username": name, "usernameLower": lower], forDocument: db.collection("users").document(me.id))
        do {
            try await batch.commit()
            currentUser?.username = name
            currentUser?.usernameLower = lower
            syncSearchKeys(force: true)
            return nil
        } catch {
            return String(localized: "Could not change username. Please try again.")
        }
    }
    
    func sendPasswordReset(email: String) async -> String? {
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard e.contains("@") else { return String(localized: "Enter the email you signed up with.") }
        do {
            try await auth.sendPasswordReset(withEmail: e)
            return nil
        } catch {
            return friendlyAuthError(error)
        }
    }
    
    /// Hesabın e-posta adresi (doğrulama bandında gösterilir)
    var accountEmail: String { auth.currentUser?.email ?? "" }
    
    func resendVerificationEmail() async -> String? {
        guard let u = auth.currentUser else { return String(localized: "You're not signed in.") }
        do {
            try await u.sendEmailVerification()
            return nil
        } catch {
            return friendlyAuthError(error)
        }
    }
    
    /// Kullanıcı e-postadaki linke tıkladı mı? Firebase'den yeniden kontrol eder
    func refreshEmailVerification() async {
        guard let u = auth.currentUser else { return }
        try? await u.reload()
        let verified = auth.currentUser?.isEmailVerified ?? false
        emailVerified = verified
        if verified, currentUser?.isEmailVerified == false, let uid = currentUser?.id {
            currentUser?.isEmailVerified = true
            db.collection("users").document(uid).updateData(["isEmailVerified": true]) { _ in }
        }
    }
    
    func signUp(user: User, pass: String, fullName: String = "") async {
        authError = ""
        isLoadingAuth = true
        if user.age < 17 {
            authError = String(localized: "You must be 17 or older to join Noct.")
            isLoadingAuth = false
            return
        }
        
        // Kullanıcı adı: 3-20 karakter; harf, rakam, "_" ve "."
        // Ad-soyad ve telefon kayıtta istenmez (hızlı kayıt); ilk rezervasyonda alınır
        let cleanFullName = String(fullName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        
        let name = user.username.trimmingCharacters(in: .whitespacesAndNewlines)
        if !isValidUsername(name) {
            authError = String(localized: "Username must be 3-20 characters: letters, numbers, _ and . only.")
            isLoadingAuth = false
            return
        }
        let lower = name.lowercased()
        
        // Kullanıcı adı daha önce alınmış mı?
        if let existing = try? await db.collection("usernames").document(lower).getDocument(), existing.exists {
            authError = String(localized: "This username is taken. Try another one.")
            isLoadingAuth = false
            return
        }
        
        // Kayıt sırasında otomatik "varsayılan kullanıcı" oluşmasını engeller
        isSigningUp = true
        defer { isSigningUp = false }
        do {
            let res = try await auth.createUser(withEmail: user.email.trimmingCharacters(in: .whitespacesAndNewlines), password: pass)
            var newUser = user
            newUser.id = res.user.uid
            newUser.username = name
            newUser.usernameLower = lower
            newUser.noctScore = 100
            
            // Profil ve kullanıcı adı rezervasyonu birlikte yazılır (biri başarısızsa ikisi de yazılmaz)
            let batch = db.batch()
            let userRef = db.collection("users").document(newUser.id)
            // Herkese açık profil (e-posta, telefon, doğum tarihi YOK)
            let publicDict = try publicDictionary(for: newUser)
            batch.setData(publicDict, forDocument: userRef)
            // Özel bilgiler: sadece kullanıcının kendisi okuyabilir
            var privateData = privateDictionary(for: newUser)
            if !cleanFullName.isEmpty { privateData["fullName"] = cleanFullName }
            batch.setData(privateData, forDocument: userRef.collection("private").document("profile"))
            batch.setData(["uid": newUser.id], forDocument: db.collection("usernames").document(lower))
            do {
                try await batch.commit()
                // Doğrulama e-postası + kayıt sonrası tanıtım ekranları
                try? await res.user.sendEmailVerification()
                emailVerified = false
                showOnboarding = true
            } catch {
                // Profil yazılamadıysa yarım kalan hesabı geri al
                try? await res.user.delete()
                authError = String(localized: "Sign up couldn't be completed. The username may have just been taken, please try again.")
                isLoadingAuth = false
            }
        } catch {
            authError = friendlyAuthError(error)
            isLoadingAuth = false
        }
    }
    
    func logout() {
        // Önce mekândan ve radardan düzgünce çık
        if let v = currentVenueId { forceCheckout(venueId: v) }
        if isRadarActive { updateRadarStatus(isActive: false) }
        cancelPendingCheckIn()
        for l in safetyWatchListeners.values { l.remove() }
        safetyWatchListeners = [:]; watchingSafety = []
        setSafetyBackgroundLocation(false)
        if let uid = currentUser?.id { removePushToken(uid: uid); clearTopics(uid: uid) }
        try? auth.signOut()
        #if canImport(GoogleSignIn)
        GIDSignIn.sharedInstance.signOut()
        #endif
        needsProfileSetup = false
        currentUser = nil
        isGuest = true
    }
    
    // MARK: - DATA FETCHING (User Listener)
    func listenToUser(uid: String) {
        // Başka bir hesaba geçildiyse eski hesabın dinleyicilerini kapat
        if listenedUid != nil && listenedUid != uid { detachUserListeners() }
        userListener?.remove()
        userListener = db.collection("users").document(uid).addSnapshotListener { [weak self] snapshot, error in
            guard let self = self else { return }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                
                if let doc = snapshot, doc.exists, var user = try? doc.data(as: User.self) {
                    // Hassas alanlar ayrı kayıtlardan gelir (konum/mekân: presence, geçmiş/engeller: private/state)
                    if let p = self.selfPresenceRaw { NoctUserSplit.apply(p, to: &user, keys: NoctUserSplit.presenceKeys) }
                    if let st = self.selfStateRaw { NoctUserSplit.apply(st, to: &user, keys: NoctUserSplit.stateKeys) }
                    if let so = self.selfSocialRaw { NoctUserSplit.apply(so, to: &user, keys: NoctUserSplit.socialKeys) }
                    if let ca = self.selfCardRaw { NoctUserSplit.apply(ca, to: &user, keys: NoctUserSplit.cardKeys) }
                    self.isLoadingAuth = false
                    let previous = self.currentUser
                    if let prev = previous, prev.id == user.id { user.ownedBusinesses = prev.ownedBusinesses }
                    let isFirstLoad = (self.listenedUid != uid)
                    
                    self.currentUser = user
                    self.ensureVenuesLoaded(user.followedVenues ?? [])
                    // Gizli moddayken bulunduğum mekân sunucuya yazılmaz, sadece bu telefonda tutulur
                    self.syncCurrentVenue(from: user)
                    self.isGuest = false
                    
                    // Eski hesaplarda e-posta/doğum tarihi herkese açık dokümandaydı: özel alana taşı
                    let raw = doc.data() ?? [:]
                    if (raw["email"] != nil || raw["birthDate"] != nil || raw["gender"] != nil) && self.migratedUid != uid {
                        self.migratedUid = uid
                        self.migratePrivateFields(uid: uid, user: user, raw: raw)
                    }
                    // Eski hesaplarda hakkında / ilgi alanları / semtler herkese açık kayıttaydı: profil kartına taşı
                    if self.cardMigratedUid != uid, raw.keys.contains(where: { NoctUserSplit.cardKeys.contains($0) || $0.hasPrefix("rhythm") }) {
                        self.cardMigratedUid = uid
                        self.migrateCardFields(uid: uid, raw: raw)
                    }
                    // Eski hesaplarda konum, mekân, geçmiş ve engeller herkese açık kayıttaydı: ayrı kayıtlara taşı
                    if self.splitMigratedUid != uid, raw.keys.contains(where: { NoctUserSplit.movedKeys.contains($0) }) {
                        self.splitMigratedUid = uid
                        self.migrateSplitFields(uid: uid, raw: raw)
                    }
                    
                    // Sadece ilk girişte bir kez kurulanlar
                    if isFirstLoad {
                        self.listenedUid = uid
                        self.listenToMySplitDocs(uid: uid)
                        self.fetchGlobalMapData()
                        self.listenToMoments()
                        self.listenToChatSummaries()
                        self.sendPresence()
                        self.listenToMyPhotos()
                        self.emailVerified = self.auth.currentUser?.isEmailVerified ?? true
                        self.checkAdmin(uid)
                        self.listenToMyReservations()
                        Task { let c = await self.loadSavedContact(); self.hasContactInfo = c.name.count >= 2 && noctPhoneLooksValid(c.phone) }
                        // Eski hesaplarda arama alanı yoksa ekle
                        if user.usernameLower == nil {
                            self.db.collection("users").document(uid).updateData(["usernameLower": user.username.lowercased()])
                        }
                        // Yönettiğim mekânlar + ekip davetleri (haritadaki mekân verisinden)
                        self.refreshMyVenues()
                        self.listenToMyClaims()
                        self.listenToSupport(uid: uid)
                        self.checkBanned(uid)
                    }
                    
                    self.socialListsChanged(from: previous, to: user, force: isFirstLoad)
                    self.scheduleFriendsViewSync()
                    
                } else if self.auth.currentUser != nil && snapshot?.exists == false {
                    let providers = self.auth.currentUser?.providerData.map(\.providerID) ?? []
                    if providers.contains("apple.com") || providers.contains("google.com") {
                        // Apple/Google ile ilk giriş: profil kurulumu (kullanıcı adı, doğum tarihi…)
                        self.needsProfileSetup = true
                        self.isLoadingAuth = false
                    } else if !self.isSigningUp {
                        self.createDefaultUser(uid: uid, email: self.auth.currentUser?.email ?? "")
                        self.isLoadingAuth = false
                    }
                } else {
                    self.isGuest = true
                    self.fetchGlobalMapData()
                    self.isLoadingAuth = false
                }
            }
        }
    }
    
    func fetchFriendsData(friendIds: [String]) {
        // Aynı arkadaşlar zaten canlı dinleniyorsa yeniden okuma (dinleyici zaten güncel tutuyor)
        if !friendsListeners.isEmpty && Set(friendIds) == Set(listenedFriendIds) { return }
        friendsListeners.forEach { $0.remove() }
        friendsListeners = []; friendsByChunk = [:]; friendPresence = [:]
        listenedFriendIds = friendIds
        if friendIds.isEmpty { self.friends = []; return }
        // Arkadaşlar canlı izlenir: profil (users) + nerede / online (presence). Firestore 10'luk parça sınırı için bölünür.
        let chunks = stride(from: 0, to: friendIds.count, by: 10).map { Array(friendIds[$0..<min($0 + 10, friendIds.count)]) }
        for (i, chunk) in chunks.enumerated() {
            let l = db.collection("users").whereField(FieldPath.documentID(), in: chunk).addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor [weak self] in
                    guard let self = self, let docs = snap?.documents else { return }
                    self.friendsByChunk[i] = docs.compactMap { try? $0.data(as: User.self) }
                    self.recomputeFriends()
                }
            }
            friendsListeners.append(l)
            let p = db.collection("presence").whereField(FieldPath.documentID(), in: chunk).addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor [weak self] in
                    guard let self = self, let docs = snap?.documents else { return }
                    for id in chunk { self.friendPresence[id] = nil }
                    for d in docs { self.friendPresence[d.documentID] = d.data() }
                    self.recomputeFriends()
                }
            }
            friendsListeners.append(p)
        }
        listenToFriendViews()
    }
    
    // "Buradayım" sinyali: uygulama açıkken 4 dakikada bir (gizliysen yazılmaz)
    func sendPresence() {
        guard let me = currentUser, me.showOnline != false else { return }
        writeMe(["lastSeenAt": FieldValue.serverTimestamp()])
    }
    
    // Gizlilik: online durumunu ve son görülmeyi arkadaşlardan gizle / göster
    func setOnlineVisibility(_ visible: Bool) {
        guard currentUser != nil else { return }
        currentUser?.showOnline = visible
        if !visible && isRadarActive { updateRadarStatus(isActive: false) }
        var data: [String: Any] = ["showOnline": visible]
        if visible {
            data["lastSeenAt"] = FieldValue.serverTimestamp()
            // Gizli moddayken girdiğim mekân: sunucu tekrar doğrulasın (konumla) ve görünür olsun
            if let v = currentVenueId, ghostVenueId == v, currentUser?.hideVenues != true { ghostVenueId = nil; Task { [weak self] in await self?.serverRevealVenue(v) } }
        } else {
            // Çevrimiçi, son görülme ve bulunduğum mekân profilimden tamamen silinir (sadece telefonda kalır)
            data["lastSeenAt"] = FieldValue.delete()
            if let v = currentVenueId { ghostVenueId = v }
            data["currentVenueId"] = FieldValue.delete()
            data["checkInAt"] = FieldValue.delete()
        }
        writeMe(data)
    }
    
    func fetchRequestsData(ids: [String]) {
        if ids.isEmpty { self.pendingRequests = []; return }
        if Set(ids) == Set(pendingRequests.map(\.id)) && !throttle("requests", every: 300) { return }
        let chunks = stride(from: 0, to: ids.count, by: 10).map { Array(ids[$0..<min($0 + 10, ids.count)]) }
        Task {
            var result: [User] = []
            for chunk in chunks {
                if let s = try? await db.collection("users").whereField(FieldPath.documentID(), in: chunk).getDocuments() {
                    result += s.documents.compactMap { try? $0.data(as: User.self) }
                }
            }
            self.pendingRequests = result
        }
    }

    // MARK: - OTHER FUNCTIONS
    func safeHandleRadar(active: Bool) { handleRadarAuto(active: active) }
    
    /// E-postasını 3 günde doğrulamayan (şifreli) hesap: doğrulayana kadar uygulama kilitli
    var emailGateActive: Bool {
        guard !isGuest, let u = currentUser, !emailVerified, usesPasswordSignIn else { return false }
        return u.joinDate < Date().addingTimeInterval(-3 * 86400)
    }

    /// Şifreyle giriş yapan hesap mı (silerken şifre sorulur)
    var usesPasswordSignIn: Bool {
        let p = signInProviders
        return p.contains("password") && !p.contains("apple.com") && !p.contains("google.com")
    }

    /// nil = silindi; değilse kullanıcıya gösterilecek hata
    @discardableResult
    func deleteAccount(password: String? = nil) async -> String? {
        guard let uid = currentUser?.id else { return nil }
        authError = ""
        if usesPasswordSignIn && (password ?? "").isEmpty { return String(localized: "Enter your password to delete your account.") }
        // Önce yeniden doğrulama (şifre / Apple / Google). Olmazsa hiçbir şey silinmez.
        guard await reauthenticateForDeletion(password: password) else {
            let msg = !authError.isEmpty ? authError : (usesPasswordSignIn ? String(localized: "Wrong password. Please try again.") : String(localized: "Couldn't confirm it's you. Please try again."))
            authError = ""
            return msg
        }
        isLoadingAuth = true
        if let v = currentVenueId { forceCheckout(venueId: v) }
        if isRadarActive { updateRadarStatus(isActive: false) }
        // Doküman silinince "varsayılan kullanıcı" yeniden oluşmasın diye dinleyiciyi önce kapat
        userListener?.remove(); userListener = nil
        let lowerName = currentUser?.username.lowercased() ?? ""
        await removeContactIndex(uid: uid)
        removePushToken(uid: uid)
        clearTopics(uid: uid)
        await cleanupUserData(uid: uid)
        if !lowerName.isEmpty { try? await db.collection("usernames").document(lowerName).delete() }
        try? await db.collection("users").document(uid).collection("private").document("profile").delete()
        try? await db.collection("users").document(uid).delete()
        if let user = auth.currentUser { try? await user.delete() }
        // Veriler silindi: oturumu kapat ve uygulamayı ilk indirilmiş haline döndür
        logout()
        isLoadingAuth = false
        UserDefaults.standard.set(false, forKey: "noct.introSeen")
        return nil
    }
    
    // Hesap silinirken kullanıcının diğer verilerini temizler
    private func cleanupUserData(uid: String) async {
        guard let me = currentUser else { return }
        let batch = NoctChunkBatch(db)
        
        // 1) Arkadaş listelerinden ve isteklerden çık
        // (tek tek yazılır: bir arkadaşın hesabı yoksa diğerleri etkilenmesin)
        let others = Set(me.friends + me.incomingRequests + me.outgoingRequests)
        for other in others {
            try? await db.collection("social").document(other).updateData([
                "friends": FieldValue.arrayRemove([uid]),
                "incomingRequests": FieldValue.arrayRemove([uid]),
                "outgoingRequests": FieldValue.arrayRemove([uid])
            ])
        }
        // Önce dinlemeyi bırak: silinen kaydı "yeni hesap" sanıp yeniden açmasın
        selfSocialListener?.remove(); selfSocialListener = nil
        selfCardListener?.remove(); selfCardListener = nil
        try? await db.collection("social").document(uid).delete()
        
        // 2) Kendi moment'leri
        if let s = try? await db.collection("moments").whereField("userId", isEqualTo: uid).getDocuments() {
            for d in s.documents {
                batch.deleteDocument(d.reference.collection("full").document("img"))
                batch.deleteDocument(d.reference)
            }
        }
        // 3) Kendi planları sil, katıldığı planlardan çık
        if let s = try? await db.collection("plans").whereField("userId", isEqualTo: uid).getDocuments() {
            for d in s.documents { batch.deleteDocument(d.reference) }
        }
        if let s = try? await db.collection("plans").whereField("attendees", arrayContains: uid).getDocuments() {
            for d in s.documents where (d.data()["userId"] as? String) != uid {
                batch.updateData(["attendees": FieldValue.arrayRemove([uid])], forDocument: d.reference)
            }
        }
        // 4) Kalpler ve eşleşmeler
        if let s = try? await db.collection("likes").whereField("from", isEqualTo: uid).getDocuments() {
            for d in s.documents { batch.deleteDocument(d.reference) }
        }
        if let s = try? await db.collection("likes").whereField("to", isEqualTo: uid).getDocuments() {
            for d in s.documents { batch.deleteDocument(d.reference) }
        }
        if let s = try? await db.collection("matches").whereField("participants", arrayContains: uid).getDocuments() {
            for d in s.documents { batch.deleteDocument(d.reference) }
        }
        // 5) Rezervasyonlar ve mekân başvuruları (ad-soyad ve telefon içerdiği için)
        if let s = try? await db.collectionGroup("reservations").whereField("userId", isEqualTo: uid).getDocuments() {
            for d in s.documents { batch.deleteDocument(d.reference) }
        }
        if let s = try? await db.collection("venueClaims").whereField("userId", isEqualTo: uid).getDocuments() {
            for d in s.documents {
                if let docs = try? await d.reference.collection("docs").getDocuments() { for x in docs.documents { batch.deleteDocument(x.reference) } }
                batch.deleteDocument(d.reference)
            }
        }
        // Noct ekibiyle yazışmalar
        let thread = db.collection("support").document(uid)
        if let ms = try? await thread.collection("messages").getDocuments() { for m in ms.documents { batch.deleteDocument(m.reference) } }
        batch.deleteDocument(thread)
        // 5b) Profil fotoğrafları
        if let s = try? await db.collection("users").document(uid).collection("photos").getDocuments() {
            for d in s.documents { batch.deleteDocument(d.reference) }
        }
        await batch.commit()
        
        // 6) Mekânlar silinmez: sahibiysem sahipsiz kalır, ekipteysem ekipten çıkarım, davetleri reddederim
        for biz in me.ownedBusinesses {
            let ref = db.collection("businesses").document(biz.id)
            if biz.ownerId == uid {
                try? await ref.updateData(["ownerId": ""])
            } else {
                try? await ref.updateData([FieldPath(["team", uid]): FieldValue.delete(),
                                           FieldPath(["teamIds"]): FieldValue.arrayRemove([uid]),
                                           FieldPath(["teamChange"]): ["uid": uid]])
            }
        }
        for biz in venueInvites { _ = await declineTeamInvite(biz) }

        // 6b) Ayrı gizlilik kayıtları: sunucudaki check-in kaydı, konum/durum, özel durum, arkadaş görünümü, koyduğum engeller
        _ = await serverCall("forgetActivity", ref: [:])
        try? await db.collection("presence").document(uid).delete()
        try? await db.collection("users").document(uid).collection("private").document("state").delete()
        try? await db.collection("friendsView").document(uid).delete()
        if let bl = try? await db.collection("blocks").whereField("users", arrayContains: uid).getDocuments() {
            for d in bl.documents where (d.data()["by"] as? String) == uid { try? await d.reference.delete() }
        }

        // 7) Güvenli gece, sanatçı profili (+ duyuruları) ve sanatçı başvuruları
        try? await db.collection("users").document(uid).collection("safety").document("current").delete()
        try? await NoctUserSplit.cardRef(uid).delete()
        if let cs = try? await db.collection("creators").whereField("ownerId", isEqualTo: uid).getDocuments() {
            for c in cs.documents {
                if let ann = try? await c.reference.collection("announcements").getDocuments() {
                    for a in ann.documents { try? await a.reference.delete() }
                }
                try? await c.reference.delete()
            }
        }
        if let cl = try? await db.collection("creatorClaims").whereField("userId", isEqualTo: uid).getDocuments() {
            for c in cl.documents { try? await c.reference.delete() }
        }
    }
    
    
    func searchUser(username: String) {
        friendMessage = nil
        let q = username.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.replacingOccurrences(of: "@", with: "").isEmpty else { userSearchResults = []; hasSearchedUsers = false; return }
        let myId = currentUser?.id
        // Kullanıcı adında VE görünen adda arar (Türkçe karakter farkı yok, kelime başlarından)
        Task { @MainActor in
            let found = await NoctSearch.people(q, limit: 25)
            let list = await self.withFriendLists(found.filter { $0.id != myId && !self.isBlockedEitherWay($0) })
            self.userSearchResults = NoctSearch.rank(list, query: q, me: self.currentUser)
            self.hasSearchedUsers = true
        }
    }
    
    /// Arama sonuçlarındaki kişilerin arkadaş listeleri (ortak arkadaş için). Liste ayrı kayıtta:
    /// "sadece arkadaşlar" profilinde okunamaz, o kişide ortak arkadaş gösterilmez.
    private func withFriendLists(_ users: [User]) async -> [User] {
        let need = users.prefix(15).map(\.id).filter { friendListCache[$0] == nil }
        if !need.isEmpty {
            let loaded = await withTaskGroup(of: (String, [String]).self) { group in
                for id in need {
                    group.addTask {
                        let snap = try? await Firestore.firestore().collection("social").document(id).getDocument()
                        return (id, (snap?.data()?["friends"] as? [String]) ?? [])
                    }
                }
                var out: [String: [String]] = [:]
                for await (id, f) in group { out[id] = f }
                return out
            }
            friendListCache.merge(loaded) { _, new in new }
        }
        return users.map { u in
            var x = u
            if let f = friendListCache[u.id] { x.friends = f }
            return x
        }
    }

    func clearUserSearch() {
        userSearchResults = []
        hasSearchedUsers = false
        friendMessage = nil
    }
    
    // Arkadaş listesini ve isteklerini yeniler (NoctNoct sekmesi açılınca çağrılır)
    func refreshFriends() {
        guard let u = currentUser else { return }
        fetchFriendsData(friendIds: u.friends)
        fetchRequestsData(ids: u.incomingRequests)
    }
    
    func sendFriendRequest(to userId: String) {
        guard let me = currentUser, userId != me.id else { return }
        // Sanatçı arkadaşlık isteklerini kapattıysa sadece takip edilebilir
        if let a = artist(of: userId), a.friendRequestsOff == true, !me.incomingRequests.contains(userId) {
            friendMessage = String(localized: "This artist only accepts followers.")
            return
        }
        if (me.blocked ?? []).contains(userId) { return }
        if me.friends.contains(userId) || me.outgoingRequests.contains(userId) { return }
        // Karşı taraf zaten bana istek attıysa doğrudan kabul et
        if me.incomingRequests.contains(userId) { acceptFriendRequest(userId: userId); return }
        friendMessage = nil
        let batch = db.batch()
        batch.updateData(["outgoingRequests": FieldValue.arrayUnion([userId])], forDocument: db.collection("social").document(me.id))
        batch.updateData(["incomingRequests": FieldValue.arrayUnion([me.id])], forDocument: db.collection("social").document(userId))
        batch.commit { [weak self] error in
            Task { @MainActor [weak self] in
                if let error = error { self?.friendMessage = String(localized: "Could not send request: \(error.localizedDescription)") }
                else { self?.notify("friendRequest", to: [userId]) }
            }
        }
    }
    
    func acceptFriendRequest(userId: String) {
        guard let myId = currentUser?.id else { return }
        friendMessage = nil
        let batch = db.batch()
        batch.updateData(["incomingRequests": FieldValue.arrayRemove([userId]), "friends": FieldValue.arrayUnion([userId])], forDocument: db.collection("social").document(myId))
        batch.updateData(["outgoingRequests": FieldValue.arrayRemove([myId]), "friends": FieldValue.arrayUnion([myId])], forDocument: db.collection("social").document(userId))
        batch.commit { [weak self] error in
            Task { @MainActor [weak self] in
                if let error = error { self?.friendMessage = String(localized: "Could not accept request: \(error.localizedDescription)") }
                else { self?.notify("friendAccepted", to: [userId]) }
            }
        }
    }
    
    func rejectFriendRequest(userId: String) {
        guard let myId = currentUser?.id else { return }
        let batch = db.batch()
        batch.updateData(["incomingRequests": FieldValue.arrayRemove([userId])], forDocument: db.collection("social").document(myId))
        batch.updateData(["outgoingRequests": FieldValue.arrayRemove([myId])], forDocument: db.collection("social").document(userId))
        batch.commit { [weak self] error in
            if let error = error {
                Task { @MainActor [weak self] in self?.friendMessage = String(localized: "Could not decline request: \(error.localizedDescription)") }
            }
        }
    }
    
    func createPlan(venueId: String, venueName: String, date: Date, eventId: String? = nil, eventTitle: String? = nil,
                    note: String = "", invited: [String] = [], onlyInvited: Bool = false, options: [String] = [], joinWindow: TimeInterval? = nil) {
        guard let u = currentUser else { return }
        var plan = NoctPlan(userId: u.id, username: u.username, userImg: u.profileImgBase64, venueId: venueId, venueName: venueName, date: date, attendees: [u.id], creationDate: Date())
        plan.eventId = eventId
        plan.eventTitle = eventTitle
        let n = NoctFilter.clean(note.trimmingCharacters(in: .whitespacesAndNewlines))
        plan.note = n.isEmpty ? nil : String(n.prefix(200))
        plan.invited = invited.isEmpty ? nil : invited
        plan.onlyInvited = onlyInvited ? true : nil
        var seen = Set<String>()
        plan.visibleTo = ([u.id] + (onlyInvited ? [] : u.friends) + invited).filter { seen.insert($0).inserted }
        // Katılım süresi: dolunca kimse katılmadıysa plan sadece kurana görünür (arkadaşların listesi kalabalıklaşmasın)
        if let w = joinWindow { plan.joinBy = min(date, Date().addingTimeInterval(w)) }
        if options.count >= 2 { plan.options = Array(options.prefix(5)); plan.votes = [u.id: options[0]] }
        let pid = plan.id
        try? db.collection("plans").document(plan.id).setData(from: plan) { [weak self] error in
            guard error == nil, !invited.isEmpty else { return }
            Task { @MainActor [weak self] in self?.notify("planInvite", to: invited, ref: ["planId": pid]) }
        }
    }
    
    // MARK: - PLAN OYLAMASI
    /// Oy ver (aynı mekâna tekrar basınca oy geri alınır)
    func votePlan(_ plan: NoctPlan, venueId: String) {
        guard let me = currentUser?.id else { return }
        let ref = db.collection("plans").document(plan.id)
        let current = plan.votes?[me]
        var votes = plan.votes ?? [:]
        if current == venueId {
            votes[me] = nil
            ref.updateData([FieldPath(["votes", me]): FieldValue.delete()]) { _ in }
        } else {
            votes[me] = venueId
            ref.updateData([FieldPath(["votes", me]): venueId]) { _ in }
        }
        if let i = friendPlans.firstIndex(where: { $0.id == plan.id }) { friendPlans[i].votes = votes }
        HapticManager.shared.lightImpact()
    }
    
    /// Ekipten biri oylamaya mekân ya da etkinlik ekler (en fazla 5)
    func suggestPlanOption(_ plan: NoctPlan, option: String) {
        var opts = plan.options ?? [plan.venueId]
        guard !opts.contains(option), opts.count < 5 else { return }
        opts.append(option)
        db.collection("plans").document(plan.id).updateData(["options": opts]) { _ in }
        if let i = friendPlans.firstIndex(where: { $0.id == plan.id }) { friendPlans[i].options = opts }
    }
    
    /// Planı kuran kişi oylamayı kapatır; mekân (ve varsa etkinlik) kesinleşir
    func lockPlanOption(_ plan: NoctPlan, option: String) {
        guard currentUser?.id == plan.userId else { return }
        let parts = NoctPlan.optionParts(option)
        guard let spot = activeHotspots.first(where: { $0.id == parts.venue }) else { return }
        let ev = parts.event.flatMap { eid in spot.events.first { $0.id.uuidString == eid } }
        var data: [String: Any] = ["venueId": spot.id, "venueName": spot.name, "options": FieldValue.delete(), "votes": FieldValue.delete()]
        if let ev = ev {
            data["eventId"] = ev.id.uuidString; data["eventTitle"] = ev.title
            if ev.startTime > Date() { data["date"] = ev.startTime }
        } else {
            data["eventId"] = FieldValue.delete(); data["eventTitle"] = FieldValue.delete()
        }
        db.collection("plans").document(plan.id).updateData(data) { _ in }
        if let i = friendPlans.firstIndex(where: { $0.id == plan.id }) {
            friendPlans[i].venueId = spot.id; friendPlans[i].venueName = spot.name
            friendPlans[i].options = nil; friendPlans[i].votes = nil
            friendPlans[i].eventId = ev?.id.uuidString; friendPlans[i].eventTitle = ev?.title
            if let ev = ev, ev.startTime > Date() { friendPlans[i].date = ev.startTime }
        }
        let label = ev.map { "\($0.title) @ \(spot.name)" } ?? spot.name
        sendPlanMessage(planId: plan.id, text: String(localized: "📍 It's decided: \(label)"))
        HapticManager.shared.simpleSuccess()
    }
    
    /// Önümüzdeki 7 günün etkinlikleri (plan oylaması için)
    func upcomingEventOptions(query: String = "", exclude: Set<String> = []) -> [(spot: NoctSpot, event: NoctEvent, key: String)] {
        let now = Date(), limit = now.addingTimeInterval(7 * 86400)
        let q = query.trimmingCharacters(in: .whitespaces)
        var out: [(spot: NoctSpot, event: NoctEvent, key: String)] = []
        for s in activeHotspots {
            for e in s.events.activeEvents where !e.cancelled && e.endTime > now && e.startTime < limit {
                let key = "\(s.id)#\(e.id.uuidString)"
                if exclude.contains(key) { continue }
                if !q.isEmpty && !e.title.localizedCaseInsensitiveContains(q) && !s.name.localizedCaseInsensitiveContains(q) && !(e.lineup ?? "").localizedCaseInsensitiveContains(q) { continue }
                out.append((s, e, key))
            }
        }
        return out.sorted { $0.event.startTime < $1.event.startTime }
    }
    
    func joinPlan(plan: NoctPlan) {
        guard let u = currentUser else { return }
        leftPlanIds.remove(plan.id)
        db.collection("plans").document(plan.id).updateData(["attendees": FieldValue.arrayUnion([u.id])])
    }

    // MARK: - PLAN = DIŞARIDAYIM
    /// Bu gece bu kişinin katıldığı plan (başlamış olanlar dahil). Varsa kişi "dışarı çıkıyor" sayılır, ayrıca durum seçmesine gerek yok.
    func tonightPlan(for uid: String) -> NoctPlan? {
        let lower = Date().addingTimeInterval(-3 * 3600)
        return visiblePlans.filter { $0.attendees.contains(uid) && $0.date >= lower && $0.date < endOfTonight }
            .sorted { $0.date < $1.date }.first
    }
    /// Aynı saatlere denk gelen (2,5 saatten yakın) katıldığım başka plan. Aynı anda iki yerde olunmaz.
    func conflictingPlan(at date: Date, excluding: String? = nil) -> NoctPlan? {
        guard let me = currentUser?.id else { return nil }
        let lower = Date().addingTimeInterval(-3 * 3600)
        return friendPlans.first { $0.id != excluding && $0.attendees.contains(me) && $0.date > lower
            && abs($0.date.timeIntervalSince(date)) < 2.5 * 3600 }
    }
    /// Başka plana geçerken eskisinden çık (açık olan sohbeti kapatmadan)
    func leaveOtherPlan(_ plan: NoctPlan) {
        guard let me = currentUser?.id else { return }
        db.collection("plans").document(plan.id).updateData(["attendees": FieldValue.arrayRemove([me])])
        if let i = friendPlans.firstIndex(where: { $0.id == plan.id }) { friendPlans[i].attendees.removeAll { $0 == me } }
        sendPlanMessage(planId: plan.id, text: String(localized: "↪️ Switched to another plan"))
    }
    /// "Plana açığım": gecede bir kez, planı olmayan arkadaşlara (en fazla 20) haber ver
    func announceOpenToPlans() {
        guard let me = currentUser else { return }
        let cal = Calendar.current
        let nightStart = cal.date(byAdding: .hour, value: -6, to: Date()) ?? Date()
        let night = nightStart.formatted(.iso8601.year().month().day())
        let key = "noct.openPing.\(me.id)"
        guard UserDefaults.standard.string(forKey: key) != night else { return }
        let picks = friends.filter { tonightPlan(for: $0.id) == nil && $0.activeTonightOption != .chill }
            .sorted { ($0.lastSeenAt ?? .distantPast) > ($1.lastSeenAt ?? .distantPast) }
            .prefix(20).map(\.id)
        guard !picks.isEmpty else { return }
        UserDefaults.standard.set(night, forKey: key)
        // Durum önce sunucuya yazılsın (sunucu "gerçekten plana açık mı" diye bakar)
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.notify("openToPlans", to: Array(picks)) }
    }
    
    func sendPlanMessage(planId: String, text: String) {
        guard let u = currentUser else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var msg = NoctMessage(senderId: u.id, text: String(t.prefix(1000)), timestamp: Date())
        msg.senderName = u.username
        try? db.collection("plans").document(planId).collection("messages").document(msg.id).setData(from: msg)
        // Son mesaj plan belgesine de yazılır: NoctNoct'ta sohbet listesinde görünür
        db.collection("plans").document(planId).updateData([
            "lastMessageAt": FieldValue.serverTimestamp(), "lastPreview": String(t.prefix(80)),
            "lastSenderId": u.id, "lastSenderName": u.username
        ]) { _ in }
        markPlanSeen(planId)
        notify("planMessage", ref: ["planId": planId, "preview": String(t.prefix(100))])
    }
    
    /// Ekranda gösterilecek planlar: bitmemiş (başlangıçtan en fazla 3 saat geçmiş) ve tarihe göre sıralı
    var visiblePlans: [NoctPlan] {
        let cutoff = Date().addingTimeInterval(-3600)
        let me = currentUser?.id ?? ""
        let left = leftPlanIds
        return friendPlans.filter { $0.date > cutoff && !(left.contains($0.id) && !$0.attendees.contains(me)) }.sorted { $0.date < $1.date }
    }
    
    // MARK: - GECE ANILARI
    /// Katıldığım ve zamanı geçmiş planlar (anılar)
    func loadPastPlans(force: Bool = false) {
        guard let uid = currentUser?.id, throttle("pastPlans", every: 900, force: force) else { return }
        Task {
            guard let s = try? await db.collection("plans").whereField("attendees", arrayContains: uid).getDocuments() else { return }
            let cutoff = Date().addingTimeInterval(-3600)
            let list = s.documents.compactMap { try? $0.data(as: NoctPlan.self) }
                .filter { $0.date <= cutoff }
                .sorted { $0.date > $1.date }
            self.pastPlans = Array(list.prefix(30))
        }
    }
    
    /// Plandaki bir kişinin adı ve fotoğrafı
    func personInfo(_ uid: String, in plan: NoctPlan) -> (name: String, img: String) {
        if uid == currentUser?.id { return (String(localized: "You"), currentUser?.profileImgBase64 ?? "") }
        if let f = friends.first(where: { $0.id == uid }) { return (f.username, f.profileImgBase64) }
        if uid == plan.userId { return (plan.username, plan.userImg) }
        return (String(localized: "Friend"), "")
    }
    
    /// Dün gece (son 18 saat içinde) katıldığım plan
    var lastNightPlan: NoctPlan? {
        pastPlans.first { Date().timeIntervalSince($0.date) < 18 * 3600 }
    }
    
    /// En çok birlikte çıktığım arkadaşlar
    var nightCrew: [CrewMate] {
        guard let me = currentUser?.id else { return [] }
        var counts: [String: Int] = [:]
        for p in pastPlans {
            for uid in p.attendees where uid != me { counts[uid, default: 0] += 1 }
        }
        return friends.compactMap { f in counts[f.id].map { CrewMate(user: f, nights: $0) } }
            .sorted { $0.nights > $1.nights }
    }
    
    /// Vazgeçtiğim planlar: listelerimde bir daha görünmez (tekrar katılırsam geri gelir)
    var leftPlanIds: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "noct.leftPlans") ?? []) }
        set { UserDefaults.standard.set(Array(newValue.suffix(200)), forKey: "noct.leftPlans") }
    }

    func leavePlan(_ plan: NoctPlan) {
        guard let me = currentUser?.id else { return }
        leftPlanIds.insert(plan.id)
        // Ekranda hemen kalksın
        friendPlans.removeAll { $0.id == plan.id }
        let live = recentPlans.first(where: { $0.id == plan.id }) ?? plan
        if live.attendees.filter({ $0 != me }).isEmpty {
            // Plandaki son kişi bendim: herkes vazgeçti, plan tamamen kalkar
            db.collection("plans").document(plan.id).delete { _ in }
        } else {
            db.collection("plans").document(plan.id).updateData(["attendees": FieldValue.arrayRemove([me])])
        }
        planChatListener?.remove(); planChatListener = nil
        planChatMessages = []
    }
    
    /// Sadece planı kuran kişi iptal edebilir
    func cancelPlan(_ plan: NoctPlan) {
        guard currentUser?.id == plan.userId else { return }
        db.collection("plans").document(plan.id).delete()
        friendPlans.removeAll { $0.id == plan.id }
    }
    
    func inviteToPlan(_ plan: NoctPlan, ids: [String]) {
        guard !ids.isEmpty else { return }
        let pid = plan.id
        db.collection("plans").document(plan.id).updateData(["invited": FieldValue.arrayUnion(ids), "visibleTo": FieldValue.arrayUnion(ids)]) { [weak self] error in
            guard error == nil else { return }
            Task { @MainActor [weak self] in self?.notify("planInvite", to: ids, ref: ["planId": pid]) }
        }
    }
    
    func stopPlanChat() { planChatListener?.remove(); planChatListener = nil }

    func listenToPlanChat(planId: String) {
        planChatMessages = []
        planChatListener?.remove()
        planChatListener = db.collection("plans").document(planId).collection("messages").order(by: "timestamp", descending: true).limit(to: 200).addSnapshotListener { s, _ in
            Task { @MainActor [weak self] in
                guard let self = self, let docs = s?.documents else { return }
                self.planChatMessages = docs.compactMap { try? $0.data(as: NoctMessage.self) }.sorted { $0.timestamp < $1.timestamp }
                self.markPlanSeen(planId)
            }
        }
    }
    
    func listenToFriendPlans() {
        guard let myId = currentUser?.id else { return }
        plansListener?.remove(); plansListener2?.remove()
        planRaw = [:]
        let since = Date().addingTimeInterval(-24 * 3600)
        // Sadece görmeye iznim olan planlar okunur: görebilecekler listesinde olduklarım + katıldıklarım (eski planlar için).
        // Firestore'da iki birleşik dizin gerekir: plans · visibleTo (Arrays) + date (Ascending), plans · attendees (Arrays) + date (Ascending)
        func listen(_ field: String, _ slot: String) -> ListenerRegistration {
            db.collection("plans").whereField(field, arrayContains: myId).whereField("date", isGreaterThan: since)
                .order(by: "date", descending: false).addSnapshotListener { s, _ in
                    Task { @MainActor [weak self] in
                        guard let self = self, let docs = s?.documents else { return }
                        self.planRaw[slot] = docs.compactMap { try? $0.data(as: NoctPlan.self) }
                        self.rebuildPlans()
                    }
                }
        }
        plansListener = listen("visibleTo", "v")
        plansListener2 = listen("attendees", "a")
    }

    private func rebuildPlans() {
        var seen = Set<String>()
        let allPlans = planRaw.values.flatMap { $0 }.filter { seen.insert($0.id).inserted }.sorted { $0.date < $1.date }
        recentPlans = allPlans
        let me = currentUser?.id ?? ""
        let ids = Set((currentUser?.friends ?? []) + [me])
        let left = leftPlanIds
        friendPlans = allPlans.filter { p in
            if left.contains(p.id) && !p.attendees.contains(me) { return false }
            // Herkes vazgeçmiş plan görünmez
            if p.attendees.isEmpty { return false }
            // Katılım süresi doldu ve kurandan başka kimse yok: sadece kurana ve davetlilere görünür
            if p.userId != me && !p.attendees.contains(me) && !(p.invited ?? []).contains(me)
                && p.attendees.count <= 1 && Date() > (p.joinBy ?? p.date) { return false }
            if p.userId == me || p.attendees.contains(me) || (p.invited ?? []).contains(me) { return true }
            return ids.contains(p.userId) && p.onlyInvited != true
        }
        schedulePlanStartReminders()
    }
    
    
    
    // Katılımcı listesi her zaman aynı sırada yazılır (iki taraf da aynı değeri üretir)
    private func chatParticipants(with friendId: String) -> [String] {
        let myId = currentUser?.id ?? ""
        return myId < friendId ? [myId, friendId] : [friendId, myId]
    }
    
    func chatId(with friendId: String) -> String {
        let myId = currentUser?.id ?? ""
        return myId < friendId ? "\(myId)_\(friendId)" : "\(friendId)_\(myId)"
    }
    
    func sendMessage(to friendId: String, text: String, imageBase64: String? = nil, viewOnce: Bool = false) {
        guard let myId = currentUser?.id else { return }
        if text.isEmpty && imageBase64 == nil { return }
        chatError = nil
        let chatRef = db.collection("chats").document(chatId(with: friendId))
        let text = NoctFilter.clean(text)
        var msg = NoctMessage(senderId: myId, text: text, timestamp: Date(), imageBase64: imageBase64)
        if imageBase64 != nil && viewOnce { msg.viewOnce = true }
        
        // 1) Mesajın kendisi (asıl iş): sohbet özetinden bağımsız gönderilir
        do {
            try chatRef.collection("messages").document(msg.id).setData(from: msg) { [weak self] error in
                if let error = error {
                    Task { @MainActor [weak self] in self?.chatError = String(localized: "Message not sent: \(error.localizedDescription)") }
                }
            }
        } catch {
            chatError = String(localized: "Message not sent: \(error.localizedDescription)")
            return
        }
        
        // 2) Sohbet özeti (okunmamış göstergesi için)
        let preview = (imageBase64 != nil && text.isEmpty) ? "Photo" : String(text.prefix(60))
        notify("message", to: [friendId], ref: ["preview": imageBase64 != nil && text.isEmpty ? "📷" : String(text.prefix(100))])
        var summary: [String: Any] = [
            "lastMessageAt": FieldValue.serverTimestamp(),
            "lastSenderId": myId,
            "lastPreview": preview
        ]
        // Katılımcı listesi sadece sohbet ilk kez oluşurken yazılır
        if chatSummaries[chatRef.documentID] == nil { summary["participants"] = chatParticipants(with: friendId) }
        chatRef.setData(summary, merge: true) { [weak self] error in
            if let error = error {
                Task { @MainActor [weak self] in self?.chatError = String(localized: "Chat info not updated: \(error.localizedDescription)") }
            }
        }
    }
    
    // Alıcı "tek seferlik" fotoğrafı açınca: işaretle ve fotoğrafı sunucudan sil
    func markPhotoViewed(friendId: String, messageId: String) {
        let col = db.collection("chats").document(chatId(with: friendId)).collection("messages")
        col.whereField("id", isEqualTo: messageId).getDocuments { snapshot, _ in
            snapshot?.documents.forEach {
                $0.reference.updateData(["viewedAt": FieldValue.serverTimestamp(), "imageBase64": FieldValue.delete()])
            }
        }
    }
    
    // Kendi mesajını sil
    func deleteMessage(friendId: String, messageId: String) {
        let col = db.collection("chats").document(chatId(with: friendId)).collection("messages")
        col.whereField("id", isEqualTo: messageId).getDocuments { snapshot, _ in
            snapshot?.documents.forEach { $0.reference.delete() }
        }
    }
    
    func deletePlanMessage(planId: String, messageId: String) {
        let col = db.collection("plans").document(planId).collection("messages")
        col.whereField("id", isEqualTo: messageId).getDocuments { snapshot, _ in
            snapshot?.documents.forEach { $0.reference.delete() }
        }
    }
    
    // Tüm sohbet özetlerini tek dinleyiciyle takip et
    func listenToChatSummaries() {
        guard let uid = currentUser?.id else { return }
        chatSummariesListener?.remove()
        chatSummariesListener = db.collection("chats").whereField("participants", arrayContains: uid).addSnapshotListener { [weak self] snapshot, _ in
            Task { @MainActor [weak self] in
                guard let self = self, let docs = snapshot?.documents else { return }
                var result: [String: ChatSummary] = [:]
                for d in docs {
                    if var summary = try? d.data(as: ChatSummary.self) {
                        summary.id = d.documentID
                        result[d.documentID] = summary
                    }
                }
                // Bir arkadaş güvenli gece başlattı / bitirdi / yardım istedi (mesajı geldi): kartı hemen yenile
                let fresh = result.values.contains { s in
                    guard s.lastSenderId != uid, let at = s.lastMessageAt, Date().timeIntervalSince(at) < 120,
                          let p = s.lastPreview else { return false }
                    return p.hasPrefix("🛡️") || p.hasPrefix("🏠") || p.hasPrefix("🆘")
                }
                self.chatSummaries = result
                if fresh { self.refreshWatching(force: true) }
            }
        }
    }
    
    // MARK: - MESAJ KUTUSU
    /// Sohbeti sadece benden sil (karşı taraf görmeye devam eder; yeni mesaj gelirse sohbet geri gelir)
    func clearChat(friendId: String) {
        guard let me = currentUser?.id else { return }
        let id = chatId(with: friendId)
        db.collection("chats").document(id).setData(["clearedAt": [me: FieldValue.serverTimestamp()]], merge: true) { _ in }
        if var s = chatSummaries[id] {
            var c = s.clearedAt ?? [:]; c[me] = Date(); s.clearedAt = c
            chatSummaries[id] = s
        }
    }
    
    /// Bu sohbeti en son ne zaman sildim? (arkadaşlık bittiyse o an da sayılır)
    func chatClearedAt(friendId: String) -> Date? {
        guard let me = currentUser?.id, let s = chatSummaries[chatId(with: friendId)] else { return nil }
        return [s.clearedAt?[me], s.endedAt].compactMap { $0 }.max()
    }

    /// Bu sohbetin bildirimleri kapalı mı (sadece benim için)
    func isChatMuted(friendId: String) -> Bool {
        guard let me = currentUser?.id else { return false }
        return chatSummaries[chatId(with: friendId)]?.muted?[me] == true
    }
    func toggleChatMute(friendId: String) {
        guard let me = currentUser?.id else { return }
        let id = chatId(with: friendId)
        let on = !isChatMuted(friendId: friendId)
        db.collection("chats").document(id).setData(["participants": chatParticipants(with: friendId), "muted": [me: on]], merge: true) { _ in }
        var s = chatSummaries[id] ?? ChatSummary()
        var m = s.muted ?? [:]; m[me] = on; s.muted = m
        chatSummaries[id] = s
        HapticManager.shared.lightImpact()
    }

    /// Arkadaşlık bitti / engellendi: eski yazışma iki tarafta da kapanır (tekrar arkadaş olunca temiz sayfa)
    func endChat(friendId: String) {
        guard let me = currentUser?.id else { return }
        let id = chatId(with: friendId)
        db.collection("chats").document(id).setData(["participants": chatParticipants(with: friendId), "endedAt": FieldValue.serverTimestamp()], merge: true) { _ in }
        if var s = chatSummaries[id] { s.endedAt = Date(); chatSummaries[id] = s }
    }
    
    /// Mesaj kutusu: silinmemiş sohbetler, en yeni üstte
    var inbox: [(friend: User, summary: ChatSummary)] {
        guard let me = currentUser?.id else { return [] }
        let byId = Dictionary(friends.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return chatSummaries.values.compactMap { s -> (friend: User, summary: ChatSummary)? in
            guard let at = s.lastMessageAt,
                  let other = (s.participants ?? []).first(where: { $0 != me }),
                  let f = byId[other] else { return nil }
            if let cleared = [s.clearedAt?[me], s.endedAt].compactMap({ $0 }).max(), cleared >= at { return nil }
            return (f, s)
        }
        .sorted { ($0.summary.lastMessageAt ?? .distantPast) > ($1.summary.lastMessageAt ?? .distantPast) }
    }
    
    /// Okunmamış sohbet sayısı (sekme rozeti için)
    var unreadChatCount: Int { inbox.filter { hasUnread(friendId: $0.friend.id) }.count + unreadPlanCount + reservationChats.filter { resUnread($0, asVenue: false) }.count }

    // MARK: Plan sohbetleri (okunmamış)
    /// Katıldığım ve içinde mesaj olan planlar (son mesaja göre)
    var planChats: [NoctPlan] {
        guard let me = currentUser?.id else { return [] }
        var seen = Set<String>(); var out: [NoctPlan] = []
        for p in friendPlans + recentPlans where p.attendees.contains(me) && p.lastMessageAt != nil {
            if seen.insert(p.id).inserted { out.append(p) }
        }
        return out.sorted { ($0.lastMessageAt ?? .distantPast) > ($1.lastMessageAt ?? .distantPast) }
    }
    func planUnread(_ p: NoctPlan) -> Bool {
        guard let at = p.lastMessageAt, p.lastSenderId != currentUser?.id else { return false }
        return at > (planSeen[p.id] ?? .distantPast)
    }
    var unreadPlanCount: Int { planChats.filter { planUnread($0) }.count }
    func markPlanSeen(_ id: String) {
        planSeen[id] = Date()
        // Eski kayıtlar birikmesin
        if planSeen.count > 100 { planSeen = Dictionary(uniqueKeysWithValues: planSeen.sorted { $0.value > $1.value }.prefix(60).map { ($0.key, $0.value) }) }
        UserDefaults.standard.set(planSeen, forKey: "noct.planSeen")
    }
    
    // Bu arkadaştan okumadığım mesaj var mı?
    func hasUnread(friendId: String) -> Bool {
        guard let me = currentUser?.id,
              let s = chatSummaries[chatId(with: friendId)],
              let sender = s.lastSenderId, sender != me,
              let at = s.lastMessageAt else { return false }
        return at > (s.lastRead?[me] ?? Date.distantPast)
    }
    
    // Sohbet açıkken okundu işareti (sadece okunmamış varsa yazar, kotayı korur)
    func markChatReadIfNeeded(friendId: String) {
        guard let me = currentUser?.id, hasUnread(friendId: friendId) else { return }
        db.collection("chats").document(chatId(with: friendId)).setData([
            "lastRead": [me: FieldValue.serverTimestamp()]
        ], merge: true) { [weak self] error in
            if let error = error {
                Task { @MainActor [weak self] in self?.chatError = String(localized: "Read status not saved: \(error.localizedDescription)") }
            }
        }
    }
    
    func listenToChat(friendId: String) {
        guard currentUser != nil else { return }
        activeChatMessages = []
        chatListener?.remove()
        // Son 100 mesaj (ücretsiz plan kotasını korumak için)
        chatListener = db.collection("chats").document(chatId(with: friendId)).collection("messages")
            .order(by: "timestamp", descending: true).limit(to: 100)
            .addSnapshotListener { s, _ in
                Task { @MainActor [weak self] in
                    guard let self = self, let docs = s?.documents else { return }
                    self.activeChatMessages = docs.compactMap { try? $0.data(as: NoctMessage.self) }.sorted { $0.timestamp < $1.timestamp }
                }
            }
    }
    
    func updateVisibleSpots(region: MKCoordinateRegion) {
        let minLat = region.center.latitude - (region.span.latitudeDelta / 2)
        let maxLat = region.center.latitude + (region.span.latitudeDelta / 2)
        let minLon = region.center.longitude - (region.span.longitudeDelta / 2)
        let maxLon = region.center.longitude + (region.span.longitudeDelta / 2)
        lastMapRegion = region
        // Bölgedeki mekânlar + otomatik gelen kamuya açık alanlar (hepsi aynı listede)
        self.visibleSpots = (self.activeHotspots + self.osmSpots).filter { $0.lat >= minLat && $0.lat <= maxLat && $0.lon >= minLon && $0.lon <= maxLon }
        loadPublicPlaces(region: region)
        loadVenuesForMap(region: region)
    }
    
    func addNoctPoints(amount: Int) {
        guard let uid = currentUser?.id else { return }
        currentUser?.noctScore += amount
        Task { try? await db.collection("users").document(uid).updateData(["noctScore": FieldValue.increment(Int64(amount))]) }
    }
    
    func updateRadarStatus(isActive: Bool) {
        isRadarActive = isActive
        guard currentUser != nil else { return }
        if isActive {
            var data: [String: Any] = ["isRadarActive": true, "lastActiveAt": FieldValue.serverTimestamp(),
                                       "radarVisible": radarVisible]
            // Konum sadece "Radarda görün" açıkken yazılır; kapalıysa eski konum silinir
            if radarVisible, let loc = userLocation {
                data["lastLocationLat"] = coarse(loc.coordinate.latitude)
                data["lastLocationLon"] = coarse(loc.coordinate.longitude)
                data["radarCell"] = Self.radarCell(loc.coordinate.latitude, loc.coordinate.longitude)
                lastPresencePublish = Date()
                lastPublishedLocation = loc
            } else {
                data["lastLocationLat"] = FieldValue.delete()
                data["lastLocationLon"] = FieldValue.delete()
                data["radarCell"] = FieldValue.delete()
                lastPresencePublish = nil
            }
            writeMe(data)
            if radarScreenOpen { listenToNearbyRadarUsers() }
        } else {
            // Uygulama arka plana geçince konum ve "çevrimiçi" bilgisi Firestore'dan silinir
            stopRadarListening()
            lastPublishedLocation = nil
            writeMe([
                "isRadarActive": false,
                "radarVisible": FieldValue.delete(),
                "radarCell": FieldValue.delete(),
                "lastActiveAt": FieldValue.delete(),
                "lastLocationLat": FieldValue.delete(),
                "lastLocationLon": FieldValue.delete()
            ])
        }
    }
    
    // MARK: RADAR = yakındaki Nocter'lar (tanış, ekle) + check-in yaptığın mekândakiler
    /// ~2 km'lik bölge kodu. Konumun kendisi değil, kaba bölge yazılır; sorgu sadece çevredeki 9 bölgeyi okur.
    static func radarCell(_ lat: Double, _ lon: Double) -> String {
        "\(Int(floor(lat / 0.02)))_\(Int(floor(lon / 0.02)))"
    }
    private static func neighborCells(_ lat: Double, _ lon: Double) -> [String] {
        let a = Int(floor(lat / 0.02)), b = Int(floor(lon / 0.02))
        return (-1...1).flatMap { i in (-1...1).map { j in "\(a + i)_\(b + j)" } }
    }

    func listenToNearbyRadarUsers() {
        stopRadarListening()
        guard currentUser != nil else { return }
        // Yakındakiler: sadece ben de görünürsem (karşılıklı)
        if radarVisible, let loc = userLocation {
            lastRadarCell = Self.radarCell(loc.coordinate.latitude, loc.coordinate.longitude)
            radarFriendListeners.append(
                db.collection("presence").whereField("radarCell", in: Self.neighborCells(loc.coordinate.latitude, loc.coordinate.longitude))
                    .limit(to: 300).addSnapshotListener { [weak self] snap, _ in
                        guard let docs = snap?.documents else { return }
                        let raw = docs.map { ($0.documentID, $0.data()) }
                        Task { @MainActor [weak self] in self?.radarRaw["a"] = raw; self?.rebuildRadar() }
                    })
        }
        // Aynı mekândakiler (check-in yaptıysam)
        if let v = currentVenueId {
            radarListener = db.collection("presence").whereField("currentVenueId", isEqualTo: v).limit(to: 300).addSnapshotListener { [weak self] snap, _ in
                guard let docs = snap?.documents else { return }
                let raw = docs.map { ($0.documentID, $0.data()) }
                Task { @MainActor [weak self] in self?.radarRaw["v"] = raw; self?.rebuildRadar() }
            }
        }
    }

    func stopRadarListening() {
        radarListener?.remove(); radarListener = nil
        radarFriendListeners.forEach { $0.remove() }; radarFriendListeners = []
        radarRaw = [:]
        lastRadarCell = nil
        nearbyRadarUsers = []
    }

    /// Radarda görün / görünme (açınca yakındakileri de görürsün)
    func setRadarVisible(_ on: Bool) {
        radarVisible = on
        UserDefaults.standard.set(on, forKey: "noct.radarVisible")
        if isRadarActive {
            var data: [String: Any] = ["radarVisible": on]
            if on, let loc = userLocation {
                data["radarCell"] = Self.radarCell(loc.coordinate.latitude, loc.coordinate.longitude)
                data["lastLocationLat"] = coarse(loc.coordinate.latitude)
                data["lastLocationLon"] = coarse(loc.coordinate.longitude)
                lastPresencePublish = Date(); lastPublishedLocation = loc
            } else {
                data["radarCell"] = FieldValue.delete()
                data["lastLocationLat"] = FieldValue.delete()
                data["lastLocationLon"] = FieldValue.delete()
            }
            writeMe(data)
        } else if on {
            setAppPresence(true)
        }
        if radarScreenOpen { listenToNearbyRadarUsers() }
    }

    private func rebuildRadar() {
        guard let myLoc = userLocation else { return }
        let freshCutoff = Date().addingTimeInterval(-presenceTimeout)
        let friendIds = Set(currentUser?.friends ?? [])
        let myVenue = currentVenueId
        var seen = Set<String>()
        var hits: [(id: String, p: [String: Any], d: Double, v: Bool)] = []
        for (id, p) in radarRaw.values.flatMap({ $0 }) where id != currentUser?.id && seen.insert(id).inserted {
            // Radar tanışmak için: arkadaşların burada değil
            guard !friendIds.contains(id) else { continue }
            guard p["isRadarActive"] as? Bool == true, let at = NoctUserSplit.date(p["lastActiveAt"]), at > freshCutoff else { continue }
            // Aynı mekândakiler: konum gerekmez ("Radarda görün" kapalı olanların konumu hiç yazılmaz)
            if myVenue != nil && (p["currentVenueId"] as? String) == myVenue { hits.append((id, p, 0, true)); continue }
            // Yakındakiler: radarda görünmeyi açmış, en fazla ~3 km uzaktakiler
            guard p["radarVisible"] as? Bool == true, radarVisible,
                  let lat = p["lastLocationLat"] as? Double, let lon = p["lastLocationLon"] as? Double else { continue }
            let distance = myLoc.distance(from: CLLocation(latitude: lat, longitude: lon))
            if distance < 3000 { hits.append((id, p, distance, false)) }
        }
        Task { @MainActor [weak self] in
            guard let self = self else { return }
            let users = await self.publicUsers(hits.map { $0.id })
            self.nearbyRadarUsers = hits.compactMap { h in
                guard var u = users[h.id], !self.isBlockedEitherWay(u) else { return nil }
                NoctUserSplit.apply(h.p, to: &u, keys: NoctUserSplit.presenceKeys)
                return RadarUser(id: h.id, user: u, distance: h.d, angle: self.stableAngle(for: h.id), atVenue: h.v)
            }
        }
    }

    /// Uygulama açıkken radar kaydın güncel kalsın: "radarda görün" açıksa yakındakiler, check-in yaptıysan
    /// aynı mekândakiler seni (sadece fotoğrafınla) görür. "Çevrimiçi görün" kapalıysa ya da konum izni yoksa görünmezsin.
    func setAppPresence(_ on: Bool) {
        guard !isGuest, currentUser != nil else { return }
        if on {
            let s = locationManager.authorizationStatus
            guard currentUser?.showOnline != false, s == .authorizedWhenInUse || s == .authorizedAlways else { return }
            if !isRadarActive { updateRadarStatus(isActive: true) }
        } else if isRadarActive {
            updateRadarStatus(isActive: false)
        }
    }

    // MARK: - GÜVENLİK: ENGELLEME / ŞİKÂYET / ARKADAŞLIK
    func iBlocked(_ userId: String) -> Bool {
        (currentUser?.blocked ?? []).contains(userId)
    }
    
    /// Ben onu engellediysem ya da o beni engellediyse true
    func isBlockedEitherWay(_ u: User) -> Bool {
        guard let me = currentUser else { return false }
        return (me.blocked ?? []).contains(u.id) || blockedByIds.contains(u.id)
    }
    
    func blockUser(_ userId: String) {
        guard let me = currentUser, userId != me.id else { return }
        // Ekranda hemen etkisini göster
        var mine = me.blocked ?? []
        if !mine.contains(userId) { mine.append(userId) }
        currentUser?.blocked = mine
        currentUser?.friends.removeAll { $0 == userId }
        currentUser?.incomingRequests.removeAll { $0 == userId }
        currentUser?.outgoingRequests.removeAll { $0 == userId }
        friends.removeAll { $0.id == userId }
        pendingRequests.removeAll { $0.id == userId }
        nearbyRadarUsers.removeAll { $0.id == userId }
        insideUsers.removeAll { $0.id == userId }
        userSearchResults.removeAll { $0.id == userId }
        myMatches.removeAll { $0.user1Id == userId || $0.user2Id == userId }
        
        endChat(friendId: userId)
        // Engel kaydı: sadece ikimiz görebiliriz (o beni bulamaz, yazışamaz, istek atamaz)
        db.collection("blocks").document("\(me.id)_\(userId)").setData([
            "by": me.id, "target": userId, "users": [me.id, userId], "createdAt": FieldValue.serverTimestamp()
        ]) { _ in }
        // Kendi profilim: engelle (özel kayıt) + arkadaşlık/istekleri sil
        writeMe(["blocked": FieldValue.arrayUnion([userId])]) { [weak self] error in
            if let error = error {
                Task { @MainActor [weak self] in self?.friendMessage = String(localized: "Could not block: \(error.localizedDescription)") }
            }
        }
        db.collection("social").document(me.id).updateData([
            "friends": FieldValue.arrayRemove([userId]),
            "incomingRequests": FieldValue.arrayRemove([userId]),
            "outgoingRequests": FieldValue.arrayRemove([userId])
        ]) { _ in }
        // Onun profili: benimle olan arkadaşlık/istekleri sil
        db.collection("social").document(userId).updateData([
            "friends": FieldValue.arrayRemove([me.id]),
            "incomingRequests": FieldValue.arrayRemove([me.id]),
            "outgoingRequests": FieldValue.arrayRemove([me.id])
        ]) { _ in }
    }
    
    func unblockUser(_ userId: String) {
        guard let me = currentUser else { return }
        currentUser?.blocked?.removeAll { $0 == userId }
        blockedUsers.removeAll { $0.id == userId }
        db.collection("blocks").document("\(me.id)_\(userId)").delete { _ in }
        writeMe(["blocked": FieldValue.arrayRemove([userId])]) { [weak self] error in
            if let error = error {
                Task { @MainActor [weak self] in self?.friendMessage = String(localized: "Could not unblock: \(error.localizedDescription)") }
            }
        }
    }
    
    func loadBlockedUsers() {
        let ids = currentUser?.blocked ?? []
        if ids.isEmpty { blockedUsers = []; return }
        let chunks = stride(from: 0, to: ids.count, by: 10).map { Array(ids[$0..<min($0 + 10, ids.count)]) }
        Task {
            var result: [User] = []
            for chunk in chunks {
                if let s = try? await db.collection("users").whereField(FieldPath.documentID(), in: chunk).getDocuments() {
                    result += s.documents.compactMap { try? $0.data(as: User.self) }
                }
            }
            self.blockedUsers = result.sorted { $0.username.lowercased() < $1.username.lowercased() }
        }
    }
    
    func removeFriend(_ userId: String) {
        guard let me = currentUser else { return }
        currentUser?.friends.removeAll { $0 == userId }
        friends.removeAll { $0.id == userId }
        endChat(friendId: userId)
        db.collection("social").document(me.id).updateData(["friends": FieldValue.arrayRemove([userId])])
        db.collection("social").document(userId).updateData(["friends": FieldValue.arrayRemove([me.id])]) { _ in }
    }
    
    func cancelFriendRequest(_ userId: String) {
        guard let me = currentUser else { return }
        currentUser?.outgoingRequests.removeAll { $0 == userId }
        db.collection("social").document(me.id).updateData(["outgoingRequests": FieldValue.arrayRemove([userId])])
        db.collection("social").document(userId).updateData(["incomingRequests": FieldValue.arrayRemove([me.id])]) { _ in }
    }
    
    /// Şikâyet: sadece veritabanına yazılır, kimse okuyamaz. Firebase Console → Firestore → reports'tan incelenir.
    func reportUser(targetId: String, reason: String, details: String, messageText: String? = nil, messageId: String? = nil, chatId: String? = nil) {
        guard let me = currentUser?.id else { return }
        var data: [String: Any] = [
            "reporterId": me,
            "targetUserId": targetId,
            "reason": String(reason.prefix(60)),
            "details": String(details.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)),
            "status": "open",
            "createdAt": FieldValue.serverTimestamp()
        ]
        if let t = messageText { data["messageText"] = String(t.prefix(500)) }
        if let m = messageId { data["messageId"] = m }
        if let c = chatId { data["chatId"] = c }
        db.collection("reports").addDocument(data: data)
    }
    
    func sendHeart(to targetUserId: String) {
        guard let myId = currentUser?.id else { return }
        if iBlocked(targetUserId) { return }
        db.collection("likes").document("\(myId)_\(targetUserId)").setData(["from": myId, "to": targetUserId, "timestamp": Date()])
        db.collection("likes").document("\(targetUserId)_\(myId)").getDocument { [weak self] s, _ in
            if let d = s, d.exists { Task { @MainActor in self?.createMatch(user1: myId, user2: targetUserId) } }
        }
    }
    
    func createMatch(user1: String, user2: String) {
        let matchId = user1 < user2 ? "\(user1)_\(user2)" : "\(user2)_\(user1)"
        let match = NoctMatch(id: matchId, user1Id: user1, user2Id: user2, timestamp: Date(), participants: [user1, user2])
        try? db.collection("matches").document(matchId).setData(from: match)
        Task { @MainActor in self.matchedName = String(localized: "ANONYMOUS NOCTER"); self.showMatchOverlay = true }
    }
    
    /// Radar sinyalleri: sadece Radar açılınca dinlenir (her açılışta boşuna okuma yapılmasın)
    func listenForMatches() {
        guard let uid = currentUser?.id, matchesListener == nil else { return }
        // Sadece benim dahil olduğum eşleşmeler indirilir
        matchesListener = db.collection("matches").whereField("participants", arrayContains: uid).addSnapshotListener { [weak self] s, _ in
            Task { @MainActor [weak self] in
                guard let self = self, let docs = s?.documents else { return }
                let myBlocked = self.currentUser?.blocked ?? []
                self.myMatches = docs.compactMap { try? $0.data(as: NoctMatch.self) }.filter { m in !myBlocked.contains(m.user1Id) && !myBlocked.contains(m.user2Id) }
            }
        }
    }
    
    func sendOneTimeMessage(matchId: String, message: String) {
        guard let uid = currentUser?.id, let index = myMatches.firstIndex(where: {$0.id == matchId}) else { return }
        let field = myMatches[index].user1Id == uid ? "user1Message" : "user2Message"
        db.collection("matches").document(matchId).updateData([field: message])
    }
    
    func listenToMoments() {
        let t = Calendar.current.date(byAdding: .hour, value: -24, to: Date()) ?? Date()
        momentsListener?.remove()
        // Son 24 saatin en yeni 60 anı (akışta sadece küçük önizlemeler gelir)
        cleanupMyExpiredMoments()
        momentsListener = db.collection("moments").whereField("timestamp", isGreaterThan: t).order(by: "timestamp", descending: true).limit(to: 60).addSnapshotListener { [weak self] s, _ in
            Task { @MainActor [weak self] in
                guard let self = self, let docs = s?.documents else { return }
                self.moments = docs.compactMap { try? $0.data(as: NoctMoment.self) }.sorted(by: { $0.timestamp > $1.timestamp })
            }
        }
    }
    
    /// Radar ekranı açıldı / kapandı: görünürlük uygulama açıkken sürer, sadece liste dinlemesi açılıp kapanır
    func handleRadarAuto(active: Bool) {
        radarScreenOpen = active
        if active {
            guard !isGuest else { return }
            fetchGlobalCount()
            requestLocationPermission()
            if currentUser?.showOnline != false {
                if isRadarActive { listenToNearbyRadarUsers() } else { updateRadarStatus(isActive: true) }
            } else {
                listenToNearbyRadarUsers()
            }
        } else {
            stopRadarListening()
        }
    }
    

    
    func setupLocation() {
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyNearestTenMeters   // en iyi (GPS sürekli) yerine: daha az pil ve ısınma
        locationManager.distanceFilter = 20   // 10 metreden az hareketi yok say (pil + maliyet)
        // İzin açılışta İSTENMEZ; daha önce verildiyse konum hemen başlar
        locationStatus = locationManager.authorizationStatus
        if locationStatus == .authorizedWhenInUse || locationStatus == .authorizedAlways {
            locationManager.startUpdatingLocation()
        }
    }
    
    /// Güvenli gece: uygulama kapalıyken (arka planda) de konum güncellensin.
    /// "Uygulamayı kullanırken" izniyle çalışır; üstte mavi konum işareti görünür. Güvenli gece bitince hemen kapanır.
    func setSafetyBackgroundLocation(_ on: Bool) {
        let modes = Bundle.main.object(forInfoDictionaryKey: "UIBackgroundModes") as? [String] ?? []
        guard modes.contains("location") else { return }   // ayar yoksa açmak çökertir
        let s = locationManager.authorizationStatus
        if on && !(s == .authorizedWhenInUse || s == .authorizedAlways) { return }
        guard locationManager.allowsBackgroundLocationUpdates != on else { return }
        locationManager.allowsBackgroundLocationUpdates = on
        locationManager.showsBackgroundLocationIndicator = on
        locationManager.pausesLocationUpdatesAutomatically = !on
        if on { locationManager.startUpdatingLocation() }
    }

    /// Konum iznini, kullanıcı ne için olduğunu gördükten sonra ister
    func requestLocationPermission() {
        let s = locationManager.authorizationStatus
        if s == .notDetermined {
            locationManager.requestWhenInUseAuthorization()
        } else if s == .authorizedWhenInUse || s == .authorizedAlways {
            locationManager.startUpdatingLocation()
        }
    }
    
    nonisolated func locationManagerDidChangeAuthorization(_ m: CLLocationManager) {
        let s = m.authorizationStatus
        Task { @MainActor in
            self.locationStatus = s
            if s == .authorizedWhenInUse || s == .authorizedAlways {
                self.locationManager.startUpdatingLocation()
            }
        }
    }
    
    nonisolated func locationManager(_ m: CLLocationManager, didUpdateLocations l: [CLLocation]) {
        if let loc = l.last { Task { @MainActor in self.updateUserLocation(loc) } }
    }
    
    func updateUserLocation(_ loc: CLLocation) {
        // Doğruluğu düşük veya geçersiz konumları yok say
        guard loc.horizontalAccuracy >= 0, loc.horizontalAccuracy <= 50 else { return }
        
        let isFirstFix = (userLocation == nil)
        userLocation = loc
        // Arka planda (sadece güvenli gece açıkken olur): yalnızca güvenli gece konumu gönderilir; radar, check-in vb. çalışmaz
        if UIApplication.shared.applicationState == .background {
            pushSafetyLocationIfNeeded(loc)
            return
        }
        if isFirstFix {
            // İlk konum: radar açıksa listeyi kur; uygulama açıkken arkadaşlara görün
            if radarScreenOpen { listenToNearbyRadarUsers() }
            setAppPresence(true)
        }
        if isFirstFix { prefetchPublicPlaces(around: loc.coordinate) }
        loadVenuesAround(loc.coordinate)
        publishLocationIfNeeded(loc)
        
        // Check-in sadece giriş yapmış kullanıcılar için
        guard currentUser != nil else { cancelPendingCheckIn(); return }
        
        expireStaleCheckIn()
        pushSafetyLocationIfNeeded(loc)
        // Mevcut mekândan uzaklaştıysa çıkış yap
        if let currentId = currentVenueId {
            if let spot = activeHotspots.first(where: { $0.id == currentId }) {
                if loc.distance(from: CLLocation(latitude: spot.lat, longitude: spot.lon)) > 150 { forceCheckout(venueId: currentId) }
            } else if !activeHotspots.isEmpty {
                forceCheckout(venueId: currentId)
            }
        }
        
        // Yakındaki mekânlar, en yakından uzağa
        let nearby = activeHotspots
            .map { ($0, loc.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lon))) }
            .filter { $0.1 < 35 }
            .sorted { $0.1 < $1.1 }
        guard let n = nearby.first?.0 else {
            // Mekânlardan uzaklaşıldı: bekleyen check-in ve soru iptal
            cancelPendingCheckIn()
            if !checkInChoices.isEmpty { checkInChoices = [] }
            return
        }
        if currentVenueId == n.id { cancelPendingCheckIn(); return }
        if let cur = currentVenueId, nearby.contains(where: { $0.0.id == cur }) { cancelPendingCheckIn(); return }   // zaten yan mekândasın
        if let other = currentVenueId { forceCheckout(venueId: other) }
        // Zaten soruyorsak sayacı yeniden başlatma
        if !checkInChoices.isEmpty { return }
        // 3 dakikalık sayaç bir kez başlar; yan yana mekânlar arasında konum zıplasa da sıfırlanmaz
        if let p = pendingVenueId, nearby.contains(where: { $0.0.id == p }) { return }
        cancelPendingCheckIn()
        pendingVenueId = n.id
        checkInTimer = Timer.scheduledTimer(withTimeInterval: 180, repeats: false) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self = self, self.pendingVenueId != nil else { return }
                self.resolvePendingCheckIn()
            }
        }
    }
    
    /// Elle check-in için izin verilen en uzak mesafe (GPS kapalı alanda sapabilir)
    static let checkInRadius: Double = 100

    /// Konumuma yakın mekânlar, en yakından uzağa (demo hariç)
    func nearbyVenues(within r: Double = NoctManager.checkInRadius) -> [(spot: NoctSpot, distance: Double)] {
        guard let loc = userLocation else { return [] }
        return activeHotspots
            .map { (spot: $0, distance: loc.distance(from: CLLocation(latitude: $0.lat, longitude: $0.lon))) }
            .filter { $0.distance < r }
            .sorted { $0.distance < $1.distance }
    }

    /// 3 dakika bir mekânın yanında kaldı: otomatik check-in YOK, "Bu mekânda mısın?" diye sorulur (en yakın önce)
    private func resolvePendingCheckIn() {
        cancelPendingCheckIn()
        guard currentVenueId == nil else { return }
        let close = nearbyVenues(within: 40).map { $0.spot }.filter { !dismissedChoices.contains($0.id) }
        guard !close.isEmpty else { return }
        checkInChoices = Array(close.prefix(3))
    }
    
    /// "Hiçbiri" — bu mekânlar için bu oturumda tekrar sorma
    func dismissCheckInChoices() {
        dismissedChoices.formUnion(checkInChoices.map(\.id))
        checkInChoices = []
    }
    
    /// Kullanıcı "buradayım" dedi
    func chooseCheckIn(_ spot: NoctSpot) {
        checkInChoices = []
        if let other = currentVenueId, other != spot.id { forceCheckout(venueId: other) }
        confirmCheckIn(venueId: spot.id)
        HapticManager.shared.simpleSuccess()
    }
    
    /// 3 saati geçen check-in otomatik biter (uygulama kapalı kaldıysa "içeride" sayısı şişmesin)
    func expireStaleCheckIn() {
        guard let cur = currentVenueId else { return }
        let at = UserDefaults.standard.object(forKey: "noct.checkInAt") as? Date
        if at == nil || Date().timeIntervalSince(at!) > 3 * 3600 {
            forceCheckout(venueId: cur)
        }
    }
    
    private func cancelPendingCheckIn() {
        checkInTimer?.invalidate()
        checkInTimer = nil
        pendingVenueId = nil
    }
    
    // Konum sadece radar AÇIKKEN ve en fazla 15 sn'de bir Firestore'a yazılır
    private func publishLocationIfNeeded(_ loc: CLLocation) {
        guard isRadarActive, radarVisible, currentUser != nil else { return }
        // Ücretsiz plan kotasını korumak için: en fazla dakikada bir ve en az 25 m hareketle yaz
        if let last = lastPresencePublish, Date().timeIntervalSince(last) < 60 { return }
        if let lastLoc = lastPublishedLocation, loc.distance(from: lastLoc) < 25 { return }
        lastPresencePublish = Date()
        lastPublishedLocation = loc
        writeMe([
            "lastLocationLat": coarse(loc.coordinate.latitude),
            "lastLocationLon": coarse(loc.coordinate.longitude),
            "radarCell": Self.radarCell(loc.coordinate.latitude, loc.coordinate.longitude),
            "lastActiveAt": FieldValue.serverTimestamp()
        ])
        // Yeni bölgeye geçtiysem radar listesini o bölgeye göre yeniden kur
        if radarScreenOpen, let c = lastRadarCell, c != Self.radarCell(loc.coordinate.latitude, loc.coordinate.longitude) { listenToNearbyRadarUsers() }
    }
    
    // Gizlilik: radara yazılan konum ~500 metreye yuvarlanır (tam koordinat kimseye gitmez)
    private func coarse(_ v: Double) -> Double {
        return (v * 200).rounded() / 200
    }
    
    /// Gizli moddaki check-in (3 saat geçerli, sadece bu telefonda)
    var ghostVenueId: String? {
        get {
            guard let id = UserDefaults.standard.string(forKey: "noct.ghostVenue"),
                  let at = UserDefaults.standard.object(forKey: "noct.ghostVenueAt") as? Date,
                  Date().timeIntervalSince(at) < 3 * 3600 else { return nil }
            return id
        }
        set {
            UserDefaults.standard.set(newValue, forKey: "noct.ghostVenue")
            UserDefaults.standard.set(newValue == nil ? nil : Date(), forKey: "noct.ghostVenueAt")
        }
    }

    func forceCheckout(venueId: String) {
        ghostVenueId = nil
        NoctMomentNudge.cancel()
        currentVenueId = nil
        recentCheckout = (venueId, Date())
        // Sayaç ve "içeride" bilgisi sunucuda düşer (bir kez)
        Task { [weak self] in _ = await self?.serverCall("checkOut", ref: ["venueId": venueId]) }
    }
    
    func confirmCheckIn(venueId: String) {
        guard let uid = currentUser?.id, currentVenueId != venueId else { return }
        pendingVenueId = nil
        currentVenueId = venueId
        recentCheckout = nil
        UserDefaults.standard.set(Date(), forKey: "noct.checkInAt")
        checkInChoices = []
        // Gizli mod ya da "gittiğim mekânları gizle": nerede olduğum kimseye (mesajlar ve NoctNoct dahil) yazılmaz
        let ghost = currentUser?.showOnline == false || currentUser?.hideVenues == true
        // Gizli mod: kimse (uygulama dışından bile) nerede olduğumu göremesin
        if ghost { ghostVenueId = venueId }
        // Ekranda hemen göster; asıl kayıtlar (sayaçlar, geçmiş) sunucuda konum doğrulanarak yazılır
        var visited = currentUser?.visitedVenueIds ?? []
        if !visited.contains(venueId) { visited.append(venueId); currentUser?.visitedVenueIds = visited }
        // Aynı mekândan 12 saat içinde tekrar puan verilmez
        let key = "noct_reward_\(uid)_\(venueId)"
        let last = UserDefaults.standard.object(forKey: key) as? Date
        if last == nil || Date().timeIntervalSince(last ?? Date()) > 12 * 3600 {
            addNoctPoints(amount: 50)
            UserDefaults.standard.set(Date(), forKey: key)
            queueVibe(venueId: venueId)
        }
        var ref: [String: Any] = ["venueId": venueId, "ghost": ghost, "hour": Calendar.current.component(.hour, from: Date()), "day": noctDayKey()]
        if let l = userLocation { ref["lat"] = l.coordinate.latitude; ref["lon"] = l.coordinate.longitude; ref["acc"] = l.horizontalAccuracy }
        Task { [weak self] in
            guard let self = self else { return }
            let r = await self.serverCall("checkIn", ref: ref)
            if let err = r?["error"] as? String, self.currentVenueId == venueId {
                // Sunucu kabul etmedi (uzakta / çok sık): yerel check-in geri alınır
                self.currentVenueId = nil
                if ghost { self.ghostVenueId = nil }
                switch err {
                case "too far", "no location": self.checkInError = String(localized: "You need to be at the venue to check in.")
                case "weak location": self.checkInError = String(localized: "Your location isn't precise enough yet. Wait a moment or step outside, then try again.")
                default: self.checkInError = String(localized: "Check-in failed. Please try again in a moment.")
                }
            }
        }
        // 40 dk sonra "bir an bırak" (bu gece burada henüz anım yoksa)
        let mine = moments.contains { $0.venueId == venueId && $0.userId == uid && Date().timeIntervalSince($0.timestamp) < 6 * 3600 }
        if !mine, let name = activeHotspots.first(where: { $0.id == venueId })?.name {
            NoctMomentNudge.schedule(venueId: venueId, venueName: name)
        }
    }
    

    
    /// Apple/Google ile ilk girişte Noct profilini oluştur. nil = başarılı, aksi halde hata mesajı
    func completeSocialProfile(username: String, birth: Date, gender: Gender) async -> String? {
        guard let au = auth.currentUser else { return String(localized: "You're not signed in.") }
        let name = username.trimmingCharacters(in: .whitespacesAndNewlines)
        var newUser = User(id: au.uid, username: name, email: au.email ?? "", countryCode: "", phone: "",
                           gender: gender, birthDate: birth, profileImgBase64: "")
        if newUser.age < 17 {
            await cancelSocialSignUp()
            return String(localized: "You must be 17 or older to join Noct.")
        }
        guard isValidUsername(name) else { return String(localized: "Username must be 3-20 characters: letters, numbers, _ and . only.") }
        let lower = name.lowercased()
        if let existing = try? await db.collection("usernames").document(lower).getDocument(), existing.exists {
            return String(localized: "This username is taken. Try another one.")
        }
        newUser.usernameLower = lower
        newUser.noctScore = 100
        newUser.isEmailVerified = true
        do {
            let batch = db.batch()
            let userRef = db.collection("users").document(au.uid)
            batch.setData(try publicDictionary(for: newUser), forDocument: userRef)
            var priv = privateDictionary(for: newUser)
            if let full = UserDefaults.standard.string(forKey: "noct.socialFullName"), !full.isEmpty { priv["fullName"] = String(full.prefix(60)) }
            batch.setData(priv, forDocument: userRef.collection("private").document("profile"))
            batch.setData(["uid": au.uid], forDocument: db.collection("usernames").document(lower))
            try await batch.commit()
            UserDefaults.standard.removeObject(forKey: "noct.socialFullName")
            needsProfileSetup = false
            emailVerified = true
            showOnboarding = true
            return nil
        } catch {
            return String(localized: "Sign up couldn't be completed. The username may have just been taken, please try again.")
        }
    }

    func createDefaultUser(uid: String, email: String) {
        var u = User(id: uid, username: email.components(separatedBy: "@").first ?? "User", email: email, countryCode: "", phone: "", gender: .preferNotToSay, birthDate: Date(), profileImgBase64: "")
        u.usernameLower = u.username.lowercased()
        let ref = db.collection("users").document(uid)
        if let dict = try? publicDictionary(for: u) { ref.setData(dict) }
        ref.collection("private").document("profile").setData(privateDictionary(for: u))
    }
    
    // Herkese açık profil: özel alanlar çıkarılır
    private func publicDictionary(for user: User) throws -> [String: Any] {
        var dict = try Firestore.Encoder().encode(user)
        for k in NoctManager.privateKeys { dict.removeValue(forKey: k) }
        for k in NoctUserSplit.movedKeys { dict.removeValue(forKey: k) }
        for k in NoctUserSplit.socialKeys { dict.removeValue(forKey: k) }
        return dict
    }
    
    private func privateDictionary(for user: User) -> [String: Any] {
        return ["email": user.email, "countryCode": user.countryCode, "phone": user.phone, "birthDate": user.birthDate, "gender": user.gender.rawValue]
    }
    
    // Eski (herkese açık) alanları özel dokümana taşıyıp herkese açıktan siler
    private func migratePrivateFields(uid: String, user: User, raw: [String: Any]) {
        let ref = db.collection("users").document(uid)
        // Sadece herkese açık kayıtta gerçekten duran alanlar taşınır (zaten taşınmış olanların üzerine boş değer yazılmasın)
        let full = privateDictionary(for: user)
        let move = full.filter { raw[$0.key] != nil }
        guard !move.isEmpty else { return }
        ref.collection("private").document("profile").setData(move, merge: true) { [weak self] error in
            guard error == nil, let self = self else { return }
            self.db.collection("users").document(uid).updateData([
                "email": FieldValue.delete(),
                "birthDate": FieldValue.delete(),
                "phone": FieldValue.delete(),
                "countryCode": FieldValue.delete(),
                "gender": FieldValue.delete()
            ])
        }
    }
    

    

    
    // MARK: - ZENGİN İŞLETME PROFİLİ
    func updateVenueEvents(bizId: String, events: [NoctEvent]) {
        venueMessage = nil
        let oldEvents = (currentUser?.ownedBusinesses.first(where: { $0.id == bizId }) ?? allBusinesses.first(where: { $0.id == bizId }))?.events ?? []
        Task {
            var toSave = events
            for i in toSave.indices {
                toSave[i].title = NoctFilter.clean(toSave[i].title)
                toSave[i].desc = NoctFilter.clean(toSave[i].desc)
                if let l = toSave[i].lineup { toSave[i].lineup = NoctFilter.clean(l) }
            }
            let posters = db.collection("businesses").document(bizId).collection("posters")
            // 1) Afişleri mekân kaydından çıkarıp her birini ayrı dokümana yaz (1 MB sınırına takılmasın)
            for i in toSave.indices {
                guard let img = toSave[i].posterBase64 else { continue }
                let eid = toSave[i].id.uuidString
                do {
                    try await posters.document(eid).setData(["img": img])
                    PosterStore.shared.remember(eventId: eid, img: img)
                    toSave[i].posterBase64 = nil
                    toSave[i].hasPoster = true
                } catch {
                    venueMessageIsError = true
                    venueMessage = String(localized: "Poster not saved: \(error.localizedDescription)")
                    return
                }
            }
            // 2) Silinen etkinliklerin afişlerini temizle
            let keep = Set(toSave.map { $0.id.uuidString })
            for old in oldEvents where old.hasPoster == true && !keep.contains(old.id.uuidString) {
                try? await posters.document(old.id.uuidString).delete()
            }
            // 3) Etkinlikleri kaydet
            let encoded = toSave.compactMap { try? Firestore.Encoder().encode($0) }
            guard encoded.count == toSave.count else {
                venueMessageIsError = true
                venueMessage = String(localized: "Events not saved: one of the events couldn't be prepared. Please try again.")
                return
            }
            do {
                // Aynı anda düzenleyen ekip arkadaşının değişikliği kaybolmasın: sunucudaki güncel listeyle birleştir
                toSave = try await saveEventsMerged(bizId: bizId, base: oldEvents, mine: toSave)
                if var u = currentUser, let i = u.ownedBusinesses.firstIndex(where: { $0.id == bizId }) {
                    u.ownedBusinesses[i].events = toSave
                    currentUser = u
                }
                if let i = allBusinesses.firstIndex(where: { $0.id == bizId }) { allBusinesses[i].events = toSave }
                if let i = realSpots.firstIndex(where: { $0.id == bizId }) { realSpots[i].events = toSave; publishSpots() }
                venueMessageIsError = false
                venueMessage = String(localized: "Events saved.")
                // Kadroya yeni eklenen Noct sanatçılarına davet bildirimi
                for e in toSave {
                    let before = Set(oldEvents.first(where: { $0.id == e.id })?.artistIds ?? [])
                    for cid in (e.artistIds ?? []) where !before.contains(cid) {
                        notify("lineupInvite", ref: ["venueId": bizId, "eventId": e.id.uuidString, "creatorId": cid])
                    }
                }
            } catch {
                venueMessageIsError = true
                venueMessage = String(localized: "Events not saved: \(error.localizedDescription)")
            }
        }
    }
    
    func saveVenueProfile(bizId: String, name: String, instagram: String, tags: [String], musicStyle: String, logo: String?, details: VenueDetails,
                          location: CLLocationCoordinate2D? = nil) async -> String? {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return String(localized: "Venue name can't be empty.") }
        guard let detailDict = try? Firestore.Encoder().encode(details) else { return String(localized: "Could not save. Please try again.") }
        guard !NoctFilter.hasObjectionable(cleanName) else { return String(localized: "This name contains words that aren't allowed on Noct.") }
        var data: [String: Any] = ["name": cleanName, "nameLower": NoctVenueCell.nameKey(cleanName), "instagram": instagram, "tags": tags.map { NoctFilter.clean($0) }, "musicStyle": musicStyle, "details": detailDict]
        if var det = data["details"] as? [String: Any], let about = det["about"] as? String { det["about"] = NoctFilter.clean(about); data["details"] = det }
        if let l = logo { data["logoBase64"] = l }
        // Adres haritadan değiştirildiyse: mekânın yeri ve il / ilçe bilgisi de güncellenir
        if let c = location {
            data["coordinateLat"] = c.latitude; data["coordinateLon"] = c.longitude
            if let a = await VenueAreaStore.lookup(lat: c.latitude, lon: c.longitude) {
                data["country"] = a.country; data["province"] = a.province; data["district"] = a.district
            }
        }
        do {
            try await db.collection("businesses").document(bizId).updateData(data)
            if var u = currentUser, let i = u.ownedBusinesses.firstIndex(where: { $0.id == bizId }) {
                u.ownedBusinesses[i].name = cleanName; u.ownedBusinesses[i].instagram = instagram
                u.ownedBusinesses[i].tags = tags; u.ownedBusinesses[i].musicStyle = musicStyle
                u.ownedBusinesses[i].details = details
                if let l = logo { u.ownedBusinesses[i].logoBase64 = l }
                if let c = location { u.ownedBusinesses[i].coordinateLat = c.latitude; u.ownedBusinesses[i].coordinateLon = c.longitude }
                currentUser = u
            }
            return nil
        } catch {
            return String(localized: "Could not save: \(error.localizedDescription)")
        }
    }
    
    func fetchVenuePhotos(_ bizId: String) async -> [NoctPhoto] {
        guard let s = try? await db.collection("businesses").document(bizId).collection("photos")
            .order(by: "createdAt", descending: true).limit(to: noctMaxVenuePhotos).getDocuments() else { return [] }
        return s.documents.compactMap { try? $0.data(as: NoctPhoto.self) }
    }
    
    func addVenuePhoto(bizId: String, jpeg: Data) async -> String? {
        let p = NoctPhoto(imageBase64: jpeg.base64EncodedString(), createdAt: Date())
        do {
            let dict = try Firestore.Encoder().encode(p)
            try await db.collection("businesses").document(bizId).collection("photos").document(p.id).setData(dict)
            return nil
        } catch {
            return String(localized: "Photo not added: \(error.localizedDescription)")
        }
    }
    
    func deleteVenuePhoto(bizId: String, photoId: String) async {
        try? await db.collection("businesses").document(bizId).collection("photos").document(photoId).delete()
    }
    
    /// Mekân sayfası her oturumda bir kez "görüntülendi" sayılır (sahibi hariç)
    func recordVenueView(_ spot: NoctSpot) {
        guard currentUser != nil, !isStaff(spot), !viewedVenues.contains(spot.id) else { return }
        viewedVenues.insert(spot.id)
        // Sadece günlük istatistik belgesine yazılır. Mekân belgesine yazılsaydı haritayı açık tutan
        // herkes her görüntülenmede o belgeyi yeniden okurdu (kota).
        recordStat(spot.id, "views")
    }
    
    func isFollowing(_ venueId: String) -> Bool {
        (currentUser?.followedVenues ?? []).contains(venueId)
    }
    
    func toggleFollow(_ venueId: String) {
        guard let me = currentUser else { return }
        let following = isFollowing(venueId)
        if following {
            currentUser?.followedVenues?.removeAll { $0 == venueId }
        } else {
            currentUser?.followedVenues = (me.followedVenues ?? []) + [venueId]
        }
        // Takipçi sayısını sunucu yeniden sayar (kayıt bitince)
        db.collection("users").document(me.id).updateData([
            "followedVenues": following ? FieldValue.arrayRemove([venueId]) : FieldValue.arrayUnion([venueId])
        ]) { err in
            guard err == nil else { return }
            Task { @MainActor in noctServerNotify("follow", ref: ["venueId": venueId, "day": noctDayKey()]) }
        }
        syncTopics()
    }
    
    // MARK: - ADMIN / ÖNE ÇIKARMA
    /// Firebase Console → Firestore → "admins" koleksiyonunda kendi kullanıcı kimliğinle bir doküman varsa admin olursun
    func checkAdmin(_ uid: String) {
        // Yönetim paneli uygulamadan kaldırıldı: moderasyon artık web panelinden yapılır (NoctWebsite/admin.html).
        // Uygulamada hiçbir hesap admin olarak açılmaz.
        isAdmin = false
    }
    
    /// Admin'in bakması gereken her şey (başvurular + şikâyetler)
    var adminPendingCount: Int { adminClaims.count + adminCreatorClaims.count + adminReports.count + adminFeatureRequests.count }

    /// Mekânı X gün öne çıkar (nil = kaldır). Sadece admin (kurallar da sadece admine izin verir).
    func setVenueFeatured(venueId: String, days: Int?) {
        guard isAdmin else { return }
        let until = days.map { Date().addingTimeInterval(Double($0) * 86400) }
        db.collection("businesses").document(venueId).updateData(["featuredUntil": until.map { Timestamp(date: $0) as Any } ?? FieldValue.delete()]) { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if let error = error { self.friendMessage = String(localized: "Could not update featured: \(error.localizedDescription)"); return }
                if let i = self.activeHotspots.firstIndex(where: { $0.id == venueId }) { self.activeHotspots[i].featuredUntil = until }
            }
        }
    }

    /// Sanatçıyı X gün öne çıkar (nil = kaldır). Sadece admin.
    func setCreatorFeatured(creatorId: String, days: Int?) {
        guard isAdmin else { return }
        let until = days.map { Date().addingTimeInterval(Double($0) * 86400) }
        db.collection("creators").document(creatorId).updateData(["featuredUntil": until.map { Timestamp(date: $0) as Any } ?? FieldValue.delete()]) { [weak self] error in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if let error = error { self.friendMessage = String(localized: "Could not update featured: \(error.localizedDescription)"); return }
                if let i = self.creators.firstIndex(where: { $0.id == creatorId }) { self.creators[i].featuredUntil = until }
            }
        }
    }

    /// Etkinliği X gün öne çıkar (nil = kaldır). Sadece admin.
    func setEventFeatured(venueId: String, eventId: String, days: Int?) {
        guard isAdmin else { return }
        let value: Any
        if let d = days {
            value = Timestamp(date: Date().addingTimeInterval(Double(d) * 86400))
        } else {
            value = FieldValue.delete()
        }
        db.collection("businesses").document(venueId).updateData([FieldPath(["featuredEvents", eventId]): value]) { [weak self] error in
            if let error = error {
                Task { @MainActor [weak self] in self?.friendMessage = String(localized: "Could not update featured: \(error.localizedDescription)") }
            }
        }
    }
    
    /// Şu an öne çıkarılmış tüm etkinlikler (haritadaki "Featured" şeridi)
    var featuredItems: [FollowedEvent] {
        activeHotspots
            .flatMap { s in s.events.activeEvents.filter { s.isFeatured($0) && !$0.cancelled }.map { FollowedEvent(spot: s, event: $0) } }
            .sorted { $0.event.startTime < $1.event.startTime }
    }
    
    func recordTicketClick(_ venueId: String) {
        recordStat(venueId, "ticketClicks")
    }
    
    // MARK: - REZERVASYONLAR
    func listenToMyReservations() {
        guard let uid = currentUser?.id else { return }
        myReservationsListener?.remove()
        // Tüm mekânlardaki kendi rezervasyonlarım (Firestore'da "reservations" için koleksiyon grubu dizini gerekir)
        myReservationsListener = db.collectionGroup("reservations").whereField("userId", isEqualTo: uid)
            .addSnapshotListener { [weak self] snap, error in
                Task { @MainActor [weak self] in
                    if let error = error { print("NOCT my reservations (index link may be below):", error.localizedDescription); return }
                    guard let self = self, let docs = snap?.documents else { return }
                    // Eski sürümün üst düzey "reservations" kayıtları gösterilmez
                    self.ownResCache = docs.filter { $0.reference.parent.parent != nil }
                        .compactMap { try? $0.data(as: NoctReservation.self) }
                    self.mergeMyReservations()
                }
            }
        // Arkadaşımın beni eklediği rezervasyonlar (koleksiyon grubu dizini: reservations · guestIds · array-contains)
        guestReservationsListener?.remove()
        guestReservationsListener = db.collectionGroup("reservations").whereField("guestIds", arrayContains: uid)
            .addSnapshotListener { [weak self] snap, error in
                Task { @MainActor [weak self] in
                    if let error = error { print("NOCT guest reservations (index link may be below):", error.localizedDescription); return }
                    guard let self = self, let docs = snap?.documents else { return }
                    self.guestResCache = docs.compactMap { try? $0.data(as: NoctReservation.self) }
                    self.mergeMyReservations()
                }
            }
    }

    private func mergeMyReservations() {
        var seen = Set<String>()
        myReservations = (ownResCache + guestResCache).filter { seen.insert($0.id).inserted }.sorted { $0.date < $1.date }
        syncReservationRSVPs()
    }

    /// Rezervasyona arkadaş ekle / çıkar (sadece rezervasyonu yapan)
    func setReservationGuests(_ r: NoctReservation, _ ids: [String]) {
        guard let me = currentUser?.id, r.userId == me else { return }
        let clean = Array(ids.filter { $0 != me }.prefix(r.guestLimit))
        let added = clean.filter { !(r.guestIds ?? []).contains($0) }
        resDocRef(r.venueId, r.id).updateData(["guestIds": clean]) { [weak self] error in
            Task { @MainActor [weak self] in
                if let error = error { self?.chatError = String(localized: "Not saved: \(error.localizedDescription)"); return }
                if !added.isEmpty { self?.notify("resInvite", to: added, ref: ["venueId": r.venueId, "resId": r.id]) }
            }
        }
    }

    /// Eklendiğim rezervasyondan ayrıl
    func leaveReservation(_ r: NoctReservation) {
        guard let me = currentUser?.id, r.userId != me else { return }
        resDocRef(r.venueId, r.id).updateData(["guestIds": FieldValue.arrayRemove([me])]) { _ in }
        guestResCache.removeAll { $0.id == r.id }
        mergeMyReservations()
    }
    
    /// Ekibinde olduğum mekânlara gelen tüm talepler
    func listenToVenueReservations() {
        refreshMyVenues()
    }
    
    func requestReservation(spot: NoctSpot, date: Date, partySize: Int, note: String, event: NoctEvent?,
                            contactName: String, contactPhone: String, saveContact: Bool) async -> String? {
        guard let me = currentUser else { return String(localized: "Please sign in first.") }
        let name = String(contactName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard name.count >= 2 else { return String(localized: "Enter your name and surname.") }
        guard noctPhoneLooksValid(contactPhone) else { return String(localized: "Enter a valid phone number.") }
        let phone = noctCleanPhone(contactPhone)
        guard spot.isManaged, spot.details.acceptsReservations || event?.reservable == true else { return String(localized: "This venue isn't taking reservations right now.") }
        guard date > Date() else { return String(localized: "Pick a time in the future.") }
        let r = NoctReservation(userId: me.id, username: me.username, venueId: spot.id, venueName: spot.name, ownerId: spot.ownerId,
                                date: date, partySize: partySize,
                                note: String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)),
                                status: "pending", eventId: event?.id.uuidString, eventTitle: event?.title, createdAt: Date(),
                                contactName: name, contactPhone: phone)
        if saveContact {
            hasContactInfo = true
            // Bir dahaki sefere otomatik dolsun (sadece kullanıcının kendisi görebilir)
            db.collection("users").document(me.id).collection("private").document("profile")
                .setData(["fullName": name, "phone": phone], merge: true) { [weak self] _ in Task { await self?.syncContactIndex(force: true) } }
        }
        do {
            let dict = try Firestore.Encoder().encode(r)
            try await db.collection("businesses").document(spot.id).collection("reservations").document(r.id).setData(dict)
            notify("reservation", ref: ["venueId": spot.id, "resId": r.id, "day": noctDayKey()])
            return nil
        } catch {
            return String(localized: "Request not sent: \(error.localizedDescription)")
        }
    }
    
    /// Etkinlik iptal edilince o etkinliğe yapılmış rezervasyonları nedeniyle birlikte iptal et
    /// Daha önce kaydedilmiş ad-soyad ve telefon (rezervasyon formunu doldurmak için)
    func loadPrivateBirthDate() async -> Date? {
        guard let uid = currentUser?.id,
              let d = try? await db.collection("users").document(uid).collection("private").document("profile").getDocument() else { return nil }
        return (d.data()?["birthDate"] as? Timestamp)?.dateValue()
    }

    func loadSavedContact() async -> (name: String, phone: String) {
        guard let uid = currentUser?.id,
              let d = try? await db.collection("users").document(uid).collection("private").document("profile").getDocument(),
              let data = d.data() else { return ("", "") }
        return ((data["fullName"] as? String) ?? "", (data["phone"] as? String) ?? "")
    }
    
    /// Ayarlar → Personal info: ad-soyad ve telefonu kaydet (sadece kullanıcı görür)
    func saveContact(name: String, phone: String) async -> String? {
        guard let uid = currentUser?.id else { return String(localized: "You're not signed in.") }
        let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard n.count >= 2 else { return String(localized: "Enter your name and surname.") }
        guard noctPhoneLooksValid(phone) else { return String(localized: "Enter a valid phone number.") }
        do {
            try await db.collection("users").document(uid).collection("private").document("profile")
                .setData(["fullName": n, "phone": noctCleanPhone(phone)], merge: true)
            hasContactInfo = true
            await syncContactIndex(force: true)
            return nil
        } catch {
            return String(localized: "Could not save: \(error.localizedDescription)")
        }
    }
    
    /// Kişisel bilgiler: ad soyad ve/veya telefon (ikisi de isteğe bağlı).
    /// Telefon, rehberinde numaran olan arkadaşların seni bulması için de kullanılır (karıştırılmış kodla).
    func savePersonal(name: String, phone: String) async -> String? {
        guard let uid = currentUser?.id else { return String(localized: "You're not signed in.") }
        let n = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        let p = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        if !n.isEmpty && n.count < 2 { return String(localized: "Enter your name and surname.") }
        if !p.isEmpty && !noctPhoneLooksValid(p) { return String(localized: "Enter a valid phone number.") }
        var data: [String: Any] = [:]
        data["fullName"] = n.isEmpty ? FieldValue.delete() : n
        data["phone"] = p.isEmpty ? FieldValue.delete() : noctCleanPhone(p)
        do {
            try await db.collection("users").document(uid).collection("private").document("profile").setData(data, merge: true)
            hasContactInfo = n.count >= 2 && noctPhoneLooksValid(p)
            await syncContactIndex(force: true)
            return nil
        } catch {
            return String(localized: "Could not save: \(error.localizedDescription)")
        }
    }

    // MARK: - PROFİL ETKİLEŞİMİ
    /// Bu gece durumu (nil = kaldır). Arkadaşlar listede görür, gece 06:00'da kendiliğinden düşer.
    func setTonightStatus(_ option: TonightOption?) {
        guard currentUser != nil else { return }
        if let o = option {
            currentUser?.tonightStatus = o.rawValue
            currentUser?.tonightStatusAt = Date()
            writeMe(["tonightStatus": o.rawValue, "tonightStatusAt": FieldValue.serverTimestamp()])
            if o == .plans { announceOpenToPlans() }
        } else {
            currentUser?.tonightStatus = nil
            currentUser?.tonightStatusAt = nil
            writeMe(["tonightStatus": FieldValue.delete(), "tonightStatusAt": FieldValue.delete()])
        }
    }
    
    /// Profil görevini tamamlayınca bir kereye mahsus puan
    func claimProfileReward(_ id: String, points: Int) {
        guard currentUser != nil, !(currentUser?.rewardsClaimed ?? []).contains(id) else { return }
        currentUser?.rewardsClaimed = (currentUser?.rewardsClaimed ?? []) + [id]
        writeMe(["rewardsClaimed": FieldValue.arrayUnion([id])])
        addNoctPoints(amount: points)
    }
    
    func cancelEventReservations(venueId: String, eventId: String, reason: String) {
        let clean = String(reason.trimmingCharacters(in: .whitespacesAndNewlines).prefix(250))
        let note = clean.isEmpty ? "Event cancelled" : "Event cancelled: \(clean)"
        for r in venueReservations where r.venueId == venueId && r.eventId == eventId && r.isActive {
            reservationRef(r).updateData(["status": "cancelled", "ownerNote": note]) { [weak self] error in
                guard error == nil else { return }
                Task { @MainActor [weak self] in self?.notify("reservationStatus", to: [r.userId], ref: ["venueId": r.venueId, "resId": r.id]) }
            }
        }
    }
    
    private func reservationRef(_ r: NoctReservation) -> DocumentReference {
        db.collection("businesses").document(r.venueId).collection("reservations").document(r.id)
    }
    
    func cancelReservation(_ r: NoctReservation) {
        let me = currentUser?.id ?? ""
        let msg = NoctResMessage(senderId: me, text: "cancelled", timestamp: Date(), fromVenue: false, kind: "status", senderName: nil)
        try? reservationRef(r).collection("messages").document(msg.id).setData(from: msg)
        reservationRef(r).updateData(["status": "cancelled", "lastMessageAt": FieldValue.serverTimestamp(), "lastSenderId": me,
                                      "lastPreview": "#status:cancelled", "lastFromVenue": false]) { [weak self] error in
            guard error == nil else { return }
            Task { @MainActor [weak self] in self?.notify("reservationMsg", ref: ["venueId": r.venueId, "resId": r.id]) }
        }
    }
    
    /// Mekân ekibi: kabul / ret / iptal
    func respondToReservation(_ r: NoctReservation, status: String) {
        let me = currentUser?.id ?? ""
        let msg = NoctResMessage(senderId: me, text: status, timestamp: Date(), fromVenue: true, kind: "status", senderName: currentUser?.shownName)
        try? reservationRef(r).collection("messages").document(msg.id).setData(from: msg)
        reservationRef(r).updateData(["status": status, "lastMessageAt": FieldValue.serverTimestamp(), "lastSenderId": me,
                                      "lastPreview": "#status:\(status)", "lastFromVenue": true]) { [weak self] error in
            Task { @MainActor [weak self] in
                if let error = error { self?.friendMessage = String(localized: "Could not update reservation: \(error.localizedDescription)") }
                else { self?.notify("reservationStatus", to: [r.userId], ref: ["venueId": r.venueId, "resId": r.id]) }
            }
        }
    }
    
    // MARK: - İSTATİSTİK / CHECK-IN
    private func reservableIds(_ events: [NoctEvent]) -> [String] {
        events.filter { $0.reservable == true && !$0.cancelled }.map { $0.id.uuidString }
    }
    
    /// Mekân istatistiği (field: "views" ya da "ticketClicks"). Sayacı sunucu yazar: kişi başına günde bir kez.
    /// Check-in, rezervasyon ve takip istatistiklerini sunucu kendisi tutar.
    func recordStat(_ venueId: String, _ field: String) {
        notify("stat", ref: ["kind": field, "venueId": venueId, "day": noctDayKey()])
    }
    
    /// Mekân sahibi: son 60 günün istatistikleri
    func fetchVenueStats(_ venueId: String) async -> [VenueStatDay] {
        guard let s = try? await db.collection("businesses").document(venueId).collection("stats")
            .order(by: "day", descending: true).limit(to: 60).getDocuments() else { return [] }
        return s.documents.compactMap { try? $0.data(as: VenueStatDay.self) }
    }
    
    /// Mekâna yakınsan elle check-in (otomatik check-in'i beklemeden)
    func manualCheckIn(_ spot: NoctSpot) -> String {
        guard currentUser != nil else { return String(localized: "Sign in to check in.") }
        guard let loc = userLocation else { return String(localized: "Turn on location to check in.") }
        let d = loc.distance(from: CLLocation(latitude: spot.lat, longitude: spot.lon))
        guard d < NoctManager.checkInRadius else { return String(localized: "You need to be at the venue to check in.") }
        if let other = currentVenueId, other != spot.id { forceCheckout(venueId: other) }
        cancelPendingCheckIn()
        confirmCheckIn(venueId: spot.id)
        return String(localized: "You're checked in!")
    }
    
    /// Takip ettiğim mekânların yaklaşan etkinlikleri
    var followedEvents: [FollowedEvent] {
        let ids = currentUser?.followedVenues ?? []
        if ids.isEmpty { return [] }
        return activeHotspots.filter { ids.contains($0.id) }
            .flatMap { s in s.events.activeEvents.map { FollowedEvent(spot: s, event: $0) } }
            .sorted { $0.event.startTime < $1.event.startTime }
    }
    
    /// Çözülen mekânları yayınla (bölgesel ya da tüm liste)
    func applyDecodedVenues(_ result: NoctDecodedVenues) {
        realSpots = result.spots
        publishSpots()
        allBusinesses = result.bizs
        refreshMyVenues()
        // Haritada bakılan bölgedeki işaretler de yenilensin
        if let r = lastMapRegion {
            let a = r.center.latitude - r.span.latitudeDelta / 2, b = r.center.latitude + r.span.latitudeDelta / 2
            let c = r.center.longitude - r.span.longitudeDelta / 2, d = r.center.longitude + r.span.longitudeDelta / 2
            visibleSpots = (activeHotspots + osmSpots).filter { $0.lat >= a && $0.lat <= b && $0.lon >= c && $0.lon <= d }
        }
    }
    
    func updateProfileImage(base64: String) {
        guard let uid = currentUser?.id else { return }
        let isFirstPhoto = currentUser?.profileImgBase64.isEmpty ?? true
        currentUser?.profileImgBase64 = base64
        profileMessage = nil
        syncArtistPhoto()
        db.collection("users").document(uid).updateData(["profileImgBase64": base64]) { [weak self] error in
            if let error = error {
                Task { @MainActor [weak self] in self?.profileMessage = String(localized: "Photo not saved: \(error.localizedDescription)") }
            }
        }
        // Puan sadece ilk profil fotoğrafında
        if isFirstPhoto { addNoctPoints(amount: 50) }
    }
    
    // MARK: - ZENGİN PROFİL
    /// Profil gizliliği
    func updatePrivacy(profilePrivate: Bool?, hideVenues: Bool?) {
        guard let uid = currentUser?.id else { return }
        var data: [String: Any] = [:]
        if let p = profilePrivate { currentUser?.profilePrivate = p; data["profilePrivate"] = p }
        if let h = hideVenues { currentUser?.hideVenues = h; data["hideVenues"] = h }
        guard !data.isEmpty else { return }
        db.collection("users").document(uid).updateData(data) { _ in }
        // Mekân gizleme açılınca: şu an bulunduğum mekân herkesten (mesajlar dahil) hemen kalkar.
        // Kapanınca: hâlâ oradaysam sunucu konumla doğrulayıp tekrar görünür yapar.
        if let h = hideVenues, let v = currentVenueId {
            if h {
                ghostVenueId = v
                writeMe(["currentVenueId": FieldValue.delete(), "checkInAt": FieldValue.delete()])
            } else if currentUser?.showOnline != false {
                ghostVenueId = nil
                Task { [weak self] in await self?.serverRevealVenue(v) }
            }
        }
    }
    
    /// Gece çıktığı semtler (öneriler için)
    func updateAreas(_ areas: [String]) {
        guard let uid = currentUser?.id else { return }
        let clean = Array(areas.prefix(6))
        currentUser?.areas = clean
        NoctUserSplit.cardRef(uid).setData(["areas": clean], merge: true) { _ in }
        syncArtistProfile()
    }
    
    func updateProfileDetails(bio: String, interests: [String]) {
        guard let uid = currentUser?.id else { return }
        let cleanBio = NoctFilter.clean(String(bio.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)))
        let cleanInterests = Array(interests.prefix(10))
        currentUser?.bio = cleanBio
        currentUser?.interests = cleanInterests
        profileMessage = nil
        syncArtistProfile()
        NoctUserSplit.cardRef(uid).setData(["bio": cleanBio, "interests": cleanInterests], merge: true) { [weak self] error in
            if let error = error {
                Task { @MainActor [weak self] in self?.profileMessage = String(localized: "Profile not saved: \(error.localizedDescription)") }
            }
        }
    }
    
    func listenToMyPhotos() {
        guard let uid = currentUser?.id else { return }
        myPhotosListener?.remove()
        myPhotosListener = db.collection("users").document(uid).collection("photos")
            .order(by: "createdAt", descending: true).limit(to: noctMaxProfilePhotos)
            .addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor [weak self] in
                    guard let self = self, let docs = snap?.documents else { return }
                    self.myPhotos = docs.compactMap { try? $0.data(as: NoctPhoto.self) }
                }
            }
    }
    
    func addProfilePhoto(_ jpeg: Data) {
        guard let uid = currentUser?.id else { return }
        guard myPhotos.count < noctMaxProfilePhotos else {
            profileMessage = String(localized: "You can add up to \(noctMaxProfilePhotos) photos. Delete one first.")
            return
        }
        profileMessage = nil
        let p = NoctPhoto(imageBase64: jpeg.base64EncodedString(), createdAt: Date())
        do {
            try db.collection("users").document(uid).collection("photos").document(p.id).setData(from: p) { [weak self] error in
                if let error = error {
                    Task { @MainActor [weak self] in self?.profileMessage = String(localized: "Photo not added: \(error.localizedDescription)") }
                }
            }
        } catch {
            profileMessage = String(localized: "Photo not added: \(error.localizedDescription)")
        }
    }
    
    func deleteProfilePhoto(_ photo: NoctPhoto) {
        guard let uid = currentUser?.id else { return }
        db.collection("users").document(uid).collection("photos").document(photo.id).delete()
    }
    
    // Başkasının profil fotoğrafları (tek seferlik okuma)
    func fetchPhotos(for userId: String) async -> [NoctPhoto] {
        guard let s = try? await db.collection("users").document(userId).collection("photos")
            .order(by: "createdAt", descending: true).limit(to: noctMaxProfilePhotos).getDocuments() else { return [] }
        return s.documents.compactMap { try? $0.data(as: NoctPhoto.self) }
    }
    
    func searchRegisteredVenues(query: String) {
        guard !query.isEmpty else { searchResults = []; return }
        // Öne çıkan önce, sonra bu haftanın canlıları
        searchResults = (activeHotspots + osmSpots).filter { $0.name.localizedCaseInsensitiveContains(query) || $0.tags.contains(where: { noctLoc($0).localizedCaseInsensitiveContains(query) || $0.localizedCaseInsensitiveContains(query) }) }
            .sorted { ($0.isFeaturedVenue ? 0 : 1, -$0.heat) < ($1.isFeaturedVenue ? 0 : 1, -$1.heat) }
        // Yüklü olmayan (başka bölgedeki) mekânlar: yazmayı bitirince sunucuda ada göre ara
        venueSearchTask?.cancel()
        venueSearchTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard let self, !Task.isCancelled else { return }
            await self.searchVenuesOnServer(query)
            guard !Task.isCancelled else { return }
            self.searchResults = (self.activeHotspots + self.osmSpots).filter { $0.name.localizedCaseInsensitiveContains(query) || $0.tags.contains(where: { noctLoc($0).localizedCaseInsensitiveContains(query) || $0.localizedCaseInsensitiveContains(query) }) }
                .sorted { ($0.isFeaturedVenue ? 0 : 1, -$0.heat) < ($1.isFeaturedVenue ? 0 : 1, -$1.heat) }
        }
    }
    
    func searchAppleMapsForNewVenue(query: String) {
        let r = MKLocalSearch.Request(); r.naturalLanguageQuery = query
        if let l = userLocation { r.region = MKCoordinateRegion(center: l.coordinate, latitudinalMeters: 5000, longitudinalMeters: 5000) }
        MKLocalSearch(request: r).start { [weak self] res, _ in Task { @MainActor in self?.appleMapsResults = res?.mapItems ?? [] } }
    }
    
    /// "İçeride" sayısı: tek kaynak (son 3 saatte görülen ve check-in'i bu mekânda olanlar + ben)
    func insideCount(_ venueId: String) -> Int {
        let cutoff = Date().addingTimeInterval(-3 * 3600)
        let me = currentUser?.id
        let others = insideUsers.filter { $0.id != me && $0.activeVenueId == venueId && ($0.lastSeenAt ?? .distantPast) > cutoff }.count
        return others + (currentVenueId == venueId ? 1 : 0)
    }
    
    func fetchInsideUsers(venueId: String) {
        insideUsers = []
        insideUsersListener?.remove()
        insideUsersListener = db.collection("presence").whereField("currentVenueId", isEqualTo: venueId).addSnapshotListener { [weak self] s, _ in
            let raw = (s?.documents ?? []).map { ($0.documentID, $0.data()) }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                let users = await self.publicUsers(raw.map { $0.0 })
                self.insideUsers = raw.compactMap { item -> User? in
                    guard var u = users[item.0] else { return nil }
                    NoctUserSplit.apply(item.1, to: &u, keys: NoctUserSplit.presenceKeys)
                    return u
                }.filter { !self.isBlockedEitherWay($0) }
            }
        }
    }
    
    // MARK: - MEKÂN EKİBİ
    /// Bu mekândaki rolüm (ekipte değilsem nil)
    func myRole(in bizId: String) -> VenueRole? {
        guard let uid = currentUser?.id else { return nil }
        if let b = allBusinesses.first(where: { $0.id == bizId }) { return b.role(of: uid) }
        return currentUser?.ownedBusinesses.first(where: { $0.id == bizId })?.role(of: uid)
    }
    
    /// Bu mekânın ekibinde miyim? (sahip, müdür, etkinlik müdürü ya da personel)
    func isStaff(_ spot: NoctSpot) -> Bool { myRole(in: spot.id) != nil }
    
    /// Haritadaki tüm mekânlardan benim yönettiklerimi ve bana gelen ekip davetlerini çıkarır.
    /// (Mekânlar zaten canlı dinlendiği için ekstra okuma yapmaz.)
    private func refreshMyVenues() {
        guard let uid = currentUser?.id else { return }
        let mine = allBusinesses.filter { $0.role(of: uid) != nil }
        let invites = allBusinesses.filter { $0.invitedRole(of: uid) != nil && $0.role(of: uid) == nil }
        if venueInvites != invites { venueInvites = invites }
        if currentUser?.ownedBusinesses != mine { currentUser?.ownedBusinesses = mine }
        for b in mine where !maintainedVenues.contains(b.id) {
            maintainedVenues.insert(b.id)
            maintainVenue(b)
        }
        syncVenueReservationListeners(mine.map { $0.id })
    }
    
    /// Uygulama açılınca bir kez: biten etkinlikleri sil, eski büyük logoyu küçült
    private func maintainVenue(_ b: BusinessProfile) {
        guard let uid = currentUser?.id, let role = b.role(of: uid) else { return }
        let ref = db.collection("businesses").document(b.id)
        if role.canEditProfile, b.logoBase64.count > 150_000,
           let d = Data(base64Encoded: b.logoBase64), let ui = UIImage(data: d),
           let c = ui.noctJPEG(maxDimension: 400, maxBytes: 60_000) {
            ref.updateData(["logoBase64": c.base64EncodedString()]) { _ in }
        }
        if role.canManageEvents, b.events.hasEndedEvents {
            let cleaned = b.events.activeEvents
            let keep = Set(cleaned.map { $0.id.uuidString })
            for old in b.events where old.hasPoster == true && !keep.contains(old.id.uuidString) {
                ref.collection("posters").document(old.id.uuidString).delete { _ in }
            }
            Task { _ = try? await saveEventsMerged(bizId: b.id, base: b.events, mine: cleaned) }
        }
    }

    /// Etkinlik listesini işlem (transaction) içinde kaydeder. Benim başladığım liste (base) ile kaydettiğim
    /// liste (mine) arasındaki farkı, sunucudaki GÜNCEL listeye uygular; başkasının bu arada eklediği ya da
    /// değiştirdiği etkinlikler korunur. Kaydedilen son listeyi döner.
    func saveEventsMerged(bizId: String, base: [NoctEvent], mine: [NoctEvent]) async throws -> [NoctEvent] {
        let ref = db.collection("businesses").document(bizId)
        let result = try await db.runTransaction { txn, errPtr -> Any? in
            let snap: DocumentSnapshot
            do { snap = try txn.getDocument(ref) } catch let e as NSError { errPtr?.pointee = e; return nil }
            let raw = snap.data()?["events"] as? [[String: Any]] ?? []
            let server = raw.compactMap { try? Firestore.Decoder().decode(NoctEvent.self, from: $0) }
            let merged = NoctEventMerge.merge(base: base, mine: mine, server: server)
            let encoded = merged.compactMap { try? Firestore.Encoder().encode($0) }
            guard encoded.count == merged.count else {
                errPtr?.pointee = NSError(domain: "Noct", code: 1, userInfo: [NSLocalizedDescriptionKey: String(localized: "One of the events couldn't be prepared.")])
                return nil
            }
            // Firestore belge sınırı 1 MB: güvenli pay bırak
            if let size = try? JSONSerialization.data(withJSONObject: encoded.map { $0.mapValues { v -> Any in v is Timestamp ? 0 : v } }).count, size > 800_000 {
                errPtr?.pointee = NSError(domain: "Noct", code: 2, userInfo: [NSLocalizedDescriptionKey: String(localized: "Too many events for this venue. Delete past or unused events and try again.")])
                return nil
            }
            txn.updateData(["events": encoded, "reservableEventIds": merged.filter { $0.reservable == true && !$0.cancelled }.map { $0.id.uuidString }], forDocument: ref)
            return merged
        }
        return result as? [NoctEvent] ?? mine
    }
    
    /// Ekibinde olduğum her mekânın rezervasyonlarını dinle (son 30 gün + gelecek)
    private func syncVenueReservationListeners(_ ids: [String]) {
        let want = Set(ids)
        var changed = false
        for (id, l) in venueResListeners where !want.contains(id) {
            l.remove()
            venueResListeners[id] = nil
            venueResByVenue[id] = nil
            changed = true
        }
        for id in want where venueResListeners[id] == nil {
            venueResListeners[id] = db.collection("businesses").document(id).collection("reservations")
                .whereField("date", isGreaterThan: Date().addingTimeInterval(-30 * 86400))
                .addSnapshotListener { [weak self] snap, error in
                    Task { @MainActor [weak self] in
                        guard let self = self else { return }
                        if let error = error { print("NOCT venue reservations:", error.localizedDescription); return }
                        guard let docs = snap?.documents else { return }
                        self.venueResByVenue[id] = docs.compactMap { try? $0.data(as: NoctReservation.self) }
                        self.venueReservations = self.venueResByVenue.values.flatMap { $0 }.sorted { $0.date < $1.date }
                    }
                }
        }
        if changed { venueReservations = venueResByVenue.values.flatMap { $0 }.sorted { $0.date < $1.date } }
    }
    
    /// Ekip değişikliği: kurallar "teamChange.uid" ile kimin değiştiğini kontrol eder
    private func teamUpdate(_ bizId: String, _ fields: [AnyHashable: Any]) async -> String? {
        do {
            try await db.collection("businesses").document(bizId).updateData(fields)
            return nil
        } catch {
            return String(localized: "Not saved: \(error.localizedDescription)")
        }
    }
    
    /// Ekibe kullanıcı adıyla davet. Sadece kendi rolümden DÜŞÜK bir rol verebilirim.
    func inviteTeamMember(bizId: String, username raw: String, role: VenueRole) async -> String? {
        guard let me = currentUser, let mine = myRole(in: bizId), mine.canManageTeam else { return String(localized: "You can't add people to this team.") }
        guard mine.assignableRoles.contains(role) else { return String(localized: "You can only add roles below yours.") }
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "@", with: "")
        guard !name.isEmpty else { return String(localized: "Enter a username.") }
        guard let biz = allBusinesses.first(where: { $0.id == bizId }) else { return String(localized: "Venue not found.") }
        do {
            let s = try await db.collection("users").whereField("usernameLower", isEqualTo: name).limit(to: 1).getDocuments()
            guard let doc = s.documents.first else { return String(localized: "No one is called @\(name).") }
            let uid = doc.documentID
            if uid == me.id { return String(localized: "That's you.") }
            if biz.ownerId == uid { return "@\(name) is the owner." }
            if let r = biz.role(of: uid) { return "@\(name) is already on the team (\(r.title))." }
            return await teamUpdate(bizId, [
                FieldPath(["teamInvites", uid]): role.rawValue,
                FieldPath(["invitedIds"]): FieldValue.arrayUnion([uid]),
                FieldPath(["teamChange"]): ["uid": uid]
            ])
        } catch {
            return String(localized: "Invite not sent: \(error.localizedDescription)")
        }
    }
    
    func cancelTeamInvite(bizId: String, uid: String) async -> String? {
        await teamUpdate(bizId, [
            FieldPath(["teamInvites", uid]): FieldValue.delete(),
            FieldPath(["invitedIds"]): FieldValue.arrayRemove([uid]),
            FieldPath(["teamChange"]): ["uid": uid]
        ])
    }
    
    func changeTeamRole(bizId: String, uid: String, to role: VenueRole) async -> String? {
        guard let me = currentUser?.id, let mine = myRole(in: bizId), mine.assignableRoles.contains(role),
              let biz = allBusinesses.first(where: { $0.id == bizId }), biz.canEditMember(uid, by: me) else { return String(localized: "You can't change this person's role.") }
        return await teamUpdate(bizId, [
            FieldPath(["team", uid]): role.rawValue,
            FieldPath(["teamChange"]): ["uid": uid]
        ])
    }
    
    func removeTeamMember(bizId: String, uid: String) async -> String? {
        guard let me = currentUser?.id, let biz = allBusinesses.first(where: { $0.id == bizId }) else { return String(localized: "Venue not found.") }
        if biz.isMainOwner(uid) { return String(localized: "The main owner can't be removed.") }
        guard biz.canEditMember(uid, by: me) else { return String(localized: "Only the main owner can remove another owner.") }
        return await teamUpdate(bizId, [
            FieldPath(["team", uid]): FieldValue.delete(),
            FieldPath(["teamIds"]): FieldValue.arrayRemove([uid]),
            FieldPath(["teamChange"]): ["uid": uid]
        ])
    }
    
    /// Davet kabul: davette yazan rolle ekibe gir
    func acceptTeamInvite(_ biz: BusinessProfile) async -> String? {
        guard let uid = currentUser?.id, let role = biz.invitedRole(of: uid) else { return String(localized: "This invite is no longer valid.") }
        return await teamUpdate(biz.id, [
            FieldPath(["team", uid]): role.rawValue,
            FieldPath(["teamIds"]): FieldValue.arrayUnion([uid]),
            FieldPath(["teamInvites", uid]): FieldValue.delete(),
            FieldPath(["invitedIds"]): FieldValue.arrayRemove([uid]),
            FieldPath(["teamChange"]): ["uid": uid]
        ])
    }
    
    func declineTeamInvite(_ biz: BusinessProfile) async -> String? {
        guard let uid = currentUser?.id else { return nil }
        return await cancelTeamInvite(bizId: biz.id, uid: uid)
    }
    
    /// Ekipten kendim ayrılırım (ana sahip ayrılamaz)
    func leaveVenue(bizId: String) async -> String? {
        guard let uid = currentUser?.id, myRole(in: bizId) != nil else { return nil }
        if allBusinesses.first(where: { $0.id == bizId })?.isMainOwner(uid) == true { return String(localized: "The main owner can't leave. Contact us to transfer ownership.") }
        return await teamUpdate(bizId, [
            FieldPath(["team", uid]): FieldValue.delete(),
            FieldPath(["teamIds"]): FieldValue.arrayRemove([uid]),
            FieldPath(["teamChange"]): ["uid": uid]
        ])
    }
    
    /// Ekip ekranı için kullanıcı bilgileri
    func fetchUsers(_ ids: [String]) async -> [String: User] {
        var out: [String: User] = [:]
        for id in Set(ids) where !id.isEmpty {
            if let d = try? await db.collection("users").document(id).getDocument(), let u = try? d.data(as: User.self) {
                out[id] = u
            }
        }
        return out
    }
    
    // MARK: - MEKÂN BAŞVURULARI (admin onayı)
    func listenToMyClaims() {
        guard let uid = currentUser?.id else { return }
        myClaimsListener?.remove()
        myClaimsListener = db.collection("venueClaims").whereField("userId", isEqualTo: uid)
            .addSnapshotListener { [weak self] snap, _ in
                Task { @MainActor [weak self] in
                    guard let self = self, let docs = snap?.documents else { return }
                    let dismissed = Set(UserDefaults.standard.stringArray(forKey: "noct.dismissedClaims") ?? [])
                    // Kimlik her zaman belge kimliğinden alınır (silme ve gizleme doğru belgeye gitsin)
                    self.myClaims = docs.compactMap { d -> VenueClaim? in
                        guard var c = try? d.data(as: VenueClaim.self) else { return nil }
                        c.id = d.documentID
                        return c
                    }
                    .filter { !dismissed.contains($0.id) }.sorted { $0.createdAt > $1.createdAt }
                }
            }
    }
    
    /// Noct'ta kayıtlı bir mekân → başvuru hedefi
    func claimTarget(for spot: NoctSpot) -> ClaimTarget {
        let biz = allBusinesses.first(where: { $0.id == spot.id })
        return ClaimTarget(venueId: spot.id, name: spot.name, address: biz?.details.address ?? "", type: spot.type,
                           lat: spot.lat, lon: spot.lon, uniqueMapId: biz?.uniqueMapId ?? noctMapId(lat: spot.lat, lon: spot.lon),
                           isManaged: spot.isManaged)
    }
    
    /// Apple Haritalar sonucu → başvuru hedefi (aynı yer Noct'ta varsa onu kullanır)
    func claimTarget(for item: MKMapItem) -> ClaimTarget {
        let lat = item.placemark.coordinate.latitude, lon = item.placemark.coordinate.longitude
        let mapId = noctMapId(lat: lat, lon: lon)
        if let b = allBusinesses.first(where: { $0.uniqueMapId == mapId }) {
            return claimTarget(for: NoctSpot(fromBusiness: b))
        }
        var type = item.pointOfInterestCategory?.rawValue.replacingOccurrences(of: "MKPOICategory", with: "") ?? ""
        if type.isEmpty { type = "Venue" }
        return ClaimTarget(venueId: nil, name: item.name ?? "Venue", address: item.placemark.title ?? "", type: type,
                           lat: lat, lon: lon, uniqueMapId: mapId)
    }
    
    func submitVenueClaim(target: ClaimTarget, role: VenueRole, fullName: String, phone: String, note: String, docs: [ClaimDocument], reservationMode: String? = nil) async -> String? {
        guard let me = currentUser else { return String(localized: "Please sign in first.") }
        guard !docs.isEmpty else { return String(localized: "Add at least one document.") }
        let name = String(fullName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
        guard name.count >= 2 else { return String(localized: "Enter your name and surname.") }
        guard noctPhoneLooksValid(phone) else { return String(localized: "Enter a valid phone number.") }
        if let id = target.venueId, myRole(in: id) != nil { return String(localized: "You're already on this venue's team.") }
        // Haritadaki kamuya açık alan (OpenStreetMap): başvurudan önce Noct'a kaydedilir
        if let id = target.venueId, id.hasPrefix("osm_"), !allBusinesses.contains(where: { $0.id == id }) {
            let s = osmSpots.first { $0.id == id } ?? NoctSpot(id: id, name: target.name, type: target.type, lat: target.lat, lon: target.lon, visitors: 0, img: "", currentMusic: "", instagram: "", tags: [], events: [])
            if let e = await materializePlace(s) { return e }
        }
        let pending = myClaims.filter { $0.status == "pending" }
        if pending.contains(where: { $0.uniqueMapId == target.uniqueMapId }) { return String(localized: "You already have a pending request for this venue.") }
        guard pending.count < 3 else { return String(localized: "You have 3 requests waiting. Please wait until they're reviewed.") }
        let cleanPhone = noctCleanPhone(phone)
        var claim = VenueClaim(userId: me.id, username: me.username, fullName: name, phone: cleanPhone, role: role.rawValue,
                               note: String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(500)),
                               venueId: target.venueId ?? "", venueName: String(target.name.prefix(100)),
                               venueAddress: String(target.address.prefix(200)), venueType: String(target.type.prefix(60)),
                               lat: target.lat, lon: target.lon, uniqueMapId: target.uniqueMapId,
                               status: "pending", createdAt: Date())
        claim.docCount = docs.count
        if role == .owner || role == .manager, let m = reservationMode, ["off", "optional", "required"].contains(m) { claim.reservationMode = m }
        do {
            // Başvuru ve belgeleri tek seferde (biri olmadan diğeri kaydedilmez)
            let dict = try Firestore.Encoder().encode(claim)
            let ref = db.collection("venueClaims").document(claim.id)
            let batch = db.batch()
            batch.setData(dict, forDocument: ref)
            for (i, d) in docs.enumerated() {
                batch.setData(["img": d.jpeg.base64EncodedString(), "type": d.kind, "page": i, "createdAt": FieldValue.serverTimestamp()],
                              forDocument: ref.collection("docs").document(UUID().uuidString))
            }
            try await batch.commit()
            notify("adminClaim", ref: ["col": "venueClaims", "id": claim.id])
            // Ad-soyad ve telefon profile de kaydedilir (sadece kullanıcı görür)
            db.collection("users").document(me.id).collection("private").document("profile")
                .setData(["fullName": name, "phone": cleanPhone], merge: true) { [weak self] _ in Task { await self?.syncContactIndex(force: true) } }
            hasContactInfo = true
            return nil
        } catch {
            return String(localized: "Request not sent: \(error.localizedDescription)")
        }
    }
    
    /// Başvuruyu geri çek / sonucu kapat
    func deleteClaim(_ c: VenueClaim) {
        // Sonuçlanmış başvuru: bu telefonda kalıcı olarak gizle (sunucu silmeyi reddetse bile kart geri gelmesin)
        if c.status != "pending" {
            var d = UserDefaults.standard.stringArray(forKey: "noct.dismissedClaims") ?? []
            d.append(c.id); UserDefaults.standard.set(d, forKey: "noct.dismissedClaims")
        }
        myClaims.removeAll { $0.id == c.id }   // kart hemen kapansın
        db.collection("venueClaims").document(c.id).delete { _ in }
    }

    /// Mekânı Noct'tan kaldır (sadece ana sahip). Kamuya açık alansa silinmez, sadece yönetimi bırakılır.
    func closeVenue(bizId: String) async -> String? {
        guard let uid = currentUser?.id, let biz = allBusinesses.first(where: { $0.id == bizId }) ?? currentUser?.ownedBusinesses.first(where: { $0.id == bizId }) else { return String(localized: "Venue not found.") }
        guard biz.isMainOwner(uid) || isAdmin else { return String(localized: "Only the owner can close the venue.") }
        let ref = db.collection("businesses").document(bizId)
        do {
            if biz.isPublic {
                // Kamuya açık alan haritada kalır; sadece yönetimi bırakılır
                try await ref.updateData(["ownerId": ""])
            } else {
                // Fotoğraflar ve etkinlik afişleri de silinir
                for sub in ["photos", "posters"] {
                    if let s = try? await ref.collection(sub).getDocuments() { for d in s.documents { try? await d.reference.delete() } }
                }
                try await ref.delete()
                realSpots.removeAll { $0.id == bizId }
                allBusinesses.removeAll { $0.id == bizId }
                activeHotspots.removeAll { $0.id == bizId }
            }
            currentUser?.ownedBusinesses.removeAll { $0.id == bizId }
            return nil
        } catch {
            return String(localized: "Couldn't close the venue: \(error.localizedDescription)")
        }
    }
    
    // MARK: - ASKIYA ALMA
    func checkBanned(_ uid: String) {
        db.collection("banned").document(uid).getDocument { [weak self] snap, _ in
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.isBanned = snap?.exists ?? false
                self.banReason = snap?.data()?["reason"] as? String ?? ""
            }
        }
    }
    
    // MARK: - ADMIN PANELİ
    func loadAdminData() async {
        guard isAdmin else { return }
        await loadAdminFeatureRequests()
        if let s = try? await db.collection("venueClaims").whereField("status", isEqualTo: "pending").getDocuments() {
            adminClaims = s.documents.compactMap { try? $0.data(as: VenueClaim.self) }.sorted { $0.createdAt < $1.createdAt }
        }
        if let s = try? await db.collection("reports").whereField("status", isEqualTo: "open").limit(to: 100).getDocuments() {
            adminReports = s.documents.map { NoctReport(id: $0.documentID, data: $0.data()) }
                .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        }
        if let s = try? await db.collection("banned").limit(to: 200).getDocuments() {
            adminBanned = s.documents.map { NoctBan(id: $0.documentID, data: $0.data()) }
                .sorted { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        }
    }
    
    /// Onay: mekân yoksa oluşturulur; varsa kişi istediği rolle eklenir
    func approveClaim(_ c: VenueClaim) async -> String? {
        guard isAdmin else { return String(localized: "Admins only.") }
        let role = c.roleValue
        do {
            var venueId = c.venueId
            if venueId.isEmpty {
                // Aynı yer bu arada eklendiyse onu kullan
                let s = try await db.collection("businesses").whereField("uniqueMapId", isEqualTo: c.uniqueMapId).limit(to: 1).getDocuments()
                venueId = s.documents.first?.documentID ?? ""
            }
            if venueId.isEmpty {
                let biz = BusinessProfile(ownerId: role == .owner ? c.userId : "", uniqueMapId: c.uniqueMapId, name: c.venueName,
                                          type: c.venueType.isEmpty ? "Venue" : c.venueType, instagram: "",
                                          coordinateLat: c.lat, coordinateLon: c.lon, logoBase64: "", description: "", musicStyle: "Mixed")
                var dict = try Firestore.Encoder().encode(biz)
                if !c.venueAddress.isEmpty, var det = dict["details"] as? [String: Any] {
                    det["address"] = c.venueAddress
                    dict["details"] = det
                }
                if role != .owner {
                    dict["team"] = [c.userId: role.rawValue]
                    dict["teamIds"] = [c.userId]
                }
                // Harita baloncukları için ülke / il / ilçe
                if let a = await VenueAreaStore.lookup(lat: c.lat, lon: c.lon) {
                    dict["country"] = a.country; dict["province"] = a.province; dict["district"] = a.district
                }
                try await db.collection("businesses").document(biz.id).setData(dict)
                venueId = biz.id
            } else {
                let ref = db.collection("businesses").document(venueId)
                var data: [AnyHashable: Any] = [
                    FieldPath(["teamInvites", c.userId]): FieldValue.delete(),
                    FieldPath(["invitedIds"]): FieldValue.arrayRemove([c.userId])
                ]
                // Mekânın zaten bir sahibi varsa yeni sahip "ortak sahip" olarak eklenir
                let existingOwner = (try? await ref.getDocument())?.data()?["ownerId"] as? String ?? ""
                if role == .owner && (existingOwner.isEmpty || existingOwner == c.userId) {
                    data[FieldPath(["ownerId"])] = c.userId
                    data[FieldPath(["team", c.userId])] = FieldValue.delete()
                    data[FieldPath(["teamIds"])] = FieldValue.arrayRemove([c.userId])
                } else {
                    data[FieldPath(["team", c.userId])] = role.rawValue
                    data[FieldPath(["teamIds"])] = FieldValue.arrayUnion([c.userId])
                }
                try await ref.updateData(data)
            }
            try await db.collection("venueClaims").document(c.id).updateData([
                "status": "approved", "venueId": venueId, "reviewedAt": FieldValue.serverTimestamp()
            ])
            adminClaims.removeAll { $0.id == c.id }
            notify("claimResult", ref: ["col": "venueClaims", "id": c.id])
            return nil
        } catch {
            return String(localized: "Could not approve: \(error.localizedDescription)")
        }
    }
    
    /// Admin: il / ilçe bilgisi olmayan tüm mekânlara bu bilgiyi yaz (mekân başına ~1 sn)
    // MARK: - KAMUYA AÇIK ALANLAR (stadyum, meydan, açık hava, festival alanı)
    /// Sahibi olmayan, Noct'un açtığı yerler. Organizatör ve sanatçılar etkinlik önerir, admin onaylar.
    var publicBusinesses: [BusinessProfile] { allBusinesses.filter { $0.isPublic } }

    /// Bu konumun 250 m yakınında zaten bir kamuya açık alan var mı
    func publicPlaceNear(lat: Double, lon: Double, excluding: String? = nil) -> BusinessProfile? {
        let here = CLLocation(latitude: lat, longitude: lon)
        return publicBusinesses.first { $0.id != excluding && CLLocation(latitude: $0.coordinateLat, longitude: $0.coordinateLon).distance(from: here) < 250 }
    }
    /// Öneri listesindeki bir adı var olan yere bağla (listede bir daha çıkmasın)
    func linkSeed(_ seed: String, to bizId: String) {
        guard isAdmin else { return }
        db.collection("businesses").document(bizId).updateData(["seedAliases": FieldValue.arrayUnion([seed])]) { _ in }
        if let i = allBusinesses.firstIndex(where: { $0.id == bizId }) { allBusinesses[i].seedAliases.append(seed); objectWillChange.send() }
    }
    func updatePublicVenue(_ id: String, name: String, type: String, address: String, lat: Double?, lon: Double?) async -> String? {
        guard isAdmin else { return String(localized: "Admins only.") }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard n.count >= 2 else { return String(localized: "Add a name.") }
        var data: [String: Any] = ["name": String(n.prefix(80)), "type": type, "tags": type.isEmpty ? [] : [type], "details.address": String(address.prefix(200))]
        if let la = lat, let lo = lon {
            data["coordinateLat"] = la; data["coordinateLon"] = lo
            if let a = await VenueAreaStore.lookup(lat: la, lon: lo) { data["country"] = a.country; data["province"] = a.province; data["district"] = a.district }
        }
        do {
            try await db.collection("businesses").document(id).updateData(data)
            if let i = allBusinesses.firstIndex(where: { $0.id == id }) {
                allBusinesses[i].name = String(n.prefix(80)); allBusinesses[i].type = type; allBusinesses[i].tags = type.isEmpty ? [] : [type]
                allBusinesses[i].details.address = address
                if let la = lat, let lo = lon { allBusinesses[i].coordinateLat = la; allBusinesses[i].coordinateLon = lo }
            }
            return nil
        } catch { return String(localized: "Couldn't save: \(error.localizedDescription)") }
    }
    func deletePublicVenue(_ id: String) async -> String? {
        guard isAdmin, allBusinesses.first(where: { $0.id == id })?.isPublic == true else { return String(localized: "Admins only.") }
        do {
            try await db.collection("businesses").document(id).delete()
            allBusinesses.removeAll { $0.id == id }
            realSpots.removeAll { $0.id == id }
            publishSpots()
            return nil
        } catch { return String(localized: "Couldn't delete: \(error.localizedDescription)") }
    }

    func createPublicVenue(name: String, type: String, lat: Double, lon: Double, address: String, mapId: String, seedName: String? = nil) async -> String? {
        guard isAdmin else { return String(localized: "Admins only.") }
        if let near = publicPlaceNear(lat: lat, lon: lon) {
            if let sn = seedName { linkSeed(sn, to: near.id) }
            return String(localized: "Already on Noct as “\(near.name)”. Edit that one instead.")
        }
        if let s = try? await db.collection("businesses").whereField("uniqueMapId", isEqualTo: mapId).limit(to: 1).getDocuments(), !s.documents.isEmpty {
            return String(localized: "This place is already on Noct.")
        }
        let biz = BusinessProfile(ownerId: "", uniqueMapId: mapId, name: name, type: type, instagram: "",
                                  coordinateLat: lat, coordinateLon: lon, logoBase64: "", description: "", musicStyle: "Mixed", tags: type.isEmpty ? [] : [type])
        do {
            var dict = try Firestore.Encoder().encode(biz)
            dict["isPublic"] = true
            if let sn = seedName { dict["seedName"] = sn }
            if !address.isEmpty, var det = dict["details"] as? [String: Any] { det["address"] = address; dict["details"] = det }
            if let a = await VenueAreaStore.lookup(lat: lat, lon: lon) {
                dict["country"] = a.country; dict["province"] = a.province; dict["district"] = a.district
            }
            try await db.collection("businesses").document(biz.id).setData(dict)
            return nil
        } catch { return String(localized: "Could not add: \(error.localizedDescription)") }
    }

    /// Admin: kamuya açık alanlara gelen etkinlik önerileri
    func fetchPublicGigRequests() async -> [GigRequest] {
        guard isAdmin else { return [] }
        var out: [GigRequest] = []
        // Sahiplenilmiş kamuya açık alanların önerilerine kendi ekipleri bakar
        for b in publicBusinesses.filter({ $0.ownerId.isEmpty && $0.team.isEmpty }).prefix(80) {
            if let s = try? await db.collection("businesses").document(b.id).collection("gigRequests").whereField("status", isEqualTo: "pending").getDocuments() {
                out += s.documents.compactMap { try? $0.data(as: GigRequest.self) }
            }
        }
        return out.sorted { $0.startTime < $1.startTime }
    }
    /// Haritadaki OpenStreetMap yerini Noct'a kaydet (etkinlik önerisi / sahiplenme öncesi). nil = tamam
    func materializePlace(_ s: NoctSpot) async -> String? {
        guard s.id.hasPrefix("osm_") else { return nil }
        if allBusinesses.contains(where: { $0.id == s.id }) { return nil }
        if let e = await ensurePlace(s) { return e }
        guard let snap = try? await db.collection("businesses").document(s.id).getDocument(),
              let biz = try? snap.data(as: BusinessProfile.self) else { return String(localized: "Couldn't reach Noct. Try again.") }
        if !allBusinesses.contains(where: { $0.id == biz.id }) { allBusinesses.append(biz) }
        if let raw = snap.data() { venueSources["extra", default: [:]][biz.id] = raw }
        var spot = NoctSpot(fromBusiness: biz)
        if spot.img.isEmpty { spot.img = s.img; spot.photoCredit = s.photoCredit }
        if !realSpots.contains(where: { $0.id == spot.id }) { realSpots.append(spot) }
        if !activeHotspots.contains(where: { $0.id == spot.id }) { activeHotspots.append(spot) }
        osmSpots.removeAll { $0.id == s.id }
        return nil
    }
    /// Onay için mekân kaydı: ekibindeysem kendi kopyam, admin isem genel liste
    func businessForApproval(_ id: String) -> BusinessProfile? {
        currentUser?.ownedBusinesses.first { $0.id == id } ?? (isAdmin ? allBusinesses.first { $0.id == id } : nil)
    }

    func backfillVenueAreas(progress: @escaping (Int, Int) -> Void) async -> Int {
        guard isAdmin else { return 0 }
        let todo = allBusinesses.filter { $0.province.isEmpty && ($0.coordinateLat != 0 || $0.coordinateLon != 0) }
        var done = 0
        for (i, b) in todo.enumerated() {
            progress(i + 1, todo.count)
            if let a = await VenueAreaStore.lookup(lat: b.coordinateLat, lon: b.coordinateLon) {
                try? await db.collection("businesses").document(b.id).updateData(["country": a.country, "province": a.province, "district": a.district])
                done += 1
            }
            try? await Task.sleep(nanoseconds: 1_300_000_000)
        }
        return done
    }
    
    func rejectClaim(_ c: VenueClaim, reason: String) async -> String? {
        guard isAdmin else { return String(localized: "Admins only.") }
        do {
            try await db.collection("venueClaims").document(c.id).updateData([
                "status": "rejected",
                "adminNote": String(reason.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)),
                "reviewedAt": FieldValue.serverTimestamp()
            ])
            adminClaims.removeAll { $0.id == c.id }
            notify("claimResult", ref: ["col": "venueClaims", "id": c.id])
            return nil
        } catch {
            return String(localized: "Could not reject: \(error.localizedDescription)")
        }
    }
    
    func resolveReport(_ r: NoctReport) {
        db.collection("reports").document(r.id).updateData(["status": "resolved"]) { _ in }
        adminReports.removeAll { $0.id == r.id }
    }
    
    /// Hesabı askıya al: kullanıcı uygulamayı kullanamaz, yeni içerik oluşturamaz
    func banUser(uid: String, username: String, reason: String) async -> String? {
        guard isAdmin, !uid.isEmpty else { return String(localized: "Admins only.") }
        if uid == currentUser?.id { return String(localized: "You can't suspend yourself.") }
        do {
            try await db.collection("banned").document(uid).setData([
                "uid": uid, "username": username,
                "reason": String(reason.trimmingCharacters(in: .whitespacesAndNewlines).prefix(300)),
                "createdAt": FieldValue.serverTimestamp()
            ])
            await loadAdminData()
            return nil
        } catch {
            return String(localized: "Could not suspend: \(error.localizedDescription)")
        }
    }
    
    func unbanUser(_ uid: String) {
        db.collection("banned").document(uid).delete { _ in }
        adminBanned.removeAll { $0.id == uid }
    }
}


// MARK: - ETKİNLİK AFİŞLERİ (ayrı dokümanlardan, önbellekli)
@MainActor
final class PosterStore: ObservableObject {
    static let shared = PosterStore()
    @Published var images: [String: String] = [:]
    private var loading: Set<String> = []
    private let db = Firestore.firestore()
    
    func load(venueId: String, eventId: String) async {
        guard !venueId.isEmpty, images[eventId] == nil, !loading.contains(eventId) else { return }
        loading.insert(eventId)
        if let d = try? await db.collection("businesses").document(venueId).collection("posters").document(eventId).getDocument(),
           let img = d.data()?["img"] as? String {
            images[eventId] = img
        }
        loading.remove(eventId)
    }
    
    func remember(eventId: String, img: String) { images[eventId] = img }
}

/// Arka planda çözülecek ham mekân verisi
struct NoctRawDocs: @unchecked Sendable { let items: [[String: Any]] }
struct NoctDecodedVenues: @unchecked Sendable { let bizs: [BusinessProfile]; let spots: [NoctSpot] }

// MARK: - GİZLİLİK: AYRI KAYITLAR (NoctPrivacy.swift'teki düzen)
extension NoctManager {
    /// Kendi kaydıma yaz: alanlar otomatik olarak doğru yere gider (profil / presence / özel durum)
    func writeMe(_ data: [String: Any], completion: ((Error?) -> Void)? = nil) {
        guard let uid = currentUser?.id ?? auth.currentUser?.uid else { completion?(nil); return }
        var main: [String: Any] = [:], pres: [String: Any] = [:], state: [String: Any] = [:]
        for (k, v) in data {
            let r = NoctUserSplit.root(k)
            if NoctUserSplit.presenceKeys.contains(r) { pres[k] = v }
            else if NoctUserSplit.stateKeys.contains(r) { state[k] = v }
            else { main[k] = v }
        }
        let touchesFriends = state.keys.contains { NoctUserSplit.friendViewKeys.contains(NoctUserSplit.root($0)) }
        let userRef = db.collection("users").document(uid)
        // Üç yazım aynı anda başlar (ekranda hemen görünür); hepsi bitince completion çağrılır
        let join = NoctWriteJoin(count: [main, pres, state].filter { !$0.isEmpty }.count) { [weak self] err in
            completion?(err)
            if touchesFriends { self?.scheduleFriendsViewSync() }
        }
        if !main.isEmpty { userRef.updateData(main) { e in Task { @MainActor in join.finish(e) } } }
        if !pres.isEmpty { db.collection("presence").document(uid).setData(NoctUserSplit.nest(pres), merge: true) { e in Task { @MainActor in join.finish(e) } } }
        if !state.isEmpty { userRef.collection("private").document("state").setData(NoctUserSplit.nest(state), merge: true) { e in Task { @MainActor in join.finish(e) } } }
    }

    /// Kendi presence ve özel durum kaydımı dinle
    func listenToMySplitDocs(uid: String) {
        selfPresenceListener?.remove(); selfStateListener?.remove()
        selfPresenceListener = db.collection("presence").document(uid).addSnapshotListener { [weak self] snap, _ in
            let d = snap?.data() ?? [:]
            let ok = snap != nil
            Task { @MainActor [weak self] in
                guard let self = self, ok else { return }
                self.selfPresenceRaw = d
                self.refreshMergedSelf()
            }
        }
        selfStateListener = db.collection("users").document(uid).collection("private").document("state").addSnapshotListener { [weak self] snap, _ in
            let d = snap?.data() ?? [:]
            let ok = snap != nil
            Task { @MainActor [weak self] in
                guard let self = self, ok else { return }
                self.selfStateRaw = d
                self.refreshMergedSelf()
            }
        }
        // Profil kartım (hakkında, ilgi alanları, semtler)
        selfCardListener?.remove()
        selfCardListener = NoctUserSplit.cardRef(uid).addSnapshotListener { [weak self] snap, _ in
            guard let snap = snap, snap.exists else { return }
            let d = snap.data() ?? [:]
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.selfCardRaw = d
                self.refreshMergedSelf()
            }
        }
        // Arkadaş listem ve istekler (social/{uid}): gizli profilde sadece arkadaşlarım okuyabilir
        selfSocialListener?.remove()
        selfSocialListener = db.collection("social").document(uid).addSnapshotListener { [weak self] snap, _ in
            guard let snap = snap else { return }
            let exists = snap.exists
            let d = snap.data() ?? [:]
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                if !exists {
                    // Yeni hesap: boş kayıt aç. Eski hesapta listeler hâlâ profil kaydındaysa sunucu taşıyana kadar bekle.
                    if let u = self.currentUser, !(u.friends.isEmpty && u.incomingRequests.isEmpty && u.outgoingRequests.isEmpty) { return }
                    self.db.collection("social").document(uid).setData(
                        ["friends": [String](), "incomingRequests": [String](), "outgoingRequests": [String]()]) { _ in }
                    return
                }
                self.selfSocialRaw = d
                self.refreshMergedSelf()
                self.syncFriendCount()
            }
        }
        // Beni engelleyenler (onları göremem, onlar da beni)
        blocksListener?.remove()
        blocksListener = db.collection("blocks").whereField("users", arrayContains: uid).addSnapshotListener { [weak self] snap, _ in
            let by = (snap?.documents ?? []).compactMap { $0.data()["by"] as? String }.filter { $0 != uid }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.blockedByIds = Set(by)
                self.friends.removeAll { self.blockedByIds.contains($0.id) }
                self.nearbyRadarUsers.removeAll { self.blockedByIds.contains($0.id) }
                self.insideUsers.removeAll { self.blockedByIds.contains($0.id) }
            }
        }
    }

    private func refreshMergedSelf() {
        guard var u = currentUser else { return }
        let previous = currentUser
        if let p = selfPresenceRaw { NoctUserSplit.apply(p, to: &u, keys: NoctUserSplit.presenceKeys) }
        if let st = selfStateRaw { NoctUserSplit.apply(st, to: &u, keys: NoctUserSplit.stateKeys) }
        if let so = selfSocialRaw { NoctUserSplit.apply(so, to: &u, keys: NoctUserSplit.socialKeys) }
        if let ca = selfCardRaw { NoctUserSplit.apply(ca, to: &u, keys: NoctUserSplit.cardKeys) }
        currentUser = u
        syncCurrentVenue(from: u)
        socialListsChanged(from: previous, to: u, force: false)
        scheduleFriendsViewSync()
    }

    /// Arkadaş / gelen istek listesi değişince: arkadaşları, planları ve istekleri yeniden kur
    private func socialListsChanged(from previous: User?, to user: User, force: Bool) {
        if force || user.friends != previous?.friends {
            fetchFriendsData(friendIds: user.friends)
            listenToFriendPlans()
        }
        if force || user.incomingRequests != previous?.incomingRequests {
            fetchRequestsData(ids: user.incomingRequests)
        }
    }

    /// Profilde görünen arkadaş sayısı herkese açık kayıtta (liste gizli olabilir, sayı değil)
    private func syncFriendCount() {
        guard let u = currentUser, selfSocialRaw != nil, u.friendCount != u.friends.count else { return }
        currentUser?.friendCount = u.friends.count
        db.collection("users").document(u.id).updateData(["friendCount": u.friends.count]) { _ in }
    }

    /// Sunucudaki "bulunduğum mekân" bilgisini yerel duruma uygula (yeni check-in / check-out'u ezmeden)
    func syncCurrentVenue(from u: User) {
        let server = u.currentVenueId ?? ((u.showOnline == false || u.hideVenues == true) ? ghostVenueId : nil)
        let lastCheckIn = UserDefaults.standard.object(forKey: "noct.checkInAt") as? Date
        // Az önce check-in yaptıysam sunucu henüz yazmamış olabilir
        if server == nil, currentVenueId != nil, let at = lastCheckIn, Date().timeIntervalSince(at) < 45 { return }
        // Az önce çıktıysam eski bilgi geri gelmesin
        if let rc = recentCheckout, server == rc.venueId, Date().timeIntervalSince(rc.at) < 45 { return }
        if currentVenueId != server { currentVenueId = server }
    }

    /// Eski hesaplar: hassas alanları ayrı kayıtlara taşı, herkese açık kayıttan sil
    /// Herkese açık kayıttaki hakkında / ilgi alanları / semtleri profil kartına taşı (kartta olan alanın üzerine yazılmaz).
    /// Eski 90 günlük sayılar silinir; paylaşım açıksa sunucu yeniden hesaplayıp karta yazar.
    func migrateCardFields(uid: String, raw: [String: Any]) {
        var wipe: [String: Any] = [:]
        for k in raw.keys where NoctUserSplit.cardKeys.contains(k) || ["rhythm90", "rhythm90At", "rhythmShared"].contains(k) { wipe[k] = FieldValue.delete() }
        guard !wipe.isEmpty else { return }
        let wasShared = raw["rhythmShared"] as? Bool == true
        let wipeData = wipe
        Task {
            do {
                let card = NoctUserSplit.cardRef(uid)
                let existing = (try? await card.getDocument())?.data() ?? [:]
                var move: [String: Any] = [:]
                for k in NoctUserSplit.cardKeys where existing[k] == nil { if let v = raw[k] { move[k] = v } }
                if !move.isEmpty { try await card.setData(move, merge: true) }
                try await self.db.collection("users").document(uid).updateData(wipeData)
                if wasShared { _ = await self.serverCall("rhythmShare", ref: ["on": true]) }
            } catch {
                self.cardMigratedUid = nil
            }
        }
    }

    /// Başkasının profil kartı (gizli profilde arkadaş değilsem okunamaz → nil)
    func fetchProfileCard(_ uid: String) async -> [String: Any]? {
        guard let d = try? await NoctUserSplit.cardRef(uid).getDocument(), d.exists else { return nil }
        return d.data()
    }

    func migrateSplitFields(uid: String, raw: [String: Any]) {
        var pres: [String: Any] = [:], state: [String: Any] = [:], wipe: [String: Any] = [:]
        for (k, v) in raw {
            if NoctUserSplit.presenceKeys.contains(k) { pres[k] = v; wipe[k] = FieldValue.delete() }
            else if NoctUserSplit.stateKeys.contains(k) { state[k] = v; wipe[k] = FieldValue.delete() }
        }
        guard !wipe.isEmpty else { return }
        let userRef = db.collection("users").document(uid)
        let presRef = db.collection("presence").document(uid)
        let stRef = userRef.collection("private").document("state")
        // Mekân bilgisini sunucu yönetir; sadece online / radar bilgisi taşınır
        pres.removeValue(forKey: "currentVenueId"); pres.removeValue(forKey: "checkInAt")
        // Gece geçmişini (check-in kayıtları) sunucu yazar; eski kayıtlar bir kez sunucu üzerinden taşınır
        let history: Set<String> = ["visitedVenueIds", "venueVisits", "checkInDays"]
        let presData = pres
        let own = state.filter { !history.contains($0.key) }
        let hasHistory = state.keys.contains(where: { history.contains($0) })
        let wipeData = wipe
        Task {
            do {
                if !presData.isEmpty { try await presRef.setData(presData, merge: true) }
                if !own.isEmpty { try await stRef.setData(own, merge: true) }
                if hasHistory {
                    let r = await self.serverCall("migrateHistory", ref: [:])
                    guard r?["ok"] as? Bool == true else { self.splitMigratedUid = nil; return }
                }
                try await userRef.updateData(wipeData)
            } catch {
                self.splitMigratedUid = nil
            }
        }
    }

    // MARK: Arkadaşların gördüğü kısım
    func scheduleFriendsViewSync() {
        friendsViewTask?.cancel()
        friendsViewTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await self?.syncFriendsView()
        }
    }

    private func syncFriendsView() async {
        guard let me = currentUser, selfStateRaw != nil else { return }
        let showHistory = me.hideVenues != true
        let sig = [me.friends.sorted().joined(separator: ","), (me.going ?? []).joined(separator: ","), (me.interested ?? []).joined(separator: ","),
                   me.tonightStatus ?? "", "\(me.tonightStatusAt?.timeIntervalSince1970 ?? 0)", "\(showHistory)",
                   showHistory ? (me.visitedVenueIds ?? []).joined(separator: ",") : "", showHistory ? "\((me.venueVisits ?? [:]).values.reduce(0, +))" : "",
                   showHistory ? "\((me.checkInDays ?? []).count)" : ""].joined(separator: "|")
        guard sig != lastFriendsViewSig else { return }
        var d: [String: Any] = ["viewers": me.friends, "going": me.going ?? [], "interested": me.interested ?? []]
        if let st = me.tonightStatus { d["tonightStatus"] = st; d["tonightStatusAt"] = Timestamp(date: me.tonightStatusAt ?? Date()) }
        if showHistory {
            d["visitedVenueIds"] = me.visitedVenueIds ?? []
            d["venueVisits"] = me.venueVisits ?? [:]
            d["checkInDays"] = me.checkInDays ?? []
        }
        do {
            try await db.collection("friendsView").document(me.id).setData(d)
            lastFriendsViewSig = sig
        } catch {}
    }

    /// Arkadaşlarımın bana açtığı kısım (gidiyorum, bu gece durumu, geçmiş)
    func listenToFriendViews() {
        guard let uid = currentUser?.id else { return }
        if friendViewListener != nil { return }
        friendViewListener = db.collection("friendsView").whereField("viewers", arrayContains: uid).addSnapshotListener { [weak self] snap, _ in
            let raw = (snap?.documents ?? []).map { ($0.documentID, $0.data()) }
            Task { @MainActor [weak self] in
                guard let self = self else { return }
                self.friendViews = Dictionary(raw, uniquingKeysWith: { a, _ in a })
                self.recomputeFriends()
            }
        }
    }

    func recomputeFriends() {
        let ids = Set(listenedFriendIds)
        // Arkadaşlarımın bulunduğu mekânlar başka şehirde olabilir
        ensureVenuesLoaded(friendPresence.values.compactMap { $0["currentVenueId"] as? String })
        friends = friendsByChunk.values.flatMap { $0 }
            .filter { ids.contains($0.id) && !blockedByIds.contains($0.id) }
            .map { base in
                var u = base
                NoctUserSplit.apply(friendPresence[u.id] ?? [:], to: &u, keys: NoctUserSplit.presenceKeys)
                NoctUserSplit.apply(friendViews[u.id] ?? [:], to: &u, keys: NoctUserSplit.friendViewKeys)
                // "Gittiğim mekânları gizle": bulunduğu mekân hiçbir yerde (mesajlar dahil) gösterilmez
                if u.hideVenues == true { u.currentVenueId = nil; u.checkInAt = nil }
                return u
            }
            .sorted { ($0.isOnline ? 0 : 1, $0.username.lowercased()) < ($1.isOnline ? 0 : 1, $1.username.lowercased()) }
    }

    /// Herkese açık profil bilgisi (radar ve "içeride" listesi için, oturum boyunca önbellekte)
    func publicUsers(_ ids: [String]) async -> [String: User] {
        let missing = Array(Set(ids.filter { !$0.isEmpty && publicUserCache[$0] == nil }))
        for start in stride(from: 0, to: missing.count, by: 10) {
            let chunk = Array(missing[start..<min(start + 10, missing.count)])
            if let s = try? await db.collection("users").whereField(FieldPath.documentID(), in: chunk).getDocuments() {
                for d in s.documents { if let u = try? d.data(as: User.self) { publicUserCache[u.id] = u } }
            }
        }
        var out: [String: User] = [:]
        for id in ids { if let u = publicUserCache[id] { out[id] = u } }
        return out
    }

    // MARK: Sunucu (check-in / check-out)
    /// Noct sunucusuna istek: yanıt JSON'u (ağ hatasında nil)
    func serverCall(_ type: String, ref: [String: Any]) async -> [String: Any]? {
        guard let url = URL(string: noctPushURL), let user = auth.currentUser, let tok = try? await user.getIDToken() else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(tok)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["type": type, "to": [], "ref": ref])
        req.timeoutInterval = 20
        guard let (data, _) = try? await URLSession.shared.data(for: req) else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    /// Gizli moddan çıkınca, hâlâ mekândaysam sunucu yeniden doğrulayıp görünür yapar
    func serverRevealVenue(_ venueId: String) async {
        var ref: [String: Any] = ["venueId": venueId, "ghost": false, "reveal": true, "hour": Calendar.current.component(.hour, from: Date()), "day": noctDayKey()]
        if let l = userLocation { ref["lat"] = l.coordinate.latitude; ref["lon"] = l.coordinate.longitude; ref["acc"] = l.horizontalAccuracy }
        _ = await serverCall("checkIn", ref: ref)
    }
}

/// Birden fazla yazımın bitişini bekler
final class NoctWriteJoin {
    private var left: Int
    private var err: Error?
    private let done: (Error?) -> Void
    init(count: Int, done: @escaping (Error?) -> Void) {
        self.left = count; self.done = done
        if count == 0 { done(nil) }
    }
    func finish(_ e: Error?) {
        if err == nil { err = e }
        left -= 1
        if left == 0 { done(err) }
    }
}


// MARK: - PLAN BAŞLADI HATIRLATMASI
extension NoctManager {
    /// Katıldığım planların saati gelince: "Oradaysan check-in yap, vazgeçtiysen plandan çık"
    func schedulePlanStartReminders() {
        guard let me = currentUser?.id else { return }
        let center = UNUserNotificationCenter.current()
        let mine = friendPlans.filter { $0.attendees.contains(me) && $0.date > Date() && $0.date < Date().addingTimeInterval(7 * 86400) }
        center.getPendingNotificationRequests { reqs in
            let old = reqs.map(\.identifier).filter { $0.hasPrefix("plan_start_") }
            Task { @MainActor in
                center.removePendingNotificationRequests(withIdentifiers: old)
                for p in mine {
                    let c = UNMutableNotificationContent()
                    c.title = String(localized: "\(p.venueName) plan has started")
                    c.body = String(localized: "Are you there? Open Noct to check in, or let your friends know you changed plans.")
                    c.sound = .default
                    c.threadIdentifier = "plan_\(p.id)"
                    c.userInfo = ["link": "noct://p/\(p.id)"]
                    let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: p.date)
                    center.add(UNNotificationRequest(identifier: "plan_start_\(p.id)", content: c,
                                                     trigger: UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)))
                }
            }
        }
    }
}
