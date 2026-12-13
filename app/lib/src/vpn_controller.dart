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

import 'calibration.dart';
import 'errors.dart';
import 'engine_api.dart';
import 'android_cores.dart';
import 'events.dart';
import 'health.dart';
import 'models/server_info.dart';
import 'profile_tuning.dart';
import 'proxy_core.dart';
import 'proxy_chain.dart';
import 'reconnect.dart';
import 'subscription_repository.dart';
import 'throughput_probe.dart';
import 'traffic_meter.dart';
import 'xray/xray_config.dart';
import 'xray/xray_core.dart';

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
const _kCore = 'pref_core';
const _kChain = 'proxy_chain_v1';
const _kNativeRouting = 'native_core_routing_backup';
const _kProxyHost = 'pref_proxy_host';
const _kProxyPort = 'pref_proxy_port';

/// Connectivity check endpoint: a no-content response proves reachability.
const _kCheckUrl = 'https://cp.cloudflare.com/generate_204';

/// Period selector used by the statistics section.
enum StatsPeriod { today, month, all }

/// Which proxy core carries traffic.
///
/// sing-box owns the tunnel and is the default. Xray can run beside it as the
/// proxy outbound on Windows; it needs an installed `xray.exe` and is reported
/// unavailable otherwise instead of failing at connect time.
enum CoreKind { singbox, xray, tor, psiphon, customProxy, chain }

/// Owns the server catalog, the engine lifecycle and all UI-facing state.
class VpnController extends ChangeNotifier {
  VpnController({
    FlutterSingBox? engine,
    SubscriptionRepository? repository,
    EngineApi? api,
    ThroughputProbe? throughput,
  }) : _engine = engine ?? FlutterSingBox(),
       _repository = repository ?? SubscriptionRepository(),
       _api = api ?? EngineApi(),
       _throughput = throughput ?? ThroughputProbe();

  final FlutterSingBox _engine;
  final SubscriptionRepository _repository;
  final EngineApi _api;

  /// Rebuilt when the profile changes so the probe always uses the profile's
  /// own local proxy port instead of a hard-coded one.
  ThroughputProbe _throughput;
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
  int _activeZeroDelays = 0;
  ProxyMode? _windowsTunnelMode;
  Future<void>? _healthCheckFuture;
  Timer? _healthSaveTimer;
  bool _healthDirty = false;
  bool _foreground = true;
  bool _measuringAll = false;
  int _measuredServers = 0;
  int _measureTotal = 0;

  CoreKind _core = CoreKind.singbox;
  final XrayCore _xray = XrayCore();
  final AndroidCores _androidCores = AndroidCores();
  Future<void>? _coreStop;
  bool _psiphonAvailable = false;
  bool _psiphonSupported = false;
  bool get psiphonSupported => _psiphonSupported;
  bool get usesBundledProxy => isLocalProxyCore && (usesAndroidCore ||
      (isChain && _chain.entry == ChainEntry.psiphon) ||
      (Platform.isWindows && _core == CoreKind.psiphon && psiphonAvailable));
  String? _activeXrayTag;
  bool _xrayAvailable = false;
  String _proxyHost = '127.0.0.1';
  int _proxyPort = 9050;
  LocalProxyCore? _activeProxy;
  bool _localProxyAvailable = false;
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

  bool _probing = false;
  bool _probingReal = false;
  bool _measurementSession = false;
  int _catalogGeneration = 0;
  DateTime? _lastDelaysSave;
  Timer? _probeTimer;
  Timer? _sweepTimer;
  Future<void>? _sweepFuture;
  DateTime? _lastSweepAt;
  DateTime? _lastThroughputAt;
  DateTime? _lastAutoPickAt;
  DateTime? _lastCalibrateAt;
  int _sweepCursor = 0;
  int _throughputFailures = 0;
  double? _activeMbps;

  int _downlinkRate = 0;
  int _uplinkRate = 0;

  final TrafficMeter _meter = TrafficMeter();
  final List<int> _usageSamples = [];
  final List<int> _latencySamples = [];
  final List<double> _lossSamples = [];
  static const _maxSamples = 28;
  int _healthChecks = 0;
  int _healthFailures = 0;

  DateTime? _connectedSince;
  Timer? _ticker;
  final ValueNotifier<int> _connectedClock = ValueNotifier(0);
  final ValueNotifier<int> _graphRevision = ValueNotifier(0);
  final ValueNotifier<int> _trafficRevision = ValueNotifier(0);
  bool _trafficPolling = false;
  bool _trafficKnown = false;
  DateTime? _lastResolveAt;
  bool _countedConnection = false;

  Map<String, int> _trafficDays = {};
  int _successConnections = 0;
  int _failedConnections = 0;
  int _flushedBytes = 0;
  DateTime? _lastFlush;

  // ---------------------------------------------------------------- getters

  bool get busy => _busy;
  bool get fetching => _fetching;
  AppError? get error => _error;
  bool get isConnected => !_measurementSession && _proxyState is ProxyStarted;
  bool get isTransitioning =>
      _proxyState is ProxyStarting || _proxyState is ProxyStopping;
  bool get canConnect =>
      !_busy && !_fetching && !isTransitioning && !_probingReal;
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
  ValueListenable<int> get connectedClock => _connectedClock;

  /// Ticks once per second so only the graph repaints, not the whole shell.
  ValueListenable<int> get graphRevision => _graphRevision;

  /// Ticks when new traffic totals arrive; the speed labels listen to it.
  ValueListenable<int> get trafficRevision => _trafficRevision;

  /// False while the engine's counters cannot be read; the UI shows "unknown"
  /// rather than a confident 0 B/s.
  bool get trafficKnown => _trafficKnown;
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
  double? get activeMbps => _activeMbps;
  int get entryCount => _catalog.entryCount;

  /// User-triggered full measurement state, for the settings screen.
  bool get measuringAll => _measuringAll;
  int get measuredServers => _measuredServers;
  int get measureTotal => _measureTotal;

  ProxyChain _chain = ProxyChain();
  ChainCatalog _chainCatalog = ChainCatalog.empty;
  String? _runningPath;
  ProxyChain get chain => _chain;
  ChainCatalog get chainCatalog => _chainCatalog;
  bool get isChain => _core == CoreKind.chain;
  bool get usesTor => _core == CoreKind.tor || (isChain && _chain.entry == ChainEntry.tor);
  bool get usesPsiphon => _core == CoreKind.psiphon ||
      (isChain && _chain.entry == ChainEntry.psiphon);
  bool get chainReady => _chainCatalog.accepts(_chain) &&
      (_chain.entry != ChainEntry.psiphon || psiphonAvailable);
  bool get canEditChain => !_busy && !_fetching && !isConnected &&
      !isTransitioning && !isReconnecting && !_probingReal && !_measuringAll;

  String get chainPath => (isConnected ? _runningPath : null) ?? [
    if (_chain.entry == ChainEntry.tor) 'Tor',
    if (_chain.entry == ChainEntry.psiphon) 'Psiphon',
    for (final id in _chain.ids) _chainCatalog.nodes[id]?.server.tag ?? '?',
  ].join(' → ');

  Future<void> saveChain(ProxyChain value) async {
    if (!isChain || !canEditChain) return;
    if (value.ids.toSet().length != value.ids.length) return;
    _chain = value;
    _error = null;
    _lastHealthCheckMs = null;
    _lastVerifiedAt = null;
    _notify();
    await _prefs?.setString(_kChain, value.encode());
  }

  CoreKind get core => _core;
  bool get xrayAvailable => _xrayAvailable && XrayCore.isSupported;

  /// Tor, Psiphon and custom routes expose a local proxy to sing-box.
  bool get isLocalProxyCore =>
      isChain || _core == CoreKind.tor ||
      _core == CoreKind.psiphon ||
      _core == CoreKind.customProxy;
  bool get usesAndroidCore =>
      Platform.isAndroid && (_core == CoreKind.xray || usesTor || usesPsiphon);
  bool get psiphonAvailable => _psiphonAvailable;
  bool get localProxyAvailable => _localProxyAvailable;
  String get proxyHost => _prefs?.getString('$_kProxyHost.${_core.name}') ??
      (_core == CoreKind.customProxy ? _proxyHost : '127.0.0.1');
  int get proxyPort => _prefs?.getInt('$_kProxyPort.${_core.name}') ??
      switch (_core) {
        CoreKind.tor => LocalProxyCore.tor.port,
        CoreKind.psiphon => LocalProxyCore.psiphon.port,
        _ => _proxyPort,
      };
  String get localProxyLabel {
    switch (_core) {
      case CoreKind.tor:
        return 'Tor';
      case CoreKind.psiphon:
        return 'Psiphon';
      case CoreKind.customProxy:
        return (_activeProxy ?? LocalProxyCore(host: proxyHost, port: proxyPort)).authority;
      default:
        return '';
    }
  }

  Future<LocalProxyCore?> _resolveLocalProxy() async {
    final core = _core;
    final host = proxyHost;
    final port = proxyPort;
    final configured = _prefs?.containsKey('$_kProxyPort.${core.name}') ?? false;
    final ports = <int>{
      port,
      if (!configured && core == CoreKind.tor) 9150,
      if (!configured && core == CoreKind.psiphon) ...LocalProxyCore.psiphonCandidates,
    };
    for (final candidate in ports) {
      final protocols = [
        if (core == CoreKind.psiphon) LocalProxyProtocol.http,
        LocalProxyProtocol.socks,
      ];
      for (final protocol in protocols) {
        final proxy = LocalProxyCore(host: host, port: candidate, protocol: protocol);
        if (await proxy.isReachable()) return proxy;
        if (_core != core || proxyHost != host || proxyPort != port) return null;
      }
    }
    return null;
  }

  String _localProfile(LocalProxyCore proxy) => LocalProxyCore.singboxProfile(
    host: proxy.host,
    port: proxy.port,
    protocol: proxy.protocol,
    excludedPackages: [
      if (Platform.isAndroid && _core == CoreKind.tor) 'org.torproject.android',
      if (Platform.isAndroid && _core == CoreKind.psiphon) ...[
        'com.psiphon3',
        'com.psiphon3.subscription',
      ],
    ],
  );

  /// Node tags Xray can run from the current profile.
  List<String> get xrayTags => XrayConfig.supportedTags(_profileJson);
  Iterable<ServerInfo> get availableServers {
    if (isLocalProxyCore) return const [];
    if (_core != CoreKind.xray) return _catalog.servers;
    final compatible = xrayTags.toSet();
    return _catalog.servers.where((server) => compatible.contains(server.tag));
  }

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
  ///
  /// A node that was never measured keeps a latency-only score, but once any
  /// node in the catalog has a real throughput sample, unproven nodes are
  /// pushed behind proven ones: on the live feed most nodes answer the ping
  /// test and move no data, so "never measured" must not outrank "measured and
  /// working".
  double? scoreOf(ServerInfo server) {
    final now = DateTime.now();
    final health = _health.of(server.tag);
    final success = health?.lastSuccessAt;
    if (health != null && !health.hasFreshThroughput(now) &&
        (success == null || now.difference(success) > const Duration(minutes: 30)) &&
        delayOf(server) == 0) return null;
    final base = _health.scoreOf(
      server.tag,
      now,
      fallbackDelay: delayOf(server),
    );
    if (base == null) return null;
    if (mbpsOf(server) != null) return base;
    return base + (_health.hasThroughput(now) ? 400 : 0);
  }

  bool isQuarantined(ServerInfo server) =>
      _health.isQuarantined(server.tag, DateTime.now());

  /// Stable server in the same country, used by the location sheet.
  ServerInfo? bestServerInCountry(String code) {
    ServerInfo? best;
    double? bestScore;
    for (final server in _catalog.serversInCountry(code)) {
      final score = scoreOf(server);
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

  /// Last measured throughput for a node, or null when never measured.
  double? mbpsOf(ServerInfo server) =>
      _health.throughputOf(server.tag, DateTime.now());

  ServerInfo? get recommendedServer {
    ServerInfo? best;
    double? bestScore;
    for (final server in availableServers) {
      final score = scoreOf(server);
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
    if (isLocalProxyCore) return null;
    if (_core == CoreKind.xray) {
      final tag = _activeXrayTag;
      if (tag != null) {
        final server = _catalog.byTag(tag);
        if (server != null) return server;
      }
      return selectedServer ?? recommendedServer;
    }
    var tag = _rootGroup?.selected;
    final visited = <String>{};
    while (tag != null && visited.add(tag)) {
      // A group may still point at a duplicate tag from an older selection.
      final server = _catalog.resolve(tag);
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

  int delayOf(ServerInfo server) {
    final measuredAt = _health.of(server.tag)?.lastSuccessAt ?? _delaysAt;
    if (measuredAt == null ||
        DateTime.now().difference(measuredAt) > const Duration(minutes: 30)) {
      return 0;
    }
    return _delays[server.tag] ?? 0;
  }
  int get activeDelay {
    if (_core != CoreKind.singbox) return _lastHealthCheckMs ?? 0;
    final server = activeServer;
    return server == null ? 0 : delayOf(server);
  }

  bool get hasHealthSamples => _healthChecks > 0;

  double get lossPercent {
    if (_healthChecks == 0) return 0;
    return (_healthFailures / _healthChecks) * 100;
  }

  int get sessionBytes => _meter.sessionBytes;
  int get receivedBytes => _meter.sessionDown;
  int get sentBytes => _meter.sessionUp;

  /// True when the engine reports usable traffic counters on this platform.
  bool get trafficAvailable => _traffic?.trafficAvailable ?? false;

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
    if (Platform.isAndroid) {
      androidCoresChannel.setMethodCallHandler((call) async {
        if (call.method != 'torStopped' || !usesTor || _manualDisconnect) return;
        await disconnect();
        _error = const AppError(AppErrorKind.coreUnavailable);
        _notify();
      });
    }
    _prefs = await SharedPreferences.getInstance();
    final prefs = _prefs!;
    _chain = ProxyChain.decode(prefs.getString(_kChain));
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
    _core = prefs.getString(_kCore) == null
        ? CoreKind.singbox
        : CoreKind.values.firstWhere(
            (value) => value.name == prefs.getString(_kCore),
            orElse: () => CoreKind.singbox,
          );
    _proxyHost = prefs.getString(_kProxyHost) ?? '127.0.0.1';
    _proxyPort = prefs.getInt(_kProxyPort) ?? 9050;
    if (XrayCore.isSupported) {
      _xrayAvailable = await XrayCore.findBinary() != null;
      // A stored Xray choice without a binary must not keep the app unusable.
      if (_core == CoreKind.xray && !_xrayAvailable) _core = CoreKind.singbox;
    }
    await _refreshPsiphon();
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
    _chainCatalog = ChainCatalog.parse(_profileJson, _catalog);
    _catalogGeneration++;
    _pruneDelays();
    _health.prune(_catalog.servers.map((server) => server.tag).toSet());
    if (_profileJson.isNotEmpty) {
      // A cached profile may use a different local proxy port than the default.
      _throughput = ThroughputProbe(
        findProxy: ProfileEndpoints.fromProfile(_profileJson).findProxy,
      );
    }
    if (_selectedServerTag != null &&
        _catalog.byTag(_selectedServerTag!) == null) {
      // An upgrade may find the stored tag collapsed into an alias; keep the
      // user's choice by resolving it to the node that now represents it.
      final resolved = _catalog.resolve(_selectedServerTag!);
      _selectedServerTag = resolved?.tag;
      if (resolved == null && _prefs != null) {
        await _prefs!.remove(_kServer);
      }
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

    if (isLocalProxyCore) unawaited(refreshProxyAvailability());
    _probeTimer ??= Timer.periodic(const Duration(minutes: 5), (_) {
      if (!isConnected) unawaited(measureAllDelays());
    });
    unawaited(measureAllDelays());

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
        // A different network means every throughput sample came from a path
        // that no longer exists; latency is still a usable ordering hint.
        _health.clearThroughput();
        _activeMbps = null;
        _throughputFailures = 0;
        unawaited(_sweepDelays(force: true));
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

  /// Keep the core selectable while its external program is starting.
  Future<void> setCore(CoreKind value) async {
    if (value == _core || _busy || isTransitioning || _probingReal) return;
    if (value == CoreKind.xray && !xrayAvailable) return;
    if (isConnected || isReconnecting) await disconnect();
    await _coreStop;
    _error = null;
    _core = value;
    _runningPath = null;
    _lastVerifiedAt = null;
    _activeXrayTag = null;
    _activeProxy = null;
    _localProxyAvailable = false;
    _lastHealthCheckMs = null;
    await _prefs?.setString(_kCore, value.name);
    _notify();
    await refreshProxyAvailability();
  }

  Future<void> setProxyAddress(String host, int port) async {
    if (!isLocalProxyCore || isChain || _busy || isTransitioning) return;
    if (host.trim().isEmpty || port <= 0 || port > 65535) return;
    if (isConnected) await disconnect();
    final core = _core;
    await _prefs?.setString('$_kProxyHost.${core.name}', host.trim());
    await _prefs?.setInt('$_kProxyPort.${core.name}', port);
    await refreshProxyAvailability();
    _notify();
  }

  Future<void> configurePsiphon(String? input) async {
    if (_busy || isConnected || isTransitioning) throw StateError('Disconnect first');
    await _androidCores.configurePsiphon(input);
    await _refreshPsiphon();
  }

  Future<void> _refreshPsiphon() async {
    try {
      _psiphonSupported = await _androidCores.psiphonSupported();
      _psiphonAvailable = _psiphonSupported && await _androidCores.psiphonAvailable();
    } catch (_) {
      _psiphonAvailable = false;
    }
    _notify();
  }

  Future<void> refreshProxyAvailability() async {
    if (!isLocalProxyCore || isChain) return;
    if (usesBundledProxy) {
      if (_core == CoreKind.psiphon) await _refreshPsiphon();
      return;
    }
    final core = _core;
    final host = proxyHost;
    final port = proxyPort;
    final available = await _resolveLocalProxy() != null;
    if (core != _core || host != proxyHost || port != proxyPort) return;
    if (available == _localProxyAvailable) return;
    _localProxyAvailable = available;
    _notify();
  }

  /// Re-checks for an Xray binary after the user installs one.
  Future<void> refreshXrayAvailability() async {
    if (!XrayCore.isSupported) return;
    final available = await XrayCore.findBinary() != null;
    if (available == _xrayAvailable) return;
    _xrayAvailable = available;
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
    await _saveStats();
    _notify();
  }

  /// Checks reachability over the active outbound, or directly when offline.
  Future<void> checkConnection() async {
    if (_verifying || (isChain && !isConnected)) return;
    _verifying = true;
    _verifyError = null;
    _notify();
    final watch = Stopwatch()..start();
    _lastVerifyMs = 0;
    try {
      if (isConnected) {
        final outbound = _core == CoreKind.singbox
            ? activeServer?.tag
            : 'external';
        if (outbound == null || await _api.resolveBaseUrl() == null) {
          _lastVerifyMs = 0;
          _verifyError = 'No active outbound';
          return;
        }
        final series = await _api.sampleLatency(outbound, count: 2);
        _lastVerifyMs = series.medianMs ?? 0;
        if (_lastVerifyMs == 0) {
          _verifyError = 'HTTPS probe failed';
          return;
        }
      } else {
        final response = await http
            .get(Uri.parse(_kCheckUrl))
            .timeout(const Duration(seconds: 7));
        if (response.statusCode != 204) {
          _lastVerifyMs = 0;
          _verifyError = 'HTTP ${response.statusCode}';
          return;
        }
        _lastVerifyMs = math.max(1, watch.elapsedMilliseconds);
      }
      _lastVerifiedAt = DateTime.now();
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
          _meter.reset();
          _flushedBytes = 0;
          _traffic = null;
          _usageSamples.clear();
          _latencySamples.clear();
          _lossSamples.clear();
        }
        if (_measurementSession) {
          // A measurement instance must never look like a user connection:
          // no session timer, no statistics, no reconnect logic.
          notifyListeners();
          return;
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
          _lastHealthCheckMs = null;
          _healthChecks = 0;
          _healthFailures = 0;
          _startHealthTimer();
          _connectedSince ??= DateTime.now();
          _startTicker();
          _startSweepTimer();
          if (!_countedConnection) {
            _countedConnection = true;
            _successConnections++;
            unawaited(_saveStats());
          }
          if (!isLocalProxyCore && _selectedServerTag != null) {
            unawaited(_applySelectionAfterStart());
          }
          // Measure the nodes that actually exist, then let automatic mode find
          // one that really downloads instead of trusting a stale group order.
          unawaited(
            Future<void>.delayed(const Duration(seconds: 2), () {
              if (isConnected) unawaited(measureAllDelays(force: true));
            }),
          );
        } else if (state is ProxyStopped) {
          _stopSweepTimer();
          _stopHealthTimer();
          _startingSince = null;
          _connectWatchdog?.cancel();
          _activeZeroDelays = 0;
          _lastSweepAt = null;
          _throughputFailures = 0;
          _activeMbps = null;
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
          if (unexpected) unawaited(_stopCore());
          unawaited(measureAllDelays());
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
        notifyListeners();
      }),
    );

    try {
      _subscriptions.add(
        _engine.connectedStatusStream.listen((status) {
          _traffic = status;
          final accepted = _meter.update(
            downTotal: status.downlinkTotal,
            upTotal: status.uplinkTotal,
            at: DateTime.now(),
            available: status.trafficAvailable,
          );
          if (accepted) {
            // Trust the engine's own smoothed rate when it publishes one, and
            // keep the measured delta rate when it does not (Android often
            // reports totals only).
            _downlinkRate = status.downlink > 0
                ? status.downlink
                : _meter.downlinkRate;
            _uplinkRate = status.uplink > 0 ? status.uplink : _meter.uplinkRate;
          }
          _maybeFlush();
          notifyListeners();
        }),
      );
    } catch (_) {
      // Traffic is best-effort; some platforms may not implement it.
    }
  }

  // ---------------------------------------------------------- health probes

  /// Health polling backs off while everything is healthy.
  ///
  /// A fixed 30 s timer kept the radio awake for the whole session. The active
  /// node only needs a fast check right after connecting, then progressively
  /// slower checks; any failure, network change or resume resets it.
  Duration get _healthInterval =>
      const [Duration(seconds: 20), Duration(seconds: 45), Duration(seconds: 90)][
        _healthCheckLevel.clamp(0, 2)
      ];

  int _healthCheckLevel = 0;

  void _startHealthTimer() {
    _healthTimer?.cancel();
    _healthCheckLevel = 0;
    _scheduleHealthCheck(const Duration(seconds: 10));
  }

  void _scheduleHealthCheck(Duration delay) {
    _healthTimer?.cancel();
    _healthTimer = Timer(delay, () async {
      if (!isConnected) return;
      await _checkActiveHealth();
      if (!isConnected) return;
      // A backgrounded app still detects a dead tunnel, just far less often.
      _scheduleHealthCheck(
        _foreground ? _healthInterval : const Duration(minutes: 3),
      );
    });
  }

  void _bumpHealthLevel() {
    if (_healthCheckLevel < 2) _healthCheckLevel++;
  }

  void _stopHealthTimer() {
    _healthTimer?.cancel();
    _healthTimer = null;
    _healthCheckLevel = 0;
  }

  /// Probes the active connection through the engine's own controller so a
  /// measurement reflects the proxy path, not the CDN edge in front of it.
  Future<void> _checkActiveHealth() async {
    if (!isConnected || _measuringAll || _networkType == 'none') return;
    final running = _healthCheckFuture;
    if (running != null) return;
    final future = _checkActiveHealthOnce();
    _healthCheckFuture = future;
    try {
      await future;
    } finally {
      if (identical(_healthCheckFuture, future)) _healthCheckFuture = null;
    }
  }

  Future<void> _checkActiveHealthOnce() async {
    final server = activeServer;
    final core = _core;
    if (server == null && !isLocalProxyCore) return;
    final intent = _connectIntent;
    void clearUnverifiedChain() {
      if (isChain && core == _core && isConnected && intent == _connectIntent) {
        _lastHealthCheckMs = null;
        _notify();
      }
    }
    if (await _api.resolveBaseUrl() == null) {
      clearUnverifiedChain();
      return;
    }
    final series = await _api.sampleLatency(
      core == CoreKind.singbox ? server!.tag : 'external',
      count: 2,
    );
    if (!isConnected || intent != _connectIntent || core != _core ||
        server?.tag != activeServer?.tag || series.unavailable) {
      if (series.unavailable) clearUnverifiedChain();
      return;
    }

    final now = DateTime.now();
    _lastHealthCheckAt = now;
    _healthChecks += series.attempts;
    _healthFailures += series.attempts - series.successes;
    final median = series.medianMs;
    _lastHealthCheckMs = median;
    if (median != null) {
      if (server != null) {
        _recordDelay(server.tag, series, now);
        _saveHealthSoon();
        unawaited(_saveDelays());
      }
      _activeZeroDelays = 0;
      _bumpHealthLevel();
      _notify();
      return;
    }
    if (server == null || core != CoreKind.singbox) {
      _notify();
      return;
    }
    _activeZeroDelays++;
    if (_activeZeroDelays < 3) {
      _notify();
      return;
    }
    _activeZeroDelays = 0;
    _healthCheckLevel = 0;
    _recordDelay(server.tag, series, now);
    unawaited(_saveDelays());
    _log(ConnectionEventKind.healthDrop, tag: server.tag);
    _saveHealthSoon();
    _notify();
    await _considerAutoSwitch(server);
  }

  /// Tries a few candidate nodes with a real download and keeps the first one
  /// that is actually usable.
  ///
  /// This is the practical answer to a feed where the ping test passes for a
  /// handful of nodes and real traffic works for an overlapping but different
  /// handful: order candidates, measure, stop as soon as one is good.
  Future<void> _calibrate({bool force = false}) async {
    if (isLocalProxyCore) return;
    if (_core == CoreKind.xray) return;
    if (!isConnected || !isAutomatic) return;
    final now = DateTime.now();
    if (!force &&
        _lastCalibrateAt != null &&
        now.difference(_lastCalibrateAt!) < const Duration(minutes: 10)) {
      return;
    }
    _lastCalibrateAt = now;

    final mobile = _networkType == 'mobile';
    final quarantined = <String>{
      for (final server in _catalog.servers)
        if (_health.isQuarantined(server.tag, now)) server.tag,
    };
    final candidates = calibrationOrder(
      servers: _catalog.servers,
      delays: _delays,
      quarantined: quarantined,
      activeTag: activeServer?.tag,
      limit: mobile ? 3 : 4,
    );
    if (candidates.isEmpty) return;

    for (final tag in candidates) {
      if (!isConnected || !isAutomatic) return;
      if (!await _selectNode(tag, reason: 'auto')) continue;
      final sample = await _throughput.measure(
        maxBytes: mobile ? 256 * 1024 : 512 * 1024,
      );
      if (!isConnected) return;
      final at = DateTime.now();
      if (sample.failed || !sample.usable) {
        _health.recordFailure(tag, at);
        _saveHealthSoon();
        continue;
      }
      _health.recordThroughput(tag, sample.mbps!, at);
      _activeMbps = sample.mbps;
      _throughputFailures = 0;
      _lastThroughputAt = at;
      _saveHealthSoon();
      _notify();
      if ((sample.mbps ?? 0) >= _goodEnoughMbps) return;
    }
    // Nothing was good enough; keep whatever is selected and let the regular
    // health loop try again later.
  }

  /// A node above this is kept instead of continuing to probe candidates.
  static const _goodEnoughMbps = 2.0;

  /// Measures throughput on the active node and reacts to a collapsing tunnel.
  ///
  /// A node can pass the latency check and still deliver almost nothing; that
  /// is the "connected but video will not load" report. Two bad samples in a
  /// row mark the node unhealthy and hand over to the switch logic.
  Future<void> _verifyActiveThroughput({bool force = false}) async {
    if (!isConnected) return;
    // Downloading hundreds of kilobytes in the background would waste the
    // user's data; the first sample after returning to the app is enough.
    if (!_foreground && !force) return;
    final server = activeServer;
    if (server == null) return;
    final mobile = _networkType == 'mobile';
    final interval = mobile
        ? const Duration(minutes: 20)
        : const Duration(minutes: 8);
    final now = DateTime.now();
    if (!force &&
        _lastThroughputAt != null &&
        now.difference(_lastThroughputAt!) < interval) {
      return;
    }
    _lastThroughputAt = now;

    final sample = await _throughput.measure(
      maxBytes: mobile ? 256 * 1024 : 512 * 1024,
    );
    if (!isConnected || activeServer?.tag != server.tag) return;

    final at = DateTime.now();
    if (sample.failed || !sample.usable) {
      _throughputFailures++;
      _activeMbps = null;
      if (_throughputFailures >= 2) {
        _throughputFailures = 0;
        _health.recordFailure(server.tag, at);
        _log(
          ConnectionEventKind.healthDrop,
          tag: server.tag,
          detail: 'throughput',
        );
        _saveHealthSoon();
        _notify();
        await _considerAutoSwitch(server);
      }
      return;
    }

    _throughputFailures = 0;
    _activeMbps = sample.mbps;
    _health.recordThroughput(server.tag, sample.mbps!, at);
    _saveHealthSoon();
    _notify();
    if ((sample.mbps ?? 0) < _unusableMbps) {
      _log(
        ConnectionEventKind.healthDrop,
        tag: server.tag,
        detail: 'slow',
      );
      await _considerAutoSwitch(server);
    }
  }

  /// Below this a node is not usable for pages or video, whatever its ping.
  static const _unusableMbps = 0.5;

  /// Chooses the best measured node while staying in automatic mode.
  Future<void> _maybeAutoPick({bool force = false}) async {
    if (isLocalProxyCore) return;
    if (_core == CoreKind.xray) return;
    if (!isConnected || !isAutomatic) return;
    final now = DateTime.now();
    if (!force &&
        _lastAutoPickAt != null &&
        now.difference(_lastAutoPickAt!) < const Duration(seconds: 60)) {
      return;
    }
    final best = recommendedServer;
    if (best == null) return;
    final current = activeServer;
    if (current != null && current.tag == best.tag) return;
    if (current != null && !force) {
      final currentScore = scoreOf(current);
      final bestScore = scoreOf(best);
      // Only move for a meaningful gain; constant switching is its own bug.
      if (currentScore != null &&
          bestScore != null &&
          currentScore - bestScore < 60) {
        return;
      }
    }
    _lastAutoPickAt = now;
    await _selectNode(best.tag, reason: 'auto');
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
    await _selectNode(best.tag, reason: 'auto-switch');
  }

  /// Selects a node through the engine's controller, falling back to the
  /// platform channel when the controller is unavailable.
  ///
  /// The controller path is what makes automatic mode deterministic: the plugin
  /// only selects inside a group, while `/proxies/<root>` accepts a concrete
  /// node and reports whether it worked.
  Future<bool> _selectNode(String tag, {required String reason}) async {
    final server = _catalog.resolve(tag);
    final target = server?.tag ?? tag;
    final root = _rootGroup?.tag ?? _catalog.rootTag;
    var ok = await _api.select(root, target);
    if (!ok) {
      try {
        await _engine.selectOutbound(groupTag: root, outboundTag: target);
        ok = true;
      } catch (e) {
        if (server != null) {
          _health.recordFailure(server.tag, DateTime.now());
          _saveHealthSoon();
        }
        if (reason != 'auto' && reason != 'auto-switch') {
          _error = AppError(AppErrorKind.nodeSelect, detail: _short(e));
        }
        _log(
          ConnectionEventKind.failure,
          tag: server?.tag,
          detail: 'switch failed',
        );
        _notify();
        return false;
      }
    }
    _log(
      reason == 'manual'
          ? ConnectionEventKind.switchServer
          : ConnectionEventKind.autoSwitch,
      tag: target,
    );
    _notify();
    return true;
  }

  ServerInfo? _bestAlternative(ServerInfo failed) {
    ServerInfo? best;
    double? bestScore;
    for (final server in _catalog.servers) {
      if (server.tag == failed.tag) continue;
      final score = scoreOf(server);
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
      final timeout = usesBundledProxy ? 80 : 40;
      if (DateTime.now().difference(since) > Duration(seconds: timeout)) {
        _connectWatchdog?.cancel();
        unawaited(_abortStuckConnect());
      }
    });
  }

  Future<void> _abortStuckConnect() async {
    if (_aborting) return;
    _aborting = true;
    _connectIntent++;
    _startingSince = null;
    try {
      await _engine.stopVpn();
    } catch (_) {
      // The engine is already unhealthy; the user still gets a clear error.
    }
    await _stopCore();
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

  /// Coalesces health writes: a sweep records dozens of samples and each one
  /// must not touch disk on the UI isolate.
  void _saveHealthSoon() {
    if (_healthSaveTimer != null) return;
    _healthDirty = true;
    _healthSaveTimer = Timer(const Duration(seconds: 3), () {
      _healthSaveTimer = null;
      if (!_healthDirty) return;
      _healthDirty = false;
      unawaited(_saveHealth());
    });
  }

  // -------------------------------------------------------------- latency

  /// Re-measures server latency on demand (also used by settings).
  Future<void> refreshLatency() => measureAllDelays(force: true);

  /// Measures real per-node latency through the engine.
  ///
  /// Connected: the running tunnel is used. Disconnected on Windows: a short
  /// measurement instance runs with the TUN inbound removed, so the app can make
  /// a real request through every node without touching system routing. Android
  /// cannot start the engine without VpnService consent, so it stays unmeasured
  /// until a connection exists: an honest "—" instead of a TCP handshake that
  /// only measured a shared CDN edge.
  Future<void> measureAllDelays({bool force = false}) async {
    if (_core != CoreKind.singbox) {
      if (isConnected) await _checkActiveHealth();
      return;
    }
    if (_catalog.isEmpty) return;
    if (!force && (!_foreground || _networkType == 'mobile')) return;
    if (isConnected) {
      await _sweepDelays(force: force);
      return;
    }
    if (!Platform.isWindows) return;
    if (_probingReal || _busy) return;
    _probingReal = true;
    _notify();
    try {
      await _repository.prepareForEngine(
        ProfileTuning.measurementProfile(_profileJson),
        'measure',
      );
      _measurementSession = true;
      _notify();
      await _engine.startVpn();
      if (await _api.resolveBaseUrl(force: true) == null) return;
      await _measureNodes(throughTunnel: false);
    } catch (_) {
      // Measurement is advisory: a failure must never break the app.
    } finally {
      try {
        await _engine.stopVpn();
      } catch (_) {
        // Nothing to stop.
      }
      await _repository.prepareForEngine(_profileJson, 'arsalanConfs');
      _measurementSession = false;
      _probingReal = false;
      _notify();
    }
  }

  /// Fills the list with real measurements while a tunnel is up.
  Future<void> _sweepDelays({bool force = false}) async {
    if (isLocalProxyCore) return;
    // Under Xray the engine exposes one proxy (the Xray link), so per-node
    // latency cannot be measured through the controller.
    if (_core == CoreKind.xray) return;
    if (!isConnected || _catalog.isEmpty || _measuringAll) return;
    if (!_foreground && !force) return;
    final running = _sweepFuture;
    if (running != null) {
      await running;
      return;
    }
    final now = DateTime.now();
    if (!force &&
        _lastSweepAt != null &&
        now.difference(_lastSweepAt!) < const Duration(minutes: 4)) {
      return;
    }
    final future = _sweepDelaysOnce();
    _sweepFuture = future;
    try {
      await future;
    } finally {
      if (identical(_sweepFuture, future)) _sweepFuture = null;
    }
  }

  Future<void> _sweepDelaysOnce() async {
    await _measureNodes(throughTunnel: true);
    if (!_health.hasThroughput(DateTime.now())) {
      await _calibrate();
    } else {
      await _verifyActiveThroughput();
      await _maybeAutoPick();
    }
  }

  /// The shared worker: bounded window, rotating cursor, early stop.
  Future<void> _measureNodes({required bool throughTunnel}) async {
    _probing = true;
    _notify();
    try {
      await _measureNodesInner(throughTunnel: throughTunnel);
    } finally {
      _probing = false;
      _notify();
    }
  }

  Future<void> _measureNodesInner({required bool throughTunnel}) async {
    if (await _api.resolveBaseUrl(force: true) == null) {
      if (throughTunnel) await _runUrlTest(groupTag: _catalog.defaultGroupTag);
      return;
    }

    final all = [..._catalog.servers]..sort((a, b) => a.feedRank.compareTo(b.feedRank));
    if (all.isEmpty) return;
    // A full pass over a feed where most nodes are blocked costs minutes of
    // radio time and battery. Sweep a bounded window, rotated every round, and
    // stop early once enough nodes answered to give automatic mode a choice.
    const window = 24;
    const enough = 8;
    final generation = _catalogGeneration;
    final start = _sweepCursor % all.length;
    final candidates = <(ServerInfo, int)>[];
    final now = DateTime.now();
    for (var offset = 0; offset < all.length && candidates.length < window; offset++) {
      final server = all[(start + offset) % all.length];
      if (_health.isQuarantined(server.tag, now)) continue;
      candidates.add((server, offset));
    }
    if (candidates.isEmpty) return;
    var reliable = 0;

    final measured = <String, LatencySeries>{};
    var cursor = 0;
    final intent = _connectIntent;
    bool stillRunning() =>
        intent == _connectIntent && _core == CoreKind.singbox &&
        generation == _catalogGeneration &&
        (throughTunnel ? isConnected : _probingReal);

    Future<void> worker() async {
      while (cursor < candidates.length) {
        if (!stillRunning()) return;
        if (reliable >= enough) return;
        final (server, _) = candidates[cursor++];
        final series = await _api.sampleLatency(server.tag);
        if (series.successes >= 2) reliable++;
        if (!series.unavailable) measured[server.tag] = series;
      }
    }

    await Future.wait(
      List.generate(math.min(6, candidates.length), (_) => worker()),
    );
    if (!stillRunning() || cursor == 0) return;
    if (measured.values.every((series) => series.successes == 0) &&
        !await _api.isReachable()) {
      return;
    }
    if (!stillRunning()) return;
    _sweepCursor = start + candidates[cursor - 1].$2 + 1;
    final at = DateTime.now();
    _lastSweepAt = at;
    for (final entry in measured.entries) {
      _recordDelay(entry.key, entry.value, at);
    }
    if (measured.isNotEmpty) {
      _saveHealthSoon();
      unawaited(_saveDelays(force: true));
    }
  }

  void _recordDelay(String tag, LatencySeries series, DateTime at) {
    final median = series.medianMs;
    final delays = Map<String, int>.of(_delays);
    if (median == null || series.successes * 2 <= series.attempts) {
      delays.remove(tag);
      _health.recordFailure(tag, at);
    } else {
      delays[tag] = median;
      _health.recordLatencySeries(
        tag,
        median,
        at,
        successes: series.successes,
        failures: series.attempts - series.successes,
        jitter: series.jitterMs,
      );
    }
    _delays = Map.unmodifiable(delays);
    _delaysAt = at;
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

  void _startSweepTimer() {
    _sweepTimer ??= Timer.periodic(
      const Duration(minutes: 4),
      (_) {
        if (!isConnected) return;
        unawaited(_sweepDelays());
      },
    );
  }

  void _stopSweepTimer() {
    _sweepTimer?.cancel();
    _sweepTimer = null;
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
    final pruned = <String, int>{};
    for (final entry in _delays.entries) {
      // A delay measured under an alias belongs to the canonical node.
      final server = _catalog.resolve(entry.key);
      if (server == null) continue;
      final existing = pruned[server.tag];
      if (existing == null || entry.value < existing) {
        pruned[server.tag] = entry.value;
      }
    }
    if (pruned.length != _delays.length ||
        pruned.entries.any((entry) => _delays[entry.key] != entry.value)) {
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
    if (_busy || _probingReal) return;
    final intent = ++_connectIntent;
    _manualDisconnect = false;
    _cancelReconnect();
    _startingSince = DateTime.now();
    _activeZeroDelays = 0;
    _startConnectWatchdog();
    _busy = true;
    _error = null;
    _notify();
    try {
      await _coreStop;
      if (intent != _connectIntent) return;
      if ((!isLocalProxyCore || isChain) && (_profileJson.isEmpty || _catalog.isEmpty)) {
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
      if (isChain) {
        final plan = _chain;
        final catalog = _chainCatalog;
        if (!chainReady) {
          _error = const AppError(AppErrorKind.chainIncomplete);
          _registerFailure();
          return;
        }
        LocalProxyCore? gateway;
        if (plan.entry != ChainEntry.servers) {
          gateway = await _chainGateway();
          if (intent != _connectIntent) return;
          if (gateway == null) {
            _error = const AppError(AppErrorKind.coreUnavailable);
            _registerFailure();
            return;
          }
        }
        if (!identical(catalog, _chainCatalog)) {
          _error = const AppError(AppErrorKind.chainIncomplete);
          _registerFailure();
          return;
        }
        final json = catalog.build(plan, gateway: gateway);
        _runningPath = chainPath;
        _throughput = ThroughputProbe(findProxy: ProfileEndpoints.fallback.findProxy);
        await _repository.prepareForEngine(json, 'arsalanConfs');
      } else if (_core == CoreKind.xray) {
        final tag = await _startXrayForCurrentSelection();
        if (intent != _connectIntent) return;
        if (tag == null) {
          _error ??= const AppError(AppErrorKind.coreUnavailable);
          _registerFailure();
          return;
        }
      } else if (isLocalProxyCore) {
        final proxy = usesBundledProxy
            ? await _startBundledProxy()
            : await _resolveLocalProxy();
        if (intent != _connectIntent) return;
        _localProxyAvailable = proxy != null;
        if (proxy == null) {
          _error = const AppError(AppErrorKind.coreUnavailable);
          _registerFailure();
          return;
        }
        _activeProxy = proxy;
        _throughput = ThroughputProbe(findProxy: ProfileEndpoints.fallback.findProxy);
        await _repository.prepareForEngine(_localProfile(proxy), 'arsalanConfs');
      } else {
        _throughput = ThroughputProbe(
          findProxy: ProfileEndpoints.fromProfile(_profileJson).findProxy,
        );
        await _repository.prepareForEngine(_profileJson, 'arsalanConfs');
      }
      if (intent != _connectIntent) return;

      if (Platform.isWindows) {
        await _ensureWindowsService();
      } else if (Platform.isAndroid) {
        if (!await Permission.notification.isGranted) {
          await Permission.notification.request();
        }
      }
      if (intent != _connectIntent) return;
      if (Platform.isAndroid) {
        if (usesAndroidCore) {
          await _excludeAndroidCoreFromTunnel();
        } else {
          await _restoreAndroidRouting();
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
      if (!isLocalProxyCore && _selectedServerTag != null) {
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
      if (failed) {
        await _stopCore();
        _retryAfterFailedConnect();
      }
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
      AppErrorKind.chainIncomplete,
      AppErrorKind.noProfile,
      AppErrorKind.unsupportedFormat,
      AppErrorKind.vpnPermission,
      AppErrorKind.noActivity,
      AppErrorKind.serviceInstall,
    };
    if (permanent.contains(kind)) return;
    _scheduleReconnect();
  }

  /// Starts Xray for the current selection and prepares sing-box to use it.
  ///
  /// Returns the node tag Xray is running, or null when the node cannot be run
  /// by Xray (unsupported protocol/transport or a TLS setting Xray removed).
  Future<String?> _startXrayForCurrentSelection() async {
    final supported = XrayConfig.supportedTags(_profileJson);
    if (supported.isEmpty) {
      _error = const AppError(AppErrorKind.coreUnavailable);
      return null;
    }
    final preferred =
        _selectedServerTag ?? recommendedServer?.tag ?? supported.first;
    final tag = supported.contains(preferred) ? preferred : supported.first;
    try {
      await _xray.start(profileJson: _profileJson, nodeTag: tag);
    } on XrayException catch (error) {
      _error = AppError(AppErrorKind.coreUnavailable, detail: error.message);
      return null;
    }
    _activeXrayTag = tag;
    // Probes speak HTTP proxying; Xray's control port is the HTTP inbound.
    _throughput = ThroughputProbe(
      findProxy: 'PROXY 127.0.0.1:${_xray.probePort}',
    );
    await _repository.prepareForEngine(
      XrayCore.singboxProfile(socksPort: _xray.socksPort),
      'arsalanConfs',
    );
    return tag;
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
      await _stopCore();
      _activeXrayTag = null;
      _busy = false;
      _traffic = null;
      _notify();
    }
  }

  Future<LocalProxyCore?> _chainGateway() async {
    if (usesBundledProxy) return _startBundledProxy();
    if (!Platform.isWindows || !usesTor) return null;
    // Windows Tor runs outside the client. Never substitute a different
    // service if a user-selected listener stops answering.
    final selected = _prefs?.getInt('$_kProxyPort.tor');
    final savedHost = _prefs?.getString('$_kProxyHost.tor');
    final host = savedHost == null || savedHost.toLowerCase() == 'localhost'
        ? '127.0.0.1' : savedHost;
    if (InternetAddress.tryParse(host)?.isLoopback != true) return null;
    for (final port in selected == null ? [9050, 9150] : [selected]) {
      if (port == 2080 || port == 9090) continue;
      final proxy = LocalProxyCore(host: host, port: port, label: 'Tor');
      if (await proxy.isReachable()) return proxy;
    }
    return null;
  }

  Future<LocalProxyCore?> _startBundledProxy() async {
    try {
      if (usesTor) return await _androidCores.startTor();
      if (await _androidCores.psiphonAvailable()) {
        return await _androidCores.startPsiphon();
      }
    } catch (_) {
      // Configuration and startup details may contain private endpoints.
    }
    return null;
  }

  /// The current sing-box Android service reads per-app rules from MMKV.
  /// Excluding this UID keeps the integrated cores' sockets out of their own
  /// tunnel while the other apps still use the VPN.
  Future<void> _excludeAndroidCoreFromTunnel() async {
    final prefs = _prefs;
    if (prefs == null) throw StateError('Android routing preferences unavailable.');
    final settings = CsSettingsStorage();
    final mode = settings.getPerAppProxyMode();
    const excludeMode = 2;
    if (mode == 1) {
      throw StateError('Allowlist routing conflicts with Android native cores.');
    }
    final original = settings.getAppList(excludeMode);
    final package = await androidCoresChannel.invokeMethod<String>('packageName');
    if (package == null) throw StateError('Android application ID unavailable.');
    if (!prefs.containsKey(_kNativeRouting)) {
      final saved = await prefs.setString(
        _kNativeRouting,
        jsonEncode({'mode': mode, 'exclude': original}),
      );
      if (!saved) throw StateError('Could not save Android routing preferences.');
    }
    settings.setAppList([
      if (mode == excludeMode) ...original.where((value) => value != package),
      package,
    ], excludeMode);
  }

  Future<void> _restoreAndroidRouting() async {
    final backup = _prefs?.getString(_kNativeRouting);
    if (backup == null) return;
    final original = jsonDecode(backup) as Map<String, dynamic>;
    final settings = CsSettingsStorage();
    settings.setAppList(List<String>.from(original['exclude'] as List), 2);
    settings.setPerAppProxyMode(original['mode'] as int);
    await _prefs?.remove(_kNativeRouting);
  }

  Future<void> _stopCore() {
    final running = _coreStop;
    if (running != null) return running;
    final future = _stopCoreOnce().whenComplete(() {
      _coreStop = null;
    });
    _coreStop = future;
    return future;
  }

  Future<void> _stopCoreOnce() async {
    try {
      await _xray.stop();
      if (Platform.isAndroid || Platform.isWindows) await _androidCores.stop();
    } catch (_) {
      // Still restore per-app settings after a native shutdown failure.
    }
    if (Platform.isAndroid) {
      try {
        await _restoreAndroidRouting();
      } catch (_) {
        _log(ConnectionEventKind.failure, detail: 'Android routing restore');
      }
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
      // A chain is pinned for the whole session. Refresh only the catalog
      // used on the next connect, never replace a live chain by the raw feed.
      if (isConnected && !isChain) {
        // Keep the active core's side of the setup when the catalog updates.
        final proxy = isLocalProxyCore ? _activeProxy : null;
        if (proxy != null) {
          await _repository.prepareForEngine(
            _localProfile(proxy),
            'arsalanConfs',
          );
        } else if (_core == CoreKind.xray) {
          await _repository.prepareForEngine(
            XrayCore.singboxProfile(socksPort: _xray.socksPort),
            'arsalanConfs',
          );
        } else {
          await _repository.prepareForEngine(_profileJson, 'arsalanConfs');
        }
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
    final next = await ServerCatalog.parseAsync(bundle.json);
    if (next.isEmpty && !_catalog.isEmpty) {
      // A blank or broken reply must not wipe a working server list.
      throw const SubscriptionException(AppError(AppErrorKind.unsupportedFormat));
    }
    // Country-index tags can move to another server when feed ranks change.
    final previous = _catalog;
    final pinned = selectedServer;
    final unchanged = {
      for (final s in next.servers)
        if (previous.byTag(s.tag)?.identityHash == s.identityHash) s.tag,
    };
    _delays = Map.unmodifiable({for (final e in _delays.entries) if (unchanged.contains(e.key)) e.key: e.value});
    _health.prune(unchanged);
    if (pinned != null) {
      _selectedServerTag = next.servers
          .where((s) => s.identityHash == pinned.identityHash)
          .firstOrNull?.tag;
    }
    _sweepCursor = 0;
    _profileJson = bundle.json;
    _catalog = next;
    _chainCatalog = ChainCatalog.parse(_profileJson, _catalog);
    _catalogGeneration++;
    _updatedAt = bundle.updatedAt;
    if (_core == CoreKind.singbox) {
      _throughput = ThroughputProbe(
        findProxy: ProfileEndpoints.fromProfile(bundle.json).findProxy,
      );
    }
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
      if (pinned != null && pinned.tag != _selectedServerTag) {
        await _prefs?.setString(_kServer, _selectedServerTag ?? '');
      }
      await _saveHealth();
      await _saveDelays(force: true);
      await _repository.writeCachedProfile(bundle.json);
      await _prefs?.setInt(_kUpdated, bundle.updatedAt.millisecondsSinceEpoch);
    } catch (_) {
      // A failed cache write must not hide a successfully parsed catalog.
    }
    if (!_catalog.isEmpty) unawaited(measureAllDelays());
  }

  /// Selects a server, or auto mode when [server] is null.
  Future<void> selectServer(ServerInfo? server) async {
    if (isLocalProxyCore || _measuringAll || _busy || isTransitioning) return;
    if (_core == CoreKind.xray && server != null &&
        !XrayConfig.supportedTags(_profileJson).contains(server.tag)) {
      _error = const AppError(AppErrorKind.coreUnavailable);
      _notify();
      return;
    }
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
    if (isLocalProxyCore) return;
    if (_core == CoreKind.xray) {
      final target = _selectedServerTag ?? recommendedServer?.tag;
      if (target != null && target != _activeXrayTag) {
        await _restartXray(target, reason: _selectedServerTag == null ? 'auto' : 'manual');
      }
      return;
    }
    final target = _selectedServerTag ?? _catalog.defaultGroupTag;
    if (target.isEmpty) return;
    final ok = await _selectNode(target, reason: _selectedServerTag == null ? 'auto' : 'manual');
    if (ok) await _verifyActiveThroughput(force: true);
  }

  /// Restarts Xray for [tag] while the tunnel stays up.
  ///
  /// Xray has no runtime selector for outbounds, so a switch is a restart of the
  /// proxy process; sing-box keeps its SOCKS outbound and needs no reload.
  Future<bool> _restartXray(String tag, {required String reason}) async {
    final server = _catalog.resolve(tag);
    final target = server?.tag ?? tag;
    if (!XrayConfig.supportedTags(_profileJson).contains(target)) {
      _error = const AppError(AppErrorKind.coreUnavailable);
      _notify();
      return false;
    }
    try {
      await _xray.start(profileJson: _profileJson, nodeTag: target);
    } on XrayException catch (error) {
      _error = AppError(AppErrorKind.coreUnavailable, detail: error.message);
      _log(ConnectionEventKind.failure, tag: target, detail: 'xray');
      _notify();
      return false;
    }
    _activeXrayTag = target;
    _lastHealthCheckMs = null;
    _log(
      reason == 'manual' ? ConnectionEventKind.switchServer : ConnectionEventKind.autoSwitch,
      tag: target,
    );
    _notify();
    return true;
  }

  /// Measures every node's real download speed, one after another.
  ///
  /// Automatic mode only calibrates a few candidates because each measurement
  /// briefly switches the tunnel. This is the explicit "check them all" action:
  /// the user accepts a short pause per node, and the result is remembered for
  /// every later ranking and switch decision.
  Future<void> measureAllServers() async {
    if (isLocalProxyCore) return;
    if (_measuringAll || _sweepFuture != null || !isConnected || _catalog.isEmpty) return;
    _measuringAll = true;
    _measuredServers = 0;
    final now = DateTime.now();
    final core = _core;
    final intent = _connectIntent;
    final original = _activeXrayTag;
    final generation = _catalogGeneration;
    final allowed = core == CoreKind.xray ? xrayTags.toSet() : null;
    bool sameConnection() =>
        isConnected && _core == core && _connectIntent == intent &&
        _catalogGeneration == generation;
    final targets = [
      for (final server in _catalog.servers)
        if ((allowed == null || allowed.contains(server.tag)) &&
            !_health.isQuarantined(server.tag, now))
          server,
    ];
    _measureTotal = targets.length;
    _notify();
    try {
      for (final server in targets) {
        if (!sameConnection()) break;
        if (core == CoreKind.xray) {
          // Xray can only run one node at a time: switch, measure, then the
          // final pass leaves the best node selected.
          if (!await _restartXray(server.tag, reason: 'measure')) {
            _measuredServers++;
            _notify();
            continue;
          }
        } else if (!await _selectNode(server.tag, reason: 'measure')) {
          _measuredServers++;
          _notify();
          continue;
        }
        if (!sameConnection()) break;
        final series = await _api.sampleLatency(
          core == CoreKind.xray ? 'external' : server.tag,
        );
        if (!sameConnection()) break;
        if (!series.unavailable) {
          _recordDelay(server.tag, series, DateTime.now());
        }
        final sample = await _throughput.measure(maxBytes: 256 * 1024);
        if (!sameConnection()) break;
        final at = DateTime.now();
        if (sample.failed || !sample.usable) {
          _health.recordFailure(server.tag, at);
        } else {
          _health.recordThroughput(server.tag, sample.mbps!, at);
        }
        _measuredServers++;
        _saveHealthSoon();
        _notify();
      }
    } finally {
      _measuringAll = false;
      _lastThroughputAt = DateTime.now();
      unawaited(_saveHealth());
      unawaited(_saveDelays(force: true));
      if (sameConnection()) {
        if (core == CoreKind.xray) {
          final target = _selectedServerTag ?? recommendedServer?.tag ?? original;
          if (target != null && target != _activeXrayTag) {
            await _restartXray(target, reason: 'measure');
          }
        } else {
          await _maybeAutoPick(force: true);
        }
      }
      _notify();
    }
  }

  /// Called by the shell as the app moves between foreground and background.
  void setForeground(bool value) {
    if (_foreground == value) return;
    _foreground = value;
    if (value && isConnected) {
      unawaited(_verifyActiveThroughput());
      unawaited(_sweepDelays());
    }
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    _notify();
  }

  // ----------------------------------------------------------------- stats

  /// Appends one fixed-cadence sample for the graph.
  ///
  /// Sampling happens on the one-second ticker instead of on every engine
  /// status event, so the chart has a stable time axis and the same reading
  /// cannot be counted twice.
  void _sampleGraph() {
    _usageSamples.add(_downlinkRate + _uplinkRate);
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
    _connectedClock.value = 0;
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
    _failedConnections++;
    unawaited(_saveStats());
  }

  void _failWith(AppError error) {
    _error = error;
    final server = isLocalProxyCore || _selectedServerTag == null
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

  /// Reads the engine's cumulative counters once per tick.
  ///
  /// This is the authoritative source: the plugin's status stream is missing on
  /// Windows, so relying on it left the home screen at 0 B/s. The controller is
  /// local, costs a few hundred microseconds, and works on both platforms. When
  /// it cannot be reached the UI says "unknown" instead of claiming zero.
  Future<void> _pollTraffic() async {
    if (_trafficPolling || !isConnected) return;
    _trafficPolling = true;
    try {
      var totals = await _api.trafficTotals();
      if (totals == null) {
        // The controller may live on another port or have just restarted.
        final now = DateTime.now();
        if (_lastResolveAt == null ||
            now.difference(_lastResolveAt!) > const Duration(seconds: 8)) {
          _lastResolveAt = now;
          if (await _api.resolveBaseUrl(force: true) != null) {
            totals = await _api.trafficTotals();
          }
        }
      }
      if (!isConnected) return;
      if (totals == null) {
        if (_trafficKnown) {
          _trafficKnown = false;
          _trafficRevision.value++;
        }
        return;
      }
      final accepted = _meter.update(
        downTotal: totals.download,
        upTotal: totals.upload,
        at: DateTime.now(),
      );
      if (!accepted) return;
      _trafficKnown = true;
      _downlinkRate = _meter.downlinkRate;
      _uplinkRate = _meter.uplinkRate;
      _maybeFlush();
      _trafficRevision.value++;
    } finally {
      _trafficPolling = false;
    }
  }

  void _startTicker() {
    _ticker ??= Timer.periodic(const Duration(seconds: 1), (_) {
      if (!hasListeners) {
        _stopTicker();
        return;
      }
      // One cadence for the graph and the counters, and only small notifiers
      // rebuild: the whole shell at 1 Hz was a battery and jank cost.
      _sampleGraph();
      _connectedClock.value = connectedSeconds;
      _graphRevision.value++;
      unawaited(_pollTraffic());
    });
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
    if (Platform.isAndroid) androidCoresChannel.setMethodCallHandler(null);
    _stopTicker();
    _probeTimer?.cancel();
    _probeTimer = null;
    _stopSweepTimer();
    _stopHealthTimer();
    _connectWatchdog?.cancel();
    _networkDebounce?.cancel();
    _healthSaveTimer?.cancel();
    _connectedClock.dispose();
    _cancelReconnect();
    _connectivitySubscription?.cancel();
    _api.close();
    unawaited(_stopCore());
    unawaited(_saveHealth());
    unawaited(_saveDelays(force: true));
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_flushTraffic());
    super.dispose();
  }
}
