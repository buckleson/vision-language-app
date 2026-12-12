import 'package:flutter/semantics.dart';
import 'package:material_ui/material_ui.dart';

import '../../data/history_repository.dart';
import '../../domain/models.dart';
import 'date_format.dart';
import 'session_detail_screen.dart';

class HistoryScreen extends StatefulWidget {
  const HistoryScreen({super.key, required this.history});

  final HistoryRepository history;

  @override
  State<HistoryScreen> createState() => _HistoryScreenState();
}

class _HistoryScreenState extends State<HistoryScreen> {
  List<Session>? _sessions;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final list = await widget.history.listSessions();
    if (mounted) setState(() => _sessions = list);
  }

  Future<bool> _confirm(Session s) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete this session?'),
        content: Text('"${s.title}" and its messages will be removed.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    return ok ?? false;
  }

  Future<void> _delete(Session s) async {
    await widget.history.deleteSession(s.id!);
    if (mounted) setState(() => _sessions!.removeWhere((x) => x.id == s.id));
  }

  Future<void> _longPressDelete(Session s) async {
    if (await _confirm(s)) await _delete(s);
  }

  @override
  Widget build(BuildContext context) {
    final sessions = _sessions;
    return Scaffold(
      appBar: AppBar(title: const Text('History')),
      body: sessions == null
          ? const Center(child: CircularProgressIndicator())
          : sessions.isEmpty
          ? const _EmptyState()
          : ListView.builder(
              itemCount: sessions.length,
              itemBuilder: (context, i) => _tile(context, sessions[i]),
            ),
    );
  }

  Widget _tile(BuildContext context, Session s) {
    final place = s.placeName;
    final when = formatDateTime(s.startedAt);
    return Dismissible(
      key: ValueKey(s.id),
      direction: DismissDirection.endToStart,
      confirmDismiss: (_) => _confirm(s),
      onDismissed: (_) => _delete(s),
      background: Container(
        color: Theme.of(context).colorScheme.errorContainer,
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Icon(
          Icons.delete,
          color: Theme.of(context).colorScheme.onErrorContainer,
        ),
      ),
      child: Semantics(
        customSemanticsActions: {
          const CustomSemanticsAction(label: 'Delete'): () =>
              _longPressDelete(s),
        },
        child: ListTile(
          title: Text(s.title, maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(place == null ? when : '$when · $place'),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => SessionDetailScreen(
                history: widget.history,
                sessionId: s.id!,
              ),
            ),
          ),
          onLongPress: () => _longPressDelete(s),
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.history,
              size: 64,
              color: theme.colorScheme.onSurfaceVariant,
            ),
            const SizedBox(height: 16),
            Text('No sessions yet', style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              'Start a live session and your conversations will show up here.',
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyMedium,
            ),
          ],
        ),
      ),
    );
  }
}
