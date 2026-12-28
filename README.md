<p align="center">
  <img src="Resources/Akis.iconset/icon_128x128@2x.png" width="96" height="96" alt="winMac">
</p>
<h1 align="center">winMac</h1>
<p align="center"><strong>Make your Mac feel familiar.</strong><br>Five everyday tools. One native menu bar app.</p>
<p align="center">macOS 14+ · English and Turkish · Source preview · <a href="README.tr.md">Türkçe</a></p>

<p align="center">
<picture>
  <source media="(prefers-reduced-motion: reduce) and (prefers-color-scheme: dark)" srcset="docs/images/mouse-en-dark.png">
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/mouse-en-light.png">
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/journey-en-dark.gif">
  <img src="docs/images/journey-en-light.gif" width="388" align="top" alt="Animated preview of the six winMac panels.">
</picture>
</p>
<p align="center"><sub>Native panel tour · captured interface states, not live timing.</sub></p>

## Everything in one place

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/mouse-en-dark.png">
  <img src="docs/images/mouse-en-light.png" width="350" align="top" alt="Mouse speed, acceleration and scrolling settings.">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/snap-en-dark.png">
  <img src="docs/images/snap-en-light.png" width="350" align="top" alt="Window snapping and its shortcuts.">
</picture>
</p>

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/autoquit-en-dark.png">
  <img src="docs/images/autoquit-en-light.png" width="350" align="top" alt="Auto Quit settings and app exceptions.">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/keyboard-en-dark.png">
  <img src="docs/images/keyboard-en-light.png" width="350" align="top" alt="Windows-style keyboard shortcuts.">
</picture>
</p>

<p align="center">
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/screen-en-dark.png">
  <img src="docs/images/screen-en-light.png" width="350" align="top" alt="Screen capture and its shortcut.">
</picture>
<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/images/general-en-dark.png">
  <img src="docs/images/general-en-light.png" width="350" align="top" alt="General settings, permissions and lifecycle controls.">
</picture>
</p>

## Capture. Mark up. Save.

Select an area, annotate it and copy or save a PNG.

<p align="center">
  <picture>
  <source media="(prefers-reduced-motion: reduce)" srcset="docs/images/capture-en.png">
  <img src="docs/images/capture-demo-en.gif" width="620" alt="The native screenshot editor adds real highlight, arrow and text annotations to a generated checklist.">
</picture>
</p>

<p align="center"><sub>Real editor states on a generated checklist · <a href="docs/images/capture-en.png">Still image</a></sub></p>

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

Tested on Apple silicon, not a full macOS/hardware matrix; Intel is unverified. Mouse support is device- and macOS-dependent. Delayed or unverified scrolling targets retain native speed/direction without synthetic smoothing. Global snapping, physical mouse behavior, full-display capture shortcuts and diverse Terminal/IDE contexts still need broader end-to-end verification. Ambiguous keyboard contexts retain native commands.

The local signature is not a public Gatekeeper distribution signature. Installable public builds require Developer ID, hardened runtime, notarization and stapling. Do not bypass macOS security checks.

</details>

---

GPLv3 · [License](LICENSE) · [Notice](NOTICE) · [Upstream licenses](LICENSES/)

Adaptations from [LinearMouse](https://github.com/linearmouse/linearmouse), [Rectangle](https://github.com/rxhanson/Rectangle) and [SwiftQuit](https://github.com/onebadidea/swiftquit). Original Akış icon and interface glyphs.
