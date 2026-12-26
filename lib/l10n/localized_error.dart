/// Domain failures carry both messages so an error still on screen can
/// follow a locale change. Neither message may include credentials.
class LocalizedStateError extends StateError {
  LocalizedStateError(super.message, this.english);
  final String english;
}

class LocalizedArgumentError extends ArgumentError {
  LocalizedArgumentError(String super.chinese, this.english);
  final String english;
}

String? localizedErrorMessage(Object error, {required bool chinese}) =>
    switch (error) {
      LocalizedStateError e => chinese ? e.message : e.english,
      LocalizedArgumentError e => chinese ? e.message.toString() : e.english,
      StateError e => e.message,
      ArgumentError e => e.message?.toString(),
      _ => null,
    };
