import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../models/notebook_models.dart';
import '../theme/inkwell_theme.dart';

class FlashcardsScreen extends StatefulWidget {
  final Notebook notebook;
  final AppSettings? settings;
  final ValueChanged<AppSettings>? onSettingsChanged;
  final Future<void> Function() onSave;

  const FlashcardsScreen({
    super.key,
    required this.notebook,
    this.settings,
    this.onSettingsChanged,
    required this.onSave,
  });

  @override
  State<FlashcardsScreen> createState() => _FlashcardsScreenState();
}

class _FlashcardsScreenState extends State<FlashcardsScreen> {
  int _index = 0;
  bool _showBack = false;
  bool _deckOverviewMode = false;
  bool _sessionComplete = false;

  int _reviewedCount = 0;
  int _againCount = 0;
  int _hardCount = 0;
  int _goodCount = 0;
  int _easyCount = 0;

  List<FlashcardItem> get _cards => widget.notebook.flashcards;

  void _bumpStreakIfNeeded() {
    final s = widget.settings;
    if (s == null) return;
    final today = DateTime.now().toIso8601String().substring(0, 10);
    if (s.lastStudyDateIso == today) return;
    final yesterday = DateTime.now()
        .subtract(const Duration(days: 1))
        .toIso8601String()
        .substring(0, 10);
    if (s.lastStudyDateIso == yesterday) {
      s.studyStreakDays += 1;
    } else {
      s.studyStreakDays = math.max(1, s.studyStreakDays);
    }
    s.lastStudyDateIso = today;
    widget.onSettingsChanged?.call(s);
  }

  void _addCardDialog() {
    final frontCtrl = TextEditingController();
    final backCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('New Flashcard'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: frontCtrl,
              autofocus: true,
              decoration: const InputDecoration(
                labelText: 'Front (Question / Term)',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: backCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Back (Answer / Definition)',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final f = frontCtrl.text.trim();
              final b = backCtrl.text.trim();
              if (f.isNotEmpty && b.isNotEmpty) {
                setState(() {
                  _cards.add(FlashcardItem(
                    id: 'fc_${DateTime.now().microsecondsSinceEpoch}',
                    front: f,
                    back: b,
                  ));
                  _index = _cards.length - 1;
                  _showBack = false;
                  _sessionComplete = false;
                });
                await widget.onSave();
              }
              if (ctx.mounted) Navigator.pop(ctx);
            },
            child: const Text('Add'),
          ),
        ],
      ),
    );
  }

  Future<void> _generateFromNotes() async {
    final lines = <String>[];
    for (final page in widget.notebook.pages) {
      for (final b in page.textBlocks) {
        if (b.text.trim().isNotEmpty) lines.add(b.text.trim());
      }
      if (page.searchableText.trim().isNotEmpty) {
        lines.addAll(page.searchableText
            .split('\n')
            .map((e) => e.trim())
            .where((e) => e.isNotEmpty));
      }
    }
    final unique = lines.toSet().toList();
    if (unique.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content:
              Text('Add typed/OCR notes on a page first to generate cards.'),
        ),
      );
      return;
    }

    int added = 0;
    for (final line in unique.take(10)) {
      if (_cards.any((c) => c.front == line || c.back == line)) continue;
      final parts = line.split(RegExp(r'\s*[:\-]\s*'));
      if (parts.length >= 2) {
        _cards.add(FlashcardItem(
          id: 'fc_${DateTime.now().microsecondsSinceEpoch}_$added',
          front: parts.first.trim(),
          back: parts.sublist(1).join(' - ').trim(),
        ));
      } else {
        _cards.add(FlashcardItem(
          id: 'fc_${DateTime.now().microsecondsSinceEpoch}_$added',
          front:
              'Review: ${line.length > 36 ? '${line.substring(0, 36)}…' : line}',
          back: line,
        ));
      }
      added++;
    }
    setState(() {
      _showBack = false;
      _sessionComplete = false;
      if (_index >= _cards.length) _index = 0;
    });
    await widget.onSave();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Generated $added flashcard(s) from your notes')),
    );
  }

  Future<void> _rateCard(int rating) async {
    if (_cards.isEmpty) return;
    final card = _cards[_index];
    card.applySm2Rating(rating);
    _bumpStreakIfNeeded();
    await widget.onSave();

    setState(() {
      _reviewedCount += 1;
      switch (rating) {
        case 0:
          _againCount += 1;
          break;
        case 1:
          _hardCount += 1;
          break;
        case 2:
          _goodCount += 1;
          break;
        case 3:
          _easyCount += 1;
          break;
      }
      _showBack = false;
      if (_index + 1 >= _cards.length) {
        _sessionComplete = true;
      } else {
        _index += 1;
      }
    });
  }

  void _restartSession() {
    setState(() {
      _index = 0;
      _showBack = false;
      _sessionComplete = false;
      _reviewedCount = 0;
      _againCount = 0;
      _hardCount = 0;
      _goodCount = 0;
      _easyCount = 0;
    });
  }

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    final streak = widget.settings?.studyStreakDays ?? 0;
    final dueCount = _cards.where((c) => c.isDue).length;
    final masteredRatio = _cards.isEmpty
        ? 0.0
        : _cards.where((c) => c.repetitions >= 2).length / _cards.length;

    return Scaffold(
      backgroundColor: tokens.bgApp,
      appBar: AppBar(
        backgroundColor: tokens.bgSurface,
        surfaceTintColor: Colors.transparent,
        title: Text(
          widget.notebook.title,
          style: TextStyle(
            fontFamily: 'PlayfairDisplay',
            fontWeight: FontWeight.w600,
            color: tokens.textPrimary,
          ),
        ),
        actions: [
          if (streak > 0)
            Padding(
              padding: const EdgeInsets.only(right: 6),
              child: Chip(
                avatar: const Icon(Icons.local_fire_department_rounded,
                    size: 16, color: Color(0xFFF2674A)),
                label: Text('$streak d streak',
                    style: const TextStyle(fontSize: 12)),
              ),
            ),
          IconButton(
            tooltip: _deckOverviewMode ? 'Study View' : 'Deck Card List',
            onPressed: () =>
                setState(() => _deckOverviewMode = !_deckOverviewMode),
            icon: Icon(_deckOverviewMode
                ? Icons.style_rounded
                : Icons.list_alt_rounded),
          ),
          IconButton(
            tooltip: 'Auto-Generate from Notes',
            onPressed: _generateFromNotes,
            icon: const Icon(Icons.auto_awesome_rounded),
          ),
          IconButton(
            tooltip: 'Add Flashcard',
            onPressed: _addCardDialog,
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: _cards.isEmpty
          ? _buildEmptyState(tokens)
          : (_deckOverviewMode
              ? _buildDeckOverview(tokens, dueCount, masteredRatio)
              : (_sessionComplete
                  ? _buildSessionSummary(tokens)
                  : _buildReviewView(tokens, masteredRatio))),
    );
  }

  Widget _buildEmptyState(InkwellColors tokens) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.style_outlined, size: 64, color: tokens.accent),
            const SizedBox(height: 16),
            Text(
              'No flashcards in this deck yet',
              style: TextStyle(
                fontFamily: 'PlayfairDisplay',
                fontSize: 20,
                fontWeight: FontWeight.w600,
                color: tokens.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Lasso handwritten notes or auto-generate cards from text blocks.',
              textAlign: TextAlign.center,
              style: TextStyle(color: tokens.textMuted),
            ),
            const SizedBox(height: 20),
            Wrap(
              spacing: 12,
              children: [
                FilledButton.icon(
                  style:
                      FilledButton.styleFrom(backgroundColor: tokens.accent),
                  onPressed: _addCardDialog,
                  icon: const Icon(Icons.add),
                  label: const Text('New Card'),
                ),
                OutlinedButton.icon(
                  onPressed: _generateFromNotes,
                  icon: const Icon(Icons.auto_awesome),
                  label: const Text('From Notes'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDeckOverview(
    InkwellColors tokens,
    int dueCount,
    double masteredRatio,
  ) {
    return Column(
      children: [
        Container(
          margin: const EdgeInsets.all(20),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: tokens.bgSurface,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: tokens.border),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 56,
                height: 56,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: masteredRatio,
                      strokeWidth: 6,
                      backgroundColor: tokens.bgSunken,
                      valueColor: AlwaysStoppedAnimation(tokens.success),
                    ),
                    Text(
                      '${(masteredRatio * 100).round()}%',
                      style: const TextStyle(
                          fontWeight: FontWeight.w700, fontSize: 12),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('${_cards.length} Cards in Deck',
                        style: const TextStyle(
                            fontWeight: FontWeight.w700, fontSize: 16)),
                    Text('$dueCount due for SM-2 review',
                        style: TextStyle(color: tokens.textMuted)),
                  ],
                ),
              ),
              FilledButton.icon(
                style: FilledButton.styleFrom(backgroundColor: tokens.accent),
                onPressed: () {
                  setState(() {
                    _deckOverviewMode = false;
                    _sessionComplete = false;
                    _index = 0;
                    _showBack = false;
                  });
                },
                icon: const Icon(Icons.play_arrow_rounded),
                label: const Text('Study Now'),
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.separated(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            itemCount: _cards.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (_, idx) {
              final c = _cards[idx];
              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: tokens.bgSurface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: tokens.border),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(c.front,
                              style:
                                  const TextStyle(fontWeight: FontWeight.w600)),
                          const SizedBox(height: 4),
                          Text(c.back,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 13, color: tokens.textMuted)),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          c.intervalDays > 0 ? '${c.intervalDays}d int' : 'New',
                          style: TextStyle(
                              fontSize: 11.5,
                              color: tokens.accent,
                              fontWeight: FontWeight.w600),
                        ),
                        IconButton(
                          iconSize: 18,
                          onPressed: () async {
                            setState(() {
                              _cards.removeAt(idx);
                              if (_index >= _cards.length && _index > 0) {
                                _index = _cards.length - 1;
                              }
                            });
                            await widget.onSave();
                          },
                          icon: Icon(Icons.delete_outline,
                              color: tokens.textMuted),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildReviewView(InkwellColors tokens, double masteredRatio) {
    final card = _cards[_index];
    return Padding(
      padding: const EdgeInsets.all(24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: Column(
            children: [
              Row(
                children: [
                  Text(
                    'Card ${_index + 1} / ${_cards.length}',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: tokens.textPrimary),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(999),
                      child: LinearProgressIndicator(
                        value: (_index + 1) / _cards.length,
                        minHeight: 7,
                        backgroundColor: tokens.bgSunken,
                        valueColor: AlwaysStoppedAnimation(tokens.accent),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Chip(
                    label: Text(
                      'Ease ${card.easeFactor.toStringAsFixed(1)} • ${card.intervalDays}d',
                      style: const TextStyle(fontSize: 11.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _showBack = !_showBack),
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(begin: 0, end: _showBack ? math.pi : 0),
                    duration: const Duration(milliseconds: 340),
                    curve: Curves.easeOutCubic,
                    builder: (_, angle, __) {
                      final showAnswer = angle > math.pi / 2;
                      final displayAngle = showAnswer ? angle - math.pi : angle;
                      return Transform(
                        alignment: Alignment.center,
                        transform: Matrix4.identity()
                          ..setEntry(3, 2, 0.0012)
                          ..rotateY(displayAngle),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(32),
                          decoration: BoxDecoration(
                            color: showAnswer
                                ? tokens.accentSoft
                                : tokens.bgSurface,
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color:
                                  showAnswer ? tokens.accent : tokens.border,
                              width: showAnswer ? 1.8 : 1,
                            ),
                            boxShadow: const [
                              BoxShadow(
                                color: Color(0x14000000),
                                blurRadius: 24,
                                offset: Offset(0, 10),
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(
                                showAnswer ? 'ANSWER' : 'QUESTION',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 1.4,
                                  color: tokens.accent,
                                ),
                              ),
                              const SizedBox(height: 18),
                              Text(
                                showAnswer ? card.back : card.front,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  fontFamily: 'PlayfairDisplay',
                                  fontSize: 24,
                                  fontWeight: FontWeight.w600,
                                  color: tokens.textPrimary,
                                  height: 1.35,
                                ),
                              ),
                              const SizedBox(height: 22),
                              Text(
                                showAnswer
                                    ? 'Rate recall below'
                                    : 'Tap card to flip',
                                style: TextStyle(
                                    fontSize: 12.5, color: tokens.textMuted),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 20),
              if (!_showBack)
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: tokens.accent,
                    minimumSize: const Size(220, 48),
                  ),
                  onPressed: () => setState(() => _showBack = true),
                  child: const Text('Show Answer'),
                )
              else
                Row(
                  children: [
                    _rateButton(
                      label: 'Again',
                      sub: '10m',
                      color: tokens.danger,
                      onTap: () => _rateCard(0),
                    ),
                    const SizedBox(width: 8),
                    _rateButton(
                      label: 'Hard',
                      sub: '${math.max(1, (card.intervalDays * 0.85).round())}d',
                      color: const Color(0xFFD97706),
                      onTap: () => _rateCard(1),
                    ),
                    const SizedBox(width: 8),
                    _rateButton(
                      label: 'Good',
                      sub:
                          '${card.repetitions == 0 ? 1 : (card.repetitions == 1 ? 6 : (card.intervalDays * card.easeFactor).round())}d',
                      color: tokens.accent,
                      onTap: () => _rateCard(2),
                    ),
                    const SizedBox(width: 8),
                    _rateButton(
                      label: 'Easy',
                      sub:
                          '${card.repetitions == 0 ? 4 : (card.repetitions == 1 ? 8 : (card.intervalDays * card.easeFactor * 1.3).round())}d',
                      color: tokens.success,
                      onTap: () => _rateCard(3),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _rateButton({
    required String label,
    required String sub,
    required Color color,
    required VoidCallback onTap,
  }) {
    return Expanded(
      child: FilledButton(
        style: FilledButton.styleFrom(
          backgroundColor: color,
          padding: const EdgeInsets.symmetric(vertical: 10),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        ),
        onPressed: onTap,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label,
                style: const TextStyle(
                    fontWeight: FontWeight.w700, color: Colors.white)),
            Text(sub,
                style: TextStyle(
                    fontSize: 11, color: Colors.white.withValues(alpha: 0.85))),
          ],
        ),
      ),
    );
  }

  Widget _buildSessionSummary(InkwellColors tokens) {
    final accuracy = _reviewedCount == 0
        ? 100
        : (((_goodCount + _easyCount) / _reviewedCount) * 100).round();

    return Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: Container(
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: tokens.bgSurface,
              borderRadius: BorderRadius.circular(24),
              border: Border.all(color: tokens.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.celebration_rounded,
                    size: 52, color: tokens.success),
                const SizedBox(height: 12),
                Text(
                  'Session Complete!',
                  style: TextStyle(
                    fontFamily: 'PlayfairDisplay',
                    fontSize: 24,
                    fontWeight: FontWeight.w600,
                    color: tokens.textPrimary,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Reviewed $_reviewedCount cards · $accuracy% recall accuracy',
                  style: TextStyle(color: tokens.textMuted),
                ),
                const SizedBox(height: 18),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.center,
                  children: [
                    Chip(label: Text('Again: $_againCount')),
                    Chip(label: Text('Hard: $_hardCount')),
                    Chip(label: Text('Good: $_goodCount')),
                    Chip(label: Text('Easy: $_easyCount')),
                  ],
                ),
                const SizedBox(height: 22),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton(
                        onPressed: _restartSession,
                        child: const Text('Study Again'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                            backgroundColor: tokens.accent),
                        onPressed: () => Navigator.pop(context),
                        child: const Text('Back to Note'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
