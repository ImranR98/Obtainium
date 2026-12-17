import 'dart:convert';

import 'package:crypto/crypto.dart';

String partialApkHash(List<List<int>> chunks) {
  final bytes = utf8.encode(jsonEncode(chunks));
  return sha256.convert(bytes).toString().substring(0, 8);
}

String etagHash(String etag) {
  return sha256.convert(utf8.encode(etag)).toString().substring(0, 12);
}
