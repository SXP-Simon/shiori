import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shiori/data/anilist/anilist_client.dart';
import 'package:shiori/data/anilist/anilist_models.dart';

/// Exercise the actual transport, including generated GraphQL fields and
/// variables. No requests in this suite can reach a real account.
class AniListFixture {
  AniListFixture() {
    final dio = Dio()
      ..interceptors.add(
        InterceptorsWrapper(
          onRequest: (request, handler) async {
            calls.add(request);
            final data = await respond(query, variables);
            handler.resolve(
              Response<dynamic>(
                requestOptions: request,
                statusCode: status,
                headers: Headers.fromMap({
                  'retry-after': ['31'],
                }),
                data: {
                  'data': data,
                  if (error != null)
                    'errors': [
                      {'message': error},
                    ],
                },
              ),
            );
          },
        ),
      );
    client = AniListClient(dio: dio);
    addTearDown(() => dio.close(force: true));
  }
  late final AniListClient client;
  int status = 200;
  String? error;
  final calls = <RequestOptions>[];
  String get query => calls.last.data['query'] as String;
  AniListJson get variables =>
      (calls.last.data['variables'] as AniListJson?) ?? {};
  FutureOr<AniListJson> Function(String, AniListJson) respond = (_, _) => {};
}
