# winMac

Windows’tan alıştığın kontroller Mac’inde, menü çubuğundan tek tık uzakta. Ayrı bir ayarlar penceresi açmadan harici fareni ayarla, pencereleri ekranın kenarına yasla veya ekran görüntüsü al.

macOS 14+ · Türkçe ve İngilizce · Kaynak ön sürüm · [English](README.md)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/mouse-tr-dark.png">
    <img src="docs/images/mouse-tr-light.png" width="388" alt="winMac Fare panelinde imleç hızı, ivme ve kaydırma ayarları.">
  </picture>
</p>

## Menü çubuğunda neler var?

- **Fare.** Harici farelerin imleç hızını, ivmesini ve tekerlek yönünü ayarla. Kaydırma hızını ve yumuşaklığını değiştirirken trackpad ayarları aynı kalır.
- **Pencere yaslama.** Bir pencereyi ekranın yarısına yerleştirmek için kenara, çeyreğine yerleştirmek için köşeye sürükle. Üst kenar pencereyi büyütür. Yaslama kısayolları açıkken Control–Option–Aşağı ile pencereyi önceki boyutuna ve konumuna döndürebilirsin.
- **Otomatik çıkış.** Son pencereyi kapattığında winMac açık pencere kalmadığını yeniden kontrol eder ve uygulamadan normal yolla çıkmasını ister. Açık kalmasını istediğin uygulamaları hariç tutabilirsin.
- **Klavye kısayolları.** Desteklenen uygulamalarda Ctrl+C, V, X, Z, A, S ve F, Command karşılıkları gibi çalışır. Terminal’de metin seçimi doğrulanmadığında Ctrl+C çalışan komutu kesmeye devam eder.
- **Ekran görüntüsü.** Donmuş ekrandan bir alan seç, ok çiz, vurgula veya not ekle. Sonucu kopyala ya da PNG olarak kaydet. Çekimi panelden veya kendi seçtiğin kısayolla başlatabilirsin.

<p align="center">
  <img src="docs/images/capture-tr.png" width="620" alt="Örnek bir kontrol listesine ok ve vurgu eklenmiş ekran görüntüsü düzenleyicisi.">
</p>

## Derleme ve açılış

Bu sürüm kaynak kod olarak sunuluyor; Apple tarafından notarize edilmiş bir uygulama indirmesi değildir. macOS 14 veya üstünde, Swift 6 araç zinciri kuruluysa kaynak klasöründe şu komutları çalıştır:

```sh
swift test
./scripts/package_app.sh
open build/WinMac.app
```

Betik yerel bir uygulama paketi üretir. Varsayılan olarak ad-hoc imza kullanır; uygulamayı kurmaz ve mevcut paketin üzerine yazmaz. Sonraki derlemede `WINMAC_OUTPUT_DIR` ile yeni bir çıktı klasörü seçebilirsin. Mevcut bir imzalama kimliği kullanmak için `WINMAC_SIGN_ID` tanımla. Harici Swift paket bağımlılığı yoktur.

Menü çubuğundaki simgeye tıklayıp istediğin özellikleri aç. Yeni kurulumda dört arka plan özelliği kapalıdır; ekran görüntüsü kısayolu atanmamıştır. Panel Mac’inin açık veya koyu görünümünü izler; sistem uygulama dili Türkçe ise Türkçe, diğer durumlarda İngilizce açılır.

## İzinler ve uyumluluk

**Erişilebilirlik** izni, açtığın arka plan özelliklerinin girdiye yanıt vermesini ve diğer uygulamaların pencereleriyle çalışmasını sağlar. **Ekran Kaydı**, tek bir ekran görüntüsü için bile macOS’un ekran piksellerini okumaya verdiği ayrı izindir. winMac yalnızca sen istediğinde görüntü alır. Görüntü kopyalanana, kaydedilene veya iptal edilene kadar bellekte kalır; winMac görüntü yüklemez ve pano geçmişi tutmaz.

Apple silicon üzerinde denendi; Intel ve farklı macOS/donanım uyumluluğu kapsamlı doğrulanmadı. Fare desteği aygıta ve macOS sürümüne bağlıdır. Geciken veya doğrulanamayan hedefte özgün hız/yön uygulanır, sentetik yumuşatma devreye girmez. Gerçek global yaslama, fiziksel fare davranışı, tam ekran yakalama kısayolu ve farklı Terminal/IDE sağlayıcıları daha geniş uçtan uca doğrulama gerektirir. Terminal ve IDE’lerde bağlam belirsizse yerleşik kısayol korunur.

Yerel ad-hoc ve self-signed paketler Gatekeeper dağıtım paketi değildir. Herkese açık binary dağıtımı Developer ID, hardened runtime, notarization ve stapling gerektirir. macOS güvenlik denetimlerini aşma.

## Kaynaklar ve lisans

winMac fare denetiminde [LinearMouse](https://github.com/linearmouse/linearmouse), pencere yaslamada [Rectangle](https://github.com/rxhanson/Rectangle), son pencere kapanışında [SwiftQuit](https://github.com/onebadidea/swiftquit) kaynaklarından uyarlamalar içerir. Akış uygulama simgesi ve panel ikonları winMac için tasarlandı.

winMac [GPLv3](LICENSE) lisanslıdır. Kaynak atıfları için [NOTICE](NOTICE), özgün lisans metinleri için [LICENSES](LICENSES/) klasörüne bakabilirsin.
