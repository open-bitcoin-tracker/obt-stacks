import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../l10n/generated/app_localizations.dart';
import '../../../services/app_haptics.dart';
import '../../../services/platform_device.dart';
import '../../../state/state.dart';
import '../../../theme/theme.dart';
import '../../../widgets/circular_icon_button.dart';

/// Offers a newer APK above the stacks. Takes no space when there is nothing to
/// offer, or where no [ApkUpdateController] is provided (store builds).
class ApkUpdateBanner extends StatelessWidget {
  const ApkUpdateBanner({super.key});

  @override
  Widget build(BuildContext context) {
    final updates = context.watch<ApkUpdateController?>();
    final release = updates?.available;
    if (updates == null || release == null || !updates.shouldShowBanner) {
      return const SizedBox.shrink();
    }
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppSpacing.md,
        AppSpacing.md,
        AppSpacing.md,
        0,
      ),
      child: Material(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppSpacing.radius),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpacing.md,
            AppSpacing.xs,
            AppSpacing.xs,
            AppSpacing.xs,
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  l10n.updateAvailable(release.version),
                  style: AppTypography.body.copyWith(
                    fontSize: 15,
                    color: cs.onSurface,
                  ),
                ),
              ),
              TextButton(
                onPressed: () {
                  AppHaptics.light();
                  updates.dismissBanner();
                  PlatformDevice.openExternalUrl(release.url);
                },
                style: TextButton.styleFrom(
                  foregroundColor: context.palette.bitcoinOrangeInk,
                  textStyle: AppTypography.body.copyWith(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: Text(l10n.updateDownload),
              ),
              CircularIconButton(
                icon: const Icon(Icons.close),
                iconSize: 20,
                tooltip: l10n.updateDismiss,
                onTap: updates.dismissBanner,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
