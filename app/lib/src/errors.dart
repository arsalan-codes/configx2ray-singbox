/// Failure categories shared by the data layer and the UI.
///
/// Keeping a code instead of a ready-made sentence lets the UI render the
/// message in the active language (Persian or English).
enum AppErrorKind {
  invalidUrl,
  network,
  httpStatus,
  emptyResponse,
  unsupportedFormat,
  noProfile,
  vpnPermission,
  noActivity,
  serviceInstall,
  serviceStart,
  serviceUnavailable,
  coreUnavailable,
  aetherFailed,
  xrayFailed,
  noConnectivity,
  chainIncomplete,
  nodeSelect,
  reload,
  connection,
  unexpected,
}

/// A user-facing failure plus optional technical context.
class AppError {
  const AppError(this.kind, {this.statusCode, this.detail});

  final AppErrorKind kind;
  final int? statusCode;
  final String? detail;

  @override
  String toString() =>
      'AppError(${kind.name}${statusCode == null ? '' : ', $statusCode'})';
}

/// Thrown while importing the server list from the subscription.
class SubscriptionException implements Exception {
  const SubscriptionException(this.error);

  final AppError error;

  @override
  String toString() => 'SubscriptionException(${error.kind.name})';
}
