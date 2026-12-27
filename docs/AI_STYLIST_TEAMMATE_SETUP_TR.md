# AI Stylist — Yiğit / ikinci bilgisayar kurulumu (27 Aralık 2026)

Bu talimatlar **Draft PR #39** dalı `fix/women-ai-stylist-large-wardrobe-v5` içindir. Sabit `presentation-v5` etiketi değiştirilmemiştir.

## Durum

- Efe, 27.12.2026'da `worker/` klasöründen `npx wrangler deploy` yaptı. Dağıtım: `wardrobe-clothing-analysis`, sürüm `d0e07c0c-7220-405a-98a9-01d2054d16b3`.
- Canlı `POST /stylist` çağrısı token olmadan **401 Unauthorized** döndü (önceki 404 sorunu çözüldü).
- Efe'nin Android emülatöründe `make casual fit` istemiyle gerçek AI Stylist önerisi ve kıyafet görselleri görüntülendi.
- **Yiğit'in ayrıca Worker deploy etmesine veya Gemini API anahtarı oluşturmasına gerek yok.** İki bilgisayar da aynı Worker URL'sini kullanabilir.

## 1. Güncel dalı al

Mevcut yerel değişiklikleri koru; önce `git status` kontrol et. Başka bir dal üzerinde çalışıyorsan onu bozmadan ayrı klasöre klonlayabilirsin:

```powershell
git clone --branch fix/women-ai-stylist-large-wardrobe-v5 https://github.com/efesahinn/Wardrobe.git Wardrobe-ai-fix
cd Wardrobe-ai-fix
flutter pub get
```

Bu dal zaten yerel olarak varsa:

```powershell
git switch fix/women-ai-stylist-large-wardrobe-v5
git pull --ff-only
flutter pub get
```

## 2. Smart Generate v3 ONNX dosyalarını hazırla

İki ONNX model dosyası Git deposunda bulunmayabilir. `assets/ml/v3/visual_model_manifest.json` içindeki isimler, boyutlar ve SHA-256 değerleriyle eşleşen model dosyalarını Efe'den **özel yolla** al. Bu iki dosyayı tek bir yerel klasöre koyup proje kökünden şu komutu çalıştır:

```powershell
dart run tool/install_v3_models.dart "C:\PATH\TO\V3_MODELS"
```

Kurulum dosyaları doğrular. Başka bilgisayardaki `Wardrobe-v5/assets/ml/v3` klasöründe dosyalar mevcutsa kaynak olarak onu gösterebilirsin. ONNX dosyalarını veya özel anahtarları Git'e ekleme.

## 3. Demo token'ı özel yolla al ve çalıştır

Efe'den mevcut Cloudflare **demo access token** değerini özel kanaldan iste. Token'ı GitHub'a, commit'e, README'ye veya ekran görüntüsüne yazma. `GEMINI_API_KEY` Flutter'a verilmez; Cloudflare secret olarak sunucudadır.

```powershell
$token = Read-Host "Cloudflare demo token"
flutter devices
flutter run -d emulator-5554 `
  --dart-define="WARDROBE_ANALYSIS_URL=https://wardrobe-clothing-analysis.09efesahin.workers.dev/analyze" `
  --dart-define="WARDROBE_DEMO_TOKEN=$token"
```

Emülatör ID'si farklıysa `flutter devices` çıktısındaki ID ile değiştir. Android Studio Run butonu `--dart-define` parametrelerini vermiyorsa bu terminal komutunu kullan. `WARDROBE_STYLIST_URL` ayrıca gerekli değil: uygulama `/analyze` URL'sinden `/stylist` adresini türetiyor.

**Güvenlik notu:** `--dart-define` ile derlenen demo token uygulamadan çıkarılabilir; bu kurulum yalnızca ders/demonstrasyon içindir, üretim kimlik doğrulaması yerine geçmez.

## 4. Test et

1. Outfits > AI Stylist ekranını aç.
2. `make casual fit` yazıp `Generate with AI` seç.
3. `AI Stylist suggestions` başlığı altında gerçek gardırop ürünleriyle öneri gelmeli; `rule-based fallback` olmamalı.
4. Sorun varsa Flutter terminalinde `ai_failure feature=stylist` satırını ve `kind`, `status`, `code` değerlerini kontrol et; **token değerini paylaşma**.

İsteğe bağlı:

```powershell
flutter test test/features/outfit_recommendations/ai_stylist_test.dart
flutter test test/features/smart_generate_v3/womenswear_integration_test.dart
```

**Dikkat:** Mevcut telefon/emülatör gardırobunu korumak için uygulamayı kaldırma, `adb shell pm clear` çalıştırma veya AVD'de `Wipe Data` yapma. Yiğit'in bilgisayarındaki gardırop verisi Efe'nin yerel SQLite verisiyle otomatik eşitlenmez; AI Stylist mevcut yerel kıyafetleri kullanır.
