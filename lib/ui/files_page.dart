import 'dart:async';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';

import '../app.dart';
import '../core/text.dart';
import '../player/engine.dart';
import '../podcasts/models.dart';
import 'episodes.dart';
import 'theme.dart';
import 'widgets.dart';

/// The user's own recordings on Pocket Casts.
class FilesPage extends StatefulWidget {
  const FilesPage({super.key});
  @override
  State<FilesPage> createState() => _FilesPageState();
}

class _FilesPageState extends State<FilesPage> {
  List<Episode>? _files;
  int _used = 0, _total = 0;
  String? _problem;
  bool _asked = false;

  /// Name and part of what is being sent.
  (String, double)? _sending;
  final _selection = Selection();

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_asked) return;
    _asked = true;
    unawaited(_load());
  }

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final (list, used, total) = await App.of(context).podcasts.pocketFiles();
      if (!mounted) return;
      setState(() {
        _files = list;
        _used = used;
        _total = total;
        _problem = null;
      });
    } catch (e) {
      if (mounted) setState(() => _problem = '$e');
    }
  }

  static const _kinds = {
    'mp3': 'audio/mpeg', 'm4a': 'audio/mp4', 'm4b': 'audio/mp4', //
    'aac': 'audio/aac', 'ogg': 'audio/ogg', 'opus': 'audio/ogg',
    'wav': 'audio/x-wav', 'flac': 'audio/flac', 'mp4': 'video/mp4',
    'm4v': 'video/mp4', 'mov': 'video/quicktime',
  };

  Future<void> _add() async {
    final f = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: _kinds.keys.toList(),
    );
    if (f == null || !mounted) return;
    final name = f.name.replaceFirst(RegExp(r'\.[^.]+$'), '');
    setState(() => _sending = (name, 0));
    final pocket = App.of(context).podcasts.pocketCasts;
    try {
      final size = await f.length() ?? (await f.readAsBytes()).length;
      await pocket.upload(
        id: newId(),
        title: name,
        mime: _kinds[f.extension?.toLowerCase()] ?? 'audio/mpeg',
        size: size,
        seconds: (await lengthOfAudio(f.uri)).round(),
        bytes: f.readAsByteStream(),
        onProgress: (p) {
          if (mounted) setState(() => _sending = (name, p));
        },
      );
      await _load();
    } catch (e) {
      if (mounted) say(context, '$e');
    }
    if (mounted) setState(() => _sending = null);
  }

  Future<void> _change(Future<void> Function() what) async {
    try {
      await what();
      await _load();
    } catch (e) {
      if (mounted) say(context, '$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = App.of(context), pods = app.podcasts;
    return ListenableBuilder(
      listenable: Listenable.merge([pods, app.downloads, _selection]),
      builder: (context, _) {
        final files = _files, c = context.colors;
        return LargePage(
          title: 'Files',
          onRefresh: _load,
          footer: _selection.on && files != null
              ? SelectionBar(_selection, files)
              : null,
          trailing: IconTap(
            CupertinoIcons.plus,
            label: 'Upload a file',
            onTap: _sending == null ? _add : null,
          ),
          slivers: [
            if (_total > 0)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
                  child: Text(
                    '${bytes(_used)} of ${bytes(_total)} on Pocket Casts',
                    style: context.note,
                  ),
                ),
              ),
            if (_sending case (final name, final part))
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Uploading $name, ${(part * 100).round()}%',
                        style: context.note,
                      ),
                      const SizedBox(height: 6),
                      Stack(
                        children: [
                          Container(height: 3, color: c.fill),
                          FractionallySizedBox(
                            widthFactor: part.clamp(0, 1),
                            child: Container(height: 3, color: c.ink),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            if (files == null)
              SliverToBoxAdapter(
                child: _problem == null
                    ? const Waiting()
                    : Empty('Not now', _problem!),
              )
            else if (files.isEmpty)
              SliverToBoxAdapter(
                child: Empty(
                  'Nothing here',
                  'Upload recordings of your own to hear them on all your '
                      'devices.',
                  action: 'Upload a File',
                  onAction: _add,
                ),
              )
            else
              EpisodeSliver(
                files,
                selection: _selection,
                menu: (e) => [
                  MenuItem('Rename…', () async {
                    final t = await ask(
                      context,
                      'Rename',
                      text: e.title,
                      hint: 'Name',
                    );
                    if (t == null || t.isEmpty) return;
                    await _change(() => pods.pocketCasts.renameFile(e.id, t));
                  }, icon: CupertinoIcons.pencil),
                  MenuItem(
                    'Delete from Pocket Casts…',
                    () async {
                      if (!await confirm(
                        context,
                        'Delete ${e.title}?',
                        'The file leaves Pocket Casts and all your devices.',
                        'Delete',
                      )) {
                        return;
                      }
                      pods.unqueue(e);
                      await pods.removeDownload(e);
                      await _change(() => pods.pocketCasts.deleteFile(e.id));
                    },
                    icon: CupertinoIcons.trash,
                    destructive: true,
                  ),
                ],
              ),
          ],
        );
      },
    );
  }
}
