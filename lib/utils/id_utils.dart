// ignore_for_file: constant_identifier_names, non_constant_identifier_names
import 'dart:convert' show ascii, base64, utf8;

import 'package:PiliPlus/utils/utils.dart';
import 'package:collection/collection.dart';
import 'package:crypto/crypto.dart' show md5;
import 'package:uuid/v4.dart';

abstract final class IdUtils {
  static const XOR_CODE = 23442827791579;
  static const MASK_CODE = 2251799813685247;
  static const MAX_AID = 1 << 51;
  static const BASE = 58;

  static const data =
      'FcwAPNKTMug3GV5Lj7EJnHpWsx4tb8haYeviqBz6rkCy12mUSDQX9RdoZf';
  static final invData = {for (final (i, c) in data.codeUnits.indexed) c: i};

  static final bvRegex = RegExp(r'bv1[0-9a-zA-Z]{9}', caseSensitive: false);
  static final bvRegexExact = RegExp(
    r'^bv1[0-9a-zA-Z]{9}$',
    caseSensitive: false,
  );
  static final avRegex = RegExp(r'av(\d+)', caseSensitive: false);
  static final avRegexExact = RegExp(r'^av(\d+)$', caseSensitive: false);
  static final digitOnlyRegExp = RegExp(r'^\d+$');

  /// av转bv
  static String av2bv(int aid) {
    final bytes = ['B', 'V', '1', '0', '0', '0', '0', '0', '0', '0', '0', '0'];
    int bvIndex = bytes.length - 1;
    int tmp = (MAX_AID | aid) ^ XOR_CODE;
    while (tmp > 0) {
      bytes[bvIndex--] = data[tmp % BASE];
      tmp ~/= BASE;
    }

    bytes
      ..swap(3, 9)
      ..swap(4, 7);

    return bytes.join();
  }

  /// bv转av
  static int bv2av(String bvid) {
    final bvidArr = bvid.codeUnits.sublist(3)
      ..swap(0, 6)
      ..swap(1, 4);

    final tmp = bvidArr.fold(0, (pre, char) => pre * BASE + invData[char]!);
    return (tmp & MASK_CODE) ^ XOR_CODE;
  }

  // 匹配
  static AvBvRes matchAvorBv({String? input}) {
    if (input == null || input.isEmpty) {
      return const (av: null, bv: null);
    }
    String? bvid = bvRegex.firstMatch(input)?.group(0);

    late String? aid = avRegex.firstMatch(input)?.group(1);

    if (bvid != null) {
      return (av: null, bv: bvid);
    } else if (aid != null) {
      return (av: int.parse(aid), bv: null);
    }
    return const (av: null, bv: null);
  }

  static String genBuvid3() {
    return '${const UuidV4().generate().toUpperCase()}${Utils.random.nextInt(100000).toString().padLeft(5, "0")}infoc';
  }

  static String genAuroraEid(int uid) {
    if (uid == 0) {
      return '';
    }
    final midByte = ascii.encode(uid.toString());
    const key = 'ad1va46a7lza';
    for (int i = 0; i < midByte.length; i++) {
      midByte[i] ^= key.codeUnitAt(i % key.length);
    }
    return base64.encode(midByte);
  }

  static String genHex(int length) {
    const hexChars = '0123456789abcdef';
    return String.fromCharCodes(
      Iterable.generate(
        length,
        (_) => hexChars.codeUnitAt(Utils.random.nextInt(16)),
      ),
    );
  }

  static String genSessionId() => genHex(8);

  /// 按官方客户端 `com.bilibili.lib.biliid.internal.fingerprint` 格式生成 64 位 fp_local：
  /// `md5(buvid + model + band)` (32 hex)
  /// + `yyyyMMddHHmmss` (14 digits)
  /// + 8 random bytes (16 hex)
  /// + 2-hex 校验和（前 62 位每 2 位按 16 进制解析求和 mod 256）
  static String genFpLocal(
    String buvid, {
    String model = '',
    String band = '',
    DateTime? now,
    List<int>? saltBytes,
  }) {
    final modelBandMd5 = md5
        .convert(utf8.encode('$buvid$model$band'))
        .toString();

    final t = now ?? DateTime.now();

    final ts =
        '${t.year.toString().padLeft(4, '0')}'
        '${t.month.toString().padLeft(2, '0')}'
        '${t.day.toString().padLeft(2, '0')}'
        '${t.hour.toString().padLeft(2, '0')}'
        '${t.minute.toString().padLeft(2, '0')}'
        '${t.second.toString().padLeft(2, '0')}';

    final salt =
        saltBytes ?? List<int>.generate(8, (_) => Utils.random.nextInt(256));

    final saltHex = StringBuffer();
    for (final b in salt) {
      saltHex.write((b & 0xFF).toRadixString(16).padLeft(2, '0'));
    }
    final entity = '$modelBandMd5$ts$saltHex';
    return '$entity${_calcFpVeriCode(entity)}';
  }

  static String _calcFpVeriCode(String fpEntity) {
    final limit = fpEntity.length < 62 ? fpEntity.length : 62;
    var sum = 0;
    for (var i = 0; i + 1 < limit; i += 2) {
      sum += int.parse(fpEntity.substring(i, i + 2), radix: 16);
    }
    return (sum % 256).toRadixString(16).padLeft(2, '0');
  }

  // https://github.com/SocialSisterYi/bilibili-API-collect/blob/master/grpc_api/readme.md#x-bili-trace-id-生成算法
  static String genTraceId() {
    final ts = (DateTime.now().millisecondsSinceEpoch ~/ 1000) >> 8;

    final trace =
        '${genHex(24)}'
        '${(ts & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}'
        '${genHex(2)}';

    return '$trace:${trace.substring(16, 32)}:0:0';
  }
}

typedef AvBvRes = ({int? av, String? bv});

extension AvBvExt on AvBvRes {
  bool get isNotEmpty => this != const (av: null, bv: null);
}
