import 'dart:ui' show Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sdash/data/demo_backend.dart';
import 'package:sdash/data/direct_computers.dart';
import 'package:sdash/data/settings.dart';
import 'package:sdash/models/home.dart';
import 'package:sdash/state/home_controller.dart';
import 'package:sdash/ui/format.dart';
import 'package:sdash/ui/zoom.dart';

void main() {
  group('format français', () {
    test('températures et nombres', () {
      expect(formatTemp(21.5), '21,5°');
      expect(formatTemp(21), '21°');
      expect(formatTemp(null), '--°');
      expect(formatNumber(48.73), '48,7');
      expect(formatNumber(100), '100');
    });

    test('dates', () {
      final d = DateTime(2026, 11, 7, 18, 5);
      expect(formatLongDate(d), 'samedi 7 novembre');
      expect(formatClock(d), '18:05');
      expect(greetingFor(d), 'Bonsoir');
      expect(greetingFor(DateTime(2026, 11, 7, 9)), 'Bonjour');
    });
  });

  group('maison de démo', () {
    test('la scène « Bonne nuit » éteint tout et ferme les volets', () async {
      final demo = DemoBackend(latency: Duration.zero);
      await demo.activateScene('scene.nuit');
      expect(demo.current.lights.every((l) => !l.isOn), isTrue);
      expect(demo.current.climates.every((c) => c.mode == ClimateMode.eco), isTrue);
      for (var i = 0; i < 30; i++) {
        demo.simulateStep();
      }
      expect(demo.current.covers.every((c) => c.position == 0 && c.motion == CoverMotion.idle), isTrue);
      await demo.dispose();
    });

    test('l’aspirateur nettoie, se vide, puis rentre à sa base', () async {
      final demo = DemoBackend(latency: Duration.zero);
      VacuumDevice robot() => demo.current.vacuums.single;
      expect(robot().state, VacuumState.docked);
      await demo.vacuumCommand('vacuum.robot', VacuumCommand.start);
      expect(robot().state, VacuumState.cleaning);
      demo.simulateStep();
      expect(robot().battery, 99);
      await demo.vacuumCommand('vacuum.robot', VacuumCommand.returnHome);
      for (var i = 0; i < 6; i++) {
        demo.simulateStep();
      }
      expect(robot().state, VacuumState.docked);
      await demo.dispose();
    });

    test('la télé s’allume, change de volume, se coupe ; « Bonne nuit » l’éteint', () async {
      final demo = DemoBackend(latency: Duration.zero);
      MediaDevice tv() => demo.current.media.single;
      expect(tv().isOn, isFalse);
      await demo.mediaCommand('media_player.tele', MediaCommand.turnOn);
      await demo.mediaCommand('media_player.tele', MediaCommand.volumeUp);
      await demo.mediaCommand('media_player.tele', MediaCommand.toggleMute);
      expect(tv().isOn, isTrue);
      expect(tv().volume, closeTo(0.35, 0.001));
      expect(tv().muted, isTrue);
      await demo.activateScene('scene.nuit');
      expect(tv().isOn, isFalse);
      await demo.activateScene('scene.cinema');
      expect(tv().isOn && tv().isPlaying, isTrue);
      await demo.dispose();
    });

    test('chaque mode de chauffage retient sa propre consigne', () async {
      final demo = DemoBackend(latency: Duration.zero);
      await demo.setClimateTarget('climate.salon', 22.5);
      await demo.setClimateMode('climate.salon', ClimateMode.eco);
      expect(demo.current.climates.first.targetTemp, 18);
      await demo.setClimateMode('climate.salon', ClimateMode.comfort);
      expect(demo.current.climates.first.targetTemp, 22.5);
      await demo.dispose();
    });
  });

  test('taille de l’affichage : 80 % sur téléphone, 90 % sur tablette 7", 100 % au-delà', () {
    expect(uiScaleFor(UiSize.auto, const Size(360, 780)), 0.8, reason: 'Galaxy S25');
    expect(uiScaleFor(UiSize.auto, const Size(780, 360)), 0.8, reason: 'même téléphone en paysage');
    expect(uiScaleFor(UiSize.auto, const Size(1024, 600)), 0.9);
    expect(uiScaleFor(UiSize.auto, const Size(1280, 800)), 1.0);
    expect(uiScaleFor(UiSize.small, const Size(1280, 800)), 0.7);
    expect(uiScaleFor(UiSize.large, const Size(360, 780)), 1.15);
  });

  test('PC Windows : le port du service d’extinction sert aussi à voir s’il est allumé', () {
    const pc = ComputerConfig(
      id: 'p',
      name: 'PC Ben',
      mac: '34:5A:60:01:B4:C3',
      host: '192.168.1.112',
      shutdownUrl: 'http://192.168.1.112:8765/cle/eteindre',
    );
    expect(extraProbePorts(pc), [8765]);
    expect(extraProbePorts(pc.copyWith(shutdownUrl: '')), isEmpty);
    expect(
      extraProbePorts(pc.copyWith(shutdownUrl: 'http://192.168.1.50:8765/cle/eteindre')),
      isEmpty,
      reason: 'une autre machine',
    );
  });

  test('erreurs réseau : un message qui dit quoi vérifier', () {
    expect(
      HomeController.describeError(
        Exception('SocketException: Connection refused (OS Error: Connection refused, errno = 111)'),
      ),
      contains('refusé'),
    );
    expect(HomeController.describeError(Exception('SocketException: Connection timed out')), contains('ne répond pas'));
    expect(
      HomeController.describeError(Exception('SocketException: Network is unreachable (errno = 101)')),
      contains('Wi-Fi'),
    );
  });

  test('PC loin de la maison : allumage, état et extinction passent par Home Assistant', () async {
    final woken = <String>[];
    final triggered = <String>[];
    final pcs = DirectComputers(
      const [
        ComputerConfig(
          id: 'ben',
          name: 'PC Ben',
          mac: '34:5A:60:01:B4:C3',
          host: '192.168.1.112',
          shutdownUrl: 'http://192.168.1.112:8765/cle/eteindre',
          haShutdownEntity: 'rest_command.eteindre_pc_ben',
        ),
      ],
      trigger: (entity) async => triggered.add(entity),
      wake: (mac, broadcast) async => woken.add(mac),
      online: (host, name) => false,
    );
    pcs.start();
    await Future<void>.delayed(Duration.zero);
    expect(pcs.current.single.state, PowerState.off, reason: 'état donné par Home Assistant');

    await pcs.setPower(pcs.current.single.id, true);
    expect(woken, ['34:5A:60:01:B4:C3'], reason: 'réveil envoyé par Home Assistant');
    expect(pcs.current.single.state, PowerState.starting);

    await pcs.setPower(pcs.current.single.id, false);
    expect(triggered, ['rest_command.eteindre_pc_ben'], reason: 'préféré à l’URL, injoignable hors de la maison');
    await pcs.dispose();
  });

  test('Home Assistant : un ordinateur n’est jamais affiché « Allumé » avant son vrai état', () async {
    var loaded = false;
    final pcs = DirectComputers(
      const [ComputerConfig(id: 'ben', name: 'PC Ben', mac: '34:5A:60:01:B4:C3', host: '192.168.1.112')],
      online: (host, name) => loaded ? false : null,
      onlineReady: () => loaded,
    );
    pcs.start();
    await Future<void>.delayed(Duration.zero);
    expect(pcs.current.single.state, PowerState.unknown, reason: 'pas de sonde avant l’état de Home Assistant');

    loaded = true;
    pcs.refresh();
    await Future<void>.delayed(Duration.zero);
    expect(pcs.current.single.state, PowerState.off, reason: 'état du capteur Ping, aussitôt reçu');
    await pcs.dispose();
  });

  group('contrôleur', () {
    setUp(() => SharedPreferences.setMockInitialValues({}));

    test('applique les commandes immédiatement et borne les consignes', () async {
      final controller = HomeController(
        applySystemSettings: false,
        backendFactory: (_) => DemoBackend(latency: Duration.zero),
      );
      await controller.init();
      await Future<void>.delayed(const Duration(milliseconds: 10));

      final lamp = controller.state.lights.firstWhere((l) => l.id == 'light.salon_led');
      expect(lamp.isOn, isFalse);
      final pending = controller.toggleLight(lamp.id);
      expect(controller.state.lights.firstWhere((l) => l.id == lamp.id).isOn, isTrue, reason: 'mise à jour optimiste');
      await pending;

      controller.setClimateTarget('climate.salon', 99);
      expect(controller.state.climates.firstWhere((c) => c.id == 'climate.salon').targetTemp, 30);
      controller.nudgeClimate('climate.salon', -3);
      expect(controller.state.climates.firstWhere((c) => c.id == 'climate.salon').targetTemp, 28.5);

      controller.dispose();
    });

    test('les réglages sont enregistrés et relus', () async {
      final store = SettingsStore();
      await store.save(
        const AppSettings(
          userName: 'Alex',
          computers: [ComputerConfig(id: '1', name: 'PC', mac: 'AA:BB:CC:DD:EE:FF', host: '192.168.1.42')],
        ),
      );
      final loaded = await store.load();
      expect(loaded.userName, 'Alex');
      expect(loaded.computers.single.mac, 'AA:BB:CC:DD:EE:FF');
      expect(loaded.backend, BackendKind.demo);
      expect(loaded.theme, AppThemeMode.auto, reason: 'le thème suit la tablette par défaut');
      await store.save(loaded.copyWith(theme: AppThemeMode.dark));
      expect((await store.load()).theme, AppThemeMode.dark);
      expect(loaded.uiSize, UiSize.auto);
      await store.save(loaded.copyWith(uiSize: UiSize.small));
      expect((await store.load()).uiSize, UiSize.small);
      expect(loaded.needsReconnect(loaded.copyWith(userName: 'Sam')), isFalse);
      expect(loaded.needsReconnect(loaded.copyWith(backend: BackendKind.homeAssistant)), isTrue);
    });
  });
}
