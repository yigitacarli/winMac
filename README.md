# winMac

Familiar Windows controls on your Mac, one click from the menu bar. Adjust an external mouse, snap a window or take a screenshot without opening a settings window.

macOS 14+ · English and Turkish · Source preview · [Türkçe](README.tr.md)

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/mouse-en-dark.png">
    <img src="docs/images/mouse-en-light.png" width="388" alt="The Mouse panel in winMac, with separate controls for pointer speed, acceleration and scrolling.">
  </picture>
</p>

## In the menu bar

- **Mouse.** Set pointer speed, acceleration and wheel direction for external mice. Adjust scroll speed and smoothing without changing trackpad settings.
- **Window snapping.** Drag to an edge for a half, a corner for a quarter, or the top edge to maximize. With snapping shortcuts on, Control–Option–Down restores the previous size and position.
- **Auto Quit.** When you close an app’s last window, winMac checks again before asking the app to quit normally. Add an exception for any app you want to keep open.
- **Keyboard shortcuts.** Use Ctrl+C, V, X, Z, A, S and F for their Command equivalents in supported apps. In Terminal, Ctrl+C still interrupts a command when no text selection is confirmed.
- **Screenshots.** Choose an area on the frozen screen, mark it with an arrow, highlight or note, then copy it or save a PNG. Start from the panel or record your own shortcut.

<p align="center">
  <img src="docs/images/capture-en.png" width="620" alt="The screenshot editor with an arrow and a highlight on a sample checklist.">
</p>

## Build and open

This is a source release, not a notarized app download. On macOS 14 or later, with a Swift 6 toolchain installed, run these commands from the source directory:

```sh
swift test
./scripts/package_app.sh
open build/WinMac.app
```

The script builds a local app bundle. It uses an ad-hoc signature by default, does not install the app and will not overwrite an existing bundle. To build again, specify a fresh output directory with `WINMAC_OUTPUT_DIR`. To sign with an existing identity, set `WINMAC_SIGN_ID`. There are no external Swift package dependencies.

Click the menu bar icon to enable the features you want. The four background features are off on a fresh install, and the capture shortcut starts unassigned. The panel follows your Mac’s appearance and system app language: Turkish when selected, English otherwise.

## Permissions and compatibility

**Accessibility** lets the enabled background features respond to input and work with other apps’ windows. **Screen Recording** is macOS’s separate permission to read screen pixels for a screenshot. winMac captures only when you ask. It keeps the image in memory until you copy, save or discard it; it does not upload screenshots or keep a clipboard history.

Tested on Apple silicon; Intel and a full macOS/hardware compatibility matrix have not been verified. Mouse support depends on the device and macOS version. On a delayed or unverified target, native wheel speed and direction continue without synthetic smoothing. The production global snapping route, physical mouse behavior, full-display capture shortcut and diverse terminal/IDE providers still require broader end-to-end validation. Terminal and IDE contexts deliberately keep native behavior when a shortcut would be ambiguous.

Local ad-hoc and self-signed apps are not Gatekeeper distribution builds. A public binary requires Developer ID, hardened runtime, notarization and stapling. Do not bypass macOS security checks.

## Credits and license

winMac adapts mouse handling from [LinearMouse](https://github.com/linearmouse/linearmouse), window snapping from [Rectangle](https://github.com/rxhanson/Rectangle), and last-window behavior from [SwiftQuit](https://github.com/onebadidea/swiftquit). The Akış app icon and panel glyphs are original artwork.

winMac is licensed under [GPLv3](LICENSE). See [NOTICE](NOTICE) for source credits and [LICENSES](LICENSES/) for the full upstream licenses.
