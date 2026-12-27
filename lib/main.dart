import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

const String kStoreKey = 'majlis_tasks_v1';

/// One of the four who can be on duty for a task.
class Mate {
  final String id;
  final String name;
  final String subtitle;
  final IconData icon;
  final Color color;
  const Mate(this.id, this.name, this.subtitle, this.icon, this.color);
}

const List<Mate> kMates = <Mate>[
  Mate('instinct', 'إنستنكت', 'أنا', Icons.bolt, Color(0xFF6366F1)),
  Mate('claude', 'كلود', 'Claude', Icons.auto_awesome, Color(0xFFD97757)),
  Mate('chatgpt', 'شات جي بي تي', 'ChatGPT', Icons.forum, Color(0xFF10A37F)),
  Mate('muse', 'ميوز', 'Muse', Icons.brush, Color(0xFF8B5CF6)),
];

Mate mateById(String id) =>
    kMates.firstWhere((Mate m) => m.id == id, orElse: () => kMates.first);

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
      id: (j['id'] as String?) ?? DateTime.now().microsecondsSinceEpoch.toString(),
      text: (j['text'] as String?) ?? '',
      onDuty: duty.map((dynamic e) => e.toString()).toSet(),
      createdAt: DateTime.tryParse((j['createdAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }
}

class TaskStore {
  static Future<List<TaskItem>> load() async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    final String? raw = prefs.getString(kStoreKey);
    if (raw == null || raw.isEmpty) return <TaskItem>[];
    try {
      final List<dynamic> list = jsonDecode(raw) as List<dynamic>;
      return list
          .map((dynamic e) => TaskItem.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return <TaskItem>[];
    }
  }

  static Future<void> save(List<TaskItem> tasks) async {
    final SharedPreferences prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      kStoreKey,
      jsonEncode(tasks.map((TaskItem t) => t.toJson()).toList()),
    );
  }
}

void main() => runApp(const MajlisApp());

class MajlisApp extends StatelessWidget {
  const MajlisApp({super.key});

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF6366F1),
      brightness: Brightness.dark,
    );
    return MaterialApp(
      title: 'مجلس',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: const Color(0xFF0E0F14),
        cardColor: const Color(0xFF181A22),
        fontFamily: null,
      ),
      builder: (BuildContext context, Widget? child) => Directionality(
        textDirection: TextDirection.rtl,
        child: child ?? const SizedBox.shrink(),
      ),
      home: const HomePage(),
    );
  }
}

String shortDate(DateTime d) =>
    '${d.day.toString().padLeft(2, '0')}/${d.month.toString().padLeft(2, '0')}/${d.year}';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  List<TaskItem> _tasks = <TaskItem>[];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final List<TaskItem> tasks = await TaskStore.load();
    tasks.sort((TaskItem a, TaskItem b) => b.createdAt.compareTo(a.createdAt));
    if (!mounted) return;
    setState(() {
      _tasks = tasks;
      _loading = false;
    });
  }

  Future<void> _persist() => TaskStore.save(_tasks);

  Future<void> _newTask() async {
    final TaskItem? created = await Navigator.of(context).push<TaskItem>(
      MaterialPageRoute<TaskItem>(
        builder: (BuildContext ctx) => const TaskEditorPage(),
      ),
    );
    if (created != null) {
      setState(() => _tasks.insert(0, created));
      await _persist();
    }
  }

  Future<void> _openTask(TaskItem task) async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (BuildContext ctx) => TaskDetailPage(
          task: task,
          onChanged: () async {
            await _persist();
            setState(() {});
          },
        ),
      ),
    );
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('مجلس'),
        centerTitle: false,
        backgroundColor: Colors.transparent,
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newTask,
        icon: const Icon(Icons.add),
        label: const Text('مهمة جديدة'),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _tasks.isEmpty
              ? const _EmptyState()
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  itemCount: _tasks.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (BuildContext ctx, int i) {
                    final TaskItem t = _tasks[i];
                    return _TaskCard(task: t, onTap: () => _openTask(t));
                  },
                ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Icon(Icons.groups_2, size: 64, color: Colors.white24),
            const SizedBox(height: 16),
            Text(
              'مفيش مهام لسه',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 8),
            Text(
              'اكتب مهمة، اختار مين هيشتغل عليها، وارجع لها في أي وقت.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Colors.white70),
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
    final List<Mate> duty = kMates.where((Mate m) => task.onDuty.contains(m.id)).toList();
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                task.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context)
                    .textTheme
                    .titleMedium
                    ?.copyWith(height: 1.5, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 12),
              Row(
                children: <Widget>[
                  ...duty.map(
                    (Mate m) => Padding(
                      padding: const EdgeInsets.only(left: 6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: m.color.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          m.name,
                          style: TextStyle(fontSize: 11, color: m.color),
                        ),
                      ),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    shortDate(task.createdAt),
                    style: const TextStyle(fontSize: 11, color: Colors.white38),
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
  const TaskEditorPage({super.key});

  @override
  State<TaskEditorPage> createState() => _TaskEditorPageState();
}

class _TaskEditorPageState extends State<TaskEditorPage> {
  final TextEditingController _controller = TextEditingController();
  final Set<String> _duty = <String>{'instinct'};

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _save() {
    final String text = _controller.text.trim();
    if (text.isEmpty) return;
    final TaskItem task = TaskItem(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      text: text,
      onDuty: Set<String>.from(_duty),
      createdAt: DateTime.now(),
    );
    Navigator.of(context).pop(task);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('مهمة جديدة'),
        actions: <Widget>[
          TextButton(
            onPressed: _save,
            child: const Text('حفظ'),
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
            decoration: InputDecoration(
              hintText: 'اكتب المهمة هنا…',
              filled: true,
              fillColor: const Color(0xFF181A22),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(16),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 24),
          Text('مين على الشغل؟', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 4),
          const Text(
            'اللي تختاره هنا هو اللي هيقوم بالمهمة.',
            style: TextStyle(color: Colors.white54, fontSize: 12),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: kMates.map((Mate m) {
              final bool on = _duty.contains(m.id);
              return FilterChip(
                selected: on,
                showCheckmark: false,
                avatar: Icon(m.icon, size: 18, color: on ? m.color : Colors.white54),
                label: Text(m.name),
                labelStyle: TextStyle(color: on ? m.color : Colors.white70),
                selectedColor: m.color.withValues(alpha: 0.18),
                backgroundColor: const Color(0xFF181A22),
                side: BorderSide(color: on ? m.color : Colors.white12),
                onSelected: (bool v) {
                  setState(() {
                    if (v) {
                      _duty.add(m.id);
                    } else {
                      _duty.remove(m.id);
                    }
                  });
                },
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

  const TaskDetailPage({super.key, required this.task, required this.onChanged});

  @override
  State<TaskDetailPage> createState() => _TaskDetailPageState();
}

class _TaskDetailPageState extends State<TaskDetailPage> {
  TaskItem get task => widget.task;

  Future<void> _launch(Mate m) async {
    await Clipboard.setData(ClipboardData(text: task.text));
    Uri uri;
    if (m.id == 'instinct') {
      uri = Uri.parse(
          'https://t.me/share/url?text=${Uri.encodeComponent(task.text)}');
    } else if (m.id == 'claude') {
      uri = Uri.parse('https://claude.ai/new?q=${Uri.encodeComponent(task.text)}');
    } else if (m.id == 'chatgpt') {
      uri = Uri.parse('https://chatgpt.com/?q=${Uri.encodeComponent(task.text)}');
    } else {
      uri = Uri.parse('https://muse.ai');
    }
    bool ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ok
              ? 'المهمة اتنسخت — الصقها عند ${m.name}'
              : 'المهمة اتنسخت. افتح ${m.name} والصقها.',
        ),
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
            icon: const Icon(Icons.copy),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: <Widget>[
          Card(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            child: Padding(
              padding: const EdgeInsets.all(18),
              child: Text(
                task.text,
                style: Theme.of(context)
                    .textTheme
                    .bodyLarge
                    ?.copyWith(height: 1.7),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Text(
              'المجلس',
              style: Theme.of(context)
                  .textTheme
                  .titleMedium
                  ?.copyWith(color: Colors.white70),
            ),
          ),
          ...kMates.map((Mate m) {
            final bool on = task.onDuty.contains(m.id);
            return Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: _MateCard(
                mate: m,
                onDuty: on,
                onOpen: () => _launch(m),
                onToggle: () => _toggle(m),
              ),
            );
          }),
        ],
      ),
    );
  }
}

class _MateCard extends StatelessWidget {
  final Mate mate;
  final bool onDuty;
  final VoidCallback onOpen;
  final VoidCallback onToggle;

  const _MateCard({
    required this.mate,
    required this.onDuty,
    required this.onOpen,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: BorderSide(
          color: onDuty ? mate.color.withValues(alpha: 0.5) : Colors.white10,
        ),
      ),
      child: InkWell(
        onTap: onOpen,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(
            children: <Widget>[
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: mate.color.withValues(alpha: onDuty ? 0.2 : 0.08),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  mate.icon,
                  color: onDuty ? mate.color : Colors.white38,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text(
                      mate.name,
                      style: const TextStyle(
                        fontWeight: FontWeight.w600,
                        fontSize: 15,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      onDuty ? 'على الشغل' : 'مستريح',
                      style: TextStyle(
                        fontSize: 12,
                        color: onDuty ? mate.color : Colors.white38,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: onDuty ? 'خلّيه يستريح' : 'خلّيه يشتغل',
                onPressed: onToggle,
                icon: Icon(
                  onDuty ? Icons.toggle_on : Icons.toggle_off,
                  color: onDuty ? mate.color : Colors.white30,
                  size: 28,
                ),
              ),
              Icon(Icons.open_in_new, size: 18, color: Colors.white24),
            ],
          ),
        ),
      ),
    );
  }
}
