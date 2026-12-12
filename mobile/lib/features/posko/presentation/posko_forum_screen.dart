import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/network/api_client.dart';
import '../../../core/app_data.dart';
import '../../../core/utils/error_text.dart';
import '../../../core/utils/format.dart';
import '../../../core/utils/needs.dart';
import '../../../core/models/models.dart';
import '../data/forum_service.dart';
import '../../../core/strings/app_strings.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/motion/motion.dart';
import '../../../core/platform/maps_launcher.dart';
import 'forum_members_sheet.dart';
import 'posko_info_sheet.dart';

class PoskoForumScreen extends StatefulWidget {
  const PoskoForumScreen({
    super.key,
    required this.forumId,
    required this.title,
    this.subtitle = '',
    this.needs = '',
    this.closed = false,
  });

  final bool closed;
  final String forumId;
  final String title;
  final String subtitle;
  final String needs;

  @override
  State<PoskoForumScreen> createState() => _PoskoForumScreenState();
}

class _Entry {
  _Entry.sent(ForumMessage m)
    : id = m.id,
      clientId = null,
      name = m.name,
      tag = m.tag,
      text = m.text,
      createdAt = m.createdAt,
      replyTo = m.replyTo,
      failed = false;

  _Entry.pending({
    required this.clientId,
    required this.name,
    required this.text,
    required this.tag,
    this.replyTo,
  }) : id = 0,
       createdAt = DateTime.now().millisecondsSinceEpoch ~/ 1000,
       failed = false;

  final int id;
  final String? clientId;
  String name;
  final String tag;
  final String text;
  final int createdAt;
  ForumQuote? replyTo;
  bool failed;

  bool get pending => id == 0;
}

class _PoskoForumScreenState extends State<PoskoForumScreen> {
  static const _nameKey = 'profile.display_name';

  final _controller = TextEditingController();
  final _scroll = ScrollController();
  final List<_Entry> _entries = [];
  final Set<int> _seen = {};
  StreamSubscription<ForumEvent>? _sub;
  bool _loading = true;
  bool _loadFailed = false;
  bool _closed = false;
  bool _sending = false;
  bool _nearBottom = true;
  int _lastId = 0;
  String _name = '';
  String _myTag = '';
  Map<String, ForumMember> _points = const {};
  DateTime _pointsAt = DateTime(0);
  ForumQuote? _replyTo;
  late String _needs =
      _data.poskoForums
          .where((f) => f.id == widget.forumId)
          .firstOrNull
          ?.needs ??
      widget.needs;

  AppData get _data => AppData.instance;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_onScroll);
    _closed = widget.closed;
    _name = _data.store.getString(_nameKey) ?? '';
    _myTag = _data.identity.deviceId.substring(0, 4).toUpperCase();
    unawaited(_load());
  }

  @override
  void dispose() {
    _sub?.cancel();
    _controller.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scroll.hasClients) return;
    _nearBottom = _scroll.position.maxScrollExtent - _scroll.offset < 120;
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _loadFailed = false;
    });
    unawaited(_loadPoints());
    try {
      var after = 0;
      while (true) {
        final page = await _data.forums.messages(
          widget.forumId,
          after: after,
          limit: 100,
        );
        for (final m in page.items) {
          _add(m);
          if (m.id > after) after = m.id;
        }
        if (!page.more || page.items.isEmpty) break;
      }
      _lastId = after;
      for (final item in _data.forums.outbox) {
        if (item['forum_id'] == widget.forumId) {
          _entries.add(
            _Entry.pending(
              clientId: '${item['client_id']}',
              name: '${item['display_name']}',
              text: '${item['text']}',
              tag: _myTag,
              replyTo: item['reply_to'] == null
                  ? null
                  : ForumQuote(
                      id: (item['reply_to'] as num).toInt(),
                      name: '${item['reply_name']}',
                      text: '${item['reply_text']}',
                    ),
            ),
          );
        }
      }
      if (!mounted) return;
      setState(() => _loading = false);
      _scrollToEnd(jump: true);
      _watch();
    } catch (e) {
      if (e is ApiException && e.code == 'forum_closed') _closed = true;
      if (!mounted) return;
      setState(() {
        _loading = false;
        _loadFailed = true;
      });
    }
  }

  void _add(ForumMessage m) {
    if (!_seen.add(m.id)) return;
    _entries.removeWhere(
      (e) => e.pending && e.text == m.text && m.tag == _myTag,
    );
    _entries.add(_Entry.sent(m));
  }

  void _applyName(String name, Set<int> ids, {bool mine = false}) {
    ForumQuote? renamed(ForumQuote? quote) =>
        quote != null && ids.contains(quote.id)
        ? ForumQuote(id: quote.id, name: name, text: quote.text)
        : quote;
    for (final e in _entries) {
      if (ids.contains(e.id) || (mine && e.tag == _myTag)) e.name = name;
      e.replyTo = renamed(e.replyTo);
    }
    _replyTo = renamed(_replyTo);
  }

  void _watch() {
    _sub?.cancel();
    _sub = _data.forums.watch(widget.forumId, after: _lastId).listen((event) {
      if (!mounted) return;
      switch (event.type) {
        case ForumEventType.message:
          final m = event.message;
          if (m == null) return;
          if (m.id > _lastId) _lastId = m.id;
          setState(() => _add(m));
          if (_nearBottom || m.tag == _myTag) _scrollToEnd();
          if (DateTime.now().difference(_pointsAt).inSeconds >= 60) {
            unawaited(_loadPoints());
          }
        case ForumEventType.ready:
          break;
        case ForumEventType.renamed:
          setState(() => _applyName(event.name, event.ids));
        case ForumEventType.closed:
          setState(() => _closed = true);
      }
    }, onError: (Object e) => debugPrint('forum stream: $e'));
  }

  void _scrollToEnd({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scroll.hasClients) return;
      final end = _scroll.position.maxScrollExtent;
      if (jump) {
        _scroll.jumpTo(end);
      } else {
        _scroll.animateTo(
          end,
          duration: Motion.d(const Duration(milliseconds: 200)),
          curve: Curves.easeOut,
        );
      }
    });
  }

  Future<String?> _askName() async {
    final result = await showDialog<String>(
      context: context,
      animationStyle: Motion.instance.overlayStyle,
      builder: (ctx) => _RenameDialog(initialName: _name),
    );
    if (result == null || result.isEmpty) return null;
    await _data.store.setString(_nameKey, result);
    if (mounted) {
      setState(() {
        _name = result;
        _applyName(result, {
          for (final e in _entries)
            if (e.tag == _myTag && !e.pending) e.id,
        }, mine: true);
      });
    }
    unawaited(
      _data.forums
          .rename(result)
          .catchError((Object e) => debugPrint('forum rename: $e')),
    );
    return result;
  }

  Future<void> _loadPoints() async {
    _pointsAt = DateTime.now();
    try {
      final members = await _data.forums.members(widget.forumId);
      final points = <String, ForumMember>{};
      final shared = <String>{};
      for (final m in members.items) {
        if (m.mine || !m.hasPoint) continue;
        if (!shared.add(m.tag)) {
          points.remove(m.tag);
          continue;
        }
        points[m.tag] = m;
      }
      if (mounted) setState(() => _points = points);
    } catch (e) {
      debugPrint('forum locations: $e');
    }
  }

  Future<void> _openMaps(ForumMember member) async {
    if (await openInGoogleMaps(member.lat!, member.lng!)) return;
    if (mounted) _toast(AppStrings.forumMapsFailed);
  }

  bool _canReply(_Entry entry) => !_closed && !entry.pending;

  void _startReply(_Entry entry) {
    setState(
      () => _replyTo = ForumQuote(
        id: entry.id,
        name: entry.name,
        text: entry.text,
      ),
    );
  }

  Future<void> _messageActions(_Entry entry) async {
    final canReply = _canReply(entry);
    final mine = entry.tag == _myTag;
    if (!canReply && !mine) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      sheetAnimationStyle: Motion.instance.overlayStyle,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (canReply)
              ListTile(
                leading: const Icon(Icons.reply),
                title: const Text(AppStrings.forumReply),
                onTap: () => Navigator.pop(ctx, 'reply'),
              ),
            if (mine)
              ListTile(
                leading: const Icon(Icons.badge_outlined),
                title: const Text(AppStrings.forumChangeName),
                subtitle: _name.isEmpty ? null : Text(_name),
                onTap: () => Navigator.pop(ctx, 'rename'),
              ),
          ],
        ),
      ),
    );
    if (!mounted) return;
    if (action == 'rename') await _askName();
    if (action == 'reply') _startReply(entry);
  }

  void _showMembers() {
    showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: Motion.instance.overlayStyle,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => ForumMembersSheet(
        forumId: widget.forumId,
        displayName: _name,
        closed: _closed,
      ),
    ).whenComplete(() {
      if (mounted) unawaited(_loadPoints());
    });
  }

  Future<void> _send() async {
    final text = _controller.text.trim();
    if (text.isEmpty || _sending || _closed) return;
    var name = _name;
    if (name.isEmpty) {
      final chosen = await _askName();
      if (chosen == null) return;
      name = chosen;
    }
    final clientId = ForumService.newClientId();
    final replyTo = _replyTo;
    final entry = _Entry.pending(
      clientId: clientId,
      name: name,
      text: text,
      tag: _myTag,
      replyTo: replyTo,
    );
    setState(() {
      _sending = true;
      _entries.add(entry);
      _controller.clear();
      _replyTo = null;
    });
    _scrollToEnd();
    try {
      final sent = await _data.forums.send(
        widget.forumId,
        displayName: name,
        text: text,
        clientId: clientId,
        replyTo: replyTo,
      );
      if (!mounted) return;
      final stillQueued = _data.forums.outbox.any(
        (item) => item['client_id'] == clientId,
      );
      setState(() {
        if (sent != null) {
          _entries.remove(entry);
          if (_seen.add(sent.id)) _entries.add(_Entry.sent(sent));
        } else if (!stillQueued) {
          _entries.remove(entry);
        }
      });
      if (sent == null && !stillQueued) _toast(AppStrings.forumFailed);
      if (sent != null) unawaited(_loadPoints());
    } catch (e) {
      if (!mounted) return;
      setState(() => _entries.remove(entry));
      _toast(apiErrorText(e));
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  void _showInfo() {
    showModalBottomSheet<void>(
      context: context,
      sheetAnimationStyle: Motion.instance.overlayStyle,
      isScrollControlled: true,
      useRootNavigator: true,
      backgroundColor: AppColors.surfaceWhite,
      builder: (sheet) => PoskoInfoSheet(
        forumId: widget.forumId,
        title: widget.title,
        address: widget.subtitle,
        needs: _needs,
        closed: _closed,
        onNeedsChanged: (needs) {
          if (mounted) setState(() => _needs = needs);
        },
        onMembers: () {
          Navigator.of(sheet).pop();
          _showMembers();
        },
      ),
    );
  }

  void _toast(String text) {
    ScaffoldMessenger.of(context).showNotice(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      appBar: AppBar(
        backgroundColor: AppColors.surfaceWhite,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        titleSpacing: 0,
        title: InkWell(
          onTap: _showInfo,
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16.5,
                    fontWeight: FontWeight.w800,
                    color: AppColors.textPrimary,
                  ),
                ),
                const Text(
                  AppStrings.poskoInfoHint,
                  style: TextStyle(fontSize: 12, color: AppColors.textMuted),
                ),
              ],
            ),
          ),
        ),
        actions: [
          IconButton(
            tooltip: AppStrings.forumMembers,
            onPressed: _showMembers,
            icon: const Icon(Icons.people_outline),
          ),
        ],
      ),
      body: Column(
        children: [
          const _PublicNote(),
          if (_needs.isNotEmpty)
            InkWell(
              onTap: _showInfo,
              child: _NeedsStrip(needs: _needs),
            ),
          if (_closed) const _ClosedBanner(),
          Expanded(child: _body()),
          if (!_closed && _replyTo != null) _replyBar(_replyTo!),
          if (!_closed) _composer(),
        ],
      ),
    );
  }

  Widget _body() {
    if (_loading) {
      return const Center(child: MotionSpinner());
    }
    if (_loadFailed && _entries.isEmpty) {
      return _Centered(
        text: AppStrings.forumLoadFailed,
        action: TextButton(
          onPressed: _load,
          child: const Text(AppStrings.forumRetry),
        ),
      );
    }
    if (_entries.isEmpty) {
      return const _Centered(text: AppStrings.forumEmpty);
    }
    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      itemCount: _entries.length,
      itemBuilder: (context, i) {
        final e = _entries[i];
        final mine = e.tag == _myTag && _myTag.isNotEmpty;
        final latest = !_entries.skip(i + 1).any((o) => o.tag == e.tag);
        final point = latest ? _points[e.tag] : null;
        final bubble = ForumBubble(
          name: e.name,
          tag: e.tag,
          text: e.text,
          mine: mine,
          replyName: e.replyTo?.name,
          replyText: e.replyTo?.text,
          onTap: () => _messageActions(e),
          onReply: _canReply(e) ? () => _startReply(e) : null,
          onOpenMaps: point == null ? null : () => _openMaps(point),
          status: e.pending
              ? AppStrings.forumQueued
              : formatClock(
                  DateTime.fromMillisecondsSinceEpoch(e.createdAt * 1000),
                ),
        );
        return i >= _entries.length - 8 ? Reveal(child: bubble) : bubble;
      },
    );
  }

  Widget _replyBar(ForumQuote quote) {
    return Container(
      color: AppColors.surfaceWhite,
      padding: const EdgeInsets.fromLTRB(14, 6, 6, 0),
      child: Row(
        children: [
          const Icon(Icons.reply, size: 18, color: AppColors.primaryBlue),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  quote.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primaryBlue,
                  ),
                ),
                Text(
                  quote.text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12,
                    color: AppColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            tooltip: AppStrings.forumReplyCancel,
            onPressed: () => setState(() => _replyTo = null),
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
    );
  }

  Widget _composer() {
    return Material(
      color: AppColors.surfaceWhite,
      elevation: 6,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 8, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: _controller,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: 1000,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: InputDecoration(
                    hintText: AppStrings.forumHint,
                    counterText: '',
                    filled: true,
                    fillColor: const Color(0xFFF1F5F9),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(22),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton.filled(
                tooltip: AppStrings.forumSend,
                onPressed: _sending ? null : _send,
                icon: const Icon(Icons.send_rounded, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PublicNote extends StatelessWidget {
  const _PublicNote();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFFEFF6FF),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: const Row(
        children: [
          Icon(Icons.info_outline, size: 15, color: AppColors.primaryBlue),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              AppStrings.forumPublicNote,
              style: TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
        ],
      ),
    );
  }
}

class _NeedsStrip extends StatelessWidget {
  const _NeedsStrip({required this.needs});

  final String needs;

  @override
  Widget build(BuildContext context) {
    final items = splitNeeds(needs);
    if (items.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: AppColors.surfaceWhite,
      padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
      child: Wrap(
        spacing: 6,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text(
            '${AppStrings.poskoNeedsLabel}:',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w700,
              color: AppColors.textSecondary,
            ),
          ),
          for (final n in items) NeedChip(label: n),
        ],
      ),
    );
  }
}

class NeedChip extends StatelessWidget {
  const NeedChip({super.key, required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final need = NeedItem.parse(label);
    final color = need.done ? const Color(0xFF15803D) : const Color(0xFFB45309);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: need.done ? const Color(0xFFDCFCE7) : const Color(0xFFFFF4E6),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (need.done) ...[
            Icon(Icons.check, size: 13, color: color),
            const SizedBox(width: 3),
          ],
          Flexible(
            child: Text(
              need.label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: color,
                decoration: need.done ? TextDecoration.lineThrough : null,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ClosedBanner extends StatelessWidget {
  const _ClosedBanner();

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      color: const Color(0xFFFEF2F2),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      child: const Row(
        children: [
          Icon(Icons.lock_outline, size: 16, color: AppColors.iconRed),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              AppStrings.forumClosedBanner,
              style: TextStyle(fontSize: 12.5, color: AppColors.iconRed),
            ),
          ),
        ],
      ),
    );
  }
}

class _Centered extends StatelessWidget {
  const _Centered({required this.text, this.action});

  final String text;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              text,
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 13.5,
                color: AppColors.textMuted,
                height: 1.4,
              ),
            ),
            ?action,
          ],
        ),
      ),
    );
  }
}

class ForumBubble extends StatelessWidget {
  const ForumBubble({
    super.key,
    required this.name,
    required this.tag,
    required this.text,
    required this.status,
    required this.mine,
    this.replyName,
    this.replyText,
    this.onTap,
    this.onReply,
    this.onOpenMaps,
  });

  final String? replyName;
  final String? replyText;
  final VoidCallback? onTap;
  final VoidCallback? onReply;
  final VoidCallback? onOpenMaps;
  final String name;
  final String tag;
  final String text;
  final String status;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final bg = mine ? AppColors.primaryBlue : AppColors.surfaceWhite;
    final fg = mine ? Colors.white : AppColors.textPrimary;
    final sub = mine ? const Color(0xCCFFFFFF) : AppColors.textMuted;
    final row = Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Pressable(
              scale: 0.97,
              child: GestureDetector(
                onTap: onTap,
                child: _bubble(context, bg, fg, sub),
              ),
            ),
          ),
          if (onOpenMaps != null)
            Padding(
              padding: const EdgeInsets.only(left: 4),
              child: IconButton.filledTonal(
                tooltip: AppStrings.forumOpenMaps,
                onPressed: onOpenMaps,
                icon: const Icon(
                  Icons.location_on,
                  size: 20,
                  color: AppColors.primaryBlue,
                ),
              ),
            ),
        ],
      ),
    );
    final reply = onReply;
    if (reply == null) return row;
    return _SwipeToReply(onReply: reply, child: row);
  }

  Widget _bubble(BuildContext context, Color bg, Color fg, Color sub) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 3),
      constraints: BoxConstraints(
        maxWidth: MediaQuery.sizeOf(context).width * 0.78,
      ),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 7),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.only(
          topLeft: const Radius.circular(16),
          topRight: const Radius.circular(16),
          bottomLeft: Radius.circular(mine ? 16 : 4),
          bottomRight: Radius.circular(mine ? 4 : 16),
        ),
        boxShadow: const [
          BoxShadow(
            color: Color(0x0B0F172A),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      child: IntrinsicWidth(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              mine || tag.isEmpty ? name : '$name · $tag',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: mine ? Colors.white : AppColors.primaryBlue,
              ),
            ),
            if (replyName != null)
              Container(
                margin: const EdgeInsets.symmetric(vertical: 3),
                padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
                decoration: BoxDecoration(
                  color: mine
                      ? const Color(0x33FFFFFF)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      replyName!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: fg,
                      ),
                    ),
                    Text(
                      replyText ?? '',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 12, color: sub),
                    ),
                  ],
                ),
              ),
            Text(text, style: TextStyle(fontSize: 14, height: 1.3, color: fg)),
            const SizedBox(height: 2),
            Align(
              alignment: Alignment.centerRight,
              child: Text(status, style: TextStyle(fontSize: 12, color: sub)),
            ),
          ],
        ),
      ),
    );
  }
}

class _RenameDialog extends StatefulWidget {
  const _RenameDialog({required this.initialName});

  final String initialName;

  @override
  State<_RenameDialog> createState() => _RenameDialogState();
}

class _RenameDialogState extends State<_RenameDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialName,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text(AppStrings.forumRename),
      content: TextField(
        controller: _controller,
        autofocus: true,
        maxLength: 24,
        decoration: const InputDecoration(hintText: AppStrings.forumRenameHint),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text(AppStrings.cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _controller.text.trim()),
          child: const Text(AppStrings.forumRenameSave),
        ),
      ],
    );
  }
}

class _SwipeToReply extends StatefulWidget {
  const _SwipeToReply({required this.onReply, required this.child});

  final VoidCallback onReply;
  final Widget child;

  @override
  State<_SwipeToReply> createState() => _SwipeToReplyState();
}

class _SwipeToReplyState extends State<_SwipeToReply> {
  static const double _trigger = 36;
  static const double _maxShift = 52;

  double _drag = 0;
  bool _dragging = false;

  bool get _armed => _drag >= _trigger;

  void _update(DragUpdateDetails details) {
    final wasArmed = _armed;
    setState(() => _drag = (_drag + details.delta.dx).clamp(0, _maxShift * 2));
    if (!wasArmed && _armed) HapticFeedback.selectionClick();
  }

  void _end() {
    final fire = _armed;
    setState(() {
      _drag = 0;
      _dragging = false;
    });
    if (fire) widget.onReply();
  }

  @override
  Widget build(BuildContext context) {
    final shift = _drag.clamp(0, _maxShift).toDouble();
    final progress = (_drag / _trigger).clamp(0, 1).toDouble();
    return GestureDetector(
      key: const ValueKey('swipe-reply'),
      behavior: HitTestBehavior.translucent,
      onHorizontalDragStart: (_) => setState(() => _dragging = true),
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: (_) => _end(),
      onHorizontalDragCancel: _end,
      child: Stack(
        alignment: Alignment.centerLeft,
        children: [
          Positioned(
            left: 8,
            child: Opacity(
              opacity: progress,
              child: Transform.scale(
                scale: 0.6 + 0.4 * progress,
                child: const Icon(Icons.reply, color: AppColors.primaryBlue),
              ),
            ),
          ),
          TweenAnimationBuilder<double>(
            tween: Tween(end: shift),
            duration: _dragging ? Duration.zero : Motion.selectionDuration,
            curve: Curves.easeOutCubic,
            child: widget.child,
            builder: (context, value, child) =>
                Transform.translate(offset: Offset(value, 0), child: child),
          ),
        ],
      ),
    );
  }
}
