import 'package:dionysos/data/entry/entry_saved.dart';
import 'package:dionysos/data/source.dart';
import 'package:dionysos/utils/design_tokens.dart';
import 'package:dionysos/utils/safe_set_state.dart';
import 'package:dionysos/views/note/wiki_link.dart';
import 'package:dionysos/widgets/buttons/textbutton.dart';
import 'package:dionysos/widgets/note_markdown.dart';
import 'package:flutter/material.dart';

class ReaderNotes extends StatefulWidget {
  final EpisodePath episode;
  final Future<void> Function() onEdit;

  const ReaderNotes({super.key, required this.episode, required this.onEdit});

  @override
  State<ReaderNotes> createState() => _ReaderNotesState();
}

class _ReaderNotesState extends State<ReaderNotes> {
  @override
  Widget build(BuildContext context) {
    final entry = widget.episode.entry;
    final note = widget.episode.data.note;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          child: note == null || entry is! EntrySaved
              ? Center(
                  child: Text(
                    'No note for this chapter',
                    style: DionTypography.bodyMedium(context.textTertiary),
                  ),
                )
              : NoteMarkdown(
                  data: note,
                  padding: const EdgeInsets.all(DionSpacing.lg),
                  onWikiLink: (target) => openWikiLink(context, entry, target),
                ),
        ),
        Padding(
          padding: const EdgeInsets.all(DionSpacing.sm),
          child: DionTextbutton(
            onPressed: () async {
              await widget.onEdit();
              safeSetState();
            },
            child: Text(note == null ? 'Write a note' : 'Edit note'),
          ),
        ),
      ],
    );
  }
}
