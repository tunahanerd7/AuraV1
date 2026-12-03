# Noct — Ürün, Ekran ve Dil İncelemesi

**Tarih:** 18 Kasım 2026  
**Yöntem:** Aktif SwiftUI kaynakları, Firestore kuralları, Cloudflare Worker, yerel yönetim paneli, kullanım/gizlilik sayfaları ve `Localizable.xcstrings` üzerinde statik inceleme. Xcode'da açılıp çalıştırılmadı; derleme, cihazda ekran kontrolü ve test yapılmadı. Yedek klasörler ana inceleme kapsamına alınmadı.

## Genel değerlendirme

Noct artık kod düzeyinde yalnızca gece akışından ibaret değil. Bugün ekranında ilgi alanına göre etkinlik şeridi; etkinliklerde yoga, koşu, gündüz/sahil, kültür ve yeme içme türleri; şehir haritasında açık alanlar; profilde seçilmiş ilgi alanları ve isteğe bağlı 90 günlük katılım özeti bulunuyor. Bu, ürünün gündüz kullanımına doğru gerçek bir genişleme.

Şu an en büyük ihtiyaç yeni özellik eklemek değil; **gizlilik vaadini kurallarla aynı hâle getirmek, etkinlik kategorilerini tek kaynaktan yönetmek, reklam/öne çıkarma etiketini açık yapmak ve yayın öncesi temel akışları sadeleştirmek.**

## Öncelikli bulgular

### P1 — Rehber eşleştirme kodları tahmin edilip tek tek sorgulanabilir

[NoctContacts.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctContacts.swift:13) telefon/e-postayı sabit, istemcide bulunan bir önekle SHA-256'ya çeviriyor. [Firestore kuralları](/Users/tunahan.erd/Desktop/AuraV1/firestore.rules:377) oturum açmış herkese `contactIndex` belgelerini `get` ile tek tek okuma izni veriyor; koleksiyonu listelemeyi kapatmak tek başına korumuyor. Telefon numaralarının olası değerleri sınırlı olduğundan, bir kullanıcı çok sayıda tahmini hash üretip karşılık gelen hesap kimliklerini arayabilir. Ekrandaki “Kişilerin telefonundan çıkmaz, yalnızca karıştırılmış kodları karşılaştırırız” açıklaması da hash kodlarının servise gittiğini söylemiyor ([NoctContacts.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctContacts.swift:203)).

**Öneri:** İstemciye doğrudan belge okuma yetkisi vermeyin. Hash üretimini gizli anahtarlı sunucu HMAC'ine taşıyın, sorguları hız sınırlaması ve kötüye kullanım tespitiyle sunucudan yürütün. Metinde ham rehberin yüklenmediğini ama eşleşme için özetlenmiş tanımlayıcıların sunucuya gönderildiğini açıkça belirtin. Bu değişiklik yapılana kadar rehber bulmayı yayına açmamak daha güvenli.

### P1 — “Arkadaşlara özel profil” Firestore erişim kuralı değil, ekran davranışı

[Firestore kuralları](/Users/tunahan.erd/Desktop/AuraV1/firestore.rules:162) `users/{userId}` ana kaydını tüm giriş yapmış hesaplara okutuyor. Profil ekranı özel profili arayüzde kilitlese de kurallar `profilePrivate` durumuna göre alanları gizlemiyor. Ana kayıtta tutulan biyografi/ilgi alanları gibi alanlar doğrudan veritabanı istemcisiyle okunabilir. Ayardaki “Diğerleri adını ve fotoğrafını görür” vaadiyle bu davranış çelişebilir.

**Öneri:** Herkese açık profil alanlarıyla arkadaşlara özel alanları ayrı dokümanlara bölün veya özel profil için sunucu/Firestore erişimini arkadaşlık durumuna göre gerçekten sınırlandırın. Gizlilik metnindeki “ad ve fotoğraf dışında görünmez” ifadesini de sadece teknik kural uygulandıktan sonra kullanın. Aynı erişim denetimini profil paylaşımlı 90 günlük `rhythm90` alanlarına uygulayın: bu sayılar `users` ana kaydında duruyor ve ana kayıt tüm giriş yapanlara açık.

### P1 — Profilde paylaşılan 90 günlük sayılar istemciden değiştirilebilir

Etkinlik özeti, `rhythm90` ve `rhythmShared` alanlarını istemciden doğrudan `users/{uid}` ana kaydına yazıyor ([NoctScene.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctScene.swift:196)). Mevcut kullanıcı güncelleme kuralı bu alanları salt okunur veya sunucu tarafından doğrulanmış yapmıyor. Değiştirilmiş bir istemci, profilinde sahte katılım sayıları yayımlayabilir.

**Öneri:** Sayıları sunucuda üretip yalnızca oradan yazın. Bu yapılamıyorsa başlığı “doğrulanmış katılım” gibi sunmayın; bunun kullanıcı tarafından paylaşılan check-in özeti olduğunu açıkça belirtin.

### P1 — Güvenli Gece kaydı başarısız olsa bile açık görünebilir

[Güvenli Gece başlatma akışında](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctSafety.swift:51) Firestore yazımı `try?` ile hatayı yok sayıyor, ardından kayıt başarılı mı kontrol etmeden `mySafety` etkinleştiriliyor ve arkadaşlara mesaj gönderiliyor. Ağ/izin hatasında kullanıcı kendini paylaşıyor sanabilir ama seçtiği arkadaşlarda kayıt oluşmamış olabilir.

**Öneri:** Önce sunucuya yazıp sonucu doğrulayın; başarılı olunca “açık” durumuna geçin ve mesaj gönderin. Başarısızlıkta anlaşılır hata gösterip tekrar deneme seçeneği verin. Acil durum özelliklerinde sessiz başarısızlık kabul edilmemeli.

### P1 — Kullanım koşullarındaki radar mesafesi uygulamayla uyuşmuyor

Türkçe ve İngilizce kullanım koşulları radarın yaklaşık **100 metre** gösterdiğini söylüyor ([terms-tr.html](/Users/tunahan.erd/Desktop/AuraV1/NoctWebsite/terms-tr.html:20), [terms.html](/Users/tunahan.erd/Desktop/AuraV1/NoctWebsite/terms.html:20)); uygulama ve Firestore açıklamaları yaklaşık **500 metre** diyor. Bu bir çeviri hatası değil, iki dilde de eskimiş ürün bilgisi.

**Öneri:** Her iki koşul sayfasını gerçek davranışla eşitleyin. Güvenli Gece için ayrıca “uygulama kapanınca son konum görünmeye devam eder” açıklaması ekranda zaten var; koşullarda da aynı sınır açıkça anlatılsın.

## Ekran gruplarına göre değerlendirme

### Bugün / etkinlik keşfi

- Üst ekranın adı ve başlığı artık gün boyu kullanım için uygun: “Today / What's on today?”. İlgi alanı şeridinin etkinlik kategorileriyle birlikte kullanılması doğru yön.
- **Brunch eşleşmesi kaçabilir:** `Brunch` ilgi alanı `day` alanına eşleniyor; ancak etkinlik `Other` olarak açılıp bir kafe mekânında düzenlenirse sınıflandırıcı önce mekânı `food` sayıyor. Akış önce etkinliğin kategorisine, sonra müzik ve mekân bilgisine gidiyor; etkinlik başlığı “brunch” eşleşmesi kategori filtresinden sonra kontrol ediliyor. Bu yüzden kullanıcı brunch seçtiği hâlde ilgili etkinlik gündüz şeridine girmeyebilir ([NoctScene.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctScene.swift:63), [NoctScene.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctScene.swift:214)).
- **Tek kategori kaynağı yok:** Etkinlik oluşturucuda 17 kategori var; öneri/aktivite özeti ise 6 üst kategori kullanıyor. Canlı müzik mevcut üst kategoride gece hayatına dahil. Bu bilinçli ürün kararı olabilir, ancak daha önce tarif edilen 7 kanal ile aynı değil ([NoctListKit.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctListKit.swift:207), [NoctScene.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctScene.swift:22)).
- **Öneri:** Tek bir kategori sözlüğü oluşturun. Canlı müzik ayrı kanal olacak mı, gece hayatının alt türü mü olacak karar verin. Etkinlik kategorisi, ilgi alanı, öneri sıralaması, 90 günlük özet ve işletme raporu aynı sınıflandırmayı kullansın. “Other” seçildiğinde başlık/etiket eşleşmesine izin verin veya kullanıcıdan daha net tür seçmesini isteyin.
- Ücretli öne çıkarma sıralamada `+100` puan alıyor; etkinlik kartlarında görünür işaret çoğunlukla parıltılı çerçeve, ayrıntıda ise “Promoted” etiketi var ([NoctTonight.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctTonight.swift:518), [NoctHelpers.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctHelpers.swift:1223)). **Öneri:** Her gösterim yüzeyinde açık “Sponsorlu” etiketi kullanın; yalnızca renk/ışıltı ile reklam olduğunu anlatmayın.

### Profil / Noct Ritmi

- Güncel kart, seçilmiş ilgi alanlarını yüzdelere çevirmiyor; kart “Noct Ritmi” olarak tercihleri gösteriyor. Bu, önceki yüzde grafiğinden daha dürüst ve tutarlı.
- Son 90 gün özeti ayrıca gösteriliyor ve kullanıcı paylaşımı kapatabiliyor. Ancak özet başlığı gerçek etkinlik katılımı iddiasında bulunuyor; sunucu check-in sırasında mekândaki o anki etkinliklerden ilk eşleşeni seçiyor, kullanıcı hangi etkinliğe katıldığını seçmiyor ([worker.js](/Users/tunahan.erd/Desktop/AuraV1/NoctPushServer/worker.js:760)). Aynı mekânda eşzamanlı etkinlik varsa yanlış etkinlik yazılabilir; etkinlikte olmayan biri de mekânda bulunduğu için etkinliğe katılmış sayılabilir.
- **Öneri:** Bunu “etkinlik sırasında mekânda check-in” olarak adlandırın veya etkinliğe özel QR/katılım onayı ekleyin. Birden fazla etkinlik varsa kullanıcıya doğru etkinliği seçtirin. Profilde yalnızca alan bazlı sayıları paylaşma iyi bir mahremiyet tercihi; fakat sayıların kaynağı sunucuda doğrulanmalı.
- Özette 6 kategori tek yatay sıraya sığıyor ve adlar 9 puntoya kadar küçülebiliyor ([NoctScene.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctScene.swift:113)). **Öneri:** 2 satırlı 3 sütun, yatay kaydırma veya en fazla 3 öne çıkan kategori kullanın; küçük ekranda okunabilirliği koruyun.

### Şehir / harita / check-in

- Arama; mekân, etkinlik, sanatçı ve açık alanı bir araya getiriyor. Harita yaklaştıkça daha ayrıntılı içeriğe geçiyor; bu, keşif için güçlü bir yapı.
- Check-in’in sunucuda doğrulanması ve gizli modun ayrı ele alınması doğru mimari yön. Check-in’in neyi kanıtladığını (mekâna yakınlığı) etkinliğe katılım veya bilet doğrulamasıyla karıştırmayın.
- Kullanım koşullarındaki 100/500 metre uyumsuzluğu giderilmeli. Aynı mesafeyi uygulama içi açıklamalar, web metni ve destek metinlerinde tutarlı kullanın.

### Mesajlar / planlar / radar / anlar

- Plan, anlık içerik, arkadaşlık ve radar farklı değerler sağlıyor; fakat tek “NoctNoct” adı mesaj ve plan işlevlerini yeni kullanıcı için açıklamıyor.
- **Öneri:** Sekme adını kaldırmak şart değil; ilk kullanımda “Mesajlar ve planlar” alt açıklaması ekleyin veya daha açık bir sekme adı deneyin. Radar ve anlık içerik için de konum/kimlerin göreceği açıklaması eylemden önce görünmeli.
- Rehber davetindeki “gecenin nerede olduğunu gör” cümlesi uygulamayı tekrar geceye daraltıyor ([NoctContacts.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctContacts.swift:286)). Gündüz yönü için “şehirde ne var, arkadaşların ne planlıyor” benzeri kapsayıcı bir davet metni kullanın.

### Güvenli Gece

- Seçilen arkadaşlar, bitiş saati, “eve vardım” ve acil yardım yolu akışta anlaşılır. Konumun uygulama açıkken güncellendiği, kapanınca son konumun görünebileceği de açıklanıyor.
- Başlatma hatasının sessizce yok sayılması en önemli sorun. Ayrıca kullanıcı ayarladığı saatin otomatik olarak paylaşımı durdurduğunu bilse de arka plandaki belge etkin kalabilir; görünürlük `until` ile kesilse bile sunucu tarafında süresi dolan kaydın temizlenmesi/veri saklama süresi tanımlanmalı.
- Acil yardım butonu 112’yi arıyor; uygulama acil servis olmadığını belirtmeli. Bu ifade kullanım koşullarında mevcut.

### Mekân / işletme / rezervasyon / fırsatlar

- Mekân sayfası etkinlik, canlı durum, rezervasyon, avantaj ve ekip yönetimini taşıyor. İşletme panelleri için gelir sağlayabilecek gerçek araçlar var.
- İşletme için “rezervasyon isteği” ve kesin rezervasyon ayrımı kullanıcıya net anlatılmalı; mevcut metin mekân kabul edene kadar kesinleşmediğini söylüyor, bu iyi.
- Ücretsiz temel profil ile ücretli öne çıkarma/analitik ayrımı ileride satışta açık olmalı. Ücretli tanıtımın organik öneri sıralamasını etkilediği kart üzerinde görünmeli.

### Sanatçı / organizatör / menajer / seri / marka

- Profil başvurusu, mekâna etkinlik önerisi, seri/turne, ekip ve temsil izinleri güçlü bir işletme/üretici altyapısı oluşturuyor.
- Bu kadar çok yönetim rolü ve talep akışı ilk kullanıcı için karmaşık olabilir. **Öneri:** İlk yayın iletişiminde “herkese her şeyi” göstermeyin; sanatçı/organizatör araçlarını yalnızca yetkili profillerde ve bağlamında açın. Markalar ve seriler büyüme/gelir pilotu için değerli, ancak temel keşif deneyiminin önüne geçmemeli.
- Sanatçı/organizatör yönetim ekranında `PROFILE` başlığı çevrilmemiş ve Türkçe cihazda İngilizce kalır ([NoctSeries.swift](/Users/tunahan.erd/Desktop/AuraV1/AuraV1/NoctSeries.swift:459)). String Catalog'a “Profil” karşılığı eklenmeli.

### Giriş / profil / ayarlar / destek / yönetim

- Hesap, profil gizliliği, engelleme/şikâyet, bildirim ve Noct destek mesajları uygulamanın gerekli güven/operasyon katmanlarını kapsıyor.
- E-posta/telefon/ doğum tarihinin özel dokümanlara ayrılması iyi; ancak kullanıcı kök dokümanı okuma kuralı ve özel profil vaadi arasındaki fark çözülmeli.
- Yönetim paneli marka, sanatçı, mekân ve öne çıkarma süreçlerini tek yerde topluyor. Bu kadar geniş admin paneli için rol bazlı yetki, işlem günlüğü ve yanlışlıkla kaldırma/askıya alma için geri alma akışı önemli.
- Web gizlilik sayfaları halen taslak olduklarını ve uzman incelemesi gerektiğini açıkça söylüyor ([privacy-tr.html](/Users/tunahan.erd/Desktop/AuraV1/NoctWebsite/privacy-tr.html:9)). Yayımlanmadan önce metinler gerçek veri akışı ve Firestore kurallarıyla tekrar karşılaştırılmalı.

## Türkçe / İngilizce dil incelemesi

### Bulunan somut sorunlar

1. **Koşullarda radar hassasiyeti:** Türkçe ve İngilizce metinlerde 100 metre yazıyor; uygulama tarafı 500 metre. İki dildeki metin aynı eski bilgiyi taşıyor. Bu yüzden çeviri eşdeğerliği var ama ürün gerçeğiyle ikisi de yanlış.
2. **`PROFILE` çevrilmemiş:** Sanatçı/menajer panelindeki bölüm başlığı Türkçe arayüzde İngilizce görünebilir. “Profil” olarak yerelleştirilmeli.
3. **Rehber gizlilik açıklaması eksik:** “Kişilerin hiçbiri telefondan çıkmaz” ifadesi ham rehber listesinin yüklenmediğini anlatıyor; ama eşleşme için üretilen hash'lerin sunucuya gönderildiğini söylemiyor. Türkçe ve İngilizce kopyaya bu ayrım eklenmeli.
4. **Terminoloji dağınık:** “Wellness”, “Yoga & Wellness”, “Sport & outdoor”, “Day & beach”, “Day & outdoors” aynı taksonomiyi farklı isimlerle anlatıyor. Türkçede “wellness” bazı yerlerde aynen kalıyor, bazı yerlerde “iyi yaşam” gibi çevriliyor. Terim sözlüğü belirleyip kategori, filtre, profil ve istatistiklerde aynı adları kullanın.

### Genel çeviri durumu

`Localizable.xcstrings` içinde 2.550 anahtar var; 2.507'sinde Türkçe çeviri mevcut ve “new/needs review” durumundaki Türkçe kayıt bulunmuyor. Çevirisiz 43 kaydın çoğu emoji, sayı biçimi, marka/ürün adı veya iki dilde de aynı kullanılan kelimeler. Yine de bu sayı tek başına ekranların tamamının doğru çevrildiğini kanıtlamaz: bir kısım metin katalog dışında yazılmış veya eski kalmış olabilir. Otomatik taramada çok sayıda sabit UI metni katalogda mevcut çıktı; ancak bağlam ve anlam kontrolü için manuel ekran turu gerekir.

### Ürün tonunda anlam kayması

Bazı metinler dil olarak doğru ama gündüz platformu vaadiyle uyuşmuyor: “gecenin nerede olduğunu gör”, örnek ekranlarda “Saturday night”, splash metnindeki “The night calls” gibi. Noct adı korunabilir; fakat genel tanıtım, davet ve onboarding metinleri “şehirde bugün ne var?” eksenine genişletilmeli.

## Neyi kaldırmamalı / neyi şimdilik öne çıkarmamalı?

- **Gündüz, spor, wellness ve kültür etkinliklerini kaldırmayın.** Bunlar ürünü geceye sıkışmaktan çıkaran gerçek fark olabilir.
- Frekans/Noct Ritmi yüzde hesabına geri dönmemeli. Mevcut seçilmiş ilgi alanları kartı daha anlaşılır; 90 günlük katılım özeti ayrı ve isteğe bağlı kalmalı.
- Temel sürümde ödeme/pazaryeri gibi yeni geniş modüller eklemektense mevcut etkinlik girişini, kategori eşleşmesini, güvenlik ve gizlilik davranışlarını sağlamlaştırın.
- Seriler, marka ortaklıkları ve menajer/ekip araçlarını silmek gerekmiyor; ancak ilk kullanıcı deneyiminde yalnızca ilgili taraflara gösterin ve ürünün ana keşif akışını kalabalıklaştırmayın.
- Kullanıcı konum/rehber verisini gelir kalemi yapmayın. Ücretli öne çıkarma varsa her yerde reklam olduğunu açıkça gösterin.

## Önerilen düzeltme sırası

1. Rehber eşleştirmesini sunucu tarafında HMAC + hız sınırı + kötüye kullanım izleme ile güvenli hâle getirin; kopyayı buna göre düzeltin.
2. Profil gizlilik ayarını Firestore/veri modeli seviyesinde uygulayın; `rhythm90` için de görünürlük ve yazma yetkisini belirleyin.
3. Güvenli Geceyi yalnızca Firestore yazımı başarılı olduktan sonra etkin gösterin.
4. Koşullardaki radar mesafesini ve konum açıklamalarını gerçek uygulamayla eşitleyin.
5. Tek etkinlik taksonomisi belirleyin; özellikle brunch/Other/kafe eşleşmesini düzeltin ve canlı müziğin üst kategori kararını netleştirin.
6. Ücretli öne çıkarma kartlarına görünür “Sponsorlu” etiketi ekleyin.
7. Türkçe arayüzde `PROFILE` çevirisini, wellness terimini ve gece odaklı onboarding/davet metinlerini düzeltin.
8. Son olarak iPhone küçük ekran, erişilebilirlik/VoiceOver, İngilizce ve Türkçe dilinde manuel uçtan uca ekran turu yapın.
