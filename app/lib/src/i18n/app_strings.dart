import '../errors.dart';
import 'language.dart';

/// Every user-visible sentence in the app, in Persian and English.
class AppStrings {
  const AppStrings(this.language);

  final AppLanguage language;

  bool get isFa => language.isPersian;

  String pick(String fa, String en) => isFa ? fa : en;

  // --------------------------------------------------------------- branding

  static const appVersion = '0.3.0';

  String get appName => 'DOOM VPN';
  String get tagline => pick('VPN سریع و امن', 'Fast, secure VPN');
  String get menu => pick('منو', 'Menu');
  String get close => pick('بستن', 'Close');
  String get about => pick('درباره برنامه', 'About');
  String get version => pick('نسخه', 'Version');

  // --------------------------------------------------------------- language

  String get languageLabel => pick('زبان', 'Language');
  String get persian => pick('فارسی', 'Persian');
  String get english => pick('انگلیسی', 'English');

  // --------------------------------------------------------------- servers

  String get servers => pick('سرورها', 'Servers');
  String get allServers => pick('همه سرورها', 'All servers');
  String get automatic => pick('انتخاب خودکار', 'Automatic');
  String get automaticSubtitle =>
      pick('سریع‌ترین سرور بر اساس تاخیر', 'Lowest-latency server');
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
  String get loss => pick('افت', 'Loss');
  String get copySummary => pick('کپی خلاصه اتصال', 'Copy connection summary');
  String get copied => pick('خلاصه اتصال کپی شد', 'Connection summary copied');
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
