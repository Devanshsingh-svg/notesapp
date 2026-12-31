import '../models/notebook_models.dart';
import 'handwriting_ocr_service.dart';

/// One immutable recognition proposal. It is safe to retain or discard this
/// independently of the drawing history; recognition itself never edits ink.
class LiveOcrDraft {
  final String pageId;
  final List<Stroke> snapshot;
  final OcrPageResult result;

  LiveOcrDraft({
    required this.pageId,
    required List<Stroke> snapshot,
    required this.result,
  }) : snapshot = List<Stroke>.unmodifiable(snapshot);

  bool isCurrent(NotePage page) {
    if (page.id != pageId) return false;
    final live = {for (final stroke in page.strokes) stroke.id: stroke};
    return snapshot.isNotEmpty &&
        snapshot.every((stroke) => identical(live[stroke.id], stroke));
  }

  /// Whole-draft replacement is offered only if all recognized blocks have
  /// reliable source attribution and the original strokes remain unchanged.
  Set<String> replacementIds(NotePage page) {
    if (!isCurrent(page) || result.blocks.isEmpty) return {};
    final matched = result.matchingBlocks(snapshot, page.strokes);
    if (matched.length != result.blocks.length) return {};
    return matched.expand((block) => block.sourceStrokeIds).toSet();
  }
}
