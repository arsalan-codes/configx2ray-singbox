import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_sing_box/flutter_sing_box.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'subscription_repository.dart';

const _kUrl = 'subscription_url';
const _kName = 'profile_name';
const _kLabel = 'profile_label';
const _kUpdated = 'profile_updated_at';
const _kNodes = 'profile_nodes';
const _kManualPath = 'manual_path';

/// Owns the active profile, the engine lifecycle and the UI state around it.
class VpnController extends ChangeNotifier {
  VpnController({FlutterSingBox? engine, SubscriptionRepository? repository})
      : _engine = engine ?? FlutterSingBox(),
        _repository = repository ?? SubscriptionRepository();

  final FlutterSingBox _engine;
  final SubscriptionRepository _repository;

  SharedPreferences? _prefs;
  final List<StreamSubscription<Object?>> _subscriptions = [];

  bool _busy = false;
  bool _fetching = false;
  String? _error;
  String _profileJson = '';
  String _profileName = 'arsalanConfs';
  String _sourceLabel = 'اشتراک پیش‌فرض';
  String _subscriptionUrl = defaultSubscriptionUrl;
  String? _manualPath;
  DateTime? _updatedAt;
  int _nodeCount = 0;

  ProxyState _proxyState = ProxyState.stopped;
  List<ClientGroup> _groups = const [];
  List<ClientLog> _logs = const [];
  ClientStatus? _traffic;
  String? _activeGroupTag;
  WindowsServiceStatus? _serviceStatus;
  ProxyMode _proxyMode = ProxyMode.tun;

  // ---------------------------------------------------------------- getters

  bool get busy => _busy;
  bool get fetching => _fetching;
  String? get error => _error;
  String get profileName => _profileName;
  String get sourceLabel => _sourceLabel;
  String get subscriptionUrl => _subscriptionUrl;
  String? get manualPath => _manualPath;
  DateTime? get updatedAt => _updatedAt;
  int get nodeCount => _nodeCount;
  ProxyState get proxyState => _proxyState;
  List<ClientGroup> get groups => _groups;
  List<ClientLog> get logs => _logs;
  ClientStatus? get traffic => _traffic;
  WindowsServiceStatus? get serviceStatus => _serviceStatus;
  ProxyMode get proxyMode => _proxyMode;

  bool get isConnected => _proxyState is ProxyStarted;
  bool get isTransitioning =>
      _proxyState is ProxyStarting || _proxyState is ProxyStopping;
  bool get canConnect => !_busy && !_fetching && !isTransitioning;
  bool get hasProfile => _profileJson.isNotEmpty;

  /// The selector that `route.final` points at in the published profile.
  ClientGroup? get rootGroup {
    for (final group in _groups) {
      if (group.tag == 'arsalanConfs') return group;
    }
    for (final group in _groups) {
      if (group.selectable) return group;
    }
    return _groups.isEmpty ? null : _groups.first;
  }

  ClientGroup? get activeGroup {
    final tag = _activeGroupTag;
    if (tag != null) {
      for (final group in _groups) {
        if (group.tag == tag) return group;
      }
    }
    return rootGroup;
  }

  String get activeGroupTag => activeGroup?.tag ?? '';

  /// Node currently used by the root selector, based on the plugin's push.
  String get selectedNode {
    final root = rootGroup;
    if (root == null) return '';
    for (final group in _groups) {
      if (group.tag == root.selected) return '${group.tag} (گروه)';
    }
    return root.selected;
  }

  String get statusLabel {
    if (_error != null && !isConnected) return 'آماده اتصال';
    return switch (_proxyState) {
      ProxyStarted() => 'متصل',
      ProxyStarting() => 'در حال اتصال…',
      ProxyStopping() => 'در حال قطع…',
      ProxyStopped() => 'قطع',
    };
  }

  bool get serviceNeedsInstall =>
      Platform.isWindows && _serviceStatus == WindowsServiceStatus.notInstalled;

  // ------------------------------------------------------------- lifecycle

  Future<void> load() async {
    _prefs = await SharedPreferences.getInstance();
    final prefs = _prefs!;
    _subscriptionUrl = prefs.getString(_kUrl) ?? defaultSubscriptionUrl;
    _profileName = prefs.getString(_kName) ?? 'arsalanConfs';
    _sourceLabel = prefs.getString(_kLabel) ?? 'اشتراک پیش‌فرض';
    _manualPath = prefs.getString(_kManualPath);
    _nodeCount = prefs.getInt(_kNodes) ?? 0;
    final updated = prefs.getInt(_kUpdated);
    if (updated != null) {
      _updatedAt = DateTime.fromMillisecondsSinceEpoch(updated);
    }
    _proxyMode = CsSettingsStorage().proxyMode;
    try {
      _profileJson = await _repository.readCachedProfile() ?? '';
    } catch (_) {
      _profileJson = '';
    }
    _listen();
    if (Platform.isWindows) {
      try {
        _serviceStatus = await _engine.queryServiceStatus();
      } catch (_) {
        _serviceStatus = WindowsServiceStatus.error;
      }
    }
    notifyListeners();

    final stale = _updatedAt == null ||
        DateTime.now().difference(_updatedAt!) > const Duration(hours: 6);
    if (_profileJson.isEmpty || stale) {
      unawaited(refresh(silent: true));
    }
  }

  void _listen() {
    _subscriptions.add(_engine.proxyStateStream.listen((state) {
      _proxyState = state;
      if (state is ProxyStopped && state.errMessage != null) {
        _error = _friendly(state.errMessage!);
      } else if (state is ProxyStarted) {
        _error = null;
      }
      if (!isConnected) _traffic = null;
      notifyListeners();
    }));

    _subscriptions.add(_engine.groupStream.listen((groups) {
      _groups = groups;
      final active = _activeGroupTag;
      if (active != null && !groups.any((group) => group.tag == active)) {
        _activeGroupTag = null;
      }
      notifyListeners();
    }));

    _subscriptions.add(_engine.logStream.listen((entries) {
      if (entries.isEmpty) return;
      _logs = [...entries.reversed, ..._logs].take(200).toList(growable: false);
      notifyListeners();
    }));

    try {
      _subscriptions.add(_engine.connectedStatusStream.listen((status) {
        _traffic = status;
        notifyListeners();
      }));
    } catch (_) {
      // Traffic is best-effort; some platforms may not implement it.
    }
  }

  // --------------------------------------------------------------- actions

  Future<void> connect() async {
    if (_busy) return;
    _busy = true;
    _error = null;
    notifyListeners();
    try {
      if (_profileJson.isEmpty) {
        await refresh();
        if (_profileJson.isEmpty) {
          throw SubscriptionException(
            _error ?? 'پروفایل فعالی وجود ندارد.',
          );
        }
      }
      await _repository.prepareForEngine(_profileJson, _profileName);

      if (Platform.isWindows) {
        await _ensureWindowsService();
      } else if (Platform.isAndroid) {
        if (!await Permission.notification.isGranted) {
          await Permission.notification.request();
        }
      }
      await _engine.startVpn();
    } on PlatformException catch (e) {
      _error = switch (e.code) {
        'NO_ACTIVITY' =>
          'فعالیت برنامه در دسترس نیست؛ برنامه را دوباره باز کنید.',
        'VPN_PERMISSION_DENIED' => 'اجازه ساخت VPN داده نشد.',
        _ => e.message ?? 'شروع VPN ناموفق بود (${e.code}).',
      };
    } catch (e) {
      _error = _friendly(e);
    } finally {
      _busy = false;
      notifyListeners();
    }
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
          'نصب سرویس ویندوز انجام نشد. برای نصب، تأیید دسترسی مدیر (UAC) لازم است.',
        );
      }
      status = await _engine.queryServiceStatus();
    }
    if (status == WindowsServiceStatus.stopped) {
      final started = await _engine.startService();
      if (!started) {
        throw const SubscriptionException('سرویس ویندوز اجرا نشد.');
      }
      status = await _engine.queryServiceStatus();
    }
    _serviceStatus = status;
    notifyListeners();
    if (status == WindowsServiceStatus.error ||
        status == WindowsServiceStatus.unknown) {
      throw const SubscriptionException('سرویس ویندوز در دسترس نیست.');
    }
  }

  Future<void> disconnect() async {
    if (_busy) return;
    _busy = true;
    notifyListeners();
    try {
      await _engine.stopVpn();
    } catch (e) {
      _error = _friendly(e);
    } finally {
      _busy = false;
      _traffic = null;
      notifyListeners();
    }
  }

  /// Downloads (or re-reads) the active profile and applies it when connected.
  Future<void> refresh({bool silent = false}) async {
    if (_fetching) return;
    _fetching = true;
    if (!silent) _error = null;
    notifyListeners();
    try {
      final path = _manualPath;
      final bundle = path != null
          ? await _repository.loadFile(path)
          : await _repository.loadRemote(_subscriptionUrl);
      await _apply(bundle);
      if (isConnected) {
        await _repository.prepareForEngine(_profileJson, _profileName);
        try {
          await _engine.serviceReload();
        } catch (e) {
          _error = 'پروفایل به‌روز شد اما اعمال آن ناموفق بود: ${_friendly(e)}';
        }
      }
    } catch (e) {
      _error = e is SubscriptionException
          ? e.message
          : 'دریافت اشتراک ناموفق بود: ${_friendly(e)}';
    } finally {
      _fetching = false;
      notifyListeners();
    }
  }

  Future<void> _apply(ProfileBundle bundle) async {
    _profileJson = bundle.json;
    _profileName = bundle.name;
    _sourceLabel = bundle.sourceLabel;
    _nodeCount = bundle.nodes;
    _updatedAt = bundle.updatedAt;
    await _repository.writeCachedProfile(bundle.json);
    final prefs = _prefs;
    if (prefs != null) {
      await prefs.setString(_kName, _profileName);
      await prefs.setString(_kLabel, _sourceLabel);
      await prefs.setInt(_kNodes, _nodeCount);
      await prefs.setInt(_kUpdated, _updatedAt!.millisecondsSinceEpoch);
    }
  }

  Future<void> saveSubscriptionUrl(String url) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    _subscriptionUrl = trimmed;
    _manualPath = null;
    await _prefs?.setString(_kUrl, trimmed);
    await _prefs?.remove(_kManualPath);
    notifyListeners();
    await refresh();
  }

  Future<void> importFile(String path) async {
    _manualPath = path;
    _sourceLabel = p.basename(path);
    await _prefs?.setString(_kManualPath, path);
    notifyListeners();
    await refresh();
  }

  Future<void> clearManualFile() async {
    if (_manualPath == null) return;
    _manualPath = null;
    await _prefs?.remove(_kManualPath);
    _sourceLabel = 'اشتراک آنلاین';
    notifyListeners();
    await refresh();
  }

  void setActiveGroup(String tag) {
    _activeGroupTag = tag;
    notifyListeners();
  }

  Future<void> selectNode(String groupTag, String outboundTag) async {
    _error = null;
    notifyListeners();
    try {
      await _engine.selectOutbound(
        groupTag: groupTag,
        outboundTag: outboundTag,
      );
      for (final group in _groups) {
        if (group.tag == groupTag) group.selected = outboundTag;
      }
      notifyListeners();
    } catch (e) {
      _error = 'تغییر نود ناموفق بود: ${_friendly(e)}';
      notifyListeners();
    }
  }

  Future<void> setProxyMode(ProxyMode mode) async {
    if (_proxyMode == mode) return;
    _proxyMode = mode;
    CsSettingsStorage().proxyMode = mode;
    notifyListeners();
  }

  void clearError() {
    if (_error == null) return;
    _error = null;
    notifyListeners();
  }

  static String _friendly(Object error) {
    final text = error.toString().replaceFirst('Exception: ', '');
    return text.length > 220 ? '${text.substring(0, 220)}…' : text;
  }

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}
