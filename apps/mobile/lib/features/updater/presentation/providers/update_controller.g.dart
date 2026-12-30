// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'update_controller.dart';

// **************************************************************************
// RiverpodGenerator
// **************************************************************************

// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint, type=warning
/// Provides the native updater client.

@ProviderFor(appUpdater)
final appUpdaterProvider = AppUpdaterProvider._();

/// Provides the native updater client.

final class AppUpdaterProvider
    extends $FunctionalProvider<AppUpdater, AppUpdater, AppUpdater>
    with $Provider<AppUpdater> {
  /// Provides the native updater client.
  AppUpdaterProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'appUpdaterProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$appUpdaterHash();

  @$internal
  @override
  $ProviderElement<AppUpdater> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  AppUpdater create(Ref ref) {
    return appUpdater(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(AppUpdater value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<AppUpdater>(value),
    );
  }
}

String _$appUpdaterHash() => r'a2d97e2208da280f58b937ab095bb926cd41b832';

/// Provides app-private updater storage.

@ProviderFor(updaterStorage)
final updaterStorageProvider = UpdaterStorageProvider._();

/// Provides app-private updater storage.

final class UpdaterStorageProvider
    extends $FunctionalProvider<UpdaterStorage, UpdaterStorage, UpdaterStorage>
    with $Provider<UpdaterStorage> {
  /// Provides app-private updater storage.
  UpdaterStorageProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updaterStorageProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updaterStorageHash();

  @$internal
  @override
  $ProviderElement<UpdaterStorage> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  UpdaterStorage create(Ref ref) {
    return updaterStorage(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UpdaterStorage value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UpdaterStorage>(value),
    );
  }
}

String _$updaterStorageHash() => r'c44d0a949739ed10fea291b0f0b0e1809ce33046';

/// Provides the HTTP transport shared by the manifest fetcher and downloader.

@ProviderFor(updaterHttpTransport)
final updaterHttpTransportProvider = UpdaterHttpTransportProvider._();

/// Provides the HTTP transport shared by the manifest fetcher and downloader.

final class UpdaterHttpTransportProvider
    extends
        $FunctionalProvider<
          UpdaterHttpTransport,
          UpdaterHttpTransport,
          UpdaterHttpTransport
        >
    with $Provider<UpdaterHttpTransport> {
  /// Provides the HTTP transport shared by the manifest fetcher and downloader.
  UpdaterHttpTransportProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updaterHttpTransportProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updaterHttpTransportHash();

  @$internal
  @override
  $ProviderElement<UpdaterHttpTransport> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  UpdaterHttpTransport create(Ref ref) {
    return updaterHttpTransport(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UpdaterHttpTransport value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UpdaterHttpTransport>(value),
    );
  }
}

String _$updaterHttpTransportHash() =>
    r'474234d95140c1f0ee25c86220bc9f46cdfb441d';

/// Provides the three-mirror manifest fetcher.

@ProviderFor(updateManifestFetcher)
final updateManifestFetcherProvider = UpdateManifestFetcherProvider._();

/// Provides the three-mirror manifest fetcher.

final class UpdateManifestFetcherProvider
    extends
        $FunctionalProvider<
          UpdateManifestFetcher,
          UpdateManifestFetcher,
          UpdateManifestFetcher
        >
    with $Provider<UpdateManifestFetcher> {
  /// Provides the three-mirror manifest fetcher.
  UpdateManifestFetcherProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updateManifestFetcherProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updateManifestFetcherHash();

  @$internal
  @override
  $ProviderElement<UpdateManifestFetcher> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  UpdateManifestFetcher create(Ref ref) {
    return updateManifestFetcher(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UpdateManifestFetcher value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UpdateManifestFetcher>(value),
    );
  }
}

String _$updateManifestFetcherHash() =>
    r'b6761f33f5081faabf5e3405d9c59b5ff8b33a1c';

/// Provides the validated app-private manifest cache.

@ProviderFor(updateManifestCache)
final updateManifestCacheProvider = UpdateManifestCacheProvider._();

/// Provides the validated app-private manifest cache.

final class UpdateManifestCacheProvider
    extends
        $FunctionalProvider<
          UpdateManifestCache,
          UpdateManifestCache,
          UpdateManifestCache
        >
    with $Provider<UpdateManifestCache> {
  /// Provides the validated app-private manifest cache.
  UpdateManifestCacheProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updateManifestCacheProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updateManifestCacheHash();

  @$internal
  @override
  $ProviderElement<UpdateManifestCache> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  UpdateManifestCache create(Ref ref) {
    return updateManifestCache(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UpdateManifestCache value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UpdateManifestCache>(value),
    );
  }
}

String _$updateManifestCacheHash() =>
    r'17c838ef4789b694444e482ead490796cd21d0e0';

/// Provides the streaming, SHA-256-verifying APK downloader.

@ProviderFor(apkDownloader)
final apkDownloaderProvider = ApkDownloaderProvider._();

/// Provides the streaming, SHA-256-verifying APK downloader.

final class ApkDownloaderProvider
    extends $FunctionalProvider<ApkDownloader, ApkDownloader, ApkDownloader>
    with $Provider<ApkDownloader> {
  /// Provides the streaming, SHA-256-verifying APK downloader.
  ApkDownloaderProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'apkDownloaderProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$apkDownloaderHash();

  @$internal
  @override
  $ProviderElement<ApkDownloader> $createElement($ProviderPointer pointer) =>
      $ProviderElement(pointer);

  @override
  ApkDownloader create(Ref ref) {
    return apkDownloader(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(ApkDownloader value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<ApkDownloader>(value),
    );
  }
}

String _$apkDownloaderHash() => r'da765a58e9d6d159c402b827b3c65b7e24c4fe90';

/// Provides the clock used for the 24-hour update-check throttle.

@ProviderFor(updaterClock)
final updaterClockProvider = UpdaterClockProvider._();

/// Provides the clock used for the 24-hour update-check throttle.

final class UpdaterClockProvider
    extends
        $FunctionalProvider<
          DateTime Function(),
          DateTime Function(),
          DateTime Function()
        >
    with $Provider<DateTime Function()> {
  /// Provides the clock used for the 24-hour update-check throttle.
  UpdaterClockProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updaterClockProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updaterClockHash();

  @$internal
  @override
  $ProviderElement<DateTime Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  DateTime Function() create(Ref ref) {
    return updaterClock(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(DateTime Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<DateTime Function()>(value),
    );
  }
}

String _$updaterClockHash() => r'64314c82d85eb226cce13fe9ef061627af00b0f7';

/// Provides a connectivity probe for automatic versus manual update checks.
///
/// Fails open (`true`) when the connectivity plugin is unavailable so the
/// fetch itself decides; automatic checks still fail silently on network
/// errors.

@ProviderFor(updaterOnlineCheck)
final updaterOnlineCheckProvider = UpdaterOnlineCheckProvider._();

/// Provides a connectivity probe for automatic versus manual update checks.
///
/// Fails open (`true`) when the connectivity plugin is unavailable so the
/// fetch itself decides; automatic checks still fail silently on network
/// errors.

final class UpdaterOnlineCheckProvider
    extends
        $FunctionalProvider<
          Future<bool> Function(),
          Future<bool> Function(),
          Future<bool> Function()
        >
    with $Provider<Future<bool> Function()> {
  /// Provides a connectivity probe for automatic versus manual update checks.
  ///
  /// Fails open (`true`) when the connectivity plugin is unavailable so the
  /// fetch itself decides; automatic checks still fail silently on network
  /// errors.
  UpdaterOnlineCheckProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updaterOnlineCheckProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updaterOnlineCheckHash();

  @$internal
  @override
  $ProviderElement<Future<bool> Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Future<bool> Function() create(Ref ref) {
    return updaterOnlineCheck(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Future<bool> Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Future<bool> Function()>(value),
    );
  }
}

String _$updaterOnlineCheckHash() =>
    r'0a5365daf95b82a1c12a946f2451b5fc80f2a02f';

/// Runs startup reconciliation followed by the throttled update check with a
/// 10-second deadline.
///
/// Both controller operations share the serialized queue, so the check always
/// observes the reconciled state. The task is fire-and-forget from
/// `AppShell` after the first frame.

@ProviderFor(updaterStartupTask)
final updaterStartupTaskProvider = UpdaterStartupTaskProvider._();

/// Runs startup reconciliation followed by the throttled update check with a
/// 10-second deadline.
///
/// Both controller operations share the serialized queue, so the check always
/// observes the reconciled state. The task is fire-and-forget from
/// `AppShell` after the first frame.

final class UpdaterStartupTaskProvider
    extends
        $FunctionalProvider<
          Future<void> Function(),
          Future<void> Function(),
          Future<void> Function()
        >
    with $Provider<Future<void> Function()> {
  /// Runs startup reconciliation followed by the throttled update check with a
  /// 10-second deadline.
  ///
  /// Both controller operations share the serialized queue, so the check always
  /// observes the reconciled state. The task is fire-and-forget from
  /// `AppShell` after the first frame.
  UpdaterStartupTaskProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updaterStartupTaskProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updaterStartupTaskHash();

  @$internal
  @override
  $ProviderElement<Future<void> Function()> $createElement(
    $ProviderPointer pointer,
  ) => $ProviderElement(pointer);

  @override
  Future<void> Function() create(Ref ref) {
    return updaterStartupTask(ref);
  }

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(Future<void> Function() value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<Future<void> Function()>(value),
    );
  }
}

String _$updaterStartupTaskHash() =>
    r'b043359afff7184545e6cf997396faaacc38ac57';

/// Orchestrates update checks, downloads, verification, installs, and startup
/// reconciliation per `UPDATER_ROADMAP.md` $3.4.
///
/// Every operation runs through one serialized queue. Checks, downloads, and
/// installs are single-flight so repeated taps are no-ops. Cancellation flips
/// the active download token immediately and then waits for the serialized
/// operation to clean up.

@ProviderFor(UpdateController)
final updateControllerProvider = UpdateControllerProvider._();

/// Orchestrates update checks, downloads, verification, installs, and startup
/// reconciliation per `UPDATER_ROADMAP.md` $3.4.
///
/// Every operation runs through one serialized queue. Checks, downloads, and
/// installs are single-flight so repeated taps are no-ops. Cancellation flips
/// the active download token immediately and then waits for the serialized
/// operation to clean up.
final class UpdateControllerProvider
    extends $NotifierProvider<UpdateController, UpdateState> {
  /// Orchestrates update checks, downloads, verification, installs, and startup
  /// reconciliation per `UPDATER_ROADMAP.md` $3.4.
  ///
  /// Every operation runs through one serialized queue. Checks, downloads, and
  /// installs are single-flight so repeated taps are no-ops. Cancellation flips
  /// the active download token immediately and then waits for the serialized
  /// operation to clean up.
  UpdateControllerProvider._()
    : super(
        from: null,
        argument: null,
        retry: null,
        name: r'updateControllerProvider',
        isAutoDispose: false,
        dependencies: null,
        $allTransitiveDependencies: null,
      );

  @override
  String debugGetCreateSourceHash() => _$updateControllerHash();

  @$internal
  @override
  UpdateController create() => UpdateController();

  /// {@macro riverpod.override_with_value}
  Override overrideWithValue(UpdateState value) {
    return $ProviderOverride(
      origin: this,
      providerOverride: $SyncValueProvider<UpdateState>(value),
    );
  }
}

String _$updateControllerHash() => r'1a4755bb027868fe7ff40a093895aacd87870688';

/// Orchestrates update checks, downloads, verification, installs, and startup
/// reconciliation per `UPDATER_ROADMAP.md` $3.4.
///
/// Every operation runs through one serialized queue. Checks, downloads, and
/// installs are single-flight so repeated taps are no-ops. Cancellation flips
/// the active download token immediately and then waits for the serialized
/// operation to clean up.

abstract class _$UpdateController extends $Notifier<UpdateState> {
  UpdateState build();
  @$mustCallSuper
  @override
  WhenComplete runBuild() {
    final ref = this.ref as $Ref<UpdateState, UpdateState>;
    final element =
        ref.element
            as $ClassProviderElement<
              AnyNotifier<UpdateState, UpdateState>,
              UpdateState,
              Object?,
              Object?
            >;
    return element.handleCreate(ref, build);
  }
}
