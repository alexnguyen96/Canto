import 'dart:convert';
import 'dart:typed_data';

/// Writes a Protocol Buffers message, as much of the format as Pocket Casts
/// speaks. Numbers go through arithmetic, not shifts, because shifts end at 32
/// bits in a browser.
class Pb {
  final _out = BytesBuilder();

  Uint8List get bytes => _out.toBytes();

  void _varint(int v) {
    if (v < 0) {
      var big = BigInt.from(v).toUnsigned(64);
      while (big >= BigInt.from(128)) {
        _out.addByte((big % BigInt.from(128)).toInt() + 128);
        big = big ~/ BigInt.from(128);
      }
      return _out.addByte(big.toInt());
    }
    while (v >= 128) {
      _out.addByte(v % 128 + 128);
      v = v ~/ 128;
    }
    _out.addByte(v);
  }

  void _tag(int field, int wire) => _varint(field * 8 + wire);

  void number(int field, int v) {
    if (v == 0) return;
    _tag(field, 0);
    _varint(v);
  }

  void flag(int field, bool v) => number(field, v ? 1 : 0);

  void _block(int field, List<int> data) {
    _tag(field, 2);
    _varint(data.length);
    _out.add(data);
  }

  void text(int field, String v) {
    if (v.isNotEmpty) _block(field, utf8.encode(v));
  }

  void message(int field, Pb m) => _block(field, m.bytes);

  /// A value in its own little message, so that 0 differs from nothing. A null
  /// is nothing.
  void value(int field, Object? v) {
    if (v == null) return;
    final box = Pb();
    switch (v) {
      case final bool v:
        box.flag(1, v);
      case final int v:
        box.number(1, v);
      case final double v:
        if (v != 0) {
          box._tag(1, 1);
          box._out.add(
            (ByteData(8)..setFloat64(0, v, Endian.little)).buffer.asUint8List(),
          );
        }
      case final String v:
        box.text(1, v);
      default:
        throw ArgumentError.value(v);
    }
    message(field, box);
  }

  void time(int field, int? ms) {
    if (ms == null) return;
    message(
      field,
      Pb()
        ..number(1, ms ~/ 1000)
        ..number(2, ms % 1000 * 1000000),
    );
  }
}

/// A Protocol Buffers message that came in. What is missing reads as 0, '' or
/// false, or as null for values in a message of their own.
class PbIn {
  PbIn(Uint8List data) {
    var at = 0;
    int varint() {
      var v = 0, scale = 1;
      final start = at;
      while (true) {
        final b = data[at++];
        v += b % 128 * scale;
        if (b < 128) break;
        if (at - start == 9) {
          // The tenth byte only comes with numbers below zero.
          var big = BigInt.zero;
          for (var i = at; i >= start; i--) {
            big = big * BigInt.from(128) + BigInt.from(data[i] % 128);
          }
          at++;
          return big.toSigned(64).toInt();
        }
        scale *= 128;
      }
      return v;
    }

    try {
      while (at < data.length) {
        final tag = varint(), field = tag ~/ 8;
        final Object v;
        switch (tag % 8) {
          case 0:
            v = varint();
          case 1:
            v = Uint8List.sublistView(data, at, at += 8);
          case 2:
            final n = varint();
            v = Uint8List.sublistView(data, at, at += n);
          case 5:
            v = Uint8List.sublistView(data, at, at += 4);
          default:
            throw const FormatException('Not a message');
        }
        (_fields[field] ??= []).add(v);
      }
    } on RangeError {
      throw const FormatException('Half a message');
    }
  }

  final _fields = <int, List<Object>>{};

  Uint8List? _block(int field) => switch (_fields[field]?.last) {
    final Uint8List b => b,
    _ => null,
  };

  bool has(int field) => _fields.containsKey(field);
  int number(int field) => switch (_fields[field]?.last) {
    final int v => v,
    _ => 0,
  };
  bool flag(int field) => number(field) != 0;
  String text(int field) =>
      utf8.decode(_block(field) ?? const [], allowMalformed: true);
  double decimal(int field) => switch (_block(field)) {
    final b? when b.length == 8 => ByteData.sublistView(
      b,
    ).getFloat64(0, Endian.little),
    _ => 0,
  };

  List<String> texts(int field) => [
    for (final v in _fields[field] ?? const [])
      if (v is Uint8List) utf8.decode(v, allowMalformed: true),
  ];
  List<PbIn> messages(int field) => [
    for (final v in _fields[field] ?? const [])
      if (v is Uint8List) PbIn(v),
  ];
  PbIn? message(int field) => switch (_block(field)) {
    final b? => PbIn(b),
    null => null,
  };

  // Values in a message of their own
  int? maybeNumber(int field) => message(field)?.number(1);
  bool? maybeFlag(int field) => message(field)?.flag(1);
  String? maybeText(int field) => message(field)?.text(1);
  double? maybeDecimal(int field) => message(field)?.decimal(1);

  /// In milliseconds.
  int? time(int field) => switch (message(field)) {
    final t? => t.number(1) * 1000 + t.number(2) ~/ 1000000,
    null => null,
  };
}
