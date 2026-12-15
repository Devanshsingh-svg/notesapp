# Phase 5 — Device Testing Requirements

This document captures what must be validated on physical devices/emulators
and what cannot be done from this Linux/WLS2 environment.

## Cannot be done here (no Android emulator/device, no macOS/Xcode)

| Item | Requirement | Blocker |
|---|---|---|
| Android APK build & install | `flutter build apk` + USB/emulator | No Android SDK toolchain configured; no device |
| Android Vulkan/Impeller profiling | Flutter DevTools + physical device | No device/emulator |
| 120 Hz frame pacing validation | 120 Hz display + DevTools timeline | No 120 Hz device |
| 20,000-stroke stress test | Large page on real hardware | No device |
| Tile cache eviction under memory pressure | Low-RAM device testing | No device |
| `.cnote` round-trip on Android | File picker + share target on Android | No device |
| iPadOS port (Metal backend) | macOS + Xcode + iPad | No Mac |
| Apple Pencil tilt/azimuth/pressure | iPad + Apple Pencil | No device |
| UIPencilInteraction MethodChannel | iOS platform code + device | No Mac/device |
| Split View / Slide Over layouts | iPad multitasking | No device |
| iOS document workflows (Files app) | iOS + device | No device |

## Can be done here (already completed)

| Item | Status |
|---|---|
| `flutter analyze lib/` | 0 errors, 0 warnings |
| `flutter test` | 9/9 spatial index tests pass |
| `flutter pub get` | 78 dependencies resolved |
| Spatial index unit tests | insert/queryRect/hitTestCircle/remove/reinsert/clear |
| Dart code compiles for Android/iOS | Analyze passes (platform-agnostic) |

## Recommended device test matrix

### Android (primary target)

1. **Install**: `flutter build apk --release` → install on physical Android device
2. **Launch**: App opens, default notebook loads from SQLite
3. **Draw**: Pen/pencil/highlighter strokes render with pressure/tilt
4. **Erase**: Precision eraser cuts segments; whole-stroke eraser removes via spatial index
5. **Undo/Redo**: Command-delta works across app restart (persistence)
6. **Zoom/pan**: Pinch-to-zoom and scroll wheel work; tiles re-rasterize at new zoom buckets
7. **120 Hz**: DevTools timeline shows sustained 8.33 ms frames during active inking
8. **20k strokes**: Page with 20,000 strokes maintains < 8.33 ms frame time
9. **Tile eviction**: Draw heavily, then navigate away and back; tiles re-rasterize correctly, no GPU leaks
10. **.cnote**: Export → share → import on another device round-trips perfectly
11. **OCR**: Scan page → searchable text appears in search dialog
12. **FTS5 search**: Search keyword → finds page with matching OCR text

### iPadOS (secondary target)

1. **Build**: `flutter build ipa` on macOS with Xcode
2. **Install**: On iPad with Apple Pencil
3. **Pencil**: Tilt, azimuth, pressure map correctly; double-tap switches tool
4. **Split View**: App works side-by-side with another app
5. **Slide Over**: App works in floating panel
6. **Metal**: Impeller Metal backend renders without artifacts

## Performance budgets to enforce

| Metric | Target | How to measure |
|---|---|---|
| Active ink frame time | < 8.33 ms (120 Hz) | DevTools timeline during stroke draw |
| Tile cache memory | < 128 MB | DevTools memory + `StrokeTileCache.bytesUsed` |
| Thumbnail cache | < 32 MB | `ResizeImage` / `instantiateImageCodec` |
| Main-thread I/O | 0 ms blocking | All SQLite/ZIP/OCR in isolates |
| `.cnote` round-trip | Lossless | Export → import → compare stroke counts |

## Files created/modified for Phase 5

- `PHASE5_DEVICE_TESTING.md` (this document) — requirements and blockers
