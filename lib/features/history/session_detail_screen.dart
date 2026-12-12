import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../data/history_repository.dart';
import '../../domain/models.dart';
import 'date_format.dart';

class SessionDetailScreen extends StatefulWidget {
  const SessionDetailScreen({
    super.key,
    required this.history,
    required this.sessionId,
  });

  final HistoryRepository history;
  final int sessionId;

  @override
  State<SessionDetailScreen> createState() => _SessionDetailScreenState();
}

class _SessionDetailScreenState extends State<SessionDetailScreen> {
  Session? _session;
  List<ChatMessage>? _messages;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final session = await widget.history.getSession(widget.sessionId);
    final messages = await widget.history.messagesFor(widget.sessionId);
    if (!mounted) return;
    setState(() {
      _session = session;
      _messages = messages;
    });
  }

  @override
  Widget build(BuildContext context) {
    final messages = _messages;
    final s = _session;
    return Scaffold(
      appBar: AppBar(
        title: Text(s?.title ?? 'Session', overflow: TextOverflow.ellipsis),
        bottom: s == null
            ? null
            : PreferredSize(
                preferredSize: const Size.fromHeight(28),
                child: Padding(
                  padding: const EdgeInsets.only(
                    left: 16,
                    right: 16,
                    bottom: 8,
                  ),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Text(
                      s.placeName == null
                          ? formatDateTime(s.startedAt)
                          : '${formatDateTime(s.startedAt)} · ${s.placeName}',
                    ),
                  ),
                ),
              ),
      ),
      body: messages == null
          ? const Center(child: CircularProgressIndicator())
          : messages.isEmpty
          ? const Center(child: Text('No messages in this session.'))
          : ListView.builder(
              padding: const EdgeInsets.all(12),
              itemCount: messages.length,
              itemBuilder: (context, i) => _Bubble(message: messages[i]),
            ),
    );
  }
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.message});

  final ChatMessage message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isUser = message.role == MessageRole.user;
    return Align(
      alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: MediaQuery.sizeOf(context).width * 0.8,
        ),
        child: Container(
          margin: const EdgeInsets.symmetric(vertical: 4),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isUser
                ? scheme.primaryContainer
                : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(16),
          ),
          child: DefaultTextStyle.merge(
            style: TextStyle(
              color: isUser ? scheme.onPrimaryContainer : scheme.onSurface,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (message.imagePaths.isNotEmpty)
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final p in message.imagePaths) _Thumbnail(path: p),
                    ],
                  ),
                if (message.imagePaths.isNotEmpty && message.text.isNotEmpty)
                  const SizedBox(height: 8),
                if (message.text.isNotEmpty) Text(message.text),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

Widget _missingImage(BuildContext context, Object _, StackTrace? _) => Center(
  child: Icon(
    Icons.broken_image,
    semanticLabel: 'Image unavailable',
    color: Theme.of(context).colorScheme.onSurfaceVariant,
  ),
);

class _Thumbnail extends StatelessWidget {
  const _Thumbnail({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: 'Open image',
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => Navigator.of(
          context,
        ).push(MaterialPageRoute<void>(builder: (_) => _FullImage(path: path))),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: SizedBox.square(
            dimension: 96,
            child: Image.file(
              File(path),
              fit: BoxFit.cover,
              cacheWidth: 288,
              errorBuilder: _missingImage,
            ),
          ),
        ),
      ),
    );
  }
}

class _FullImage extends StatelessWidget {
  const _FullImage({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: InteractiveViewer(
        maxScale: 6,
        child: Center(
          child: Image.file(
            File(path),
            fit: BoxFit.contain,
            errorBuilder: _missingImage,
          ),
        ),
      ),
    );
  }
}
