import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../engine/stroke_smoother.dart';
import '../engine/stroke_tessellator.dart';
import '../models/notebook_models.dart';
import '../services/live_ocr_review.dart';
import '../theme/inkwell_theme.dart';

enum HandwritingReviewAction { keep, font, refine }

class HandwritingReviewDecision {
  final HandwritingReviewAction action;
  final String text, fontFamily;
  final double fontSize;
  final bool replace;
  final Map<String, Stroke> refined;
  const HandwritingReviewDecision({
    required this.action,
    this.text = '',
    this.fontFamily = 'Caveat',
    this.fontSize = 22,
    this.replace = false,
    this.refined = const {},
  });
}

/// Explicit, user-opened review queue. Preview never mutates the notebook.
class HandwritingReviewSheet extends StatefulWidget {
  final List<LiveOcrDraft> drafts;
  final String defaultFont, paperHex;
  final Set<String> Function(LiveOcrDraft) replacementIds;
  final void Function(LiveOcrDraft, HandwritingReviewDecision) onDecision;
  const HandwritingReviewSheet({
    super.key,
    required this.drafts,
    required this.defaultFont,
    required this.paperHex,
    required this.replacementIds,
    required this.onDecision,
  });
  @override
  State<HandwritingReviewSheet> createState() => _HandwritingReviewSheetState();
}

class _HandwritingReviewSheetState extends State<HandwritingReviewSheet> {
  static const _fonts = <(String, String)>[
    ('Caveat', 'Caveat'),
    ('PatrickHand', 'Patrick Hand'),
    ('DancingScript', 'Dancing Script'),
    ('Inter', 'Inter Sans'),
    ('PlayfairDisplay', 'Playfair Serif'),
    ('JetBrainsMono', 'JetBrains Mono'),
  ];
  static const _maxPreviewPoints = 16000;
  late final List<LiveOcrDraft> _remaining = List.of(widget.drafts);
  final _text = TextEditingController();
  final _scroll = ScrollController();
  late String _font;
  late double _size;
  bool _replace = false, _smooth = false, _canReplace = false;
  Map<String, Stroke> _refined = {};
  _InkPreviewPainter? _original, _after;
  LiveOcrDraft get _draft => _remaining.first;

  @override
  void initState() {
    super.initState();
    _loadDraft();
  }

  void _loadDraft() {
    final draft = _draft;
    _text.text = draft.result.fullText;
    _font = _fonts.any((f) => f.$1 == widget.defaultFont)
        ? widget.defaultFont
        : _fonts.first.$1;
    _size = (draft.result.strokesBounds.height * 0.78).clamp(18.0, 34.0);
    _replace = false;
    _smooth = false;
    final ids = widget.replacementIds(draft);
    _canReplace = ids.isNotEmpty;
    _refined = {};
    _original = null;
    _after = null;
    // Bound work when reviewing exceptionally large strokes.
    if (draft.snapshot.fold<int>(0, (sum, s) => sum + s.points.length) >
        _maxPreviewPoints) return;
    final bounds = draft.snapshot
        .map((s) => s.bounds)
        .reduce((a, b) => a.expandToInclude(b));
    _original = _InkPreviewPainter(draft.snapshot, bounds);
    for (final stroke in draft.snapshot) {
      if (ids.contains(stroke.id) &&
          stroke.points.length >= 4 &&
          !stroke.isFilled &&
          !stroke.toolType.toLowerCase().contains('highlighter')) {
        _refined[stroke.id] = StrokeSmoother.beautifyStroke(stroke);
      }
    }
  }

  void _setSmooth(bool value) {
    if (value && _after == null) {
      _after = _InkPreviewPainter(
          _draft.snapshot
              .map((s) => _refined[s.id] ?? s)
              .toList(growable: false),
          _original!.bounds);
    }
    setState(() => _smooth = value);
  }

  void _finish(HandwritingReviewDecision decision) {
    FocusScope.of(context).unfocus();
    widget.onDecision(_draft, decision);
    if (!mounted) return;
    if (_remaining.length == 1) {
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _remaining.removeAt(0);
      _loadDraft();
    });
    if (_scroll.hasClients) _scroll.jumpTo(0);
  }

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Widget _preview(String title, _InkPreviewPainter? painter) {
    final paper = colorFromHex(widget.paperHex, fallback: Colors.white);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: Theme.of(context).textTheme.labelLarge),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: ColoredBox(
          color: paper,
          child: SizedBox(
            width: double.infinity,
            height: 84,
            child: painter == null
                ? Center(
                    child: Text(
                        'Ink preview unavailable for this large selection',
                        style: TextStyle(
                            color: paper.computeLuminance() > 0.4
                                ? Colors.black87
                                : Colors.white70)))
                : RepaintBoundary(child: CustomPaint(painter: painter)),
          ),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final keyboard = MediaQuery.viewInsetsOf(context).bottom;
    final height = MediaQuery.sizeOf(context).height;
    final canApply =
        _smooth ? _refined.isNotEmpty : _text.text.trim().isNotEmpty;
    return Padding(
      padding: EdgeInsets.only(bottom: keyboard),
      child: SafeArea(
          top: false,
          child: SizedBox(
            height: (height * 0.88 - keyboard).clamp(160.0, height),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
              child: Column(children: [
                Row(children: [
                  Expanded(
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        Text('Review handwriting',
                            style: theme.textTheme.titleLarge),
                        Text(_remaining.length.toString() + ' remaining',
                            style: theme.textTheme.bodySmall),
                      ])),
                  IconButton(
                      tooltip: 'Review later',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.close_rounded)),
                ]),
                const Divider(),
                Expanded(
                    child: SingleChildScrollView(
                  controller: _scroll,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _preview('Original ink', _original),
                      const SizedBox(height: 10),
                      Wrap(spacing: 8, runSpacing: 4, children: [
                        ChoiceChip(
                            label: const Text('Handwriting font'),
                            selected: !_smooth,
                            onSelected: (_) => _setSmooth(false)),
                        ChoiceChip(
                            label: const Text('Smooth ink'),
                            selected: _smooth,
                            onSelected: _refined.isEmpty
                                ? null
                                : (_) => _setSmooth(true)),
                      ]),
                      const SizedBox(height: 10),
                      if (_smooth) ...[
                        _preview('Smoothed ink', _after),
                        const SizedBox(height: 8),
                        const Text(
                            'Keeps your handwriting style and pen properties. '
                            'Only the reviewed pen strokes will change.'),
                      ] else ...[
                        TextFormField(
                          key: ObjectKey(_draft),
                          controller: _text,
                          minLines: 2,
                          maxLines: 4,
                          style: TextStyle(fontFamily: _font, fontSize: _size),
                          decoration: const InputDecoration(
                              labelText: 'Corrected handwriting',
                              border: OutlineInputBorder()),
                          onChanged: (_) => setState(() {}),
                        ),
                        const SizedBox(height: 8),
                        DropdownButtonFormField<String>(
                          key: ObjectKey(_draft.result),
                          initialValue: _font,
                          isExpanded: true,
                          decoration: const InputDecoration(
                              labelText: 'Font style',
                              border: OutlineInputBorder(),
                              isDense: true),
                          items: [
                            for (final f in _fonts)
                              DropdownMenuItem(
                                  value: f.$1,
                                  child: Text(f.$2,
                                      style: TextStyle(fontFamily: f.$1)))
                          ],
                          onChanged: (v) {
                            if (v != null) setState(() => _font = v);
                          },
                        ),
                        Row(children: [
                          Text('Size ' + _size.round().toString()),
                          Expanded(
                              child: Slider(
                                  value: _size,
                                  min: 14,
                                  max: 42,
                                  onChanged: (v) => setState(() => _size = v))),
                        ]),
                        SwitchListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: const Text('Replace recognized ink'),
                          subtitle: Text(_canReplace
                              ? (_replace
                                  ? 'Only attributed source strokes will be removed.'
                                  : 'Off adds text below and keeps the original ink.')
                              : 'Source attribution unavailable. Original ink stays.'),
                          value: _replace,
                          onChanged: _canReplace
                              ? (v) => setState(() => _replace = v)
                              : null,
                        ),
                      ],
                      const SizedBox(height: 8),
                      const Text(
                          'Undo is available from the notebook toolbar.'),
                    ],
                  ),
                )),
                const Divider(),
                Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      TextButton(
                          onPressed: () => _finish(
                              const HandwritingReviewDecision(
                                  action: HandwritingReviewAction.keep)),
                          child: const Text('Keep original')),
                      FilledButton(
                        onPressed: canApply
                            ? () => _finish(HandwritingReviewDecision(
                                  action: _smooth
                                      ? HandwritingReviewAction.refine
                                      : HandwritingReviewAction.font,
                                  text: _text.text.trim(),
                                  fontFamily: _font,
                                  fontSize: _size,
                                  replace: !_smooth && _replace,
                                  refined: Map.unmodifiable(_refined),
                                ))
                            : null,
                        child: Text(_smooth ? 'Apply smoothing' : 'Apply text'),
                      ),
                    ]),
              ]),
            ),
          )),
    );
  }
}

/// Retains stroke meshes across text edits. Pencil grain is not included.
class _InkPreviewPainter extends CustomPainter {
  final Rect bounds;
  final List<Stroke> strokes;
  late final List<ui.Vertices?> meshes = [
    for (final stroke in strokes) StrokeTessellator.tessellateSingle(stroke),
  ];
  _InkPreviewPainter(this.strokes, this.bounds);
  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 16 || size.height <= 16) return;
    final scale = math.min((size.width - 16) / math.max(bounds.width, 1),
        (size.height - 16) / math.max(bounds.height, 1));
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.translate(size.width / 2, size.height / 2);
    canvas.scale(scale);
    canvas.translate(-bounds.center.dx, -bounds.center.dy);
    for (var i = 0; i < strokes.length; i++) {
      final stroke = strokes[i];
      final paint = Paint()..color = StrokeTessellator.parseStrokeColor(stroke);
      final mesh = meshes[i];
      if (mesh != null) {
        canvas.drawVertices(mesh, BlendMode.srcOver, paint);
      } else {
        final path = StrokeTessellator.buildFilledPath(stroke);
        if (path != null) canvas.drawPath(path, paint);
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _InkPreviewPainter oldDelegate) =>
      !identical(this, oldDelegate);
}
