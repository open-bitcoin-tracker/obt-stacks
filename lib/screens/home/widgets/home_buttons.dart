import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/app_enums.dart';
import '../../../l10n/generated/app_localizations.dart';
import '../../../services/app_haptics.dart';
import '../../../state/state.dart';
import '../../../theme/theme.dart';
import '../../../widgets/circular_icon_button.dart';
import '../../../widgets/menu_icon_square.dart';
import '../../../widgets/menu_item_row.dart';
import '../../about_screen.dart';
import '../../settings/settings_screen.dart';
import '../../settings/stacks_settings_actions.dart';

class HomeButton extends StatelessWidget {
  const HomeButton({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.height = 52,
  });

  final Widget icon;
  final String label;
  final VoidCallback? onTap;
  final double height;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: cs.surface,
        borderRadius: BorderRadius.circular(AppSpacing.radiusLarge),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppSpacing.radiusLarge),
        child: InkWell(
          onTap: onTap == null
              ? null
              : () {
                  AppHaptics.light();
                  onTap!();
                },
          child: Container(
            constraints: BoxConstraints(minHeight: height),
            padding: const EdgeInsets.symmetric(
              horizontal: AppSpacing.md,
              vertical: AppSpacing.xs,
            ),
            child: Row(
              children: [
                icon,
                const SizedBox(width: AppSpacing.xs),
                Flexible(
                  child: Text(
                    label,
                    style: AppTypography.body.copyWith(
                      fontSize: 16,
                      color: cs.onSurface.withValues(alpha: 0.85),
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Circular icon button that locks or unlocks the stacks. Sits to the right of
/// [AddStackIconButton] in the "Stacks" title row and shares its 36×36 surface
/// styling, so the lock and add affordances read as a matched pair.
class StackLockIconButton extends StatelessWidget {
  const StackLockIconButton({
    super.key,
    required this.locked,
    required this.onTap,
    required this.tooltip,
    this.enabled = true,
  });

  /// When true the stacks are locked and the button offers to unlock them;
  /// otherwise it offers to lock them.
  final bool locked;
  final VoidCallback onTap;
  final String tooltip;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    return CircularIconButton(
      icon: Icon(locked ? Icons.lock_open_outlined : Icons.lock_outline),
      iconSize: 18,
      tooltip: tooltip,
      enabled: enabled,
      onTap: onTap,
    );
  }
}

class AddStackIconButton extends StatelessWidget {
  const AddStackIconButton({super.key, required this.onTap});

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return CircularIconButton(icon: const Icon(Icons.add), onTap: onTap);
  }
}

enum _StacksMenuAction { reorder, lockStacks }

/// Overflow menu pinned beside the "Stacks" section title. Lets the user reorder
/// stacks, toggle the portfolio total, and jump to the stack-lock screen without
/// leaving the home screen. All actions delegate to [StacksSettingsActions] so
/// the encryption-sensitive auth-mode transitions stay in one place.
class StacksOverflowButton extends StatelessWidget {
  const StacksOverflowButton({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final (stackCount, encryptedAtRest, showPortfolio) = context
        .select<AppStateNotifier, (int, bool, bool)>(
          (a) => (a.stacks.length, a.stacksEncryptedAtRest, a.showPortfolio),
        );
    // Every entry is always listed so the menu's shape stays stable; each
    // per-stack action (portfolio total, reorder) is greyed out when it can't
    // run — too few stacks, or locked (the decrypted list is empty under lock).
    // Lock settings stays active in every case.
    final locked = context.select<StacksLockController, bool>(
      (l) => l.isLocked,
    );
    final canShowTotal = !locked && stackCount >= 2;
    final canReorder = !locked && stackCount > 1;

    final itemStyle = AppTypography.body.copyWith(
      fontSize: 16,
      fontWeight: FontWeight.w400,
      color: cs.onSurface,
    );
    final disabledItemStyle = itemStyle.copyWith(
      color: cs.onSurface.withValues(alpha: 0.38),
    );

    Widget row(
      IconData icon,
      String label, {
      Widget? trailing,
      bool enabled = true,
    }) {
      final fg = enabled
          ? cs.onSurfaceVariant
          : cs.onSurfaceVariant.withValues(alpha: 0.38);
      return MenuItemRow(
        icon: Icon(icon, size: 22, color: fg),
        label: label,
        style: itemStyle,
        disabledStyle: disabledItemStyle,
        trailing: trailing,
        enabled: enabled,
      );
    }

    // The "Display total" row carries a live switch. Its PopupMenuItem is
    // disabled so a tap never routes through onSelected (which would pop the
    // menu); instead a StatefulBuilder owns the switch state so toggling
    // animates in place and leaves the menu open. Each flip mirrors out to
    // app.setShowPortfolio so the home screen updates underneath.
    Widget portfolioToggleRow() => StatefulBuilder(
      builder: (ctx, setLocal) {
        final app = ctx.read<AppStateNotifier>();
        void flip() {
          AppHaptics.light();
          final next = !app.showPortfolio;
          app.setShowPortfolio(next);
          setLocal(() {});
        }

        // The PopupMenuItem is disabled (to swallow the tap), which dims its
        // subtree via a faded IconTheme/DefaultTextStyle. Re-assert full
        // strength here so the row reads as active, not greyed out.
        return IconTheme.merge(
          data: IconThemeData(color: cs.onSurfaceVariant, opacity: 1),
          child: DefaultTextStyle.merge(
            style: itemStyle,
            child: InkWell(
              onTap: flip,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    MenuIconSquare(
                      icon: Icon(
                        Icons.calculate_outlined,
                        size: 22,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      showPortfolio
                          ? l10n.settingsPortfolioTotalHide
                          : l10n.settingsPortfolioTotal,
                      style: itemStyle,
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    // Wrap in a tight 36×36 box so the button's default tap-target padding
    // (which pads an IconButton out toward a 48px minimum) is clamped to the
    // visible circle — matching AddStackIconButton so the gap to its left reads
    // identically to the gap on the add button's other side.
    return SizedBox(
      width: 36,
      height: 36,
      child: PopupMenuButton<_StacksMenuAction>(
        onOpened: AppHaptics.light,
        onSelected: (action) => _handleAction(context, action),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 48),
        popUpAnimationStyle: const AnimationStyle(
          duration: Duration(milliseconds: 120),
        ),
        offset: const Offset(0, 52),
        color: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusLarge),
        ),
        icon: const Icon(Icons.more_vert),
        iconSize: 22,
        style: IconButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: cs.onSurfaceVariant,
          elevation: 0,
          fixedSize: const Size(36, 36),
          minimumSize: const Size(36, 36),
          maximumSize: const Size(36, 36),
          shape: const CircleBorder(),
          padding: EdgeInsets.zero,
        ),
        itemBuilder: (ctx) => [
          PopupMenuItem(
            value: _StacksMenuAction.lockStacks,
            child: row(
              Icons.lock_outline,
              encryptedAtRest
                  ? l10n.settingsLockStacksTitle
                  : l10n.overflowBlockStacks,
            ),
          ),
          // Display total and Reorder are always listed so the menu's shape is
          // stable. Each is live only when its action applies (enough stacks,
          // unlocked); otherwise it's a static greyed row — the toggle's live
          // switch becomes a dead one, and reorder loses its tap value.
          if (canShowTotal)
            PopupMenuItem(
              // Disabled so a tap doesn't route through onSelected and pop the
              // menu — the embedded switch handles its own taps and keeps the
              // menu open.
              enabled: false,
              padding: EdgeInsets.zero,
              child: portfolioToggleRow(),
            )
          else
            PopupMenuItem(
              enabled: false,
              child: row(
                Icons.calculate_outlined,
                l10n.settingsPortfolioTotal,
                enabled: false,
              ),
            ),
          if (canReorder)
            PopupMenuItem(
              value: _StacksMenuAction.reorder,
              child: row(Icons.reorder, l10n.settingsReorderStacks),
            )
          else
            PopupMenuItem(
              enabled: false,
              child: row(
                Icons.reorder,
                l10n.settingsReorderStacks,
                enabled: false,
              ),
            ),
        ],
      ),
    );
  }

  void _handleAction(BuildContext context, _StacksMenuAction action) {
    switch (action) {
      case _StacksMenuAction.reorder:
        StacksSettingsActions.openReorder(context);
      case _StacksMenuAction.lockStacks:
        StacksSettingsActions.openLockSettings(context);
    }
  }
}

enum _OverflowAction {
  converter,
  language,
  currency,
  theme,
  bitcoinUnit,
  about,
}

class OverflowButton extends StatefulWidget {
  const OverflowButton({super.key, this.onOpenConverter});

  final VoidCallback? onOpenConverter;

  @override
  State<OverflowButton> createState() => _OverflowButtonState();
}

class _OverflowButtonState extends State<OverflowButton> {
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final l10n = AppLocalizations.of(context);
    final itemStyle = AppTypography.body.copyWith(
      fontSize: 16,
      fontWeight: FontWeight.w400,
      color: cs.onSurface,
    );

    Widget bitcoinUnitToggleRow() => StatefulBuilder(
      builder: (ctx, setLocal) {
        final app = ctx.read<AppStateNotifier>();
        final mode = app.btcDisplayMode;

        void toggle() {
          AppHaptics.light();
          final next = mode == BtcDisplayMode.sats
              ? BtcDisplayMode.btc
              : BtcDisplayMode.sats;
          app.setBitcoinDisplayMode(next);
          setLocal(() {});
        }

        Color unitColor(BtcDisplayMode unit) =>
            mode == unit ? cs.onSurface : cs.onSurfaceVariant;

        return IconTheme.merge(
          data: IconThemeData(color: cs.onSurfaceVariant, opacity: 1),
          child: DefaultTextStyle.merge(
            style: itemStyle,
            child: InkWell(
              onTap: toggle,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    MenuIconSquare(
                      icon: Icon(
                        Icons.currency_bitcoin,
                        size: 22,
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(
                      l10n.bitcoinDisplayModeBtc,
                      style: itemStyle.copyWith(
                        color: unitColor(BtcDisplayMode.btc),
                        fontWeight: mode == BtcDisplayMode.btc
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                    Text(' / ', style: itemStyle),
                    Text(
                      l10n.bitcoinDisplayModeSats,
                      style: itemStyle.copyWith(
                        color: unitColor(BtcDisplayMode.sats),
                        fontWeight: mode == BtcDisplayMode.sats
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );

    return SizedBox(
      width: 36,
      height: 36,
      child: PopupMenuButton<_OverflowAction>(
        onOpened: AppHaptics.light,
        onSelected: (action) => _handleAction(context, action),
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 48),
        popUpAnimationStyle: const AnimationStyle(
          duration: Duration(milliseconds: 120),
        ),
        offset: const Offset(0, 56),
        color: cs.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppSpacing.radiusLarge),
        ),
        icon: const Icon(Icons.more_vert),
        iconSize: 22,
        style: IconButton.styleFrom(
          backgroundColor: Colors.transparent,
          foregroundColor: cs.onSurfaceVariant,
          elevation: 0,
          fixedSize: const Size(36, 36),
          minimumSize: const Size(36, 36),
          maximumSize: const Size(36, 36),
          shape: const CircleBorder(),
          padding: EdgeInsets.zero,
        ),
        itemBuilder: (ctx) => [
          if (widget.onOpenConverter != null)
            PopupMenuItem(
              value: _OverflowAction.converter,
              child: MenuItemRow(
                icon: Transform.flip(
                  flipX: true,
                  child: Icon(
                    Icons.swap_vert,
                    size: 22,
                    color: cs.onSurfaceVariant,
                  ),
                ),
                label: l10n.homeConverter,
                style: itemStyle,
              ),
            ),
          PopupMenuItem(
            value: _OverflowAction.theme,
            child: MenuItemRow(
              icon: Icon(
                Icons.palette_outlined,
                size: 22,
                color: cs.onSurfaceVariant,
              ),
              label: l10n.settingsThemeLabel,
              style: itemStyle,
            ),
          ),
          PopupMenuItem(
            value: _OverflowAction.currency,
            child: MenuItemRow(
              // The attach_money glyph carries extra right bearing in the font
              // box, so geometric centering leaves it sitting left of center.
              // Nudge it right a hair to optically center it.
              icon: Transform.translate(
                offset: const Offset(1, 0),
                child: Icon(
                  Icons.attach_money,
                  size: 22,
                  color: cs.onSurfaceVariant,
                ),
              ),
              label: l10n.settingsCurrencies,
              style: itemStyle,
            ),
          ),
          PopupMenuItem(
            enabled: false,
            padding: EdgeInsets.zero,
            child: bitcoinUnitToggleRow(),
          ),
          PopupMenuItem(
            value: _OverflowAction.language,
            child: MenuItemRow(
              icon: Icon(Icons.language, size: 22, color: cs.onSurfaceVariant),
              label: l10n.settingsLanguageLabel,
              style: itemStyle,
            ),
          ),
          PopupMenuItem(
            value: _OverflowAction.about,
            child: MenuItemRow(
              icon: Icon(
                Icons.info_outline,
                size: 22,
                color: cs.onSurfaceVariant,
              ),
              label: l10n.settingsAbout,
              style: itemStyle,
              trailing: ctx.read<ApkUpdateController?>()?.available == null
                  ? null
                  : Text(
                      l10n.updateBadge,
                      style: itemStyle.copyWith(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: context.palette.bitcoinOrangeInk,
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _handleAction(
    BuildContext context,
    _OverflowAction action,
  ) async {
    switch (action) {
      case _OverflowAction.converter:
        widget.onOpenConverter?.call();
      case _OverflowAction.language:
        final app = context.read<AppStateNotifier>();
        final picked = await _showLanguagePicker(context, app.language);
        if (picked != null && context.mounted) app.setLanguage(picked);
      case _OverflowAction.currency:
        final app = context.read<AppStateNotifier>();
        final picked = await Navigator.of(context).push<List<Currency>>(
          MaterialPageRoute(
            builder: (_) =>
                CurrencyPickerScreen(initial: app.selectedCurrencies),
          ),
        );
        if (picked != null && context.mounted) {
          context.read<AppStateNotifier>().setSelectedCurrencies(picked);
        }
      case _OverflowAction.theme:
        if (context.mounted) {
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(
              builder: (_) => const ThemeSettingsScreen(),
            ),
          );
        }
      case _OverflowAction.about:
        if (context.mounted) {
          Navigator.of(context).push<void>(
            MaterialPageRoute<void>(builder: (_) => const AboutScreen()),
          );
        }
      case _OverflowAction.bitcoinUnit:
        break;
    }
  }
}

String _languageOptionLabel(BuildContext context, LanguagePref pref) {
  switch (pref) {
    case LanguagePref.system:
      return AppLocalizations.of(context).languageOptionSystem;
    case LanguagePref.enGB:
      return 'English';
    case LanguagePref.esES:
      return 'Español';
    case LanguagePref.ptBR:
      return 'Português';
    case LanguagePref.ruRU:
      return 'Русский';
    case LanguagePref.trTR:
      return 'Türkçe';
    case LanguagePref.viVN:
      return 'Tiếng Việt';
    case LanguagePref.jaJP:
      return '日本語';
    case LanguagePref.frFR:
      return 'Français';
    case LanguagePref.deDE:
      return 'Deutsch';
    case LanguagePref.itIT:
      return 'Italiano';
  }
}

class _LanguagePrefRow extends StatelessWidget {
  const _LanguagePrefRow({
    super.key,
    required this.language,
    required this.selected,
    required this.onTap,
  });

  final LanguagePref language;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final p = context.palette;
    final radius = BorderRadius.circular(AppSpacing.radius);
    return Material(
      color: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () {
          AppHaptics.selection();
          onTap();
        },
        child: Padding(
          padding: AppSpacing.menuRowPadding,
          child: Row(
            children: [
              Container(
                width: 20,
                height: 20,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: selected ? p.bitcoinOrange : cs.outline,
                    width: 2,
                  ),
                  color: selected ? p.bitcoinOrange : Colors.transparent,
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Text(
                  _languageOptionLabel(context, language),
                  style: AppTypography.title.copyWith(
                    fontWeight: FontWeight.w400,
                    color: cs.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

List<LanguagePref> _sortedLanguageOptions(BuildContext context) {
  final rest =
      LanguagePref.values.where((l) => l != LanguagePref.system).toList()..sort(
        (a, b) => _languageOptionLabel(
          context,
          a,
        ).compareTo(_languageOptionLabel(context, b)),
      );
  return [LanguagePref.system, ...rest];
}

Future<LanguagePref?> _showLanguagePicker(
  BuildContext context,
  LanguagePref current,
) {
  return showDialog<LanguagePref>(
    context: context,
    barrierColor: appDialogBarrierColor(context),
    builder: (ctx) {
      final l10n = AppLocalizations.of(ctx);
      final options = _sortedLanguageOptions(ctx);
      return Dialog(
        elevation: 24,
        shadowColor: Colors.black,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                l10n.languagePickerTitle,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.5,
                ),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final entry in options.asMap().entries) ...[
                        if (entry.key > 0)
                          Divider(
                            height: 1,
                            thickness: 1,
                            color: Theme.of(ctx).colorScheme.outlineVariant,
                          ),
                        _LanguagePrefRow(
                          key: ValueKey('language-${entry.value.code}'),
                          language: entry.value,
                          selected: entry.value == current,
                          onTap: () => Navigator.of(ctx).pop(entry.value),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
