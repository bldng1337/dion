import 'package:dionysos/data/font.dart';
import 'package:dionysos/utils/async.dart';
import 'package:flutter/widgets.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:system_fonts/system_fonts.dart';

/// A fresh future on every build would make the FutureBuilder show the
/// loading state again on each rebuild.
final _systemFontLoads = <String, Future<String?>>{};

Future<String?> _loadSystemFont(String name) {
  return _systemFontLoads.putIfAbsent(
    name,
    () => SystemFonts().loadFont(name).catchError((Object e, StackTrace s) {
      _systemFontLoads.remove(name);
      Error.throwWithStackTrace(e, s);
    }),
  );
}

class DionFontText extends StatelessWidget {
  final String text;
  final Font font;
  final FontType? only;
  final TextStyle? style;

  const DionFontText({
    super.key,
    required this.text,
    required this.font,
    this.only,
    this.style,
  });

  @override
  Widget build(BuildContext context) {
    if (only != null && only != font.type) {
      return Text(text, style: style);
    }
    switch (font.type) {
      case FontType.system:
        return LoadingBuilder(
          future: _loadSystemFont(font.name),
          builder: (context, loadedFont) {
            return Text(
              text,
              style:
                  style?.copyWith(fontFamily: loadedFont) ??
                  TextStyle(fontFamily: loadedFont),
            );
          },
        );
      case FontType.google:
        return Text(text, style: GoogleFonts.getFont(font.name).merge(style));
    }
  }
}
