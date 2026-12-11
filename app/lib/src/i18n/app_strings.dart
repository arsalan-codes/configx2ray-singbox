import '../errors.dart';
import 'language.dart';

/// Every user-visible sentence in the app, in Persian and English.
class AppStrings {
  const AppStrings(this.language);

  final AppLanguage language;

  bool get isFa => language.isPersian;

  String pick(String fa, String en) => isFa ? fa : en;

  // --------------------------------------------------------------- branding

  static const appVersion = '0.6.2';

  String get appName => 'DOOM VPN';
  String get tagline => pick('VPN Ø³Ø±ÛŒØ¹ Ùˆ Ø§Ù…Ù†', 'Fast, secure VPN');
  String get menu => pick('Ù…Ù†Ùˆ', 'Menu');
  String get close => pick('Ø¨Ø³ØªÙ†', 'Close');
  String get about => pick('Ø¯Ø±Ø¨Ø§Ø±Ù‡ Ø¨Ø±Ù†Ø§Ù…Ù‡', 'About');
  String get version => pick('Ù†Ø³Ø®Ù‡', 'Version');
  String get unknown => pick('Ù†Ø§Ù…Ø´Ø®Øµ', 'Unknown');

  // --------------------------------------------------------------- language

  String get languageLabel => pick('Ø²Ø¨Ø§Ù†', 'Language');
  String get persian => pick('ÙØ§Ø±Ø³ÛŒ', 'Persian');
  String get english => pick('Ø§Ù†Ú¯Ù„ÛŒØ³ÛŒ', 'English');

  // --------------------------------------------------------------- servers

  String get servers => pick('Ø³Ø±ÙˆØ±Ù‡Ø§', 'Servers');
  String get allServers => pick('Ù‡Ù…Ù‡ Ø³Ø±ÙˆØ±Ù‡Ø§', 'All servers');
  String get automatic => pick('Ø§Ù†ØªØ®Ø§Ø¨ Ø®ÙˆØ¯Ú©Ø§Ø±', 'Automatic');
  String get manualChoice => pick('Ø§Ù†ØªØ®Ø§Ø¨ Ø¯Ø³ØªÛŒ', 'Manual');
  String get automaticSubtitle =>
      pick('Ø³Ø±ÛŒØ¹â€ŒØªØ±ÛŒÙ† Ø³Ø±ÙˆØ± Ø¨Ø± Ø§Ø³Ø§Ø³ ØªØ§Ø®ÛŒØ±', 'Lowest-latency server');
  String get primary => pick('Ø§ØµÙ„ÛŒ', 'Primary');
  String get recommended => pick('Ù¾ÛŒØ´Ù†Ù‡Ø§Ø¯ÛŒ', 'Recommended');
  String get searchServers =>
      pick('Ø¬Ø³ØªØ¬ÙˆÛŒ Ú©Ø´ÙˆØ± ÛŒØ§ Ø³Ø±ÙˆØ±', 'Search country or server');
  String get noServersFound => pick('Ø³Ø±ÙˆØ±ÛŒ Ù¾ÛŒØ¯Ø§ Ù†Ø´Ø¯', 'No servers found');
  String get noServersHint =>
      pick('Ø¹Ø¨Ø§Ø±Øª Ø¯ÛŒÚ¯Ø±ÛŒ Ø±Ø§ Ø¬Ø³ØªØ¬Ùˆ Ú©Ù†ÛŒØ¯.', 'Try a different search.');
  String get fetchingServers =>
      pick('Ø¯Ø± Ø­Ø§Ù„ Ø¯Ø±ÛŒØ§ÙØª Ø³Ø±ÙˆØ±Ù‡Ø§â€¦', 'Fetching serversâ€¦');
  String get retry => pick('ØªÙ„Ø§Ø´ Ø¯ÙˆØ¨Ø§Ø±Ù‡', 'Retry');
  String get selectedServer => pick('Ø³Ø±ÙˆØ± Ø§Ù†ØªØ®Ø§Ø¨ Ø´Ø¯', 'Server selected');
  String get selectionHint => pick(
    'Ø§Ù†ØªØ®Ø§Ø¨ Ø´Ù…Ø§ Ù‡Ù†Ú¯Ø§Ù… Ø§ØªØµØ§Ù„ Ø§Ø¹Ù…Ø§Ù„ Ù…ÛŒâ€ŒØ´ÙˆØ¯.',
    'Your choice is applied when you connect.',
  );
  String get countriesLabel => pick('Ú©Ø´ÙˆØ±', 'countries');

  String server(int number) {
    final padded = number.toString().padLeft(2, '0');
    return isFa ? 'Ø³Ø±ÙˆØ± ${digits(padded)}' : 'Server $padded';
  }

  String serversCount(int count) => isFa
      ? '${digits(count)} Ø³Ø±ÙˆØ±'
      : count == 1
      ? '1 server'
      : '$count servers';

  String countriesCount(int count) => isFa
      ? '${digits(count)} Ú©Ø´ÙˆØ±'
      : count == 1
      ? '1 country'
      : '$count countries';

  String serversAndCountries(int servers, int countries) =>
      '${serversCount(servers)} | ${countriesCount(countries)}';

  /// Extra profile entries that point at exactly the same node.
  String duplicates(int count) =>
      isFa ? '${digits(count)} Ù†Ø³Ø®Ù‡ ÛŒÚ©Ø³Ø§Ù†' : count == 1 ? '1 duplicate' : '$count duplicates';

  String get sameServerTooltip => pick(
    'Ù‡Ù…ÛŒÙ† Ø³Ø±ÙˆØ± Ú†Ù†Ø¯ Ø¨Ø§Ø± Ø¯Ø± Ù„ÛŒØ³Øª Ù…Ù†ØªØ´Ø± Ø´Ø¯Ù‡ Ø§Ø³Øª',
    'The same server is published under several entries',
  );

  /// Throughput in the unit people compare VPNs by, with one decimal.
  String throughput(double mbps) {
    final value = mbps >= 100
        ? digits(mbps.toStringAsFixed(0))
        : decimal(mbps, fractionDigits: 1);
    return '$value Mbps';
  }

  // ------------------------------------------------------------- connection

  String get connect => pick('Ø§ØªØµØ§Ù„', 'Connect');
  String get disconnect => pick('Ù‚Ø·Ø¹ Ø§ØªØµØ§Ù„', 'Disconnect');
  String get connected => pick('Ù…ØªØµÙ„', 'Connected');
  String get disconnected => pick('Ù‚Ø·Ø¹', 'Disconnected');
  String get connecting => pick('Ø¯Ø± Ø­Ø§Ù„ Ø§ØªØµØ§Ù„â€¦', 'Connectingâ€¦');
  String get disconnecting => pick('Ø¯Ø± Ø­Ø§Ù„ Ù‚Ø·Ø¹â€¦', 'Disconnectingâ€¦');
  String get secureConnection => pick('Ø§ØªØµØ§Ù„ Ø§Ù…Ù†', 'Secure connection');
  String get notConnected => pick('Ø§ØªØµØ§Ù„ ØºÛŒØ±ÙØ¹Ø§Ù„', 'Not connected');
  String get tapToConnect => pick(
    'Ø¨Ø±Ø§ÛŒ Ø§ØªØµØ§Ù„ØŒ Ú©Ù„ÛŒØ¯ Ø¨Ø§Ù„Ø§ Ø±Ø§ Ø±ÙˆØ´Ù† Ú©Ù†ÛŒØ¯',
    'Turn on the switch above to connect',
  );
  String get serviceInstallHint => pick(
    'Ø§ÙˆÙ„ÛŒÙ† Ø§ØªØµØ§Ù„ØŒ Ø³Ø±ÙˆÛŒØ³ ÙˆÛŒÙ†Ø¯ÙˆØ² Ø±Ø§ Ù†ØµØ¨ Ù…ÛŒâ€ŒÚ©Ù†Ø¯ Ùˆ ØªØ£ÛŒÛŒØ¯ Ù…Ø¯ÛŒØ± (UAC) Ù…ÛŒâ€ŒØ®ÙˆØ§Ù‡Ø¯.',
    'The first connection installs the Windows service and asks for administrator approval.',
  );

  // ------------------------------------------------------------------ graph

  String get usage => pick('Ù…ØµØ±Ù', 'Usage');
  String get latency => pick('ØªØ§Ø®ÛŒØ±', 'Latency');
  String get loss => pick('Ø§ÙØª', 'Loss');
  String get copySummary => pick('Ú©Ù¾ÛŒ Ø®Ù„Ø§ØµÙ‡ Ø§ØªØµØ§Ù„', 'Copy connection summary');
  String get copied => pick('Ø®Ù„Ø§ØµÙ‡ Ø§ØªØµØ§Ù„ Ú©Ù¾ÛŒ Ø´Ø¯', 'Connection summary copied');
  String get ping => pick('Ù¾ÛŒÙ†Ú¯', 'Ping');

  // ------------------------------------------------------------- statistics

  String get statistics => pick('Ø¢Ù…Ø§Ø±', 'Statistics');
  String get today => pick('Ø§Ù…Ø±ÙˆØ²', 'Today');
  String get thisMonth => pick('Ø§ÛŒÙ† Ù…Ø§Ù‡', 'This month');
  String get allTime => pick('Ú©Ù„', 'All time');
  String get dataEncrypted => pick('Ø¯Ø§Ø¯Ù‡ Ø±Ù…Ø²Ù†Ú¯Ø§Ø±ÛŒâ€ŒØ´Ø¯Ù‡', 'Data encrypted');
  String get connectedTime => pick('Ø²Ù…Ø§Ù† Ø§ØªØµØ§Ù„', 'Connected time');
  String get durationLabel => pick('Ù…Ø¯Øª', 'Duration');
  String get received => pick('Ø¯Ø±ÛŒØ§ÙØªâ€ŒØ´Ø¯Ù‡', 'Received');
  String get sent => pick('Ø§Ø±Ø³Ø§Ù„â€ŒØ´Ø¯Ù‡', 'Sent');
  String get total => pick('Ù…Ø¬Ù…ÙˆØ¹', 'Total');
  String get session => pick('Ø¬Ù„Ø³Ù‡', 'Session');
  String get details => pick('Ø¬Ø²Ø¦ÛŒØ§Øª', 'Details');
  String get startedAt => pick('Ø´Ø±ÙˆØ¹ Ø§ØªØµØ§Ù„', 'Started at');
  String get successfulConnections =>
      pick('Ø§ØªØµØ§Ù„â€ŒÙ‡Ø§ÛŒ Ù…ÙˆÙÙ‚', 'Successful connections');
  String get failedConnections =>
      pick('Ø§ØªØµØ§Ù„â€ŒÙ‡Ø§ÛŒ Ù†Ø§Ù…ÙˆÙÙ‚', 'Failed connections');
  String get period => pick('Ø¨Ø§Ø²Ù‡', 'Period');
  String get noDataYet =>
      pick('Ù‡Ù†ÙˆØ² Ø¯Ø§Ø¯Ù‡â€ŒØ§ÛŒ Ø«Ø¨Øª Ù†Ø´Ø¯Ù‡ Ø§Ø³Øª.', 'No data recorded yet.');

  // ---------------------------------------------------------------- drawer

  String get refreshServers => pick('Ø¨Ù‡â€ŒØ±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ø³Ø±ÙˆØ±Ù‡Ø§', 'Refresh servers');
  String get refreshing => pick('Ø¯Ø± Ø­Ø§Ù„ Ø¨Ù‡â€ŒØ±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒâ€¦', 'Refreshingâ€¦');
  String get lastUpdate => pick('Ø¢Ø®Ø±ÛŒÙ† Ø¨Ù‡â€ŒØ±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ', 'Last update');
  String get never => pick('Ù‡Ø±Ú¯Ø²', 'Never');
  String get justNow => pick('Ù‡Ù…ÛŒÙ† Ø­Ø§Ù„Ø§', 'Just now');
  String get updateNote => pick(
    'ÙÙ‡Ø±Ø³Øª Ø³Ø±ÙˆØ±Ù‡Ø§ Ø¨Ù‡â€ŒØµÙˆØ±Øª Ø®ÙˆØ¯Ú©Ø§Ø± Ø§Ø² Ø§Ø´ØªØ±Ø§Ú© Ø¨Ù‡â€ŒØ±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ù…ÛŒâ€ŒØ´ÙˆØ¯.',
    'The server list updates automatically from the subscription.',
  );
  String get aboutBody => pick(
    'DOOM VPN ÛŒÚ© Ú©Ù„Ø§ÛŒÙ†Øª Ø³Ø§Ø¯Ù‡ VPN Ø§Ø³Øª. Ø³Ø±ÙˆØ±Ù‡Ø§ Ø¨Ø± Ø§Ø³Ø§Ø³ Ù„ÙˆÚ©ÛŒØ´Ù† Ù…Ø±ØªØ¨ Ø´Ø¯Ù‡â€ŒØ§Ù†Ø¯ '
        'Ùˆ Ù„ÛŒØ³Øª Ø¢Ù†â€ŒÙ‡Ø§ Ø¨Ù‡â€ŒØµÙˆØ±Øª Ø®ÙˆØ¯Ú©Ø§Ø± Ø¨Ù‡â€ŒØ±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ù…ÛŒâ€ŒØ´ÙˆØ¯. ØªÙ†Ø¸ÛŒÙ…Ø§Øª ÙÙ†ÛŒ Ù…Ø®ÙÛŒ Ø§Ø³Øª '
        'ØªØ§ ÙÙ‚Ø· Ø§Ù†ØªØ®Ø§Ø¨ Ø³Ø±ÙˆØ± Ø¯Ø± Ø§Ø®ØªÛŒØ§Ø± Ø´Ù…Ø§ Ø¨Ø§Ø´Ø¯.',
    'DOOM VPN is a simple VPN client. Servers are organized by location '
        'and the list updates automatically. Technical settings stay hidden, '
        'so all you choose is a server.',
  );
  String get versionLabel => '$version $appVersion';
  String get footerNote => pick(
    'ØªØ±Ø§ÙÛŒÚ© Ø¯Ø³ØªÚ¯Ø§Ù‡ Ø§Ø² Ø·Ø±ÛŒÙ‚ ØªÙˆÙ†Ù„ Ø§Ù…Ù† Ø¹Ø¨ÙˆØ± Ù…ÛŒâ€ŒÚ©Ù†Ø¯.',
    'Device traffic is routed through a secure tunnel.',
  );

  // ---------------------------------------------------------------- shell

  String get homeTab => pick('Ø®Ø§Ù†Ù‡', 'Home');
  String get locationsTab => pick('Ù„ÙˆÚ©ÛŒØ´Ù†â€ŒÙ‡Ø§', 'Locations');
  String get statsTab => pick('Ø¢Ù…Ø§Ø±', 'Stats');
  String get settingsTab => pick('ØªÙ†Ø¸ÛŒÙ…Ø§Øª', 'Settings');

  String get protectedNow => pick('Ù…Ø­Ø§ÙØ¸Øªâ€ŒØ´Ø¯Ù‡', 'Protected');
  String get unprotected => pick('Ø¨Ø¯ÙˆÙ† Ù…Ø­Ø§ÙØ¸Øª', 'Unprotected');
  String get statusConnectingShort => pick('Ø¯Ø± Ø­Ø§Ù„ Ø§ØªØµØ§Ù„', 'Connecting');
  String get statusOff => pick('Ø®Ø§Ù…ÙˆØ´', 'Off');
  String get protectedBody => pick(
    'ØªØ±Ø§ÙÛŒÚ© Ø´Ù…Ø§ Ø§Ø² ØªÙˆÙ†Ù„ Ø§Ù…Ù† Ø¹Ø¨ÙˆØ± Ù…ÛŒâ€ŒÚ©Ù†Ø¯.',
    'Your traffic is flowing through the secure tunnel.',
  );
  String get unprotectedBody => pick(
    'Ø¨Ø±Ø§ÛŒ Ù…Ø­Ø§ÙØ¸ØªØŒ Ø¯Ú©Ù…Ù‡ Ø§ØªØµØ§Ù„ Ø±Ø§ Ø¨Ø²Ù†ÛŒØ¯.',
    'Tap connect to protect this device.',
  );
  String get liveDownload => pick('Ø¯Ø§Ù†Ù„ÙˆØ¯', 'Download');
  String get liveUpload => pick('Ø¢Ù¾Ù„ÙˆØ¯', 'Upload');
  String get sessionDataLabel => pick('Ø¯Ø§Ø¯Ù‡ Ø§ÛŒÙ† Ø¬Ù„Ø³Ù‡', 'Session data');
  String get changeLocation => pick('ØªØºÛŒÛŒØ± Ù„ÙˆÚ©ÛŒØ´Ù†', 'Change location');
  String get fastestAutomatic =>
      pick('Ø³Ø±ÛŒØ¹â€ŒØªØ±ÛŒÙ† (Ø®ÙˆØ¯Ú©Ø§Ø±)', 'Fastest (automatic)');
  String get automaticBadge => pick('Ø®ÙˆØ¯Ú©Ø§Ø±', 'Auto');
  String get smartTitle => pick('Ø§ØªØµØ§Ù„ Ù‡ÙˆØ´Ù…Ù†Ø¯', 'Smart connect');
  String get smartBody => pick(
    'Ø³Ø±ÙˆØ±ÛŒ Ø¨Ø§ Ú©Ù…ØªØ±ÛŒÙ† ØªØ§Ø®ÛŒØ± Ø¨Ù‡â€ŒØµÙˆØ±Øª Ø®ÙˆØ¯Ú©Ø§Ø± Ø§Ù†ØªØ®Ø§Ø¨ Ù…ÛŒâ€ŒØ´ÙˆØ¯. Ù…ÛŒâ€ŒØªÙˆØ§Ù†ÛŒØ¯ Ù„ÙˆÚ©ÛŒØ´Ù† Ø±Ø§ Ø¯Ø³ØªÛŒ Ø§Ù†ØªØ®Ø§Ø¨ Ú©Ù†ÛŒØ¯.',
    'The lowest-latency server is picked automatically. You can pin a location manually.',
  );
  String get bestLocations => pick('Ø¨Ù‡ØªØ±ÛŒÙ† Ù„ÙˆÚ©ÛŒØ´Ù†â€ŒÙ‡Ø§', 'Best locations');
  String get seeAll => pick('Ù‡Ù…Ù‡', 'See all');
  String get networkLabel => pick('Ø´Ø¨Ú©Ù‡', 'Network');
  String get networkWifi => pick('ÙˆØ§ÛŒâ€ŒÙØ§ÛŒ', 'Wi-Fi');
  String get networkMobile => pick('Ø¯Ø§Ø¯Ù‡ Ù…ÙˆØ¨Ø§ÛŒÙ„', 'Mobile data');
  String get networkEthernet => pick('Ø§ØªØ±Ù†Øª', 'Ethernet');
  String get networkVpn => pick('VPN', 'VPN');
  String get networkNone => pick('Ø¨Ø¯ÙˆÙ† Ø´Ø¨Ú©Ù‡', 'No network');
  String get networkOther => pick('Ø´Ø¨Ú©Ù‡ Ù†Ø§Ø´Ù†Ø§Ø®ØªÙ‡', 'Other network');
  String get networkUnknown => pick('Ø¯Ø± Ø­Ø§Ù„ Ø¨Ø±Ø±Ø³ÛŒâ€¦', 'Checkingâ€¦');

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

  String get locationsTitle => pick('Ù„ÙˆÚ©ÛŒØ´Ù†â€ŒÙ‡Ø§', 'Locations');
  String get favorites => pick('Ù…ÙˆØ±Ø¯ Ø¹Ù„Ø§Ù‚Ù‡', 'Favorites');
  String get all => pick('Ù‡Ù…Ù‡', 'All');
  String get sortBy => pick('Ù…Ø±ØªØ¨â€ŒØ³Ø§Ø²ÛŒ', 'Sort');
  String get sortLatency => pick('Ú©Ù…ØªØ±ÛŒÙ† ØªØ§Ø®ÛŒØ±', 'Lowest latency');
  String get sortSmart => pick('Ø¨Ù‡ØªØ±ÛŒÙ† Ú©ÛŒÙÛŒØª', 'Best quality');
  String get sortName => pick('Ù†Ø§Ù…', 'Name');
  String get sortServers => pick('ØªØ¹Ø¯Ø§Ø¯ Ø³Ø±ÙˆØ±', 'Server count');
  String get noFavorites =>
      pick('Ù„ÙˆÚ©ÛŒØ´Ù† Ù…ÙˆØ±Ø¯ Ø¹Ù„Ø§Ù‚Ù‡â€ŒØ§ÛŒ Ù†Ø¯Ø§Ø±ÛŒØ¯', 'No favorite locations');
  String get noFavoritesHint => pick(
    'Ø¨Ø§ Ø³ØªØ§Ø±Ù‡ØŒ Ù„ÙˆÚ©ÛŒØ´Ù†â€ŒÙ‡Ø§ÛŒ Ù¾Ø±Ú©Ø§Ø±Ø¨Ø±Ø¯ Ø±Ø§ Ø°Ø®ÛŒØ±Ù‡ Ú©Ù†ÛŒØ¯.',
    'Star a location to keep it here.',
  );
  String get serverPickerTitle => pick('Ø§Ù†ØªØ®Ø§Ø¨ Ø³Ø±ÙˆØ±', 'Choose a server');
  String get connectHere => pick('Ø§ØªØµØ§Ù„', 'Connect');
  String get selected => pick('Ø§Ù†ØªØ®Ø§Ø¨â€ŒØ´Ø¯Ù‡', 'Selected');
  String get tapConnectHint =>
      pick('Ø¨Ø±Ø§ÛŒ Ø§ØªØµØ§Ù„ØŒ Ø³Ø±ÙˆØ± Ø±Ø§ Ø§Ù†ØªØ®Ø§Ø¨ Ú©Ù†ÛŒØ¯.', 'Pick a server to connect.');
  String get mobileDataNote => pick(
    'Ø¯Ø§Ø¯Ù‡ Ù…ÙˆØ¨Ø§ÛŒÙ„ Ù…Ù…Ú©Ù† Ø§Ø³Øª Ù‡Ø²ÛŒÙ†Ù‡ Ø¯Ø§Ø´ØªÙ‡ Ø¨Ø§Ø´Ø¯.',
    'Mobile data may be metered.',
  );

  // ------------------------------------------------------------- stability

  String get qualityExcellent => pick('Ø¹Ø§Ù„ÛŒ', 'Excellent');
  String get qualityGood => pick('Ø®ÙˆØ¨', 'Good');
  String get qualityFair => pick('Ù…ØªÙˆØ³Ø·', 'Fair');
  String get qualityPoor => pick('Ø¶Ø¹ÛŒÙ', 'Poor');
  String get qualityUnknown => pick('Ø§Ù†Ø¯Ø§Ø²Ù‡â€ŒÚ¯ÛŒØ±ÛŒ Ù†Ø´Ø¯Ù‡', 'Not measured');
  String get unstable => pick('Ù†Ø§Ù¾Ø§ÛŒØ¯Ø§Ø±', 'Unstable');
  String get quarantinedHint => pick(
    'Ø§ÛŒÙ† Ø³Ø±ÙˆØ± Ù…ÙˆÙ‚ØªØ§Ù‹ Ú©Ù†Ø§Ø± Ú¯Ø°Ø§Ø´ØªÙ‡ Ø´Ø¯Ù‡ Ø§Ø³Øª.',
    'This server is temporarily quarantined.',
  );
  String get healthCheckLabel => pick('Ù¾Ø§ÛŒØ´ Ù¾Ø§ÛŒØ¯Ø§Ø±ÛŒ', 'Stability check');
  String get lastHealthCheck => pick('Ø¢Ø®Ø±ÛŒÙ† Ù¾Ø§ÛŒØ´', 'Last health check');
  String get healthNeverChecked => pick('Ù‡Ù†ÙˆØ² Ù¾Ø§ÛŒØ´ Ù†Ø´Ø¯Ù‡', 'Not checked yet');
  String get autoSwitch => pick('Ø¬Ø§Ø¨Ù‡â€ŒØ¬Ø§ÛŒÛŒ Ù‡ÙˆØ´Ù…Ù†Ø¯', 'Smart switching');
  String get autoSwitchHint => pick(
    'Ø§Ú¯Ø± Ø³Ø±ÙˆØ± ÙØ¹Ø§Ù„ Ù†Ø§Ù¾Ø§ÛŒØ¯Ø§Ø± Ø´Ø¯ØŒ Ø¯Ø± Ø­Ø§Ù„Øª Ø®ÙˆØ¯Ú©Ø§Ø± Ø¨Ù‡ Ø¨Ù‡ØªØ±ÛŒÙ† Ø³Ø±ÙˆØ± Ø³Ø§Ù„Ù… Ø³ÙˆÛŒÛŒÚ† Ú©Ù†.',
    'If the active server degrades in automatic mode, switch to the best healthy one.',
  );
  String get resetHealth =>
      pick('Ø¨Ø§Ø²Ù†Ø´Ø§Ù†ÛŒ Ø³Ù„Ø§Ù…Øª Ø³Ø±ÙˆØ±Ù‡Ø§', 'Reset server health');
  String get resetHealthHint => pick(
    'Ù‚Ø±Ù†Ø·ÛŒÙ†Ù‡ Ùˆ Ø³Ø§Ø¨Ù‚Ù‡ Ø®Ø·Ø§Ù‡Ø§ Ù¾Ø§Ú© Ù…ÛŒâ€ŒØ´ÙˆØ¯Ø› ØªØ§Ø®ÛŒØ±Ù‡Ø§ÛŒ Ø§Ù†Ø¯Ø§Ø²Ù‡â€ŒÚ¯ÛŒØ±ÛŒâ€ŒØ´Ø¯Ù‡ Ù…ÛŒâ€ŒÙ…Ø§Ù†Ù†Ø¯.',
    'Clears quarantine and failures; measured latencies stay.',
  );
  String get healthReset =>
      pick('Ø³Ù„Ø§Ù…Øª Ø³Ø±ÙˆØ±Ù‡Ø§ Ø¨Ø§Ø²Ù†Ø´Ø§Ù†ÛŒ Ø´Ø¯', 'Server health reset');

  // ------------------------------------------------------------ diagnostics

  String get eventsTitle => pick('Ø±ÙˆÛŒØ¯Ø§Ø¯Ù‡Ø§ÛŒ Ø§ØªØµØ§Ù„', 'Connection events');
  String get eventsEmpty =>
      pick('Ù‡Ù†ÙˆØ² Ø±ÙˆÛŒØ¯Ø§Ø¯ÛŒ Ø«Ø¨Øª Ù†Ø´Ø¯Ù‡ Ø§Ø³Øª.', 'No events recorded yet.');
  String get clearEvents => pick('Ù¾Ø§Ú© Ú©Ø±Ø¯Ù† Ø±ÙˆÛŒØ¯Ø§Ø¯Ù‡Ø§', 'Clear events');
  String get copyDiagnostics => pick('Ú©Ù¾ÛŒ Ú¯Ø²Ø§Ø±Ø´', 'Copy report');
  String get diagnosticsCopied => pick('Ú¯Ø²Ø§Ø±Ø´ Ú©Ù¾ÛŒ Ø´Ø¯', 'Report copied');
  String get diagnosticsFormat =>
      pick('Ø²Ù…Ø§Ù† ISO-8601 Â· Ø±ÙˆÛŒØ¯Ø§Ø¯ Â· Ø³Ø±ÙˆØ±', 'ISO-8601 Â· event Â· server tag');
  String get eventConnect => pick('Ø§ØªØµØ§Ù„ Ø¨Ø±Ù‚Ø±Ø§Ø± Ø´Ø¯', 'Connected');
  String get eventDisconnect => pick('Ø§ØªØµØ§Ù„ Ù‚Ø·Ø¹ Ø´Ø¯', 'Disconnected');
  String get eventSwitch => pick('ØªØºÛŒÛŒØ± Ø³Ø±ÙˆØ±', 'Server switched');
  String get eventFailure => pick('Ø®Ø·Ø§ÛŒ Ø§ØªØµØ§Ù„', 'Connection error');
  String get eventHealthDrop => pick('Ø§ÙØª Ù¾Ø§ÛŒØ¯Ø§Ø±ÛŒ', 'Stability dropped');
  String get eventAutoSwitch => pick('Ø¬Ø§Ø¨Ù‡â€ŒØ¬Ø§ÛŒÛŒ Ø®ÙˆØ¯Ú©Ø§Ø±', 'Automatic switch');
  String get eventWatchdog => pick('Ù…Ù‡Ù„Øª Ø§ØªØµØ§Ù„ ØªÙ…Ø§Ù… Ø´Ø¯', 'Connect timeout');

  // --------------------------------------------------------------- windows

  String get windowsSection => pick('ÙˆÛŒÙ†Ø¯ÙˆØ²', 'Windows');
  String get tunnelMode => pick('Ø­Ø§Ù„Øª ØªÙˆÙ†Ù„', 'Tunnel mode');
  String get tunnelModeTun => pick('TUN (Ú©Ø§Ù…Ù„)', 'TUN (full)');
  String get tunnelModeSystem => pick('Ù¾Ø±ÙˆÚ©Ø³ÛŒ Ø³ÛŒØ³ØªÙ…', 'System proxy');
  String get tunnelModeHint => pick(
    'ØªØºÛŒÛŒØ± Ø­Ø§Ù„Øª Ø§Ø² Ø§ØªØµØ§Ù„ Ø¨Ø¹Ø¯ÛŒ Ø§Ø¹Ù…Ø§Ù„ Ù…ÛŒâ€ŒØ´ÙˆØ¯.',
    'A mode change applies on the next connection.',
  );

  // ------------------------------------------------------------ diagnostics

  String get updatesTitle => pick('Ø¨Ø±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ø¨Ø±Ù†Ø§Ù…Ù‡', 'App updates');
  String get checkForUpdates => pick('Ø¨Ø±Ø±Ø³ÛŒ Ø¨Ø±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ', 'Check for updates');
  String get checkingUpdates =>
      pick('Ø¯Ø± Ø­Ø§Ù„ Ø¨Ø±Ø±Ø³ÛŒ Ù†Ø³Ø®Ù‡ Ø¬Ø¯ÛŒØ¯â€¦', 'Checking for updatesâ€¦');
  String get upToDate =>
      pick('Ø¢Ø®Ø±ÛŒÙ† Ù†Ø³Ø®Ù‡ Ù†ØµØ¨ Ø§Ø³Øª', 'You are on the latest version');
  String updateAvailableTitle(String version) => isFa
      ? 'Ù†Ø³Ø®Ù‡ ${digits(version)} Ø¢Ù…Ø§Ø¯Ù‡ Ø§Ø³Øª'
      : 'Version $version is available';
  String get updateSize => pick('Ø­Ø¬Ù… Ø¯Ø§Ù†Ù„ÙˆØ¯', 'Download size');
  String get updatePublished => pick('Ø§Ù†ØªØ´Ø§Ø±', 'Published');
  String get downloadAndInstall => pick('Ø¯Ø§Ù†Ù„ÙˆØ¯ Ùˆ Ù†ØµØ¨', 'Download and install');
  String get downloadingUpdate => pick('Ø¯Ø± Ø­Ø§Ù„ Ø¯Ø§Ù†Ù„ÙˆØ¯â€¦', 'Downloadingâ€¦');
  String get verifyingUpdate => pick('Ø¨Ø±Ø±Ø³ÛŒ ÙØ§ÛŒÙ„ Ø¯Ø§Ù†Ù„ÙˆØ¯Ø´Ø¯Ù‡â€¦', 'Verifying downloadâ€¦');
  String get installingUpdate => pick('Ø¯Ø± Ø­Ø§Ù„ Ù†ØµØ¨â€¦', 'Installingâ€¦');
  String get readyToInstall => pick(
    'Ù†ØµØ¨â€ŒÚ©Ù†Ù†Ø¯Ù‡ Ø³ÛŒØ³ØªÙ… Ø¨Ø§Ø² Ø´Ø¯Ø› Ø§Ø¯Ø§Ù…Ù‡ Ø±Ø§ ØªØ§ÛŒÛŒØ¯ Ú©Ù†ÛŒØ¯.',
    'The system installer opened; confirm the install.',
  );
  String get updateReadyRestart => pick(
    'Ø¨Ø±Ù†Ø§Ù…Ù‡ Ø¨Ø±Ø§ÛŒ Ù†ØµØ¨ Ø¨Ø³ØªÙ‡ Ù…ÛŒâ€ŒØ´ÙˆØ¯ Ùˆ Ø¯ÙˆØ¨Ø§Ø±Ù‡ Ø¨Ø§Ø² Ø®ÙˆØ§Ù‡Ø¯ Ø´Ø¯.',
    'The app will close to install and reopen automatically.',
  );
  String get later => pick('Ø¨Ø¹Ø¯Ø§Ù‹', 'Later');
  String get cancelDownload => pick('Ù„ØºÙˆ Ø¯Ø§Ù†Ù„ÙˆØ¯', 'Cancel download');
  String get autoUpdateCheck => pick('Ø¨Ø±Ø±Ø³ÛŒ Ø®ÙˆØ¯Ú©Ø§Ø± Ø¨Ø±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ', 'Check automatically');
  String get autoUpdateCheckHint => pick(
    'Ø­Ø¯Ø§Ú©Ø«Ø± Ù‡Ø± Û¶ Ø³Ø§Ø¹Øª ÛŒÚ© Ø¨Ø§Ø± Ø¯Ø± Ù¾Ø³â€ŒØ²Ù…ÛŒÙ†Ù‡ Ø¨Ø±Ø±Ø³ÛŒ Ù…ÛŒâ€ŒØ´ÙˆØ¯.',
    'Checks in the background at most once every 6 hours.',
  );
  String get lastUpdateCheck => pick('Ø¢Ø®Ø±ÛŒÙ† Ø¨Ø±Ø±Ø³ÛŒ', 'Last checked');
  String get currentVersionLabel => pick('Ù†Ø³Ø®Ù‡ ÙØ¹Ù„ÛŒ', 'Current version');
  String get updateFailed => pick('Ø¨Ø±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ù†Ø§Ù…ÙˆÙÙ‚ Ø¨ÙˆØ¯', 'Update failed');
  String get retryUpdate => pick('ØªÙ„Ø§Ø´ Ø¯ÙˆØ¨Ø§Ø±Ù‡', 'Retry');
  String get installPermission => pick(
    'Ø¨Ø±Ø§ÛŒ Ù†ØµØ¨ØŒ Ø§Ø¬Ø§Ø²Ù‡ Â«Ù†ØµØ¨ Ø¨Ø±Ù†Ø§Ù…Ù‡â€ŒÙ‡Ø§ÛŒ Ù†Ø§Ø´Ù†Ø§Ø³Â» Ø±Ø§ Ø¨Ù‡ DOOM VPN Ø¨Ø¯Ù‡ÛŒØ¯ Ùˆ Ø¯ÙˆØ¨Ø§Ø±Ù‡ ØªÙ„Ø§Ø´ Ú©Ù†ÛŒØ¯.',
    'Allow â€œinstall unknown appsâ€ for DOOM VPN, then try again.',
  );
  String get notWritable => pick(
    'Ù¾ÙˆØ´Ù‡ Ø¨Ø±Ù†Ø§Ù…Ù‡ Ù‚Ø§Ø¨Ù„ Ù†ÙˆØ´ØªÙ† Ù†ÛŒØ³ØªØ› Ø¨Ø±Ù†Ø§Ù…Ù‡ Ø±Ø§ Ø¨Ù‡ Ù¾ÙˆØ´Ù‡ Ú©Ø§Ø±Ø¨Ø± Ù…Ù†ØªÙ‚Ù„ Ú©Ù†ÛŒØ¯.',
    'The app folder is not writable. Move DOOM VPN to a user folder and retry.',
  );
  String get unsupportedUpdate => pick(
    'Ø¨Ø±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ø¯Ø±ÙˆÙ†â€ŒØ¨Ø±Ù†Ø§Ù…Ù‡â€ŒØ§ÛŒ Ø¨Ø±Ø§ÛŒ Ø§ÛŒÙ† Ø³ÛŒØ³ØªÙ… Ù¾Ø´ØªÛŒØ¨Ø§Ù†ÛŒ Ù†Ù…ÛŒâ€ŒØ´ÙˆØ¯.',
    'In-app updates are not supported on this system.',
  );
  String get updateUnavailableForDevice => pick(
    'Ù†Ø³Ø®Ù‡ Ø¬Ø¯ÛŒØ¯ÛŒ Ø¨Ø±Ø§ÛŒ Ø§ÛŒÙ† Ø³ÛŒØ³ØªÙ… Ù…Ù†ØªØ´Ø± Ù†Ø´Ø¯Ù‡ Ø§Ø³Øª.',
    'No update is published for this device.',
  );
  String get updateNotesTitle => pick('ØªØºÛŒÛŒØ±Ø§Øª Ø§ÛŒÙ† Ù†Ø³Ø®Ù‡', 'Whatâ€™s new');
  String get viewUpdate => pick('Ù…Ø´Ø§Ù‡Ø¯Ù‡ Ø¨Ø±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ', 'View update');
  String get checkingShort => pick('Ø¯Ø± Ø­Ø§Ù„ Ø¨Ø±Ø±Ø³ÛŒâ€¦', 'Checkingâ€¦');
  String get newVersion => pick('Ù†Ø³Ø®Ù‡ Ø¬Ø¯ÛŒØ¯', 'New version');

  String get checkTitle => pick('Ø¨Ø±Ø±Ø³ÛŒ Ø§ØªØµØ§Ù„', 'Connection check');
  String get checkBody => pick(
    'Ø¯Ø³ØªØ±Ø³ÛŒ Ø¨Ù‡ Ø§ÛŒÙ†ØªØ±Ù†Øª Ø±Ø§ Ø¨Ø±Ø±Ø³ÛŒ Ù…ÛŒâ€ŒÚ©Ù†Ø¯Ø› ØªØ¶Ù…ÛŒÙ† Ø¹Ø¯Ù… Ù†Ø´Øª Ù†ÛŒØ³Øª.',
    'Checks internet reachability; it is not a leak-proof test.',
  );
  String get checkNow => pick('Ø¨Ø±Ø±Ø³ÛŒ Ú©Ù†', 'Check now');
  String get checking => pick('Ø¯Ø± Ø­Ø§Ù„ Ø¨Ø±Ø±Ø³ÛŒâ€¦', 'Checkingâ€¦');
  String get checkOk => pick('Ø§ÛŒÙ†ØªØ±Ù†Øª Ø¯Ø± Ø¯Ø³ØªØ±Ø³ Ø§Ø³Øª', 'Internet is reachable');
  String get checkFailed => pick('Ø¨Ø±Ø±Ø³ÛŒ Ù†Ø§Ù…ÙˆÙÙ‚ Ø¨ÙˆØ¯', 'Check failed');
  String get notChecked => pick('Ù‡Ù†ÙˆØ² Ø¨Ø±Ø±Ø³ÛŒ Ù†Ø´Ø¯Ù‡', 'Not checked yet');
  String get connectionSection => pick('Ø§ØªØµØ§Ù„', 'Connection');
  String get appSection => pick('Ø¨Ø±Ù†Ø§Ù…Ù‡', 'App');
  String get dataSection => pick('Ø¯Ø§Ø¯Ù‡', 'Data');
  String get refreshSection => pick('Ø¨Ù‡â€ŒØ±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ø³Ø±ÙˆØ±Ù‡Ø§', 'Server updates');
  String get lastChecked => pick('Ø¢Ø®Ø±ÛŒÙ† Ø¨Ø±Ø±Ø³ÛŒ', 'Last checked');
  String get retestLatency =>
      pick('Ø§Ù†Ø¯Ø§Ø²Ù‡â€ŒÚ¯ÛŒØ±ÛŒ Ø¯ÙˆØ¨Ø§Ø±Ù‡ ØªØ§Ø®ÛŒØ±', 'Re-measure latency');
  String get latencyMeasuring => pick('Ø¯Ø± Ø­Ø§Ù„ Ø§Ù†Ø¯Ø§Ø²Ù‡â€ŒÚ¯ÛŒØ±ÛŒâ€¦', 'Measuringâ€¦');

  // --------------------------------------------------------------- settings

  String get autoConnect => pick('Ø§ØªØµØ§Ù„ Ø®ÙˆØ¯Ú©Ø§Ø±', 'Auto-connect');
  String get autoConnectHint =>
      pick('Ù‡Ù†Ú¯Ø§Ù… Ø¨Ø§Ø² Ø´Ø¯Ù† Ø¨Ø±Ù†Ø§Ù…Ù‡ ÙˆØµÙ„ Ø´Ùˆ.', 'Connect when the app starts.');
  String get autoReconnect => pick('Ø§ØªØµØ§Ù„ Ù…Ø¬Ø¯Ø¯ Ø®ÙˆØ¯Ú©Ø§Ø±', 'Auto-reconnect');
  String get autoReconnectHint => pick(
    'Ø§Ú¯Ø± Ø§ØªØµØ§Ù„ Ù‚Ø·Ø¹ Ø´Ø¯ØŒ Ø¨Ø§ ØªØ§Ø®ÛŒØ± ÙØ²Ø§ÛŒÙ†Ø¯Ù‡ Ø¯ÙˆØ¨Ø§Ø±Ù‡ ØªÙ„Ø§Ø´ Ú©Ù†.',
    'Retry with backoff if the tunnel drops.',
  );
  String get reconnecting => pick('ØªÙ„Ø§Ø´ Ø¯ÙˆØ¨Ø§Ø±Ù‡â€¦', 'Reconnectingâ€¦');
  String reconnectAttempt(int attempt, int max) => isFa
      ? 'ØªÙ„Ø§Ø´ ${digits(attempt)} Ø§Ø² ${digits(max)}'
      : 'Attempt $attempt of $max';
  String get engineVersion => pick('Ù†Ø³Ø®Ù‡ Ù…ÙˆØªÙˆØ±', 'Engine version');
  String get profileSource => pick('Ù…Ù†Ø¨Ø¹ Ù¾Ø±ÙˆÙØ§ÛŒÙ„', 'Profile source');
  String get profileSourceValue => pick(
    'Ø§Ø´ØªØ±Ø§Ú© Ù…Ø¯ÛŒØ±ÛŒØªâ€ŒØ´Ø¯Ù‡ (Ø¨Ù‡â€ŒØ±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ø®ÙˆØ¯Ú©Ø§Ø±)',
    'Managed subscription (auto-updated)',
  );
  String get privacyTitle => pick('Ø­Ø±ÛŒÙ… Ø®ØµÙˆØµÛŒ', 'Privacy');
  String get privacyBody => pick(
    'Ú©Ø§Ù†ÙÛŒÚ¯â€ŒÙ‡Ø§ Ùˆ Ù¾Ø±ÙˆØªÚ©Ù„â€ŒÙ‡Ø§ Ù†Ù…Ø§ÛŒØ´ Ø¯Ø§Ø¯Ù‡ Ù†Ù…ÛŒâ€ŒØ´ÙˆÙ†Ø¯. Ø³Ø±ÙˆØ±Ù‡Ø§ ÙÙ‚Ø· Ø¨Ø§ Ú©Ø´ÙˆØ± Ùˆ Ø´Ù…Ø§Ø±Ù‡ Ù†Ù…Ø§ÛŒØ´ Ø¯Ø§Ø¯Ù‡ Ù…ÛŒâ€ŒØ´ÙˆÙ†Ø¯. '
        'Ø§ÛŒÙ† Ø¨Ø±Ù†Ø§Ù…Ù‡ Ø§Ø¯Ø¹Ø§ÛŒ Â«Ø¨Ø¯ÙˆÙ† Ù„Ø§Ú¯Â» Ù†Ø¯Ø§Ø±Ø¯Ø› Ú¯Ø±Ø¯Ø§Ù†Ù†Ø¯Ù‡ Ø³Ø±ÙˆØ± Ù…ÛŒâ€ŒØªÙˆØ§Ù†Ø¯ Ù…Ù‚ØµØ¯ ØªØ±Ø§ÙÛŒÚ© Ø±Ø§ Ø¨Ø¨ÛŒÙ†Ø¯.',
    'Configs and protocols are never shown. Servers appear only as country and number. '
        'This app makes no â€œzero-logâ€ claim; the gateway operator can see traffic destinations.',
  );
  String get clearStatistics => pick('Ù¾Ø§Ú© Ú©Ø±Ø¯Ù† Ø¢Ù…Ø§Ø±', 'Clear statistics');
  String get clearStatisticsHint => pick(
    'Ø´Ù…Ø§Ø±Ù†Ø¯Ù‡â€ŒÙ‡Ø§ÛŒ Ù…ØµØ±Ù Ùˆ Ø§ØªØµØ§Ù„ ØµÙØ± Ù…ÛŒâ€ŒØ´ÙˆÙ†Ø¯.',
    'Usage and connection counters will be reset.',
  );
  String get cancel => pick('Ø§Ù†ØµØ±Ø§Ù', 'Cancel');
  String get confirm => pick('ØªØ§ÛŒÛŒØ¯', 'Confirm');
  String get statisticsCleared => pick('Ø¢Ù…Ø§Ø± Ù¾Ø§Ú© Ø´Ø¯', 'Statistics cleared');
  String get aboutSection => pick('Ø¯Ø±Ø¨Ø§Ø±Ù‡', 'About');
  String get madeFor => pick(
    'Ø¨Ø±Ø§ÛŒ Ø§ØªØµØ§Ù„ Ø³Ø±ÛŒØ¹ØŒ Ø¨Ø§ Ø§Ù†ØªØ®Ø§Ø¨ Ù„ÙˆÚ©ÛŒØ´Ù† Ø³Ø§Ø¯Ù‡.',
    'Built for fast, simple location-based connections.',
  );

  // ---------------------------------------------------------------- errors

  String errorMessage(AppError error) {
    return switch (error.kind) {
      AppErrorKind.invalidUrl => pick(
        'Ø¢Ø¯Ø±Ø³ Ø¨Ù‡â€ŒØ±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ø³Ø±ÙˆØ±Ù‡Ø§ Ù…Ø¹ØªØ¨Ø± Ù†ÛŒØ³Øª.',
        'The server update address is invalid.',
      ),
      AppErrorKind.network => pick(
        'Ø§ØªØµØ§Ù„ Ø¨Ù‡ Ø³Ø±ÙˆØ± Ø¨Ù‡â€ŒØ±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ø¨Ø±Ù‚Ø±Ø§Ø± Ù†Ø´Ø¯.',
        'Could not reach the update server.',
      ),
      AppErrorKind.httpStatus =>
        isFa
            ? 'Ø³Ø±ÙˆØ± Ø¨Ù‡â€ŒØ±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ø®Ø·Ø§ÛŒ ${digits(error.statusCode ?? 0)} Ø¨Ø±Ú¯Ø±Ø¯Ø§Ù†Ø¯.'
            : 'The update server returned ${error.statusCode ?? 0}.',
      AppErrorKind.emptyResponse => pick(
        'Ù¾Ø§Ø³Ø® Ø³Ø±ÙˆØ± Ø¨Ù‡â€ŒØ±ÙˆØ²Ø±Ø³Ø§Ù†ÛŒ Ø®Ø§Ù„ÛŒ Ø¨ÙˆØ¯.',
        'The update server returned an empty response.',
      ),
      AppErrorKind.unsupportedFormat => pick(
        'ÙØ±Ù…Øª ÙÙ‡Ø±Ø³Øª Ø³Ø±ÙˆØ±Ù‡Ø§ Ù¾Ø´ØªÛŒØ¨Ø§Ù†ÛŒ Ù†Ù…ÛŒâ€ŒØ´ÙˆØ¯.',
        'The server list format is not supported.',
      ),
      AppErrorKind.noProfile => pick(
        'Ø³Ø±ÙˆØ±ÛŒ Ø¨Ø±Ø§ÛŒ Ø§ØªØµØ§Ù„ Ù…ÙˆØ¬ÙˆØ¯ Ù†ÛŒØ³Øª.',
        'No servers are available to connect.',
      ),
      AppErrorKind.vpnPermission => pick(
        'Ø§Ø¬Ø§Ø²Ù‡ Ø³Ø§Ø®Øª VPN Ø¯Ø§Ø¯Ù‡ Ù†Ø´Ø¯.',
        'VPN permission was denied.',
      ),
      AppErrorKind.noActivity => pick(
        'ÙØ¹Ø§Ù„ÛŒØª Ø¨Ø±Ù†Ø§Ù…Ù‡ Ø¯Ø± Ø¯Ø³ØªØ±Ø³ Ù†ÛŒØ³ØªØ› Ø¨Ø±Ù†Ø§Ù…Ù‡ Ø±Ø§ Ø¯ÙˆØ¨Ø§Ø±Ù‡ Ø¨Ø§Ø² Ú©Ù†ÛŒØ¯.',
        'The app activity is unavailable; please reopen the app.',
      ),
      AppErrorKind.serviceInstall => pick(
        'Ù†ØµØ¨ Ø³Ø±ÙˆÛŒØ³ ÙˆÛŒÙ†Ø¯ÙˆØ² Ø§Ù†Ø¬Ø§Ù… Ù†Ø´Ø¯Ø› ØªØ£ÛŒÛŒØ¯ Ù…Ø¯ÛŒØ± (UAC) Ù„Ø§Ø²Ù… Ø§Ø³Øª.',
        'Windows service installation failed; administrator approval (UAC) is required.',
      ),
      AppErrorKind.serviceStart => pick(
        'Ø³Ø±ÙˆÛŒØ³ ÙˆÛŒÙ†Ø¯ÙˆØ² Ø§Ø¬Ø±Ø§ Ù†Ø´Ø¯.',
        'The Windows service could not start.',
      ),
      AppErrorKind.serviceUnavailable => pick(
        'Ø³Ø±ÙˆÛŒØ³ ÙˆÛŒÙ†Ø¯ÙˆØ² Ø¯Ø± Ø¯Ø³ØªØ±Ø³ Ù†ÛŒØ³Øª.',
        'The Windows service is unavailable.',
      ),
      AppErrorKind.nodeSelect => pick(
        'ØªØºÛŒÛŒØ± Ø³Ø±ÙˆØ± Ù†Ø§Ù…ÙˆÙÙ‚ Ø¨ÙˆØ¯.',
        'Could not switch servers.',
      ),
      AppErrorKind.reload => pick(
        'Ø³Ø±ÙˆØ±Ù‡Ø§ Ø¨Ù‡â€ŒØ±ÙˆØ² Ø´Ø¯Ù†Ø¯ Ø§Ù…Ø§ Ø§Ø¹Ù…Ø§Ù„ Ø¢Ù†â€ŒÙ‡Ø§ Ù†Ø§Ù…ÙˆÙÙ‚ Ø¨ÙˆØ¯.',
        'Servers were updated but could not be applied.',
      ),
      AppErrorKind.connection => pick(
        'Ø§ØªØµØ§Ù„ Ù†Ø§Ù…ÙˆÙÙ‚ Ø¨ÙˆØ¯.',
        'The connection failed.',
      ),
      AppErrorKind.unexpected => pick(
        'Ø®Ø·Ø§ÛŒ ØºÛŒØ±Ù…Ù†ØªØ¸Ø±Ù‡â€ŒØ§ÛŒ Ø±Ø® Ø¯Ø§Ø¯.',
        'An unexpected error occurred.',
      ),
    };
  }

  // ----------------------------------------------------------- formatting

  static const _faDigits = 'Û°Û±Û²Û³Û´ÛµÛ¶Û·Û¸Û¹';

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
    return isFa ? text.replaceAll('.', 'Ù«') : text;
  }

  String bytes(int value) {
    if (value <= 0) return isFa ? 'Û° B' : '0 B';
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
    final value = '$bytes/${isFa ? 'Ø«' : 's'}';
    return value;
  }

  String delay(int milliseconds) {
    if (milliseconds <= 0) return 'â€”';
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
          ? '${digits(diff.inMinutes)} Ø¯Ù‚ÛŒÙ‚Ù‡ Ù¾ÛŒØ´'
          : '${diff.inMinutes} min ago';
    }
    if (diff.inDays < 1) {
      return isFa
          ? '${digits(diff.inHours)} Ø³Ø§Ø¹Øª Ù¾ÛŒØ´'
          : '${diff.inHours} h ago';
    }
    return isFa ? '${digits(diff.inDays)} Ø±ÙˆØ² Ù¾ÛŒØ´' : '${diff.inDays} d ago';
  }
}
