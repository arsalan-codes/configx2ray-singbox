import '../errors.dart';
import 'language.dart';

/// Every user-visible sentence in the app, in Persian and English.
class AppStrings {
  const AppStrings(this.language);

  final AppLanguage language;

  bool get isFa => language.isPersian;

  String pick(String fa, String en) => isFa ? fa : en;

  // --------------------------------------------------------------- branding

  static const appVersion = '0.8.3';

  String get appName => 'DOOM VPN';
  String get tagline => pick('VPN سریع و امن', 'Fast, secure VPN');
  String get menu => pick('منو', 'Menu');
  String get close => pick('بستن', 'Close');
  String get about => pick('درباره برنامه', 'About');
  String get version => pick('نسخه', 'Version');
  String get unknown => pick('نامشخص', 'Unknown');

  // --------------------------------------------------------------- language

  String get languageLabel => pick('زبان', 'Language');
  String get persian => pick('فارسی', 'Persian');
  String get english => pick('انگلیسی', 'English');

  // --------------------------------------------------------------- servers

  String get servers => pick('سرورها', 'Servers');
  String get allServers => pick('همه سرورها', 'All servers');
  String get automatic => pick('انتخاب خودکار', 'Automatic');
  String get manualChoice => pick('انتخاب دستی', 'Manual');
  String get automaticSubtitle =>
      pick('انتخاب با توجه به سرعت، تأخیر و پایداری', 'Ranked by speed, delay and stability');
  String get primary => pick('اصلی', 'Primary');
  String get recommended => pick('پیشنهادی', 'Recommended');
  String get searchServers =>
      pick('جستجوی کشور یا سرور', 'Search country or server');
  String get noServersFound => pick('سروری پیدا نشد', 'No servers found');
  String get noServersHint =>
      pick('عبارت دیگری را جستجو کنید.', 'Try a different search.');
  String get fetchingServers =>
      pick('در حال دریافت سرورها…', 'Fetching servers…');
  String get retry => pick('تلاش دوباره', 'Retry');
  String get selectedServer => pick('سرور انتخاب شد', 'Server selected');
  String get selectionHint => pick(
    'انتخاب شما هنگام اتصال اعمال می‌شود.',
    'Your choice is applied when you connect.',
  );
  String get countriesLabel => pick('کشور', 'countries');

  String server(int number) {
    final padded = number.toString().padLeft(2, '0');
    return isFa ? 'سرور ${digits(padded)}' : 'Server $padded';
  }

  String serversCount(int count) => isFa
      ? '${digits(count)} سرور'
      : count == 1
      ? '1 server'
      : '$count servers';

  String countriesCount(int count) => isFa
      ? '${digits(count)} کشور'
      : count == 1
      ? '1 country'
      : '$count countries';

  String serversAndCountries(int servers, int countries) =>
      '${serversCount(servers)} | ${countriesCount(countries)}';

  /// Extra profile entries that point at exactly the same node.
  String duplicates(int count) => isFa
      ? '${digits(count)} نسخه یکسان'
      : count == 1
      ? '1 duplicate'
      : '$count duplicates';

  String get sameServerTooltip => pick(
    'همین سرور چند بار در لیست منتشر شده است',
    'The same server is published under several entries',
  );

  /// Throughput in the unit people compare VPNs by, with one decimal.
  String throughput(double mbps) {
    final value = mbps >= 100
        ? digits(mbps.toStringAsFixed(0))
        : decimal(mbps, fractionDigits: 1);
    return '$value Mbps';
  }

  String get measureAllServers => pick(
    'سنجش سرعت همه سرورها',
    'Measure every server',
  );

  String get measureAllHint => pick(
    'هر سرور جداگانه دانلود می‌شود؛ اتصال چند ثانیه برای هر سرور تغییر می‌کند و داده مصرف می‌شود.',
    'Each node downloads a small file; the tunnel briefly switches per node and data is used.',
  );

  String measuringServers(int done, int total) => pick(
    'در حال سنجش ${digits(done)} از ${digits(total)}…',
    'Measuring $done of $total…',
  );

  // ------------------------------------------------------------------- core

  String get coreLabel => pick('هسته اتصال', 'Proxy core');
  String get coreAuto => pick('هستهٔ خودکار sing-box + Xray', 'Automatic (sing-box + Xray)');
  String get coreAutoDetail => pick(
    'sing-box با کانفیگ پیش‌فرض یا انتخابی شما وصل می‌شود؛ اگر مسیر واقعی جواب نداد، همان سرور با موتور Xray دوباره امتحان می‌شود.',
    'sing-box connects with your default or selected route; when it cannot carry real traffic, the same node is retried through Xray.',
  );
  String get coreSingbox => 'sing-box';
  String get coreXray => 'Xray';
  String get coreTor => 'Tor';
  String get chainTitle => pick('اتصال زنجیره‌ای', 'Proxy chain');
  String get chainEdit => pick('تنظیم زنجیره', 'Edit chain');
  String get chainAetherPsiphon => pick(
    'Aether سپس سایفون',
    'Aether then Psiphon',
  );
  String get chainMissing => pick(
    'مسیر کامل نیست. هسته و سرورهای زنجیره را در تنظیمات بررسی کنید.',
    'Incomplete route. Check the gateway and servers in chain settings.',
  );
  String get corePsiphon => 'Psiphon';
  String get coreAether => 'Aether';
  String get coreAetherReady => pick(
    'هستهٔ Aether (WARP) همراه برنامه است. مسیر و خروجی را خود Aether پیدا می‌کند.',
    'The Aether (WARP) core is bundled. Aether discovers the route and exit itself.',
  );
  String get coreAetherMissing => pick(
    'این نسخه فایل اجرایی Aether را همراه ندارد. بستهٔ کامل رسمی را نصب کنید.',
    'This build does not include the Aether executable. Install the full official package.',
  );
  String get coreAetherLocations => pick(
    'مسیر خروجی را هستهٔ Aether (WARP) انتخاب می‌کند.',
    'The Aether (WARP) core selects the exit route.',
  );
  String get aetherSettings => pick('تنظیمات Aether', 'Aether settings');
  String get aetherProtocol => pick('پروتکل', 'Protocol');
  String get aetherScan => pick('جستجوی مسیر', 'Route scan');
  String get aetherHttp2 => pick('HTTP/2 به‌جای QUIC (وقتی UDP بسته است)', 'HTTP/2 instead of QUIC (when UDP is blocked)');
  String get aetherStrict => pick('شبکهٔ سخت‌گیر: تکه‌تکه‌سازی + مبهم‌سازی GFW', 'Strict network: fragment + GFW obfuscation');
  String get aetherSave => pick('ذخیره', 'Save');
  String get coreCustom => pick('پروکسی دلخواه', 'Custom proxy');
  String get coreRefresh => pick('بررسی مجدد هسته', 'Re-check core');
  String get coreApply => pick('اعمال آدرس', 'Apply address');
  String get coreHost => pick('آدرس', 'Host');
  String get corePort => pick('پورت', 'Port');

  String get coreSingboxHint => pick(
    'هسته پیشفرض: تونل، DNS و مسیرها توسط sing-box اداره میشوند.',
    'Default core: sing-box owns the tunnel, DNS and routing.',
  );

  String get coreAndroidXray => pick(
    'هستهٔ داخلی Xray برای این دستگاه آماده است.',
    'Bundled Xray is available on this device.',
  );

  String get coreAndroidUnsupported => pick(
    'این APK هستهٔ Xray را برای معماری دستگاه شما ندارد.',
    'This APK has no Xray build for your device architecture.',
  );

  String get coreAndroidTor => pick(
    'تور داخل برنامه اجرا می‌شود. اتصال اولیه ممکن است کمی طول بکشد.',
    'Tor runs inside the app. Establishing the first circuit can take a moment.',
  );

  String get coreAndroidPsiphon => pick(
    'تنظیمات سایفون آماده است. برای اتصال کلید بالای صفحه را بزنید.',
    'Psiphon is configured. Use the switch above to connect.',
  );

  String get coreAndroidPsiphonMissing => pick(
    'برای اتصال، تنظیمات توزیع سایفون را وارد کنید.',
    'Import a Psiphon distribution configuration to connect.',
  );

  String get coreXrayReady => pick(
    'Xray نصب است. با انتخاب آن، ترافیک از Xray عبور می‌کند و sing-box فقط تونل و مسیرها را نگه می‌دارد.',
    'Xray is installed. When selected, traffic goes through Xray while sing-box keeps the tunnel and routing.',
  );

  String get coreXrayActive => pick(
    'ترافیک از Xray عبور می‌کند. سرورهای WireGuard و سرورهایی که به «نادیده گرفتن گواهی» نیاز دارند با Xray اجرا نمی‌شوند.',
    'Traffic uses Xray. WireGuard nodes and nodes needing skipped certificate checks cannot run on Xray.',
  );

  String get coreTorLocations => pick(
    'مسیر خروجی را کلاینت Tor انتخاب می‌کند.',
    'Your Tor client selects the exit circuit.',
  );

  String get corePsiphonLocations => pick(
    'سرور خروجی را کلاینت سایفون انتخاب می‌کند.',
    'Your Psiphon client selects the exit server.',
  );

  String get coreTorReady => pick(
    'پروکسی SOCKS5 تور پاسخ می‌دهد.',
    'The Tor SOCKS5 proxy is responding.',
  );

  String get coreTorMissing => pick(
    'Orbot یا Tor را در حالت پروکسی اجرا کنید و نشانی SOCKS5 را وارد کنید.',
    'Start Orbot or Tor in proxy mode and enter its SOCKS5 address.',
  );

  String get corePsiphonReady => pick(
    'پروکسی سایفون پاسخ می‌دهد. سرور خروجی را سایفون انتخاب می‌کند.',
    'The Psiphon proxy is responding. Psiphon chooses the exit server.',
  );

  String get corePsiphonMissing => pick(
    'سایفون را اجرا کنید و نشانی پروکسی HTTP یا SOCKS5 آن را وارد کنید.',
    'Start Psiphon and enter its HTTP or SOCKS5 proxy address.',
  );

  String get coreCustomHint => pick(
    'Enter any reachable local SOCKS proxy. sing-box handles the tunnel and routing.',
    'Enter any reachable local SOCKS proxy. sing-box handles the tunnel and routing.',
  );

  String get coreXrayMissing => pick(
    'Xray نصب نیست: فایل xray.exe را کنار برنامه بگذارید یا DOOM_XRAY_BIN را تنظیم کنید. در اندروید به کتابخانه بومی نیاز دارد و در این نسخه ارائه نمی‌شود.',
    'Xray is not installed: place xray.exe next to the app or set DOOM_XRAY_BIN. Android needs a native library and is not offered in this build.',
  );

  // ------------------------------------------------------------- connection

  String get connect => pick('اتصال', 'Connect');
  String get disconnect => pick('قطع اتصال', 'Disconnect');
  String get connected => pick('متصل', 'Connected');
  String get disconnected => pick('قطع', 'Disconnected');
  String get connecting => pick('در حال اتصال…', 'Connecting…');
  String get disconnecting => pick('در حال قطع…', 'Disconnecting…');
  String get secureConnection => pick('اتصال امن', 'Secure connection');
  String get notConnected => pick('اتصال غیرفعال', 'Not connected');
  String get tapToConnect => pick(
    'برای اتصال، کلید بالا را روشن کنید',
    'Turn on the switch above to connect',
  );
  String get serviceInstallHint => pick(
    'اولین اتصال، سرویس ویندوز را نصب می‌کند و تأیید مدیر (UAC) می‌خواهد.',
    'The first connection installs the Windows service and asks for administrator approval.',
  );

  // ------------------------------------------------------------------ graph

  String get usage => pick('مصرف', 'Usage');
  String get latency => pick('تاخیر', 'Latency');
  String get loss => pick('خطای درخواست', 'Request failures');
  String get copySummary => pick('کپی خلاصه اتصال', 'Copy connection summary');
  String get copied => pick('خلاصه اتصال کپی شد', 'Connection summary copied');
  String get realDelayLabel => pick('تأخیر واقعی HTTPS', 'Real HTTPS delay');
  String get ping => pick('پینگ', 'Ping');

  // ------------------------------------------------------------- statistics

  String get statistics => pick('آمار', 'Statistics');
  String get today => pick('امروز', 'Today');
  String get thisMonth => pick('این ماه', 'This month');
  String get allTime => pick('کل', 'All time');
  String get dataEncrypted => pick('داده رمزنگاری‌شده', 'Data encrypted');
  String get connectedTime => pick('زمان اتصال', 'Connected time');
  String get durationLabel => pick('مدت', 'Duration');
  String get received => pick('دریافت‌شده', 'Received');
  String get sent => pick('ارسال‌شده', 'Sent');
  String get total => pick('مجموع', 'Total');
  String get session => pick('جلسه', 'Session');
  String get details => pick('جزئیات', 'Details');
  String get startedAt => pick('شروع اتصال', 'Started at');
  String get successfulConnections =>
      pick('اتصال‌های موفق', 'Successful connections');
  String get failedConnections =>
      pick('اتصال‌های ناموفق', 'Failed connections');
  String get period => pick('بازه', 'Period');
  String get noDataYet =>
      pick('هنوز داده‌ای ثبت نشده است.', 'No data recorded yet.');

  // ---------------------------------------------------------------- drawer

  String get refreshServers => pick('به‌روزرسانی سرورها', 'Refresh servers');
  String get refreshing => pick('در حال به‌روزرسانی…', 'Refreshing…');
  String get lastUpdate => pick('آخرین به‌روزرسانی', 'Last update');
  String get never => pick('هرگز', 'Never');
  String get justNow => pick('همین حالا', 'Just now');
  String get updateNote => pick(
    'فهرست سرورها به‌صورت خودکار از اشتراک به‌روزرسانی می‌شود.',
    'The server list updates automatically from the subscription.',
  );
  String get aboutBody => pick(
    'DOOM VPN یک کلاینت ساده VPN است. سرورها بر اساس لوکیشن مرتب شده‌اند '
        'و لیست آن‌ها به‌صورت خودکار به‌روزرسانی می‌شود. تنظیمات فنی مخفی است '
        'تا فقط انتخاب سرور در اختیار شما باشد.',
    'DOOM VPN is a simple VPN client. Servers are organized by location '
        'and the list updates automatically. Technical settings stay hidden, '
        'so all you choose is a server.',
  );
  String get versionLabel => '$version $appVersion';
  String get footerNote => pick(
    'ترافیک دستگاه از طریق تونل امن عبور می‌کند.',
    'Device traffic is routed through a secure tunnel.',
  );

  // ---------------------------------------------------------------- shell

  String get homeTab => pick('خانه', 'Home');
  String get locationsTab => pick('لوکیشن‌ها', 'Locations');
  String get statsTab => pick('آمار', 'Stats');
  String get settingsTab => pick('تنظیمات', 'Settings');

  String get protectedNow => pick('محافظت‌شده', 'Protected');
  String get unprotected => pick('بدون محافظت', 'Unprotected');
  String get statusConnectingShort => pick('در حال اتصال', 'Connecting');
  String get statusOff => pick('خاموش', 'Off');
  String get protectedBody => pick(
    'ترافیک شما از تونل امن عبور می‌کند.',
    'Your traffic is flowing through the secure tunnel.',
  );
  String get unprotectedBody => pick(
    'برای محافظت، دکمه اتصال را بزنید.',
    'Tap connect to protect this device.',
  );
  String get liveDownload => pick('دانلود', 'Download');
  String get liveUpload => pick('آپلود', 'Upload');
  String get sessionDataLabel => pick('داده این جلسه', 'Session data');
  String get changeLocation => pick('تغییر لوکیشن', 'Change location');
  String get fastestAutomatic =>
      pick('سریع‌ترین (خودکار)', 'Fastest (automatic)');
  String get automaticBadge => pick('خودکار', 'Auto');
  String get smartTitle => pick('اتصال هوشمند', 'Smart connect');
  String get smartBody => pick(
    'برنامه سرعت دانلود، تأخیر و پایداری سرورها را می‌سنجد. برای ثابت ماندن مسیر، سرور را دستی انتخاب کنید.',
    'Automatic mode weighs download speed, latency and stability. Choose a server manually to pin it.',
  );
  String get bestLocations => pick('بهترین لوکیشن‌ها', 'Best locations');
  String get seeAll => pick('همه', 'See all');
  String get networkLabel => pick('شبکه', 'Network');
  String get networkWifi => pick('وای‌فای', 'Wi-Fi');
  String get networkMobile => pick('داده موبایل', 'Mobile data');
  String get networkEthernet => pick('اترنت', 'Ethernet');
  String get networkVpn => pick('VPN', 'VPN');
  String get networkNone => pick('بدون شبکه', 'No network');
  String get networkOther => pick('شبکه ناشناخته', 'Other network');
  String get networkUnknown => pick('در حال بررسی…', 'Checking…');

  String networkName(String type) => switch (type) {
    'wifi' => networkWifi,
    'mobile' => networkMobile,
    'ethernet' => networkEthernet,
    'vpn' => networkVpn,
    'none' => networkNone,
    'other' => networkOther,
    _ => networkUnknown,
  };

  // ------------------------------------------------------------- locations

  String get locationsTitle => pick('لوکیشن‌ها', 'Locations');
  String get favorites => pick('مورد علاقه', 'Favorites');
  String get all => pick('همه', 'All');
  String get sortBy => pick('مرتب‌سازی', 'Sort');
  String get sortLatency => pick('کمترین تاخیر', 'Lowest latency');
  String get sortSmart => pick('بهترین کیفیت', 'Best quality');
  String get sortName => pick('نام', 'Name');
  String get sortServers => pick('تعداد سرور', 'Server count');
  String get noFavorites =>
      pick('لوکیشن مورد علاقه‌ای ندارید', 'No favorite locations');
  String get noFavoritesHint => pick(
    'با ستاره، لوکیشن‌های پرکاربرد را ذخیره کنید.',
    'Star a location to keep it here.',
  );
  String get serverPickerTitle => pick('انتخاب سرور', 'Choose a server');
  String get connectHere => pick('اتصال', 'Connect');
  String get selected => pick('انتخاب‌شده', 'Selected');
  String get tapConnectHint =>
      pick('برای اتصال، سرور را انتخاب کنید.', 'Pick a server to connect.');
  String get mobileDataNote => pick(
    'داده موبایل ممکن است هزینه داشته باشد.',
    'Mobile data may be metered.',
  );

  // ------------------------------------------------------------- stability

  String get qualityExcellent => pick('عالی', 'Excellent');
  String get qualityGood => pick('خوب', 'Good');
  String get qualityFair => pick('متوسط', 'Fair');
  String get qualityPoor => pick('ضعیف', 'Poor');
  String get qualityUnknown => pick('اندازه‌گیری نشده', 'Not measured');
  String get unstable => pick('ناپایدار', 'Unstable');
  String get quarantinedHint => pick(
    'این سرور موقتاً کنار گذاشته شده است.',
    'This server is temporarily quarantined.',
  );
  String get healthCheckLabel => pick('پایش پایداری', 'Stability check');
  String get lastHealthCheck => pick('آخرین پایش', 'Last health check');
  String get healthNeverChecked => pick('هنوز پایش نشده', 'Not checked yet');
  String get autoSwitch => pick('جابه‌جایی هوشمند', 'Smart switching');
  String get autoSwitchHint => pick(
    'اگر سرور فعال ناپایدار شد، در حالت خودکار به بهترین سرور سالم سوییچ کن.',
    'If the active server degrades in automatic mode, switch to the best healthy one.',
  );
  String get resetHealth =>
      pick('بازنشانی سلامت سرورها', 'Reset server health');
  String get resetHealthHint => pick(
    'قرنطینه و سابقه خطاها پاک می‌شود؛ تاخیرهای اندازه‌گیری‌شده می‌مانند.',
    'Clears quarantine and failures; measured latencies stay.',
  );
  String get healthReset =>
      pick('سلامت سرورها بازنشانی شد', 'Server health reset');

  // ------------------------------------------------------------ diagnostics

  String get eventsTitle => pick('رویدادهای اتصال', 'Connection events');
  String get eventsEmpty =>
      pick('هنوز رویدادی ثبت نشده است.', 'No events recorded yet.');
  String get clearEvents => pick('پاک کردن رویدادها', 'Clear events');
  String get copyDiagnostics => pick('کپی گزارش', 'Copy report');
  String get diagnosticsCopied => pick('گزارش کپی شد', 'Report copied');
  String get diagnosticsFormat =>
      pick('زمان ISO-8601 · رویداد · سرور', 'ISO-8601 · event · server tag');
  String get eventConnect => pick('اتصال برقرار شد', 'Connected');
  String get eventDisconnect => pick('اتصال قطع شد', 'Disconnected');
  String get eventSwitch => pick('تغییر سرور', 'Server switched');
  String get eventFailure => pick('خطای اتصال', 'Connection error');
  String get eventHealthDrop => pick('افت پایداری', 'Stability dropped');
  String get eventAutoSwitch => pick('جابه‌جایی خودکار', 'Automatic switch');
  String get eventWatchdog => pick('مهلت اتصال تمام شد', 'Connect timeout');

  // --------------------------------------------------------------- windows

  String get windowsSection => pick('ویندوز', 'Windows');
  String get tunnelMode => pick('حالت تونل', 'Tunnel mode');
  String get tunnelModeTun => pick('TUN (کامل)', 'TUN (full)');
  String get tunnelModeSystem => pick('پروکسی سیستم', 'System proxy');
  String get tunnelModeHint => pick(
    'تغییر حالت از اتصال بعدی اعمال می‌شود.',
    'A mode change applies on the next connection.',
  );

  // ------------------------------------------------------------ diagnostics

  String get updatesTitle => pick('بروزرسانی برنامه', 'App updates');
  String get checkForUpdates => pick('بررسی بروزرسانی', 'Check for updates');
  String get checkingUpdates =>
      pick('در حال بررسی نسخه جدید…', 'Checking for updates…');
  String get upToDate =>
      pick('آخرین نسخه نصب است', 'You are on the latest version');
  String updateAvailableTitle(String version) => isFa
      ? 'نسخه ${digits(version)} آماده است'
      : 'Version $version is available';
  String get updateSize => pick('حجم دانلود', 'Download size');
  String get updatePublished => pick('انتشار', 'Published');
  String get downloadAndInstall => pick('دانلود و نصب', 'Download and install');
  String get downloadingUpdate => pick('در حال دانلود…', 'Downloading…');
  String get verifyingUpdate => pick('بررسی فایل دانلودشده…', 'Verifying download…');
  String get installingUpdate => pick('در حال نصب…', 'Installing…');
  String get readyToInstall => pick(
    'نصب‌کننده سیستم باز شد؛ ادامه را تایید کنید.',
    'The system installer opened; confirm the install.',
  );
  String get updateReadyRestart => pick(
    'برنامه برای نصب بسته می‌شود و دوباره باز خواهد شد.',
    'The app will close to install and reopen automatically.',
  );
  String get later => pick('بعداً', 'Later');
  String get cancelDownload => pick('لغو دانلود', 'Cancel download');
  String get autoUpdateCheck => pick('بررسی خودکار بروزرسانی', 'Check automatically');
  String get autoUpdateCheckHint => pick(
    'حداکثر هر ۶ ساعت یک بار در پس‌زمینه بررسی می‌شود.',
    'Checks in the background at most once every 6 hours.',
  );
  String get lastUpdateCheck => pick('آخرین بررسی', 'Last checked');
  String get currentVersionLabel => pick('نسخه فعلی', 'Current version');
  String get updateFailed => pick('بروزرسانی ناموفق بود', 'Update failed');
  String get retryUpdate => pick('تلاش دوباره', 'Retry');
  String get installPermission => pick(
    'برای نصب، اجازه «نصب برنامه‌های ناشناس» را به DOOM VPN بدهید و دوباره تلاش کنید.',
    'Allow “install unknown apps” for DOOM VPN, then try again.',
  );
  String get notWritable => pick(
    'پوشه برنامه قابل نوشتن نیست؛ برنامه را به پوشه کاربر منتقل کنید.',
    'The app folder is not writable. Move DOOM VPN to a user folder and retry.',
  );
  String get unsupportedUpdate => pick(
    'بروزرسانی درون‌برنامه‌ای برای این سیستم پشتیبانی نمی‌شود.',
    'In-app updates are not supported on this system.',
  );
  String get updateUnavailableForDevice => pick(
    'نسخه جدیدی برای این سیستم منتشر نشده است.',
    'No update is published for this device.',
  );
  String get updateNotesTitle => pick('تغییرات این نسخه', 'What’s new');
  String get viewUpdate => pick('مشاهده بروزرسانی', 'View update');
  String get checkingShort => pick('در حال بررسی…', 'Checking…');
  String get newVersion => pick('نسخه جدید', 'New version');

  String get checkTitle => pick('بررسی اتصال', 'Connection check');
  String get checkBody => pick(
    'دسترسی به اینترنت را بررسی می‌کند؛ تضمین عدم نشت نیست.',
    'Checks internet reachability; it is not a leak-proof test.',
  );
  String get checkNow => pick('بررسی کن', 'Check now');
  String get checking => pick('در حال بررسی…', 'Checking…');
  String get checkOk => pick('اینترنت در دسترس است', 'Internet is reachable');
  String get checkFailed => pick('بررسی ناموفق بود', 'Check failed');
  String get notChecked => pick('هنوز بررسی نشده', 'Not checked yet');
  String get connectionSection => pick('اتصال', 'Connection');
  String get appSection => pick('برنامه', 'App');
  String get dataSection => pick('داده', 'Data');
  String get refreshSection => pick('به‌روزرسانی سرورها', 'Server updates');
  String get lastChecked => pick('آخرین بررسی', 'Last checked');
  String get retestLatency =>
      pick('اندازه‌گیری دوباره تاخیر', 'Re-measure latency');
  String get latencyMeasuring => pick('در حال اندازه‌گیری…', 'Measuring…');

  // --------------------------------------------------------------- settings

  String get autoConnect => pick('اتصال خودکار', 'Auto-connect');
  String get autoConnectHint =>
      pick('هنگام باز شدن برنامه وصل شو.', 'Connect when the app starts.');
  String get autoReconnect => pick('اتصال مجدد خودکار', 'Auto-reconnect');
  String get autoReconnectHint => pick(
    'اگر اتصال قطع شد، با تاخیر فزاینده دوباره تلاش کن.',
    'Retry with backoff if the tunnel drops.',
  );
  String get reconnecting => pick('تلاش دوباره…', 'Reconnecting…');
  String reconnectAttempt(int attempt, int max) => isFa
      ? 'تلاش ${digits(attempt)} از ${digits(max)}'
      : 'Attempt $attempt of $max';
  String get engineVersion => pick('نسخه موتور', 'Engine version');
  String get profileSource => pick('منبع پروفایل', 'Profile source');
  String get profileSourceValue => pick(
    'اشتراک مدیریت‌شده (به‌روزرسانی خودکار)',
    'Managed subscription (auto-updated)',
  );
  String get privacyTitle => pick('حریم خصوصی', 'Privacy');
  String get privacyBody => pick(
    'کانفیگ‌ها و پروتکل‌ها نمایش داده نمی‌شوند. سرورها فقط با کشور و شماره نمایش داده می‌شوند. '
        'این برنامه ادعای «بدون لاگ» ندارد؛ گرداننده سرور می‌تواند مقصد ترافیک را ببیند.',
    'Configs and protocols are never shown. Servers appear only as country and number. '
        'This app makes no “zero-log” claim; the gateway operator can see traffic destinations.',
  );
  String get clearStatistics => pick('پاک کردن آمار', 'Clear statistics');
  String get clearStatisticsHint => pick(
    'شمارنده‌های مصرف و اتصال صفر می‌شوند.',
    'Usage and connection counters will be reset.',
  );
  String get cancel => pick('انصراف', 'Cancel');
  String get confirm => pick('تایید', 'Confirm');
  String get statisticsCleared => pick('آمار پاک شد', 'Statistics cleared');
  String get aboutSection => pick('درباره', 'About');
  String get madeFor => pick(
    'برای اتصال سریع، با انتخاب لوکیشن ساده.',
    'Built for fast, simple location-based connections.',
  );

  // ---------------------------------------------------------------- errors

  String errorMessage(AppError error) {
    return switch (error.kind) {
      AppErrorKind.invalidUrl => pick(
        'آدرس به‌روزرسانی سرورها معتبر نیست.',
        'The server update address is invalid.',
      ),
      AppErrorKind.network => pick(
        'اتصال به سرور به‌روزرسانی برقرار نشد.',
        'Could not reach the update server.',
      ),
      AppErrorKind.httpStatus =>
        isFa
            ? 'سرور به‌روزرسانی خطای ${digits(error.statusCode ?? 0)} برگرداند.'
            : 'The update server returned ${error.statusCode ?? 0}.',
      AppErrorKind.emptyResponse => pick(
        'پاسخ سرور به‌روزرسانی خالی بود.',
        'The update server returned an empty response.',
      ),
      AppErrorKind.unsupportedFormat => pick(
        'فرمت فهرست سرورها پشتیبانی نمی‌شود.',
        'The server list format is not supported.',
      ),
      AppErrorKind.noProfile => pick(
        'سروری برای اتصال موجود نیست.',
        'No servers are available to connect.',
      ),
      AppErrorKind.vpnPermission => pick(
        'اجازه ساخت VPN داده نشد.',
        'VPN permission was denied.',
      ),
      AppErrorKind.noActivity => pick(
        'فعالیت برنامه در دسترس نیست؛ برنامه را دوباره باز کنید.',
        'The app activity is unavailable; please reopen the app.',
      ),
      AppErrorKind.serviceInstall => pick(
        'نصب سرویس ویندوز انجام نشد؛ تأیید مدیر (UAC) لازم است.',
        'Windows service installation failed; administrator approval (UAC) is required.',
      ),
      AppErrorKind.serviceStart => pick(
        'سرویس ویندوز اجرا نشد.',
        'The Windows service could not start.',
      ),
      AppErrorKind.serviceUnavailable => pick(
        'سرویس ویندوز در دسترس نیست.',
        'The Windows service is unavailable.',
      ),
      AppErrorKind.chainIncomplete => chainMissing,
      AppErrorKind.aetherFailed => pick(
        'هستهٔ Aether نتوانست مسیری باز کند. اتصال شبکه یا تنظیمات Aether را بررسی کنید.',
        'The Aether core could not open a route. Check the network or Aether settings.',
      ),
      AppErrorKind.xrayFailed => pick(
        'مسیر Xray به درخواست HTTPS پاسخ نداد. یک سرور سازگار دیگر انتخاب کنید.',
        'Xray did not complete the HTTPS check. Select another compatible server.',
      ),
      AppErrorKind.noConnectivity => pick(
        'اتصال برقرار شد ولی هیچ بایتی از تونل عبور نکرد. سرور، پروتکل یا شبکه را عوض کنید؛ برنامه عمداً «متصل» نمایش نمی‌دهد.',
        'The core came up but no traffic left the tunnel. Change the server, protocol or network; the app deliberately does not show "connected".',
      ),
      AppErrorKind.coreUnavailable => pick(
        'هسته انتخاب‌شده در دسترس نیست یا نمی‌تواند این سرور را اجرا کند.',
        'The selected core is unavailable or cannot run this server.',
      ),
      AppErrorKind.nodeSelect => pick(
        'تغییر سرور ناموفق بود.',
        'Could not switch servers.',
      ),
      AppErrorKind.reload => pick(
        'سرورها به‌روز شدند اما اعمال آن‌ها ناموفق بود.',
        'Servers were updated but could not be applied.',
      ),
      AppErrorKind.connection => pick(
        'اتصال ناموفق بود.',
        'The connection failed.',
      ),
      AppErrorKind.unexpected => pick(
        'خطای غیرمنتظره‌ای رخ داد.',
        'An unexpected error occurred.',
      ),
    };
  }

  // ----------------------------------------------------------- formatting

  static const _faDigits = '۰۱۲۳۴۵۶۷۸۹';

  String digits(Object value) {
    final text = value.toString();
    if (!isFa) return text;
    return text.replaceAllMapped(
      RegExp('[0-9]'),
      (match) => _faDigits[int.parse(match.group(0)!)],
    );
  }

  String decimal(double value, {int fractionDigits = 1}) {
    final text = digits(value.toStringAsFixed(fractionDigits));
    return isFa ? text.replaceAll('.', '٫') : text;
  }

  String bytes(int value) {
    if (value <= 0) return isFa ? '۰ B' : '0 B';
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var amount = value.toDouble();
    var unit = 0;
    while (amount >= 1024 && unit < units.length - 1) {
      amount /= 1024;
      unit++;
    }
    final text = amount >= 100 || unit == 0
        ? digits(amount.toStringAsFixed(0))
        : decimal(amount, fractionDigits: 1);
    return '$text ${units[unit]}';
  }

  String rate(int bytesPerSecond) {
    final value = '${bytes(bytesPerSecond)}/${isFa ? 'ث' : 's'}';
    return value;
  }

  String delay(int milliseconds) {
    if (milliseconds <= 0) return '—';
    return '${digits(milliseconds)} ms';
  }

  String duration(Duration duration) {
    final hours = duration.inHours.toString().padLeft(2, '0');
    final minutes = (duration.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (duration.inSeconds % 60).toString().padLeft(2, '0');
    return digits('$hours:$minutes:$seconds');
  }

  String clock(DateTime time) {
    final hour = time.hour.toString().padLeft(2, '0');
    final minute = time.minute.toString().padLeft(2, '0');
    return digits('$hour:$minute');
  }

  String date(DateTime time) {
    final year = time.year.toString();
    final month = time.month.toString().padLeft(2, '0');
    final day = time.day.toString().padLeft(2, '0');
    return digits('$year/$month/$day');
  }

  String ago(DateTime? time) {
    if (time == null) return never;
    final diff = DateTime.now().difference(time);
    if (diff.inMinutes < 1) return justNow;
    if (diff.inHours < 1) {
      return isFa
          ? '${digits(diff.inMinutes)} دقیقه پیش'
          : '${diff.inMinutes} min ago';
    }
    if (diff.inDays < 1) {
      return isFa
          ? '${digits(diff.inHours)} ساعت پیش'
          : '${diff.inHours} h ago';
    }
    return isFa ? '${digits(diff.inDays)} روز پیش' : '${diff.inDays} d ago';
  }
}
