// SPDX-License-Identifier: GPL-3.0-or-later

import 'dart:async';
import 'dart:convert';

import 'package:config_parser/config_parser.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:core_domain/core_domain.dart'
    show ConnectionState, Disconnected, ServerProfile, TrafficStats;
import 'package:core_vpn_engine/core_vpn_engine.dart';
import 'package:easy_localization/easy_localization.dart';
// Flutter's own `ConnectionState` (from `package:flutter/src/widgets/async.dart`)
// collides by name with `core_domain`'s; hide Flutter's so the domain type is
// unambiguous throughout this harness.
import 'package:flutter/material.dart' hide ConnectionState;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mobile/core/data/repositories/app_preferences_repository.dart';
import 'package:mobile/core/network/network_status_provider.dart';
import 'package:mobile/core/providers/app_preferences_provider.dart';
import 'package:mobile/core/providers/server_profile_repository_provider.dart';
import 'package:mobile/core/providers/subscription_fetcher_provider.dart';
import 'package:mobile/core/providers/vpn_engine_provider.dart';
import 'package:mobile/features/connection/domain/entities/saved_server.dart';
import 'package:mobile/features/connection/domain/repositories/server_profile_repository.dart';
import 'package:mobile/features/connection/domain/usecases/build_server_profile.dart';
import 'package:mobile/features/servers/domain/entities/subscription_metadata.dart';
import 'package:mobile/features/servers/presentation/providers/built_in_directory_sync_provider.dart';
import 'package:mobile/features/updater/presentation/providers/update_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_utils/shared_utils.dart' show Err, Ok, Result;

/// Initializes easy_localization's device-locale storage for a test file.
///
/// `EasyLocalization` reads a persisted locale during `initState`. Without
/// this the controller throws
/// `LateInitializationError: Field '_deviceLocale' has not been
/// initialized.` Call from a `setUpAll` in any test that pumps an
/// `EasyLocalization` widget; it is the test-side equivalent of
/// `await EasyLocalization.ensureInitialized()` in `main()`.
Future<void> initTestLocalization() async {
  TestWidgetsFlutterBinding.ensureInitialized();
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'),
        (MethodCall call) async => <String>['wifi'],
      );
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity_status'),
        (MethodCall call) async => null,
      );
  // `ensureInitialized()` reads the persisted locale through
  // `shared_preferences`, whose platform channel has no implementation in
  // `flutter test`; without this mock it throws
  // `MissingPluginException(No implementation found for method getAll ...)`.
  SharedPreferences.setMockInitialValues(<String, Object>{});
  await EasyLocalization.ensureInitialized();
}

/// In-memory [AssetLoader] backed by literal maps.
///
/// The production loader reads `assets/translations/*.json` through
/// `rootBundle`, which is not populated inside `flutter test`. Using an
/// in-memory loader keeps widget tests hermetic (no filesystem, no asset
/// bundle) while still exercising the real `.tr()` lookup path.
///
/// The English map below is a deliberate, minimal duplicate of
/// `assets/translations/en.json`. A dedicated test asserts the two agree,
/// so this cannot silently drift from the real asset.
class TestAssetLoader extends AssetLoader {
  TestAssetLoader({Map<String, Map<String, dynamic>>? translations})
    : _translations = translations ?? {'en': testEnglishTranslations()};

  final Map<String, Map<String, dynamic>> _translations;

  @override
  Future<Map<String, dynamic>> load(String path, Locale locale) async {
    final key = locale.languageCode;
    final data = _translations[key] ?? _translations['en'];
    if (data == null) {
      throw FlutterError('No test translations for locale "$key".');
    }
    return data;
  }
}

/// A controllable [VpnEngine] fake for widget tests.
///
/// Deliberately **not** `MockVpnEngine`: that class simulates transitions on
/// internal timers, so a test would have to sleep for real time to observe
/// `Connecting`/`Connected`. This fake lets a test push an exact state
/// synchronously, so every assertion is deterministic and no test depends on
/// wall-clock timing.
///
/// It also records every `start`/`stop` call, which is how the "exactly once
/// per tap" acceptance criterion is verified.
class FakeVpnEngine implements VpnEngine {
  final StreamController<ConnectionState> _stateController =
      StreamController<ConnectionState>.broadcast();
  final StreamController<TrafficStats> _statsController =
      StreamController<TrafficStats>.broadcast();
  final StreamController<String> _logController =
      StreamController<String>.broadcast();

  /// Every profile passed to [start], in call order.
  final List<ServerProfile> startCalls = <ServerProfile>[];

  /// How many times [stop] was called.
  int stopCalls = 0;

  /// How many times [prepare] was called.
  int prepareCalls = 0;

  /// The last state pushed via [emit].
  ConnectionState lastState = const Disconnected();

  @override
  Stream<ConnectionState> get connectionState => _stateController.stream;

  @override
  Stream<TrafficStats> get trafficStats => _statsController.stream;

  @override
  Stream<String> get logEvents => _logController.stream;

  /// Pushes [log] to every listener of [logEvents].
  void emitLog(String log) => _logController.add(log);

  /// Pushes [state] to every listener of [connectionState].
  void emit(ConnectionState state) {
    lastState = state;
    _stateController.add(state);
  }

  /// Pushes a traffic snapshot to every listener of [trafficStats].
  void emitStats(TrafficStats stats) => _statsController.add(stats);

  /// Pushes an error to [trafficStats] only, leaving [connectionState]
  /// untouched — the Invariant 2 "independent failure domains" contract.
  void emitStatsError(Object error) => _statsController.addError(error);

  @override
  Future<VpnCommandResult> start(ServerProfile profile) async {
    startCalls.add(profile);
    // Always "accepted": this fake is here to prove the UI does NOT treat
    // acceptance as connection, so it must hand back the accepting result
    // while emitting no transition at all.
    return const VpnCommandAccepted();
  }

  @override
  Future<VpnCommandResult> stop() async {
    stopCalls++;
    return const VpnCommandAccepted();
  }

  @override
  Future<ConnectionState> getStatus() async => lastState;

  /// Consent is always already held in tests: this fake exists to drive UI
  /// state transitions deterministically, and there is no Android consent
  /// dialog to model. Recorded like `stopCalls` so a test can assert the
  /// widget layer actually asked for consent before starting.
  @override
  Future<VpnCommandResult> prepare() async {
    prepareCalls++;
    return const VpnCommandAccepted();
  }

  /// Releases both controllers.
  Future<void> dispose() async {
    await _stateController.close();
    await _statsController.close();
  }
}

/// A valid VLESS URI. The UUID and host are fake; only the shape matters.
// TEMP-ARTIFACT: Hardcoded test URI from P3-T15 scaffolding.
// Phase 5 will introduce dynamic server profiles.
const String validVlessUri =
    'vless://11111111-2222-3333-4444-555555555555@example.com:443#My%20Server';

/// A valid Shadowsocks URI (userinfo form).
const String validShadowsocksUri =
    'ss://YWVzLTI1Ni1nY206c2VjcmV0cHc=@example.com:8388#SS%20Node';

/// A valid Trojan URI.
const String validTrojanUri =
    'trojan://mypassword@example.com:443#Trojan%20Node';

/// In-memory saved server record used by test doubles.
class SavedServerRecord {
  const SavedServerRecord({
    required this.id,
    required this.sourceUri,
    required this.addedAt,
  });

  final String id;
  final String sourceUri;
  final DateTime addedAt;
}

/// An in-memory data source for tests.
///
/// Used so persistence behaviour is asserted without a platform channel, and so
/// a "restart" can be simulated by building a second repository over the same
/// backing list.
class FakeServerProfileDataSource {
  /// Creates a data source seeded with [initial].
  FakeServerProfileDataSource([List<SavedServerRecord>? initial])
    : records = <SavedServerRecord>[...?initial],
      savedProfiles = <ServerProfile>[],
      subscriptions = <SubscriptionMetadata>[];

  /// The records currently held. Survives a "restart" by being shared.
  final List<SavedServerRecord> records;

  /// In-memory server profiles saved via repository.
  final List<ServerProfile> savedProfiles;

  /// In-memory subscriptions saved via repository.
  final List<SubscriptionMetadata> subscriptions;
}

/// A test-only in-memory [ServerProfileRepository] implementation for widget
/// tests, allowing simulated app restarts via shared
/// [FakeServerProfileDataSource].
class FakeServerProfileRepository implements ServerProfileRepository {
  FakeServerProfileRepository(FakeServerProfileDataSource dataSource)
    : _dataSource = dataSource;

  final FakeServerProfileDataSource _dataSource;
  static const BuildServerProfile _buildProfile = BuildServerProfile();

  @override
  Future<List<SavedServer>> loadServers() async {
    final result = <SavedServer>[];
    for (final record in _dataSource.records) {
      final parsed = _buildProfile(
        uri: record.sourceUri,
        id: record.id,
        addedAt: record.addedAt,
      );
      switch (parsed) {
        case Ok(:final value):
          result.add(SavedServerProfile(value));
        case Err(:final error):
          result.add(SavedServerBroken(id: record.id, reason: error.message));
      }
    }
    for (final profile in _dataSource.savedProfiles) {
      result.add(SavedServerProfile(profile));
    }
    return result;
  }

  @override
  Future<void> addServer(String sourceUri) async {
    final id = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    _dataSource.records.add(
      SavedServerRecord(id: id, sourceUri: sourceUri, addedAt: DateTime.now()),
    );
  }

  @override
  Future<void> removeServer(String id) async {
    _dataSource.records.removeWhere((r) => r.id == id);
    _dataSource.savedProfiles.removeWhere((p) => p.id == id);
  }

  @override
  Future<List<ServerProfile>> getAll() async {
    final servers = await loadServers();
    return servers
        .whereType<SavedServerProfile>()
        .map((s) => s.profile)
        .toList(growable: false);
  }

  @override
  Future<ServerProfile?> getById(String id) async {
    final all = await getAll();
    for (final p in all) {
      if (p.id == id) return p;
    }
    return null;
  }

  @override
  Future<void> save(ServerProfile profile) async {
    _dataSource.records.removeWhere((r) => r.id == profile.id);
    _dataSource.savedProfiles.removeWhere((p) => p.id == profile.id);
    _dataSource.savedProfiles.add(profile);
  }

  @override
  Future<void> delete(String id) => removeServer(id);

  @override
  Future<List<SubscriptionMetadata>> getAllSubscriptions() async =>
      List.unmodifiable(_dataSource.subscriptions);

  @override
  Future<SubscriptionMetadata?> getSubscriptionById(String id) async {
    for (final s in _dataSource.subscriptions) {
      if (s.id == id) return s;
    }
    return null;
  }

  @override
  Future<void> saveSubscription(SubscriptionMetadata subscription) async {
    _dataSource.subscriptions.removeWhere((s) => s.id == subscription.id);
    _dataSource.subscriptions.add(subscription);
  }

  @override
  Future<void> saveSubscriptionWithProfiles(
    SubscriptionMetadata subscription,
    List<ServerProfile> profiles,
  ) async {
    _dataSource.subscriptions.removeWhere((s) => s.id == subscription.id);
    _dataSource.subscriptions.add(subscription);
    for (final profile in profiles) {
      _dataSource.records.removeWhere((r) => r.id == profile.id);
      _dataSource.savedProfiles.removeWhere((p) => p.id == profile.id);
      _dataSource.savedProfiles.add(profile);
    }
  }

  @override
  Future<void> replaceSubscriptionProfiles(
    SubscriptionMetadata subscription,
    List<ServerProfile> newProfiles,
  ) async {
    final oldSub = await getSubscriptionById(subscription.id);
    final oldAssociated = oldSub?.associatedServerIds ?? const <String>[];

    _dataSource.subscriptions.removeWhere((s) => s.id == subscription.id);
    _dataSource.subscriptions.add(subscription);

    _dataSource.savedProfiles.removeWhere(
      (p) =>
          p.subscriptionId == subscription.id || oldAssociated.contains(p.id),
    );
    _dataSource.records.removeWhere((r) => oldAssociated.contains(r.id));

    _dataSource.savedProfiles.addAll(newProfiles);
  }

  @override
  Future<void> deleteSubscription(String id) async {
    _dataSource.subscriptions.removeWhere((s) => s.id == id);
  }

  @override
  Future<void> deleteSubscriptionCascade(String subscriptionId) async {
    final oldSub = await getSubscriptionById(subscriptionId);
    final oldAssociated = oldSub?.associatedServerIds ?? const <String>[];

    _dataSource.subscriptions.removeWhere((s) => s.id == subscriptionId);
    _dataSource.savedProfiles.removeWhere(
      (p) => p.subscriptionId == subscriptionId || oldAssociated.contains(p.id),
    );
    _dataSource.records.removeWhere((r) => oldAssociated.contains(r.id));
  }
}

/// Simplified camera permission status (test-local helper).
enum CameraPermissionStatus {
  /// Permission has been granted.
  granted,

  /// Permission has been denied, but may be prompted again.
  denied,

  /// Permission has been permanently denied.
  permanentlyDenied,
}

/// Abstract contract for camera permission checks (test-local).
abstract interface class CameraPermissionService {
  /// Checks current camera permission status.
  Future<CameraPermissionStatus> checkStatus();

  /// Requests camera permission from the platform.
  Future<CameraPermissionStatus> requestPermission();

  /// Opens system app settings.
  Future<bool> openSettings();
}

/// Callback type for injecting a mock scanner in hermetic widget tests.
typedef QrScannerBuilder = Widget Function(
  BuildContext context,
  Future<void> Function(String rawValue) onDetect,
);

/// Test-local provider exposing the current [CameraPermissionService].
final Provider<CameraPermissionService> cameraPermissionServiceProvider =
    Provider<CameraPermissionService>((ref) {
      return const FakeCameraPermissionService();
    });

/// Test-local provider to override the camera scanner widget in tests.
final Provider<QrScannerBuilder?> qrScannerBuilderProvider =
    Provider<QrScannerBuilder?>((ref) => null);

/// A controllable [CameraPermissionService] fake for widget tests.
class FakeCameraPermissionService implements CameraPermissionService {
  /// Creates a fake camera permission service.
  const FakeCameraPermissionService({
    this.status = CameraPermissionStatus.granted,
    this.openSettingsResult = true,
  });

  /// The status returned by [checkStatus] and [requestPermission].
  final CameraPermissionStatus status;

  /// The value returned by [openSettings].
  final bool openSettingsResult;

  @override
  Future<CameraPermissionStatus> checkStatus() async => status;

  @override
  Future<CameraPermissionStatus> requestPermission() async => status;

  @override
  Future<bool> openSettings() async => openSettingsResult;
}

/// Deterministic offline fetcher for the built-in server directory.
///
/// Every widget test installs this override, so no test can ever reach the
/// network, hang on a socket, or depend on a live GitHub feed.
Future<Result<String, ConfigParseError>> offlineDirectoryFetcher(
  Uri uri,
) async => const Err<String, ConfigParseError>(
  NetworkFailureError('network access is disabled in widget tests'),
);

/// Builds a [ServerProfileRepository] over [dataSource].
ServerProfileRepository buildRepository(
  FakeServerProfileDataSource dataSource,
) => FakeServerProfileRepository(dataSource);

/// Fake implementation of [ConnectivitySource] for hermetic testing.
class FakeConnectivitySource implements ConnectivitySource {
  FakeConnectivitySource({this.initial = const [ConnectivityResult.wifi]})
    : _controller = StreamController<List<ConnectivityResult>>.broadcast();

  final List<ConnectivityResult> initial;
  final StreamController<List<ConnectivityResult>> _controller;

  @override
  Future<List<ConnectivityResult>> checkConnectivity() => Future.value(initial);

  @override
  Stream<List<ConnectivityResult>> get onConnectivityChanged =>
      _controller.stream;

  void emit(List<ConnectivityResult> results) => _controller.add(results);

  Future<void> dispose() => _controller.close();
}

/// Riverpod overrides that resolve the saved-server list from [dataSource]
/// and camera permission from [cameraPermissionService].
///
/// Returns `List<Object>` (not `List<Override>`) because the harness cannot
/// name `Override` — see [localizedApp].
List<Object> repositoryOverride([
  FakeServerProfileDataSource? dataSource,
  CameraPermissionService? cameraPermissionService,
  ConnectivitySource? connectivitySource,
]) => [
  serverProfileRepositoryProvider.overrideWith(
    (ref) async => buildRepository(dataSource ?? FakeServerProfileDataSource()),
  ),
  cameraPermissionServiceProvider.overrideWithValue(
    cameraPermissionService ?? const FakeCameraPermissionService(),
  ),
  connectivitySourceProvider.overrideWithValue(
    connectivitySource ?? FakeConnectivitySource(),
  ),
  builtInFeedFetcherProvider.overrideWithValue(offlineDirectoryFetcher),
];

/// Pumps [app] with a `ProviderScope` that overrides the engine, the
/// profile repository, and camera permissions, plus the real localization.
Future<void> pumpConnectionApp(
  WidgetTester tester,
  Widget app, {
  required VpnEngine engine,
  FakeServerProfileDataSource? dataSource,
  CameraPermissionService? cameraPermissionService,
  QrScannerBuilder? scannerBuilder,
  SubscriptionFetcher? subscriptionFetcher,
  ServerProfileRepository? repository,
  AppPreferencesRepository? preferencesRepository,
  ConnectivitySource? connectivitySource,
}) async {
  await tester.pumpWidget(
    localizedApp(
      overrides: [
        vpnEngineProvider.overrideWithValue(engine),
        serverProfileRepositoryProvider.overrideWith(
          (ref) async =>
              repository ??
              buildRepository(dataSource ?? FakeServerProfileDataSource()),
        ),
        cameraPermissionServiceProvider.overrideWithValue(
          cameraPermissionService ?? const FakeCameraPermissionService(),
        ),
        connectivitySourceProvider.overrideWithValue(
          connectivitySource ?? FakeConnectivitySource(),
        ),
        qrScannerBuilderProvider.overrideWithValue(scannerBuilder),
        if (subscriptionFetcher != null)
          subscriptionFetcherProvider.overrideWithValue(subscriptionFetcher),
        if (preferencesRepository != null)
          appPreferencesRepositoryProvider.overrideWithValue(
            preferencesRepository,
          ),
        // Hermetic by default: the built-in directory never fetches for real.
        builtInFeedFetcherProvider.overrideWithValue(offlineDirectoryFetcher),
      ],
      child: app,
    ),
  );
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pumpAndSettle();
}

/// Pumps [app] with the same overrides but no router, for widget-level tests.
Future<void> pumpConnectionMaterialApp(
  WidgetTester tester,
  Widget app, {
  required VpnEngine engine,
  FakeServerProfileDataSource? dataSource,
  CameraPermissionService? cameraPermissionService,
  QrScannerBuilder? scannerBuilder,
  SubscriptionFetcher? subscriptionFetcher,
  ConnectivitySource? connectivitySource,
  AppPreferencesRepository? preferencesRepository,
}) async {
  await pumpConnectionApp(
    tester,
    localizedMaterialApp(home: app),
    engine: engine,
    dataSource: dataSource,
    cameraPermissionService: cameraPermissionService,
    scannerBuilder: scannerBuilder,
    subscriptionFetcher: subscriptionFetcher,
    connectivitySource: connectivitySource,
    preferencesRepository: preferencesRepository,
  );
}

/// The translations that [TestAssetLoader] serves, for drift assertions.
Map<String, dynamic> testEnglishTranslations() => const {
  'app_title': 'Brick VPN',
  'onboarding': {
    'skip': 'Skip',
    'back': 'Back',
    'next': 'Continue',
    'get_started': 'Start using Brick',
    'step_indicator': '{current} / {total}',
    'step1_kicker': 'Open-source privacy',
    'step1_title_line1': 'Privacy built',
    'step1_title_line2': 'brick by brick.',
    'step1_subtitle':
        'Free servers to explore. Your profiles stay encrypted on this phone.',
    'badge_open_source': 'OPEN SOURCE',
    'badge_privacy': 'PRIVACY',
    'badge_free_servers': 'FREE SERVERS',
    'language_label': 'Language',
    'language_hint': 'APPLIES INSTANTLY',
    'lang_en': 'English',
    'lang_fa': 'فارسی',
    'step1_note': 'SKIP STARTS WITH SMART DEFAULTS · CHANGE ANYTIME',
    'step2_kicker': 'Appearance & privacy',
    'step2_title': 'Make it feel right.',
    'step2_subtitle':
        'Pick a look. System follows your device. Brick updates instantly '
        'and remembers it on this phone.',
    'theme_label': 'Theme',
    'theme_system': 'System',
    'theme_system_sub': 'Follows device',
    'theme_dark': 'Dark',
    'theme_dark_sub': 'Obsidian',
    'theme_light': 'Light',
    'theme_light_sub': 'Ceramic',
    'privacy_label': 'Privacy',
    'privacy_health_title': 'Anonymous server health',
    'optional_badge': 'OPTIONAL',
    'privacy_health_body':
        'Share coarse server reachability and latency. Never browsing, IP, '
        'or device IDs.',
    'privacy_policy_link': 'Privacy policy',
    'health_off': 'OFF BY DEFAULT · NO DATA SENT',
    'health_on': 'ON · ANONYMOUS DATA ONLY',
    'step2_note': 'YOUR LOOK IS SAVED LOCALLY',
    'step3_kicker': 'Privacy & readiness',
    'step3_title': 'Privacy, on your terms.',
    'step3_subtitle':
        'Two optional choices. Brick works without either — and nothing is '
        'preselected.',
    'vpn_title': 'VPN connection permission',
    'one_time_badge': 'ONE-TIME',
    'vpn_body':
        'Android asks the first time you tap Connect. Grant it to create '
        'the VPN tunnel; you can cancel.',
    'vpn_foot': 'ASKED ON FIRST CONNECT · SAFE TO SKIP',
    'vpn_allow': 'Allow VPN',
    'vpn_allowed': 'Allowed',
    'battery_title': 'Keep Brick connected',
    'battery_body':
        'Android may pause background connections. Allow unrestricted '
        'battery use for reliable reconnects.',
    'battery_foot': 'OPENS ANDROID SETTINGS · TAP ONLY',
    'battery_open': 'Open settings',
    'battery_allowed': 'Allowed',
    'perm_note_bold': 'VPN permission comes later.',
    'perm_note_body':
        'Android asks when you tap Connect for the first time. You can '
        'cancel then.',
    'step3_note': 'NO PRESELECTED CONSENT · CHANGE ANYTIME',
  },
  'navigation': {
    'home': 'Home',
    'servers': 'Servers',
    'logs': 'Logs',
    'settings': 'Settings',
  },
  'servers': {
    'title': 'Servers',
    'placeholder': 'Server list will appear here',
    'empty_title': 'No servers added yet',
    'empty_subtitle':
        "Servers sync automatically from Brick VPN's official directory. Tap "
        'Update Servers to retry.',
    'standalone_section': 'Standalone Servers',
    'subscription_section': 'Subscription Servers',
    'standalone_badge': 'Standalone',
    'subscription_badge': 'Subscription',
    'edit': 'Edit',
    'duplicate': 'Duplicate',
    'refresh_subscription': 'Refresh Subscription',
    'delete_subscription': 'Delete Subscription',
    'delete_server_title': 'Delete Server',
    'delete_server_message': 'Are you sure you want to delete this server?',
    'delete_subscription_title': 'Delete Subscription',
    'delete_subscription_message':
        'Are you sure you want to delete this subscription and all its '
        'servers?',
    'confirm_delete': 'Delete',
    'cancel': 'Cancel',
    'save': 'Save',
    'edit_server_title': 'Edit Server',
    'server_name': 'Server Name',
    'replacement_uri': 'Replacement URI (optional)',
    'replacement_uri_hint': 'Paste replacement configuration link',
    'copy_suffix': '{name} (Copy)',
    'name_required': 'Server name cannot be empty',
    'storage_error': 'Failed to save server changes to local storage',
    'read_only_error':
        'Subscription servers are read-only. Duplicate as standalone to edit.',
    'update_servers': 'Update Servers',
    'updating_servers': 'Updating...',
    'search_hint': 'Search location or Auto...',
    'smart_auto_title': 'Auto',
    'smart_auto_subtitle': 'Based on your network',
    'country_auto_clean_subtitle': 'Auto-selects best server',
    'smart_auto_connected_country': 'Connected via {country}',
    'no_matches_title': 'No matching servers',
    'clear_search': 'Clear search',
    'active_spotlight_label': 'Active Server',
    'locations_title': 'Locations',
    'other_locations': 'Other Locations',
    'location_available': 'Available',
    'disclosure_title': 'Sync Server Directory',
    'disclosure_body':
        'Brick VPN can fetch encrypted server configurations from a remote '
        'feed when you request an update. No personal data or browsing '
        'history is ever sent; anonymous server-health diagnostics are off '
        'by default.',
    'disclosure_point_encrypted':
        'All tunnels use end-to-end encrypted protocols',
    'disclosure_point_zero_telemetry':
        'Zero ads, zero trackers; diagnostics off by default',
    'disclosure_point_local_storage':
        'Saved profiles are encrypted locally on-device',
    'disclosure_accept': 'Continue & Sync',
    'disclosure_cancel': 'Not Now',
    'sync_in_progress': 'Updating server directory...',
    'sync_success': 'Server directory updated — {count} servers',
    'sync_failed_offline':
        "Couldn't reach the server directory. Check your connection and try "
        'again.',
    'sync_cached_notice': 'Showing servers saved on this device.',
    'temporarily_unavailable_network':
        'Temporarily unavailable on this network',
    'route_radar_title': 'Route Radar',
    'route_radar_faster': 'Faster',
    'route_radar_selected': 'Selected',
    'route_radar_tested_count': 'Testing {done} of {total}',
    'route_radar_badge_active': 'ACTIVE',
    'route_radar_badge_saved': 'SAVED',
    'top_routes_title': 'Top Routes',
    'route_radar_more': '+{more} more · {timeout} timed out',
    'smart_auto_caption': 'SMART AUTO',
    'smart_auto_badge_recommended': 'RECOMMENDED',
    'smart_auto_badge_active': 'ACTIVE',
    'smart_auto_badge_connected': 'CONNECTED',
    'status_connected': 'Connected',
    'status_disconnected': 'Disconnected',
    'sort_fastest': 'Fastest',
    'sort_az': 'A–Z',
    'subscriptions_title': 'Subscriptions',
    'subscription_meta': '{count} servers · Updated {when}',
    'subscription_servers': '{count} servers',
    'subscription_server_one': '1 server',
    'time_just_now': 'just now',
    'time_minutes_ago': '{count}m ago',
    'time_hours_ago': '{count}h ago',
    'time_days_ago': '{count}d ago',
    'broken_section_title': 'Unreadable servers',
  },
  'home': {
    'title': 'Brick VPN',
    'label': 'Home',
    'heading_line1': 'Connect to',
    'heading_line2': 'Network',
    'time_label': 'Time',
    'session_label': 'SESSION',
    'chip_connect': 'Connect',
    'location_label': 'Location',
    'proxy_sharing_title': 'PROXY SHARING',
    'proxy_badge_on': 'ACTIVE',
    'proxy_badge_off': 'OFF',
    'proxy_badge_lan': 'LAN',
    'proxy_connect_vpn_first': 'Connect VPN first',
    'proxy_runs_while_vpn_on': 'Proxy runs while the VPN is on',
    'proxy_share_this_vpn': 'Share this VPN',
    'proxy_share_desc': 'Use it from other apps or devices',
    'proxy_turn_on': 'Turn on',
    'proxy_vpn_off': 'VPN off',
    'proxy_copy': 'Copy',
    'proxy_manage': 'Manage',
    'proxy_copied': 'Copied {address}',
    'proxy_copied_generic': 'Copied',
    'proxy_protocols': 'SOCKS5 · HTTP',
    'proxy_protocols_auth': 'SOCKS5 · HTTP · AUTH',
    'proxy_status_live': 'Sharing on this phone',
    'proxy_status_lan': 'Sharing on your Wi-Fi',
    'proxy_addr_caption': 'PROXY ADDRESS',
    'proxy_credentials_caption': 'CREDENTIALS',
    'proxy_socks': 'SOCKS5',
    'proxy_http': 'HTTP',
    'proxy_auth': 'AUTH',
    'proxy_close': 'Close',
    'proxy_sheet_title': 'Proxy Sharing',
    'proxy_share_proxy': 'Share proxy',
    'proxy_share_proxy_sub': 'Local apps can use this address',
    'proxy_share_proxy_sub_off': 'Connect the VPN first',
    'proxy_port': 'Port',
    'proxy_port_sub': 'SOCKS5 and HTTP share one port',
    'proxy_port_in_use': 'This port is in use. Try another one.',
    'proxy_port_range': 'Enter a port between 1024 and 65535.',
    'proxy_apply_failed':
        "Couldn't apply the proxy change. "
        'The previous setting is still active.',
    'proxy_allow_lan': 'Allow LAN connections',
    'proxy_allow_lan_sub': 'Other devices on this Wi-Fi can connect',
    'proxy_require_auth': 'Require username & password',
    'proxy_require_auth_sub': 'Other devices must sign in to connect',
    'proxy_lan_warning':
        'Only on networks you trust. '
        'Other devices must enter the username and password below.',
    'proxy_lan_warning_open':
        'Only on networks you trust. '
        'Anyone on this Wi-Fi can use your proxy without a password.',
    'proxy_username': 'Username',
    'proxy_password': 'Password',
    'proxy_credentials_required': "Username and password can't be empty.",
    'proxy_regenerate': 'Regenerate password',
    'proxy_new_password': 'New password generated',
    'proxy_not_sharing': 'Not sharing',
    'proxy_vpn_is_off': 'VPN is off',
    'proxy_sheet_note':
        'The proxy runs while the VPN is connected. '
        'Apps on this phone use 127.0.0.1; other devices use the LAN address.',
    'proxy_sheet_note_vpn_off':
        'Connect the VPN first. '
        'The proxy runs while the VPN is connected.',
    'proxy_done': 'Done',
    'go_to_settings': 'Go to Settings',
    'active_server': 'Active Server',
    'active_server_prefix': 'Active: {name}',
    'tap_to_connect': 'Connect',
    'tap_to_disconnect': 'Disconnect',
    'tap_to_cancel': 'Cancel',
    'tap_to_unblock': 'Unblock',
    'select_server_hint': 'Select',
    'location_best_available': 'Best available server',
    'location_country_auto': 'Best server in this location',
    'smart_auto_connected_country': 'Connected via {country}',
    'choose_server_subtitle':
        'Pick a location from the Servers tab to start a secure tunnel.',
    'browse_servers': 'Browse Servers',
    'orb_status_kill_switch': 'Traffic Blocked',
  },
  'settings': {
    'title': 'Settings',
    'label': 'Settings',
    'status_connected': 'Connected · {country}',
    'language': 'Language',
    'theme': 'Theme',
    'theme_system': 'System',
    'theme_light': 'Light',
    'theme_dark': 'Dark',
    'theme_sheet_sub_system': 'Follows Android setting',
    'theme_sheet_sub_light': 'Always light',
    'theme_sheet_sub_dark': 'Always dark',
    'lang_en': 'English',
    'lang_fa': 'فارسی',
    'lang_en_subtitle': 'انگلیسی',
    'lang_fa_subtitle': 'Persian',
    'live_logs': 'Live Logs',
    'live_logs_subtitle': 'Real-time diagnostic logs',
    'auto_reconnect': 'Auto-Reconnect',
    'auto_reconnect_subtitle': 'Automatically reconnect on network changes',
    'kill_switch': 'Kill Switch',
    'kill_switch_subtitle': 'Block internet traffic if VPN drops unexpectedly',
    'battery_optimization': 'Battery Optimization',
    'battery_optimization_optimized': 'Optimized — Android may pause the VPN',
    'battery_optimization_unrestricted':
        'Unrestricted — VPN stays on in background',
    'battery_optimization_status_checking': 'Checking your system setting…',
    'battery_pill_not_allowed': 'Not allowed',
    'battery_pill_checking': 'Checking…',
    'battery_pill_allowed': 'Allowed',
    'no_logs': 'No log entries yet',
    'section_connection': 'Connection & Resilience',
    'section_appearance': 'Appearance & Language',
    'section_diagnostics': 'Diagnostics',
    'section_about': 'About',
    'privacy_policy': 'Privacy Policy',
    'privacy_policy_subtitle':
        'No ads, no trackers, diagnostics off by default',
    'privacy_chip_no_ads': 'No ads',
    'privacy_chip_no_trackers': 'No trackers',
    'privacy_chip_no_analytics': 'No analytics',
    'privacy_policy_body':
        'Brick VPN collects no personal data, browsing history, DNS queries, '
        'or analytics on any plan. The Free plan needs no account. Anonymous '
        'server health diagnostics are off by default; if you turn them on, '
        'only a hashed server identifier, reachability, latency, coarse '
        'network class, and an hour-bucketed timestamp leave your device. If '
        'an optional Brick Pro plan launches later, only a minimal account '
        'identifier and subscription entitlement status would be stored, and '
        'this policy would be updated before then. Server configurations stay '
        'encrypted on your device using Android Keystore.',
    'anonymous_probe': 'Anonymous Server Health Diagnostics',
    'anonymous_probe_short': 'Off by default · anonymous',
    'anonymous_sheet_lead':
        'Off by default. When enabled, only these leave your device:',
    'anonymous_sent_caption': 'Sent — anonymous',
    'anonymous_sent_reachability': 'Server reachability',
    'anonymous_sent_latency': 'Latency',
    'anonymous_sent_network_class': 'Coarse network class',
    'anonymous_sent_timestamp': 'Hour-bucketed timestamp',
    'anonymous_never_caption': 'Never sent',
    'anonymous_never_ip': 'IP addresses',
    'anonymous_never_browsing': 'Browsing history',
    'anonymous_never_device_ids': 'Device IDs',
    'anonymous_sheet_note': 'You can turn this off at any time.',
    'open_source_license': 'Open-Source License',
    'open_source_license_subtitle': 'GNU GPL v3.0 or later — view attributions',
    'view_licenses': 'View Open-Source Notices',
    'close': 'Close',
    'footer_mark': 'BRICK VPN · GPL-3.0-OR-LATER',
  },
  'logs': {
    'title': 'Logs',
    'jump_to_latest': 'Jump to latest',
    'clear_tooltip': 'Clear logs',
    'copy_tooltip': 'Copy logs',
    'copy_warning_title': 'Sensitive Information Warning',
    'copy_warning_body':
        'Automated redaction removes known credentials, keys, and server '
        'addresses. However, free-text engine logs may still contain '
        'diagnostic network details. Please review before sharing publicly.',
    'privacy_warning_body':
        'Automated redaction removes known credentials, keys, and server '
        'addresses. However, free-text engine logs may still contain '
        'diagnostic network details. Please review before sharing publicly.',
    'copy_cancel': 'Cancel',
    'copy_confirm': 'Copy Logs',
    'copied_to_clipboard': 'Logs copied to clipboard',
  },
  'connection': {
    'add_server': 'Add Server',
    'add_subscription': 'Add Subscription',
    'parse': 'Parse',
    'save': 'Save',
    'uri_label': 'Server URI',
    'uri_required': 'Enter a server URI first',
    'no_servers': 'No saved servers yet',
    'load_failed': 'Could not load saved servers',
    'connect': 'Connect',
    'disconnect': 'Disconnect',
    'remove': 'Remove',
    'broken_title': 'Unreadable server',
    'state_disconnected': 'Disconnected',
    'state_connecting': 'Connecting',
    'state_connected': 'Connected',
    'state_disconnecting': 'Disconnecting',
    'state_error': 'Connection error',
    'state_checking': 'Checking...',
    'state_reconnecting': 'Reconnecting',
    'reconnecting_backoff':
        'Reconnecting in {seconds}s (attempt {attempt}/{max})...',
    'reconnecting_waiting_network': 'Waiting for network connectivity...',
    'reconnecting_in_flight': 'Reconnecting (attempt {attempt}/{max})...',
    'reconnecting_exhausted': 'Auto-reconnect failed after {max} attempts',
    'traffic': '{tx} up / {rx} down',
    'traffic_speed': 'Speed: ↑ {tx_speed} · ↓ {rx_speed}',
    'traffic_speed_label': 'Speed:',
    'traffic_up_label': 'up',
    'traffic_down_label': 'down',
    'traffic_none': 'No traffic data',
    'traffic_unavailable': 'Traffic data unavailable',
    'session_duration': 'Duration: {duration}',
    'session_server': 'Server: {name} ({protocol})',
    'session_server_none': 'Server: None selected',
    'session_location': 'Location: {location}',
    'session_location_none': 'Location: None selected',
    'session_status': 'Tunnel: {status}',
    'kill_switch_blocking_title': 'Kill Switch Active — Traffic Blocked',
    'kill_switch_blocking_body':
        'Internet traffic outside the VPN is blocked to prevent leaks '
        'while the tunnel is disconnected.',
    'kill_switch_unblock': 'Disconnect & Unblock',
    'traffic_title': 'Traffic',
    'traffic_badge_idle': 'IDLE',
    'traffic_badge_live': 'ACTIVE',
    'traffic_badge_error': 'ERROR',
    'traffic_session_label': 'SESSION',
    'traffic_download': 'Download',
    'traffic_upload': 'Upload',
    'traffic_total_label': 'total',
  },
  'launch': {
    'message': 'Loading...',
    'tagline': 'PRIVACY BUILT BRICK BY BRICK',
  },
  'error': {
    'generic': 'An unexpected error occurred',
    'vpn_permission_denied': 'VPN permission was denied by the system',
    'invalid_config': 'The server configuration is invalid',
    'platform_error': 'VPN engine encountered an internal error',
    'unknown': 'An unknown connection error occurred',
    'server_busy': 'A VPN operation is already in progress',
    'data_plane_unreachable':
        'Tunnel connected, but internet traffic could not pass through this '
        'server.',
    'country_temporarily_unavailable':
        'Servers in {country} are temporarily unavailable on your network.',
  },
  'add_server': {
    'title': 'Add Server',
    'uri_label': 'Server URI',
    'paste_hint': 'Paste server configuration link (vless://, vmess://, etc.)',
    'paste_from_clipboard': 'Paste from clipboard',
    'save': 'Save',
    'scan_qr': 'Scan QR Code',
    'error_is_subscription':
        'This is a subscription URL. Please use the Add Subscription flow.',
    'uri_required': 'Enter a server URI first',
  },
  'qr_scan': {
    'title': 'Scan QR Code',
    'instruction': 'Point your camera at a server QR code',
    'cancel': 'Cancel',
    'permission_denied': 'Camera permission is required to scan QR codes.',
    'permission_permanently_denied':
        'Camera permission is permanently denied. Please enable it in '
        'system settings.',
    'request_permission': 'Grant Permission',
    'open_settings': 'Open Settings',
  },
  'add_subscription': {
    'title': 'Add Subscription',
    'url_label': 'Subscription URL',
    'url_hint': 'https://example.com/subscription',
    'name_label': 'Subscription Name (optional)',
    'name_hint': 'My Subscription',
    'import_button': 'Import Subscription',
    'url_required': 'Enter a subscription URL first',
    'success_message': 'Successfully imported {count} servers',
    'partial_success_message':
        'Imported {count} servers ({skipped} invalid entries skipped)',
    'no_valid_servers': 'No valid server configurations found in subscription',
    'invalid_url': 'Please enter a valid HTTPS subscription URL',
    'paste_from_clipboard': 'Paste from clipboard',
    'storage_error': 'Failed to save subscription to local storage',
  },
  'updater': {
    'check_for_updates': 'Check for updates',
    'checking': 'Checking for updates…',
    'up_to_date': 'You are up to date',
    'update_available': 'Update available',
    'version_available': 'Version {version} is available',
    'download': 'Download',
    'later': 'Later',
    'skip_version': 'Skip this version',
    'downloading': 'Downloading {percent}%',
    'cancel': 'Cancel',
    'verify_failed':
        'The downloaded file could not be verified. Please try again.',
    'download_failed':
        'The download failed. Check your connection and try again.',
    'install': 'Install',
    'ready_to_install': 'Ready to install',
    'installing': 'Installing…',
    'install_cancelled': 'Installation was cancelled. You can try again.',
    'permission_title': 'Permission needed',
    'permission_body':
        'Android requires permission to install unknown apps. Open settings, '
        'allow "Install unknown apps" for Brick VPN, then return here.',
    'open_settings': 'Open settings',
    'vpn_hint': 'For a more reliable download, turn on the VPN.',
    'install_failed': 'The installation failed. Please try again.',
    'install_blocked':
        'Installation was blocked by device policy or Play Protect.',
    'install_blocked_advanced_protection':
        'If Advanced Protection is on, it may block installing updates from '
        'outside the Play Store.',
    'install_blocked_verification':
        'Android developer verification blocked this install. Outside Iran, '
        'you may need the advanced Android install flow or ADB to update.',
    'unsupported_device': 'This update is not compatible with your device.',
    'notes_title': 'Release notes',
    'size_label': 'Size: {size}',
    'retry': 'Retry',
    'open_release_page': 'Open release page',
    'check_failed':
        'Could not check for updates. Check your connection and try again.',
    'offline': 'You are offline. Connect to the internet and try again.',
  },
};

/// Parses the given JSON string into the nested map shape that
/// easy_localization expects.
Map<String, dynamic> parseTranslationsJson(String json) =>
    jsonDecode(json) as Map<String, dynamic>;

/// Wraps the given child widget in the same localization + provider stack
/// that the app's entrypoint builds, so widget tests exercise the real
/// `.tr()` lookup path.
///
/// Mirrors the real entrypoint exactly: EasyLocalization ABOVE ProviderScope.
/// A bare [MaterialApp] that registers easy_localization's delegates.
///
/// Mirrors `MyApp`'s `MaterialApp.router` wiring. Screens pumped through
/// this must still register the delegates, exactly as the real app does.
Widget localizedMaterialApp({Widget? home}) {
  return Builder(
    builder: (context) => MaterialApp(
      localizationsDelegates: context.localizationDelegates,
      supportedLocales: context.supportedLocales,
      // Mirrors `MyApp`, which pins the resolved locale to easy_localization's
      // so `fa` actually renders right-to-left in tests.
      locale: context.locale,
      home: home,
    ),
  );
}

/// Wraps [child] in the same localization + provider stack the app's
/// entrypoint builds, with **exactly one** [ProviderScope].
///
/// [overrides] is threaded into that single scope rather than by nesting a
/// second `ProviderScope` around [child]. A nested scope silently drops the
/// outer scope's overrides for providers read below it in some Riverpod
/// versions, which previously made `serverProfileRepositoryProvider`
/// overrides appear to be ignored — the widget then ran the real
/// `SharedPreferences`-backed repository against empty mock prefs and
/// rendered an empty list instead of the seeded records.
Widget localizedApp({
  required Widget child,
  AssetLoader? assetLoader,
  // Riverpod's `Override` type is not exported by `flutter_riverpod`, and
  // adding `riverpod` as a direct dependency purely to name a test-helper
  // parameter type would be wrong. The override list is therefore built by
  // the caller and forwarded verbatim; `.cast()` adapts `List<Object>` to the
  // `List<Override>` the scope expects.
  List<Object>? overrides,
  Locale startLocale = const Locale('en'),
  bool hermeticUpdater = true,
}) {
  final scopeOverrides = <Object>[
    // Widget tests must not schedule real updater network/timers from
    // `AppShell`; updater-specific tests opt in and override the controller.
    if (hermeticUpdater)
      updaterStartupTaskProvider.overrideWithValue(() async {}),
    ...?overrides,
  ];
  return EasyLocalization(
    supportedLocales: const <Locale>[Locale('en'), Locale('fa')],
    path: 'assets/translations',
    startLocale: startLocale,
    fallbackLocale: const Locale('en'),
    saveLocale: false,
    assetLoader: assetLoader ?? TestAssetLoader(),
    child: ProviderScope(overrides: scopeOverrides.cast(), child: child),
  );
}

/// Pumps [app] inside [localizedApp] and settles the localization load.
Future<void> pumpLocalizedApp(
  WidgetTester tester,
  Widget app, {
  AssetLoader? assetLoader,
  List<Object>? overrides,
  Locale startLocale = const Locale('en'),
  bool hermeticUpdater = true,
}) async {
  await tester.pumpWidget(
    localizedApp(
      child: app,
      assetLoader: assetLoader,
      overrides: overrides,
      startLocale: startLocale,
      hermeticUpdater: hermeticUpdater,
    ),
  );

  // `EasyLocalization` resolves translations through an async asset load
  // that starts only when the localization delegate first loads. A single
  // `pumpAndSettle` is NOT enough: it can complete before the loader's
  // Future resolves, leaving `.tr()` to fall back to returning the raw key
  // (logged by easy_localization as "Localization key [...] not found").
  // Yield to the real event loop, then pump frames until the text settles.
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pumpAndSettle();
}
