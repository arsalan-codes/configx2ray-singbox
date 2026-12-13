enum ConnectionStep { preparing, tor, psiphon, aether, xray, verifying, tunnel }

/// High-level phase shown by the UI. Derived from engine state, reconnect timers
/// and errors so the interface never flickers between contradictory labels.
enum VpnPhase {
  idle,
  connecting,
  connected,
  reconnecting,
  disconnecting,
  error,
}

/// Local, session-scoped diagnostic events. Never contains addresses, URLs,
/// configs or payload data.
enum ConnectionEventKind {
  connect,
  disconnect,
  switchServer,
  failure,
  healthDrop,
  autoSwitch,
  watchdog,
}

class ConnectionEvent {
  const ConnectionEvent({
    required this.at,
    required this.kind,
    this.serverTag,
    this.detail,
  });

  final DateTime at;
  final ConnectionEventKind kind;
  final String? serverTag;
  final String? detail;
}
