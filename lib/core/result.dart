/// A value or a typed failure. Sources, providers and network code return
/// this instead of throwing across layer boundaries.
sealed class Result<T> {
  const Result();

  bool get isOk => this is Ok<T>;

  T? get valueOrNull => switch (this) {
        Ok<T>(:final value) => value,
        Err<T>() => null,
      };

  Failure? get failureOrNull => switch (this) {
        Ok<T>() => null,
        Err<T>(:final failure) => failure,
      };
}

final class Ok<T> extends Result<T> {
  final T value;
  const Ok(this.value);
}

final class Err<T> extends Result<T> {
  final Failure failure;
  const Err(this.failure);
}

enum FailureKind {
  /// No connection, DNS failure, timeout.
  network,

  /// Server said "slow down" (HTTP 429, or Steam's 403 burst limit).
  rateLimited,

  /// Credentials rejected (bad Steam API key).
  unauthorized,

  /// Request was fine but there is nothing to show (e.g. private profile).
  notFound,

  /// Response could not be understood.
  badResponse,

  /// User input or settings are invalid.
  invalidInput,
}

class Failure {
  final FailureKind kind;
  final String message;
  const Failure(this.kind, this.message);

  @override
  String toString() => '${kind.name}: $message';
}
