import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

const String kAppVersion = '0.3.2';
const String kChatKey = 'majlis_chat_v3';
const String kTasksKey = 'majlis_tasks_v3';
const String kDutyKey = 'majlis_duty_v3';
const String kGeminiKeyPref = 'majlis_key_gemini';
const String kGroqKeyPref = 'majlis_key_groq';
const String kInstinctTelegram = 'https://t.me/instinct_telegram_bot';

const Color kBg = Color(0xFF0B0C11);
const Color kCard = Color(0xFF14161F);
const Color kLine = Color(0xFF1F2230);

/// Bumped whenever a key is saved or cleared, so open screens re-read storage.
final ValueNotifier<int> keysRevision = ValueNotifier<int>(0);

String cleanKey(String raw) => raw.trim().replaceAll(RegExp(r'\s'), '');

// ---------------------------------------------------------------- models

enum Provider { gemini, groq, telegram, link }

class Mate {
  final String id;
  final String name;
  final String role;
  final Provider provider;
  final String apiModel;
  final String linkUrl;
  final IconData icon;
  final Color color;
  final Color colorDark;

  const Mate(this.id, this.name, this.role, this.provider, this.apiModel,
      this.linkUrl, this.icon, this.color, this.colorDark);
}

const List<Mate> kMates = <Mate>[
  Mate('instinct', 'Instinct', 'بيجمّع الشغل وبيتابع', Provider.telegram, '', '',
      Icons.bolt_rounded, Color(0xFF7C7CFF), Color(0xFF4F46E5)),
  Mate('claude', 'Claude', 'كتابة وتحليل', Provider.link, '',
      'https://claude.ai/new', Icons.auto_awesome, Color(0xFFE08A63),
      Color(0xFFB85C38)),
  Mate('chatgpt', 'ChatGPT', 'أفكار وإجابات', Provider.link, '',
      'https://chatgpt.com/', Icons.forum_rounded, Color(0xFF10A37F),
      Color(0xFF0E8A6D)),
  Mate('muse', 'Muse', 'فيديو ومحتوى', Provider.link, '', 'https://muse.ai',
      Icons.auto_fix_high_rounded, Color(0xFFF472B6), Color(0xFFDB2777)),
  Mate('gemini', 'Gemini', 'Gemini 3.5 flash lite', Provider.gemini,
      'gemini-3.5-flash-lite', '', Icons.star_rounded, Color(0xFF5B9BFF),
      Color(0xFF2563EB)),
  Mate('gptoss', 'gpt-oss', 'openai/gpt-oss-120b', Provider.groq,
      'openai/gpt-oss-120b', '', Icons.blur_on, Color(0xFF22D3EE),
      Color(0xFF0E7490)),
  Mate('qwen', 'Qwen', 'qwen/qwen3.8-27b', Provider.groq, 'qwen/qwen3.8-27b', '',
      Icons.blur_circular, Color(0xFFB99BFF), Color(0xFF7C4DFF)),
];

Mate mateById(String id) =>
    kMates.firstWhere((Mate m) => m.id == id, orElse: () => kMates.first);

bool isAi(Mate m) => m.provider == Provider.gemini || m.provider == Provider.groq;

String providerLabel(Provider p) {
  if (p == Provider.gemini) return 'Gemini';
  if (p == Provider.groq) return 'Groq';
  return '';
}

String keyPrefFor(Provider p) =>
    p == Provider.gemini ? kGeminiKeyPref : kGroqKeyPref;

// --------------------------------------------------------------- storage

Future<SharedPreferences> prefs() => SharedPreferences.getInstance();

List<T> decodeList<T>(String? raw, T Function(Map<String, dynamic>) parse) {
  if (raw == null || raw.isEmpty) return <T>[];
  try {
    final List<dynamic> list = jsonDecode(raw) as List<dynamic>;
    return list.map((dynamic e) => parse(e as Map<String, dynamic>)).toList();
  } catch (_) {
    return <T>[];
  }
}

class ChatMessage {
  final String id;
  final String authorId; // 'me' or a mate id
  final String text;
  final DateTime ts;
  final bool error;

  ChatMessage({
    required this.id,
    required this.authorId,
    required this.text,
    required this.ts,
    this.error = false,
  });

  Map<String, dynamic> toJson() => <String, dynamic>{
        'id': id,
        'authorId': authorId,
        'text': text,
        'ts': ts.toIso8601String(),
        'error': error,
      };

  static ChatMessage fromJson(Map<String, dynamic> j) => ChatMessage(
        id: (j['id'] as String?) ??
            DateTime.now().microsecondsSinceEpoch.toString(),
        authorId: (j['authorId'] as String?) ?? 'me',
        text: (j['text'] as String?) ?? '',
        ts: DateTime.tryParse((j['ts'] as String?) ?? '') ?? DateTime.now(),
        error: (j['error'] as bool?) ?? false,
      );
}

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

// ------------------------------------------------------------- providers

class ChatFailure implements Exception {
  final String message;
  ChatFailure(this.message);
  @override
  String toString() => message;
}

String friendlyError(int code, String body) {
  if (code == 400 || code == 401 || code == 403) {
    return 'المفتاح مرفوض أو مش متظبط ($code).';
  }
  if (code == 429) {
    return 'الحد اليومي خلص ($code). جرب بعد شوية.';
  }
  if (code >= 500) {
    return 'السيرفر مش متاح دلوقتي ($code).';
  }
  final String trimmed = body.length > 120 ? body.substring(0, 120) : body;
  return 'خطأ $code: $trimmed';
}

/// history: [{'role': 'user'|'assistant', 'text': String}]
Future<String> askGemini(
    String key, String model, List<Map<String, String>> history) async {
  final List<Map<String, dynamic>> contents = <Map<String, dynamic>>[];
  for (final Map<String, String> m in history) {
    final String role = m['role'] == 'user' ? 'user' : 'model';
    if (contents.isNotEmpty && contents.last['role'] == role) {
      contents.last['parts'] = <Map<String, String>>[
        <String, String>{
          'text': '${contents.last['parts'][0]['text']}\n\n${m['text']}'
        }
      ];
    } else {
      contents.add(<String, dynamic>{
        'role': role,
        'parts': <Map<String, String>>[
          <String, String>{'text': m['text'] ?? ''}
        ],
      });
    }
  }
  final Uri url = Uri.parse(
      'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent?key=$key');
  final http.Response resp = await http
      .post(
        url,
        headers: <String, String>{
          'Content-Type': 'application/json',
          'x-goog-api-key': key,
        },
        body: jsonEncode(<String, dynamic>{
          'contents': contents,
          'generationConfig': <String, dynamic>{
            'temperature': 0.7,
            'maxOutputTokens': 1200
          },
        }),
      )
      .timeout(const Duration(seconds: 60));
  if (resp.statusCode != 200) {
    throw ChatFailure(
        '${friendlyError(resp.statusCode, resp.body)} — الموديل اللي اتبعت: $model');
  }
  final dynamic data = jsonDecode(utf8.decode(resp.bodyBytes));
  try {
    final List<dynamic> parts = data['candidates'][0]['content']['parts'] as List<dynamic>;
    final StringBuffer out = StringBuffer();
    for (final dynamic p in parts) {
      if (p['text'] != null) out.write(p['text']);
    }
    final String text = out.toString().trim();
    if (text.isEmpty) throw ChatFailure('رد فاضي من الموديل.');
    return text;
  } catch (_) {
    throw ChatFailure('مقدرتش أقرا الرد.');
  }
}

Future<String> askGroq(
    String key, String model, List<Map<String, String>> history) async {
  final Uri url = Uri.parse('https://api.groq.com/openai/v1/chat/completions');
  final http.Response resp = await http
      .post(
        url,
        headers: <String, String>{
          'Content-Type': 'application/json',
          'Authorization': 'Bearer $key',
        },
        body: jsonEncode(<String, dynamic>{
          'model': model,
          'temperature': 0.7,
          'max_tokens': 1200,
          'messages': history
              .map((Map<String, String> m) => <String, String>{
                    'role': m['role'] ?? 'user',
                    'content': m['text'] ?? '',
                  })
              .toList(),
        }),
      )
      .timeout(const Duration(seconds: 60));
  if (resp.statusCode != 200) {
    throw ChatFailure(
        '${friendlyError(resp.statusCode, resp.body)} — الموديل اللي اتبعت: $model');
  }
  final dynamic data = jsonDecode(utf8.decode(resp.bodyBytes));
  try {
    final String text = (data['choices'][0]['message']['content'] as String).trim();
    if (text.isEmpty) throw ChatFailure('رد فاضي من الموديل.');
    return text;
  } catch (_) {
    throw ChatFailure('مقدرتش أقرا الرد.');
  }
}

Future<bool> openUrl(String url) async {
  try {
    return await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

void main() => runApp(const MajlisApp());

class MajlisApp extends StatelessWidget {
  const MajlisApp({super.key});

  @override
  Widget build(BuildContext context) {
    final ColorScheme scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF6C63FF),
      brightness: Brightness.dark,
    ).copyWith(surface: kBg);
    return MaterialApp(
      title: 'مجلس',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: kBg,
        cardColor: kCard,
        appBarTheme: const AppBarTheme(
          backgroundColor: kBg,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
        ),
        navigationBarTheme: NavigationBarThemeData(
          backgroundColor: const Color(0xFF111320),
          indicatorColor: const Color(0xFF6C63FF).withValues(alpha: 0.22),
          elevation: 0,
          height: 66,
          labelTextStyle: WidgetStateProperty.all(
            const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
          ),
        ),
        snackBarTheme:
            const SnackBarThemeData(behavior: SnackBarBehavior.floating),
        filledButtonTheme: FilledButtonThemeData(
          style: FilledButton.styleFrom(
            backgroundColor: const Color(0xFF4F46E5),
            foregroundColor: Colors.white,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          ),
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

class MateAvatar extends StatelessWidget {
  final Mate mate;
  final double size;
  final bool active;

  const MateAvatar(this.mate, {super.key, this.size = 40, this.active = true});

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
                  mate.colorDark.withValues(alpha: 0.30),
                  mate.colorDark.withValues(alpha: 0.16),
                ],
        ),
        boxShadow: active
            ? <BoxShadow>[
                BoxShadow(
                  color: mate.color.withValues(alpha: 0.25),
                  blurRadius: size * 0.3,
                  offset: Offset(0, size * 0.1),
                )
              ]
            : null,
      ),
      child: Icon(
        mate.icon,
        size: size * 0.5,
        color: active ? Colors.white : Colors.white30,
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
        children: <Widget>[
          ChatPage(onOpenSettings: () => setState(() => _index = 2)),
          const TasksPage(),
          const SettingsPage(),
        ],
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _index,
        onDestinationSelected: (int i) => setState(() => _index = i),
        destinations: const <NavigationDestination>[
          NavigationDestination(
            icon: Icon(Icons.forum_outlined),
            selectedIcon: Icon(Icons.forum_rounded),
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
  final VoidCallback onOpenSettings;
  const ChatPage({super.key, required this.onOpenSettings});

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final TextEditingController _input = TextEditingController();
  final ScrollController _scroll = ScrollController();
  List<ChatMessage> _messages = <ChatMessage>[];
  Set<String> _duty = <String>{'gemini', 'gptoss', 'qwen'};
  Set<String> _pending = <String>{};
  String _geminiKey = '';
  String _groqKey = '';
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    keysRevision.addListener(_reloadKeys);
    _load();
  }

  @override
  void dispose() {
    keysRevision.removeListener(_reloadKeys);
    _input.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _reloadKeys() async {
    final SharedPreferences p = await prefs();
    if (!mounted) return;
    setState(() {
      _geminiKey = p.getString(kGeminiKeyPref) ?? '';
      _groqKey = p.getString(kGroqKeyPref) ?? '';
    });
  }

  Future<void> _load() async {
    final SharedPreferences p = await prefs();
    final List<ChatMessage> msgs =
        decodeList<ChatMessage>(p.getString(kChatKey), ChatMessage.fromJson);
    if (!mounted) return;
    setState(() {
      _messages = msgs;
      _duty =
          (p.getStringList(kDutyKey) ?? <String>['gemini', 'gptoss', 'qwen']).toSet();
      _geminiKey = p.getString(kGeminiKeyPref) ?? '';
      _groqKey = p.getString(kGroqKeyPref) ?? '';
      _loading = false;
    });
    _jumpToBottom();
  }

  Future<void> _save() async {
    final SharedPreferences p = await prefs();
    await p.setString(
      kChatKey,
      jsonEncode(_messages.map((ChatMessage m) => m.toJson()).toList()),
    );
  }

  void _jumpToBottom() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) {
        _scroll.animateTo(
          _scroll.position.maxScrollExtent,
          duration: const Duration(milliseconds: 250),
          curve: Curves.easeOut,
        );
      }
    });
  }

  bool _hasKey(Mate m) =>
      m.provider == Provider.gemini ? _geminiKey.isNotEmpty : _groqKey.isNotEmpty;

  List<Map<String, String>> _historyFor() {
    final List<ChatMessage> recent = _messages.length > 24
        ? _messages.sublist(_messages.length - 24)
        : _messages;
    final List<Map<String, String>> out = <Map<String, String>>[];
    for (final ChatMessage m in recent) {
      if (m.error) continue;
      if (m.authorId == 'me') {
        out.add(<String, String>{'role': 'user', 'text': m.text});
      } else {
        final Mate a = mateById(m.authorId);
        out.add(<String, String>{
          'role': 'assistant',
          'text': '${a.name}: ${m.text}'
        });
      }
    }
    return out;
  }

  Future<void> _send() async {
    final String text = _input.text.trim();
    if (text.isEmpty) return;
    final SharedPreferences fresh = await prefs();
    _geminiKey = fresh.getString(kGeminiKeyPref) ?? '';
    _groqKey = fresh.getString(kGroqKeyPref) ?? '';
    final List<Mate> workers =
        kMates.where((Mate m) => isAi(m) && _duty.contains(m.id)).toList();
    setState(() {
      _messages.add(ChatMessage(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        authorId: 'me',
        text: text,
        ts: DateTime.now(),
      ));
      _input.clear();
    });
    await _save();
    _jumpToBottom();
    if (workers.isEmpty) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('مفيش موديل على الشغل — دوس على الأفاتار عشان تشغّله')),
      );
      return;
    }
    final List<Map<String, String>> history = _historyFor();
    setState(() => _pending = workers.map((Mate m) => m.id).toSet());
    for (final Mate mate in workers) {
      unawaited(_ask(mate, history));
    }
  }

  Future<void> _ask(Mate mate, List<Map<String, String>> history) async {
    if (!_hasKey(mate)) {
      _addReply(
        mate,
        'محتاج مفتاح ${providerLabel(mate.provider)} في الإعدادات عشان أرد.',
        error: true,
      );
      return;
    }
    try {
      final String text = mate.provider == Provider.gemini
          ? await askGemini(_geminiKey, mate.apiModel, history)
          : await askGroq(_groqKey, mate.apiModel, history);
      _addReply(mate, text);
    } catch (e) {
      _addReply(mate, e is ChatFailure ? e.message : 'حصلت مشكلة في الاتصال.',
          error: true);
    }
  }

  void _addReply(Mate mate, String text, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _messages.add(ChatMessage(
        id: DateTime.now().microsecondsSinceEpoch.toString(),
        authorId: mate.id,
        text: text,
        ts: DateTime.now(),
        error: error,
      ));
      _pending.remove(mate.id);
    });
    _save();
    _jumpToBottom();
  }

  Future<void> _toggleDuty(Mate m) async {
    setState(() {
      if (_duty.contains(m.id)) {
        _duty.remove(m.id);
      } else {
        _duty.add(m.id);
      }
    });
    final SharedPreferences p = await prefs();
    await p.setStringList(kDutyKey, _duty.toList());
  }

  Future<void> _sendToInstinct() async {
    if (_messages.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('الشات فاضي لسه')),
      );
      return;
    }
    final StringBuffer sb = StringBuffer();
    for (final ChatMessage m in _messages) {
      final String who = m.authorId == 'me' ? 'أنا' : mateById(m.authorId).name;
      sb.writeln('$who: ${m.text}');
      sb.writeln();
    }
    String body = sb.toString().trim();
    if (body.length > 3000) {
      body = body.substring(body.length - 3000);
    }
    await Clipboard.setData(ClipboardData(text: body));
    final bool ok =
        await openUrl('$kInstinctTelegram?text=${Uri.encodeComponent(body)}');
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(ok ? 'الشات اتنسخ واتفتح في تليجرام' : 'الشات اتنسخ')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final int onDuty =
        kMates.where((Mate m) => isAi(m) && _duty.contains(m.id)).length;
    final bool anyKeyMissing = kMates
        .where((Mate m) => isAi(m) && _duty.contains(m.id))
        .any((Mate m) => !_hasKey(m));
    final List<Mate> waiting =
        kMates.where((Mate m) => _pending.contains(m.id)).toList();
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: <Widget>[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: Row(
                children: <Widget>[
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: <Widget>[
                        const Text(
                          'مجلس',
                          style: TextStyle(
                              fontSize: 21, fontWeight: FontWeight.w800),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          onDuty == 0
                              ? 'مفيش موديل على الشغل'
                              : '$onDuty على الشغل — كلهم بيشوفوا الشات',
                          style: const TextStyle(
                              fontSize: 11.5, color: Colors.white38),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'ابعت الشات لإنستنكت',
                    onPressed: _sendToInstinct,
                    icon: const Icon(Icons.send_rounded, size: 20),
                    color: Colors.white54,
                  ),
                ],
              ),
            ),
            SizedBox(
              height: 84,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                itemCount: kMates.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (BuildContext ctx, int i) {
                  final Mate m = kMates[i];
                  final bool on = !isAi(m) || _duty.contains(m.id);
                  return GestureDetector(
                    onTap: () {
                      if (m.provider == Provider.telegram) {
                        _sendToInstinct();
                      } else if (m.provider == Provider.link) {
                        openUrl(m.linkUrl);
                      } else {
                        _toggleDuty(m);
                      }
                    },
                    child: Column(
                      children: <Widget>[
                        MateAvatar(m, size: 42, active: on),
                        const SizedBox(height: 5),
                        Text(
                          m.name,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: on ? FontWeight.w700 : FontWeight.w500,
                            color: on ? Colors.white : Colors.white30,
                          ),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (anyKeyMissing)
              GestureDetector(
                onTap: widget.onOpenSettings,
                child: Container(
                  margin: const EdgeInsets.fromLTRB(16, 2, 16, 8),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF3B2A12),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFB07A2B)),
                  ),
                  child: const Row(
                    children: <Widget>[
                      Icon(Icons.key_rounded, size: 16, color: Color(0xFFE0A458)),
                      SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'حط مفاتيح Gemini و Groq في الإعدادات عشان الموديلات ترد',
                          style: TextStyle(
                              fontSize: 11.5, color: Color(0xFFF0C08A)),
                        ),
                      ),
                      Icon(Icons.chevron_left_rounded,
                          size: 18, color: Color(0xFFE0A458)),
                    ],
                  ),
                ),
              ),
            const Divider(height: 1, color: kLine),
            Expanded(
              child: _loading
                  ? const Center(child: CircularProgressIndicator())
                  : _messages.isEmpty && waiting.isEmpty
                      ? const _ChatEmpty()
                      : ListView.builder(
                          controller: _scroll,
                          padding: const EdgeInsets.fromLTRB(14, 14, 14, 10),
                          itemCount: _messages.length + waiting.length,
                          itemBuilder: (BuildContext ctx, int i) {
                            if (i < _messages.length) {
                              return _Bubble(message: _messages[i]);
                            }
                            final int idx = i - _messages.length;
                            if (idx >= waiting.length) {
                              return const SizedBox.shrink();
                            }
                            return _TypingBubble(mate: waiting[idx]);
                          },
                        ),
            ),
            _Composer(controller: _input, onSend: _send),
          ],
        ),
      ),
    );
  }
}

class _ChatEmpty extends StatelessWidget {
  const _ChatEmpty();

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 36),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: kMates
                  .where(isAi)
                  .map((Mate m) => Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: MateAvatar(m, size: 44),
                      ))
                  .toList(),
            ),
            const SizedBox(height: 18),
            const Text(
              'اكتب مرة واحدة، الكل يرد',
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),
            const Text(
              'كل موديل على الشغل بيشوف الشات كله ويرد في نفس المكان.',
              textAlign: TextAlign.center,
              style:
                  TextStyle(fontSize: 12.5, height: 1.6, color: Colors.white38),
            ),
          ],
        ),
      ),
    );
  }
}

class _Bubble extends StatelessWidget {
  final ChatMessage message;
  const _Bubble({required this.message});

  @override
  Widget build(BuildContext context) {
    final bool mine = message.authorId == 'me';
    final Mate mate = mine ? kMates.first : mateById(message.authorId);
    final Color tint = message.error ? const Color(0xFFE28B8B) : mate.color;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment:
            mine ? MainAxisAlignment.start : MainAxisAlignment.end,
        children: <Widget>[
          if (!mine)
            Padding(
              padding: const EdgeInsets.only(left: 8),
              child: MateAvatar(mate, size: 30),
            ),
          Flexible(
            child: Container(
              constraints: const BoxConstraints(maxWidth: 300),
              padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
              decoration: BoxDecoration(
                color: mine ? const Color(0xFF2A2C55) : kCard,
                borderRadius: BorderRadius.only(
                  topLeft: const Radius.circular(18),
                  topRight: const Radius.circular(18),
                  bottomLeft: Radius.circular(mine ? 18 : 6),
                  bottomRight: Radius.circular(mine ? 6 : 18),
                ),
                border: Border.all(
                  color: mine
                      ? const Color(0xFF6C63FF).withValues(alpha: 0.35)
                      : tint.withValues(alpha: message.error ? 0.5 : 0.22),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  if (!mine)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        mate.name,
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: tint,
                        ),
                      ),
                    ),
                  Text(
                    message.text,
                    style: const TextStyle(fontSize: 13.5, height: 1.6),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    hhmm(message.ts),
                    style: const TextStyle(fontSize: 9.5, color: Colors.white24),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TypingBubble extends StatelessWidget {
  final Mate mate;
  const _TypingBubble({required this.mate});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.only(left: 8),
            child: MateAvatar(mate, size: 30),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: kCard,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(18),
                topRight: Radius.circular(18),
                bottomLeft: Radius.circular(6),
                bottomRight: Radius.circular(18),
              ),
              border: Border.all(color: mate.color.withValues(alpha: 0.22)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Text(
                  '${mate.name} بيكتب',
                  style: TextStyle(fontSize: 11, color: mate.color),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(
                    strokeWidth: 1.6,
                    color: mate.color,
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

class _Composer extends StatelessWidget {
  final TextEditingController controller;
  final Future<void> Function() onSend;

  const _Composer({required this.controller, required this.onSend});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
        decoration: const BoxDecoration(
          color: kBg,
          border: Border(top: BorderSide(color: kLine)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: <Widget>[
            Expanded(
              child: TextField(
                controller: controller,
                minLines: 1,
                maxLines: 4,
                textInputAction: TextInputAction.send,
                onSubmitted: (_) => onSend(),
                style: const TextStyle(fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: 'اكتب رسالة…',
                  hintStyle:
                      const TextStyle(color: Colors.white30, fontSize: 13.5),
                  filled: true,
                  fillColor: kCard,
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
              onTap: onSend,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: const LinearGradient(
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                    colors: <Color>[Color(0xFF7C7CFF), Color(0xFF4F46E5)],
                  ),
                ),
                child:
                    const Icon(Icons.send_rounded, size: 19, color: Colors.white),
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
    if (!mounted) return;
    setState(() {
      _tasks = tasks;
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
        builder: (BuildContext ctx) => const TaskEditorPage(),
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
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: <Widget>[
                        Icon(Icons.checklist_rounded,
                            size: 58, color: Colors.white12),
                        SizedBox(height: 14),
                        Text(
                          'مفيش مهام لسه',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w700),
                        ),
                        SizedBox(height: 8),
                        Text(
                          'اكتب مهمة، اختار مين هيشتغل عليها، وارجع لها في أي وقت.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                              fontSize: 12.5,
                              color: Colors.white38,
                              height: 1.6),
                        ),
                      ],
                    ),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 96),
                  itemCount: _tasks.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 10),
                  itemBuilder: (BuildContext ctx, int i) {
                    final TaskItem t = _tasks[i];
                    return Material(
                      color: kCard,
                      borderRadius: BorderRadius.circular(20),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(20),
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
                        child: Padding(
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                t.text,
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
                                  ...kMates
                                      .where(
                                          (Mate m) => t.onDuty.contains(m.id))
                                      .take(5)
                                      .map((Mate m) => Padding(
                                            padding:
                                                const EdgeInsets.only(left: 6),
                                            child: MateAvatar(m, size: 26),
                                          )),
                                  const Spacer(),
                                  Text(
                                    shortDate(t.createdAt),
                                    style: const TextStyle(
                                        fontSize: 10.5, color: Colors.white24),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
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
  final Set<String> _duty = <String>{'gemini', 'gptoss', 'qwen'};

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
            child:
                const Text('حفظ', style: TextStyle(fontWeight: FontWeight.w700)),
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
            style: const TextStyle(fontSize: 14, height: 1.6),
            decoration: InputDecoration(
              hintText: 'اكتب المهمة هنا…',
              hintStyle: const TextStyle(color: Colors.white30, fontSize: 14),
              filled: true,
              fillColor: kCard,
              contentPadding: const EdgeInsets.all(16),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(20),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 24),
          const Text('مين على الشغل؟',
              style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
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
                    color: on ? m.color.withValues(alpha: 0.16) : kCard,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(
                      color:
                          on ? m.color.withValues(alpha: 0.6) : Colors.white10,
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

  const TaskDetailPage({super.key, required this.task, required this.onChanged});

  @override
  State<TaskDetailPage> createState() => _TaskDetailPageState();
}

class _TaskDetailPageState extends State<TaskDetailPage> {
  TaskItem get task => widget.task;

  Future<void> _act(Mate m) async {
    await Clipboard.setData(ClipboardData(text: task.text));
    if (m.provider == Provider.telegram) {
      final bool ok = await openUrl(
          '$kInstinctTelegram?text=${Uri.encodeComponent(task.text)}');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content:
                Text(ok ? 'المهمة اتفتحت في تليجرام' : 'المهمة اتنسخت')),
      );
      return;
    }
    if (m.provider == Provider.link) {
      await openUrl(m.linkUrl);
      return;
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('المهمة اتنسخت — ابعتها في الشات')),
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
              color: kCard,
              borderRadius: BorderRadius.circular(20),
            ),
            child:
                Text(task.text, style: const TextStyle(fontSize: 14, height: 1.7)),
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
              child: Material(
                color: kCard,
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  onTap: () => _act(m),
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: on
                            ? m.color.withValues(alpha: 0.35)
                            : Colors.white.withValues(alpha: 0.06),
                      ),
                    ),
                    child: Row(
                      children: <Widget>[
                        MateAvatar(m, size: 42, active: on),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text(
                                m.name,
                                style: const TextStyle(
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                on ? 'على الشغل' : 'مستريح',
                                style: TextStyle(
                                  fontSize: 11.5,
                                  color: on ? m.color : Colors.white30,
                                ),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          tooltip: on ? 'خلّيه يستريح' : 'خلّيه يشتغل',
                          onPressed: () => _toggle(m),
                          icon: Icon(
                            on
                                ? Icons.toggle_on_rounded
                                : Icons.toggle_off_rounded,
                            color: on ? m.color : Colors.white24,
                            size: 30,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          }),
        ],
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
  final TextEditingController _gemini = TextEditingController();
  final TextEditingController _groq = TextEditingController();
  Set<String> _duty = <String>{'gemini', 'gptoss', 'qwen'};
  bool _loading = true;
  bool _geminiSaved = false;
  bool _groqSaved = false;
  Provider? _testing;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _gemini.dispose();
    _groq.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    final SharedPreferences p = await prefs();
    final String g = p.getString(kGeminiKeyPref) ?? '';
    final String q = p.getString(kGroqKeyPref) ?? '';
    if (!mounted) return;
    setState(() {
      _gemini.text = g;
      _groq.text = q;
      _geminiSaved = g.isNotEmpty;
      _groqSaved = q.isNotEmpty;
      _duty =
          (p.getStringList(kDutyKey) ?? <String>['gemini', 'gptoss', 'qwen'])
              .toSet();
      _loading = false;
    });
  }

  Future<void> _saveKey(Provider provider) async {
    final SharedPreferences p = await prefs();
    final String value =
        cleanKey(provider == Provider.gemini ? _gemini.text : _groq.text);
    if (value.isEmpty) {
      await p.remove(keyPrefFor(provider));
    } else {
      await p.setString(keyPrefFor(provider), value);
    }
    keysRevision.value++;
    if (!mounted) return;
    setState(() {
      if (provider == Provider.gemini) {
        _geminiSaved = value.isNotEmpty;
      } else {
        _groqSaved = value.isNotEmpty;
      }
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(value.isEmpty
            ? 'اتمسح المفتاح'
            : 'المفتاح اتحفظ على الجهاز (${value.length} حرف)'),
      ),
    );
  }

  Future<void> _testKey(Provider provider) async {
    final String key =
        cleanKey(provider == Provider.gemini ? _gemini.text : _groq.text);
    if (key.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('حط المفتاح الأول')),
      );
      return;
    }
    setState(() => _testing = provider);
    String result;
    bool ok = false;
    try {
      if (provider == Provider.gemini) {
        await askGemini(key, 'gemini-3.5-flash-lite',
            <Map<String, String>>[
              <String, String>{'role': 'user', 'text': 'قول تمام'}
            ]);
      } else {
        await askGroq(key, 'openai/gpt-oss-120b', <Map<String, String>>[
          <String, String>{'role': 'user', 'text': 'قول تمام'}
        ]);
      }
      ok = true;
      result = 'الطول ${key.length} حرف — المفتاح شغال والموديل رد.';
    } catch (e) {
      result = 'الطول ${key.length} حرف — ${e.toString()}';
    }
    if (!mounted) return;
    setState(() => _testing = null);
    showDialog<void>(
      context: context,
      builder: (BuildContext ctx) => AlertDialog(
        backgroundColor: kCard,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(
          children: <Widget>[
            Icon(ok ? Icons.check_circle_rounded : Icons.error_outline_rounded,
                color: ok ? const Color(0xFF2BC4A0) : const Color(0xFFE28B8B),
                size: 20),
            const SizedBox(width: 8),
            Text(ok ? 'شغال' : 'مش شغال',
                style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w700)),
          ],
        ),
        content: Text(result,
            style: const TextStyle(fontSize: 12.5, height: 1.6)),
        actions: <Widget>[
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('تمام'),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleDuty(Mate m, bool on) async {
    setState(() {
      if (on) {
        _duty.add(m.id);
      } else {
        _duty.remove(m.id);
      }
    });
    final SharedPreferences p = await prefs();
    await p.setStringList(kDutyKey, _duty.toList());
  }

  Future<void> _clear(String key, String label) async {
    final SharedPreferences p = await prefs();
    await p.remove(key);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('اتمسح: $label')));
  }

  Widget _keyField({
    required String label,
    required String hint,
    required TextEditingController controller,
    required Provider provider,
    required bool saved,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: kCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: saved
              ? const Color(0xFF2BC4A0).withValues(alpha: 0.35)
              : Colors.white10,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(label,
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(width: 8),
              if (saved)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2BC4A0).withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    'محفوظ · ${controller.text.trim().length} حرف',
                    style: const TextStyle(
                        fontSize: 9.5, color: Color(0xFF2BC4A0)),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          TextField(
            controller: controller,
            obscureText: true,
            autocorrect: false,
            enableSuggestions: false,
            style: const TextStyle(fontSize: 12.5),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: const TextStyle(color: Colors.white24, fontSize: 12),
              isDense: true,
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
              filled: true,
              fillColor: const Color(0xFF0F1119),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: <Widget>[
              FilledButton(
                onPressed: () => _saveKey(provider),
                child: const Text('حفظ', style: TextStyle(fontSize: 12.5)),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                onPressed: _testing == null ? () => _testKey(provider) : null,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white70,
                  side: const BorderSide(color: kLine),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                ),
                child: _testing == provider
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Text('اختبار', style: TextStyle(fontSize: 12.5)),
              ),
              const SizedBox(width: 4),
              TextButton(
                onPressed: () {
                  controller.clear();
                  _saveKey(provider);
                },
                child: const Text('امسح', style: TextStyle(fontSize: 12.5)),
              ),
            ],
          ),
        ],
      ),
    );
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
                const _SectionTitle('مفاتيح الموديلات'),
                const Padding(
                  padding: EdgeInsets.only(bottom: 10),
                  child: Text(
                    'بتتخزن على الموبايل بس، ومش بتتبعت لأي مكان غير سيرفر الموديل نفسه.',
                    style: TextStyle(
                        fontSize: 11, color: Colors.white38, height: 1.6),
                  ),
                ),
                _keyField(
                  label: 'Gemini',
                  hint: 'مفتاح Google AI Studio',
                  controller: _gemini,
                  provider: Provider.gemini,
                  saved: _geminiSaved,
                ),
                const SizedBox(height: 10),
                _keyField(
                  label: 'Groq',
                  hint: 'مفتاح Groq (لـ gpt-oss و Qwen)',
                  controller: _groq,
                  provider: Provider.groq,
                  saved: _groqSaved,
                ),
                const SizedBox(height: 22),
                const _SectionTitle('مين على الشغل'),
                Container(
                  decoration: BoxDecoration(
                    color: kCard,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(
                    children: kMates.map((Mate m) {
                      final bool on = !isAi(m) || _duty.contains(m.id);
                      return SwitchListTile(
                        value: on,
                        onChanged:
                            isAi(m) ? (bool v) => _toggleDuty(m, v) : null,
                        activeThumbColor: m.color,
                        secondary: MateAvatar(m, size: 32, active: on),
                        title: Text(
                          m.name,
                          style: const TextStyle(
                              fontSize: 13.5, fontWeight: FontWeight.w600),
                        ),
                        subtitle: Text(
                          isAi(m)
                              ? m.role
                              : (m.provider == Provider.telegram
                                  ? 'بيتبعت له الشات في تليجرام'
                                  : 'بيفتح ${Uri.parse(m.linkUrl).host}'),
                          style: const TextStyle(
                              fontSize: 10.5, color: Colors.white30),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 22),
                const _SectionTitle('البيانات'),
                _RowButton(
                  icon: Icons.delete_sweep_rounded,
                  label: 'امسح الشات',
                  onTap: () => _clear(kChatKey, 'الشات'),
                ),
                const SizedBox(height: 8),
                _RowButton(
                  icon: Icons.playlist_remove_rounded,
                  label: 'امسح المهام',
                  onTap: () => _clear(kTasksKey, 'المهام'),
                ),
                const SizedBox(height: 22),
                const _SectionTitle('عن التطبيق'),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: kCard,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Text(
                        'Majlis $kAppVersion',
                        style: TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w700),
                      ),
                      SizedBox(height: 6),
                      Text(
                        'شات واحد، وكل موديل على الشغل بيرد في نفس المكان وبيشوف كلام التانيين.',
                        style: TextStyle(
                            fontSize: 11.5, height: 1.7, color: Colors.white38),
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
        ),
      ),
    );
  }
}

class _RowButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _RowButton(
      {required this.icon, required this.label, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: kCard,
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
