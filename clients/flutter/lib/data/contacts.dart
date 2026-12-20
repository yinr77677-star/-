import 'dart:async';

import '../domain/models.dart';
import 'engine.dart';

/// Only the account and request that initiated a load may consume a page.
class ContactRequest {
  ContactRequest(this.account, this.request);
  final int account;
  final int request;
  final _results = <int, Contact>{};
  final _response = Completer<List<Contact>>();
  Future<List<Contact>> get response => _response.future;
  void accept(Packet packet) {
    if (_response.isCompleted || packet['request_id'] != request) return;
    final items = packet['items'];
    if (packet['event'] != 'contacts' ||
        packet['user_id'] != account ||
        items is! List ||
        items.length > 48 ||
        packet['done'] is! bool) {
      cancel();
      return;
    }
    for (final item in items) {
      if (item case {
        'id': final int id,
        'name': final String name,
      } when id > 0 && id != account) {
        _results[id] = (id: id, name: name);
      }
    }
    if (packet['done'] == true) {
      final sorted = _results.values.toList()
        ..sort((a, b) => a.name.compareTo(b.name));
      _results.clear();
      _response.complete(sorted);
    }
  }

  void cancel() {
    _results.clear();
    if (!_response.isCompleted) {
      _response.completeError(const EngineFailure('contacts'));
    }
  }
}
