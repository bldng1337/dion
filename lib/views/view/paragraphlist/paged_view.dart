import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/settings/appsettings.dart';
import 'package:dionysos/data/source.dart';
import 'package:dionysos/data/text_replacement.dart';
import 'package:dionysos/service/extension.dart'
    show
        CustomUI_Image,
        MixedContent,
        MixedContent_Text,
        Paragraph,
        Paragraph_CustomUI,
        Paragraph_Mixed,
        Paragraph_Table,
        Paragraph_Text,
        Source_Paragraphlist;
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/observer.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/views/view/paragraphlist/pagination.dart';
import 'package:dionysos/views/view/paragraphlist/reader.dart';
import 'package:dionysos/views/view/paragraphlist/tts_controller.dart';
import 'package:dionysos/views/view/reader/paged_reader.dart';
import 'package:dionysos/views/view/reader/reader_margin.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_dispose_scope/flutter_dispose_scope.dart';

class PagedParagraphView extends StatefulWidget {
  final SourcePath source;
  final SourceSupplier supplier;
  final ReaderMode mode;
  final ReaderLanding? landing;
  final TtsController? tts;
  final bool mouseDrags;
  final void Function(int page, int count, int paragraph) onPageChanged;

  const PagedParagraphView({
    super.key,
    required this.source,
    required this.supplier,
    required this.mode,
    required this.onPageChanged,
    required this.mouseDrags,
    this.landing,
    this.tts,
  });

  @override
  State<PagedParagraphView> createState() => PagedParagraphViewState();
}

class PagedParagraphViewState extends State<PagedParagraphView>
    with StateDisposeScopeMixin {
  var _chapters = <EpisodePath, _ChapterLayout>{};

  var _viewKey = GlobalKey<PagedReaderViewState>();
  Size _size = Size.zero;
  EdgeInsets _padding = EdgeInsets.zero;

  late final int? _landing = widget.landing?.take(widget.source.episode);
  late PageAnchor _anchor = _savedAnchor();
  bool _opened = false;
  int? _narratedPage;

  PageAnchor _savedAnchor() {
    final progress = widget.source.episode.data.progress;
    final paragraph = int.tryParse(progress ?? '') ?? 0;
    return paragraph <= 0 ? chapterStart : (paragraph: paragraph, offset: 0);
  }

  @override
  void initState() {
    super.initState();
    final text = psettings.text;
    final entry = widget.source.episode.entry;
    Observer(
      () => safeSetState(_discardLayout),
      Listenable.merge([
        PaintingBinding.instance.systemFonts,
        psettings.font,
        psettings.title,
        psettings.margin.top,
        psettings.margin.bottom,
        psettings.replacements,
        if (entry is EntrySaved) entry.savedSettings.replacements,
        text.adaptivewidth,
        text.linewidth,
        text.linespacing,
        text.paragraphspacing,
        text.size,
        text.weight,
        text.bionic,
        text.bionicSettings.bionicWheight,
        text.bionicSettings.bionicSize,
        text.bionicSettings.letters,
      ]),
      callOnInit: false,
    ).disposedBy(scope);
    if (widget.tts case final tts?) {
      Observer(
        _followNarration,
        tts,
        callOnInit: false,
        callIndirectly: false,
      ).disposedBy(scope);
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _discardLayout();
  }

  void _discardLayout() {
    _chapters = {};
    _viewKey = GlobalKey();
    _narratedPage = null;
  }

  void turn(int delta) => _viewKey.currentState?.turn(delta);

  void _followNarration() {
    final tts = widget.tts!;
    final pages = _chapters[widget.source.episode]?.pages;
    final paragraph = tts.currentParagraphIndex;
    if (pages == null || paragraph < 0) return;
    if (tts.chapter != widget.source.episode) return;
    final page = pageAt(pages, (paragraph: paragraph, offset: tts.wordStart));
    if (page == _narratedPage) return;
    _narratedPage = page;
    _viewKey.currentState?.showPage(page);
  }

  int _initialPage(List<ParagraphPage> pages) {
    if (_opened) return pageAt(pages, _anchor);
    if (_landing case final landing?) return landing;
    final page = pageAt(pages, _anchor);
    final finished = widget.source.episode.data.finished;
    return finished && page == pages.length - 1 ? 0 : page;
  }

  void _onPageChanged(int page, int count) {
    final pages = _chapters[widget.source.episode]?.pages;
    if (pages == null || page >= pages.length) return;
    _opened = true;
    if (pageAt(pages, _anchor) != page) _anchor = pages[page].anchor;
    widget.onPageChanged(page, count, pages[page].paragraph);
  }

  Size get _contentSize => _padding.deflateSize(_size);

  TextSpan _textSpan(
    Iterable<MixedContent> contents,
    List<TextReplacement> rules,
  ) => TextSpan(
    style: DefaultTextStyle.of(context).style,
    children: [
      for (final content in contents)
        switch (wrapMixedContent(
          context,
          content is MixedContent_Text
              ? content.copyWith(
                  content: applyTextReplacements(content.content, rules),
                )
              : content,
          widget.source.episode.entry.extension,
          psettings.font.value.syncTextStyle,
          entry: widget.source.episode.entry,
        )) {
          WidgetSpan(:final child) => WidgetSpan(child: _fittedInline(child)),
          final span => span,
        },
    ],
  );

  Widget _fittedInline(Widget child) => ConstrainedBox(
    constraints: BoxConstraints(
      maxHeight:
          _contentSize.height / MediaQuery.textScalerOf(context).scale(1),
    ),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: _contentSize.width),
        child: child,
      ),
    ),
  );

  PageFragment _fragment(
    int index,
    Paragraph paragraph,
    List<TextReplacement> rules,
  ) {
    final anchor = (paragraph: index, offset: 0);
    return switch (paragraph) {
      Paragraph_CustomUI() ||
      Paragraph_Table() => BlockFragment(anchor, paragraph),
      Paragraph_Text(:final content, :final style) => TextFragment(
        anchor,
        _textSpan([MixedContent_Text(content: content, style: style)], rules),
      ),
      Paragraph_Mixed(:final content) => TextFragment(
        anchor,
        _textSpan(content, rules),
      ),
    };
  }

  _ChapterLayout _chapter(EpisodePath episode, List<Paragraph> paragraphs) =>
      _chapters.putIfAbsent(episode, () {
        final rules = effectiveReplacements(episode.entry);
        return _ChapterLayout([
          if (psettings.title.value) const TitleFragment(),
          for (final (index, paragraph) in paragraphs.indexed)
            _fragment(index, paragraph, rules),
        ]);
      });

  List<ParagraphPage> _paginate(_ChapterLayout chapter) {
    final painter = TextPainter(
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
    );
    try {
      return paginate(
        chapter.fragments,
        painter: painter,
        size: _contentSize,
        spacing: _paragraphSpacing,
        widgetSizes: chapter.widgetSizes,
      );
    } finally {
      painter.dispose();
    }
  }

  void _onWidgetSizes(
    EpisodePath episode,
    PageFragment fragment,
    List<PlaceholderDimensions> sizes,
  ) {
    final chapter = _chapters[episode];
    if (chapter == null || listEquals(chapter.widgetSizes[fragment], sizes)) {
      return;
    }
    chapter.widgetSizes[fragment] = sizes;
    if (chapter.pages == null) return;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => safeSetState(() => _repaginate(episode)),
    );
  }

  void _repaginate(EpisodePath episode) {
    final chapter = _chapters[episode];
    final previous = chapter?.pages;
    if (chapter == null || previous == null) return;
    final pages = chapter.pages = _paginate(chapter);
    if (episode != widget.source.episode) return;
    _narratedPage = null;
    final page = pageAt(pages, _anchor);
    if (page == pageAt(previous, _anchor)) {
      _onPageChanged(page, pages.length);
    } else {
      _viewKey = GlobalKey();
    }
  }

  double get _paragraphSpacing => psettings.text.paragraphspacing.value * 5;

  /// Null for other media, and until the widgets among the text of a
  /// neighbouring chapter have been measured.
  List<ParagraphPage>? _layoutOf(SourcePath path) {
    final source = path.source;
    if (source is! Source_Paragraphlist) return null;
    final chapter = _chapter(path.episode, source.paragraphs);
    if (!chapter.isMeasured) {
      WidgetsBinding.instance.addPostFrameCallback((_) => safeSetState());
      return null;
    }
    return chapter.pages ??= _paginate(chapter);
  }

  Widget _measurements() => Offstage(
    child: ExcludeFocus(
      child: SelectionContainer.disabled(
        child: OverflowBox(
          alignment: Alignment.topLeft,
          minWidth: 0,
          maxWidth: _contentSize.width,
          minHeight: 0,
          maxHeight: double.infinity,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (final MapEntry(key: episode, value: chapter)
                  in _chapters.entries)
                for (final fragment in chapter.fragmentsWithWidgets)
                  if (fragment is TextFragment)
                    _InlineSizeReporter(
                      key: ValueKey((episode, fragment)),
                      text: fragment.span,
                      textScaler: MediaQuery.textScalerOf(context),
                      onLayout: (sizes) =>
                          _onWidgetSizes(episode, fragment, sizes),
                    )
                  else
                    _BlockSizeReporter(
                      key: ValueKey((episode, fragment)),
                      onLayout: (sizes) =>
                          _onWidgetSizes(episode, fragment, sizes),
                      child: _fragmentView(episode, fragment),
                    ),
            ],
          ),
        ),
      ),
    ),
  );

  ReaderPages? _pages(SourcePath path) {
    final pages = _layoutOf(path);
    if (pages == null) return null;
    return (
      count: pages.length,
      builder: (context, page) =>
          Padding(padding: _padding, child: _page(path.episode, pages[page])),
    );
  }

  Widget _page(EpisodePath episode, ParagraphPage page) {
    final fragment = page.fragments.singleOrNull;
    final standalone = fragment != null && fragment is! TextFragment;
    return ClipRect(
      child: OverflowBox(
        alignment: standalone ? Alignment.center : Alignment.topCenter,
        minHeight: 0,
        maxHeight: double.infinity,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: _paragraphSpacing,
          children: [
            for (final fragment in page.fragments)
              _fragmentView(episode, fragment),
          ],
        ),
      ),
    );
  }

  Widget _fragmentView(EpisodePath episode, PageFragment fragment) =>
      switch (fragment) {
        TitleFragment() => _fittedBlock(EpisodeTitle(episode: episode)),
        TextFragment(:final anchor, :final span) => NarratedParagraph(
          tts: widget.tts,
          episode: episode,
          index: anchor.paragraph,
          child: Text.rich(span),
        ),
        BlockFragment(:final anchor, :final block) => NarratedParagraph(
          tts: widget.tts,
          episode: episode,
          index: anchor.paragraph,
          child: _fittedBlock(_block(episode, block)),
        ),
      };

  /// Images get an explicit width so that they are decoded at the size they are
  /// shown in: all of a chapter's images are in memory while it is open.
  Widget _block(EpisodePath episode, Paragraph block) {
    final sized = switch (block) {
      Paragraph_CustomUI(ui: final CustomUI_Image image)
          when image.width == null && image.height == null =>
        Paragraph.customUi(
          ui: image.copyWith(width: _contentSize.width.round()),
        ),
      _ => block,
    };
    return ReaderRenderParagraph(
      sized,
      episode.entry.extension,
      entry: episode.entry,
    ).makeParagraph(context, sized);
  }

  Widget _fittedBlock(Widget child) => ConstrainedBox(
    constraints: BoxConstraints(maxHeight: _contentSize.height),
    child: FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(width: _contentSize.width, child: child),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final side = readerSidePadding(context);
    final padding =
        psettings.margin.insets +
        EdgeInsets.fromLTRB(
          side,
          0,
          side,
          MediaQuery.paddingOf(context).bottom,
        );
    return LayoutBuilder(
      builder: (_, constraints) {
        if (constraints.biggest != _size || padding != _padding) {
          _size = constraints.biggest;
          _padding = padding;
          _discardLayout();
        }
        if (widget.source.source case Source_Paragraphlist(:final paragraphs)) {
          _chapter(widget.source.episode, paragraphs);
        }
        // Children are laid out in order, so the measurements are known by the
        // time the inner builder needs them. The key keeps that true for new
        // layouts, by not reusing children that could be laid out on their own.
        return Stack(
          key: ObjectKey(_chapters),
          fit: StackFit.expand,
          children: [
            _measurements(),
            LayoutBuilder(builder: (_, _) => _buildPages()),
          ],
        );
      },
    );
  }

  Widget _buildPages() => ReaderImageViewer(
    entry: widget.source.episode.entry,
    child: PagedReaderView(
      key: _viewKey,
      source: widget.source,
      supplier: widget.supplier,
      mode: widget.mode,
      landing: widget.landing,
      pages: _pages,
      initialPage: _initialPage(_layoutOf(widget.source)!),
      onPageChanged: _onPageChanged,
      mouseDrags: widget.mouseDrags,
    ),
  );
}

class _ChapterLayout {
  final List<PageFragment> fragments;
  final List<PageFragment> fragmentsWithWidgets;
  final widgetSizes = <PageFragment, List<PlaceholderDimensions>>{};
  List<ParagraphPage>? pages;

  _ChapterLayout(this.fragments)
    : fragmentsWithWidgets = [
        for (final fragment in fragments)
          if (fragment is! TextFragment || fragment.hasInlineWidgets) fragment,
      ];

  bool get isMeasured => widgetSizes.length == fragmentsWithWidgets.length;
}

PlaceholderDimensions _dimensions(Size size) =>
    PlaceholderDimensions(size: size, alignment: PlaceholderAlignment.bottom);

class _BlockSizeReporter extends SingleChildRenderObjectWidget {
  final ValueChanged<List<PlaceholderDimensions>> onLayout;

  const _BlockSizeReporter({
    super.key,
    required this.onLayout,
    required super.child,
  });

  @override
  RenderProxyBox createRenderObject(BuildContext context) =>
      _RenderBlockSizeReporter(onLayout);
}

class _RenderBlockSizeReporter extends RenderProxyBox {
  final ValueChanged<List<PlaceholderDimensions>> onLayout;

  _RenderBlockSizeReporter(this.onLayout);

  @override
  void performLayout() {
    super.performLayout();
    onLayout([_dimensions(size)]);
  }
}

/// Reports the sizes of the widgets embedded in its text.
class _InlineSizeReporter extends RichText {
  final ValueChanged<List<PlaceholderDimensions>> onLayout;

  _InlineSizeReporter({
    super.key,
    required super.text,
    required super.textScaler,
    required this.onLayout,
  });

  @override
  RenderParagraph createRenderObject(BuildContext context) =>
      _RenderInlineSizeReporter(
        text,
        textDirection: Directionality.of(context),
        textScaler: textScaler,
        locale: Localizations.maybeLocaleOf(context),
        onLayout: onLayout,
      );
}

class _RenderInlineSizeReporter extends RenderParagraph {
  final ValueChanged<List<PlaceholderDimensions>> onLayout;

  _RenderInlineSizeReporter(
    super.text, {
    required super.textDirection,
    required super.textScaler,
    required super.locale,
    required this.onLayout,
  });

  @override
  void performLayout() {
    super.performLayout();
    onLayout([
      for (var inline = firstChild; inline != null; inline = childAfter(inline))
        _dimensions(inline.size),
    ]);
  }
}

/// Highlights its paragraph while it is being read aloud.
class NarratedParagraph extends StatelessWidget {
  final TtsController? tts;
  final EpisodePath episode;
  final int index;
  final Widget child;

  const NarratedParagraph({
    super.key,
    required this.tts,
    required this.episode,
    required this.index,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final tts = this.tts;
    if (tts == null) return child;
    return ListenableBuilder(
      listenable: tts,
      child: child,
      builder: (context, child) {
        final active =
            tts.state != TtsState.stopped &&
            tts.chapter == episode &&
            index == tts.currentParagraphIndex;
        return DecoratedBox(
          decoration: BoxDecoration(
            color: active
                ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.10)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(DionRadius.sm),
          ),
          child: child,
        );
      },
    );
  }
}
