// Android 6+ supports APS2 relocation tables. Keep the exact program bytes, VAs,
// public symbols, unwind data and segment alignment of the pinned libraries.
// See AOSP bionic/tools/relocation_packer (android-8.1.0_r4) and
// https://android.googlesource.com/platform/ndk/+/main/docs/BuildSystemMaintainers.md
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

// Only replace players whose stripped inputs and rebuilds we have verified.
// ARMv7 takes the playback fixes without the ELF64 relocation transformation.
const _stockArm =
    '8aa2b23d16d941a8d685b8eb995b1cb31677ed3e28c55c776954eb1618ab1a2e';
const _fixedArm =
    '4c8eb439204ad25f6116860f65f5861ed4720fd044bfc29957ebe2f5ba4c14f3';
const _stockArm64 =
    'adf83fde58a9f6751ce6e83b9b187f651425d53ec0e20da04deb8dfb4aa775e1';
const _fixedArm64 =
    '83c252a50302a94b3cfa5de0e50598d40c27caaa397fe7921c161d68b79ae69b';
const _stockX64 =
    'f030e9a1a4d4664e89d7160a3d4528cd5875ee023ff6262e16e95aac28ffaec5';
const _fixedX64 =
    '60fa5842a05284b35a7b4963750145e012729dd1dcf6164a14568ddc683d4016';

// Each original ELF64 SHA-256 maps to its independently checked APS2 result.
const _verified = {
  // Flutter 3.44.8, NDK 28.2.13676358 and media_kit_libs_android_video 1.3.8.
  // arm64-v8a: libflutter, libmpv, libmediakitandroidhelper.
  'ac977ad375350cf07a9cb88b60530f2e035423eb22932af48c60426d5010ac20':
      '87aff410a049705d942ccac4f501dc7590d09637382ed746ff1415cf6bf0a799',
  _fixedArm64:
      '5e38fae41eaa3d924915234014dd680f23b209bc097009b9fd4f57b85384a027',
  _stockArm64:
      'e8c502e3bf0bb8a13634bf6ea247c05c0522c974d996ed4cedfcb7adb3573ee8',
  'ab55b1d34665dba8fa7a451e82c466ee71b9698e7da6c9a3cb68a7c0ee7610d4':
      'a2abc0e1e46b301beae29354422a94d5ac7aa365169fa9e9cafde474d5d1e985',
  // x86_64, same order.
  'f8de979f11c4d2c4d4d3a54b5cfdb793273c280e1a3b12592774bacce7dae56b':
      '03b9ae377d4361003739ec3c3ff0428250b226dc2a26ae2f4cbd7c9df71e63a0',
  _stockX64: '19b378fd7199c5949579a50d928372502f3a625556f935cc13b15a4fa26b5d65',
  _fixedX64: '35ca25a73b7a7823a53260205b28fe0bfa8084fe5680cb2d7073680622473bb8',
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
    var input = file.readAsBytesSync();
    var digest = sha256.convert(input).toString();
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
      final alreadyFixed = digest == (_verified[fixed] ?? fixed);
      if (!alreadyFixed && digest != stock && digest != _verified[stock]) {
        throw StateError(
          'Revalidate the $abi mpv source before replacing $path',
        );
      }
      final replacement = patched.readAsBytesSync();
      if (sha256.convert(replacement).toString() != fixed) {
        throw StateError('Unexpected $abi mpv build');
      }
      if (alreadyFixed) continue;
      if (abi == 'armeabi-v7a') {
        _replace(file, replacement);
        continue;
      }
      input = replacement;
      digest = fixed;
    }
    final expected = _verified[digest];
    if (expected == null) {
      if (!_verified.containsValue(digest)) {
        stderr.writeln('Preserving unrecognized library $path ($digest)');
      }
      continue;
    }
    final result = _pack(
      input,
      trimFfmpegInternals: digest == _stockArm64 || digest == _fixedArm64,
    );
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

Uint8List _pack(Uint8List original, {required bool trimFfmpegInternals}) {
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
  final table = trimFfmpegInternals
      ? _compactMpvMetadata(elf, sections, entries)
      : start - removed;
  final cut = (end - table - packed.length) ~/ align * align;
  if (align < 16384 || cut <= 0) throw StateError('Invalid ELF alignment');

  // The optional ARM64 pass has already compacted all metadata in place.
  // For the other inputs, copy around the old SysV table.
  final prefix = trimFfmpegInternals ? table : pivot;
  final result = Uint8List(original.length - cut)
    ..setRange(0, prefix, original)
    ..setRange(table, table + packed.length, packed)
    ..setRange(end - cut, original.length - cut, original, end);
  if (prefix < table) {
    result.setRange(prefix, table, original, pivot + removed);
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
      var shift = offset >= pivot + removed ? removed : 0;
      if (offset == start) shift = start - table;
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

// Only for libmpv.so with the exact, independently verified ARM64 input hash.
// FFmpeg n6.0 uses ff_ exclusively for library-private definitions. The original
// linker exports 2,960 of them. Imports occupy slots 1..275 and *all* RELA
// entries reference only slots 0..275. Neither code nor relocation indices move.
// https://github.com/FFmpeg/FFmpeg/blob/n6.0/doc/developer.texi#L203-L221
int _compactMpvMetadata(ByteData elf, List<int> sections, List<int> entries) {
  // The linked .dynsym, .gnu.version, .gnu.version_r, .gnu.hash, .dynstr.
  const symbols = 2, versions = 3, needed = 4, gnuHash = 5, strings = 7;
  int offset(int i) => elf.u64(sections[i] + 24);
  Uint8List section(int i) => Uint8List.sublistView(
    elf,
    offset(i),
    offset(i) + elf.u64(sections[i] + 32),
  );
  // The relocation symbol indices must still refer to the same imports.
  for (final relocations in [8, 9]) {
    // .rela.dyn and .rela.plt
    final data = ByteData.sublistView(section(relocations));
    for (var p = 0; p < data.lengthInBytes; p += 24) {
      if (data.u32(p + 12) >= 276) {
        throw StateError('FFmpeg relocation references a defined symbol');
      }
    }
  }
  final names = section(strings);
  final table = BytesBuilder();
  final offsets = <int, int>{};
  for (int i = 0; i < names.length;) {
    final end = names.indexOf(0, i) + 1;
    if (end == 0) throw StateError('Unterminated ELF string');
    if (!String.fromCharCodes(names, i, end - 1).startsWith('ff_')) {
      offsets[i] = table.length;
      table.add(Uint8List.sublistView(names, i, end));
    }
    i = end;
  }
  final symbolsBytes = section(symbols);
  final versionBytes = section(versions);
  final retained = BytesBuilder(), tags = BytesBuilder();
  final hashes = <int>[];
  for (int i = 0; i * 24 < symbolsBytes.length; i++) {
    final pos = offset(symbols) + 24 * i;
    final name = elf.u32(pos);
    final replacement = offsets[name];
    if (replacement == null) {
      if (i < 276 || elf.u16(pos + 6) == 0) {
        throw StateError('Unexpected FFmpeg import');
      }
      continue;
    }
    elf.setUint32(pos, replacement, Endian.little);
    retained.add(Uint8List.sublistView(symbolsBytes, i * 24, i * 24 + 24));
    tags.add(Uint8List.sublistView(versionBytes, i * 2, i * 2 + 2));
    var h = 5381;
    for (int j = name; names[j] != 0; j++) {
      h = (33 * h + names[j]) & 0xffffffff;
    }
    hashes.add(h);
  }
  if (hashes.length != 4039) throw StateError('Unexpected FFmpeg exports');
  // This input has three Verneed records and three Vernaux records.
  for (final field in [4, 20, 36, 56, 72, 88]) {
    final pos = offset(needed) + field;
    elf.setUint32(pos, offsets[elf.u32(pos)]!, Endian.little);
  }
  final compact = <int, Uint8List>{
    symbols: retained.takeBytes(),
    versions: tags.takeBytes(),
    needed: section(needed).sublist(0),
    gnuHash: _gnuIndex(elf, offset(gnuHash), hashes),
    strings: table.takeBytes(),
  };
  // All the sections are in the first segment, with VA == file offset.
  final buffer = Uint8List.sublistView(elf);
  var cursor = offset(symbols);
  final targets = <int, int>{};
  for (final entry in compact.entries) {
    final index = entry.key;
    final header = sections[index];
    final align = elf.u64(header + 48);
    final next = (cursor + align - 1) & -align;
    buffer.fillRange(cursor, next, 0);
    targets[offset(index)] = next;
    final data = entry.value;
    cursor = next + data.length;
    buffer.setRange(next, cursor, data);
    elf.write64(header + 16, next);
    elf.write64(header + 24, next);
    elf.write64(header + 32, data.length);
  }
  for (final entry in entries) {
    final tag = elf.u64(entry);
    final old = elf.u64(entry + 8);
    if (tag == 1 || tag == 14) {
      elf.write64(entry + 8, offsets[old]!); // DT_NEEDED / DT_SONAME
    } else if (tag == 10) {
      elf.write64(entry + 8, compact[strings]!.length); // DT_STRSZ
    } else if (const {5, 6, 0x6ffffff0, 0x6ffffffe, 0x6ffffef5}.contains(tag)) {
      elf.write64(entry + 8, targets[old]!);
    }
  }
  final end = (cursor + 7) & -8;
  buffer.fillRange(cursor, end, 0);
  return end;
}

// Keep the original GNU bucket order, updating symbol indices, chain ends
// and the Bloom filter for the remaining exports.
Uint8List _gnuIndex(ByteData elf, int head, List<int> hashes) {
  final count = elf.u32(head), first = elf.u32(head + 4);
  if (first != 276) throw StateError('Unexpected first GNU hash symbol');
  final words = elf.u32(head + 8), shift = elf.u32(head + 12);
  final buckets = 16 + 8 * words;
  final chains = buckets + 4 * count;
  final gnu = ByteData(chains + 4 * (hashes.length - first));
  final bytes = Uint8List.sublistView(gnu);
  bytes.setRange(0, 16, Uint8List.sublistView(elf, head, head + 16));
  for (int i = first; i < hashes.length; i++) {
    final h = hashes[i], bucket = h % count;
    final word = 16 + 8 * ((h >> 6) % words);
    gnu.write64(
      word,
      gnu.u64(word) | (1 << (h % 64)) | (1 << ((h >> shift) % 64)),
    );
    if (i == first || hashes[i - 1] % count != bucket) {
      gnu.setUint32(buckets + 4 * bucket, i, Endian.little);
    }
    final last = i + 1 == hashes.length || hashes[i + 1] % count != bucket;
    gnu.setUint32(
      chains + 4 * (i - first),
      (h & ~1) | (last ? 1 : 0),
      Endian.little,
    );
  }
  return bytes;
}
