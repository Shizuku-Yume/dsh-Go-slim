import 'dart:convert';

import 'package:dsh_client/dsh_client.dart';

typedef MutsumiReaction = ({String emoji, String by, int ts});
typedef ReactionTarget = ({List<MutsumiReaction> items, Future<void> Function(String emoji) toggle});

/// One live conversation. Use the already authenticated connection, including
/// its SSH Host override and cookie. A new connection probes the plugin anew.
class MutsumiReactions {
  MutsumiReactions(
    this.carrier,
    this.sessionId, {
    required this.isCurrent,
    required this.changed,
    required this.failed,
  });

  final DshHttpCarrier carrier;
  final String sessionId;
  final bool Function() isCurrent;
  final void Function() changed;
  final void Function(Object error) failed;

  static const _path = '/api/mutsumi/reactions';
  static final _absent = Expando<bool>();
  final _items = <String, List<MutsumiReaction>>{};
  bool _probed = false;
  Future<void> _tail = Future.value();

  bool get _missing => _absent[carrier.connection] == true;

  ReactionTarget? target(String key) {
    if (!_probed || _missing) return null;
    return (items: _items[key] ?? const <MutsumiReaction>[], toggle: (emoji) => _toggle(key, emoji));
  }

  Future<void> refresh() => _enqueue(() async {
    final response = await carrier.connection.get(
      _path,
      query: {'sessionId': sessionId},
      followRedirects: false,
      maxResponseBytes: 4 * 1024 * 1024,
      timeout: const Duration(seconds: 10),
    );
    if (!isCurrent()) return;
    final body = _read(response);
    if (body == null) return;
    final items = body['items'];
    if (items is! Map<String, dynamic>) throw const DshProtocolException('表态列表格式错误');
    // Validate the entire snapshot before replacing any displayed entries.
    final snapshot = items.map((key, value) => MapEntry(key, _parse(value)));
    _items
      ..clear()
      ..addAll(snapshot);
  });

  Future<void> _toggle(String key, String emoji) => _enqueue(() async {
    final response = await carrier.connection.postBytes(
      '$_path/toggle',
      utf8.encode(jsonEncode({'sessionId': sessionId, 'targetKey': key, 'emoji': emoji, 'by': 'owner'})),
      contentType: 'application/json',
      followRedirects: false,
      maxResponseBytes: 256 * 1024,
      timeout: const Duration(seconds: 10),
    );
    if (!isCurrent()) return;
    final body = _read(response);
    if (body == null) return;
    if (body['ok'] != true || body['targetKey'] != key) throw const DshProtocolException('表态更新未获正确确认');
    _items[key] = _parse(body['reactions']);
  });

  // Never replay a toggle. Serializing the two operations also stops an
  // older list response from undoing a newer tap.
  Future<void> _enqueue(Future<void> Function() operation) => _tail = _tail.then((_) async {
    if (!isCurrent() || _missing) return;
    try {
      await operation();
    } on DshException catch (error) {
      if (isCurrent()) failed(error);
    } on FormatException {
      if (isCurrent()) failed(const DshProtocolException('表态接口未返回有效 JSON'));
    }
    if (!isCurrent()) return;
    _probed = true;
    changed();
  });

  Map<String, dynamic>? _read(DshHttpResponse response) {
    if (response.statusCode == 404) {
      _absent[carrier.connection] = true;
      return null;
    }
    // A refused request is not evidence about plugin availability, even if
    // the response body happens to name a missing route.
    if (response.statusCode != 200) throw DshHttpException(response.statusCode, '表态请求失败');
    final body = jsonDecode(utf8.decode(response.body));
    if (body
        case {'code': 'route-not-found'} || {'error': {'code': 'route-not-found'}} || {'error': 'route-not-found'}) {
      _absent[carrier.connection] = true;
      return null;
    }
    if (body is! Map<String, dynamic> || body['sessionId'] != sessionId || body['ok'] == false) {
      throw const DshProtocolException('表态响应无效或会话不匹配');
    }
    return body;
  }

  static List<MutsumiReaction> _parse(Object? value) {
    if (value is! List) throw const DshProtocolException('消息表态格式错误');
    return [
      for (final item in value)
        switch (item) {
          {'emoji': String emoji, 'by': String by, 'ts': int ts} when emoji.isNotEmpty && by.isNotEmpty => (
            emoji: emoji,
            by: by,
            ts: ts,
          ),
          _ => throw const DshProtocolException('表态记录格式错误'),
        },
    ];
  }
}
