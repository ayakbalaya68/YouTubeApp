# YouTube (macOS)

YouTube için küçük, yerel (native) bir macOS uygulaması: `youtube.com`'u kendi penceresinde,
Safari kullanıcı aracısıyla tam masaüstü sitesi olarak açan bir `WKWebView` sarmalayıcısı.

<p align="center">
  <img src=".github/assets/screenshot.png" width="760" alt="YouTube uygulaması ekran görüntüsü">
</p>

## ⬇️ İndir

Derlemek istemiyorsan hazır uygulamayı indirebilirsin:

**[En son sürümü indir →](https://github.com/ayakbalaya68/YouTubeApp/releases/latest)**
(`YouTube-macos.zip`, Apple Silicon + Intel, macOS 14+)

1. Zip'i aç, çıkan **YouTube.app**'i **Uygulamalar** klasörüne taşı.
2. İlk açılışta uygulamaya **sağ tıkla → Aç** (imzalı ama noter onaylı olmadığı için macOS bir kez sorar).
3. Yine de "zarar görmüş / açılamıyor" derse, Terminal'de şunu çalıştır ve tekrar aç:
   ```sh
   xattr -dr com.apple.quarantine /Applications/YouTube.app
   ```

## Özellikler

- **Yerel pencere ve araç çubuğu:** Geri / İleri / Ana Sayfa ve "TV'de Oynat" düğmeleri.
- **Kaldığı yerden devam:** Bir videoyu bırakıp başka birine geçtiğinde, geri döndüğünde
  (ya da Geçmiş'ten, küçük resimden tekrar açtığında) video kaldığı yerden başlar. Konumlar
  uygulama kapanıp açılsa bile korunur.
- **Yükleme göstergesi:** Üstte ince ilerleme çubuğu; yavaş/başarısız bağlantıda Türkçe durum ekranı
  ve "Tekrar Dene" düğmesi.
- **Kapak kapalıyken çalma:** Ekran uykuya geçse de ses devam eder (pencere gizliyken sayfa
  "görünür" bildirilir).
- **TizenTube TV casting:** Oynatıcıdaki TV düğmesiyle, "TV kodu ile bağla" kullanarak TizenTube'a
  gönderme; AirPlay seçeneği de menüde.
- Kalıcı çerezler sayesinde oturum açık kalır.

## Derleme ve kurulum

Gereksinim: Xcode 16+ (veya Command Line Tools), macOS 14+.

```sh
./build.sh            # dist/YouTube.app üretir (derler, imzalar)
./install.sh          # derler, /Applications'a kurar, logoyu ikon yapar ve açar
open dist/YouTube.app
```

İsteğe bağlı başlangıç videosu: `YouTube "https://www.youtube.com/watch?v=..."`

## Yapı

- `Sources/YouTubeApp/main.swift` — pencere, araç çubuğu, menüler, web görünümü, yükleme durumu.
- `Sources/YouTubeApp/PlayerScript.swift` — sayfaya enjekte edilen scriptler (TV düğmesi,
  kaldığı yerden devam, görünürlük/ön bağlantı).
- `Sources/YouTubeApp/TVCast.swift` — TizenTube (Lounge) eşleştirme ve oynatma.
- `build.sh` / `install.sh` / `icon.swift` / `seticon.swift` — derleme ve ikon araçları.

## Not

Resmi olmayan, kişisel bir sarmalayıcıdır; Google/YouTube ile bağlantısı yoktur. "YouTube"
adı ve ilgili markalar sahiplerine aittir.
