import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../data/app_enums.dart';
import '../../../data/stack.dart' as model;
import '../../../services/app_haptics.dart';
import '../../../state/state.dart';
import '../../../widgets/avatar_sheet.dart';
import '../../../widgets/stack_actions.dart';
import '../../../widgets/stack_card.dart' show StackCard, StackCardPosition;
import '../../edit_stack_screens.dart';
import '../../settings/reorder_stacks_screen.dart';
import '../../settings/stacks_settings_actions.dart';
import '../../stack_detail/stack_detail_screen.dart';

class HomeStackSliver extends StatelessWidget {
  const HomeStackSliver({
    super.key,
    required this.stacks,
    required this.currency,
    required this.btcDisplayMode,
    this.totalCard,
  });

  final List<model.Stack> stacks;
  final Currency currency;
  final BtcDisplayMode btcDisplayMode;
  // When non-null, the portfolio total renders as the first row of the same
  // group as the stack cards, sharing its divider and corner rounding.
  final Widget? totalCard;

  @override
  Widget build(BuildContext context) {
    final hasTotal = totalCard != null;

    final totalOffset = hasTotal ? 1 : 0;
    return SliverList(
      delegate: SliverChildBuilderDelegate(
        (context, index) {
          if (hasTotal && index == 0) {
            return _GroupedCardRow(
              key: const ValueKey<HomeWidget>(HomeWidget.stacks),
              card: totalCard!,
              position: stacks.isEmpty
                  ? StackCardPosition.only
                  : StackCardPosition.first,
              isLast: stacks.isEmpty,
            );
          }
          final stackIndex = index - totalOffset;
          return _StackCardRow(
            key: ValueKey(stacks[stackIndex].id),
            stack: stacks[stackIndex],
            currency: currency,
            btcDisplayMode: btcDisplayMode,
            isFirst: stackIndex == 0 && !hasTotal,
            isLast: stackIndex == stacks.length - 1,
            canReorder: stacks.length > 1,
          );
        },
        childCount: stacks.length + totalOffset,
        findChildIndexCallback: (key) {
          if (key == const ValueKey<HomeWidget>(HomeWidget.stacks)) {
            return hasTotal ? 0 : null;
          }
          if (key is! ValueKey<String>) return null;
          final index = stacks.indexWhere((stack) => stack.id == key.value);
          return index < 0 ? null : index + totalOffset;
        },
      ),
    );
  }
}

class _StackCardRow extends StatefulWidget {
  const _StackCardRow({
    super.key,
    required this.stack,
    required this.currency,
    required this.btcDisplayMode,
    required this.isFirst,
    required this.isLast,
    required this.canReorder,
  });

  final model.Stack stack;
  final Currency currency;
  final BtcDisplayMode btcDisplayMode;
  final bool isFirst;
  final bool isLast;
  // Reordering is meaningless with a single stack, so the long-press gesture
  // that opens the reorder screen is suppressed unless there are >= 2 stacks.
  final bool canReorder;

  @override
  State<_StackCardRow> createState() => _StackCardRowState();
}

class _StackCardRowState extends State<_StackCardRow> {
  Future<void> _showAvatarSheet(BuildContext iconContext) {
    final app = iconContext.read<AppStateNotifier>();
    final stackId = widget.stack.id;
    return showAvatarSheet(
      iconContext,
      title: widget.stack.name,
      currentImageData: widget.stack.imageData,
      currentColorKey: widget.stack.colorKey,
      onColorSet: (key) => app.updateStack(
        stackId,
        (s) => key == null
            ? s.copyWith(clearColor: true)
            : s.copyWith(colorKey: key),
      ),
      onImageSet: (base64) =>
          app.updateStack(stackId, (s) => s.copyWith(imageData: base64)),
      onImageCleared: () =>
          app.updateStack(stackId, (s) => s.copyWith(clearImage: true)),
    );
  }

  Future<void> _showActionsSheet() async {
    final action = await showStackActionsSheet(
      context,
      widget.stack.name,
      canReorder: widget.canReorder,
    );
    if (!mounted || action == null) return;
    switch (action) {
      case StackAction.edit:
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => EditStackAmountScreen(stackId: widget.stack.id),
          ),
        );
      case StackAction.rename:
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => EditStackNameScreen(stackId: widget.stack.id),
          ),
        );
      case StackAction.changeAvatar:
        if (!mounted) return;
        await _showAvatarSheet(context);
      case StackAction.reorder:
        if (!mounted) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute<void>(builder: (_) => const ReorderStacksScreen()),
        );
      case StackAction.delete:
        if (!mounted) return;
        final confirm = await showDeleteStackDialog(context);
        if (!mounted) return;
        if (confirm == true) {
          final app = context.read<AppStateNotifier>();
          final wasLast = app.stacks.length == 1;
          app.removeStack(widget.stack.id);
          if (wasLast && mounted) {
            await StacksSettingsActions.disableLockForEmptyStacks(context, app);
          }
        }
    }
  }

  StackCardPosition get _position {
    if (widget.isFirst && widget.isLast) return StackCardPosition.only;
    if (widget.isFirst) return StackCardPosition.first;
    if (widget.isLast) return StackCardPosition.last;
    return StackCardPosition.middle;
  }

  @override
  Widget build(BuildContext context) {
    final card = StackCard(
      name: widget.stack.name,
      sats: widget.stack.sats,
      currency: widget.currency,
      useLiveRate: true,
      btcDisplayMode: widget.btcDisplayMode,
      isHidden: widget.stack.isHidden,
      imageData: widget.stack.imageData,
      colorKey: widget.stack.colorKey,
      position: _position,
      onTap: () {
        AppHaptics.light();
        Navigator.of(context).push<void>(
          MaterialPageRoute<void>(
            builder: (_) => StackDetailScreen(stackId: widget.stack.id),
          ),
        );
      },
      onLongPress: () {
        AppHaptics.medium();
        _showActionsSheet();
      },
      onAvatarTap: () {
        AppHaptics.light();
        _showAvatarSheet(context);
      },
    );
    return _GroupedCardRow(
      card: card,
      position: _position,
      isLast: widget.isLast,
    );
  }
}

/// One row of the stacks group: a stack card plus the hairline divider drawn
/// below it (omitted on the last row, which has a rounded bottom edge instead).
/// Shared by stack cards and the trailing portfolio-total card so both render
/// identically inside the same group.
class _GroupedCardRow extends StatelessWidget {
  const _GroupedCardRow({
    super.key,
    required this.card,
    required this.position,
    required this.isLast,
  });

  final Widget card;
  final StackCardPosition position;
  final bool isLast;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(color: cs.surfaceContainerLow),
          child: card,
        ),
        if (!isLast) Divider(height: 1, thickness: 1, color: cs.outlineVariant),
      ],
    );
  }
}
