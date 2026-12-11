import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'errors.dart';
import 'events.dart';
import 'health.dart';
import 'latency_probe.dart';
import 'models/server_info.dart';
import 'reconnect.dart';
import 'subscription_repository.dart';

const _kServer = 'selected_server';
const _kUpdated = 'servers_updated_at';
const _kTrafficDays = 'stats_traffic_days';
const _kConnections = 'stats_connections';
const _kFailures = 'stats_failures';
const _kDelays = 'server_delays';
const _kDelaysAt = 'server_delays_at';
const _kHealth = 'server_health';
const _kAutoConnect = 'pref_auto_connect';
const _kAutoReconnect = 'pref_auto_reconnect';
const _kAutoSwitch = 'pref_auto_switch';
const _kFavorites = 'favorite_countries';

/// Connectivity check endpoint: a no-content response proves reachability.
const _kCheckUrl = 'https://cp.cloudflare.com/generate_204';

/// Period selector used by the statistics section.
enum StatsPeriod { today, month, all }

/// Owns the server catalog, the engine lifecycle and all UI-facing state.
class VpnController extends ChangeNotifier {
  VpnController({FlutterSingBox? engine, SubscriptionRepository? repository})
    : _engine = engine ?? FlutterSingBox(),
      _repository = repository ?? SubscriptionRepository();

  final FlutterSingBox _engine;
  final SubscriptionRepository _repository;
  final Connectivity _connectivity = Connectivity();

  SharedPreferences? _prefs;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;

  bool _busy = false;
  bool _fetching = false;
  Future<void>? _refreshFuture;
  bool _refreshSurfaceError = false;
  AppError? _refreshFailure;
  int _connectIntent = 0;
  AppError? _error;
  String _profileJson = '';
  DateTime? _updatedAt;
  ServerCatalog _catalog = ServerCatalog.empty;
  String? _selectedServerTag;

  bool _autoConnect = false;
  bool _autoReconnect = true;
  bool _autoSwitch = true;
  bool _manualDisconnect = false;
  bool _autoConnectTriggered = false;
  final Set<String> _favorites = {};
  ReconnectPolicy _policy = const ReconnectPolicy();
  Timer? _reconnectTimer;
  int _reconnectAttempt = 0;
  DateTime? _reconnectAt;
  String _networkType = 'unknown';
  Timer? _networkDebounce;

  HealthBook _health = HealthBook();
  final List<ConnectionEvent> _events = [];
  Timer? _healthTimer;
  Timer? _connectWatchdog;
  DateTime? _startingSince;
  bool _aborting = false;
  DateTime? _lastSwitchAt;
  DateTime? _switchWindowStart;
  int _switchWindowCount = 0;
  DateTime? _lastHealthCheckAt;
  int? _lastHealthCheckMs;
  DateTime? _lastUrlTestResultsAt;
  int _activeZeroDelays = 0;
  ProxyMode? _windowsTunnelMode;

  bool _verifying = false;
  DateTime? _lastVerifiedAt;
  int _lastVerifyMs = 0;
  String? _verifyError;
  String? _engineVersion;

  ProxyState _proxyState = ProxyState.stopped;
  List<ClientGroup> _groups = const [];
  Map<String, int> _delays = const {};
  DateTime? _delaysAt;
  ClientStatus? _traffic;
  WindowsServiceStatus? _serviceStatus;

  final LatencyProbe _latencyProbe = LatencyProbe();
  bool _probing = false;
  int _catalogGeneration = 0;
  DateTime? _lastDelaysSave;
  Timer? _probeTimer;
  Timer? _urlTestTimer;

  int _downlinkRate = 0;
  int _uplinkRate = 0;

  final List<int> _usageSamples = [];
  final List<int> _latencySamples = [];
  final List<double> _lossSamples = [];
  static const _maxSamples = 28;

  DateTime? _connectedSince;
  Timer? _ticker;
  bool _countedConnection = false;
  int _downTotal = 0;
  int _upTotal = 0;
  int _attempts = 0;
  int _failedAttempts = 0;

  Map<String, int> _trafficDays = {};
  int _successConnections = 0;
  int _failedConnections = 0;
  int _flushedBytes = 0;
  DateTime? _lastFlush;

  // ---------------------------------------------------------------- getters

  bool get busy => _busy;
  bool get fetching => _fetching;
  AppError? get error => _error;
  bool get isConnected => _proxyState is ProxyStarted;
  bool get isTransitioning =>
      _proxyState is ProxyStarting || _proxyState is ProxyStopping;
  bool get canConnect => !_busy && !_fetching && !isTransitioning;
  bool get hasServers => !_catalog.isEmpty;
  bool get serviceNeedsInstall =>
      Platform.isWindows && _serviceStatus == WindowsServiceStatus.notInstalled;
  DateTime? get updatedAt => _updatedAt;
  ServerCatalog get catalog => _catalog;
  List<ServerInfo> get servers => _catalog.servers;
  int get serverCount => _catalog.count;
  int get countryCount => _catalog.countryCount;
  Map<String, int> get delays => _delays;
  DateTime? get delaysAt => _delaysAt;
  bool get probingDelays => _probing;
  ProxyState get proxyState => _proxyState;
  ClientStatus? get traffic => _traffic;
  WindowsServiceStatus? get serviceStatus => _serviceStatus;
  String? get selectedServerTag => _selectedServerTag;
  bool get isAutomatic => _selectedServerTag == null;
  List<int> get usageSamples => List.unmodifiable(_usageSamples);
  List<int> get latencySamples => List.unmodifiable(_latencySamples);
  List<double> get lossSamples => List.unmodifiable(_lossSamples);
  DateTime? get connectedSince => _connectedSince;
  int get successfulConnections => _successConnections;
  int get failedConnections => _failedConnections;
  int get downlinkRate => _downlinkRate;
  int get uplinkRate => _uplinkRate;
  bool get autoConnect => _autoConnect;
  bool get autoReconnect => _autoReconnect;
  Set<String> get favorites => Set.unmodifiable(_favorites);
  String get networkType => _networkType;
  bool get verifying => _verifying;
  DateTime? get lastVerifiedAt => _lastVerifiedAt;
  int get lastVerifyMs => _lastVerifyMs;
  String? get verifyError => _verifyError;
  String? get engineVersion => _engineVersion;
  bool get isReconnecting => _reconnectTimer != null;
  int get reconnectAttempt => _reconnectAttempt;
  DateTime? get reconnectAt => _reconnectAt;
  String get connectionStrategy =>
      _selectedServerTag == null ? 'automatic' : 'manual';
  bool get autoSwitch => _autoSwitch;
  List<ConnectionEvent> get events => List.unmodifiable(_events);
  DateTime? get lastHealthCheckAt => _lastHealthCheckAt;
  int? get lastHealthCheckMs => _lastHealthCheckMs;
  ProxyMode? get windowsTunnelMode => _windowsTunnelMode;
  bool get isWindows => Platform.isWindows;

  VpnPhase get phase {
    if (_reconnectTimer != null) return VpnPhase.reconnecting;
    if (_proxyState is ProxyStopping) return VpnPhase.disconnecting;
    if (isConnected) return VpnPhase.connected;
    if (_proxyState is ProxyStarting || _startingSince != null) {
      return VpnPhase.connecting;
    }
    if (_error != null) return VpnPhase.error;
    return VpnPhase.idle;
  }

  ServerHealth? healthOf(ServerInfo server) => _health.of(server.tag);

  double? stabilityOf(ServerInfo server) =>
      _health.stabilityOf(server.tag, DateTime.now());

  HealthLabel healthLabelOf(ServerInfo server) => labelFor(stabilityOf(server));

  /// Health-adjusted expected delay in milliseconds; lower is better.
  double? scoreOf(ServerInfo server) => _health.scoreOf(
    server.tag,
    DateTime.now(),
    fallbackDelay: _delays[server.tag] ?? 0,
  );

  bool isQuarantined(ServerInfo server) =>
      _health.isQuarantined(server.tag, DateTime.now());

  /// Stable server in the same country, used by the location sheet.
  ServerInfo? bestServerInCountry(String code) {
    ServerInfo? best;
    double? bestScore;
    final now = DateTime.now();
    for (final server in _catalog.servers) {
      if (server.countryCode != code) continue;
      final score = _health.scoreOf(
        server.tag,
        now,
        fallbackDelay: _delays[server.tag] ?? 0,
      );
      if (score == null) continue;
      if (bestScore == null || score < bestScore) {
        best = server;
        bestScore = score;
      }
    }
    return best;
  }

  ServerInfo? get selectedServer =>
      _selectedServerTag == null ? null : _catalog.byTag(_selectedServerTag!);

  ServerInfo? get recommendedServer {
    ServerInfo? best;
    double? bestScore;
    final now = DateTime.now();
    for (final server in _catalog.servers) {
      final score = _health.scoreOf(
        server.tag,
        now,
        fallbackDelay: _delays[server.tag] ?? 0,
      );
      if (score == null) continue;
      if (bestScore == null || score < bestScore) {
        best = server;
        bestScore = score;
      }
    }
    return best;
  }

  /// Resolves the selector chain down to the node actually carrying traffic.
  ServerInfo? get activeServer {
    var tag = _rootGroup?.selected;
    final visited = <String>{};
    while (tag != null && visited.add(tag)) {
      final server = _catalog.byTag(tag);
      if (server != null) return server;
      final group = _groupByTag(tag);
      if (group == null) break;
      tag = group.selected;
    }
    return selectedServer ?? recommendedServer;
  }

  String get activeServerLabel {
    final server = activeServer;
    if (server == null) return '';
    return '${server.flag} ${server.numberLabel}';
  }

  /// The two rows shown right below the header: active + recommended.
  List<ServerInfo> featuredServers({int limit = 2}) {
    final result = <ServerInfo>[];
    void add(ServerInfo? server) {
      if (server == null) return;
      if (result.any((item) => item.tag == server.tag)) return;
      result.add(server);
    }

    add(activeServer);
    add(recommendedServer);
    for (final server in _catalog.servers) {
      if (result.length >= limit) break;
      add(server);
    }
    return result.take(limit).toList(growable: false);
  }

  int delayOf(ServerInfo server) => _delays[server.tag] ?? 0;
  int get activeDelay {
    final server = activeServer;
    return server == null ? 0 : delayOf(server);
  }

  double get lossPercent {
    if (_attempts == 0) return 0;
    return (_failedAttempts / _attempts) * 100;
  }

  int get sessionBytes => _downTotal + _upTotal;
  int get receivedBytes => _downTotal;
  int get sentBytes => _upTotal;

  int get connectedSeconds {
    final since = _connectedSince;
    return since == null ? 0 : DateTime.now().difference(since).inSeconds;
  }

  int get pendingTraffic {
    final pending = sessionBytes - _flushedBytes;
    return pending < 0 ? 0 : pending;
  }

  int dataFor(StatsPeriod period) {
    final pending = pendingTraffic;
    if (period == StatsPeriod.today) {
      return (_trafficDays[_dayKey(DateTime.now())] ?? 0) + pending;
    }
    if (period == StatsPeriod.month) {
      return _sumDays(DateTime.now().year, DateTime.now().month) + pending;
    }
    return _trafficDays.values.fold(0, (sum, value) => sum + value) + pending;
  }

  // ------------------------------------------------------------- lifecycle

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final prefs = _prefs!;
    final tag = prefs.getString(_kServer);
    _selectedServerTag = (tag == null || tag.isEmpty) ? null : tag;
    _successConnections = prefs.getInt(_kConnections) ?? 0;
    _failedConnections = prefs.getInt(_kFailures) ?? 0;
    _trafficDays = _decodeDays(prefs.getString(_kTrafficDays));
    _delays = _decodeDelays(prefs.getString(_kDelays));
    final delaysAt = prefs.getInt(_kDelaysAt);
    if (delaysAt != null) {
      _delaysAt = DateTime.fromMillisecondsSinceEpoch(delaysAt);
    }
    _autoConnect = prefs.getBool(_kAutoConnect) ?? false;
    _autoReconnect = prefs.getBool(_kAutoReconnect) ?? true;
    _autoSwitch = prefs.getBool(_kAutoSwitch) ?? true;
    _favorites
      ..clear()
      ..addAll(prefs.getStringList(_kFavorites) ?? const <String>[]);
    _health = HealthBook.decode(prefs.getString(_kHealth));
    final updated = prefs.getInt(_kUpdated);
    if (updated != null) {
      _updatedAt = DateTime.fromMillisecondsSinceEpoch(updated);
    }

    try {
      _profileJson = await _repository.readCachedProfile() ?? '';
    } catch (_) {
      _profileJson = '';
    }
    _catalog = ServerCatalog.parse(_profileJson);
    _catalogGeneration++;
    _pruneDelays();
    _health.prune(_catalog.servers.map((server) => server.tag).toSet());
    if (_selectedServerTag != null &&
        _catalog.byTag(_selectedServerTag!) == null) {
      _selectedServerTag = null;
    }

    _listen();
    _startConnectivityMonitor();
    if (Platform.isWindows) {
      try {
        _serviceStatus = await _engine.queryServiceStatus();
      } catch (_) {
        _serviceStatus = WindowsServiceStatus.error;
      }
    }
    try {
      _engineVersion = await _engine.getSingBoxVersion();
    } catch (_) {
      _engineVersion = null;
    }
    if (Platform.isWindows) {
      try {
        _windowsTunnelMode = CsSettingsStorage().proxyMode;
      } catch (_) {
        _windowsTunnelMode = null;
      }
    }
    notifyListeners();

    final stale =
        _updatedAt == null ||
        DateTime.now().difference(_updatedAt!) > const Duration(hours: 6);
    if (_catalog.isEmpty || stale) {
      unawaited(refresh(silent: true));
    }
    _probeTimer ??= Timer.periodic(const Duration(minutes: 5), (_) {
      if (!isConnected) unawaited(_probeLatency());
    });
    unawaited(_probeLatency());

    if (_autoConnect) {
      _autoConnectTriggered = true;
      Future<void>.delayed(const Duration(milliseconds: 1200), () {
        if (!isConnected && !_busy && !_manualDisconnect) {
          unawaited(connect());
        }
      });
    }
  }

  // ------------------------------------------------------------ connectivity

  void _startConnectivityMonitor() {
    _connectivitySubscription ??= _connectivity.onConnectivityChanged.listen(
      _onConnectivityChanged,
      onError: (_) {},
    );
    unawaited(_refreshNetworkType());
  }

  Future<void> _refreshNetworkType() async {
    try {
      final results = await _connectivity.checkConnectivity();
      _applyNetworkType(results);
    } catch (_) {
      // Reporting the network type is best-effort.
    }
  }

  void _applyNetworkType(List<ConnectivityResult> results) {
    final next = _classifyNetwork(results);
    if (next == _networkType) return;
    _networkType = next;
    _notify();
  }

  static String _classifyNetwork(List<ConnectivityResult> results) {
    bool has(ConnectivityResult result) => results.contains(result);
    if (results.isEmpty || results.every((r) => r == ConnectivityResult.none)) {
      return 'none';
    }
    if (has(ConnectivityResult.wifi)) return 'wifi';
    if (has(ConnectivityResult.ethernet)) return 'ethernet';
    if (has(ConnectivityResult.mobile)) return 'mobile';
    if (has(ConnectivityResult.vpn)) return 'vpn';
    return 'other';
  }

  void _onConnectivityChanged(List<ConnectivityResult> results) {
    final previous = _networkType;
    _applyNetworkType(results);
    if (_networkType == 'none') {
      _cancelReconnect();
      _notify();
      return;
    }
    // Network transitions often arrive in bursts (Wi-Fi drop, mobile attach,
    // captive portal). Debounce before changing tunnel behaviour.
    _networkDebounce?.cancel();
    _networkDebounce = Timer(const Duration(milliseconds: 1200), () {
      if (isConnected) {
        unawaited(_runUrlTest());
        unawaited(_checkActiveHealth());
        return;
      }
      if (previous != _networkType && !_manualDisconnect) {
        if ((_autoConnect || _autoConnectTriggered) && _autoReconnect) {
          _scheduleReconnect();
        }
      }
    });
  }

  // --------------------------------------------------------------- settings

  Future<void> setAutoConnect(bool value) async {
    _autoConnect = value;
    await _prefs?.setBool(_kAutoConnect, value);
    if (value && !isConnected && !_manualDisconnect) {
      _autoConnectTriggered = true;
      unawaited(connect());
    }
    _notify();
  }

  Future<void> setAutoReconnect(bool value) async {
    _autoReconnect = value;
    if (!value) _cancelReconnect();
    await _prefs?.setBool(_kAutoReconnect, value);
    _notify();
  }

  Future<void> setAutoSwitch(bool value) async {
    _autoSwitch = value;
    await _prefs?.setBool(_kAutoSwitch, value);
    _notify();
  }

  /// Clears failure history and quarantine, keeping measured latencies.
  Future<void> resetServerHealth() async {
    _health.resetFailures();
    await _saveHealth();
    _log(ConnectionEventKind.healthDrop, detail: 'health reset');
    _notify();
  }

  Future<void> setWindowsTunnelMode(ProxyMode mode) async {
    if (!Platform.isWindows) return;
    try {
      CsSettingsStorage().proxyMode = mode;
      _windowsTunnelMode = mode;
      _log(ConnectionEventKind.switchServer, detail: 'tunnel ${mode.name}');
      _notify();
    } catch (_) {
      // Storage is best-effort; the setting simply stays unchanged.
    }
  }

  void clearEvents() {
    _events.clear();
    _notify();
  }

  /// Timestamped event codes only: no addresses, URLs, configs or payloads.
  String get diagnosticsText => _events
      .map(
        (event) =>
            '${event.at.toIso8601String()} ${event.kind.name} '
            '${event.serverTag ?? '-'} ${event.detail ?? '-'}',
      )
      .join('\n');

  Future<void> toggleFavorite(String countryCode) async {
    final code = countryCode.toUpperCase();
    if (!_favorites.remove(code)) _favorites.add(code);
    await _prefs?.setStringList(_kFavorites, _favorites.toList());
    _notify();
  }

  bool isFavorite(String countryCode) =>
      _favorites.contains(countryCode.toUpperCase());

  Future<void> clearStatistics() async {
    _trafficDays = {};
    _successConnections = 0;
    _failedConnections = 0;
    _attempts = 0;
    _failedAttempts = 0;
    await _saveStats();
    _notify();
  }

  /// Checks that ordinary traffic can reach the internet in the current state.
  /// This is a reachability probe, not a leak-proof claim.
  Future<void> checkConnection() async {
    if (_verifying) return;
    _verifying = true;
    _verifyError = null;
    _notify();
    final watch = Stopwatch()..start();
    try {
      final response = await http
          .get(Uri.parse(_kCheckUrl))
          .timeout(const Duration(seconds: 7));
      watch.stop();
      if (response.statusCode >= 200 && response.statusCode < 400) {
        _lastVerifiedAt = DateTime.now();
        _lastVerifyMs = watch.elapsedMilliseconds;
      } else {
        _verifyError = 'HTTP ${response.statusCode}';
      }
    } catch (error) {
      _verifyError = _short(error);
    } finally {
      _verifying = false;
      _notify();
    }
  }

  void _listen() {
    _subscriptions.add(
      _engine.proxyStateStream.listen((state) {
        final wasConnected = isConnected;
        _proxyState = state;
        if (state is ProxyStarting &&
            !wasConnected &&
            _connectedSince == null) {
          _downTotal = 0;
          _upTotal = 0;
          _flushedBytes = 0;
          _traffic = null;
          _usageSamples.clear();
          _latencySamples.clear();
          _lossSamples.clear();
        }
        if (state is ProxyStarted) {
          _error = null;
          _manualDisconnect = false;
          _reconnectAttempt = 0;
          _policy = const ReconnectPolicy();
          _cancelReconnect();
          _startingSince = null;
          _connectWatchdog?.cancel();
          _log(ConnectionEventKind.connect, tag: activeServer?.tag);
          _startHealthTimer();
          _connectedSince ??= DateTime.now();
          _startTicker();
          _startUrlTestTimer();
          if (!_countedConnection) {
            _countedConnection = true;
            _successConnections++;
            unawaited(_saveStats());
          }
          if (_selectedServerTag != null) {
            unawaited(_applySelectionAfterStart());
          }
          unawaited(
            Future<void>.delayed(const Duration(seconds: 2), () {
              if (isConnected) unawaited(_runUrlTest());
            }),
          );
        } else if (state is ProxyStopped) {
          _stopUrlTestTimer();
          _stopHealthTimer();
          _startingSince = null;
          _connectWatchdog?.cancel();
          _activeZeroDelays = 0;
          _lastUrlTestResultsAt = null;
          unawaited(_saveHealth());
          _log(
            ConnectionEventKind.disconnect,
            detail: state.errMessage == null ? null : 'error',
          );
          final unexpected =
              !_manualDisconnect && (wasConnected || _connectedSince != null);
          if (state.errMessage != null && wasConnected) {
            _error = AppError(
              AppErrorKind.connection,
              detail: state.errMessage,
            );
          }
          if (wasConnected || _connectedSince != null) {
            unawaited(_endSession());
          }
          _countedConnection = false;
          unawaited(_probeLatency());
          if (unexpected && _autoReconnect) {
            _scheduleReconnect();
          }
        }
        if (!isConnected) {
          _traffic = null;
          _downlinkRate = 0;
          _uplinkRate = 0;
          _usageSamples.clear();
          _latencySamples.clear();
          _lossSamples.clear();
        }
        notifyListeners();
      }),
    );

    _subscriptions.add(
      _engine.groupStream.listen((groups) {
        _groups = groups;
        final now = DateTime.now();
        final merged = Map<String, int>.from(_delays);
        var changed = false;
        for (final group in groups) {
          for (final item in group.items ?? const <ClientGroupItem>[]) {
            final delay = item.urlTestDelay;
            if (delay <= 0 || _catalog.byTag(item.tag) == null) continue;
            if (isConnected) {
              _lastUrlTestResultsAt = now;
              _health.recordSuccess(item.tag, delay, now);
            }
            if (merged[item.tag] != delay) {
              merged[item.tag] = delay;
              changed = true;
            }
          }
        }
        if (changed) {
          _delays = Map.unmodifiable(merged);
          _delaysAt = now;
          unawaited(_saveDelays());
        }
        notifyListeners();
      }),
    );

    try {
      _subscriptions.add(
        _engine.connectedStatusStream.listen((status) {
          _traffic = status;
          _downlinkRate = status.downlink;
          _uplinkRate = status.uplink;
          _downTotal = math.max(_downTotal, status.downlinkTotal);
          _upTotal = math.max(_upTotal, status.uplinkTotal);
          _appendSamples(status);
          _maybeFlush();
          notifyListeners();
        }),
      );
    } catch (_) {
      // Traffic is best-effort; some platforms may not implement it.
    }
  }

  // ---------------------------------------------------------- health probes

  void _startHealthTimer() {
    _healthTimer?.cancel();
    _healthTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      unawaited(_checkActiveHealth());
    });
    unawaited(
      Future<void>.delayed(const Duration(seconds: 12), () {
        if (isConnected) unawaited(_checkActiveHealth());
      }),
    );
  }

  void _stopHealthTimer() {
    _healthTimer?.cancel();
    _healthTimer = null;
  }

  /// Probes the engine's URL test on the root selector so both automatic and
  /// manual servers are measured with the engine's own protected sockets.
  Future<void> _checkActiveHealth() async {
    if (!isConnected) return;
    final server = activeServer;
    if (server == null) return;

    await _runUrlTest(groupTag: _rootGroup?.tag);
    await Future<void>.delayed(const Duration(seconds: 2));
    if (!isConnected) return;

    final now = DateTime.now();
    final resultsAt = _lastUrlTestResultsAt;
    final measuredRecently =
        resultsAt != null &&
        now.difference(resultsAt) < const Duration(seconds: 6);
    if (!measuredRecently) {
      // The engine could not run a test at all; do not blame the server.
      _lastHealthCheckAt = now;
      _notify();
      return;
    }

    final delay = delayOf(server);
    _lastHealthCheckAt = now;
    if (delay > 0) {
      _health.recordSuccess(server.tag, delay, now);
      _lastHealthCheckMs = delay;
      _activeZeroDelays = 0;
      unawaited(_saveHealth());
      _notify();
      return;
    }

    _lastHealthCheckMs = null;
    _activeZeroDelays++;
    if (_activeZeroDelays < 3) {
      _notify();
      return;
    }
    _activeZeroDelays = 0;
    _health.recordFailure(server.tag, now);
    _log(ConnectionEventKind.healthDrop, tag: server.tag);
    unawaited(_saveHealth());
    _notify();
    await _considerAutoSwitch(server);
  }

  /// Switches to the best healthy server without leaving automatic mode.
  Future<void> _considerAutoSwitch(ServerInfo failed) async {
    if (!_autoSwitch || !isAutomatic || !isConnected) return;
    final now = DateTime.now();
    if (_lastSwitchAt != null &&
        now.difference(_lastSwitchAt!) < const Duration(seconds: 45)) {
      return;
    }
    if (_switchWindowStart == null ||
        now.difference(_switchWindowStart!) > const Duration(minutes: 10)) {
      _switchWindowStart = now;
      _switchWindowCount = 0;
    }
    if (_switchWindowCount >= 3) {
      _log(
        ConnectionEventKind.healthDrop,
        tag: failed.tag,
        detail: 'switch limit',
      );
      return;
    }

    final best = _bestAlternative(failed);
    if (best == null) {
      _log(
        ConnectionEventKind.healthDrop,
        tag: failed.tag,
        detail: 'no alternative',
      );
      return;
    }

    _lastSwitchAt = now;
    _switchWindowCount++;
    _log(ConnectionEventKind.autoSwitch, tag: best.tag);
    _notify();
    try {
      final root = _rootGroup?.tag ?? _catalog.rootTag;
      await _engine.selectOutbound(groupTag: root, outboundTag: best.tag);
    } catch (_) {
      _health.recordFailure(best.tag, DateTime.now());
      _log(ConnectionEventKind.failure, tag: best.tag, detail: 'switch failed');
      _notify();
    }
  }

  ServerInfo? _bestAlternative(ServerInfo failed) {
    ServerInfo? best;
    double? bestScore;
    final now = DateTime.now();
    for (final server in _catalog.servers) {
      if (server.tag == failed.tag) continue;
      final score = _health.scoreOf(
        server.tag,
        now,
        fallbackDelay: _delays[server.tag] ?? 0,
      );
      if (score == null) continue;
      if (bestScore == null || score < bestScore) {
        best = server;
        bestScore = score;
      }
    }
    return best;
  }

  void _startConnectWatchdog() {
    _connectWatchdog?.cancel();
    _connectWatchdog = Timer.periodic(const Duration(seconds: 5), (_) {
      final since = _startingSince;
      if (since == null) {
        _connectWatchdog?.cancel();
        return;
      }
      if (DateTime.now().difference(since) > const Duration(seconds: 40)) {
        _connectWatchdog?.cancel();
        unawaited(_abortStuckConnect());
      }
    });
  }

  Future<void> _abortStuckConnect() async {
    if (_aborting) return;
    _aborting = true;
    _startingSince = null;
    try {
      await _engine.stopVpn();
    } catch (_) {
      // The engine is already unhealthy; the user still gets a clear error.
    }
    _aborting = false;
    _error = const AppError(
      AppErrorKind.connection,
      detail: 'connect timed out',
    );
    _log(ConnectionEventKind.watchdog, detail: 'timeout');
    _notify();
    if (_autoReconnect) _scheduleReconnect();
  }

  void _log(ConnectionEventKind kind, {String? tag, String? detail}) {
    _events.insert(
      0,
      ConnectionEvent(
        at: DateTime.now(),
        kind: kind,
        serverTag: tag,
        detail: detail,
      ),
    );
    while (_events.length > 60) {
      _events.removeLast();
    }
  }

  Future<void> _saveHealth() async {
    try {
      await _prefs?.setString(_kHealth, _health.encode());
    } catch (_) {
      // Health is advisory; failure to persist must not affect the tunnel.
    }
  }

  // -------------------------------------------------------------- latency

  /// Re-measures server latency on demand (also used by settings).
  Future<void> refreshLatency() => _probeLatency();

  /// Fills the list with real measurements: a TCP handshake probe while
  /// disconnected, the engine's URL test while the tunnel is up.
  Future<void> _probeLatency() async {
    if (_probing) return;
    _probing = true;
    _notify();
    try {
      if (isConnected) {
        await _runUrlTest();
        return;
      }
      final generation = _catalogGeneration;
      final results = await _latencyProbe.measure(_catalog);
      if (generation != _catalogGeneration || isConnected) return;
      if (results.isEmpty) return;
      final now = DateTime.now();
      for (final entry in results.entries) {
        _health.recordSuccess(entry.key, entry.value, now);
      }
      _delays = Map.unmodifiable({..._delays, ...results});
      _delaysAt = now;
      unawaited(_saveHealth());
      _notify();
      unawaited(_saveDelays(force: true));
    } finally {
      _probing = false;
      _notify();
    }
  }

  Future<void> _runUrlTest({String? groupTag}) async {
    if (!isConnected) return;
    final tag = groupTag ?? _catalog.defaultGroupTag;
    try {
      await _engine.urlTest(groupTag: tag);
    } catch (_) {
      // Latency is best-effort; a failed test must never surface as an error.
    }
  }

  void _startUrlTestTimer() {
    _urlTestTimer ??= Timer.periodic(
      const Duration(seconds: 60),
      (_) => unawaited(_runUrlTest()),
    );
  }

  void _stopUrlTestTimer() {
    _urlTestTimer?.cancel();
    _urlTestTimer = null;
  }

  Future<void> _saveDelays({bool force = false}) async {
    final prefs = _prefs;
    if (prefs == null) return;
    final now = DateTime.now();
    if (!force &&
        _lastDelaysSave != null &&
        now.difference(_lastDelaysSave!) < const Duration(seconds: 20)) {
      return;
    }
    _lastDelaysSave = now;
    try {
      await prefs.setString(_kDelays, jsonEncode(_delays));
      final at = _delaysAt;
      if (at != null) {
        await prefs.setInt(_kDelaysAt, at.millisecondsSinceEpoch);
      }
    } catch (_) {
      // Persistence is optional; the in-memory samples still render.
    }
  }

  void _pruneDelays() {
    if (_delays.isEmpty || _catalog.isEmpty) return;
    final pruned = <String, int>{
      for (final entry in _delays.entries)
        if (_catalog.byTag(entry.key) != null) entry.key: entry.value,
    };
    if (pruned.length != _delays.length) {
      _delays = Map.unmodifiable(pruned);
    }
  }

  static Map<String, int> _decodeDelays(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.key is String &&
              entry.value is num &&
              (entry.value as num) > 0)
            entry.key as String: (entry.value as num).toInt(),
      };
    } catch (_) {
      return {};
    }
  }

  // --------------------------------------------------------------- actions

  void _scheduleReconnect() {
    if (!_autoReconnect || _manualDisconnect) return;
    _reconnectTimer?.cancel();
    final delay = _policy.delayFor(_reconnectAttempt);
    if (delay == null) {
      _reconnectAt = null;
      _error = AppError(
        AppErrorKind.connection,
        detail: 'reconnect attempts exhausted',
      );
      _reconnectTimer = null;
      _notify();
      return;
    }
    _reconnectAttempt++;
    _reconnectAt = DateTime.now().add(delay);
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      _reconnectAt = null;
      if (!isConnected && !_manualDisconnect) {
        unawaited(connect());
      }
    });
    _notify();
  }

  void _cancelReconnect() {
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectAt = null;
  }

  Future<void> connect() async {
    if (_busy) return;
    final intent = ++_connectIntent;
    _manualDisconnect = false;
    _cancelReconnect();
    _startingSince = DateTime.now();
    _activeZeroDelays = 0;
    _lastUrlTestResultsAt = null;
    _startConnectWatchdog();
    _busy = true;
    _error = null;
    _attempts++;
    _notify();
    try {
      if (_profileJson.isEmpty || _catalog.isEmpty) {
        // Share a refresh already in flight instead of returning empty-handed
        // and reporting a bogus "no profile" error on first launch.
        await refresh();
        if (intent != _connectIntent) return;
        if (_catalog.isEmpty) {
          _error ??= const AppError(AppErrorKind.noProfile);
          _registerFailure();
          return;
        }
      }
      await _repository.prepareForEngine(_profileJson, 'arsalanConfs');
      if (intent != _connectIntent) return;

      if (Platform.isWindows) {
        await _ensureWindowsService();
      } else if (Platform.isAndroid) {
        if (!await Permission.notification.isGranted) {
          await Permission.notification.request();
        }
      }
      if (intent != _connectIntent) return;
      await _engine.startVpn();
      if (intent != _connectIntent) {
        // A cancel arrived while the engine was starting; stop it again so a
        // late start cannot leave the tunnel up after the user cancelled.
        try {
          await _engine.stopVpn();
        } catch (_) {
          // The original intent is still honoured by the reconnect guards.
        }
        return;
      }
      if (_selectedServerTag != null) {
        unawaited(_applySelectionAfterStart());
      }
    } on PlatformException catch (e) {
      _failWith(_platformError(e));
    } catch (e) {
      _failWith(_mapError(e));
    } finally {
      final failed =
          _error != null && intent == _connectIntent && !isConnected;
      _busy = false;
      if (!isConnected && !isTransitioning) {
        _startingSince = null;
        _connectWatchdog?.cancel();
      }
      _notify();
      if (failed) _retryAfterFailedConnect();
    }
  }

  /// Retries automatically after a failed start, but not for configuration or
  /// permission failures that a retry cannot fix. [ReconnectPolicy] caps the
  /// attempts and a user disconnect cancels the chain.
  void _retryAfterFailedConnect() {
    final kind = _error?.kind;
    if (kind == null || _manualDisconnect || !_autoReconnect) return;
    const permanent = {
      AppErrorKind.invalidUrl,
      AppErrorKind.noProfile,
      AppErrorKind.unsupportedFormat,
      AppErrorKind.vpnPermission,
      AppErrorKind.noActivity,
      AppErrorKind.serviceInstall,
    };
    if (permanent.contains(kind)) return;
    _scheduleReconnect();
  }

  Future<void> _ensureWindowsService() async {
    var status = _serviceStatus;
    try {
      status = await _engine.queryServiceStatus();
    } catch (_) {
      status = WindowsServiceStatus.error;
    }
    if (status == WindowsServiceStatus.notInstalled) {
      final installed = await _engine.installService(
        serviceName: windowsServiceName,
        displayName: windowsServiceDisplayName,
        description: windowsServiceDescription,
      );
      if (!installed) {
        throw const SubscriptionException(
          AppError(AppErrorKind.serviceInstall),
        );
      }
      status = await _engine.queryServiceStatus();
    }
    if (status == WindowsServiceStatus.stopped) {
      final started = await _engine.startService();
      if (!started) {
        throw const SubscriptionException(AppError(AppErrorKind.serviceStart));
      }
      status = await _engine.queryServiceStatus();
    }
    _serviceStatus = status;
    if (status == WindowsServiceStatus.error ||
        status == WindowsServiceStatus.unknown) {
      throw const SubscriptionException(
        AppError(AppErrorKind.serviceUnavailable),
      );
    }
  }

  Future<void> disconnect() async {
    // Connecting is cancellable: a 40 s watchdog must not be the only escape.
    final connecting = _busy && _startingSince != null;
    if (_busy && !connecting) return;
    _connectIntent++;
    _manualDisconnect = true;
    _cancelReconnect();
    _stopHealthTimer();
    _startingSince = null;
    _connectWatchdog?.cancel();
    _busy = true;
    _notify();
    try {
      await _engine.stopVpn();
    } catch (e) {
      _error = _mapError(e);
    } finally {
      _busy = false;
      _traffic = null;
      _notify();
    }
  }

  /// Downloads the hidden subscription and applies it.
  ///
  /// Concurrent callers share one network round-trip. A background refresh
  /// never replaces the visible error state, and a user-triggered refresh that
  /// joins a silent one promotes its failure to the UI.
  Future<void> refresh({bool silent = false}) async {
    final inFlight = _refreshFuture;
    if (inFlight != null) {
      if (!silent) _refreshSurfaceError = true;
      await inFlight;
      if (!silent && _error == null && _refreshFailure != null) {
        _error = _refreshFailure;
        _notify();
      }
      return;
    }
    final future = _refresh(silent: silent);
    _refreshFuture = future;
    try {
      await future;
    } finally {
      if (identical(_refreshFuture, future)) _refreshFuture = null;
    }
  }

  Future<void> _refresh({required bool silent}) async {
    _fetching = true;
    _refreshFailure = null;
    if (!silent) _error = null;
    _notify();
    try {
      final bundle = await _repository.loadRemote();
      await _apply(bundle);
      _refreshFailure = null;
      if (isConnected) {
        await _repository.prepareForEngine(_profileJson, 'arsalanConfs');
        try {
          await _engine.serviceReload();
        } catch (_) {
          if (!silent) _error = const AppError(AppErrorKind.reload);
        }
      }
    } catch (e) {
      _refreshFailure = _mapError(e);
      if (!silent || _refreshSurfaceError) {
        _error = _refreshFailure;
      }
    } finally {
      _fetching = false;
      _refreshSurfaceError = false;
      _notify();
    }
  }

  Future<void> _apply(ProfileBundle bundle) async {
    final next = ServerCatalog.parse(bundle.json);
    if (next.isEmpty && !_catalog.isEmpty) {
      // A blank or broken reply must not wipe a working server list.
      throw const SubscriptionException(AppError(AppErrorKind.unsupportedFormat));
    }
    _profileJson = bundle.json;
    _catalog = next;
    _catalogGeneration++;
    _updatedAt = bundle.updatedAt;
    _pruneDelays();
    _health.prune(_catalog.servers.map((server) => server.tag).toSet());
    if (_catalog.isEmpty) {
      _error = const AppError(AppErrorKind.unsupportedFormat);
    }
    if (_selectedServerTag != null &&
        _catalog.byTag(_selectedServerTag!) == null) {
      _selectedServerTag = null;
      await _prefs?.remove(_kServer);
    }
    try {
      await _repository.writeCachedProfile(bundle.json);
      await _prefs?.setInt(_kUpdated, bundle.updatedAt.millisecondsSinceEpoch);
    } catch (_) {
      // A failed cache write must not hide a successfully parsed catalog.
    }
    if (!_catalog.isEmpty) unawaited(_probeLatency());
  }

  /// Selects a server, or auto mode when [server] is null.
  Future<void> selectServer(ServerInfo? server) async {
    final tag = server?.tag;
    if (tag == _selectedServerTag) return;
    _selectedServerTag = tag;
    if (tag == null) {
      await _prefs?.remove(_kServer);
    } else {
      await _prefs?.setString(_kServer, tag);
    }
    _notify();
    if (isConnected) {
      await _switchNow();
    }
  }

  Future<void> _applySelectionAfterStart() async {
    final tag = _selectedServerTag;
    if (tag == null) return;
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (!isConnected || _selectedServerTag != tag) return;
    await _switchNow();
  }

  Future<void> _switchNow() async {
    final root = _rootGroup?.tag ?? _catalog.rootTag;
    var target = _selectedServerTag ?? _catalog.defaultGroupTag;
    if (target.isEmpty) target = 'fast';
    try {
      await _engine.selectOutbound(groupTag: root, outboundTag: target);
      _log(ConnectionEventKind.switchServer, tag: target);
    } catch (e) {
      final server = _catalog.byTag(target);
      if (server != null) {
        _health.recordFailure(server.tag, DateTime.now());
        unawaited(_saveHealth());
      }
      _error = AppError(AppErrorKind.nodeSelect, detail: _short(e));
      _log(
        ConnectionEventKind.failure,
        tag: server?.tag,
        detail: 'switch failed',
      );
      _notify();
    }
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    _notify();
  }

  // ----------------------------------------------------------------- stats

  void _appendSamples(ClientStatus status) {
    _usageSamples.add(status.downlink + status.uplink);
    _latencySamples.add(activeDelay);
    _lossSamples.add(lossPercent);
    while (_usageSamples.length > _maxSamples) {
      _usageSamples.removeAt(0);
      _latencySamples.removeAt(0);
      _lossSamples.removeAt(0);
    }
  }

  void _maybeFlush() {
    final now = DateTime.now();
    if (_lastFlush != null &&
        now.difference(_lastFlush!) < const Duration(seconds: 30)) {
      return;
    }
    _lastFlush = now;
    unawaited(_flushTraffic());
  }

  Future<void> _flushTraffic() async {
    final delta = sessionBytes - _flushedBytes;
    if (delta <= 0) return;
    _flushedBytes = sessionBytes;
    final key = _dayKey(DateTime.now());
    _trafficDays = {..._trafficDays, key: (_trafficDays[key] ?? 0) + delta};
    await _saveStats();
  }

  Future<void> _endSession() async {
    _stopTicker();
    await _flushTraffic();
    _connectedSince = null;
    _notify();
  }

  Future<void> _saveStats() async {
    final prefs = _prefs;
    if (prefs == null) return;
    await prefs.setString(_kTrafficDays, jsonEncode(_trafficDays));
    await prefs.setInt(_kConnections, _successConnections);
    await prefs.setInt(_kFailures, _failedConnections);
  }

  static Map<String, int> _decodeDays(String? raw) {
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return {};
      return {
        for (final entry in decoded.entries)
          if (entry.key is String && entry.value is num)
            entry.key as String: (entry.value as num).toInt(),
      };
    } catch (_) {
      return {};
    }
  }

  int _sumDays(int year, int month) {
    final prefix = '$year-${month.toString().padLeft(2, '0')}';
    var total = 0;
    for (final entry in _trafficDays.entries) {
      if (entry.key.startsWith(prefix)) total += entry.value;
    }
    return total;
  }

  static String _dayKey(DateTime date) =>
      '${date.year}-${date.month.toString().padLeft(2, '0')}-'
      '${date.day.toString().padLeft(2, '0')}';

  void _registerFailure() {
    _failedAttempts++;
    _failedConnections++;
    unawaited(_saveStats());
  }

  void _failWith(AppError error) {
    _error = error;
    final server = _selectedServerTag == null
        ? null
        : _catalog.byTag(_selectedServerTag!);
    if (server != null) {
      _health.recordFailure(server.tag, DateTime.now());
      unawaited(_saveHealth());
    }
    _log(
      ConnectionEventKind.failure,
      tag: server?.tag,
      detail: error.kind.name,
    );
    _registerFailure();
  }

  AppError _mapError(Object error) {
    if (error is SubscriptionException) return error.error;
    if (error is PlatformException) return _platformError(error);
    return AppError(AppErrorKind.unexpected, detail: _short(error));
  }

  AppError _platformError(PlatformException error) {
    return switch (error.code) {
      'NO_ACTIVITY' => const AppError(AppErrorKind.noActivity),
      'VPN_PERMISSION_DENIED' => const AppError(AppErrorKind.vpnPermission),
      _ => AppError(AppErrorKind.connection, detail: error.message),
    };
  }

  void _startTicker() {
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) => _notify());
  }

  void _stopTicker() {
    _ticker?.cancel();
    _ticker = null;
  }

  void _notify() {
    if (!hasListeners) return;
    notifyListeners();
  }

  ClientGroup? get _rootGroup {
    for (final group in _groups) {
      if (group.tag == _catalog.rootTag) return group;
    }
    for (final group in _groups) {
      if (group.tag == 'arsalanConfs') return group;
    }
    for (final group in _groups) {
      if (group.selectable) return group;
    }
    return null;
  }

  ClientGroup? _groupByTag(String tag) {
    for (final group in _groups) {
      if (group.tag == tag) return group;
    }
    return null;
  }

  static String _short(Object error) {
    final text = error.toString().replaceFirst('Exception: ', '');
    return text.length > 160 ? '${text.substring(0, 160)}…' : text;
  }

  @override
  void dispose() {
    _stopTicker();
    _probeTimer?.cancel();
    _probeTimer = null;
    _stopUrlTestTimer();
    _stopHealthTimer();
    _connectWatchdog?.cancel();
    _networkDebounce?.cancel();
    _cancelReconnect();
    _connectivitySubscription?.cancel();
    unawaited(_saveHealth());
    unawaited(_saveDelays(force: true));
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_flushTraffic());
    super.dispose();
  }
}
