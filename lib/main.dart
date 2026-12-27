import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

const String kTasksKey = 'majlis_tasks_v2';
const String kMessagesKey = 'majlis_messages_v2';
const String kDefaultDutyKey = 'majlis_default_duty_v2';
const String kAppVersion = '0.3.0';

/// One of the four assistants.
class Mate {
  final String id;
  final String name;
  final String role;
  final IconData icon;
  final Color color;
  final Color colorDark;
  const Mate(this.id, this.name, this.role, this.icon, this.color,
      this.colorDark);
}

const List<Mate> kMates = <Mate>[
  Mate('instinct', 'Instinct', 'شغلك كله في مكان واحد',
      Icons.bolt_rounded, Color(0xFF7C7CFF), Color(0xFF4F46E5)),
  Mate('claude', 'Claude', 'كتابة وتحليل',
      Icons.auto_awesome, Color(0xFFE08A63), Color(0xFFB85C38)),
  Mate('chatgpt', 'ChatGPT', 'أفكار وإجابات سريعة',
      Icons.blur_on, Color(0xFF2BC4A0), Color(0xFF0E8A6D)),
  Mate('muse', 'Muse', 'فيديو ومحتوى',
      Icons.auto_fix_high_rounded, Color(0xFFA78BFA), Color(0xFF6D4AE0)),
];

Mate mateById(String id) =>
    kMates.firstWhere((Mate m) => m.id == id, orElse: () => kMates.first);

// ---------------------------------------------------------------- storage

Future<SharedPreferences> prefs() => SharedPreferences.getInstance();

class TaskItem {
  final String id;
  String text;
  Set<String> onDuty;
  final DateTime createdAt;

  TaskItem({
    required this.id,
    required this.text,
    required this.onDuty,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'text': text,
        'onDuty': onDuty.toList(),
        'createdAt': createdAt.toIso8601String(),
      };

  static TaskItem fromJson(Map<String, dynamic> j) {
    final List<dynamic> duty = (j['onDuty'] as List<dynamic>?) ?? <dynamic>[];
    return TaskItem(
      id: (j['id'] as String?) ??
          DateTime.now().microsecondsSinceEpoch.toString(),
      text: (j['text'] as String?) ?? '',
      onDuty: duty.map((dynamic e) => e.toString()).toSet(),
      createdAt:
          DateTime.tryParse((j['createdAt'] as String?) ?? '') ?? DateTime.now(),
    );
  }
}

class ChatMessage {
  final String id;
  final String mateId;
  final String text;
  final DateTime ts;
  final bool fromUser;
  bool opened;

  ChatMessage({
    required this.id,
    required this.mateId,
    required this.text,
    required this.ts,
    required this.fromUser,
    this.opened = false,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'mateId': mateId,
        'text': text,
        'ts': ts.toIso8601String(),
        'fromUser': fromUser,
        'opened': opened,
      };

  static ChatMessage fromJson(Map<String, dynamic> j) => ChatMessage(
        id: (j['id'] as String?) ?? DateTime.now().microsecondsSinceEpoch.toString(),
        mateId: (j['mateId'] as String?) ?? 'instinct',
        text: (j['text'] as String?) ?? '',
        ts: DateTime.tryParse((j['ts'] as String?) ?? '') ?? DateTime.now(),
        fromUser: (j['fromUser'] as bool?) ?? true,
        opened: (j['opened'] as bool?) ?? false,
      );
}

List<T> decodeList<T>(String? raw, T Function(Map<String, dynamic>) parse) {
  if (raw == null || raw.isEmpty) return <T>[];
  try {
    final List<dynamic> list = jsonDecode(raw) as List<dynamic>;
    return list
        .map((dynamic e) => parse(e as Map<String, dynamic>))
        .toList();
  } catch (_) {
    return <T>[];
  }
}

// ------------------------------------------------------------- launching

String telegramUrl(String text) =>
    'https://t.me/instinct_telegram_bot?text=${Uri.encodeComponent(text)}';

/// The page an assistant opens on, optionally carrying the text.
String webUrlFor(Mate m, String text) {
  final String q = Uri.encodeComponent(text);
  if (m.id == 'claude') {
    return text.isEmpty ? 'https://claude.ai/new' : 'https://claude.ai/new?q=$q';
  }
  if (m.id == 'chatgpt') {
    return text.isEmpty ? 'https://chatgpt.com/' : 'https://chatgpt.com/?q=$q';
  }
  return 'https://muse.ai';
}

Future<bool> openExternal(String url) async {
  try {
    return await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

Future<bool> openMate(Mate m, String text) async {
  await Clipboard.setData(ClipboardData(text: text));
  return openExternal(telegramUrl(text));
}

Route<T> fadeRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 220),
    reverseTransitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (_, __, ___) => page,
    transitionsBuilder: (_, Animation<double> a, __, Widget child) =>
        FadeTransition(opacity: a, child: child),
  );
}

void main() => runApp(const MajlisApp());

class MajlisApp extends StatelessWidget {
  const MajlisApp({super.key});

  @override
  Widget build(BuildContext context) {
    const Color bg = Color(0xFF0B0C11);
    final ColorScheme scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF6C63FF),
      brightness: Brightness.dark,
    ).copyWith(surface: bg);
    return MaterialApp(
      title: 'Majlis',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: bg,
        cardColor: const Color(0xFF14161F),
        appBarTheme: const AppBarTheme(
          backgroundColor: Color(0xFF0B0C11),
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          centerTitle: false,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: const Color(0xFF111320),
          indicatorColor: const Color(0xFF6C63FF).withValues(alpha: 0.22),
          elevation: 0,
          height: 68,
          labelTextStyle: WidgetStateProperty.all(
            const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
        ),
        snackBarTheme: const SnackBarThemeData(
          behavior: SnackBarBehavior.floating,
        ),
      ),
      builder: (BuildContext context, Widget? child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const RootShell(),
    );
  }
}

String hhmm(DateTime d) =>
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

String shortDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

// --------------------------------------------------------------- avatars

class MateAvatar extends StatelessWidget {
  final Mate mate;
  final double size;
  final bool active;

  const MateAvatar(this.mate, {super.key, this.size = 44, this.active = true});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.34),
        gradient: LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: active
              ? <Color>[mate.color, mate.colorDark]
              : <Color>[
                  mate.colorDark.withValues(alpha: 0.35),
                  mate.colorDark.withValues(alpha: 0.18),
                ],
        ),
        boxShadow: active
            ? <BoxShadow>[
                BoxShadow(
                  color: mate.color.withValues(alpha: 0.28),
                  blurRadius: size * 0.3,
                  offset: Offset(0, size * 0.12),
                ),
              ]
            : null,
      ),
      child: Icon(
        mate.icon,
        size: size * 0.52,
        color: active ? Colors.white : Colors.white38,
      ),
    );
  }
}

// ----------------------------------------------------------------- shell

class RootShell extends StatefulWidget {
  const RootShell({super.key});

  @override
  State<RootShell> createState() => _RootShellState();
}

class _RootShellState extends State<RootShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: IndexedStack(
        index: _index,
        children: const <Widget>[
          ChatPage(),
          TasksPage(),
          SettingsPage(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (int i) => setState(() => _index = i),
        destinations: const <NavigationDestination>[
          NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline_rounded),
            selectedIcon: Icon(Icons.chat_bubble_rounded),
            label: 'الشات',
          ),
          NavigationDestination(
            icon: Icon(Icons.checklist_rounded),
            selectedIcon: Icon(Icons.checklist_rtl_rounded),
            label: 'المهام',
          ),
          NavigationDestination(
            icon: Icon(Icons.tune_rounded),
            selectedIcon: Icon(Icons.tune_rounded),
            label: 'الإعدادات',
          ),
        ],
      ),
    );
  }
}

// ------------------------------------------------------------------ chat

class ChatPage extends StatefulWidget {
  const ChatPage({super.key});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController _input = TextEditingController();
  final FocusNode _focus = FocusNode();
  String _mateId = 'instinct';
  List<ChatMessage> _messages = <ChatMessage>[];
  bool _loading = true;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final SharedPreferences p = await prefs();
    final List<ChatMessage> all =
        decodeList<ChatMessage>(p.getString(kMessagesKey), ChatMessage.fromJson);
    if (!mounted) return;
    setState(() {
      _messages = all;
      _loading = false;
    });
  }

  Future<void> _save() async {
    final SharedPreferences p = await prefs();
    await p.setString(
      kMessagesKey,
      jsonEncode(_messages.map((ChatMessage m) => m.toJson()).toList()),
    );
  }

  List<ChatMessage> get _thread {
    final List<ChatMessage> mine =
        _messages.where((ChatMessage m) => m.mateId == _mateId).toList();
    mine.sort((ChatMessage a, ChatMessage b) => a.ts.compareTo(b.ts));
    return mine;
  }

  Future<void> _send() async {
    final String text = _input.text.trim();
    if (text.isEmpty || _busy) return;
    final Mate mate = mateById(_mateId);
    final ChatMessage msg = ChatMessage(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      mateId: mate.id,
      text: text,
      ts: DateTime.now(),
      fromUser: true,
    );
    setState(() {
      _messages.add(msg);
      _input.clear();
      _busy = true;
    });
    await _save();
    await Clipboard.setData(ClipboardData(text: text));
    if (mate.id == 'instinct') {
      final bool ok = await openExternal(telegramUrl(text));
      if (!mounted) return;
      setState(() {
        msg.opened = ok;
        _busy = false;
      });
      await _save();
      return;
    }
    if (!mounted) return;
    setState(() => _busy = false);
    if (kIsWeb) {
      final bool ok = await openExternal(webUrlFor(mate, text));
      if (!mounted) return;
      setState(() => msg.opened = ok);
      await _save();
      return;
    }
    await Navigator.of(context).push<void>(
      fadeRoute<void>(AssistantWebPage(mate: mate, url: webUrlFor(mate, text))),
    );
    if (!mounted) return;
    setState(() => msg.opened = true);
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    final Mate mate = mateById(_mateId);
    final List<ChatMessage> thread = _thread;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Row(
              children: <Widget>[
                MateAvatar(mate, size: 40),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: <Widget>[
                      Text(
                        mate.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _busy ? 'بيكتب…' : mate.role,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: _busy ? mate.color : Colors.white38,
                        ),
                      ),
                    ],
                  ),
                ),
                if (mate.id == 'instinct')
                  IconButton(
                    tooltip: 'افتح تليجرام',
                    onPressed: () => openExternal(telegramUrl('')),
                    icon: const Icon(Icons.send_rounded, size: 19),
                    color: Colors.white38,
                  )
                else
                  IconButton(
                    tooltip: 'افتح ${mate.name} جوّه التطبيق',
                    onPressed: () {
                      if (kIsWeb) {
                        openExternal(webUrlFor(mate, ''));
                        return;
                      }
                      Navigator.of(context).push<void>(
                        fadeRoute<void>(
                          AssistantWebPage(mate: mate, url: webUrlFor(mate, '')),
                        ),
                      );
                    },
                    icon: const Icon(Icons.open_in_browser_rounded, size: 20),
                    color: Colors.white38,
                  ),
              ],
            ),
          ),
          SizedBox(
            height: 82,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              itemCount: kMates.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (BuildContext ctx, int i) {
                final Mate m = kMates[i];
                final bool sel = m.id == _mateId;
                return GestureDetector(
                  onTap: () => setState(() => _mateId = m.id),
                  child: Column(
                    children: <Widget>[
                      MateAvatar(m, size: 44, active: sel),
                      const SizedBox(height: 5),
                      Text(
                        m.name,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                          color: sel ? Colors.white : Colors.white38,
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
          const Divider(height: 1, color: Color(0xFF1C1F2B)),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : thread.isEmpty
                    ? _ChatEmpty(mate: mate)
                    : ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.fromLTRB(14, 14, 14, 8),
                        itemCount: thread.length,
                        itemBuilder: (BuildContext ctx, int i) {
                          final ChatMessage m = thread[thread.length - 1 - i];
                          return _Bubble(message: m, mate: mate);
                        },
                      ),
          ),
          _Composer(controller: _input, focus: _focus, onSend: _send, busy: _busy),
        ],
        ),
      ),
    );
  }
}

class _ChatEmpty extends StatelessWidget {
  final Mate mate;
  const _ChatEmpty({required this.mate});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            MateAvatar(mate, size: 66),
            const SizedBox(height: 16),
            Text(
              'ابدأ مع ${mate.name}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            Text(
              'اكتب رسالتك تحت، وابعتها على ${mate.name} بضغطة. الرسالة محفوظة هنا.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 12.5,
                height: 1.6,
                color: Colors.white38,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final ChatMessage message;
  final Mate mate;
  const _Bubble({required this.message, required this.mate});

  @override
  Widget build(BuildContext context) {
    final bool mine = message.fromUser;
    return Align(
      alignment: AlignmentDirectional.centerEnd,
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        constraints: const BoxConstraints(maxWidth: 300),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
        decoration: BoxDecoration(
          color: mine ? const Color(0xFF2A2C55) : const Color(0xFF181A26),
          borderRadius: BorderRadius.only(
            topLeft: const Radius.circular(20),
            topRight: const Radius.circular(20),
            bottomLeft: Radius.circular(mine ? 20 : 6),
            bottomRight: Radius.circular(mine ? 6 : 20),
          ),
          border: Border.all(
            color: mine
                ? const Color(0xFF6C63FF).withValues(alpha: 0.35)
                : Colors.white10,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            Text(
              message.text,
              style: const TextStyle(fontSize: 13.5, height: 1.55),
            ),
            const SizedBox(height: 5),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  hhmm(message.ts),
                  style: const TextStyle(fontSize: 10, color: Colors.white30),
                ),
                const SizedBox(width: 8),
                Icon(
                  message.opened
                      ? Icons.open_in_new_rounded
                      : Icons.content_copy_rounded,
                  size: 11,
                  color: Colors.white30,
                ),
                const SizedBox(width: 3),
                Text(
                  message.opened
                      ? (mate.id == 'instinct' ? 'اتفتح في تليجرام' : 'اتفتح جوّه')
                      : 'اتنسخ',
                  style: const TextStyle(fontSize: 10, color: Colors.white30),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Composer extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode focus;
  final Future<void> Function() onSend;
  final bool busy;

  const _Composer({
    required this.controller,
    required this.focus,
    required this.onSend,
    required this.busy,
  });

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        decoration: const BoxDecoration(
          color: Color(0xFF0B0C11),
          border: Border(top: BorderSide(color: Color(0xFF1C1F2B))),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: controller,
                focusNode: focus,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: 'اكتب رسالة…',
                  hintStyle: const TextStyle(color: Colors.white30, fontSize: 13.5),
                  filled: true,
                  fillColor: const Color(0xFF181A26),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(22),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: busy ? null : onSend,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: busy
                        ? <Color>[Colors.white12, Colors.white10]
                        : <Color>[const Color(0xFF7C7CFF), const Color(0xFF4F46E5)],
                  ),
                ),
                child: busy
                    ? const Padding(
                        padding: EdgeInsets.all(13),
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white54,
                        ),
                      )
                    : const Icon(Icons.send_rounded, size: 19, color: Colors.white),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ----------------------------------------------------------------- tasks

class TasksPage extends StatefulWidget {
  const TasksPage({super.key});

  @override
  State<TasksPage> createState() => _TasksPageState();
}

class _TasksPageState extends State<TasksPage> {
  List<TaskItem> _tasks = <TaskItem>[];
  Set<String> _defaultDuty = <String>{'instinct'};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final SharedPreferences p = await prefs();
    final List<TaskItem> tasks =
        decodeList<TaskItem>(p.getString(kTasksKey), TaskItem.fromJson);
    tasks.sort((TaskItem a, TaskItem b) => b.createdAt.compareTo(a.createdAt));
    final List<String> duty = p.getStringList(kDefaultDutyKey) ??
        <String>['instinct'];
    if (!mounted) return;
    setState(() {
      _tasks = tasks;
      _defaultDuty = duty.toSet();
      _loading = false;
    });
  }

  Future<void> _persist() async {
    final SharedPreferences p = await prefs();
    await p.setString(
      kTasksKey,
      jsonEncode(_tasks.map((TaskItem t) => t.toJson()).toList()),
    );
  }

  Future<void> _newTask() async {
    final TaskItem? created = await Navigator.of(context).push<TaskItem>(
      MaterialPageRoute<TaskItem>(
        builder: (BuildContext ctx) =>
            TaskEditorPage(initialDuty: Set<String>.from(_defaultDuty)),
      ),
    );
    if (created != null) {
      setState(() => _tasks.insert(0, created));
      await _persist();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('المهام'),
        titleTextStyle: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newTask,
        backgroundColor: const Color(0xFF4F46E5),
        foregroundColor: Colors.white,
        icon: const Icon(Icons.add_rounded),
        label: const Text('مهمة جديدة'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _tasks.isEmpty
              ? const _EmptyTasks()
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 96),
                  itemCount: _tasks.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (BuildContext ctx, int i) {
                    final TaskItem t = _tasks[i];
                    return _TaskCard(
                      task: t,
                      onTap: () async {
                        await Navigator.of(context).push<void>(
                          MaterialPageRoute<void>(
                            builder: (BuildContext c) => TaskDetailPage(
                              task: t,
                              onChanged: () async {
                                await _persist();
                                setState(() {});
                              },
                            ),
                          ),
                        );
                        setState(() {});
                      },
                    );
                  },
                ),
    );
  }
}

class _EmptyTasks extends StatelessWidget {
  const _EmptyTasks();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.checklist_rounded, size: 58, color: Colors.white12),
            const SizedBox(height: 14),
            const Text(
              'مفيش مهام لسه',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const Text(
              'اكتب مهمة، اختار مين هيشتغل عليها، وارجع لها في أي وقت.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12.5, color: Colors.white38, height: 1.6),
            ),
          ],
        ),
      ),
    );
  }
}

class _TaskCard extends StatelessWidget {
  final TaskItem task;
  final VoidCallback onTap;
  const _TaskCard({required this.task, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final List<Mate> duty =
        kMates.where((Mate m) => task.onDuty.contains(m.id)).toList();
    return Material(
      color: const Color(0xFF14161F),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                task.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 14,
                  height: 1.6,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: <Widget>[
                  ...duty.take(4).map(
                        (Mate m) => Padding(
                          padding: const EdgeInsets.only(left: 6),
                          child: MateAvatar(m, size: 26),
                        ),
                      ),
                  const Spacer(),
                  Text(
                    shortDate(task.createdAt),
                    style: const TextStyle(fontSize: 10.5, color: Colors.white24),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class TaskEditorPage extends StatefulWidget {
  final Set<String> initialDuty;
  const TaskEditorPage({super.key, required this.initialDuty});

  @override
  State<TaskEditorPage> createState() => _TaskEditorPageState();
}

class _TaskEditorPageState extends State<TaskEditorPage> {
  final TextEditingController _controller = TextEditingController();
  late Set<String> _duty;

  @override
  void initState() {
    super.initState();
    _duty = Set<String>.from(widget.initialDuty);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final String text = _controller.text.trim();
    if (text.isEmpty) return;
    Navigator.of(context).pop(
      TaskItem(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        text: text,
        onDuty: Set<String>.from(_duty),
        createdAt: DateTime.now(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('مهمة جديدة'),
        actions: <Widget>[
          TextButton(
            onPressed: _save,
            child: const Text('حفظ', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: <Widget>[
          TextField(
            controller: _controller,
            minLines: 4,
            maxLines: 10,
            autofocus: true,
            textInputAction: TextInputAction.newline,
            style: const TextStyle(fontSize: 14, height: 1.6),
            decoration: InputDecoration(
              hintText: 'اكتب المهمة هنا…',
              hintStyle: const TextStyle(color: Colors.white30, fontSize: 14),
              filled: true,
              fillColor: const Color(0xFF14161F),
              contentPadding: const EdgeInsets.all(16),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 24),
          const Text(
            'مين على الشغل؟',
            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text(
            'اللي تختاره هنا هو اللي هيقوم بالمهمة.',
            style: TextStyle(color: Colors.white38, fontSize: 11.5),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: kMates.map((Mate m) {
              final bool on = _duty.contains(m.id);
              return GestureDetector(
                onTap: () => setState(() {
                  if (on) {
                    _duty.remove(m.id);
                  } else {
                    _duty.add(m.id);
                  }
                }),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: on
                        ? m.color.withValues(alpha: 0.16)
                        : const Color(0xFF14161F),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color: on ? m.color.withValues(alpha: 0.6) : Colors.white10,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      MateAvatar(m, size: 22, active: on),
                      const SizedBox(width: 8),
                      Text(
                        m.name,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                          color: on ? Colors.white : Colors.white54,
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }
}

class TaskDetailPage extends StatefulWidget {
  final TaskItem task;
  final Future<void> Function() onChanged;

  const TaskDetailPage({
    super.key,
    required this.task,
    required this.onChanged,
  });

  @override
  State<TaskDetailPage> createState() => _TaskDetailPageState();
}

class _TaskDetailPageState extends State<TaskDetailPage> {
  TaskItem get task => widget.task;

  Future<void> _open(Mate m) async {
    final bool ok = await openMate(m, task.text);
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(ok ? 'المهمة اتنسخت واتفتحت في ${m.name}' : 'المهمة اتنسخت'),
      ),
    );
  }

  Future<void> _toggle(Mate m) async {
    setState(() {
      if (task.onDuty.contains(m.id)) {
        task.onDuty.remove(m.id);
      } else {
        task.onDuty.add(m.id);
      }
    });
    await widget.onChanged();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('المهمة'),
        actions: <Widget>[
          IconButton(
            tooltip: 'نسخ المهمة',
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: task.text));
              if (!mounted) return;
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('المهمة اتنسخت')),
              );
            },
            icon: const Icon(Icons.copy_rounded, size: 20),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
        children: <Widget>[
          Container(
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFF14161F),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Text(
              task.text,
              style: const TextStyle(fontSize: 14, height: 1.7),
            ),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(4, 22, 4, 10),
            child: Text(
              'المجلس',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Colors.white54,
              ),
            ),
          ),
          ...kMates.map((Mate m) {
            final bool on = task.onDuty.contains(m.id);
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _MateRow(
                mate: m,
                onDuty: on,
                onOpen: () => _open(m),
                onToggle: () => _toggle(m),
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _MateRow extends StatelessWidget {
  final Mate mate;
  final bool onDuty;
  final VoidCallback onOpen;
  final VoidCallback onToggle;

  const _MateRow({
    required this.mate,
    required this.onDuty,
    required this.onOpen,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF14161F),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onOpen,
        borderRadius: BorderRadius.circular(20),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: onDuty
                  ? mate.color.withValues(alpha: 0.35)
                  : Colors.white.withValues(alpha: 0.06),
            ),
          ),
          child: Row(
            children: <Widget>[
              MateAvatar(mate, size: 44, active: onDuty),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      mate.name,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      onDuty ? 'على الشغل' : 'مستريح',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: onDuty ? mate.color : Colors.white30,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: onDuty ? 'خلّيه يستريح' : 'خلّيه يشتغل',
                onPressed: onToggle,
                icon: Icon(
                  onDuty ? Icons.toggle_on_rounded : Icons.toggle_off_rounded,
                  color: onDuty ? mate.color : Colors.white24,
                  size: 30,
                ),
              ),
              const Icon(Icons.chevron_left_rounded, size: 20, color: Colors.white24),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------- web view

class AssistantWebPage extends StatefulWidget {
  final Mate mate;
  final String url;

  const AssistantWebPage({super.key, required this.mate, required this.url});

  @override
  State<AssistantWebPage> createState() => _AssistantWebPageState();
}

class _AssistantWebPageState extends State<AssistantWebPage> {
  late final WebViewController _controller;
  bool _loading = true;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFF0B0C11))
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (String url) {
            if (!mounted) return;
            setState(() {
              _loading = true;
              _failed = false;
            });
          },
          onPageFinished: (String url) {
            if (!mounted) return;
            setState(() => _loading = false);
          },
          onWebResourceError: (WebResourceError error) {
            if (!mounted) return;
            if (error.isForMainFrame ?? true) {
              setState(() {
                _loading = false;
                _failed = true;
              });
            }
          },
        ),
      )
      ..loadRequest(Uri.parse(widget.url));
  }

  Future<void> _back() async {
    if (await _controller.canGoBack()) {
      await _controller.goBack();
    } else if (mounted) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final Mate mate = widget.mate;
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(8, 8, 12, 8),
              child: Row(
                children: <Widget>[
                  IconButton(
                    onPressed: _back,
                    icon: const Icon(Icons.arrow_forward_rounded),
                    color: Colors.white70,
                  ),
                  MateAvatar(mate, size: 30),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      mate.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    tooltip: 'إعادة تحميل',
                    onPressed: () => _controller.reload(),
                    icon: const Icon(Icons.refresh_rounded, size: 20),
                    color: Colors.white38,
                  ),
                  IconButton(
                    tooltip: 'افتح في المتصفح',
                    onPressed: () => openExternal(widget.url),
                    icon: const Icon(Icons.open_in_new_rounded, size: 19),
                    color: Colors.white38,
                  ),
                ],
              ),
            ),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: _failed
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: <Widget>[
                            const Icon(Icons.wifi_off_rounded,
                                size: 44, color: Colors.white24),
                            const SizedBox(height: 14),
                            const Text(
                              'الصفحة مفتحتش',
                              style: TextStyle(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'اتأكد من النت وجرب تاني، أو افتحها في المتصفح.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                fontSize: 12,
                                color: Colors.white38,
                                height: 1.6,
                              ),
                            ),
                            const SizedBox(height: 16),
                            FilledButton(
                              onPressed: () => _controller.reload(),
                              child: const Text('جرب تاني'),
                            ),
                          ],
                        ),
                      ),
                    )
                  : WebViewWidget(controller: _controller),
            ),
          ],
        ),
      ),
    );
  }
}

// -------------------------------------------------------------- settings


class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  Set<String> _duty = <String>{'instinct'};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final SharedPreferences p = await prefs();
    final List<String> duty =
        p.getStringList(kDefaultDutyKey) ?? <String>['instinct'];
    if (!mounted) return;
    setState(() {
      _duty = duty.toSet();
      _loading = false;
    });
  }

  Future<void> _toggleDefault(Mate m, bool on) async {
    setState(() {
      if (on) {
        _duty.add(m.id);
      } else {
        _duty.remove(m.id);
      }
    });
    final SharedPreferences p = await prefs();
    await p.setStringList(kDefaultDutyKey, _duty.toList());
  }

  Future<void> _clear(String key, String label) async {
    final SharedPreferences p = await prefs();
    await p.remove(key);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('اتمسح: $label')));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الإعدادات'),
        titleTextStyle: const TextStyle(
          fontSize: 20,
          fontWeight: FontWeight.w800,
          color: Colors.white,
        ),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 6, 16, 32),
              children: <Widget>[
                const _SectionTitle('الافتراضي في المهام'),
                Container(
                  decoration: BoxDecoration(
                    color: const Color(0xFF14161F),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    children: kMates.map((Mate m) {
                      final bool on = _duty.contains(m.id);
                      return SwitchListTile(
                        value: on,
                        onChanged: (bool v) => _toggleDefault(m, v),
                        activeThumbColor: m.color,
                        secondary: MateAvatar(m, size: 34, active: on),
                        title: Text(
                          m.name,
                          style: const TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          m.role,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.white30,
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 22),
                const _SectionTitle('البيانات'),
                _SettingsRow(
                  icon: Icons.delete_sweep_rounded,
                  label: 'امسح كل الرسايل',
                  onTap: () => _clear(kMessagesKey, 'كل الرسايل'),
                ),
                const SizedBox(height: 8),
                _SettingsRow(
                  icon: Icons.playlist_remove_rounded,
                  label: 'امسح كل المهام',
                  onTap: () => _clear(kTasksKey, 'كل المهام'),
                ),
                const SizedBox(height: 22),
                const _SectionTitle('عن التطبيق'),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: const Color(0xFF14161F),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Majlis $kAppVersion',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'أربعة مساعدين في مكان واحد. الرسايل بتتنسخ وبتتفتح عند كل مساعد في تطبيقه، ومحفوظة على الجهاز.',
                        style: TextStyle(
                          fontSize: 11.5,
                          height: 1.7,
                          color: Colors.white38,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  final String text;
  const _SectionTitle(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
      child: Text(
        text,
        style: const TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: Colors.white38,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

class _SettingsRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _SettingsRow({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF14161F),
      borderRadius: BorderRadius.circular(20),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
          child: Row(
            children: <Widget>[
              Icon(icon, size: 19, color: Colors.white38),
              const SizedBox(width: 12),
              Text(label, style: const TextStyle(fontSize: 13.5)),
            ],
          ),
        ),
      ),
    );
  }
}
