# Measuring actual Flutter canvas fluidity

The Android HWUI gfxinfo report may contain zero rendered frames for a
Flutter SurfaceView. In that case its jank percentage and percentiles are
invalid. Do not treat them as a pass.

## Run a controlled capture

1. Build the exact commit in profile or optimized release mode and install
   without uninstalling or clearing note data. Use a disposable test notebook.
2. Open the workspace More Options > Performance HUD (or Ctrl+Shift+P).
   Tap Start frame capture. Close the HUD to avoid overlay update overhead.
3. Write continuously for 10-20 seconds, including long cursive strokes and
   rapid pen lifts. Run separate captures with OCR off/on and an empty/dense page.
4. Reopen the HUD, tap Stop & copy capture, and wait for the final timing batch.
   Retrieve the JSON from the clipboard or adb logcat -d -s flutter:I by finding
   INKWELL_FRAME_CAPTURE. Capture only non-sensitive test content.
5. Record commit, build mode, hardware, OS, advertised refresh rate, notebook
   size, and OCR mode next to the JSON. Repeat at least three times on the same
   device. Inspect screenshots or screen video for streaks, gaps and handoff.
6. Check validFrameData, frameCount, droppedFrameSamples and accepted ink
   samples first. A zero frame count is not a valid capture. Report p50/p95/p99
   build and raster durations separately, and stage over-budget count.
   The capture includes setup/settle frames; use DevTools/Perfetto for precise
   filtered active-writing intervals and presentation pacing.

At 120 Hz, the internal stage target is 8.33 ms; at 60 Hz, 16.67 ms.
The stage-over-budget metric counts frames for which **either** the Flutter
build or raster duration exceeds the device-reported refresh budget. It does
not measure actual presented FPS, compositor dropped frames, or stylus-to-screen
latency. totalSpan includes pipeline stages; do not invert it into FPS.

Use a high-speed camera on a physical stylus tablet for contact-to-visible-ink
latency and test real palm contacts, pressure, tilt and writing speed.
The local synthetic benchmark tests geometry computation only, not device
frame cadence. Incremental meshes reuse stable chunks; GPU compositing cost
and final committed tile rasterization still need real-device profiling.
