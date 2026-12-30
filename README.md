# Havada

Havada turns hand movements in front of your Mac's camera into pointer movements, clicks and scrolling. Hold up your index finger, move your hand to aim, then dip your finger and lift it to click.

[Build and try it](#build-and-try-it) · [Gesture guide](#gesture-guide) · [Known limitations](#known-limitations) · [Türkçe özet](#türkçe-özet)

> **Experimental.** Tracking can lag and a half-closed hand can grab a window by accident. Start in preview mode. Press **⌃⌥⌘H** (Control + Option + Command + H) to pause or resume.

## Build and try it

You need an Apple silicon Mac running macOS 15 or later, Xcode with Swift 6 and a camera. The project was developed on macOS 27 with Xcode 27.2 and Swift 6.4. The built-in camera works. A 60 fps camera, such as an iPhone using Continuity Camera, can make motion feel smoother.

```bash
make app
open build/Havada.app
```

Look for the **hand icon in the menu bar**. Havada opens without a main window. Its menus are in Turkish.

1. **Preview your hand.** Grant Camera access and leave Accessibility off for now. The overlay follows your hand while the pointer stays put. Use **Kamera** to change cameras and **El hayaleti** to move the overlay to a corner.
2. **Enable control.** Open **System Settings → Privacy & Security → Accessibility** and allow Havada. The **Erişilebilirlik izni** menu item opens that pane.
3. **Try one click.** Face your palm toward the camera about an arm's length away. Extend your index finger for about 0.35 seconds, move the pointer over a blank document, then hold your hand steady and tap the air. Lower your hand out of frame to disengage.

If macOS asks for permissions again after rebuilding, check the signing output. [The build script](scripts/bundle.sh) signs the release bundle with the identity in `HAVADA_IMZA` (default `Apple Development`). It falls back to ad-hoc signing when no matching identity is available. A stable signing identity lets macOS retain permissions across builds.

## Gesture guide

Open **Jest rehberi** in the menu for a reminder. A quick index-finger tap clicks. Pinching the thumb and index finger starts a drag when you hold or move.

| To do this | Move like this |
| --- | --- |
| Move the pointer | Hold your index finger up briefly or show an open palm, then move your hand. |
| Click or double-click | Dip and lift your index finger once or twice in quick succession. |
| Drag | Touch thumb to index fingertip, hold, move and release. |
| Right-click | Touch thumb to middle fingertip and release. |
| Scroll with momentum | Keep thumb and middle fingertip together while moving your hand. |
| Zoom | Pinch thumb and index finger on both hands at once, then spread your hands apart or bring them together. |
| Move a window | Point at it and make a fist, keeping your thumb away from your index finger. Move your fist and open your hand to release. |
| Stop controlling the pointer | Lower your hand or move it out of view. Use **⌃⌥⌘H** to pause the camera too. |

**Window throwing is off by default.** With **Fırlatma** enabled, releasing a grabbed window with a fast sideways movement can close it. Throw down to minimize or up to maximize. A hand leaving the frame can look like a throw.

## Known limitations

- **Lag and missed joints.** On the author's built-in camera, frames arrived about 75 ms after capture at 30 fps. Filtering adds delay. Pointing straight at the lens hides fingertips. Tracking tolerates a missing wrist, though it still has to estimate hand size.
- **False gestures.** A quick wrist rotation can register as a tap. The thresholds come from just two recordings of one person. Per-user calibration would help. For now, tune [Config.swift](Sources/HavadaCore/Config.swift).
- **Pointer feel.** Under **İmleç kipi**, **Göreli** works like a trackpad and can overshoot a screen edge. Adjust **İmleç hızı** to change its speed. **Mutlak** maps hand position to the screen and can jitter during taps.
- **Two-hand zoom.** Detection is unreliable. The default magnification gesture uses [undocumented CGEvent fields](Sources/Havada/Input/GestureEvents.swift). Try **Zoom → ⌘ + kaydırma** for Command-scroll instead.

## Development

Havada means “in the air” in Turkish. It uses Swift and Apple frameworks with no third-party dependencies. [HavadaCore](Sources/HavadaCore/) turns timestamped `HandFrame` values into `Action` sequences. [The macOS app](Sources/Havada/) captures frames with AVFoundation, tracks hands with Vision, posts CGEvents and moves windows through Accessibility.

```bash
make olc    # Parse Swift files and check the core's architecture rules
make test   # Run swift test
make qa     # Check, build, test, bundle and verify the signature
```

[Gesture tests](Tests/HavadaCoreTests/GestureEngineTests.swift) feed the engine synthetic hand movements at 30 and 60 fps, with and without noise. They check event order and button releases, including what happens when tracking drops during a drag.

<details>
<summary>Record and replay a hand trace</summary>

Choose **El izi kaydı başlat**, perform a gesture, then select **Kaydı durdur** and **Kayıt klasörünü aç**. Each JSONL frame contains timing and hand data, including 21 joint positions and confidence scores per hand. The recorder saves no images. Treat traces as sensitive biometric data and keep `*.jsonl` out of Git.

After `make app`, replace `trace.jsonl` below with the path to your recording. This example replays it on a simulated 1512 × 982 screen in relative mode, printing a sample every second.

```bash
build/Havada.app/Contents/MacOS/Havada --replay "trace.jsonl" \
  --ekran 1512x982 --iz 1 --kip goreli
```

[Replay](Sources/Havada/App/ReplayCommand.swift) reports frame statistics, time in each mode, pointer travel and the event timeline without opening the camera or posting events. To compare absolute mode, use `--kip mutlak`.

For a live session, use **Tanılama göster** or watch frame rate, detection time, latency and gesture events in the log.

```bash
/usr/bin/log stream --predicate 'subsystem == "dev.ssilistre.havada" AND category == "tani"'
```

</details>

## Türkçe özet

Havada, Mac'in kamerasından elinizi izleyen deneysel bir menü çubuğu uygulamasıdır. Swift ile yazılmıştır ve harici bağımlılığı yoktur. Apple Silicon işlemcili, macOS 15 veya üzeri bir Mac'te Xcode ile `make app` çalıştırın. Ardından `open build/Havada.app` ile uygulamayı açın.

Önce yalnızca Kamera izni verip elinizi ekranda izleyin. İmleci yönetmek için Erişilebilirlik iznini açın. İşaret parmağınızı uzatıp kısa süre bekleyin, elinizi hareket ettirin ve tıklamak için parmağınızı indirip kaldırın. Sürükleme, kaydırma, iki elle yakınlaştırma ve yumrukla pencere taşıma hareketlerini **Jest rehberi**'nde bulabilirsiniz. **⌃⌥⌘H** ile uygulamayı duraklatıp sürdürebilirsiniz.

Geliştiricinin 30 fps dahili kamerasında kareler yaklaşık 75 ms gecikmeyle geldi. Tek kamera, üst üste binen parmakları ayırt etmekte zorlanabiliyor. Eşikler tek kişinin iki kaydıyla ayarlandığı için bazı hareketler yanlış algılanabiliyor. **Fırlatma** varsayılan olarak kapalıdır. Açarsanız yana doğru hızlı bir hareket pencereyi kapatabilir.

## License

[MIT](LICENSE)
