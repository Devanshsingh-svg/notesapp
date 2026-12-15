import 'package:flutter/material.dart';

import '../models/notebook_models.dart';

class FlashcardsScreen extends StatefulWidget {
  final Notebook notebook;
  final Future<void> Function() onSave;

  const FlashcardsScreen({
    super.key,
    required this.notebook,
    required this.onSave,
  });

  @override
  State<FlashcardsScreen> createState() => _FlashcardsScreenState();
}

class _FlashcardsScreenState extends State<FlashcardsScreen> {
  int _index = 0;
  bool _showBack = false;

  List<FlashcardItem> get _cards => widget.notebook.flashcards;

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
          content: Text('Add typed/OCR notes on a page first to generate cards.'),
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
          front: 'Review: ${line.length > 32 ? '${line.substring(0, 32)}...' : line}',
          back: line,
        ));
      }
      added++;
    }
    setState(() {
      _showBack = false;
      if (_index >= _cards.length) _index = 0;
    });
    await widget.onSave();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Generated $added flashcard(s) from your notes')),
    );
  }

  Future<void> _rateCard(int boxDelta) async {
    if (_cards.isEmpty) return;
    final card = _cards[_index];
    card.box = (card.box + boxDelta).clamp(0, 3);
    card.lastReviewed = DateTime.now();
    await widget.onSave();
    setState(() {
      _showBack = false;
      _index = (_index + 1) % _cards.length;
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text('Flashcards • ${widget.notebook.title}'),
        actions: [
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
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.style_outlined, size: 64, color: scheme.primary),
                    const SizedBox(height: 16),
                    const Text(
                      'No flashcards in this notebook yet',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Create cards manually or auto-generate from your typed/OCR notes.',
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 20),
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      alignment: WrapAlignment.center,
                      children: [
                        FilledButton.icon(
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
            )
          : Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'Card ${_index + 1} of ${_cards.length}',
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                      Chip(
                        label: Text('Mastery Lv. ${_cards[_index].box}/3'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: GestureDetector(
                      onTap: () => setState(() => _showBack = !_showBack),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 220),
                        width: double.infinity,
                        padding: const EdgeInsets.all(28),
                        decoration: BoxDecoration(
                          color: _showBack
                              ? scheme.primaryContainer
                              : scheme.surfaceContainerHighest,
                          borderRadius: BorderRadius.circular(24),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              _showBack ? 'ANSWER' : 'QUESTION',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.4,
                                color: scheme.primary,
                              ),
                            ),
                            const SizedBox(height: 18),
                            Text(
                              _showBack
                                  ? _cards[_index].back
                                  : _cards[_index].front,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 24,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 24),
                            Text(
                              'Tap card to flip',
                              style: TextStyle(
                                fontSize: 12,
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 20),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      OutlinedButton.icon(
                        onPressed: () => _rateCard(-1),
                        icon: const Icon(Icons.replay_rounded),
                        label: const Text('Again'),
                      ),
                      FilledButton.tonalIcon(
                        onPressed: () => _rateCard(1),
                        icon: const Icon(Icons.thumb_up_outlined),
                        label: const Text('Good'),
                      ),
                      FilledButton.icon(
                        onPressed: () => _rateCard(2),
                        icon: const Icon(Icons.bolt_rounded),
                        label: const Text('Easy'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
    );
  }
}
