// Android 6+ supports APS2 relocation tables. Keep the exact program bytes, VAs,
// public symbols, unwind data and segment alignment of the pinned libraries.
// See AOSP bionic/tools/relocation_packer (android-8.1.0_r4) and
// https://android.googlesource.com/platform/ndk/+/main/docs/BuildSystemMaintainers.md
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

// Only replace players whose stripped inputs and rebuilds we have verified.
// Rebuilt players already have linker-generated APS2 and GNU hash tables.
const _stockArm =
    '8aa2b23d16d941a8d685b8eb995b1cb31677ed3e28c55c776954eb1618ab1a2e';
const _fixedArm =
    'fa9e8dae2cefe58d085f199616ad11724699784a45c3e764764db8ba9de5cee8';
const _stockArm64 =
    'adf83fde58a9f6751ce6e83b9b187f651425d53ec0e20da04deb8dfb4aa775e1';
const _fixedArm64 =
    '7d8ee6d1d34b81bb07ffa5c6b5e56e415e236432391341c68297567d680bda4f';
const _stockX64 =
    'f030e9a1a4d4664e89d7160a3d4528cd5875ee023ff6262e16e95aac28ffaec5';
const _fixedX64 =
    '6ddfb89e68a7c2ee5743a449f8ee588344a17de4cda644e58ae48a1ea207c671';

// Each original ELF64 SHA-256 maps to its independently checked APS2 result.
const _verified = {
  // ech_http 0.2.4, arm64-v8a, NDK 28.2.13676358.
  'f3b5266da139896dd237f08f6a5df24a505c3b422ace0d4c2ffaf23752073532':
      '9768deebba28736172201bfd7d75657ff10b36cda2060c7d588bd800ca2f28af',
  // Flutter 3.44.8, NDK 28.2.13676358 and media_kit_libs_android_video 1.3.8.
  // arm64-v8a: libflutter, libmpv, libmediakitandroidhelper.
  'ac977ad375350cf07a9cb88b60530f2e035423eb22932af48c60426d5010ac20':
      '87aff410a049705d942ccac4f501dc7590d09637382ed746ff1415cf6bf0a799',
  _stockArm64:
      '19f8baf427188a578bb69b552ce086549069cb8e38c5ed2ae0fb4e329130d971',
  'ab55b1d34665dba8fa7a451e82c466ee71b9698e7da6c9a3cb68a7c0ee7610d4':
      'a2abc0e1e46b301beae29354422a94d5ac7aa365169fa9e9cafde474d5d1e985',
  // x86_64, same order.
  'f8de979f11c4d2c4d4d3a54b5cfdb793273c280e1a3b12592774bacce7dae56b':
      '03b9ae377d4361003739ec3c3ff0428250b226dc2a26ae2f4cbd7c9df71e63a0',
  _stockX64: '19b378fd7199c5949579a50d928372502f3a625556f935cc13b15a4fa26b5d65',
  '6ca2d827a892b8ddd60df64fab81456ad6fd05180dd6c4a0974549858025abc9':
      '1ac7981e0a15ca52ac498ea917f04e470f3cc2567d2a9785453c6986fa384e0a',
};

/// Optionally apply upstream EGL and HLS fixes. Verify both the previously
/// packaged input and the locally compiled replacement for the selected ABI.
void main(List<String> arguments) {
  final replacements = <String, File>{};
  for (final path in arguments) {
    if (path.startsWith('--mpv-')) {
      final separator = path.indexOf('=');
      if (separator < 0 || separator == path.length - 1) {
        throw ArgumentError('Missing player path: $path');
      }
      final abi = switch (path.substring(0, separator)) {
        '--mpv-arm' => 'armeabi-v7a',
        '--mpv-arm64' => 'arm64-v8a',
        '--mpv-x64' => 'x86_64',
        _ => throw ArgumentError('Unknown player option: $path'),
      };
      replacements[abi] = File(path.substring(separator + 1));
      continue;
    }
    final file = File(path);
    final input = file.readAsBytesSync();
    final digest = sha256.convert(input).toString();
    final segments = file.uri.pathSegments;
    final abi = segments.length < 2 ? '' : segments[segments.length - 2];
    final patched = segments.last == 'libmpv.so' ? replacements[abi] : null;
    if (patched != null) {
      final (stock, fixed) = switch (abi) {
        'armeabi-v7a' => (_stockArm, _fixedArm),
        'arm64-v8a' => (_stockArm64, _fixedArm64),
        'x86_64' => (_stockX64, _fixedX64),
        _ => throw ArgumentError('Unknown player ABI: $abi'),
      };
      final alreadyFixed = digest == fixed;
      if (!alreadyFixed && digest != stock && digest != _verified[stock]) {
        throw StateError(
          'Revalidate the $abi mpv source before replacing $path',
        );
      }
      final replacement = patched.readAsBytesSync();
      if (sha256.convert(replacement).toString() != fixed) {
        throw StateError('Unexpected $abi mpv build');
      }
      if (!alreadyFixed) _replace(file, replacement);
      continue;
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
    _replace(file, result);
    stdout.writeln('APS2 $path saved ${input.length - result.length} bytes');
  }
}

// Never rewrite a hard-linked input or leave a half-written library.
void _replace(File file, Uint8List contents) {
  final tmp = File('${file.path}.packed');
  tmp.writeAsBytesSync(contents);
  tmp.renameSync(file.path);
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
  // Android 6+ implements DT_GNU_HASH. Some of these libraries also store
  // the old SysV hash. Remove whole words of that redundant table.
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

  // Copy around the old SysV table.
  final result = Uint8List(original.length - cut)
    ..setRange(0, pivot, original)
    ..setRange(table, table + packed.length, packed)
    ..setRange(end - cut, original.length - cut, original, end);
  if (pivot < table) {
    result.setRange(pivot, table, original, pivot + removed);
  }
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
