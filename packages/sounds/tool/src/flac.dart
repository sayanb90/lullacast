import 'dart:typed_data';

/// The samples in a one-channel, 16-bit FLAC file, so the tests can measure the
/// files that ship without needing another program.
class Flac {
  Flac._(this.rate, this.md5, this.pcm);

  final int rate;

  /// What the encoder says the samples add up to. The tests check it, which
  /// proves this reader right.
  final List<int> md5;
  final Int16List pcm;

  Float64List get samples =>
      Float64List.fromList([for (final s in pcm) s / 32768]);

  factory Flac.parse(Uint8List bytes) {
    final bits = _Bits(bytes);
    if (bits.read(32) != 0x664C6143) throw const FormatException('not FLAC');
    late int rate, total;
    late List<int> md5;
    for (var last = false; !last;) {
      last = bits.read(1) == 1;
      final type = bits.read(7);
      final length = bits.read(24);
      final next = bits.position + length * 8;
      if (type == 0) {
        bits.read(80);
        rate = bits.read(20);
        final channels = bits.read(3) + 1;
        final depth = bits.read(5) + 1;
        if (channels != 1 || depth != 16) {
          throw FormatException('$channels channels of $depth bits');
        }
        total = bits.read(36);
        md5 = [for (var i = 0; i < 16; i++) bits.read(8)];
      }
      bits.position = next;
    }
    final pcm = Int16List(total);
    var done = 0;
    while (done < total) {
      final size = _frameHeader(bits);
      final block = _subframe(bits, size);
      pcm.setRange(done, done + size, block);
      done += size;
      bits.position = (bits.position + 7) & ~7;
      bits.read(16); // checksum: the MD5 covers it
    }
    return Flac._(rate, md5, pcm);
  }

  static int _frameHeader(_Bits bits) {
    if (bits.read(15) != 0x7FFC) throw const FormatException('lost sync');
    bits.read(1);
    final sizeCode = bits.read(4);
    final rateCode = bits.read(4);
    bits.read(8);
    // The frame number, coded like UTF-8.
    final first = bits.read(8);
    for (var mask = 0x40; first & 0x80 != 0 && first & mask != 0; mask >>= 1) {
      bits.read(8);
    }
    final size = switch (sizeCode) {
      1 => 192,
      >= 2 && <= 5 => 576 << (sizeCode - 2),
      6 => bits.read(8) + 1,
      7 => bits.read(16) + 1,
      >= 8 => 256 << (sizeCode - 8),
      _ => throw const FormatException('block size'),
    };
    if (rateCode == 12) bits.read(8);
    if (rateCode == 13 || rateCode == 14) bits.read(16);
    bits.read(8);
    return size;
  }

  static Int32List _subframe(_Bits bits, int size) {
    bits.read(1);
    final type = bits.read(6);
    var wasted = 0;
    if (bits.read(1) == 1) wasted = bits.unary() + 1;
    final depth = 16 - wasted;
    final out = Int32List(size);
    if (type == 0) {
      out.fillRange(0, size, bits.signed(depth));
    } else if (type == 1) {
      for (var i = 0; i < size; i++) {
        out[i] = bits.signed(depth);
      }
    } else {
      final linear = type >= 32;
      final order = linear ? type - 31 : type - 8;
      if (order < 0 || (!linear && order > 4)) {
        throw const FormatException('subframe');
      }
      for (var i = 0; i < order; i++) {
        out[i] = bits.signed(depth);
      }
      var shift = 0;
      var weights = const [
        <int>[],
        [1],
        [2, -1],
        [3, -3, 1],
        [4, -6, 4, -1],
      ][linear ? 0 : order];
      if (linear) {
        final precision = bits.read(4) + 1;
        shift = bits.signed(5);
        weights = [for (var i = 0; i < order; i++) bits.signed(precision)];
      }
      _residual(bits, out, order);
      for (var i = order; i < size; i++) {
        var sum = 0;
        for (var j = 0; j < order; j++) {
          sum += weights[j] * out[i - 1 - j];
        }
        out[i] += sum >> shift;
      }
    }
    if (wasted > 0) {
      for (var i = 0; i < size; i++) {
        out[i] <<= wasted;
      }
    }
    return out;
  }

  static void _residual(_Bits bits, Int32List out, int order) {
    final width = bits.read(2) == 0 ? 4 : 5;
    final parts = 1 << bits.read(4);
    var i = order;
    for (var part = 1; part <= parts; part++) {
      final end = out.length ~/ parts * part;
      final k = bits.read(width);
      if (k == (1 << width) - 1) {
        final raw = bits.read(5);
        for (; i < end; i++) {
          out[i] = raw == 0 ? 0 : bits.signed(raw);
        }
      } else {
        for (; i < end; i++) {
          final v = (bits.unary() << k) | bits.read(k);
          out[i] = (v >> 1) ^ -(v & 1);
        }
      }
    }
  }
}

class _Bits {
  _Bits(this._bytes);
  final Uint8List _bytes;
  int position = 0;

  int read(int count) {
    var value = 0;
    var left = count;
    while (left > 0) {
      final free = 8 - (position & 7);
      final take = left < free ? left : free;
      final byte = _bytes[position >> 3];
      value = (value << take) | ((byte >> (free - take)) & ((1 << take) - 1));
      position += take;
      left -= take;
    }
    return value;
  }

  int signed(int count) {
    final value = read(count);
    return value >= 1 << (count - 1) ? value - (1 << count) : value;
  }

  int unary() {
    var zeros = 0;
    while (read(1) == 0) {
      zeros++;
    }
    return zeros;
  }
}
