# Production release gates

The goal is a reliable, original tablet-first note-taking app with the responsiveness
and breadth of leading note-taking apps. These are internal acceptance targets, not
measurements or claims about competitors.

## Release rule

Do not ship until critical data-integrity tests and platform-specific acceptance gates
pass on the exact release candidate commit. An optimized APK signed with the debug key
is a **test artifact** only; configure a separate production application identity and
secure signing/release process before publishing. Do not uninstall an existing app or
change its package identity during upgrade testing without an explicit migration plan.

## Measurable quality gates

| Area | Proposed acceptance target | Evidence |
|---|---|---|
| Stylus rendering | 60 Hz p95 frame time <= 16.7 ms; 120 Hz p95 <= 8.3 ms, no visible gaps | DevTools/Perfetto trace with long handwriting and 20k-stroke page |
| End-to-end pen latency | p95 <= 25 ms on compatible 120 Hz tablet | High-speed video measuring tip contact to displayed ink |
| OCR, warmed offline model | p95 <= 750 ms for short words, <= 2 s for a short line; no UI stalls | Device timing, including debounce, queue and ML inference separately |
| OCR quality | Character error rate <= 5% on representative legible English samples; report cursive, math, diagrams separately | Versioned, consented test dataset; report WER and CER |
| Persistence | Zero lost edits in tested normal exits, interruptions, save failures and upgrade paths | Fault-injection, restore, restart and migration tests |
| Navigation | p95 <= 150 ms cached page switch; <= 500 ms cold page switch | 100/500-page device notebooks, including image/PDF-heavy pages |
| Memory | Tile textures <= 128 MiB; stable total memory after repeated page switches/zoom | Flutter and native memory profiles; low-RAM Android |
| Reliability | Zero crashes/ANRs in scripted 30-minute writing/import/export soak | Device logs, automated regression runs |
| Release build | Debug and release-mode APKs both compile; release OCR, imports and upgrades work | CI artifacts and device smoke test |

These thresholds are goals, not verified device results. Record device model, OS,
refresh rate, build mode, test dataset, sample count and commit for each run.

## Remaining implementation and verification

- Real-device S Pen/USI input, palm rejection, pressure/tilt, rapid erasing and camera
  gestures; separately implement and validate iPadOS/Apple Pencil on Xcode.
- Prevent handwriting loss in all conversion workflows; add a non-destructive OCR
  preview/correction flow, multilingual model choice, confidence handling, and math
  or diagram preservation. Test model cold download, no-network and free-space failure.
- Add repository-level transactional save/restore failure tests, migration tests,
  background lifecycle recovery and crash recovery; test non-destructive upgrades.
- Exercise import/export, PDF fidelity, large files, audio and linked notes; verify
  round-trip assets and permissions. Improve vector PDF export and backup/export UX.
- Check keyboard shortcuts, accessibility labels, screen readers, localization,
  adaptive layouts and dark mode on real tablet and phone screens.
- Resolve release app ID, icon/name, privacy policy, permissions, signing keys, store
  metadata, crash/ANR monitoring and data deletion/export flows before public launch.
- Pin the CI Flutter SDK to a verified stable release and establish a reproducible,
  versioned build pipeline. No production secrets in the repository.

## Current testing

The local regression suite covers OCR attribution/staleness, precision eraser fragment
indexing and undo, in-flight tile invalidation, tile memory ceilings and synthetic
100/500-page notebook models. These host results are not evidence of physical-device
stylus or OCR latency. Review the CI result for the exact commit before downloading
its release-mode test APK.
