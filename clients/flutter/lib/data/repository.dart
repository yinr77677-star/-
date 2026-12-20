import 'dart:convert';

import '../desktop/desktop.dart' show KeyValueStore;
import '../domain/models.dart';
import 'engine.dart';

const defaultProtection = (
  switchNode: false,
  desktop: true,
  group: false,
  delay: 30,
);
const defaultProxy = (mode: ProxyMode.automatic, host: '127.0.0.1', port: 7890);

class Session {
  Session(this.id, this.name, this.token);
  final int id;
  final String name;
  final String token;

  static Session? parse(Packet value) {
    final id = value['user_id'];
    final name = value['name'];
    final session = value['session'];
    if (id is! int ||
        id <= 0 ||
        name is! String ||
        session is! String ||
        session.isEmpty) {
      return null;
    }
    return Session(id, name, session);
  }

  Packet get credentials => {'session': token, 'expected_user_id': id};
  Packet get serialized => {'session': token, 'user_id': id, 'name': name};
}

final class AccountData {
  AccountData(this.session, {this.hook = '', Set<int> favorites = const {}})
    : favorites = Set.unmodifiable(favorites);
  final Session session;
  final String hook;
  final Set<int> favorites;

  AccountData copyWith({String? hook, Set<int>? favorites}) => AccountData(
    session,
    hook: hook ?? this.hook,
    favorites: favorites ?? this.favorites,
  );
}

/// Credentials, webhook and IDs use OS-protected storage only. Account names
/// are never used as filenames, preference keys, logs or notification text.
class BridgeRepository {
  BridgeRepository(this._vault, this._prefs);
  final KeyValueStore _vault;
  final KeyValueStore _prefs;
  static const _profile = 'mb.desktop.profile.v1';

  Future<AccountData?> restore() async {
    final text = await _vault.read(_profile);
    if (text == null) return null;
    final data = jsonDecode(text) as Packet;
    final session = Session.parse(data);
    if (session == null) throw const FormatException();
    final hook = data['webhook'] as String? ?? '';
    final ids = (data['ids'] as List? ?? []).cast<int>().toSet();
    if ((hook.isNotEmpty && !validHook(hook)) ||
        ids.length > 2000 ||
        ids.any((id) => id <= 0)) {
      throw const FormatException();
    }
    return AccountData(session, hook: hook, favorites: ids);
  }

  Future<void> save(AccountData data) => _vault.write(
    _profile,
    jsonEncode({
      ...data.session.serialized,
      'webhook': data.hook,
      'ids': data.favorites.toList(),
    }),
  );

  Future<void> forget(int id) async {
    await _prefs.delete('state.$id');
    await _vault.delete(_profile);
  }

  Future<Packet> _read(String key) async {
    final raw = await _prefs.read(key);
    if (raw == null) return {};
    return jsonDecode(raw) as Packet;
  }

  Future<ProxyConfig> loadProxy() async {
    final raw = await _read('proxy');
    if (raw.isEmpty) return defaultProxy;
    return (
      mode: ProxyMode.values.byName(raw['mode'] as String),
      host: raw['host'] as String,
      port: raw['port'] as int,
    );
  }

  Future<void> writeProxy(ProxyConfig proxy) => _prefs.write(
    'proxy',
    jsonEncode({
      'mode': proxy.mode.name,
      'host': proxy.host,
      'port': proxy.port,
    }),
  );

  Future<Preferences> loadState(int id) async =>
      Preferences.fromJson(await _read('state.$id'));

  Future<void> writeState(int id, Preferences prefs) =>
      _prefs.write('state.$id', jsonEncode(prefs.toJson()));

  static bool validHook(String value) => RegExp(
    r'^https://qyapi\.weixin\.qq\.com/cgi-bin/webhook/send\?key=[A-Za-z0-9._~-]{1,512}$',
  ).hasMatch(value);
}

/// Serialize asynchronous writes so an older statistic cannot overwrite a
/// stop request. A failed operation does not poison the queue.
class SerialQueue {
  Future<void> _tail = Future.value();
  Future<T> run<T>(Future<T> Function() action) {
    final future = _tail.then((_) => action());
    _tail = future.then<void>((_) {}, onError: (Object _) {});
    return future;
  }

  Future<void> get idle => _tail;
}

class Preferences {
  Preferences();
  bool confirmed = false;
  bool resume = false;
  bool muted = true;
  bool awake = true;
  GuardConfig guard = defaultProtection;
  int delivered = 0, failed = 0;
  DateTime day = DateTime.now();
  DateTime? lastDelivery;
  final logs = <JournalItem>[];

  void rollover(DateTime now) {
    if (now.year != day.year || now.month != day.month || now.day != day.day) {
      delivered = failed = 0;
      day = now;
    }
  }

  void record(String title, {String detail = '', bool issue = false}) {
    logs.insert(0, (
      time: DateTime.now(),
      title: title,
      detail: detail,
      issue: issue,
    ));
    if (logs.length > 200) logs.removeRange(200, logs.length);
  }

  Packet toJson() => {
    'confirmed': confirmed,
    'resume': resume,
    'muted': muted,
    'awake': awake,
    'switchNode': guard.switchNode,
    'desktop': guard.desktop,
    'group': guard.group,
    'delay': guard.delay,
    'delivered': delivered,
    'failed': failed,
    'day': day.toIso8601String(),
    'lastDelivery': lastDelivery?.toIso8601String(),
    'logs': [
      for (final item in logs)
        {
          'time': item.time.toIso8601String(),
          'title': item.title,
          'detail': item.detail,
          'issue': item.issue,
        },
    ],
  };

  factory Preferences.fromJson(Packet data) {
    final prefs = Preferences()
      ..confirmed = data['confirmed'] == true
      ..resume = data['resume'] == true
      ..muted = data['muted'] != false
      ..awake = data['awake'] != false
      ..guard = (
        switchNode: data['switchNode'] == true,
        desktop: data['desktop'] != false,
        group: data['group'] == true,
        delay: const [15, 30, 60, 120].contains(data['delay'])
            ? data['delay'] as int
            : 30,
      )
      ..delivered = data['delivered'] as int? ?? 0
      ..failed = data['failed'] as int? ?? 0
      ..day = DateTime.tryParse(data['day'] as String? ?? '') ?? DateTime.now()
      ..lastDelivery = DateTime.tryParse(data['lastDelivery'] as String? ?? '');
    for (final entry in (data['logs'] as List? ?? []).whereType<Packet>().take(
      200,
    )) {
      final time = DateTime.tryParse(entry['time'] as String? ?? '');
      if (time != null) {
        prefs.logs.add((
          time: time,
          title: entry['title'] as String,
          detail: entry['detail'] as String,
          issue: entry['issue'] == true,
        ));
      }
    }
    prefs.rollover(DateTime.now());
    return prefs;
  }
}
