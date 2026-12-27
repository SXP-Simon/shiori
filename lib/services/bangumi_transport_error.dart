import 'dart:io';

import 'package:dio/dio.dart';

/// dart:io reports a peer closing the connection at three different stages.
/// Match only these EOFs. A rejected certificate, invalid response or manual
/// cancellation must never trigger a retry through a different route.
bool bangumiConnectionInterrupted(Object error) {
  Object? cause = error;
  if (error is DioException) {
    if (error.requestOptions.cancelToken?.isCancelled == true ||
        error.type != DioExceptionType.connectionError &&
            error.type != DioExceptionType.unknown) {
      return false;
    }
    cause = error.error;
  }
  return switch (cause) {
    HttpException(:final message) =>
      message == 'Connection closed before full header was received' ||
          message == 'Connection closed while receiving data',
    HandshakeException(osError: null, :final message) =>
      message == 'Connection terminated during handshake',
    _ => false,
  };
}
