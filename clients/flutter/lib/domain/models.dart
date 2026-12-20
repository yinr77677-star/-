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
