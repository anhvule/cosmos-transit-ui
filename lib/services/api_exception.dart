/// Why a call to the prediction API failed.
enum ApiFailure {
  busy,
  dailyLimit,
  notAccepted,
  server,
  noConnection,
  timeout,
  unreadable,
}

extension ApiFailureInfo on ApiFailure {
  /// Whether readings still waiting to be sent should not be: they would most
  /// likely fail the same way, each after its own wait of up to two minutes
  /// if the server is silent.
  bool get stopsTheRest => switch (this) {
        ApiFailure.busy ||
        ApiFailure.dailyLimit ||
        ApiFailure.timeout ||
        ApiFailure.noConnection =>
          true,
        _ => false,
      };

  /// One plain sentence for the reader.
  String get message {
    switch (this) {
      case ApiFailure.busy:
        return 'The server is busy. Please try again in a minute.';
      case ApiFailure.dailyLimit:
        return 'The daily limit of readings has been reached. Please try again tomorrow.';
      case ApiFailure.notAccepted:
        return 'These details were not accepted. Please check them and try again.';
      case ApiFailure.server:
        return 'The server had a problem. Please try again later.';
      case ApiFailure.noConnection:
        return 'Could not reach the server. Please check your connection and try again.';
      case ApiFailure.timeout:
        return 'The server took too long to answer. Please try again.';
      case ApiFailure.unreadable:
        return 'The answer from the server could not be read. Please try again.';
    }
  }
}

/// The only exception `PredictionApiService` throws for a failed call.
///
/// Carries no status code, response body, URL or request data, so whatever
/// a screen shows from it is safe for the reader.
class ApiException implements Exception {
  final ApiFailure failure;

  const ApiException(this.failure);

  /// Maps a non-200 HTTP status to its failure.
  factory ApiException.fromStatus(int statusCode) {
    switch (statusCode) {
      case 400:
        return const ApiException(ApiFailure.notAccepted);
      case 429:
        return const ApiException(ApiFailure.dailyLimit);
      case 503:
        return const ApiException(ApiFailure.busy);
      default:
        return const ApiException(ApiFailure.server);
    }
  }

  String get message => failure.message;

  @override
  String toString() => message;
}

/// The sentence a screen shows for any caught [error]. Errors that are not
/// from the API get a general one, so raw exception text never leaks.
String plainErrorMessage(Object error) => error is ApiException
    ? error.message
    : 'Something went wrong. Please try again.';
