import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

const base = 'https://api.mail.tm';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'بريدي',
        debugShowCheckedModeBanner: false,
        theme: ThemeData(useMaterial3: true, colorSchemeSeed: Colors.teal),
        darkTheme: ThemeData(
            useMaterial3: true,
            colorSchemeSeed: Colors.teal,
            brightness: Brightness.dark),
        builder: (c, w) =>
            Directionality(textDirection: TextDirection.rtl, child: w!),
        home: const Home(),
      );
}

class Err implements Exception {
  final String m;
  final int? code;
  Err(this.m, [this.code]);
}

String errText(Object e) {
  if (e is Err) return e.m;
  if (e is SocketException || e is http.ClientException) {
    return 'لا يوجد اتصال بالإنترنت';
  }
  if (e is TimeoutException) return 'انتهت مهلة الاتصال، حاول مجددًا';
  return 'حدث خطأ غير متوقع';
}

class Acc {
  final String id, address, password;
  Acc(this.id, this.address, this.password);
  Map<String, dynamic> toJson() =>
      {'id': id, 'address': address, 'password': password};
  factory Acc.fromJson(Map<String, dynamic> j) =>
      Acc(j['id'] as String, j['address'] as String, j['password'] as String);
}

class Api {
  static const _h = {'Content-Type': 'application/json'};
  static Map<String, String> _auth(String t) => {'Authorization': 'Bearer $t'};
  static Future<http.Response> _t(Future<http.Response> f) =>
      f.timeout(const Duration(seconds: 20));

  static Future<String> domain() async {
    final r = await _t(http.get(Uri.parse('$base/domains')));
    if (r.statusCode != 200) throw Err('تعذر جلب النطاقات (${r.statusCode})');
    final l = jsonDecode(r.body)['hydra:member'] as List;
    if (l.isEmpty) throw Err('لا توجد نطاقات متاحة حاليًا');
    return l.first['domain'] as String;
  }

  static Future<Acc> create(String user, String pass) async {
    final addr = '$user@${await domain()}';
    final r = await _t(http.post(Uri.parse('$base/accounts'),
        headers: _h, body: jsonEncode({'address': addr, 'password': pass})));
    if (r.statusCode == 201) {
      return Acc(jsonDecode(r.body)['id'] as String, addr, pass);
    }
    if (r.statusCode == 422) {
      throw Err('اسم المستخدم مستخدم مسبقًا أو غير صالح');
    }
    if (r.statusCode == 429) throw Err('طلبات كثيرة، انتظر قليلًا ثم أعد المحاولة');
    throw Err('فشل إنشاء الإيميل (${r.statusCode})');
  }

  static Future<String> token(Acc a) async {
    final r = await _t(http.post(Uri.parse('$base/token'),
        headers: _h,
        body: jsonEncode({'address': a.address, 'password': a.password})));
    if (r.statusCode == 200) return jsonDecode(r.body)['token'] as String;
    if (r.statusCode == 401) throw Err('الحساب غير موجود أو حُذف من الخادم');
    if (r.statusCode == 429) throw Err('طلبات كثيرة، انتظر قليلًا');
    throw Err('فشل تسجيل الدخول (${r.statusCode})');
  }

  static Future<List<Map<String, dynamic>>> messages(String t) async {
    final r =
        await _t(http.get(Uri.parse('$base/messages?page=1'), headers: _auth(t)));
    if (r.statusCode == 401) throw Err('انتهت الجلسة', 401);
    if (r.statusCode != 200) throw Err('فشل تحميل الرسائل (${r.statusCode})');
    final l = jsonDecode(r.body)['hydra:member'] as List;
    return l.map((e) => e as Map<String, dynamic>).toList();
  }

  static Future<Map<String, dynamic>> message(String t, String id) async {
    final r = await _t(
        http.get(Uri.parse('$base/messages/$id'), headers: _auth(t)));
    if (r.statusCode != 200) throw Err('فشل فتح الرسالة (${r.statusCode})');
    return jsonDecode(r.body) as Map<String, dynamic>;
  }

  static Future<void> remove(Acc a) async {
    final t = await token(a);
    final r = await _t(
        http.delete(Uri.parse('$base/accounts/${a.id}'), headers: _auth(t)));
    if (r.statusCode != 204 && r.statusCode != 404) {
      throw Err('فشل حذف الحساب (${r.statusCode})');
    }
  }
}

String rnd(int n, String chars) {
  final r = Random.secure();
  return List.generate(n, (_) => chars[r.nextInt(chars.length)]).join();
}

String fmt(String? s) {
  if (s == null) return '';
  try {
    final d = DateTime.parse(s).toLocal();
    String t(int n) => n.toString().padLeft(2, '0');
    return '${d.year}/${t(d.month)}/${t(d.day)} ${t(d.hour)}:${t(d.minute)}';
  } catch (_) {
    return '';
  }
}

String strip(String h) => h
    .replaceAll(
        RegExp(r'<(style|script)[^>]*>.*?</\1>',
            dotAll: true, caseSensitive: false),
        '')
    .replaceAll(RegExp(r'<br\s*/?>|</p>|</div>', caseSensitive: false), '\n')
    .replaceAll(RegExp(r'<[^>]*>'), '')
    .replaceAll('&nbsp;', ' ')
    .replaceAll('&amp;', '&')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll(RegExp(r'\n{3,}'), '\n\n')
    .trim();

void snack(BuildContext c, String m) {
  ScaffoldMessenger.of(c)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(m)));
}

void copy(BuildContext c, String t) {
  Clipboard.setData(ClipboardData(text: t));
  snack(c, 'تم النسخ');
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  List<Acc> accs = [];
  bool loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getStringList('accs') ?? [];
      accs = raw
          .map((s) => Acc.fromJson(jsonDecode(s) as Map<String, dynamic>))
          .toList();
    } catch (_) {}
    if (mounted) setState(() => loading = false);
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList(
        'accs', accs.map((a) => jsonEncode(a.toJson())).toList());
  }

  Future<void> _add() async {
    final a = await showModalBottomSheet<Acc>(
        context: context,
        isScrollControlled: true,
        builder: (_) => const CreateSheet());
    if (a == null) return;
    setState(() => accs.insert(0, a));
    await _save();
    if (mounted) snack(context, 'تم إنشاء الإيميل وحفظه');
  }

  Future<void> _delete(Acc a) async {
    final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
              title: const Text('حذف الإيميل'),
              content: const Text(
                  'سيُحذف الحساب نهائيًا من الخادم ومن جهازك ولا يمكن استرجاعه.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(c, false),
                    child: const Text('إلغاء')),
                FilledButton(
                    onPressed: () => Navigator.pop(c, true),
                    child: const Text('حذف')),
              ],
            ));
    if (ok != true) return;
    try {
      await Api.remove(a);
    } catch (e) {
      if (e is! Err) {
        if (mounted) snack(context, errText(e));
        return;
      }
    }
    setState(() => accs.removeWhere((x) => x.id == a.id));
    await _save();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('بريدي'), centerTitle: true),
      floatingActionButton: FloatingActionButton.extended(
          onPressed: _add,
          icon: const Icon(Icons.add),
          label: const Text('إيميل جديد')),
      body: loading
          ? const Center(child: CircularProgressIndicator())
          : accs.isEmpty
              ? const Center(
                  child: Padding(
                  padding: EdgeInsets.all(32),
                  child: Text(
                      'لا توجد إيميلات بعد.\nاضغط "إيميل جديد" لإنشاء إيميل بكلمة سر، وبدون حد لعدد الإيميلات.',
                      textAlign: TextAlign.center),
                ))
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 90),
                  itemCount: accs.length,
                  itemBuilder: (_, i) {
                    final a = accs[i];
                    return Card(
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => Navigator.push(
                            context,
                            MaterialPageRoute(
                                builder: (_) => Inbox(acc: a))),
                        child: Padding(
                          padding: const EdgeInsets.all(12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                const Icon(Icons.mail_outline),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(a.address,
                                        textDirection: TextDirection.ltr,
                                        style: const TextStyle(
                                            fontWeight: FontWeight.bold))),
                                IconButton(
                                    tooltip: 'نسخ الإيميل',
                                    icon: const Icon(Icons.copy, size: 20),
                                    onPressed: () => copy(context, a.address)),
                              ]),
                              Row(children: [
                                const Icon(Icons.key, size: 20),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(a.password,
                                        textDirection: TextDirection.ltr)),
                                IconButton(
                                    tooltip: 'نسخ كلمة السر',
                                    icon: const Icon(Icons.copy, size: 20),
                                    onPressed: () => copy(context, a.password)),
                                IconButton(
                                    tooltip: 'حذف',
                                    icon: const Icon(Icons.delete_outline,
                                        size: 22),
                                    onPressed: () => _delete(a)),
                              ]),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
    );
  }
}

class CreateSheet extends StatefulWidget {
  const CreateSheet({super.key});
  @override
  State<CreateSheet> createState() => _CreateSheetState();
}

class _CreateSheetState extends State<CreateSheet> {
  final u = TextEditingController(), p = TextEditingController();
  bool busy = false;
  String? error;

  @override
  void dispose() {
    u.dispose();
    p.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    var user = u.text.trim().toLowerCase();
    var pass = p.text;
    if (user.isEmpty) user = rnd(10, 'abcdefghijklmnopqrstuvwxyz0123456789');
    if (pass.isEmpty) {
      pass = rnd(14, 'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnpqrstuvwxyz23456789@#');
    }
    if (!RegExp(r'^[a-z0-9._-]+$').hasMatch(user)) {
      setState(() => error = 'اسم المستخدم: أحرف إنجليزية صغيرة وأرقام فقط');
      return;
    }
    if (pass.length < 6) {
      setState(() => error = 'كلمة السر يجب ألا تقل عن 6 أحرف');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final a = await Api.create(user, pass);
      if (mounted) Navigator.pop(context, a);
    } catch (e) {
      if (mounted) {
        setState(() {
          busy = false;
          error = errText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(
          20, 20, 20, MediaQuery.of(context).viewInsets.bottom + 20),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('إنشاء إيميل جديد',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
        const SizedBox(height: 16),
        TextField(
            controller: u,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(
                labelText: 'اسم المستخدم (اتركه فارغًا لتوليده)',
                border: OutlineInputBorder())),
        const SizedBox(height: 12),
        TextField(
            controller: p,
            textDirection: TextDirection.ltr,
            decoration: const InputDecoration(
                labelText: 'كلمة السر (اتركها فارغة لتوليدها)',
                border: OutlineInputBorder())),
        if (error != null)
          Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Text(error!,
                  style: TextStyle(color: Theme.of(context).colorScheme.error))),
        const SizedBox(height: 16),
        SizedBox(
            width: double.infinity,
            child: FilledButton(
                onPressed: busy ? null : _go,
                child: busy
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('إنشاء'))),
      ]),
    );
  }
}

class Inbox extends StatefulWidget {
  final Acc acc;
  const Inbox({super.key, required this.acc});
  @override
  State<Inbox> createState() => _InboxState();
}

class _InboxState extends State<Inbox> {
  String? token;
  List<Map<String, dynamic>> msgs = [];
  bool loading = true;
  String? error;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    _load();
    timer = Timer.periodic(const Duration(seconds: 15), (_) => _load(silent: true));
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  Future<void> _load({bool silent = false}) async {
    if (!silent && mounted) setState(() => loading = true);
    try {
      token ??= await Api.token(widget.acc);
      final m = await Api.messages(token!);
      if (!mounted) return;
      setState(() {
        msgs = m;
        error = null;
        loading = false;
      });
    } catch (e) {
      if (e is Err && e.code == 401 && token != null) {
        token = null;
        return _load(silent: silent);
      }
      if (!mounted) return;
      setState(() {
        loading = false;
        if (!silent) error = errText(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.acc;
    Widget body;
    if (loading && msgs.isEmpty) {
      body = const Center(child: CircularProgressIndicator());
    } else if (error != null && msgs.isEmpty) {
      body = Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
            padding: const EdgeInsets.all(24),
            child: Text(error!, textAlign: TextAlign.center)),
        FilledButton(onPressed: _load, child: const Text('إعادة المحاولة')),
      ]));
    } else {
      body = RefreshIndicator(
        onRefresh: () => _load(silent: true),
        child: msgs.isEmpty
            ? ListView(children: const [
                SizedBox(height: 160),
                Center(child: Text('صندوق الوارد فارغ')),
              ])
            : ListView.separated(
                itemCount: msgs.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (_, i) {
                  final m = msgs[i];
                  final f = (m['from'] as Map?) ?? {};
                  final name = ((f['name'] ?? '') as String).isNotEmpty
                      ? f['name'] as String
                      : (f['address'] ?? '') as String;
                  final seen = m['seen'] == true;
                  final w = seen ? FontWeight.normal : FontWeight.bold;
                  return ListTile(
                    leading: CircleAvatar(
                        child: Text(name.isEmpty ? '?' : name[0].toUpperCase())),
                    title: Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: w)),
                    subtitle: Text(
                        '${m['subject'] ?? ''}\n${m['intro'] ?? ''}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    trailing: Text(fmt(m['createdAt'] as String?),
                        style: const TextStyle(fontSize: 11)),
                    isThreeLine: true,
                    onTap: () async {
                      await Navigator.push(
                          context,
                          MaterialPageRoute(
                              builder: (_) => MsgPage(
                                  token: token!, id: m['id'] as String)));
                      _load(silent: true);
                    },
                  );
                }),
      );
    }
    return Scaffold(
      appBar: AppBar(
        title: Text(a.address,
            textDirection: TextDirection.ltr,
            style: const TextStyle(fontSize: 14)),
        actions: [
          IconButton(
              tooltip: 'نسخ الإيميل',
              icon: const Icon(Icons.copy),
              onPressed: () => copy(context, a.address)),
          IconButton(
              tooltip: 'تحديث',
              icon: const Icon(Icons.refresh),
              onPressed: _load),
        ],
      ),
      body: body,
    );
  }
}

class MsgPage extends StatefulWidget {
  final String token, id;
  const MsgPage({super.key, required this.token, required this.id});
  @override
  State<MsgPage> createState() => _MsgPageState();
}

class _MsgPageState extends State<MsgPage> {
  late Future<Map<String, dynamic>> f;

  @override
  void initState() {
    super.initState();
    f = Api.message(widget.token, widget.id);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الرسالة')),
      body: FutureBuilder<Map<String, dynamic>>(
        future: f,
        builder: (c, s) {
          if (s.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (s.hasError) {
            return Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(errText(s.error!)),
              const SizedBox(height: 12),
              FilledButton(
                  onPressed: () => setState(
                      () => f = Api.message(widget.token, widget.id)),
                  child: const Text('إعادة المحاولة')),
            ]));
          }
          final m = s.data!;
          final from = (m['from'] as Map?) ?? {};
          var body = ((m['text'] ?? '') as String).trim();
          if (body.isEmpty) {
            final h = m['html'];
            body = strip(h is List ? h.join('\n') : (h ?? '').toString());
          }
          if (body.isEmpty) body = '(رسالة فارغة)';
          return ListView(padding: const EdgeInsets.all(16), children: [
            Text('${m['subject'] ?? ''}',
                style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Text('من: ${from['address'] ?? ''}',
                textDirection: TextDirection.ltr),
            Text(fmt(m['createdAt'] as String?),
                style: const TextStyle(fontSize: 12)),
            const Divider(height: 24),
            SelectableText(body),
          ]);
        },
      ),
    );
  }
}
