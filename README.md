# Havada

Control your Mac with your hands in the air. Havada ("in the air" in Turkish) is a macOS menu bar app that watches your hand through the camera and turns it into pointer movement, clicks, drags, scrolling, zoom and window grabs.

Pure Swift, no third-party dependencies: AVFoundation for capture, Apple Vision for hand pose, CGEvent for input, Accessibility for windows.

> **Status: experimental.** It runs and every gesture below is implemented and tested, but it is not comfortable for daily use yet. See [Known limitations](#known-limitations) before you spend time on it. The app's menus are in Turkish.

## Gestures

| Gesture | Result |
|---|---|
| Extend your index finger and hold briefly | Control engages |
| Move your hand | Pointer moves |
| Tap the index finger down and up, like on a trackpad | Click; twice quickly: double click |
| Touch thumb tip to index tip, hold and move | Drag |
| Touch thumb tip to middle fingertip and release | Right click; hold and move: scroll (with momentum) |
| Pinch with both hands and move them apart or together | Zoom |
| Make a fist | Grab the window under the pointer and move it |
| Lower your hand or leave the frame | Control disengages |
| ⌃⌥⌘H | Pause / resume |

Throwing a grabbed window (down: minimize, up: maximize, sideways: close) exists but is **off by default**, because a hand leaving the frame can look like a throw. Enable it from the menu if you want it.

## Requirements

- macOS 15 or later on Apple silicon (developed and tested on macOS 27 with Xcode 27.2 / Swift 6.4)
- A camera. The built-in one works; a 60 fps camera (for example an iPhone as Continuity Camera) is noticeably smoother.

## Build and run

```bash
make app
open build/Havada.app
```

`make app` builds a release binary, assembles `build/Havada.app` and signs it. Signing uses the identity named in `HAVADA_IMZA` (default `Apple Development`) and falls back to ad-hoc signing if none is found. With ad-hoc signing macOS forgets the permissions on every rebuild; a stable identity keeps them.

On first launch grant:

1. **Camera**
2. **Accessibility** (System Settings → Privacy & Security → Accessibility). Without it Havada stays in preview mode: it shows the hand overlay but does not move the pointer.

There is no window. Look for the hand icon in the menu bar: camera selection, pointer mode (relative "air trackpad" or absolute), pointer speed, zoom style, hand overlay, diagnostics and hand-trace recording live there.

## Development

```bash
make olc    # under 30 s: syntax check + architecture rule counters
make test   # swift test
make qa     # full gate: build + tests + app bundle + signature check
```

### Architecture

- `Sources/HavadaCore` is pure logic: One Euro filter, hand features, pointer mapping, tap detector and the gesture state machine. It imports nothing but Foundation and never reads the wall clock; time comes from frame timestamps. Input is a `HandFrame` (21 joints with confidences, normalized 0–1), output is a list of `Action`s. This is what makes the behavior testable without a camera.
- `Sources/Havada` is the shell: capture, Vision, event injection, window control, HUD overlay, menu bar. No decision logic lives here.
- All thresholds and gains are in `Sources/HavadaCore/Config.swift`.

Tests are trace tests: a synthetic sequence of hand frames goes in, the expected sequence of actions comes out, at 30 and 60 fps, with and without noise. Every test checks that button-down and button-up events balance, so a lost hand can never leave a drag stuck.

### Tools for tuning on a real hand

Rules written from assumptions did not survive contact with a real hand. These tools exist because of that:

```bash
# Record from the menu ("El izi kaydı başlat"), then replay the trace through the engine:
.build/debug/Havada --replay ~/Library/Application\ Support/Havada/kayitlar/<file>.jsonl \
    --ekran 1512x982 --iz 1 --kip goreli

# Watch the running app:
/usr/bin/log stream --predicate 'subsystem == "dev.ssilistre.havada" AND category == "tani"'
```

`--replay` prints frame statistics, time spent in each mode, the event timeline and pointer travel, without opening the camera or posting events. The log stream shows fps, detection time, latency, mode changes and every discrete event.

Recorded traces contain only joint coordinates, no images, but they are still close to biometric data. `*.jsonl` is git-ignored; keep it that way.

## Known limitations

Measured on the author's machine and hands, stated plainly:

- **Latency.** The built-in camera delivers 30 fps and frames arrive about 75 ms after capture. Add filtering and you feel it. This is the main reason it does not feel fluid, and software alone cannot fix it.
- **One camera sees in 2D.** When the hand points toward the camera, fingers overlap and joints get low confidence. The most reliable pose is palm facing the camera, fingers up, about an arm's length away.
- **The wrist is often not visible.** Early versions measured everything relative to the wrist and failed when it left the frame. Measurements are now wrist-independent, but hand scale is still an estimate.
- **Tuned on very little data.** Thresholds come from two recordings of one person. Expect to adjust `Config.swift` for your own hand.
- **False triggers happen.** Known open cases: a half-closed hand can be read as a fist and grab a window, and a fast wrist rotation can be read as a tap.
- **Pointer feel is unsettled.** Relative mode is precise but can run past the screen edge; absolute mode stays on screen but is shakier while tapping. Both are in the menu.
- **Two-hand zoom is unreliable**, and it relies on undocumented CGEvent fields (isolated in `Sources/Havada/Input/GestureEvents.swift`, with ⌘+scroll as the documented fallback).

If you want to push it further, a per-user calibration step (the app asks for each gesture a few times and derives the thresholds) is the obvious next move.

## Türkçe özet

Havada, kameradan el hareketlerini izleyip Mac'i havadan kontrol ettiren bir menü çubuğu uygulamasıdır: işaret parmağıyla imleç, havada dokunarak tık, pinch ile sürükleme ve kaydırma, iki elle zoom, yumrukla pencere tutma. Saf Swift, dış bağımlılık yok.

Durumu deneysel: çalışıyor ama günlük kullanımda rahat değil. Başlıca nedenler dahili kameranın 30 fps ve yaklaşık 75 ms gecikmesi, tek kameranın eli iki boyutlu görmesi ve eşiklerin tek kişinin iki kaydına göre ayarlanmış olması. Kurulum: `make app`, sonra `open build/Havada.app`; Kamera ve Erişilebilirlik izni gerekir.

## License

MIT. See [LICENSE](LICENSE).
