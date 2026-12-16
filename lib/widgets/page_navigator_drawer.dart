import 'dart:typed_data';
import 'package:flutter/material.dart';

import '../models/notebook_models.dart';
import '../services/handwriting_ocr_service.dart';
import '../theme/inkwell_theme.dart';

class PageNavigatorDrawer extends StatefulWidget {
  final Notebook notebook;
  final int activePageIndex;
  final ValueChanged<int> onSelectPage;
  final VoidCallback onAddPage;
  final void Function(int index, {required bool after})? onInsertPage;
  final void Function(int oldIndex, int newIndex)? onReorderPage;
  final ValueChanged<int>? onChangeTemplate;
  final ValueChanged<int> onDuplicatePage;
  final ValueChanged<int> onDeletePage;

  const PageNavigatorDrawer({
    super.key,
    required this.notebook,
    required this.activePageIndex,
    required this.onSelectPage,
    required this.onAddPage,
    this.onInsertPage,
    this.onReorderPage,
    this.onChangeTemplate,
    required this.onDuplicatePage,
    required this.onDeletePage,
  });

  @override
  State<PageNavigatorDrawer> createState() => _PageNavigatorDrawerState();
}

class _PageNavigatorDrawerState extends State<PageNavigatorDrawer> {
  final Map<String, Uint8List?> _thumbnails = {};

  @override
  void initState() {
    super.initState();
    _generateThumbnails();
  }

  Future<void> _generateThumbnails() async {
    for (final page in widget.notebook.pages) {
      final png = await HandwritingOcrService.instance.renderPageThumbnail(page);
      if (mounted) {
        setState(() => _thumbnails[page.id] = png);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tokens = InkwellColors.of(context);
    final pages = widget.notebook.pages;
    return Drawer(
      width: 280,
      backgroundColor: tokens.bgSurface,
      child: SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 12, 10),
              child: Row(
                children: [
                  Icon(Icons.auto_stories_rounded,
                      size: 20, color: tokens.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.notebook.title,
                          style: TextStyle(
                            fontFamily: 'PlayfairDisplay',
                            fontWeight: FontWeight.w600,
                            fontSize: 16,
                            color: tokens.textPrimary,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${pages.length} ${pages.length == 1 ? 'page' : 'pages'} • Drag to reorder',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: tokens.textMuted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: tokens.border),
            Expanded(
              child: ReorderableListView.builder(
                padding: const EdgeInsets.all(12),
                itemCount: pages.length,
                buildDefaultDragHandles: false,
                onReorder: (oldIndex, newIndex) {
                  widget.onReorderPage?.call(oldIndex, newIndex);
                },
                footer: Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: OutlinedButton.icon(
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onAddPage();
                    },
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(44),
                      foregroundColor: tokens.accent,
                      side: BorderSide(
                          color: tokens.accent.withValues(alpha: 0.45)),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('New Page at End'),
                  ),
                ),
                itemBuilder: (context, index) {
                  final page = pages[index];
                  final isSelected = index == widget.activePageIndex;
                  final thumb = _thumbnails[page.id];
                  final hasPdf = page.backgroundImagePath != null &&
                      page.backgroundImagePath!.isNotEmpty;
                  final hasAnnotations = page.strokes.isNotEmpty ||
                      page.textBlocks.isNotEmpty ||
                      page.images.isNotEmpty ||
                      page.stickers.isNotEmpty;

                  return Container(
                    key: ValueKey('page_drawer_${page.id}'),
                    margin: const EdgeInsets.only(bottom: 10),
                    decoration: BoxDecoration(
                      color: isSelected ? tokens.accentSoft : tokens.bgApp,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isSelected ? tokens.accent : tokens.border,
                        width: isSelected ? 2 : 1,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: () {
                        Navigator.pop(context);
                        widget.onSelectPage(index);
                      },
                      child: Padding(
                        padding: const EdgeInsets.all(10),
                        child: Row(
                          children: [
                            ReorderableDragStartListener(
                              index: index,
                              child: Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: Icon(Icons.drag_indicator_rounded,
                                    size: 18, color: tokens.textMuted),
                              ),
                            ),
                            Stack(
                              children: [
                                Container(
                                  width: 58,
                                  height: 78,
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(color: tokens.border),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: thumb != null
                                      ? Image.memory(thumb, fit: BoxFit.cover)
                                      : Center(
                                          child: Icon(
                                            Icons.description_outlined,
                                            size: 20,
                                            color: tokens.textMuted,
                                          ),
                                        ),
                                ),
                                if (hasPdf && hasAnnotations)
                                  Positioned(
                                    right: 4,
                                    top: 4,
                                    child: Container(
                                      width: 8,
                                      height: 8,
                                      decoration: BoxDecoration(
                                        color: tokens.accent,
                                        shape: BoxShape.circle,
                                        border: Border.all(
                                            color: Colors.white, width: 1),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Text(
                                        'Page ${index + 1}',
                                        style: TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 14,
                                          color: tokens.textPrimary,
                                        ),
                                      ),
                                      if (hasPdf) ...[
                                        const SizedBox(width: 6),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 5, vertical: 1),
                                          decoration: BoxDecoration(
                                            color: tokens.accent
                                                .withValues(alpha: 0.14),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            'PDF',
                                            style: TextStyle(
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w700,
                                              color: tokens.accent,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '${page.strokes.length} strokes • ${page.paperConfig.style.label}',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: tokens.textMuted,
                                    ),
                                  ),
                                  if (page.searchableText.isNotEmpty) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      page.searchableText,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        color: tokens.accent,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                            PopupMenuButton<String>(
                              icon: Icon(Icons.more_horiz_rounded,
                                  size: 18, color: tokens.textMuted),
                              onSelected: (action) {
                                Navigator.pop(context);
                                switch (action) {
                                  case 'insert_before':
                                    widget.onInsertPage
                                        ?.call(index, after: false);
                                    break;
                                  case 'insert_after':
                                    widget.onInsertPage
                                        ?.call(index, after: true);
                                    break;
                                  case 'template':
                                    widget.onChangeTemplate?.call(index);
                                    break;
                                  case 'duplicate':
                                    widget.onDuplicatePage(index);
                                    break;
                                  case 'delete':
                                    widget.onDeletePage(index);
                                    break;
                                }
                              },
                              itemBuilder: (_) => [
                                const PopupMenuItem(
                                  value: 'insert_before',
                                  child: Text('Insert Page Before'),
                                ),
                                const PopupMenuItem(
                                  value: 'insert_after',
                                  child: Text('Insert Page After'),
                                ),
                                const PopupMenuItem(
                                  value: 'template',
                                  child: Text('Change Template…'),
                                ),
                                const PopupMenuItem(
                                  value: 'duplicate',
                                  child: Text('Duplicate Page'),
                                ),
                                if (pages.length > 1)
                                  PopupMenuItem(
                                    value: 'delete',
                                    child: Text(
                                      'Delete Page',
                                      style: TextStyle(color: tokens.danger),
                                    ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}
