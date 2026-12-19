import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

const int partialApkHashByteCount = 1025;

String partialApkHash(List<int> bytes) {
  final encoded = utf8.encode(jsonEncode([bytes]));
  return sha256.convert(encoded).toString().substring(0, 8);
}

Future<Uint8List> readStreamPrefix(
  Stream<List<int>> stream,
  int maxBytes,
) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in stream) {
    final remaining = maxBytes - builder.length;
    if (remaining <= 0) break;
    if (chunk.length <= remaining) {
      builder.add(chunk);
    } else {
      builder.add(chunk.sublist(0, remaining));
      break;
    }
  }
  return builder.takeBytes();
}

String etagHash(String etag) {
  return sha256.convert(utf8.encode(etag)).toString().substring(0, 12);
}
