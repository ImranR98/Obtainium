import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';

class FixtureFile {
  final String name;
  final List<int> bytes;
  final bool stored;

  const FixtureFile(this.name, this.bytes, {this.stored = false});
}

Uint8List buildZip(List<FixtureFile> files) {
  final archive = Archive();
  for (final file in files) {
    final entry = ArchiveFile(file.name, file.bytes.length, file.bytes);
    entry.compression = file.stored
        ? CompressionType.none
        : CompressionType.deflate;
    archive.addFile(entry);
  }
  return ZipEncoder().encodeBytes(archive);
}

Uint8List buildApk({
  String? versionName = '1.2.3',
  int? versionCode = 42,
  int? versionCodeMajor,
  String packageName = 'com.example.test',
  bool versionNameIsReference = false,
  bool utf8Strings = true,
  bool storedManifest = false,
  Object? minSdkVersion,
}) {
  final manifest = buildManifestXml(
    versionName: versionName,
    versionCode: versionCode,
    versionCodeMajor: versionCodeMajor,
    packageName: packageName,
    versionNameIsReference: versionNameIsReference,
    utf8Strings: utf8Strings,
    minSdkVersion: minSdkVersion,
  );
  return buildZip([
    FixtureFile('AndroidManifest.xml', manifest, stored: storedManifest),
    const FixtureFile('resources.arsc', [0, 0, 0, 0], stored: true),
  ]);
}

Uint8List buildManifestXml({
  String? versionName = '1.2.3',
  int? versionCode = 42,
  int? versionCodeMajor,
  String packageName = 'com.example.test',
  bool versionNameIsReference = false,
  bool utf8Strings = true,
  Object? minSdkVersion,
}) {
  const androidNamespace = 'http://schemas.android.com/apk/res/android';
  final strings = <String>[
    'manifest',
    'versionCode',
    'versionName',
    'versionCodeMajor',
    'package',
    androidNamespace,
    packageName,
    ?versionName,
    if (minSdkVersion != null) ...['uses-sdk', 'minSdkVersion'],
    if (minSdkVersion is String) minSdkVersion,
  ];
  final uniqueStrings = <String>[];
  for (final value in strings) {
    if (!uniqueStrings.contains(value)) uniqueStrings.add(value);
  }
  int stringIndex(String value) => uniqueStrings.indexOf(value);

  final stringPool = _buildStringPool(uniqueStrings, utf8Strings);
  final attributes = <_Attribute>[
    if (versionCode != null)
      _Attribute(
        namespace: stringIndex(androidNamespace),
        name: stringIndex('versionCode'),
        dataType: 0x10,
        data: versionCode,
      ),
    if (versionCodeMajor != null)
      _Attribute(
        namespace: stringIndex(androidNamespace),
        name: stringIndex('versionCodeMajor'),
        dataType: 0x10,
        data: versionCodeMajor,
      ),
    if (versionName != null)
      _Attribute(
        namespace: stringIndex(androidNamespace),
        name: stringIndex('versionName'),
        dataType: versionNameIsReference ? 0x01 : 0x03,
        data: versionNameIsReference ? 0x7f010000 : stringIndex(versionName),
      ),
    _Attribute(
      namespace: 0xffffffff,
      name: stringIndex('package'),
      dataType: 0x03,
      data: stringIndex(packageName),
    ),
  ];
  final startElement = _buildStartElement(
    namespace: 0xffffffff,
    name: stringIndex('manifest'),
    attributes: attributes,
  );
  final body = BytesBuilder(copy: false)
    ..add(stringPool)
    ..add(startElement);
  if (minSdkVersion != null) {
    body.add(
      _buildStartElement(
        namespace: 0xffffffff,
        name: stringIndex('uses-sdk'),
        attributes: [
          _Attribute(
            namespace: stringIndex(androidNamespace),
            name: stringIndex('minSdkVersion'),
            dataType: minSdkVersion is String ? 0x03 : 0x10,
            data: minSdkVersion is String
                ? stringIndex(minSdkVersion)
                : minSdkVersion as int,
          ),
        ],
      ),
    );
  }
  final bodyBytes = body.takeBytes();
  final output = BytesBuilder(copy: false)
    ..add(_u16(0x0003))
    ..add(_u16(8))
    ..add(_u32(bodyBytes.length + 8))
    ..add(bodyBytes);
  return output.takeBytes();
}

class _Attribute {
  final int namespace;
  final int name;
  final int dataType;
  final int data;

  const _Attribute({
    required this.namespace,
    required this.name,
    required this.dataType,
    required this.data,
  });
}

Uint8List _buildStringPool(List<String> strings, bool utf8) {
  final encoded = <Uint8List>[];
  for (final value in strings) {
    encoded.add(utf8 ? _encodeUtf8String(value) : _encodeUtf16String(value));
  }
  const headerSize = 28;
  final offsetsSize = strings.length * 4;
  var dataSize = 0;
  final offsets = <int>[];
  for (final bytes in encoded) {
    offsets.add(dataSize);
    dataSize += bytes.length;
  }
  final chunkSize = headerSize + offsetsSize + dataSize;
  final output = BytesBuilder(copy: false)
    ..add(_u16(0x0001))
    ..add(_u16(headerSize))
    ..add(_u32(chunkSize))
    ..add(_u32(strings.length))
    ..add(_u32(0))
    ..add(_u32(utf8 ? 0x100 : 0))
    ..add(_u32(headerSize + offsetsSize))
    ..add(_u32(0));
  for (final offset in offsets) {
    output.add(_u32(offset));
  }
  for (final bytes in encoded) {
    output.add(bytes);
  }
  return output.takeBytes();
}

Uint8List _encodeUtf8String(String value) {
  final bytes = utf8.encode(value);
  final length = bytes.length;
  final output = BytesBuilder(copy: false);
  if (length > 0x7f) {
    output.add([((length >> 8) & 0x7f) | 0x80, length & 0xff]);
  } else {
    output.add([length]);
  }
  output.add(bytes);
  output.add([0]);
  return output.takeBytes();
}

Uint8List _encodeUtf16String(String value) {
  final units = value.codeUnits;
  final output = BytesBuilder(copy: false);
  if (units.length > 0x7fff) {
    output.add(_u16(((units.length >> 16) & 0x7fff) | 0x8000));
    output.add(_u16(units.length & 0xffff));
  } else {
    output.add(_u16(units.length));
  }
  for (final unit in units) {
    output.add(_u16(unit));
  }
  output.add(_u16(0));
  return output.takeBytes();
}

Uint8List _buildStartElement({
  required int namespace,
  required int name,
  required List<_Attribute> attributes,
}) {
  const headerSize = 16;
  const extensionSize = 20;
  const attributeSize = 20;
  final size = headerSize + extensionSize + attributes.length * attributeSize;
  final output = BytesBuilder(copy: false)
    ..add(_u16(0x0102))
    ..add(_u16(headerSize))
    ..add(_u32(size))
    ..add(_u32(1))
    ..add(_u32(0xffffffff))
    ..add(_u32(namespace))
    ..add(_u32(name))
    ..add(_u16(extensionSize))
    ..add(_u16(attributeSize))
    ..add(_u16(attributes.length))
    ..add(_u16(0))
    ..add(_u16(0))
    ..add(_u16(0));
  for (final attribute in attributes) {
    output
      ..add(_u32(attribute.namespace))
      ..add(_u32(attribute.name))
      ..add(_u32(0xffffffff))
      ..add(_u16(8))
      ..add([0])
      ..add([attribute.dataType])
      ..add(_u32(attribute.data));
  }
  return output.takeBytes();
}

Uint8List _u16(int value) {
  final data = ByteData(2)..setUint16(0, value, Endian.little);
  return data.buffer.asUint8List();
}

Uint8List _u32(int value) {
  final data = ByteData(4)..setUint32(0, value, Endian.little);
  return data.buffer.asUint8List();
}
