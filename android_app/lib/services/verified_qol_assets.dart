import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

// DS_ANDROID_035_VERIFIED_ASSETS: run via compute, return only a bounded
// verified text subset. Never trust mtime/size in place of hashing. No persisted
// verification cache. Legacy unhashed bundles retain existence-only checks.
const verifiedAssetCacheLimit = 512 * 1024;
const verifiedAssetItemLimit = 128 * 1024;

Future<Map<String, String>> verifyQolAssetFiles(Map<String, dynamic> input) async {
  final files = Map<String, String>.from(input['files'] as Map);
  final hashes = Map<String, dynamic>.from(input['hashes'] as Map);
  final verify = input['verify'] == true;
  final priority = List<String>.from(input['cachePriority'] as List)
      .where(files.containsKey).toSet();
  final cache = <String, String>{};
  var retained = 0;
  final ordered = <String>{...priority, ...files.keys};
  for (final relative in ordered) {
    final file = File(files[relative]!);
    if (!await file.exists()) throw const FileSystemException('QoL asset missing');
    if (!verify) continue;
    final expected = hashes[relative]?.toString() ?? '';
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(expected)) {
      throw const FormatException('QoL asset hash missing');
    }
    // Small candidates only. For other files, stream the digest instead of
    // constructing large byte arrays. This is a single worker for all files.
    final cacheCandidate = priority.contains(relative) &&
        retained < verifiedAssetCacheLimit &&
        await file.length() <= verifiedAssetItemLimit;
    final Digest digest;
    String? text;
    if (cacheCandidate) {
      final bytes = await file.readAsBytes();
      digest = sha256.convert(bytes);
      if (bytes.length <= verifiedAssetItemLimit) {
        try { text = utf8.decode(bytes); } on FormatException { text = null; }
      }
    } else {
      digest = await sha256.bind(file.openRead()).first;
    }
    if (digest.toString() != expected) {
      throw const FormatException('QoL asset hash mismatch');
    }
    if (text != null) {
      // Conservative UTF-16 accounting plus a small per-entry overhead.
      final cost = text.length * 2 + relative.length * 2 + 128;
      if (retained + cost <= verifiedAssetCacheLimit) {
        cache[relative] = text;
        retained += cost;
      }
    }
  }
  return cache;
}
