import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';

import '../../l10n/l10n.dart';
import '../link_status.dart';
import 'local_forward.dart';
import 'remote_shell.dart';
import 'ssh_host_config.dart';
import 'ssh_transport.dart';

/// Runs [DartSshTransport] and its [LocalForwarder] inside a dedicated
/// background [Isolate] so pure-Dart SSH crypto, MAC verification, compression
/// and channel multiplexing never contend with Flutter's UI isolate.
///
/// The [LocalForwarder] stays bound on the same `127.0.0.1:<port>` across SSH
/// reconnects inside the worker isolate; forwarded TCP sockets pipe straight to
/// SSH channels inside the worker with zero cross-isolate byte copies.
class IsolatedSshWorker {
  IsolatedSshWorker._(this._isolate, this._cmdPort, this._recv, this._exitPort, this._errPort) {
    _recv.listen(_onMessage);
    _exitPort.listen((_) => _onWorkerDead('SSH worker isolate exited'));
    _errPort.listen((err) => _onWorkerDead('SSH worker isolate error: $err'));
  }

  final Isolate _isolate;
  final SendPort _cmdPort;
  final ReceivePort _recv;
  final ReceivePort _exitPort;
  final ReceivePort _errPort;

  final _pending = <int, Completer<Object?>>{};
  final _verifiers = <int, HostKeyCheck>{};
  final _transports = <int, IsolatedSshTransport>{};
  int _nextReqId = 1;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  static Future<IsolatedSshWorker> spawn() async {
    final handshake = ReceivePort();
    final recv = ReceivePort();
    final exitPort = ReceivePort();
    final errPort = ReceivePort();
    final isolate = await Isolate.spawn(
      _sshWorkerEntry,
      <String, Object?>{
        'handshake': handshake.sendPort,
        'main': recv.sendPort,
        'locale': AppLocale.current.languageCode,
      },
      debugName: 'ssh-tunnel-worker',
      onExit: exitPort.sendPort,
      onError: errPort.sendPort,
    );
    try {
      final cmdPort = await handshake.first.timeout(const Duration(seconds: 10)) as SendPort;
      handshake.close();
      return IsolatedSshWorker._(isolate, cmdPort, recv, exitPort, errPort);
    } catch (_) {
      handshake.close();
      recv.close();
      exitPort.close();
      errPort.close();
      isolate.kill(priority: Isolate.immediate);
      rethrow;
    }
  }

  Future<IsolatedSshTransport> connect(SshConnectParams params, HostKeyCheck verifyHostKey) async {
    if (_disposed) throw StateError('SSH worker disposed');
    final reqId = _nextReqId++;
    _verifiers[reqId] = verifyHostKey;
    try {
      final res = await _call(reqId, 'connect', {
        'host': params.host,
        'port': params.port,
        'username': params.username,
        'auth': params.auth.index,
        'password': params.secrets.password,
        'privateKey': params.secrets.privateKey,
        'passphrase': params.secrets.passphrase,
        'attachToken': params.secrets.attachToken,
        'compression': params.compression,
        'connectTimeoutMs': params.connectTimeout.inMilliseconds,
      });
      final map = res as Map<Object?, Object?>;
      final id = map['transportId'] as int;
      final transport = IsolatedSshTransport._(this, id, map['windowsHost'] as bool);
      _transports[id] = transport;
      return transport;
    } finally {
      _verifiers.remove(reqId);
    }
  }

  Future<int> bindForwarder({required int remotePort, required Duration tunnelProbeTimeout}) async {
    final res = await _call(_nextReqId++, 'bindForwarder', {
      'remotePort': remotePort,
      'probeTimeoutMs': tunnelProbeTimeout.inMilliseconds,
    });
    return (res as Map<Object?, Object?>)['port'] as int;
  }

  void activateTransport(int transportId, int remotePort) {
    if (_disposed) return;
    _cmdPort.send(<String, Object?>{
      'op': 'activateTransport',
      'transportId': transportId,
      'remotePort': remotePort,
    });
  }

  void dropConnections(int? transportId) {
    if (_disposed) return;
    _cmdPort.send(<String, Object?>{
      'op': 'dropConnections',
      'transportId': transportId,
    });
  }

  Future<RemoteExecResult> _run(int transportId, String script, Duration timeout, {required bool bootstrap}) async {
    final res = await _call(_nextReqId++, bootstrap ? 'runBootstrap' : 'run', {
      'transportId': transportId,
      'script': script,
      'timeoutMs': timeout.inMilliseconds,
    });
    final map = res as Map<Object?, Object?>;
    return RemoteExecResult(
      map['exitCode'] as int?,
      map['stdout'] as String,
      map['stderr'] as String,
    );
  }

  Future<void> _ping(int transportId, Duration timeout) async {
    await _call(_nextReqId++, 'ping', {
      'transportId': transportId,
      'timeoutMs': timeout.inMilliseconds,
    });
  }

  void _closeTransport(int transportId) {
    final t = _transports.remove(transportId);
    t?._markClosed();
    if (_disposed) return;
    _cmdPort.send(<String, Object?>{'op': 'closeTransport', 'transportId': transportId});
  }

  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    final closeDone = Completer<Object?>();
    final reqId = _nextReqId++;
    _pending[reqId] = closeDone;
    try {
      _cmdPort.send(<String, Object?>{'op': 'dispose', 'id': reqId});
      await closeDone.future.timeout(const Duration(seconds: 2));
    } catch (_) {
      _isolate.kill(priority: Isolate.immediate);
    } finally {
      _pending.remove(reqId);
    }
    _failAllPending(StateError('SSH worker disposed'));
    for (final t in _transports.values.toList()) {
      t._markClosed();
    }
    _transports.clear();
    _verifiers.clear();
    _recv.close();
    _exitPort.close();
    _errPort.close();
  }

  Future<Object?> _call(int reqId, String op, Map<String, Object?> args) {
    if (_disposed) return Future.error(StateError('SSH worker disposed'));
    final c = Completer<Object?>();
    _pending[reqId] = c;
    _cmdPort.send(<String, Object?>{'op': op, 'id': reqId, ...args});
    return c.future;
  }

  void _onMessage(Object? raw) {
    if (raw is! Map) return;
    final op = raw['op'] as String?;
    switch (op) {
      case 'reply':
        final id = raw['id'] as int?;
        final c = id == null ? null : _pending.remove(id);
        if (c == null || c.isCompleted) return;
        if (raw['ok'] == true) {
          c.complete(raw['data']);
        } else {
          c.completeError(_decodeError(raw['error']));
        }
      case 'verifyHostKey':
        final reqId = raw['reqId'] as int;
        final verifyId = raw['verifyId'] as int;
        final key = PresentedHostKey(raw['type'] as String, raw['fingerprint'] as String);
        final check = _verifiers[reqId];
        unawaited(() async {
          if (check == null || _disposed) {
            if (!_disposed) {
              _cmdPort.send(<String, Object?>{'op': 'verifyHostKeyReply', 'verifyId': verifyId, 'ok': false});
            }
            return;
          }
          try {
            final ok = await check(key);
            if (!_disposed) {
              _cmdPort.send(<String, Object?>{'op': 'verifyHostKeyReply', 'verifyId': verifyId, 'ok': ok});
            }
          } catch (e) {
            if (!_disposed) {
              _cmdPort.send(<String, Object?>{
                'op': 'verifyHostKeyReply',
                'verifyId': verifyId,
                'ok': false,
                'error': _encodeError(e),
              });
            }
          }
        }());
      case 'done':
        final transportId = raw['transportId'] as int?;
        if (transportId != null) {
          _transports.remove(transportId)?._markClosed();
        }
    }
  }

  void _onWorkerDead(String detail) {
    if (_disposed) return;
    _disposed = true;
    _failAllPending(
      HostLinkError(
        HostLinkErrorKind.unreachable,
        appL10n.remoteErrSshDisconnected,
        detail: detail,
        retryable: true,
        diagnosticCode: HostLinkDiagnosticCode.sshTransportEnded,
      ),
    );
    for (final t in _transports.values.toList()) {
      t._markClosed();
    }
    _transports.clear();
    _verifiers.clear();
    _recv.close();
    _exitPort.close();
    _errPort.close();
  }

  void _failAllPending(Object error) {
    final items = _pending.values.toList();
    _pending.clear();
    for (final c in items) {
      if (!c.isCompleted) c.completeError(error);
    }
  }
}

/// Main-isolate proxy for a [DartSshTransport] living in [IsolatedSshWorker].
class IsolatedSshTransport implements SshTransport, RemoteBootstrapShell, RemotePlatformShell, SshExecTransport {
  IsolatedSshTransport._(this._worker, this.id, this.windowsHost);

  @override
  final bool windowsHost;

  final IsolatedSshWorker _worker;
  final int id;
  final _done = Completer<void>();
  bool _closed = false;

  void _markClosed() {
    _closed = true;
    if (!_done.isCompleted) _done.complete();
  }

  @override
  Future<RemoteExecResult> run(String script, {Duration timeout = const Duration(seconds: 30)}) =>
      _worker._run(id, script, timeout, bootstrap: false);

  @override
  Future<RemoteExecResult> runBootstrap(String script, {required Duration timeout}) =>
      _worker._run(id, script, timeout, bootstrap: true);

  // Agent hosts use real bidirectional channels as well as the DSH port probe.
  @override
  Future<TunnelChannel> openTunnel(String host, int port) async {
    final key = await _worker._call(_worker._nextReqId++, 'openTunnel', {
      'transportId': id, 'host': host, 'port': port,
    }) as int;
    return _TunnelProxy(_worker, key);
  }

  @override
  Future<SshExecChannel> execute(String command, {Duration timeout = const Duration(seconds: 30)}) async {
    final key = await _worker._call(_worker._nextReqId++, 'execute', {
      'transportId': id, 'command': command, 'timeoutMs': timeout.inMilliseconds,
    }) as int;
    return _ExecProxy(_worker, key);
  }

  @override
  Future<void> ping({Duration timeout = const Duration(seconds: 10)}) => _worker._ping(id, timeout);

  @override
  Future<void> get done => _done.future;

  @override
  bool get isClosed => _closed;

  @override
  void close() => _worker._closeTransport(id);
}

// Pull one chunk at a time so a paused socket/upload consumer cannot queue the
// rest of its output in the UI isolate. Writes await the real SSH channel.
class _ChannelProxy {
  _ChannelProxy(this.worker, this.key);
  final IsolatedSshWorker worker;
  final int key;

  Future<Object?> call(String method, [Object? data]) =>
      worker._call(worker._nextReqId++, 'channel', {'key': key, 'method': method, 'data': data});

  Stream<Uint8List> read(String method) async* {
    while (true) {
      final bytes = await call(method) as Uint8List?;
      if (bytes == null) return;
      yield bytes;
    }
  }
}

class _TunnelProxy extends _ChannelProxy implements TunnelChannel {
  _TunnelProxy(super.worker, super.key);
  @override
  late final Stream<Uint8List> stream = read('stdout');
  @override
  Future<void> write(List<int> bytes) async { await call('write', bytes); }
  @override
  Future<void> end() async { await call('end'); }
  @override
  void destroy() => worker._cmdPort.send({'op': 'destroyTunnel', 'key': key});
}

class _ExecProxy extends _ChannelProxy implements SshExecChannel {
  _ExecProxy(super.worker, super.key);
  @override
  late final Stream<Uint8List> stdout = read('stdout');
  @override
  late final Stream<Uint8List> stderr = read('stderr');
  @override
  int? exitCode;
  @override
  String? exitSignal;
  @override
  late final Future<void> done = _wait();
  Future<void> _wait() async {
    final exit = await call('wait') as List<Object?>;
    exitCode = exit[0] as int?;
    exitSignal = exit[1] as String?;
  }
  @override
  Future<void> write(Uint8List bytes) async { await call('write', bytes); }
  @override
  Future<void> endStdin() async { await call('end'); }
  @override
  Future<void> close() async { await call('close'); }
}

// Both v2.3.3 interfaces live entirely on the SSH isolate. No socket, key or
// platform object is transferred; only output chunks, acknowledgements and exit status.
class _WorkerChannel {
  _WorkerChannel.tunnel(TunnelChannel channel)
      : tunnel = channel, exec = null, out = StreamIterator(channel.stream), err = null;
  _WorkerChannel.exec(SshExecChannel channel)
      : exec = channel, tunnel = null, out = StreamIterator(channel.stdout), err = StreamIterator(channel.stderr);
  final TunnelChannel? tunnel;
  final SshExecChannel? exec;
  final StreamIterator<Uint8List> out;
  final StreamIterator<Uint8List>? err;

  Future<Object?> invoke(String method, Object? data) async {
    switch (method) {
      case 'stdout':
      case 'stderr':
        final iterator = method == 'stdout' ? out : err!;
        return await iterator.moveNext() ? iterator.current : null;
      case 'write':
        final bytes = data as List<int>;
        if (tunnel case final channel?) {
          await channel.write(bytes);
        } else {
          await exec!.write(bytes as Uint8List);
        }
        return null;
      case 'end':
        await (tunnel?.end() ?? exec!.endStdin());
        return null;
      case 'wait':
        await exec!.done;
        return [exec!.exitCode, exec!.exitSignal];
      case 'close':
        await exec!.close();
        return null;
      default:
        throw StateError('Invalid SSH channel method: $method');
    }
  }
}

// -----------------------------------------------------------------------------
// Error encoding across Isolate boundary
// -----------------------------------------------------------------------------

Map<String, Object?> _encodeError(Object e) {
  if (e is HostLinkError) {
    return <String, Object?>{
      'type': 'HostLinkError',
      'kind': e.kind.index,
      'message': e.message,
      'detail': e.detail,
      'retryable': e.retryable,
      'diagnosticCode': e.diagnosticCode?.index,
    };
  }
  if (e is SshExecClosed) return <String, Object?>{'type': 'SshExecClosed'};
  if (e is TunnelRefused) {
    return <String, Object?>{'type': 'TunnelRefused', 'detail': '${e.cause ?? ''}'};
  }
  if (e is TimeoutException) {
    return <String, Object?>{
      'type': 'TimeoutException',
      'message': e.message,
      'durationMs': e.duration?.inMilliseconds,
    };
  }
  return <String, Object?>{'type': 'Other', 'message': '$e'};
}

Object _decodeError(Object? raw) {
  if (raw is! Map) return StateError('$raw');
  switch (raw['type']) {
    case 'HostLinkError':
      final kindIdx = raw['kind'] as int;
      final diagIdx = raw['diagnosticCode'] as int?;
      return HostLinkError(
        HostLinkErrorKind.values[kindIdx],
        raw['message'] as String,
        detail: raw['detail'] as String?,
        retryable: raw['retryable'] == true,
        diagnosticCode: diagIdx == null ? null : HostLinkDiagnosticCode.values[diagIdx],
      );
    case 'SshExecClosed':
      return const SshExecClosed();
    case 'TunnelRefused':
      return TunnelRefused(raw['detail']);
    case 'TimeoutException':
      final ms = raw['durationMs'] as int?;
      return TimeoutException(raw['message'] as String?, ms == null ? null : Duration(milliseconds: ms));
    default:
      return StateError('${raw['message'] ?? raw}');
  }
}

// -----------------------------------------------------------------------------
// Worker isolate entrypoint
// -----------------------------------------------------------------------------

void _sshWorkerEntry(Map<String, Object?> init) {
  final handshake = init['handshake'] as SendPort;
  final mainPort = init['main'] as SendPort;
  AppLocale.use(AppLocale.all.firstWhere((locale) => locale.languageCode == init['locale']));

  final cmdRecv = ReceivePort();
  handshake.send(cmdRecv.sendPort);

  final transports = <int, DartSshTransport>{};
  final verifyPending = <int, Completer<Map<Object?, Object?>>>{};
  final channels = <int, _WorkerChannel>{};
  int nextChannel = 1;
  int nextTransportId = 1;
  int nextVerifyId = 1;

  DartSshTransport? activeTransport;
  int? activeTransportId;
  Completer<DartSshTransport> ready = Completer<DartSshTransport>();
  LocalForwarder? forwarder;
  int? targetPort;
  Duration probeTimeout = const Duration(seconds: 10);
  var disposed = false;

  void replyOk(int id, [Object? data]) {
    mainPort.send(<String, Object?>{'op': 'reply', 'id': id, 'ok': true, 'data': data});
  }

  void replyErr(int id, Object err) {
    mainPort.send(<String, Object?>{'op': 'reply', 'id': id, 'ok': false, 'error': _encodeError(err)});
  }

  Future<TunnelChannel> openChannel() async {
    if (disposed) throw StateError('worker disposed');
    final transport = activeTransport ?? await ready.future.timeout(const Duration(seconds: 20));
    if (disposed) throw StateError('worker disposed');
    final port = targetPort;
    if (port == null) throw StateError('no remote endpoint yet');
    var abandoned = false;
    try {
      return await transport
          .openTunnel('127.0.0.1', port)
          .then((channel) {
            if (abandoned || disposed || !identical(transport, activeTransport)) {
              channel.destroy();
              throw StateError('SSH channel no longer active');
            }
            return channel;
          })
          .timeout(probeTimeout);
    } catch (_) {
      abandoned = true;
      rethrow;
    }
  }

  cmdRecv.listen((raw) {
    if (raw is! Map) return;
    final op = raw['op'] as String?;
    switch (op) {
      case 'verifyHostKeyReply':
        final vid = raw['verifyId'] as int?;
        final c = vid == null ? null : verifyPending.remove(vid);
        if (c != null && !c.isCompleted) c.complete(raw);
      case 'connect':
        final reqId = raw['id'] as int;
        unawaited(() async {
          try {
            final params = SshConnectParams(
              host: raw['host'] as String,
              port: raw['port'] as int,
              username: raw['username'] as String,
              auth: SshAuthMethod.values[raw['auth'] as int],
              secrets: SshSecrets(
                password: raw['password'] as String?,
                privateKey: raw['privateKey'] as String?,
                passphrase: raw['passphrase'] as String?,
                attachToken: raw['attachToken'] as String?,
              ),
              compression: raw['compression'] == true,
              connectTimeout: Duration(milliseconds: raw['connectTimeoutMs'] as int),
            );
            final transport = await DartSshTransport.connect(params, (key) async {
              final vid = nextVerifyId++;
              final vc = Completer<Map<Object?, Object?>>();
              verifyPending[vid] = vc;
              mainPort.send(<String, Object?>{
                'op': 'verifyHostKey',
                'reqId': reqId,
                'verifyId': vid,
                'type': key.type,
                'fingerprint': key.fingerprint,
              });
              final reply = await vc.future;
              if (reply['error'] != null) {
                throw _decodeError(reply['error']);
              }
              return reply['ok'] == true;
            }) as DartSshTransport;
            if (disposed) {
              transport.close();
              replyErr(reqId, StateError('worker disposed'));
              return;
            }
            final tid = nextTransportId++;
            transports[tid] = transport;
            unawaited(
              transport.done.then((_) {
                transports.remove(tid);
                if (activeTransportId == tid) {
                  activeTransport = null;
                  activeTransportId = null;
                  if (ready.isCompleted) ready = Completer<DartSshTransport>();
                  forwarder?.dropConnections();
                }
                if (!disposed) {
                  mainPort.send(<String, Object?>{'op': 'done', 'transportId': tid});
                }
              }),
            );
            replyOk(reqId, <String, Object?>{'transportId': tid, 'windowsHost': transport.windowsHost});
          } catch (e) {
            replyErr(reqId, e);
          }
        }());
      case 'bindForwarder':
        final reqId = raw['id'] as int;
        unawaited(() async {
          try {
            targetPort = raw['remotePort'] as int;
            probeTimeout = Duration(milliseconds: raw['probeTimeoutMs'] as int);
            forwarder ??= await LocalForwarder.bind(openChannel);
            replyOk(reqId, <String, Object?>{'port': forwarder!.port});
          } catch (e) {
            replyErr(reqId, e);
          }
        }());
      case 'activateTransport':
        final tid = raw['transportId'] as int;
        targetPort = raw['remotePort'] as int;
        final t = transports[tid];
        if (t != null) {
          activeTransport = t;
          activeTransportId = tid;
          if (!ready.isCompleted) ready.complete(t);
        }
      case 'dropConnections':
        final tid = raw['transportId'] as int?;
        if (tid == null || activeTransportId == tid) {
          activeTransport = null;
          activeTransportId = null;
          if (ready.isCompleted) ready = Completer<DartSshTransport>();
        }
        forwarder?.dropConnections();
      case 'run':
      case 'runBootstrap':
        final reqId = raw['id'] as int;
        final tid = raw['transportId'] as int;
        final script = raw['script'] as String;
        final timeout = Duration(milliseconds: raw['timeoutMs'] as int);
        final isBootstrap = op == 'runBootstrap';
        unawaited(() async {
          final t = transports[tid];
          if (t == null) {
            replyErr(reqId, StateError('SSH transport closed'));
            return;
          }
          try {
            final res = isBootstrap
                ? await t.runBootstrap(script, timeout: timeout)
                : await t.run(script, timeout: timeout);
            replyOk(reqId, <String, Object?>{
              'exitCode': res.exitCode,
              'stdout': res.stdout,
              'stderr': res.stderr,
            });
          } catch (e) {
            replyErr(reqId, e);
          }
        }());
      case 'openTunnel':
      case 'execute':
        final reqId = raw['id'] as int;
        unawaited(() async {
          try {
            final transport = transports[raw['transportId']]!;
            final channel = op == 'openTunnel'
                ? _WorkerChannel.tunnel(await transport.openTunnel(raw['host'] as String, raw['port'] as int))
                : _WorkerChannel.exec(await transport.execute(raw['command'] as String,
                    timeout: Duration(milliseconds: raw['timeoutMs'] as int)));
            final key = nextChannel++;
            channels[key] = channel;
            replyOk(reqId, key);
          } catch (error) {
            replyErr(reqId, error);
          }
        }());
      case 'destroyTunnel':
        channels.remove(raw['key'])?.tunnel?.destroy();
      case 'channel':
        final reqId = raw['id'] as int;
        unawaited(() async {
          try {
            final method = raw['method'] as String;
            final channel = method == 'close' ? channels.remove(raw['key']) : channels[raw['key']];
            if (channel == null) {
              if (method == 'close') { replyOk(reqId); return; }
              throw const SshExecClosed();
            }
            replyOk(reqId, await channel.invoke(method, raw['data']));
          } catch (error) {
            replyErr(reqId, error);
          }
        }());
      case 'ping':
        final reqId = raw['id'] as int;
        final tid = raw['transportId'] as int;
        final timeout = Duration(milliseconds: raw['timeoutMs'] as int);
        unawaited(() async {
          final t = transports[tid];
          if (t == null) {
            replyErr(reqId, StateError('SSH transport closed'));
            return;
          }
          try {
            await t.ping(timeout: timeout);
            replyOk(reqId);
          } catch (e) {
            replyErr(reqId, e);
          }
        }());
      case 'closeTransport':
        final tid = raw['transportId'] as int;
        final t = transports.remove(tid);
        if (activeTransportId == tid) {
          activeTransport = null;
          activeTransportId = null;
          if (ready.isCompleted) ready = Completer<DartSshTransport>();
        }
        t?.close();
      case 'dispose':
        final reqId = raw['id'] as int?;
        disposed = true;
        for (final c in verifyPending.values) {
          if (!c.isCompleted) c.complete(const <Object?, Object?>{'ok': false});
        }
        verifyPending.clear();
        for (final t in transports.values) {
          t.close();
        }
        transports.clear();
        activeTransport = null;
        activeTransportId = null;
        final fwd = forwarder;
        forwarder = null;
        unawaited(() async {
          try {
            await fwd?.close();
          } catch (_) {}
          if (reqId != null) replyOk(reqId);
          cmdRecv.close();
        }());
    }
  });
}
