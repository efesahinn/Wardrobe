# Wardrobe+ v5 — Takım arkadaşı kurulum kılavuzu (Windows / Android)

Bu kılavuz Yiğit ve diğer proje ekip üyelerinin, **sunumda test edilen sabit v5 kodunu** kendi bilgisayarlarında açması içindir. Flutter/Android Studio gerektirir. **ONNX ağırlıkları GitHub'a yüklenmemiştir.** Bu nedenle tek başına `git clone` gerçek görsel v3 modelini etkinleştirmez.

## 1. Gerekenler

- Git, Android Studio ve Android SDK (Platform Tools + çalışır bir Android emülatörü veya gerçek Android telefon)
- Flutter SDK, proje ile uyumlu Dart SDK ve komut satırından `flutter` erişimi. Sunumda test edilen ortam Flutter **3.50.x** idi; mümkünse aynı sürümü kullanın.
- Windows PowerShell (komutlar proje kökünden çalıştırılır)
- **Gerçek v3 görsel sıralama için:** aşağıdaki iki ONNX dosyasının lisans koşullarına uygun, yetkili proje ekibi içi aktarımı.

Önce:
```powershell
flutter --version
flutter doctor
flutter devices
```
`flutter doctor` Android toolchain hatası veriyorsa önce SDK / lisans / emulator kurulumunu tamamlayın. Uygulama **Android** için test edilmiştir; iOS hedefi ve ONNX eklentisi gereksinimleri ayrıca çözülmeden iOS için çalıştığı varsayılmamalı.

## 2. Sabit v5 sürümünü indirme

```powershell
git clone --branch presentation-v5 https://github.com/efesahinn/Wardrobe.git Wardrobe-v5
cd Wardrobe-v5
flutter pub get
```

`presentation-v5` **git tag**'idir. Bu komutun detached HEAD göstermesi normaldir; yalnızca sunum sürümünü çalıştırmak için sorun değildir. Geliştirme yapmayın; gerekirse daha sonra ayrı bir branch oluşturun.

Beklenen etiketi kontrol edin:
```powershell
git describe --tags --exact-match
git log -1 --oneline
```
İlk komut `presentation-v5` göstermelidir. Kodun referans commit'i: `ea5faaf`.

## 3. ONNX dosyalarını edinme — gerekli ve ayrı bir adım

Aşağıdaki dosyalar **repo içinde bulunmaz** ve GitHub'dan otomatik indirilmez:

| Gerekli dosya | Boyut |
|---|---:|
| `encoder_tinyclip-vit40m32-laion400m.int8.onnx` | 45,069,026 bayt |
| `head_pairwise_v3.onnx` | 1,338,316 bayt |

Model ağırlıkları araştırma amaçlı Polyvore verisinden eğitilen bir baş içerir; manifest, veri kümesini **academic/non-profit research only** olarak tanımlar. **İzin verilen kullanım/paylaşım kapsamını doğrulamadan modelleri herkese açık bir GitHub commit'ine, Release'e veya genel indirme bağlantısına koymayın.** Yetkili üniversite proje ekibi içinde güvenli/özel dosya aktarımı için önce kullanım izinlerini doğrulayın. Bu kılavuz model dosyalarını sağlamaz.

Dosyaları izinli biçimde aldıktan sonra iki dosyayı örneğin `C:\Users\<kullanıcı>\Downloads\Wardrobe-v3-models\` klasörüne koyun.

```powershell
dart run tool/install_v3_models.dart "$env:USERPROFILE\Downloads\Wardrobe-v3-models"
```

Kurulum scripti iki dosyanın da **boyutunu ve SHA-256** değerini `assets/ml/v3/visual_model_manifest.json` ile kontrol eder, ardından `assets/ml/v3/` altına kopyalar. Başarılı çıktı:
```text
verified encoder_tinyclip-vit40m32-laion400m.int8.onnx (...)
verified head_pairwise_v3.onnx (...)
installed assets/ml/v3\...
Smart Generate v3 model files are installed. Rebuild the app.
```

**Önemli:** `verified` çıkmadan dosyaları değiştirmeyin veya sahte/benzer isimli model kullanmayın. Dosyalar eşleşmiyorsa script hata verir; doğru dosyaları ekipten yeniden alın.

Projenin kendi `assets/ml/v3/README.md` ve `visual_model_manifest.json` dosyaları kesin hash ve boyut bilgilerini içerir. Ağırlıklar `.gitignore` ile Git dışında tutulur.

**Modelleri almadan da uygulamanın diğer bölümleri çalışabilir**; Smart Generate v3 ise eksik modellerle devreye girmez ve v2 sıralamasına döner. Dolayısıyla **v3 performansını değerlendirmek için gerçek dosyalar şarttır.**

## 4. Android'de çalıştırma

Android Studio'da emülatörü açın; `flutter devices` ile cihaz kimliğini doğrulayın. Örneğin:
```powershell
flutter devices
flutter run -d emulator-5554
```
Cihazınızın kimliği farklıysa `emulator-5554` yerine listedeki kimliği kullanın.

Model dosyalarını `flutter run` **öncesinde** kurun: asset'ler APK derlemesi sırasında paketlenir. Dosyaları sonradan kurduysanız çalışan uygulamayı durdurup **tam yeniden derleyin**; hot reload yeterli değildir.

Bu v5 sürümü AGP 9.1.1 / Gradle 9.5.0 yapılandırmasıyla test edilmiştir. Eski Flutter SDK sürümleri veya eksik Android SDK derleme hatası verebilir. Öncelikle `flutter --version`, `flutter doctor` ve tam hata çıktısını karşılaştırın; doğrulama baypasını varsayılan kurulum yolu olarak kullanmayın.

## 5. Demo gardırop ve v3 testi

1. Uygulamayı açın → **Profile** → **Import Women's Demo Wardrobe** ile 100 demo kıyafeti ekleyin.
2. Profile → **Women's demo test wardrobe** anahtarını açın. Bu, oturumluk bir filtre olup kişisel/erkek demo ürünleri silmez. **Wardrobe** ekranında 100 parça göründüğünü doğrulayın.
3. **Outfits** ekranında **Experimental visual ranking (v3)** anahtarını açın.
4. Casual → Generate ile **tek kombin** oluşturun; Regenerate ile farklı kombinleri görün ve Quick Swap'ı deneyin.
5. İlk model hazırlığında geçici v2 fallback görülebilir; hazırlık bitince tekrar Generate deneyin. Gerçek v3 etkinliğini uygulamadaki göstergeden ve mümkünse debug logundan doğrulayın.

Kadın test modu **salt okunurdur**: kişisel giyim geçmişi / favoriler değişmez. Demo import tekrarlandığında aynı kaynak ID'ler çoğaltılmamalıdır.

## 6. Sık karşılaşılan sorunlar

| Belirti | Kontrol / çözüm |
|---|---|
| `flutter` bulunamıyor | Flutter SDK `bin` klasörünü PATH'e ekleyin; yeni terminal açın. |
| `adb` bulunamıyor | Android Studio Device Manager kullanın veya `& "$env:LOCALAPPDATA\Android\Sdk\platform-tools\adb.exe" devices` çalıştırın. |
| Emülatör `offline` | Emülatörü Device Manager'dan normal şekilde durdurup yeniden başlatın. **Wipe Data / uninstall yapmayın.** |
| ONNX kurulumunda `Missing`, `SHA-256 mismatch` | Model klasörü ve dosya adlarını kontrol edin; doğru iki dosyayı yeniden edinin. |
| v3 yerine v2 görünüyor | İki ONNX dosyasını doğrulayın, tam yeniden derleyin, v3 anahtarını açın; ilk hazırlık sonrasında tekrar deneyin. |
| Gradle build başarısız | Flutter/Android SDK sürümlerini kontrol edin; hata çıktısıyla ekipten destek alın. |
| Kadın gardırobu 100 görünmüyor | Import işleminin tamamlandığını ve test anahtarının açık olduğunu kontrol edin. |

## 7. Güvenlik ve sürüm politikası

- Bu kılavuz ve kurulum **kişisel SQLite verilerinin temizlenmesini, factory reset'i, git reset/clean işlemlerini gerektirmez**.
- Sunum sürümü `presentation-v5` etiketiyle sabittir. Bu sürümü çalıştırmak mevcut PR'ları merge etmeyi gerektirmez.
- Modeller, kullanıcı fotoğrafları, gizli anahtarlar/token'lar ve yerel veritabanları Git'e eklenmemelidir.
- İşlevsel sorun bildirirken Flutter sürümü, cihaz kimliği, `git describe --tags --exact-match` çıktısı, v3 gösterge durumu ve **gizli bilgileri ayıklanmış** hata günlüğünü paylaşın.
