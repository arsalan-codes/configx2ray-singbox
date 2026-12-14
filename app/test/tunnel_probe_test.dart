import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:arsalan_confs/src/tunnel_probe.dart';
import 'package:flutter_test/flutter_test.dart';

/// Minimal forward proxy: it answers absolute-form requests itself, so the
/// probe can be tested without any network access.
class _Proxy {
  _Proxy(this.server, this.status);

  final ServerSocket server;
  final int status;
  final requests = <String>[];

  late final StreamSubscription<Socket> _subscription;

  void start() {
    _subscription = server.listen((socket) {
      final buffer = <int>[];
      socket.listen((chunk) async {
        buffer.addAll(chunk);
        final text = latin1.decode(buffer);
        final end = text.indexOf('\r\n\r\n');
        if (end < 0) return;
        requests.add(text.split('\r\n').first);
        socket.write(
          'HTTP/1.1 $status ${status == 200 ? 'OK' : 'Error'}\r\n'
          'Content-Length: 0\r\n'
          'Connection: close\r\n\r\n',
        );
        await socket.flush();
        socket.destroy();
      });
    });
  }

  Future<void> stop() async {
    await _subscription.cancel();
    await server.close();
  }
}

void main() {
  test('a 204 through the proxy confirms real traffic', () async {
    final proxy = _Proxy(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      204,
    )..start();
    addTearDown(proxy.stop);

    // Plain HTTP keeps the fake proxy free of a TLS stack; the real app uses
    // the same proxy path with the HTTPS probe URLs.
    expect(
      await TunnelProbe.reachable(
        findProxy: 'PROXY 127.0.0.1:${proxy.server.port}',
        targets: const ['http://probe.invalid/generate_204'],
        timeout: const Duration(seconds: 3),
      ),
      isTrue,
    );
    expect(proxy.requests, isNotEmpty);
    expect(proxy.requests.first, contains('probe.invalid'));
  });

  test('a captive portal HTTP 200 must not count as a working tunnel', () async {
    final proxy = _Proxy(await ServerSocket.bind(InternetAddress.loopbackIPv4, 0), 200)..start();
    addTearDown(proxy.stop);
    expect(await TunnelProbe.reachable(
      findProxy: 'PROXY 127.0.0.1:${proxy.server.port}',
      targets: const ['http://probe.invalid/generate_204'],
      timeout: const Duration(seconds: 2),
    ), isFalse);
  });

  test('a failing proxy is reported as no traffic', () async {
    final proxy = _Proxy(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      502,
    )..start();
    addTearDown(proxy.stop);

    expect(
      await TunnelProbe.reachable(
        findProxy: 'PROXY 127.0.0.1:${proxy.server.port}',
        targets: const ['http://probe.invalid/generate_204'],
        timeout: const Duration(seconds: 2),
      ),
      isFalse,
    );
  });

  test('a closed loopback port is not a tunnel', () async {
    expect(
      await TunnelProbe.reachable(
        findProxy: 'PROXY 127.0.0.1:1',
        targets: const ['https://cp.cloudflare.com/generate_204'],
        timeout: const Duration(milliseconds: 700),
      ),
      isFalse,
    );
  });

  test('a dead proxy port is reported as unobservable, not as no traffic', () async {
    expect(
      await TunnelProbe.probe(
        findProxy: 'PROXY 127.0.0.1:1',
        targets: const ['http://probe.invalid/generate_204'],
        timeout: const Duration(milliseconds: 700),
      ),
      TunnelProbeResult.unreachable,
    );
  });

  test('a proxy that answers but fails its upstream is no traffic', () async {
    final proxy = _Proxy(
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0),
      502,
    )..start();
    addTearDown(proxy.stop);
    expect(
      await TunnelProbe.probe(
        findProxy: 'PROXY 127.0.0.1:${proxy.server.port}',
        targets: const ['http://probe.invalid/generate_204'],
        timeout: const Duration(seconds: 2),
      ),
      TunnelProbeResult.noTraffic,
    );
  });
}
