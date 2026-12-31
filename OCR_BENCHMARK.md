# OCR benchmark protocol (Phase 3)

Use the exact release/profile commit, real handwriting and a held-out, consented
dataset. Never record private note text without the writer's consent. Separate
cold-model, warm-model and raster/manual runs. For each category record the
reference text before recognition, prediction **before correction**, and elapsed
milliseconds from last pen-up to visible prediction; record model state too.
Include printed English, cursive English, technical/numeric text, and non-text
diagrams (empty reference). Minimum suggested 100 short words and 50 lines
across multiple writers and device types; report each category separately.

The score command does not run ML Kit: it evaluates device observations. No
accuracy result or recognition latency is claimed until observations exist.

Create a private JSON file with the following structure (placeholder values only):

```json
{
  "metadata": {
    "commit": "actual tested SHA",
    "device": "actual device",
    "os": "actual OS",
    "buildMode": "release",
    "model": "en-US",
    "modelState": "warm",
    "dataset": "consented dataset version"
  },
  "samples": [
    {
      "id": "unique-sample-001",
      "category": "printed-word",
      "reference": "actual ground truth",
      "hypothesis": "actual raw OCR output",
      "elapsedMs": 0
    }
  ]
}
```

Replace placeholder values, including elapsedMs, with measured observations.
Run `dart run tool/score_ocr_benchmark.dart observations.json` from the repo.
The report returns corpus CER/WER (micro-averaged), exact matches,
empty-reference false positives, and p50/p95 latency by category. Empty-only
categories have undefined CER/WER; use false positives instead. For performance
acceptance, warm short-word p95 target is 750 ms, short-line p95 2 s, and English
legible character error rate target is 5%. These are internal goals, not
competitor results. Device/system timing should separately report debounce,
queue, model readiness, preprocessing, inference and ranking where possible.

Manual smoke test:
1. Enable Auto handwriting, write a short word and pause. The downloaded
   Digital Ink model should convert attributed strokes into editable text.
2. Undo the automatic conversion and confirm the original ink returns.
3. Draw unrelated diagrams or unrecognized ink: they must remain. If attribution
   is incomplete the suggestion requires review. Recognition failures show
   Retry; check cold-model and offline behavior without blocking writing.
4. Switch pages or disable automatic mode while recognition runs. Late results
   must not alter either page. Keep writing while a result is in flight and
   confirm the full group is recognized after a pause.
5. Test realistic handwriting, punctuation, numbers and multilingual samples
   on a real device; the default model is English and recognition can be wrong.
