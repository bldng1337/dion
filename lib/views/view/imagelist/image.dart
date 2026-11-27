import 'package:dionysos/views/view/imagelist/simple_reader.dart';
import 'package:dionysos/views/view/view.dart';
import 'package:dionysos/views/view/wrapper.dart';
import 'package:flutter/widgets.dart';

class ImageListReader extends StatelessWidget {
  const ImageListReader({super.key});

  @override
  Widget build(BuildContext context) {
    return SourceWrapper(
      builder: (context, source) => SimpleImageListReader(
        // A new chapter needs fresh state (loading map, scroll offset, the
        // background audio of the previous chapter).
        key: ValueKey(source.episode),
        source: source,
        supplier: SourceSuplierData.of(context)!.supplier,
      ),
      source: SourceSuplierData.of(context)!.supplier,
    );
  }
}
