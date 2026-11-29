# SocialDownload (iOS + Backend)

BlackHole tarzı minimalist yuvarlak arayüze ve **iOS Paylaşım Menüsü (Share Extension)** desteğine sahip sosyal medya indirici projesi.

## Özellikler
- **BlackHole Tarzı Ana Ekran:** Ortadaki büyük yuvarlak butona dokunulduğunda panodaki bağlantıyı algılar, "Yapıştır ve İndir" uyarısı çıkarır ve onaylandığı anda doğrudan **Galeri'ye (Fotoğraflar)** indirir.
- **Paylaşım Menüsü (Share Extension):** Instagram, TikTok, X, YouTube veya Safari'de "Paylaş" butonuna basıp listeden **SocialDownload** seçildiğinde uygulamayı açmadan videoyu indirip Galeri'ye kaydeder.
- **Tek Tıkla Motor Güncelleme:** Sağ üstteki güncelleme ikonu sunucudaki `yt-dlp` paketinin güncel olup olmadığını kontrol eder, gerekiyorsa günceller ve kullanıcıya sonuç bildirimi gösterir.

## 1. Backend Sunucusunu Başlatma (Windows / PC)
1. `server\start_lan.bat` dosyasına çift tıklayın.
2. Ekranda yazan yerel IP adresini not alın (ör. `http://192.168.1.45:8000`).

## 2. iOS Uygulamasını Derleme (GitHub Actions veya Mac)

### Yöntem A: Windows'tan GitHub Actions ile `.ipa` Alma (Mac Gerekmez)
1. `SocialDownload` klasörünü GitHub'da yeni (tercihen Private) bir repoya yükleyin.
2. Repo sayfasında **Actions** sekmesine girin → **Build iOS IPA** iş akışı otomatik çalışacaktır (veya **Run workflow** ile başlatın).
3. İşlem bitince en alttaki **Artifacts** bölümünden `SocialDownload-unsigned-ipa` (`SocialDownload-unsigned.ipa`) dosyasını indirin.
4. Windows'ta **Sideloadly** veya **AltStore / SideStore** ile kendi Apple ID'nizi girerek `.ipa` dosyasını iPhone'unuza yükleyin.

### Yöntem B: Mac / Xcode ile Doğrudan Yükleme

1. `ios` klasörünü Mac'e kopyalayın.
2. Terminalde XcodeGen ile `.xcodeproj` oluşturun:
   ```bash
   brew install xcodegen
   cd ios
   xcodegen generate
   open SocialDownload.xcodeproj
   ```
3. Xcode'da `SocialDownload` ve `SocialDownloadShare` hedeflerinin **Signing & Capabilities** sekmesinden kendi Apple ID / Team'inizi seçin (Bundle ID'leri benzersiz yapmanız gerekebilir, ör. `com.adiniz.socialdownload`).
4. iPhone'unuzu bağlayıp **Run (⌘R)** ile yükleyin.
5. Uygulama açılınca sol üstteki Ayarlar ikonundan sunucu IP adresinizi (`http://192.168.1.45:8000`) kaydedin.
