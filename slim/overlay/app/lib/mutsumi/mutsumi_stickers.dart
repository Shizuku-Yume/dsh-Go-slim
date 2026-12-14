import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// The picker and Markdown share one bundled manifest. Neither learns file
/// names from the server, and a failed manifest never authorizes a network read.
final mutsumiStickersProvider = FutureProvider<MutsumiStickers>((_) => MutsumiStickers.load(), retry: (_, _) => null);

class MutsumiSticker {
  const MutsumiSticker._(this.id, this.label, this.file);
  final String id;
  final String label;
  final String file;

  String get asset => 'assets/mutsumi_stickers/$file';
  Future<Uint8List> bytes() async => Uint8List.sublistView(await rootBundle.load(asset));
}

class MutsumiStickers {
  MutsumiStickers._(this.stickers, this.knownFiles);

  final List<MutsumiSticker> stickers;
  final Set<String> knownFiles;

  static Future<MutsumiStickers> load() async {
    final text = await rootBundle.loadString('assets/mutsumi_stickers/manifest.json');
    final data = jsonDecode(text);
    if (data case {'pack': 'mutsumi', 'version': String _, 'stickers': List entries}) {
      final files = <String>{};
      final stickers = <MutsumiSticker>[];
      for (final entry in entries) {
        if (entry case {'id': String id, 'label': String label, 'file': String file}
            when RegExp(r'^[a-zA-Z0-9_-]+\.webp$').hasMatch(file) && files.add(file)) {
          stickers.add(MutsumiSticker._(id, label, file));
        } else {
          throw const FormatException('Invalid or duplicate Mutsumi sticker');
        }
      }
      if (stickers.isNotEmpty) return MutsumiStickers._(List.unmodifiable(stickers), Set.unmodifiable(files));
    }
    throw const FormatException('Invalid Mutsumi sticker manifest');
  }

  /// Root-relative or absolute HTTP(S) only. A candidate is not an asset
  /// until it matches [knownFiles], regardless of version, query or fragment.
  static String? candidate(String url) {
    if (!url.contains('/api/dsh-emoji/assets/mutsumi/')) return null;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.path.startsWith('/') || (uri.hasScheme && uri.scheme != 'http' && uri.scheme != 'https')) {
      return null;
    }
    try {
      return switch (uri.pathSegments) {
        ['api', 'dsh-emoji', 'assets', 'mutsumi', final file] => file,
        ['api', 'dsh-emoji', 'assets', 'mutsumi', final version, final file] when version.isNotEmpty => file,
        _ => null,
      };
    } on FormatException {
      // A malformed percent-encoded path is not a bundled sticker.
      return null;
    }
  }
}
