import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sdash/app.dart';
import 'package:sdash/data/demo_backend.dart';
import 'package:sdash/data/updates.dart';
import 'package:sdash/state/home_controller.dart';
import 'package:sdash/state/update_controller.dart';

import 'test_helpers.dart';

/// Source de mises à jour simulée : aucune requête réseau, aucun appel à Android.
class FakeUpdateSource implements UpdateSource {
  FakeUpdateSource({this.installed = 24, this.published = 25, this.allowed = true});

  final int installed;
  int published;
  bool allowed;
  bool failCheck = false;
  int settingsOpened = 0;
  final installedPaths = <String>[];

  @override
  Future<({String name, int code})?> currentVersion() async => (name: '1.0.$installed', code: installed);

  @override
  Future<ReleaseInfo?> latestRelease() async {
    if (failCheck) throw Exception('hors ligne');
    return ReleaseInfo(name: '1.0.$published', build: published, apkUrl: 'https://exemple.test/sdash.apk');
  }

  @override
  Future<bool> canInstall() async => allowed;

  @override
  Future<void> openInstallSettings() async => settingsOpened++;

  @override
  Future<String> download(ReleaseInfo release, void Function(double progress) onProgress) async {
    onProgress(0.5);
    onProgress(1);
    return '/cache/updates/sdash-${release.build}.apk';
  }

  @override
  Future<void> install(String apkPath) async => installedPaths.add(apkPath);
}

void main() {
  setUpAll(loadOutfit);

  group('lecture des versions publiées', () {
    test('numéro de compilation tiré de l’étiquette', () {
      expect(buildFromTag('v1.0.24'), 24);
      expect(buildFromTag('1.0.7'), 7);
      expect(buildFromTag('v1.0'), isNull);
      expect(buildFromTag('nightly'), isNull);
    });

    test('réponse de l’API GitHub : version et lien de l’APK', () {
      final release = parseLatestRelease({
        'tag_name': 'v1.0.25',
        'assets': [
          {'name': 'notes.txt', 'browser_download_url': 'https://x/notes.txt'},
          {'name': 'sdash.apk', 'browser_download_url': 'https://x/v1.0.25/sdash.apk'},
        ],
      })!;
      expect(release.name, '1.0.25');
      expect(release.build, 25);
      expect(release.apkUrl, 'https://x/v1.0.25/sdash.apk');
      expect(parseLatestRelease({'tag_name': 'v1.0.25', 'assets': []}), isNull, reason: 'pas d’APK');
    });
  });

  group('contrôleur de mises à jour', () {
    test('nouvelle version : téléchargement puis installateur d’Android', () async {
      final source = FakeUpdateSource();
      final updates = UpdateController(source: source);
      await updates.start();
      expect(updates.status, UpdateStatus.available);
      expect(updates.hasUpdate, isTrue);
      await updates.install();
      expect(updates.status, UpdateStatus.installing);
      expect(source.installedPaths, ['/cache/updates/sdash-25.apk']);
      updates.dispose();
    });

    test('première fois : Android doit autoriser sDash à installer', () async {
      final source = FakeUpdateSource(allowed: false);
      final updates = UpdateController(source: source);
      await updates.start();
      await updates.install();
      expect(updates.status, UpdateStatus.needsPermission);
      expect(source.settingsOpened, 1);
      expect(source.installedPaths, isEmpty);

      source.allowed = true;
      await updates.install();
      expect(source.installedPaths, hasLength(1));
      updates.dispose();
    });

    test('à jour, puis erreur de réseau signalée', () async {
      final source = FakeUpdateSource(published: 24);
      final updates = UpdateController(source: source);
      await updates.start();
      expect(updates.status, UpdateStatus.upToDate);
      expect(updates.hasUpdate, isFalse);
      source.failCheck = true;
      await updates.check();
      expect(updates.status, UpdateStatus.error);
      updates.dispose();
    });
  });

  testWidgets('une nouvelle version s’annonce dans l’en-tête et s’installe depuis les Réglages', (tester) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(1280, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final source = FakeUpdateSource();
    final controller = HomeController(
      applySystemSettings: false,
      updateSource: source,
      backendFactory: (_) => DemoBackend(latency: Duration.zero),
    );
    await tester.pumpWidget(SDashApp(controller: controller));
    await controller.init();
    await controller.updates.start();
    await tester.pump(const Duration(milliseconds: 500));

    expect(find.text('Mise à jour'), findsOneWidget);
    await tester.tap(find.text('Mise à jour'));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 450));

    // La page Réglages se construit au fil du défilement : on descend jusqu'au panneau.
    final available = find.textContaining('La version 1.0.25 est disponible');
    await tester.scrollUntilVisible(available, 300, scrollable: find.byType(Scrollable).last);
    expect(available, findsOneWidget);
    final install = find.text('Installer');
    await tester.ensureVisible(install);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(install);
    await tester.pump(const Duration(milliseconds: 300));
    expect(source.installedPaths, ['/cache/updates/sdash-25.apk']);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox());
    controller.dispose();
    await tester.pump(const Duration(seconds: 2));
  });
}
