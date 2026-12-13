import 'package:arsalan_confs/src/events.dart';
import 'package:arsalan_confs/src/i18n/language.dart';
import 'package:arsalan_confs/src/i18n/locale_controller.dart';
import 'package:arsalan_confs/src/ui/shell.dart';
import 'package:arsalan_confs/src/theme.dart';
import 'package:arsalan_confs/src/proxy_chain.dart';
import 'package:arsalan_confs/src/models/server_info.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:arsalan_confs/src/update/update_controller.dart';
import 'package:arsalan_confs/src/vpn_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';

class _OfflineController extends VpnController {
  @override
  Future<void> refreshProxyAvailability() async {}
}

class _BootstrappingTor extends _OfflineController {
  @override
  VpnPhase get phase => VpnPhase.connecting;
  @override
  ConnectionStep get connectionStep => ConnectionStep.tor;
  @override
  int get torProgress => 62;
  bool cancelled = false;
  @override
  Future<void> disconnect() async { cancelled = true; }
}

class _ChainController extends _OfflineController {
  static const profile = '{"outbounds":['
      '{"tag":"US-01","type":"socks","server":"127.0.0.1","server_port":10001},'
      '{"tag":"DE-01","type":"socks","server":"127.0.0.1","server_port":10002}]}';

  @override
  final chainCatalog = ChainCatalog.parse(profile, ServerCatalog.parse(profile));
}

/// Renders every tab at a narrow phone size and fails on layout overflows.
void main() {
  Future<void> pumpShell(
    WidgetTester tester, {
    required VpnController controller,
    required LocaleController locale,
    UpdateController? updates,
    Size size = const Size(360, 780),
  }) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = size;
    addTearDown(tester.view.reset);
    final updater = updates ?? UpdateController();
    addTearDown(updater.dispose);
    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<VpnController>.value(value: controller),
          ChangeNotifierProvider<LocaleController>.value(value: locale),
          ChangeNotifierProvider<UpdateController>.value(value: updater),
        ],
        child: MaterialApp(
          theme: buildAppTheme(),
          locale: locale.locale,
          supportedLocales: const [Locale('fa'), Locale('en')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const MainShell(),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
  }

  testWidgets('Tor progress and cancellation remain visible on Settings', (tester) async {
    final controller = _BootstrappingTor();
    final locale = LocaleController();
    addTearDown(controller.dispose);
    addTearDown(locale.dispose);
    await locale.setLanguage(AppLanguage.en);
    await controller.setCore(CoreKind.tor);
    await pumpShell(tester, controller: controller, locale: locale);
    await tester.tap(find.text('Settings').last);
    await tester.pump(const Duration(milliseconds: 350));
    expect(find.text('62%'), findsOneWidget);
    expect(find.text('Joining Tor'), findsOneWidget);
    await tester.tap(find.text('Cancel').hitTestable().first);
    await tester.pump();
    expect(controller.cancelled, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('edit a Tor chain on a narrow RTL phone', (tester) async {
    final controller = _ChainController();
    final locale = LocaleController();
    addTearDown(controller.dispose);
    addTearDown(locale.dispose);
    await controller.setCore(CoreKind.chain);
    final ids = controller.chainCatalog.nodes.keys.toList();
    await controller.saveChain(ProxyChain(entry: ChainEntry.tor, ids: ids));
    await pumpShell(tester, controller: controller, locale: locale);
    await tester.tap(find.text('لوکیشن‌ها').last);
    await tester.pump(const Duration(milliseconds: 350));
    final up = find.byTooltip('انتقال به بالا').hitTestable();
    expect(up, findsOneWidget);
    await tester.tap(up);
    await tester.pump();
    expect(controller.chain.ids, ids.reversed.toList());
    await tester.tap(find.byTooltip('حذف مرحله').hitTestable().first);
    await tester.pump();
    expect(controller.chain.ids, [ids.first]);
    expect(controller.chain.entry, ChainEntry.tor);
    expect(tester.takeException(), isNull);
  });

  testWidgets('all tabs render in Persian RTL without overflow', (
    tester,
  ) async {
    final controller = VpnController();
    final locale = LocaleController();
    addTearDown(controller.dispose);
    addTearDown(locale.dispose);

    await pumpShell(tester, controller: controller, locale: locale);
    expect(find.text('خانه'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('لوکیشن‌ها').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('آمار').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('تنظیمات').last);
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
  });

  testWidgets('all tabs render in English LTR without overflow', (
    tester,
  ) async {
    final controller = VpnController();
    final locale = LocaleController();
    addTearDown(controller.dispose);
    addTearDown(locale.dispose);
    await locale.setLanguage(AppLanguage.en);

    await pumpShell(tester, controller: controller, locale: locale);
    expect(find.text('Home'), findsOneWidget);
    expect(tester.takeException(), isNull);

    for (final label in ['Locations', 'Stats', 'Settings']) {
      await tester.tap(find.text(label).last);
      await tester.pump(const Duration(milliseconds: 300));
      expect(tester.takeException(), isNull, reason: label);
    }
  });
  testWidgets('selecting Tor and returning home does not require a subscription', (tester) async {
    final controller = _OfflineController();
    final locale = LocaleController();
    addTearDown(controller.dispose);
    addTearDown(locale.dispose);
    await locale.setLanguage(AppLanguage.en);
    await pumpShell(tester, controller: controller, locale: locale);
    await tester.tap(find.text('Settings').last);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<CoreKind>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Tor').last);
    await tester.pumpAndSettle();
    expect(controller.core, CoreKind.tor);
    await tester.tap(find.text('Home').last);
    await tester.pumpAndSettle();
    expect(find.text('Tor'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop and phone share a frame, switch and bottom tabs', (tester) async {
    final controller = VpnController();
    final locale = LocaleController();
    addTearDown(controller.dispose);
    addTearDown(locale.dispose);
    await locale.setLanguage(AppLanguage.en);
    await pumpShell(tester, controller: controller, locale: locale, size: const Size(390, 844));
    final toggle = find.byKey(const ValueKey('vpn-switch'));
    final frame = find.byKey(const ValueKey('client-frame'));
    final phoneSwitch = tester.getSize(toggle);
    final phoneSize = tester.getSize(frame);
    tester.view.physicalSize = const Size(1280, 960);
    await tester.pumpAndSettle();
    expect(tester.getSize(frame), phoneSize);
    expect(tester.getSize(toggle), phoneSwitch);
    expect(find.byType(NavigationRail), findsNothing);
    await tester.tap(find.text('Locations').last);
    await tester.pumpAndSettle();
    expect(tester.widget<NavigationBar>(find.byType(NavigationBar)).selectedIndex, 1);
    expect(tester.takeException(), isNull);
  });
}
