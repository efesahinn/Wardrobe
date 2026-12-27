# Wardrobe+ v5 — AI Stylist ve kadın test modu sorun giderme

Bu belge `presentation-v5` (ea5faaf) üzerinde görülen AI Stylist problemlerinin **ayrı bir düzeltme dalında** nasıl ele alındığını açıklar. Sabit sunum etiketi değiştirilmemiştir.

## Sorunların nedenleri

1. **Kadın test modunda AI Stylist görünmüyordu.** Bu, Gemini sınırlaması değil, `OutfitsScreen` içinde `readOnlyTestMode` aktifken kartı gizleyen bilinçli UI koşuluydu. Artık AI önerileri açılabilir, ancak test modunda Favorites / I Wore This gibi kalıcı kayıt eylemleri hâlâ gizlidir.
2. **188 kıyafetle “AI Stylist is unavailable” veya fallback.** Flutter tarafındaki HTTP istemcisi **100'den fazla kıyafet kaydını reddediyordu**; Cloudflare Worker da `/stylist` için maksimum 100 kayıt kabul ediyor. Bu **100 fotoğraf sınırı değildir**: stylist API'ye kıyafetlerin sadece ID, kategori, renk, sezon, alt kategori ve stil metadatası gider; fotoğraflar ve bedenler gönderilmez. İstemci artık kategorilere dengeli dağıtarak en fazla 100 kayıt seçiyor; Worker sınırı değişmedi.
3. **Uygulama yanıt vermiyor (ANR).** Stylist erişilemediğinde Flutter kural tabanlı yedek kombinleri `setState` içinde ana UI iş parçacığında hesaplıyordu. 188 parçalı dolapta çok sayıda kombin oluşabilir ve ekran kilitlenebilirdi. Artık 30'dan fazla uygun parçayla fallback hesaplaması arka plan Dart isolate'ında yapılıyor; eski sonuçlar test modu / koşul değiştiğinde atılıyor.
4. **Worker kurulum eksikliği ayrı bir durumdur.** Değişiklikler tek başına Gemini erişimi sağlamaz. Worker URL'si ve demo token'ı verilmeden `flutter run` başlatılırsa servis etkinleşmez. Ekran artık bunu açıkça “not configured” diye belirtir.

## Düzeltme dalını ayrı klasörde test etme

```powershell
cd "C:\Users\Efe\.codex\.chatgpt-projects\g-p-6ad4fc4a98d8819186aea4531e2d6107\github-work"
git clone --branch fix/women-ai-stylist-large-wardrobe-v5 https://github.com/efesahinn/Wardrobe.git Wardrobe-ai-fix
cd Wardrobe-ai-fix
flutter pub get

# ONNX dosyalarını yerel v5 kopyasından doğrulayarak kur:
dart run tool/install_v3_models.dart "..\Wardrobe-v5\assets\ml\v3"

# Çalışır durumdaki emülatörü kontrol et:
flutter devices
```

### Gerçek AI Stylist için Worker yapılandırması

```powershell
flutter run -d emulator-5554 `
  --dart-define="WARDROBE_ANALYSIS_URL=https://YOUR-WORKER.workers.dev/analyze" `
  --dart-define="WARDROBE_DEMO_TOKEN=YOUR_PRIVATE_DEMO_TOKEN"
```

`YOUR-WORKER` ve `YOUR_PRIVATE_DEMO_TOKEN` değerleri gerçek dağıtımınızla değiştirilmelidir. **Token'ı GitHub'a commit etmeyin veya herkese açık ekran görüntüsünde göstermeyin.** Flutter `--dart-define` ile paketlenen demo token gerçek bir gizli anahtar değildir; üretimde kullanıcı kimlik doğrulaması gerekir. Worker içinde saklanan Gemini API key'ini Flutter komutuna koymayın.

## Beklenen doğrulama

- Profile'da kadın test modunu açınca 100 parça gösterilmeli. Outfits içinde Smart Generate **ve AI Stylist** görünmeli.
- AI Stylist'e metin yazıp izin verildiğinde 100 kadın kıyafetinin **yalnız metadatası** Worker'a gönderilmeli, öneriler salt okunur görünmeli.
- Kadın test modunu kapatınca 188 toplam parça görünmeli; hiçbir SQLite verisi silinmemeli.
- 188 parçayla AI Stylist çağrısı maksimum 100 metadata kaydı göndermeli; erişim/bağlantı sorunu varsa yerel fallback ekrana takılmadan çalışmalı.
- Uygulamayı Worker parametreleri **olmadan** başlatınca “not configured” görünmesi beklenir. Bu durum kod hatası değil, demo yapılandırması eksikliğidir.
- `flutter test test/features/outfit_recommendations/ai_stylist_test.dart` ve `flutter test test/features/smart_generate_v3/womenswear_integration_test.dart` ile ilgili regresyon testlerini çalıştırın.

**Veri güvenliği:** Uygulamayı kaldırmayın, `adb shell pm clear` veya Android Studio'da **Wipe Data** kullanmayın, `git reset --hard` / `git clean -fdx` çalıştırmayın. Yeni klasörden aynı Android uygulamasını güncelleyerek yerel SQLite içeriğini korumayı hedefliyoruz.
