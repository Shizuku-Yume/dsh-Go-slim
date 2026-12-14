import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../feel/feel.dart';
import '../ui/common/app_sheet.dart';
import '../ui/theme/app_icons.dart';
import '../ui/theme/theme.dart';
import 'mutsumi_stickers.dart';

Future<MutsumiSticker?> showMutsumiStickerSheet(BuildContext context) => showAppSheet<MutsumiSticker>(
  context,
  isScrollControlled: true,
  builder: (sheet) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SheetHeader('睦睦贴纸'),
          Padding(
            padding: const EdgeInsets.fromLTRB(kSheetGutter, 4, kSheetGutter, 20),
            child: Consumer(
              builder: (context, ref, _) => ref
                  .watch(mutsumiStickersProvider)
                  .when(
                    loading: () => const Center(child: CircularProgressIndicator()),
                    error: (error, _) => TextButton(
                      onPressed: () => ref.invalidate(mutsumiStickersProvider),
                      child: const Text('贴纸清单读取失败，点此重试'),
                    ),
                    data: (pack) => Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final sticker in pack.stickers)
                          InkWell(
                            customBorder: AppShape.card,
                            onTap: () {
                              Feel.tap();
                              Navigator.pop(sheet, sticker);
                            },
                            child: SizedBox(
                              width: 88,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Image.asset(
                                    sticker.asset,
                                    width: 76,
                                    height: 76,
                                    fit: BoxFit.contain,
                                    excludeFromSemantics: true,
                                    errorBuilder: (_, _, _) =>
                                        const SizedBox.square(dimension: 76, child: Icon(AppIcons.imageBroken)),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(vertical: 6),
                                    child: Text(sticker.label, style: Theme.of(context).textTheme.labelLarge),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
            ),
          ),
        ],
      ),
    ),
  ),
);
