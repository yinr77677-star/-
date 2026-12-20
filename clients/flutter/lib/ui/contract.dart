import 'package:flutter/foundation.dart';

enum BridgePhase { loading, setup, login, target, scope, panel }

enum BridgeStatus { stopped, connecting, online, retrying, failed }

enum ProxyMode { automatic, direct, http, socks5 }

typedef ProxyConfig = ({ProxyMode mode, String host, int port});
typedef GuardConfig = ({bool switchNode, bool desktop, bool group, int delay});
typedef Contact = ({int id, String name});
typedef JournalItem = ({
  DateTime time,
  String title,
  String detail,
  bool issue,
});

/// UI-facing state. Never expose sessions, application secrets or raw events.
abstract class BridgePresenter extends ChangeNotifier {
  BridgePhase get phase;
  BridgeStatus get status;
  bool get running;
  String get accountName;
  String get note;
  String get issue;
  String? get qrUrl;
  bool get needsPassword;
  bool get passwordPending;
  String get webhook;
  ProxyConfig get proxy;
  GuardConfig get protection;
  bool get filterMuted;
  bool get keepAwake;
  bool get launchOnLogin;
  int get delivered;
  int get failed;
  DateTime? get lastDelivery;
  DateTime? get lastCheck;
  int? get latencyMs;
  String get node;
  Set<int> get favorites;
  List<JournalItem> get logs;

  Future<void> initialize();
  Future<void> quit();
  Future<void> refreshLogin();
  Future<void> submitPassword(String value);
  Future<void> logout();
  Future<void> saveWebhook(String value);
  Future<void> testWebhook(String value);
  Future<void> testProxy(ProxyConfig value);
  Future<void> saveProxy(ProxyConfig value);
  Future<void> saveProtection(GuardConfig value);
  Future<void> setFilterMuted(bool value);
  Future<void> setKeepAwake(bool value);
  Future<void> setLaunchOnLogin(bool value);
  Future<void> start();
  Future<void> stop();
  Future<void> clearLogs();
  Future<List<Contact>> loadContacts();
  Future<void> saveFavorites(Set<int> ids);
}
