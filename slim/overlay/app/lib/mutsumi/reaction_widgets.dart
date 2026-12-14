import 'dart:async';

import 'package:flutter/material.dart';

import '../feel/feel.dart';
import '../ui/common/app_sheet.dart';
import 'mutsumi_reactions.dart';

class ReactionBar extends StatelessWidget {
  const ReactionBar(this.target, {super.key});
  final ReactionTarget target;
  static const choices = ['❤️', '👍', '😂', '🥺', '🫶', '💤', '🐾'];

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(kSheetGutter, 0, kSheetGutter, 10),
    child: Wrap(
      alignment: WrapAlignment.spaceEvenly,
      runSpacing: 4,
      children: [
        for (final emoji in choices)
          _ReactionButton(
            emoji: emoji,
            selected: target.items.any((r) => r.emoji == emoji && r.by == 'owner'),
            onTap: () {
              Navigator.of(context).pop();
              unawaited(target.toggle(emoji));
            },
          ),
      ],
    ),
  );
}

class ReactionPills extends StatelessWidget {
  const ReactionPills(this.target, {super.key, this.end = false});
  final ReactionTarget target;
  final bool end;

  @override
  Widget build(BuildContext context) {
    if (target.items.isEmpty) return const SizedBox.shrink();
    final groups = <String, Set<String>>{};
    for (final reaction in target.items) {
      (groups[reaction.emoji] ??= {}).add(reaction.by);
    }
    return Padding(
      padding: const EdgeInsets.only(top: 5),
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        alignment: end ? WrapAlignment.end : WrapAlignment.start,
        children: [
          for (final entry in groups.entries)
            _ReactionButton(
              emoji: entry.key,
              count: entry.value.length,
              selected: entry.value.contains('owner'),
              onTap: () => unawaited(target.toggle(entry.key)),
            ),
        ],
      ),
    );
  }
}

class _ReactionButton extends StatelessWidget {
  const _ReactionButton({required this.emoji, required this.selected, required this.onTap, this.count});
  final String emoji;
  final bool selected;
  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final quick = count == null;
    return Semantics(
      button: true,
      selected: selected,
      label: '${selected ? '取消表态' : '表态'} $emoji${quick ? '' : '，$count 人'}',
      excludeSemantics: true,
      onTap: _tap,
      child: Material(
        color: selected ? colors.primaryContainer : (quick ? Colors.transparent : colors.surfaceContainerHigh),
        shape: const StadiumBorder(),
        child: InkWell(
          customBorder: const StadiumBorder(),
          onTap: _tap,
          child: Container(
            constraints: BoxConstraints(minWidth: 40, minHeight: quick ? 44 : 32),
            padding: EdgeInsets.symmetric(horizontal: quick ? 6 : 10, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Flexible(
                  child: Text(
                    emoji,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: quick ? 21 : 16),
                  ),
                ),
                if (count != null) ...[
                  const SizedBox(width: 5),
                  Text(
                    '$count',
                    style: theme.textTheme.labelMedium?.copyWith(
                      color: selected ? colors.onPrimaryContainer : colors.onSurface,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _tap() {
    Feel.tap();
    onTap();
  }
}
