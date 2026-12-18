// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import '../layout/vertical_layout_coordinator.dart';
import '../painting/mgl_text_painter.dart';
import 'mgl_text.dart';
import 'writing_mode.dart';

/// Reading theme for [MglBookReader].
@immutable
class MglBookTheme {
  const MglBookTheme({
    required this.name,
    required this.backgroundColor,
    required this.textColor,
    required this.mutedColor,
    required this.accentColor,
    required this.surfaceColor,
  });

  final String name;
  final Color backgroundColor;
  final Color textColor;
  final Color mutedColor;
  final Color accentColor;
  final Color surfaceColor;

  static const MglBookTheme paper = MglBookTheme(
    name: 'Paper',
    backgroundColor: Color(0xFFFFFFFF),
    textColor: Color(0xFF111827),
    mutedColor: Color(0xFF6B7280),
    accentColor: Color(0xFF1D4ED8),
    surfaceColor: Color(0xFFF3F4F6),
  );

  static const MglBookTheme sepia = MglBookTheme(
    name: 'Sepia',
    backgroundColor: Color(0xFFFBF5E6),
    textColor: Color(0xFF3B2F1E),
    mutedColor: Color(0xFF7C6A52),
    accentColor: Color(0xFF9A3412),
    surfaceColor: Color(0xFFF3E8CE),
  );

  static const MglBookTheme dark = MglBookTheme(
    name: 'Night',
    backgroundColor: Color(0xFF111827),
    textColor: Color(0xFFE5E7EB),
    mutedColor: Color(0xFF9CA3AF),
    accentColor: Color(0xFF60A5FA),
    surfaceColor: Color(0xFF1F2937),
  );
}

/// Cover page specification rendered as page 0 of [MglBookReader].
@immutable
class MglBookCover {
  const MglBookCover({
    required this.title,
    this.subtitle,
    this.author,
    this.publisher,
    this.artworkBuilder,
    this.accentColor = const Color(0xFF1E3A8A),
  });

  final String title;
  final String? subtitle;
  final String? author;
  final String? publisher;

  /// Optional custom artwork widget (e.g. `Image.asset`, `Image.network`, or custom painting).
  final WidgetBuilder? artworkBuilder;
  final Color accentColor;
}

/// How an [MglBookImageBlock] is placed inside a vertical TB-LR book page.
enum MglBookImagePlacement {
  /// Occupies a full dedicated illustration page with optional vertical caption column.
  fullPage,

  /// Framed illustration card paired alongside an optional vertical Mongolian caption.
  framedCard,
}

/// A content block inside an [MglBookChapter].
sealed class MglBookBlock {
  const MglBookBlock();
}

/// Plain text block (paragraphs or headings) paginated via native Rust [MglPaginator].
@immutable
class MglBookTextBlock extends MglBookBlock {
  const MglBookTextBlock(
    this.text, {
    this.isHeading = false,
    this.styleOverride,
  });

  final String text;
  final bool isHeading;
  final TextStyle? styleOverride;
}

/// Rich inline block supporting `TextSpan` + inline image `WidgetSpan`s inside vertical columns.
@immutable
class MglBookRichBlock extends MglBookBlock {
  const MglBookRichBlock(this.span);

  final InlineSpan span;
}

/// Illustration block (cover-grade photo, diagram, or artwork) with optional vertical Mongolian caption.
@immutable
class MglBookImageBlock extends MglBookBlock {
  const MglBookImageBlock({
    required this.imageBuilder,
    this.caption,
    this.placement = MglBookImagePlacement.fullPage,
    this.aspectRatio,
  });

  final WidgetBuilder imageBuilder;
  final String? caption;
  final MglBookImagePlacement placement;
  final double? aspectRatio;
}

/// A chapter in an [MglBookDocument].
@immutable
class MglBookChapter {
  const MglBookChapter({
    required this.title,
    required this.blocks,
  });

  final String title;
  final List<MglBookBlock> blocks;
}

/// Top-level traditional Mongolian e-book model with optional cover and chapters.
@immutable
class MglBookDocument {
  const MglBookDocument({
    this.cover,
    required this.chapters,
  });

  final MglBookCover? cover;
  final List<MglBookChapter> chapters;
}

/// A single virtualized page produced by [MglBookPaginationEngine].
sealed class MglBookPage {
  const MglBookPage({
    required this.pageIndex,
    required this.chapterIndex,
    required this.chapterTitle,
  });

  final int pageIndex;
  final int chapterIndex;
  final String chapterTitle;
}

final class MglBookCoverPage extends MglBookPage {
  MglBookCoverPage({
    required super.pageIndex,
    required this.cover,
  }) : super(chapterIndex: -1, chapterTitle: cover.title);

  final MglBookCover cover;
}

final class MglBookTextPage extends MglBookPage {
  const MglBookTextPage({
    required super.pageIndex,
    required super.chapterIndex,
    required super.chapterTitle,
    required this.sourceText,
    required this.slice,
    required this.isHeading,
    this.styleOverride,
  });

  final String sourceText;
  final MglPageSlice slice;
  final bool isHeading;
  final TextStyle? styleOverride;

  String get pageText => sourceText.substring(slice.utf16Start, slice.utf16End);
}

final class MglBookRichPage extends MglBookPage {
  const MglBookRichPage({
    required super.pageIndex,
    required super.chapterIndex,
    required super.chapterTitle,
    required this.span,
  });

  final InlineSpan span;
}

final class MglBookImagePage extends MglBookPage {
  const MglBookImagePage({
    required super.pageIndex,
    required super.chapterIndex,
    required super.chapterTitle,
    required this.block,
  });

  final MglBookImageBlock block;
}

/// Paginated book snapshot with instant chapter-to-page lookup.
@immutable
class MglPaginatedBook {
  const MglPaginatedBook({
    required this.pages,
    required this.chapterStartPages,
  });

  final List<MglBookPage> pages;
  final Map<int, int> chapterStartPages;
}

/// Stateless pagination engine that turns an [MglBookDocument] into virtualized [MglBookPage]s.
final class MglBookPaginationEngine {
  MglBookPaginationEngine._();

  static MglPaginatedBook paginate({
    required MglBookDocument document,
    required Size pageContentSize,
    required TextStyle baseStyle,
    double lineHeightFactor = 1.35,
    double columnSpacing = 6.0,
    double paragraphSpacing = 12.0,
  }) {
    final pages = <MglBookPage>[];
    final chapterStartPages = <int, int>{};

    if (document.cover != null) {
      pages.add(MglBookCoverPage(pageIndex: 0, cover: document.cover!));
    }

    final safeWidth = pageContentSize.width.clamp(60.0, double.infinity);
    final safeHeight = pageContentSize.height.clamp(80.0, double.infinity);

    for (var ci = 0; ci < document.chapters.length; ci++) {
      final chapter = document.chapters[ci];
      chapterStartPages[ci] = pages.length;

      for (final block in chapter.blocks) {
        switch (block) {
          case MglBookTextBlock():
            if (block.text.isEmpty) continue;
            final style = block.styleOverride != null
                ? baseStyle.merge(block.styleOverride)
                : (block.isHeading
                    ? baseStyle.copyWith(
                        fontSize: (baseStyle.fontSize ?? 20.0) * 1.35,
                        fontWeight: FontWeight.w700,
                      )
                    : baseStyle);
            final slices = MglPaginator.paginate(
              text: block.text,
              style: style,
              pageWidth: safeWidth,
              pageHeight: safeHeight,
              lineHeightFactor: lineHeightFactor,
              columnSpacing: columnSpacing,
              paragraphSpacing: paragraphSpacing,
            );
            for (final slice in slices) {
              pages.add(
                MglBookTextPage(
                  pageIndex: pages.length,
                  chapterIndex: ci,
                  chapterTitle: chapter.title,
                  sourceText: block.text,
                  slice: slice,
                  isHeading: block.isHeading,
                  styleOverride: style,
                ),
              );
            }
          case MglBookRichBlock():
            pages.add(
              MglBookRichPage(
                pageIndex: pages.length,
                chapterIndex: ci,
                chapterTitle: chapter.title,
                span: block.span,
              ),
            );
          case MglBookImageBlock():
            pages.add(
              MglBookImagePage(
                pageIndex: pages.length,
                chapterIndex: ci,
                chapterTitle: chapter.title,
                block: block,
              ),
            );
        }
      }
    }

    return MglPaginatedBook(
      pages: pages,
      chapterStartPages: chapterStartPages,
    );
  }
}

/// Virtualized traditional Mongolian TB-LR e-book reader supporting cover pages,
/// full-page & framed illustrations with vertical captions, inline `WidgetSpan` images,
/// chapter TOC navigation, themes, and live font-size scaling.
class MglBookReader extends StatefulWidget {
  const MglBookReader({
    super.key,
    required this.document,
    required this.fontFamily,
    this.initialFontSize = 20.0,
    this.initialTheme = MglBookTheme.paper,
    this.lineHeightFactor = 1.35,
    this.columnSpacing = 6.0,
    this.paragraphSpacing = 12.0,
    this.pagePadding = const EdgeInsets.symmetric(horizontal: 20, vertical: 20),
    this.showControls = true,
    this.onPageChanged,
  });

  final MglBookDocument document;
  final String fontFamily;
  final double initialFontSize;
  final MglBookTheme initialTheme;
  final double lineHeightFactor;
  final double columnSpacing;
  final double paragraphSpacing;
  final EdgeInsets pagePadding;
  final bool showControls;
  final ValueChanged<int>? onPageChanged;

  @override
  State<MglBookReader> createState() => _MglBookReaderState();
}

class _MglBookReaderState extends State<MglBookReader> {
  late final PageController _pageController;
  late double _fontSize;
  late MglBookTheme _theme;
  int _currentPage = 0;

  Size? _lastContentSize;
  double? _lastFontSize;
  MglBookDocument? _lastDocument;
  MglPaginatedBook? _cachedBook;

  @override
  void initState() {
    super.initState();
    _pageController = PageController();
    _fontSize = widget.initialFontSize;
    _theme = widget.initialTheme;
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  MglPaginatedBook _ensurePaginated(Size contentSize) {
    final sameSize = _lastContentSize != null &&
        (_lastContentSize!.width - contentSize.width).abs() < 1.0 &&
        (_lastContentSize!.height - contentSize.height).abs() < 1.0;
    if (_cachedBook != null &&
        sameSize &&
        _lastFontSize == _fontSize &&
        identical(_lastDocument, widget.document)) {
      return _cachedBook!;
    }

    final baseStyle = TextStyle(
      fontFamily: widget.fontFamily,
      fontSize: _fontSize,
      color: _theme.textColor,
    );
    final paginated = MglBookPaginationEngine.paginate(
      document: widget.document,
      pageContentSize: contentSize,
      baseStyle: baseStyle,
      lineHeightFactor: widget.lineHeightFactor,
      columnSpacing: widget.columnSpacing,
      paragraphSpacing: widget.paragraphSpacing,
    );
    _lastContentSize = contentSize;
    _lastFontSize = _fontSize;
    _lastDocument = widget.document;
    _cachedBook = paginated;
    return paginated;
  }

  void _jumpToPage(int index, int total) {
    if (total <= 0) return;
    final clamped = index.clamp(0, total - 1);
    if (_pageController.hasClients) {
      _pageController.animateToPage(
        clamped,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
    setState(() => _currentPage = clamped);
    widget.onPageChanged?.call(clamped);
  }

  void _openTocSheet(MglPaginatedBook book) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: _theme.surfaceColor,
      builder: (ctx) {
        return SafeArea(
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.all(16),
            children: [
              if (widget.document.cover != null)
                ListTile(
                  leading: Icon(Icons.book_outlined, color: _theme.accentColor),
                  title: Text(
                    'Cover · ${widget.document.cover!.title}',
                    style: TextStyle(color: _theme.textColor),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text('1', style: TextStyle(color: _theme.mutedColor)),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _jumpToPage(0, book.pages.length);
                  },
                ),
              for (var ci = 0; ci < widget.document.chapters.length; ci++)
                ListTile(
                  leading: Icon(Icons.menu_book_outlined, color: _theme.accentColor),
                  title: Text(
                    widget.document.chapters[ci].title,
                    style: TextStyle(color: _theme.textColor),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: Text(
                    '${(book.chapterStartPages[ci] ?? 0) + 1}',
                    style: TextStyle(color: _theme.mutedColor),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _jumpToPage(book.chapterStartPages[ci] ?? 0, book.pages.length);
                  },
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildPage(MglBookPage page, Size contentSize) {
    switch (page) {
      case MglBookCoverPage():
        return _MglCoverPageView(
          cover: page.cover,
          fontFamily: widget.fontFamily,
          theme: _theme,
        );
      case MglBookTextPage():
        final style = (page.styleOverride ??
                TextStyle(
                  fontFamily: widget.fontFamily,
                  fontSize: _fontSize,
                ))
            .copyWith(color: _theme.textColor);
        return Padding(
          padding: widget.pagePadding,
          child: CustomPaint(
            size: contentSize,
            painter: _MglBookTextSlicePainter(
              text: page.pageText,
              style: style,
              maxHeight: contentSize.height,
              lineHeightFactor: widget.lineHeightFactor,
              columnSpacing: widget.columnSpacing,
              paragraphSpacing: widget.paragraphSpacing,
            ),
          ),
        );
      case MglBookRichPage():
        return Padding(
          padding: widget.pagePadding,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: MglText.rich(
              page.span,
              writingMode: WritingMode.verticalLr,
              style: TextStyle(
                fontFamily: widget.fontFamily,
                fontSize: _fontSize,
                color: _theme.textColor,
              ),
              lineHeightFactor: widget.lineHeightFactor,
              columnSpacing: widget.columnSpacing,
              paragraphSpacing: widget.paragraphSpacing,
            ),
          ),
        );
      case MglBookImagePage():
        return _MglImagePageView(
          block: page.block,
          fontFamily: widget.fontFamily,
          fontSize: (_fontSize * 0.85).clamp(14.0, 24.0),
          theme: _theme,
          padding: widget.pagePadding,
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: _theme.backgroundColor,
      child: Column(
        children: [
          Expanded(
            child: LayoutBuilder(
              builder: (context, constraints) {
                final contentSize = Size(
                  (constraints.maxWidth - widget.pagePadding.horizontal).clamp(60.0, double.infinity),
                  (constraints.maxHeight - widget.pagePadding.vertical).clamp(80.0, double.infinity),
                );
                final book = _ensurePaginated(contentSize);
                final total = book.pages.length;
                final safePage = total > 0 ? _currentPage.clamp(0, total - 1) : 0;

                return Column(
                  children: [
                    if (widget.showControls)
                      _buildTopBar(book, safePage, total),
                    Expanded(
                      child: total == 0
                          ? const SizedBox.shrink()
                          : PageView.builder(
                              controller: _pageController,
                              itemCount: total,
                              onPageChanged: (idx) {
                                setState(() => _currentPage = idx);
                                widget.onPageChanged?.call(idx);
                              },
                              itemBuilder: (context, idx) =>
                                  _buildPage(book.pages[idx], contentSize),
                            ),
                    ),
                    if (widget.showControls)
                      _buildBottomBar(safePage, total),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar(MglPaginatedBook book, int pageIndex, int total) {
    final themes = [MglBookTheme.paper, MglBookTheme.sepia, MglBookTheme.dark];
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: _theme.surfaceColor,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Table of Contents',
            icon: Icon(Icons.list, color: _theme.textColor, size: 20),
            onPressed: () => _openTocSheet(book),
          ),
          Text(
            '${pageIndex + 1} / $total',
            style: TextStyle(
              color: _theme.mutedColor,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const Spacer(),
          IconButton(
            tooltip: 'Decrease font size',
            icon: Icon(Icons.text_decrease, color: _theme.textColor, size: 18),
            onPressed: _fontSize > 14
                ? () => setState(() => _fontSize = (_fontSize - 2).clamp(14, 34))
                : null,
          ),
          IconButton(
            tooltip: 'Increase font size',
            icon: Icon(Icons.text_increase, color: _theme.textColor, size: 18),
            onPressed: _fontSize < 34
                ? () => setState(() => _fontSize = (_fontSize + 2).clamp(14, 34))
                : null,
          ),
          for (final t in themes)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: GestureDetector(
                onTap: () => setState(() => _theme = t),
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: t.backgroundColor,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _theme.name == t.name ? _theme.accentColor : _theme.mutedColor,
                      width: _theme.name == t.name ? 2.5 : 1,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBottomBar(int pageIndex, int total) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      color: _theme.surfaceColor,
      child: Row(
        children: [
          IconButton(
            tooltip: 'Previous page',
            icon: Icon(Icons.chevron_left, color: _theme.textColor),
            onPressed: pageIndex > 0 ? () => _jumpToPage(pageIndex - 1, total) : null,
          ),
          Expanded(
            child: total > 1
                ? Slider(
                    value: pageIndex.toDouble(),
                    min: 0,
                    max: (total - 1).toDouble(),
                    activeColor: _theme.accentColor,
                    onChanged: (v) => _jumpToPage(v.round(), total),
                  )
                : const SizedBox.shrink(),
          ),
          IconButton(
            tooltip: 'Next page',
            icon: Icon(Icons.chevron_right, color: _theme.textColor),
            onPressed: pageIndex + 1 < total ? () => _jumpToPage(pageIndex + 1, total) : null,
          ),
        ],
      ),
    );
  }
}

class _MglCoverPageView extends StatelessWidget {
  const _MglCoverPageView({
    required this.cover,
    required this.fontFamily,
    required this.theme,
  });

  final MglBookCover cover;
  final String fontFamily;
  final MglBookTheme theme;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (cover.artworkBuilder != null)
              cover.artworkBuilder!(context)
            else
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      cover.accentColor,
                      cover.accentColor.withAlpha(204),
                    ],
                  ),
                ),
              ),
            DecoratedBox(
              decoration: BoxDecoration(
                color: Colors.black.withAlpha(72),
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(28),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MglText(
                    cover.title,
                    writingMode: WritingMode.verticalLr,
                    style: TextStyle(
                      fontFamily: fontFamily,
                      fontSize: 34,
                      fontWeight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  if (cover.subtitle != null) ...[
                    const SizedBox(width: 16),
                    MglText(
                      cover.subtitle!,
                      writingMode: WritingMode.verticalLr,
                      style: TextStyle(
                        fontFamily: fontFamily,
                        fontSize: 20,
                        color: Colors.white.withAlpha(224),
                      ),
                    ),
                  ],
                  const Spacer(),
                  Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (cover.author != null)
                        MglText(
                          cover.author!,
                          writingMode: WritingMode.verticalLr,
                          style: TextStyle(
                            fontFamily: fontFamily,
                            fontSize: 18,
                            color: Colors.white.withAlpha(235),
                          ),
                        ),
                      if (cover.publisher != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          cover.publisher!,
                          style: TextStyle(
                            fontSize: 12,
                            color: Colors.white.withAlpha(190),
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MglImagePageView extends StatelessWidget {
  const _MglImagePageView({
    required this.block,
    required this.fontFamily,
    required this.fontSize,
    required this.theme,
    required this.padding,
  });

  final MglBookImageBlock block;
  final String fontFamily;
  final double fontSize;
  final MglBookTheme theme;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final imageWidget = ClipRRect(
      borderRadius: BorderRadius.circular(block.placement == MglBookImagePlacement.fullPage ? 12 : 10),
      child: block.aspectRatio != null
          ? AspectRatio(
              aspectRatio: block.aspectRatio!,
              child: block.imageBuilder(context),
            )
          : block.imageBuilder(context),
    );

    return Padding(
      padding: padding,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: Center(child: imageWidget),
          ),
          if (block.caption != null && block.caption!.isNotEmpty) ...[
            const SizedBox(width: 14),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              decoration: BoxDecoration(
                color: theme.surfaceColor,
                borderRadius: BorderRadius.circular(8),
              ),
              child: MglText(
                block.caption!,
                writingMode: WritingMode.verticalLr,
                style: TextStyle(
                  fontFamily: fontFamily,
                  fontSize: fontSize,
                  color: theme.mutedColor,
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _MglBookTextSlicePainter extends CustomPainter {
  _MglBookTextSlicePainter({
    required this.text,
    required this.style,
    required this.maxHeight,
    required this.lineHeightFactor,
    required this.columnSpacing,
    required this.paragraphSpacing,
  });

  final String text;
  final TextStyle style;
  final double maxHeight;
  final double lineHeightFactor;
  final double columnSpacing;
  final double paragraphSpacing;

  @override
  void paint(Canvas canvas, Size size) {
    final painter = MglTextPainter(
      text: TextSpan(text: text, style: style),
      lineHeightFactor: lineHeightFactor,
      columnSpacing: columnSpacing,
      paragraphSpacing: paragraphSpacing,
    )..layout(maxHeight: maxHeight);
    painter.paint(canvas, Offset.zero);
    painter.dispose();
  }

  @override
  bool shouldRepaint(covariant _MglBookTextSlicePainter oldDelegate) {
    return oldDelegate.text != text ||
        oldDelegate.style != style ||
        oldDelegate.maxHeight != maxHeight ||
        oldDelegate.lineHeightFactor != lineHeightFactor ||
        oldDelegate.columnSpacing != columnSpacing ||
        oldDelegate.paragraphSpacing != paragraphSpacing;
  }
}
