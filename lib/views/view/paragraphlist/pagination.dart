import 'package:dionysos/service/extension.dart' show Paragraph;
import 'package:flutter/painting.dart';

typedef PageAnchor = ({int paragraph, int offset});

const PageAnchor chapterStart = (paragraph: -1, offset: 0);

sealed class PageFragment {
  final PageAnchor anchor;
  const PageFragment(this.anchor);
}

class TitleFragment extends PageFragment {
  const TitleFragment() : super(chapterStart);
}

class TextFragment extends PageFragment {
  final TextSpan span;
  const TextFragment(super.anchor, this.span);

  bool get hasInlineWidgets =>
      !span.visitChildren((span) => span is! PlaceholderSpan);

  TextFragment slice(int start, int end) => TextFragment((
    paragraph: anchor.paragraph,
    offset: anchor.offset + start,
  ), sliceTextSpan(span, start, end));
}

class BlockFragment extends PageFragment {
  final Paragraph block;
  const BlockFragment(super.anchor, this.block);
}

class ParagraphPage {
  final List<PageFragment> fragments;
  const ParagraphPage(this.fragments);

  PageAnchor get anchor => fragments.firstOrNull?.anchor ?? chapterStart;

  int get paragraph {
    final starting = fragments.where((f) => f.anchor.offset == 0).firstOrNull;
    final index = starting?.anchor.paragraph ?? anchor.paragraph;
    return index < 0 ? 0 : index;
  }
}

int pageAt(List<ParagraphPage> pages, PageAnchor anchor) {
  final page = pages.lastIndexWhere((page) {
    final start = page.anchor;
    return start.paragraph < anchor.paragraph ||
        (start.paragraph == anchor.paragraph && start.offset <= anchor.offset);
  });
  return page < 0 ? 0 : page;
}

TextSpan sliceTextSpan(TextSpan span, int start, int end) {
  var position = 0;
  InlineSpan? slice(InlineSpan span) {
    if (span is! TextSpan) {
      final included = position >= start && position < end;
      position++;
      return included ? span : null;
    }
    final text = span.text ?? '';
    final from = (start - position).clamp(0, text.length);
    final to = (end - position).clamp(0, text.length);
    position += text.length;
    final children = [
      for (final child in span.children ?? const <InlineSpan>[]) ?slice(child),
    ];
    if (from == to && children.isEmpty) return null;
    return TextSpan(
      text: text.substring(from, to),
      style: span.style,
      children: children,
    );
  }

  return slice(span) as TextSpan? ?? const TextSpan();
}

List<ParagraphPage> paginate(
  Iterable<PageFragment> fragments, {
  required TextPainter painter,
  required Size size,
  required double spacing,
  Map<PageFragment, List<PlaceholderDimensions>> widgetSizes = const {},
}) {
  final pages = <ParagraphPage>[];
  var current = <PageFragment>[];
  var used = 0.0;

  void finishPage() {
    final blank = current.every(
      (fragment) =>
          fragment is TextFragment &&
          fragment.span.toPlainText().trim().isEmpty,
    );
    if (!blank) pages.add(ParagraphPage(current));
    current = [];
    used = 0;
  }

  void addText(TextFragment fragment) {
    painter
      ..text = fragment.span
      ..setPlaceholderDimensions(widgetSizes[fragment])
      ..layout(maxWidth: size.width);
    if (used + painter.height <= size.height) {
      current.add(fragment);
      used += painter.height + spacing;
      return;
    }
    final text = fragment.span.toPlainText();
    var sliceStart = 0;
    var lineStart = 0;
    for (final line in painter.computeLineMetrics()) {
      if (used > 0 && used + line.height > size.height) {
        if (lineStart > sliceStart) {
          final endsWithBreak = text[lineStart - 1] == '\n';
          current.add(
            fragment.slice(sliceStart, lineStart - (endsWithBreak ? 1 : 0)),
          );
        }
        finishPage();
        sliceStart = lineStart;
      }
      used += line.height;
      lineStart = _nextLineStart(painter, text, lineStart);
    }
    current.add(fragment.slice(sliceStart, text.length));
    used += spacing;
  }

  for (final fragment in fragments) {
    if (fragment is TextFragment) {
      addText(fragment);
    } else {
      final height = widgetSizes[fragment]!.single.size.height;
      if (used + height > size.height) finishPage();
      current.add(fragment);
      used += height + spacing;
    }
  }
  finishPage();
  return pages.isEmpty ? const [ParagraphPage([])] : pages;
}

int _nextLineStart(TextPainter painter, String text, int start) {
  final end = painter.getLineBoundary(TextPosition(offset: start)).end;
  final includesBreak = end > start && text[end - 1] == '\n';
  final beforeBreak = end < text.length && text[end] == '\n';
  return beforeBreak && !includesBreak ? end + 1 : end;
}
