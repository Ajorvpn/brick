// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_version_provider.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Reads the installed application version name from Android's PackageManager.
///
/// Never throws: when the platform channel is unavailable (for example in
/// widget tests or on unsupported platforms) it resolves to
/// [kUnknownAppVersion] so the Settings screen always renders safely.

@ProviderFor(appVersion)
final appVersionProvider = AppVersionProvider._();

/// Reads the installed application version name from Android's PackageManager.
///
/// Never throws: when the platform channel is unavailable (for example in
/// widget tests or on unsupported platforms) it resolves to
/// [kUnknownAppVersion] so the Settings screen always renders safely.

final class AppVersionProvider
    extends $FunctionalProvider<AsyncValue<String>, String, FutureOr<String>>
    with $FutureModifier<String>, $FutureProvider<String> {
  /// Reads the installed application version name from Android's PackageManager.
  ///
  /// Never throws: when the platform channel is unavailable (for example in
  /// widget tests or on unsupported platforms) it resolves to
  /// [kUnknownAppVersion] so the Settings screen always renders safely.
  AppVersionProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appVersionProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appVersionHash();

  @$internal
  @override
  $FutureProviderElement<String> $createElement($ProviderPointer pointer) =>
      $FutureProviderElement(pointer);

  @override
  FutureOr<String> create(Ref ref) {
    return appVersion(ref);
  }
}

String _$appVersionHash() => r'6a4789642416402f0e8ea3944af6ae3e059570c9';
