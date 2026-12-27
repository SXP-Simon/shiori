import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shiori/data/bangumi/bangumi_client.dart';
import 'package:shiori/services/bangumi_transport_error.dart';

void main() {
  setUpAll(
    () => PackageInfo.setMockInitialValues(
      appName: 'Shiori',
      packageName: 'io.shiori.nouveau.shiori',
      version: '1.0.0',
      buildNumber: '1',
      buildSignature: '',
    ),
  );

  const closed = HandshakeException('Connection terminated during handshake');
  for (final (stage, type, cause) in const [
    ('handshake', DioExceptionType.unknown, closed),
    (
      'headers',
      DioExceptionType.connectionError,
      HttpException('Connection closed before full header was received'),
    ),
    (
      'body',
      DioExceptionType.unknown,
      HttpException('Connection closed while receiving data'),
    ),
  ]) {
    test(
      'A disconnect during $stage retries only anonymous catalogue reads',
      () async {
        expect(bangumiConnectionInterrupted(cause), isTrue);
        final dio = Dio();
        final client = BangumiClient(dio: dio);
        addTearDown(() => dio.close(force: true));
        addTearDown(client.dispose);
        client.bind(const BangumiUser(id: 7, username: 'reader'), 'test-token');
        final requests = <RequestOptions>[];
        dio.interceptors.add(
          InterceptorsWrapper(
            onRequest: (r, handler) {
              requests.add(r);
              if (r.uri.host == 'api.bgm.tv') {
                handler.reject(
                  DioException(requestOptions: r, type: type, error: cause),
                );
              } else {
                handler.resolve(
                  Response(
                    requestOptions: r,
                    statusCode: 200,
                    data: {
                      'id': 15,
                      'name': 'Example',
                      'type': 2,
                      'redirect': 0,
                      'locked': false,
                      'nsfw': false,
                    },
                  ),
                );
              }
            },
          ),
        );

        expect((await client.subject(15)).id, 15);
        expect(requests.map((r) => r.uri.host), ['api.bgm.tv', 'next.bgm.tv']);
        expect(
          requests.every((r) => !r.headers.containsKey('Authorization')),
          isTrue,
        );
        requests.clear();
        await expectLater(client.me(), throwsA(isA<BangumiError>()));
        expect(requests.single.uri.host, 'api.bgm.tv');
      },
    );
  }

  test('A failed certificate, malformed reply or cancellation is final', () {
    for (final cause in const [
      CertificateException(),
      HandshakeException(
        'Handshake error in client',
        OSError('CERTIFICATE_VERIFY_FAILED'),
      ),
      HttpException('Invalid HTTP header field name'),
    ]) {
      expect(bangumiConnectionInterrupted(cause), isFalse);
    }
    final token = CancelToken();
    final request = RequestOptions(path: '/sample', cancelToken: token);
    bool interrupted(DioExceptionType type) => bangumiConnectionInterrupted(
      DioException(requestOptions: request, type: type, error: closed),
    );
    expect(interrupted(DioExceptionType.badCertificate), isFalse);
    expect(interrupted(DioExceptionType.cancel), isFalse);
    token.cancel();
    expect(interrupted(DioExceptionType.unknown), isFalse);
  });
}
