import 'dart:convert';
import 'dart:typed_data';

const int _xmlChunkType = 0x0003;
const int _stringPoolChunkType = 0x0001;
const int _startElementChunkType = 0x0102;
const int _utf8StringPoolFlag = 0x100;
const int _noIndex = 0xffffffff;
const int _typeReference = 0x01;
const int _typeDynamicReference = 0x07;
const int _typeString = 0x03;
const int _typeIntDec = 0x10;
const int _typeIntHex = 0x11;
const String _androidNamespace = 'http://schemas.android.com/apk/res/android';

class BinaryXmlFormatException implements Exception {
  final String message;

  const BinaryXmlFormatException(this.message);

  @override
  String toString() => 'BinaryXmlFormatException: $message';
}

class AndroidManifestInfo {
  final String? packageName;
  final int? versionCode;
  final int? versionCodeMajor;
  final String? versionName;
  final bool versionNameIsReference;

  const AndroidManifestInfo({
    this.packageName,
    this.versionCode,
    this.versionCodeMajor,
    this.versionName,
    this.versionNameIsReference = false,
  });
}

AndroidManifestInfo parseAndroidManifest(Uint8List bytes) {
  for (final element in _startElements(bytes)) {
    return _parseManifestStartElement(element);
  }
  throw const BinaryXmlFormatException('manifest start element not found');
}

int? parseMinSdkVersion(Uint8List bytes) {
  for (final element in _startElements(bytes)) {
    if (_elementName(element) != 'uses-sdk') continue;
    for (final attribute in _attributes(element)) {
      if (attribute.isAndroid && attribute.name == 'minSdkVersion') {
        return _attributeInt(
          element.strings,
          attribute.rawValueIndex,
          attribute.dataType,
          attribute.valueData,
        );
      }
    }
  }
  return null;
}

typedef _StartElement = ({
  ByteData data,
  List<String> strings,
  int offset,
  int headerSize,
  int size,
});

typedef _Attribute = ({
  String name,
  String? namespace,
  bool isAndroid,
  int rawValueIndex,
  int dataType,
  int valueData,
});

Iterable<_StartElement> _startElements(Uint8List bytes) sync* {
  if (bytes.length < 8) {
    throw const BinaryXmlFormatException('manifest is too short');
  }
  final data = ByteData.sublistView(bytes);
  final outerType = data.getUint16(0, Endian.little);
  final outerHeaderSize = data.getUint16(2, Endian.little);
  final outerSize = data.getUint32(4, Endian.little);
  if (outerType != _xmlChunkType || outerHeaderSize < 8) {
    throw const BinaryXmlFormatException('invalid XML chunk');
  }
  final end = outerSize <= bytes.length && outerSize >= outerHeaderSize
      ? outerSize
      : bytes.length;

  List<String>? strings;
  var offset = outerHeaderSize;
  while (offset + 8 <= end) {
    final type = data.getUint16(offset, Endian.little);
    final headerSize = data.getUint16(offset + 2, Endian.little);
    final size = data.getUint32(offset + 4, Endian.little);
    if (headerSize < 8 || size < headerSize || offset + size > end) {
      throw const BinaryXmlFormatException('invalid chunk bounds');
    }
    if (type == _stringPoolChunkType) {
      strings = _parseStringPool(data, bytes, offset, headerSize, size);
    } else if (type == _startElementChunkType) {
      if (strings == null) {
        throw const BinaryXmlFormatException(
          'start element before string pool',
        );
      }
      yield (
        data: data,
        strings: strings,
        offset: offset,
        headerSize: headerSize,
        size: size,
      );
    }
    offset += size;
  }
}

List<String> _parseStringPool(
  ByteData data,
  Uint8List bytes,
  int chunkOffset,
  int headerSize,
  int chunkSize,
) {
  if (chunkOffset + 28 > bytes.length) {
    throw const BinaryXmlFormatException('string pool is truncated');
  }
  final stringCount = data.getUint32(chunkOffset + 8, Endian.little);
  final flags = data.getUint32(chunkOffset + 16, Endian.little);
  final stringsStart = data.getUint32(chunkOffset + 20, Endian.little);
  if (stringCount > 100000 ||
      headerSize + stringCount * 4 > chunkSize ||
      stringsStart > chunkSize) {
    throw const BinaryXmlFormatException('invalid string pool');
  }
  final isUtf8 = flags & _utf8StringPoolFlag != 0;
  final offsetsStart = chunkOffset + headerSize;
  final stringsBase = chunkOffset + stringsStart;
  final chunkEnd = chunkOffset + chunkSize;
  final strings = <String>[];
  for (var i = 0; i < stringCount; i++) {
    final stringOffset = data.getUint32(offsetsStart + i * 4, Endian.little);
    var position = stringsBase + stringOffset;
    if (position >= chunkEnd) {
      throw const BinaryXmlFormatException('invalid string offset');
    }
    if (isUtf8) {
      final lengthResult = _readUtf8Length(bytes, position, chunkEnd);
      position = lengthResult.position;
      final valueEnd = position + lengthResult.length;
      if (valueEnd > chunkEnd) {
        throw const BinaryXmlFormatException('UTF-8 string is truncated');
      }
      strings.add(
        utf8.decode(bytes.sublist(position, valueEnd), allowMalformed: true),
      );
    } else {
      final lengthResult = _readUtf16Length(bytes, position, chunkEnd);
      position = lengthResult.position;
      final valueEnd = position + lengthResult.length * 2;
      if (valueEnd > chunkEnd) {
        throw const BinaryXmlFormatException('UTF-16 string is truncated');
      }
      final units = <int>[];
      for (var unitOffset = position; unitOffset < valueEnd; unitOffset += 2) {
        units.add(data.getUint16(unitOffset, Endian.little));
      }
      strings.add(String.fromCharCodes(units));
    }
  }
  return strings;
}

({int length, int position}) _readUtf8Length(
  Uint8List bytes,
  int position,
  int end,
) {
  if (position >= end) {
    throw const BinaryXmlFormatException('UTF-8 length is truncated');
  }
  var value = bytes[position++];
  if (value & 0x80 != 0) {
    if (position >= end) {
      throw const BinaryXmlFormatException('UTF-8 length is truncated');
    }
    value = ((value & 0x7f) << 8) | bytes[position++];
  }
  return (length: value, position: position);
}

({int length, int position}) _readUtf16Length(
  Uint8List bytes,
  int position,
  int end,
) {
  if (position + 2 > end) {
    throw const BinaryXmlFormatException('UTF-16 length is truncated');
  }
  final data = ByteData.sublistView(bytes);
  var value = data.getUint16(position, Endian.little);
  position += 2;
  if (value & 0x8000 != 0) {
    if (position + 2 > end) {
      throw const BinaryXmlFormatException('UTF-16 length is truncated');
    }
    value = ((value & 0x7fff) << 16) | data.getUint16(position, Endian.little);
    position += 2;
  }
  return (length: value, position: position);
}

String? _elementName(_StartElement element) {
  final extensionOffset = element.offset + element.headerSize;
  if (extensionOffset + 20 > element.offset + element.size) {
    throw const BinaryXmlFormatException('start element is truncated');
  }
  final nameIndex = element.data.getUint32(extensionOffset + 4, Endian.little);
  return nameIndex < element.strings.length ? element.strings[nameIndex] : null;
}

Iterable<_Attribute> _attributes(_StartElement element) sync* {
  final (:data, :strings, :offset, :headerSize, :size) = element;
  final extensionOffset = offset + headerSize;
  final attributeStart = data.getUint16(extensionOffset + 8, Endian.little);
  final attributeSize = data.getUint16(extensionOffset + 10, Endian.little);
  final attributeCount = data.getUint16(extensionOffset + 12, Endian.little);
  if (attributeStart < 20 || attributeSize < 20 || attributeCount > 10000) {
    throw const BinaryXmlFormatException('invalid attributes');
  }
  final attributeBase = extensionOffset + attributeStart;
  final elementEnd = offset + size;

  for (var i = 0; i < attributeCount; i++) {
    final attributeOffset = attributeBase + i * attributeSize;
    if (attributeOffset + 20 > elementEnd) {
      throw const BinaryXmlFormatException('attribute is truncated');
    }
    final namespaceIndex = data.getUint32(attributeOffset, Endian.little);
    final nameIndex = data.getUint32(attributeOffset + 4, Endian.little);
    if (nameIndex >= strings.length) continue;
    final namespace = namespaceIndex < strings.length
        ? strings[namespaceIndex]
        : null;
    yield (
      name: strings[nameIndex],
      namespace: namespace,
      isAndroid: namespace == _androidNamespace,
      rawValueIndex: data.getUint32(attributeOffset + 8, Endian.little),
      dataType: data.getUint8(attributeOffset + 15),
      valueData: data.getUint32(attributeOffset + 16, Endian.little),
    );
  }
}

AndroidManifestInfo _parseManifestStartElement(_StartElement element) {
  if (_elementName(element) != 'manifest') {
    throw const BinaryXmlFormatException('root element is not manifest');
  }
  final strings = element.strings;
  String? packageName;
  int? versionCode;
  int? versionCodeMajor;
  String? versionName;
  var versionNameIsReference = false;

  for (final attribute in _attributes(element)) {
    final (
      :name,
      :namespace,
      :isAndroid,
      :rawValueIndex,
      :dataType,
      :valueData,
    ) = attribute;
    if (namespace == null && name == 'package') {
      packageName = _attributeString(
        strings,
        rawValueIndex,
        dataType,
        valueData,
      );
    } else if (isAndroid && name == 'versionCode') {
      versionCode = _attributeInt(strings, rawValueIndex, dataType, valueData);
    } else if (isAndroid && name == 'versionCodeMajor') {
      versionCodeMajor = _attributeInt(
        strings,
        rawValueIndex,
        dataType,
        valueData,
      );
    } else if (isAndroid && name == 'versionName') {
      versionNameIsReference =
          dataType == _typeReference || dataType == _typeDynamicReference;
      if (!versionNameIsReference) {
        versionName = _attributeString(
          strings,
          rawValueIndex,
          dataType,
          valueData,
        );
      }
    }
  }

  final trimmedName = versionName?.trim();
  return AndroidManifestInfo(
    packageName: packageName?.trim(),
    versionCode: versionCode,
    versionCodeMajor: versionCodeMajor,
    versionName: trimmedName?.isNotEmpty == true ? trimmedName : null,
    versionNameIsReference: versionNameIsReference,
  );
}

String? _attributeString(
  List<String> strings,
  int rawValueIndex,
  int dataType,
  int valueData,
) {
  if (dataType == _typeString &&
      valueData < strings.length &&
      valueData != _noIndex) {
    return strings[valueData];
  }
  if (rawValueIndex != _noIndex && rawValueIndex < strings.length) {
    return strings[rawValueIndex];
  }
  return null;
}

int? _attributeInt(
  List<String> strings,
  int rawValueIndex,
  int dataType,
  int valueData,
) {
  if (dataType == _typeIntDec || dataType == _typeIntHex) {
    return valueData;
  }
  final text = _attributeString(strings, rawValueIndex, dataType, valueData);
  return text == null ? null : int.tryParse(text);
}
