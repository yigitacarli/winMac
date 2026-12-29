<p align="center">
  <img src="Resources/Akis.iconset/icon_128x128@2x.png" width="64" height="64" alt="winMac">
</p>
<h1 align="center">winMac</h1>
<p align="center"><strong>Adjust your mouse, snap windows, annotate screenshots.<br>One native menu bar app.</strong></p>
<p align="center">macOS 14+ · <a href="#build-from-source">Build from source</a> · Source preview · <a href="README.tr.md">Türkçe</a></p>

## Capture. Mark up. Save.

<p align="center">
  <picture>
    <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/capture-en.png">
    <img src="docs/images/capture-demo-en.gif" width="620" alt="The native screenshot editor adds highlight, arrow and text annotations to a generated checklist.">
  </picture>
</p>
<p align="center"><sub>Real editor states · <a href="docs/images/capture-en.png">Still image</a></sub></p>

## Six panels, one place

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/mouse-en-dark.png">
    <img src="docs/images/mouse-en-light.png" width="350" align="top" alt="Mouse: pointer speed, acceleration and scrolling.">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/snap-en-dark.png">
    <img src="docs/images/snap-en-light.png" width="350" align="top" alt="Snap: window controls and shortcuts.">
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/autoquit-en-dark.png">
    <img src="docs/images/autoquit-en-light.png" width="350" align="top" alt="Auto Quit and app exclusions.">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/keyboard-en-dark.png">
    <img src="docs/images/keyboard-en-light.png" width="350" align="top" alt="Windows-style keyboard shortcuts.">
  </picture>
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/screen-en-dark.png">
    <img src="docs/images/screen-en-light.png" width="350" align="top" alt="Screen capture shortcut and permission.">
  </picture>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/general-en-dark.png">
    <img src="docs/images/general-en-light.png" width="350" align="top" alt="General settings and app lifecycle.">
  </picture>
</p>

<p align="center"><sub>Panel tour: <a href="docs/images/journey-en-light.gif">Light</a> · <a href="docs/images/journey-en-dark.gif">Dark</a></sub></p>

## Build from source

macOS 14+ runtime. Build with Xcode 26.3 / Swift 6.2.4 (verified local toolchain). No external Swift packages.

```sh
swift test
./scripts/package_app.sh
open build/WinMac.app
```

<details>
<summary>Installation, permissions and compatibility</summary>

This is a source preview, not a notarized app download. The script builds a local ad-hoc-signed bundle, without installing it or overwriting an existing one. Set `WINMAC_OUTPUT_DIR` for a new output directory and `WINMAC_SIGN_ID` to use an existing authorized local identity.

The four background features start off. Enable only the ones you need. Accessibility lets enabled features respond to input and work with windows; Screen Recording is macOS’s separate permission for screenshots. Capture is always explicit, local, and has no cloud upload or clipboard history. Its global shortcut starts unassigned.

Tested on Apple silicon, not a full macOS/hardware matrix; Intel is unverified. Mouse support is device- and macOS-dependent. Delayed or unverified scrolling targets retain native speed/direction without synthetic smoothing. Window snapping now handles the verified system Dock compositor cover and macOS native top-edge clamp without relaxing window-identity safeguards. Global snapping, physical mouse behavior, full-display capture shortcuts and diverse Terminal/IDE contexts still need broader end-to-end verification. Ambiguous keyboard contexts retain native commands.

The local signature is not a public Gatekeeper distribution signature. Installable public builds require Developer ID, hardened runtime, notarization and stapling. Do not bypass macOS security checks.

</details>

---

GPLv3 · [License](LICENSE) · [Notice](NOTICE) · [Upstream licenses](LICENSES/)

Adaptations from [LinearMouse](https://github.com/linearmouse/linearmouse), [Rectangle](https://github.com/rxhanson/Rectangle) and [SwiftQuit](https://github.com/onebadidea/swiftquit). Original Akış icon and interface glyphs.
