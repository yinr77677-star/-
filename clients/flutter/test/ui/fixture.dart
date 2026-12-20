import 'package:message_bridge/application/contract.dart';

/// Offline test double. No process, credentials, user filesystem or network.
class Fixture extends BridgePresenter {
  Fixture({this.phase = BridgePhase.panel});

  @override
  BridgePhase phase;
  @override
  BridgeStatus status = BridgeStatus.stopped;
  @override
  bool get running => status != BridgeStatus.stopped;
  @override
  String accountName = '演示账号';
  @override
  String note = '';
  @override
  String issue = '';
  @override
  String? qrUrl = 'tg://login?token=placeholder';
  @override
  bool needsPassword = false;
  @override
  bool passwordPending = false;
  @override
  String webhook =
      'https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=testing-only';
  @override
  ProxyConfig proxy = (
    mode: ProxyMode.automatic,
    host: '127.0.0.1',
    port: 7890,
  );
  @override
  GuardConfig protection = (
    switchNode: false,
    desktop: true,
    group: false,
    delay: 30,
  );
  @override
  bool filterMuted = true;
  @override
  bool keepAwake = true;
  @override
  bool launchOnLogin = false;
  @override
  int delivered = 12;
  @override
  int failed = 1;
  @override
  DateTime? lastDelivery = DateTime(2026, 5, 6, 12, 30, 52);
  @override
  DateTime? lastCheck = DateTime(2026, 5, 6, 12, 31, 1);
  @override
  int? latencyMs = 85;
  @override
  String node = '示例节点 01';
  @override
  Set<int> favorites = {81};
  @override
  List<JournalItem> logs = [
    (time: DateTime(2026), title: '投递失败', detail: '服务拒绝', issue: true),
    (time: DateTime(2026), title: '投递完成', detail: '已送达', issue: false),
  ];

  List<Contact> contacts = [(id: 81, name: '演示用户甲'), (id: 82, name: '演示用户乙')];
  String? submitted;
  int tests = 0;
  int contactsRequests = 0;
  bool quitRequested = false;

  void show(BridgePhase next) {
    phase = next;
    notifyListeners();
  }

  @override
  Future<void> initialize() async => show(BridgePhase.login);
  @override
  Future<void> quit() async => quitRequested = true;
  @override
  Future<void> refreshLogin() async {
    needsPassword = false;
    show(BridgePhase.login);
  }

  @override
  Future<void> submitPassword(String value) async {
    submitted = value;
    issue = '密码错误';
    notifyListeners();
  }

  @override
  Future<void> logout() async => refreshLogin();
  @override
  Future<void> saveWebhook(String value) async {
    webhook = value;
    if (phase == BridgePhase.target) show(BridgePhase.scope);
  }

  @override
  Future<void> testWebhook(String value) async => tests++;
  @override
  Future<void> testProxy(ProxyConfig value) async => tests++;
  @override
  Future<void> saveProxy(ProxyConfig value) async {
    proxy = value;
    notifyListeners();
  }

  @override
  Future<void> saveProtection(GuardConfig value) async {
    protection = value;
    notifyListeners();
  }

  @override
  Future<void> setFilterMuted(bool value) async {
    filterMuted = value;
    notifyListeners();
  }

  @override
  Future<void> setKeepAwake(bool value) async {
    keepAwake = value;
    notifyListeners();
  }

  @override
  Future<void> setLaunchOnLogin(bool value) async {
    launchOnLogin = value;
    notifyListeners();
  }

  @override
  Future<void> start() async {
    status = BridgeStatus.online;
    show(BridgePhase.panel);
  }

  @override
  Future<void> stop() async {
    status = BridgeStatus.stopped;
    notifyListeners();
  }

  @override
  Future<void> clearLogs() async {
    logs = [];
    notifyListeners();
  }

  @override
  Future<List<Contact>> loadContacts() async {
    contactsRequests++;
    return contacts;
  }

  @override
  Future<void> saveFavorites(Set<int> ids) async {
    favorites = ids;
    notifyListeners();
  }
}
