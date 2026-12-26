// Android 6+ supports APS2 relocation tables. Keep the exact program bytes, VAs,
// symbols, unwind data and segment alignment of the pinned release libraries.
// See AOSP bionic/tools/relocation_packer (android-8.1.0_r4) and
// https://android.googlesource.com/platform/ndk/+/main/docs/BuildSystemMaintainers.md
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

// Only process the exact stripped ELF64 inputs that we have verified. A Flutter,
// NDK or media_kit update builds with the stock libraries until revalidated.
// Each original SHA-256 maps to its independently checked APS2 result.
const _stockX64 =
    'f030e9a1a4d4664e89d7160a3d4528cd5875ee023ff6262e16e95aac28ffaec5';
const _fixedX64 =
    '16404ebe8c02a9982326fc6e083302efa1f8727456f1564e4b1914f2e0b7484f';

const _verified = {
  // Flutter 3.44.8, NDK 28.2.13676358 and media_kit_libs_android_video 1.3.8.
  // arm64-v8a: libflutter, libmpv, libmediakitandroidhelper.
  'ac977ad375350cf07a9cb88b60530f2e035423eb22932af48c60426d5010ac20':
      '87aff410a049705d942ccac4f501dc7590d09637382ed746ff1415cf6bf0a799',
  'adf83fde58a9f6751ce6e83b9b187f651425d53ec0e20da04deb8dfb4aa775e1':
      '19f8baf427188a578bb69b552ce086549069cb8e38c5ed2ae0fb4e329130d971',
  'ab55b1d34665dba8fa7a451e82c466ee71b9698e7da6c9a3cb68a7c0ee7610d4':
      'a2abc0e1e46b301beae29354422a94d5ac7aa365169fa9e9cafde474d5d1e985',
  // x86_64, same order.
  'f8de979f11c4d2c4d4d3a54b5cfdb793273c280e1a3b12592774bacce7dae56b':
      '03b9ae377d4361003739ec3c3ff0428250b226dc2a26ae2f4cbd7c9df71e63a0',
  _stockX64: '19b378fd7199c5949579a50d928372502f3a625556f935cc13b15a4fa26b5d65',
  _fixedX64: 'c851768d1fefa117eca9c68e2e23354e53e0ea15053c2962b5e8b135af20684a',
  '6ca2d827a892b8ddd60df64fab81456ad6fd05180dd6c4a0974549858025abc9':
      '1ac7981e0a15ca52ac498ea917f04e470f3cc2567d2a9785453c6986fa384e0a',
};

/// Optionally use the source-built x86_64 library with mpv's upstream EGL
/// fallback. Both the upstream input AND the local build must match exactly.
void main(List<String> arguments) {
  const flag = '--mpv-x64=';
  File? patched;
  if (arguments.isNotEmpty && arguments.first.startsWith(flag)) {
    patched = File(arguments.first.substring(flag.length));
    arguments = arguments.sublist(1);
  }
  for (final path in arguments) {
    final file = File(path);
    var input = file.readAsBytesSync();
    var digest = sha256.convert(input).toString();
    if (patched != null && file.uri.path.endsWith('/x86_64/libmpv.so')) {
      if (digest == _verified[_fixedX64]) continue;
      if (digest != _stockX64 && digest != _verified[_stockX64]) {
        throw StateError(
          'Revalidate the x86_64 mpv source before replacing $path',
        );
      }
      input = patched.readAsBytesSync();
      digest = sha256.convert(input).toString();
      if (digest != _fixedX64) throw StateError('Unexpected x86_64 mpv build');
    }
    final expected = _verified[digest];
    if (expected == null) {
      if (!_verified.containsValue(digest)) {
        stderr.writeln('Preserving unrecognized library $path ($digest)');
      }
      continue;
    }
    final result = _pack(input);
    if (sha256.convert(result).toString() != expected) {
      throw StateError('Unexpected APS2 output for $path');
    }
    // Never rewrite a hard-linked input or leave a half-written library.
    final tmp = File('$path.packed');
    tmp.writeAsBytesSync(result);
    tmp.renameSync(path);
    stdout.writeln('APS2 $path saved ${input.length - result.length} bytes');
  }
}

extension on ByteData {
  int u16(int offset) => getUint16(offset, Endian.little);
  int u32(int offset) => getUint32(offset, Endian.little);
  int u64(int offset) => getUint64(offset, Endian.little);
  void write64(int offset, int value) =>
      setUint64(offset, value, Endian.little);
  void add64(int offset, int delta) => write64(offset, u64(offset) + delta);
}

// ELF64 Rela entries consist of r_offset, r_info and r_addend (8 bytes each).
// Retain relocation order, grouping only the prefix with identical r_info.
Uint8List _aps2(ByteData elf, int start, int end, int relativeCount) {
  final bytes = BytesBuilder()..add('APS2'.codeUnits);
  void sleb128(int value) {
    while (value < -64 || value >= 64) {
      bytes.addByte((value & 0x7f) | 0x80);
      value >>= 7;
    }
    bytes.addByte(value & 0x7f);
  }

  final count = (end - start) ~/ 24;
  sleb128(count);
  sleb128(0); // initial relocation offset
  sleb128(relativeCount);
  sleb128(9); // GROUPED_BY_INFO | HAS_ADDEND
  sleb128(elf.u64(start + 8));
  var lastOffset = 0;
  var lastAddend = 0;
  for (var index = 0; index < count; index++) {
    if (index == relativeCount) {
      sleb128(count - relativeCount);
      sleb128(8); // HAS_ADDEND
    }
    final record = start + 24 * index;
    final offset = elf.u64(record);
    final addend = elf.getInt64(record + 16, Endian.little);
    sleb128(offset - lastOffset);
    if (index >= relativeCount) sleb128(elf.u64(record + 8));
    sleb128(addend - lastAddend);
    lastOffset = offset;
    lastAddend = addend;
  }
  return bytes.takeBytes();
}

Uint8List _pack(Uint8List original) {
  final elf = ByteData.sublistView(original);
  // These fixed ELF64 header field offsets apply only to the allowlisted
  // little-endian ET_DYN files. The table offsets and sizes vary by ABI.
  final programs = List.generate(
    elf.u16(56),
    (i) => elf.u64(32) + i * elf.u16(54),
  );
  final sections = List.generate(
    elf.u16(60),
    (i) => elf.u64(40) + i * elf.u16(58),
  );
  final dynamicHeader = sections.singleWhere((s) => elf.u32(s + 4) == 6);
  final dynamicOffset = elf.u64(dynamicHeader + 24);
  final dynamicSize = elf.u64(dynamicHeader + 32);
  final entries = List.generate(
    dynamicSize ~/ 16,
    (i) => dynamicOffset + 16 * i,
  );
  int tagValue(int tag) =>
      elf.u64(entries.singleWhere((e) => elf.u64(e) == tag) + 8);

  const rela = 7, relaSize = 8, relaCount = 0x6ffffff9;
  final start = tagValue(rela);
  final end = start + tagValue(relaSize);
  final packed = _aps2(elf, start, end, tagValue(relaCount));
  final align = programs
      .where((p) => elf.u32(p) == 1)
      .map((p) => elf.u64(p + 48))
      .reduce((a, b) => a > b ? a : b);
  // Android 6+ also implements DT_GNU_HASH. Some of these libraries
  // additionally store the old SysV hash. Preserve all symbol indices
  // and remove only whole words of the redundant table.
  const sysvHash = 4, gnuHash = 0x6ffffef5;
  final legacy = sections.where((s) => elf.u32(s + 4) == 5).singleOrNull;
  final pivot = legacy == null ? start : elf.u64(legacy + 24);
  final removed = legacy == null ? 0 : elf.u64(legacy + 32) ~/ 8 * 8;
  if (tagValue(gnuHash) == 0 ||
      (legacy != null &&
          (tagValue(sysvHash) != pivot || pivot + removed >= start))) {
    throw StateError('Invalid symbol index layout');
  }
  final table = start - removed;
  final cut = (end - table - packed.length) ~/ align * align;
  if (align < 16384 || cut <= 0) throw StateError('Invalid ELF alignment');

  final result = Uint8List(original.length - cut)
    ..setRange(0, pivot, original)
    ..setRange(pivot, table, original, pivot + removed)
    ..setRange(table, table + packed.length, packed)
    ..setRange(end - cut, original.length - cut, original, end);
  final out = ByteData.sublistView(result);
  out.add64(40, -cut); // e_shoff

  // Move only the metadata in the first LOAD up in virtual memory. Move the
  // file offsets of all following segments down by the same whole-page count.
  for (final p in programs) {
    final type = elf.u32(p);
    if (elf.u64(p + 8) >= end) {
      out.add64(p + 8, -cut);
    } else if (type == 1 || type == 4 || type == 6) {
      // PT_LOAD, PT_NOTE and PT_PHDR.
      out.add64(p + 16, cut);
      out.add64(p + 24, cut);
      if (type == 1) {
        out.add64(p + 32, -cut);
        out.add64(p + 40, -cut);
      }
    }
  }
  for (final section in sections.skip(1)) {
    final target = section - cut;
    final offset = elf.u64(section + 24);
    if (section == legacy) {
      // SHT_NULL keeps all other section numbers stable.
      result.fillRange(target, target + elf.u16(58), 0);
    } else if (offset >= end) {
      out.add64(target + 24, -cut);
    } else {
      final shift = offset >= pivot + removed ? removed : 0;
      out.add64(target + 16, cut - shift);
      out.add64(target + 24, -shift);
      if (offset == start) {
        out.setUint32(
          target + 4,
          0x60000002,
          Endian.little,
        ); // SHT_ANDROID_RELA
        out.write64(target + 32, packed.length);
        out.write64(target + 56, 1);
      }
    }
  }

  // Preserve the order and multiplicity of DT_NEEDED. Replace DT_RELA/SZ
  // and drop DT_RELACOUNT. Move pointers into the leading metadata only.
  const pointers = {5, 6, gnuHash, 0x6ffffff0, 0x6ffffffe, 0x6ffffffc};
  var cursor = dynamicOffset - cut;
  for (final entry in entries) {
    var tag = elf.u64(entry);
    var value = elf.u64(entry + 8);
    if (tag == relaCount || tag == sysvHash) continue;
    if (tag == rela) {
      tag = 0x60000011;
      value = table + cut;
    } else if (tag == relaSize) {
      tag = 0x60000012;
      value = packed.length;
    } else if (pointers.contains(tag) && value < start) {
      value += cut - (value >= pivot + removed ? removed : 0);
    }
    out.write64(cursor, tag);
    out.write64(cursor + 8, value);
    cursor += 16;
  }
  result.fillRange(cursor, dynamicOffset - cut + dynamicSize, 0);
  return result;
}
