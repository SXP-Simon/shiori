import 'dart:convert';

import 'package:http/http.dart' as http;

const komgaSeries = {
  'id': 's1',
  'name': 'Star chart',
  'url': '/library/Star chart',
  'deleted': false,
  'booksCount': 2,
  'metadata': {'title': '星见手札'},
};

const komgaBook = {
  'id': 'b1',
  'name': 'Chapter 1',
  'url': 'Chapter 1.cbz',
  'deleted': false,
  'seriesId': 's1',
  'seriesTitle': '星见手札',
  'sizeBytes': 6,
  'metadata': {'title': '第一话'},
  'media': {'status': 'READY', 'mediaType': 'application/zip'},
};

http.Response komgaJson(Object data) => http.Response.bytes(
  utf8.encode(jsonEncode(data)),
  200,
  headers: {'content-type': 'application/json; charset=UTF-8'},
);

http.Response komgaAccount([
  List<String> roles = const ['USER', 'FILE_DOWNLOAD'],
]) => komgaJson({'roles': roles});

http.Response komgaRows(List<Object> rows, {int page = 0, bool last = true}) =>
    komgaJson({
      'content': rows,
      'number': page,
      'size': 20,
      'numberOfElements': rows.length,
      'last': last,
    });
