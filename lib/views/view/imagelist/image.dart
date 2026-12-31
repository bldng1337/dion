import 'package:dionysos/views/view/imagelist/simple_reader.dart';
import 'package:dionysos/views/view/reader/paged_reader.dart';
import 'package:dionysos/views/view/view.dart';
import 'package:dionysos/views/view/wrapper.dart';
import 'package:flutter/widgets.dart';

class ImageListReader extends StatefulWidget {
  const ImageListReader({super.key});

  @override
  State<ImageListReader> createState() => _ImageListReaderState();
}

class _ImageListReaderState extends State<ImageListReader> {
  final _landing = ReaderLanding();

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: psettings.mode,
      builder: (context, _) {
        final mode = psettings.mode.value;
        return SourceWrapper(
          builder: (context, source) => SimpleImageListReader(
            key: ValueKey((source.episode, mode)),
            source: source,
            supplier: SourceSuplierData.of(context)!.supplier,
            mode: mode,
            landing: _landing,
          ),
          source: SourceSuplierData.of(context)!.supplier,
        );
      },
    );
  }
}
