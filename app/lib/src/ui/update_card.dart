import 'package:flutter/material.dart';

import '../i18n/app_strings.dart';
import '../theme.dart';
import '../update/update_controller.dart';

/// Update status and actions, reused by settings and the update sheet.
class UpdateCard extends StatelessWidget {
  const UpdateCard({
    super.key,
    required this.updates,
    required this.strings,
  });

  final UpdateController updates;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final manifest = updates.manifest;
    final release = updates.release;
    final notes = manifest?.notes(strings.isFa) ?? '';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    strings.currentVersionLabel,
                    style: const TextStyle(fontSize: 11, color: AppColors.muted),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    updates.currentVersionLabel,
                    textDirection: TextDirection.ltr,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
            TextButton.icon(
              onPressed: updates.checking ? null : () => updates.check(),
              icon: updates.checking
                  ? const SizedBox(
                      width: 12,
                      height: 12,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh_rounded, size: 16),
              label: Text(
                updates.checking ? strings.checkingShort : strings.checkForUpdates,
                style: const TextStyle(fontSize: 11.5),
              ),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Row(
          children: [
            const Icon(Icons.system_update_alt_rounded, size: 16, color: AppColors.muted),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                strings.autoUpdateCheckHint,
                style: const TextStyle(fontSize: 10.5, color: AppColors.muted),
              ),
            ),
            Switch.adaptive(
              value: updates.autoCheck,
              onChanged: updates.setAutoCheck,
              activeTrackColor: AppColors.mint,
            ),
          ],
        ),
        const Divider(height: 18),
        if (updates.downloading)
          _Downloading(updates: updates, strings: strings)
        else if (updates.phase == UpdatePhase.installing)
          _Busy(
            title: strings.installingUpdate,
            subtitle: strings.updateReadyRestart,
          )
        else if (updates.updateAvailable && manifest != null && release != null)
          _Available(
            updates: updates,
            strings: strings,
            notes: notes,
            sizeBytes: release.size,
          )
        else if (updates.installerOpened || updates.phase == UpdatePhase.ready)
          _StatusRow(
            icon: Icons.download_done_rounded,
            color: AppColors.mintDeep,
            title: strings.readyToInstall,
            subtitle: strings.updateReadyRestart,
          )
        else if (updates.phase == UpdatePhase.error)
          _ErrorBox(
            message: _errorText(updates.errorCode, strings),
            detail: updates.errorDetail,
            strings: strings,
            onRetry: () => updates.check(),
          )
        else if (updates.phase == UpdatePhase.upToDate)
          _StatusRow(
            icon: Icons.verified_rounded,
            color: AppColors.mintDeep,
            title: strings.upToDate,
            subtitle: updates.lastCheckedAt == null
                ? null
                : '${strings.lastUpdateCheck}: ${strings.ago(updates.lastCheckedAt)}',
          )
        else
          _StatusRow(
            icon: Icons.cloud_outlined,
            color: AppColors.muted,
            title: updates.checking ? strings.checkingUpdates : strings.checkForUpdates,
            subtitle: updates.lastCheckedAt == null
                ? null
                : '${strings.lastUpdateCheck}: ${strings.ago(updates.lastCheckedAt)}',
          ),
        if (updates.errorCode != null &&
            updates.phase == UpdatePhase.available) ...[
          const SizedBox(height: 8),
          _ErrorBox(
            message: _errorText(updates.errorCode, strings),
            detail: updates.errorDetail,
            strings: strings,
            onRetry: updates.downloadAndInstall,
          ),
        ],
      ],
    );
  }

  static String _errorText(String? code, AppStrings strings) {
    return switch (code) {
      'incompatible' => strings.pick(
        'این بسته با نسخهٔ نصب‌شده سازگار نیست (اغلب به‌خاطر تفاوت کلید امضا). برنامه را حذف کنید و بستهٔ جدید را دستی از صفحهٔ انتشار نصب کنید؛ تنظیمات را قبلاً پشتیبان بگیرید.',
        'This package cannot install over the current app, usually because the signing key changed. Uninstall DOOM VPN, back up your settings first, then install the new package manually from the release page.',
      ),
      'install_permission' => strings.installPermission,
      'not_writable' => strings.notWritable,
      'missing_asset' => strings.updateUnavailableForDevice,
      'unsupported_platform' => strings.unsupportedUpdate,
      'checksum_mismatch' || 'size_mismatch' => strings.pick(
        'فایل دانلودشده معتبر نیست و پاک شد.',
        'The downloaded file failed verification and was removed.',
      ),
      'invalid_manifest' || 'invalid_url' => strings.pick(
        'فید بروزرسانی معتبر نیست.',
        'The update feed is invalid.',
      ),
      'network' || 'timeout' => strings.pick(
        'اتصال به سرور بروزرسانی برقرار نشد.',
        'Could not reach the update server.',
      ),
      _ => strings.updateFailed,
    };
  }
}

class _Available extends StatelessWidget {
  const _Available({
    required this.updates,
    required this.strings,
    required this.notes,
    required this.sizeBytes,
  });

  final UpdateController updates;
  final AppStrings strings;
  final String notes;
  final int sizeBytes;

  @override
  Widget build(BuildContext context) {
    final manifest = updates.manifest!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: AppColors.softMint,
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(
                Icons.new_releases_rounded,
                size: 18,
                color: AppColors.mintDeep,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                strings.updateAvailableTitle(manifest.latest.toString()),
                style: const TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        if (notes.trim().isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            strings.updateNotesTitle,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: AppColors.muted,
            ),
          ),
          const SizedBox(height: 4),
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 150),
            child: SingleChildScrollView(
              child: Text(
                notes,
                style: const TextStyle(
                  fontSize: 11.5,
                  height: 1.7,
                  color: AppColors.ink,
                ),
              ),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Wrap(
          spacing: 14,
          runSpacing: 4,
          children: [
            Text(
              '${strings.updateSize}: ${strings.bytes(sizeBytes)}',
              style: const TextStyle(fontSize: 10.5, color: AppColors.muted),
            ),
            if (manifest.publishedAt != null)
              Text(
                '${strings.updatePublished}: ${strings.date(manifest.publishedAt!)}',
                style: const TextStyle(fontSize: 10.5, color: AppColors.muted),
              ),
          ],
        ),
        const SizedBox(height: 12),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: updates.downloadAndInstall,
            style: FilledButton.styleFrom(
              backgroundColor: AppColors.mintDeep,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 12),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            icon: const Icon(Icons.download_rounded, size: 18),
            label: Text(strings.downloadAndInstall),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          strings.updateReadyRestart,
          style: const TextStyle(fontSize: 10, color: AppColors.faint),
        ),
      ],
    );
  }
}

class _Downloading extends StatelessWidget {
  const _Downloading({required this.updates, required this.strings});

  final UpdateController updates;
  final AppStrings strings;

  @override
  Widget build(BuildContext context) {
    final received = updates.receivedBytes;
    final total = updates.totalBytes;
    final percent = (updates.progress * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                updates.phase == UpdatePhase.verifying
                    ? strings.verifyingUpdate
                    : strings.downloadingUpdate,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Text(
              '$percent%',
              textDirection: TextDirection.ltr,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.mintDeep,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: LinearProgressIndicator(
            value: updates.phase == UpdatePhase.verifying ? null : updates.progress,
            minHeight: 8,
            backgroundColor: AppColors.section,
            color: AppColors.mint,
          ),
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
              child: Text(
                '${strings.bytes(received)} / ${strings.bytes(total)}',
                textDirection: TextDirection.ltr,
                style: const TextStyle(fontSize: 10.5, color: AppColors.muted),
              ),
            ),
            TextButton(
              onPressed: updates.cancelDownload,
              child: Text(
                strings.cancelDownload,
                style: const TextStyle(fontSize: 11),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _Busy extends StatelessWidget {
  const _Busy({required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        const SizedBox(
          width: 16,
          height: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 12.5)),
              const SizedBox(height: 2),
              Text(
                subtitle,
                style: const TextStyle(fontSize: 10.5, color: AppColors.muted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _StatusRow extends StatelessWidget {
  const _StatusRow({
    required this.icon,
    required this.color,
    required this.title,
    this.subtitle,
  });

  final IconData icon;
  final Color color;
  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Icon(icon, size: 18, color: color),
        const SizedBox(width: 9),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (subtitle != null) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle!,
                  style: const TextStyle(fontSize: 10.5, color: AppColors.muted),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ErrorBox extends StatelessWidget {
  const _ErrorBox({
    required this.message,
    required this.detail,
    required this.strings,
    required this.onRetry,
  });

  final String message;
  final String? detail;
  final AppStrings strings;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: AppColors.dangerSoft,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded, size: 17, color: AppColors.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  message,
                  style: const TextStyle(fontSize: 11.5, color: AppColors.ink),
                ),
                if (detail != null && detail!.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    detail!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 9.5, color: AppColors.muted),
                  ),
                ],
              ],
            ),
          ),
          TextButton(
            onPressed: onRetry,
            child: Text(
              strings.retryUpdate,
              style: const TextStyle(fontSize: 10.5),
            ),
          ),
        ],
      ),
    );
  }
}

/// Bottom sheet used from the home banner.
Future<void> showUpdateSheet(
  BuildContext context,
  UpdateController updates,
  AppStrings strings,
) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(sheetContext).size.height * 0.85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(18, 0, 18, 22),
          child: UpdateCard(updates: updates, strings: strings),
        ),
      ),
    ),
  );
}
