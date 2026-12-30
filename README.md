# Splits

Clock'un kronometresi ve GitHub tarzı bir çalışma geçmişi. Tek özellik, dikkat dağıtmayan native SwiftUI — **Mac, iPhone ve Apple Watch tek sayaç ve tek odak modunda**.

## Özellikler
- **Apple Continuity Tarzı Anlık Senkronizasyon (\₺0 / Hesapsız):** Mac, iPhone veya Apple Watch'tan hangisinde `Start`, `Lap` veya `Stop`'a basarsan bas; aynı ağdaki (Wi-Fi veya Kişisel Erişim Noktası) ve Bluetooth'taki tüm cihazların **salisesine kadar aynı süreyi** gösterir (`_splits._tcp` Bonjour + `WatchConnectivity`). Çevrimdışıyken farklı cihazlarda tuttuğun süreler eve geldiğinde kayıpsız birleşir.
- **Tüm Cihazlarda Eşzamanlı Çalışma Odağı (Bildirim Kesici):** Kronometre başladığında Mac, iPhone ve Apple Watch aynı anda **Çalışma (Work)** odağına geçip bildirimleri susturur; durduğunda odağı kapatır.
- **Start / Stop / Lap:** `Stop`'a bastıktan sonra da `Lap` tuşu açık kalır; bitirdiğin oturumu paketleyip kapatabilirsin (bir sonraki `Start` yeni lap'ten başlar). `Reset Today…` yalnızca saat rakamına sağ tıklayınca / uzun basınca çıkar.
- **Haftalık seri rozeti:** Haftada tek bir gün çalışman yeter. Seri devam ederken yeşil alev ve mini karelerle kutlanır; seri koptuğunda asla yüzüne vurulmaz.
- **iOS Kilit Ekranı & Dynamic Island (`Live Activity`):** Telefon kilidini açmadan süreyi görür, doğrudan kilit ekranından `Lap` veya `Stop` yapabilirsin.
- **Unutulan kronometre koruması:** Mac'te 30 dk hareketsizlikte, iPhone'da kesintisiz 3.5 saati aşan tek lap durdurulduğunda süreyi kırpma seçeneği sunar.

---

## 1. Mac Kurulumu (Xcode Gerekmez)
`install.command` dosyasına çift tıkla. Testleri koşar ve `~/Applications/Splits.app` içine kurar.

---

## 2. iPhone'a Kurulum (Mac'te 0 GB Yer Harcayan Bulut Derleme)
1. Bu klasörü kendi GitHub hesabında yeni bir (private veya public) repoya yükle.
2. GitHub **Actions** sekmesinden ~2 dakikada üretilen **`Splits-iOS-IPA`** (`Splits-iOS.ipa`) çıktısını indir.
3. Mac'ine ücretsiz **[Sideloadly](https://sideloadly.io)** (~40 MB) kur, iPhone'unu bağla, `Splits-iOS.ipa` dosyasını sürükle ve Apple ID'n ile **Start**'a bas.
4. İlk kurulumda iPhone'da `Ayarlar > Gizlilik ve Güvenlik > Geliştirici Modu`nu aç ve `Ayarlar > Genel > VPN ve Aygıt Yönetimi` altından kendi Apple ID'ne **Güven** de.

---

## 3. Tek Seferlik Ekosistem Odak Kurulumu (Mac + iPhone + Watch Bildirim Kesici)
Hangi cihazdan başlatırsan başlat tüm cihazlarının aynı anda bildirimleri kesmesi ve kilitli iPhone ekranında bile sayacın uyanması için (toplam 1 dakika, bir daha dokunmana gerek yok):

1. **Odak Paylaşımı:** `Ayarlar > Odak` içinde **Tüm Aygıtlarda Paylaş (Share Across Devices)** açık olsun (varsayılan olarak açıktır).
2. **Mac Tetikleyicisi (Kestirmeler / Shortcuts uygulamasında 2 minik kestirme oluştur — iCloud ile tüm cihazlarına yayılır):**
   - Adı **`Splits Focus On`** olan kestirme -> tek aksiyon: `Odak Ayarla: Çalışma'yı Aç` (*Set Focus: Turn Work On*).
   - Adı **`Splits Focus Off`** olan kestirme -> tek aksiyon: `Odak Ayarla: Çalışma'yı Kapat` (*Set Focus: Turn Work Off*).
   *(Mac'teki `Splits.app` çalışmaya başladığında veya Watch/iPhone'dan sinyal aldığında bu kestirmeyi otomatik çalıştırıp tüm cihazlarını Çalışma Odağına sokar.)*
3. **iPhone / Watch Tetikleyicisi (iPhone Kestirmeler > Otomasyon sekmesi):**
   - **Çalışma Odağı Açıldığında** (*Hemen Çalıştır*) -> **`Start Splits Stopwatch`**
   - **Çalışma Odağı Kapatıldığında** (*Hemen Çalıştır*) -> **`Stop Splits Stopwatch`**

Artık ister kolundaki Apple Watch'tan, ister Mac'te `Space` tuşuyla, ister iPhone Denetim Merkezi'nden başlat: **üç cihaz da aynı anda bildirimleri susturur ve aynı saniyeyi sayar.**
