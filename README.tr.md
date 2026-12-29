<p align="center">
  <img src="Resources/Akis.iconset/icon_128x128@2x.png" width="64" height="64" alt="winMac">
</p>
<h1 align="center">winMac</h1>
<p align="center"><strong>Fareyi ayarla, pencereleri yasla, ekranı işaretle.<br>Tek menü çubuğu uygulamasında.</strong></p>
<p align="center">macOS 14+ · <a href="#kaynaktan-derle">Kaynaktan derle</a> · Kaynak ön sürüm · <a href="README.md">English</a></p>

## Seç. İşaretle. Kaydet.

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/capture-tr.png">
    <img src="docs/images/capture-demo-tr.gif" width="620" alt="Yerel ekran düzenleyicisinde örnek kontrol listesine vurgu, ok ve metin ekleme.">
  </picture>
</p>
<p align="center"><sub>Gerçek düzenleyici durumları · <a href="docs/images/capture-tr.png">Sabit görsel</a></sub></p>

## Altı sekme, tek yer

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/mouse-tr-dark.png">
    <img src="docs/images/mouse-tr-light.png" width="350" align="top" alt="Fare: imleç hızı, ivme ve kaydırma.">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/snap-tr-dark.png">
    <img src="docs/images/snap-tr-light.png" width="350" align="top" alt="Yaslama: pencere davranışı ve kısayollar.">
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/autoquit-tr-dark.png">
    <img src="docs/images/autoquit-tr-light.png" width="350" align="top" alt="Otomatik çıkış ve istisnalar.">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/keyboard-tr-dark.png">
    <img src="docs/images/keyboard-tr-light.png" width="350" align="top" alt="Windows tarzı klavye kısayolları.">
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/screen-tr-dark.png">
    <img src="docs/images/screen-tr-light.png" width="350" align="top" alt="Ekran görüntüsü kısayolu ve izin.">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/general-tr-dark.png">
    <img src="docs/images/general-tr-light.png" width="350" align="top" alt="Genel ayarlar ve uygulama yönetimi.">
  </picture>
</p>

<p align="center"><sub>Panel turu: <a href="docs/images/journey-tr-light.gif">Açık</a> · <a href="docs/images/journey-tr-dark.gif">Koyu</a></sub></p>

## Kaynaktan derle

Çalıştırma: macOS 14+. Derleme: Xcode 26.3 / Swift 6.2.4 (doğrulanan yerel araç zinciri). Harici Swift paket bağımlılığı yoktur.

```sh
swift test
./scripts/package_app.sh
open build/WinMac.app
```

<details>
<summary>Kurulum, izinler ve uyumluluk</summary>

Bu sürüm kaynak kod ön sürümüdür; Apple tarafından notarize edilmiş bir uygulama indirmesi değildir. Betik yerel ad-hoc imzalı paket üretir; uygulamayı kurmaz ve mevcut paketin üzerine yazmaz. Yeni çıktı dizini için `WINMAC_OUTPUT_DIR`, mevcut ve yetkili yerel imzalama kimliği için `WINMAC_SIGN_ID` kullanabilirsin.

Dört arka plan özelliği başlangıçta kapalıdır. Yalnızca istediğin özellikleri aç. Erişilebilirlik, açtığın özelliklerin girdilere yanıt vermesini ve pencerelerle çalışmasını sağlar; Ekran Kaydı macOS’un ekran görüntüsü için verdiği ayrı izindir. Görüntü yalnız açık isteğinle, yerel olarak alınır; buluta yükleme ve pano geçmişi yoktur. Global ekran görüntüsü kısayolu başlangıçta atanmamıştır.

Apple silicon üzerinde denendi. Intel ve farklı macOS/donanım uyumluluğu kapsamlı doğrulanmadı. Fare desteği aygıta ve macOS sürümüne bağlıdır. Geciken veya doğrulanamayan hedefte özgün hız/yön uygulanır, sentetik yumuşatma devreye girmez. Pencere yaslama, doğrulanan sistem Dock yüzeyini ve macOS’un üst kenar sınırlamasını pencere kimliği güvenliğini koruyarak ele alır. Gerçek global yaslama, fiziksel fare davranışı, tam ekran yakalama kısayolu ve farklı Terminal/IDE sağlayıcıları daha geniş uçtan uca doğrulama gerektirir. Belirsiz klavye bağlamlarında yerleşik komutlar korunur.

Yerel imza Gatekeeper dağıtım imzası değildir. Herkese açık kurulum paketi Developer ID, hardened runtime, notarization ve stapling gerektirir. macOS güvenlik denetimlerini aşma.

</details>

---

GPLv3 · [Lisans](LICENSE) · [Atıflar](NOTICE) · [Kaynak lisansları](LICENSES/)

[LinearMouse](https://github.com/linearmouse/linearmouse), [Rectangle](https://github.com/rxhanson/Rectangle) ve [SwiftQuit](https://github.com/onebadidea/swiftquit) kaynaklarından uyarlamalar. Özgün Akış simgesi ve arayüz ikonları.
