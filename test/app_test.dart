import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sdash/app.dart';
import 'package:sdash/data/demo_backend.dart';
import 'package:sdash/data/settings.dart';
import 'package:sdash/models/home.dart';
import 'package:sdash/state/home_controller.dart';
import 'package:sdash/ui/navigation.dart';
import 'package:sdash/ui/pages/climate_page.dart';
import 'package:sdash/ui/shell.dart';
import 'package:sdash/ui/widgets/controls.dart';
import 'package:sdash/ui/widgets/tiles.dart';

import 'test_helpers.dart';

Future<HomeController> pumpApp(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = HomeController(
    applySystemSettings: false,
    backendFactory: (_) => DemoBackend(latency: Duration.zero),
  );
  await tester.pumpWidget(SDashApp(controller: controller));
  await controller.init();
  await tester.pump(const Duration(milliseconds: 100));
  await tester.pump(const Duration(milliseconds: 500));
  return controller;
}

Future<void> tearDownApp(WidgetTester tester, HomeController controller) async {
  await tester.pumpWidget(const SizedBox());
  controller.dispose();
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  setUpAll(loadOutfit);
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const sizes = {
    'tablette paysage 1280×800': Size(1280, 800),
    'tablette 7" paysage 1024×600': Size(1024, 600),
    'tablette portrait 800×1280': Size(800, 1280),
    'téléphone 412×915': Size(412, 915),
    'téléphone paysage 780×360 (Galaxy S25)': Size(780, 360),
  };

  for (final entry in sizes.entries) {
    testWidgets('toutes les pages s’affichent sans débordement — ${entry.key}', (tester) async {
      final controller = await pumpApp(tester, entry.value);

      expect(find.text('Chauffage'), findsWidgets);
      expect(find.text('Lumières'), findsWidgets);
      expect(tester.takeException(), isNull);

      for (final section in AppSection.values) {
        await tester.tap(find.byKey(ValueKey('nav-${section.name}')));
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump(const Duration(milliseconds: 450));
        expect(tester.takeException(), isNull, reason: 'page ${section.label}');
      }

      await tearDownApp(tester, controller);
    });
  }

  for (final size in const [Size(412, 915), Size(360, 780)]) {
    testWidgets('téléphone ${size.width.toInt()} px : les libellés du menu sont entiers', (tester) async {
      final controller = await pumpApp(tester, size);
      for (final section in AppSection.values) {
        final nav = find.byKey(ValueKey('nav-${section.name}'));
        await tester.tap(nav);
        await tester.pump(const Duration(milliseconds: 450));
        await tester.pump(const Duration(milliseconds: 450));
        final label = tester.renderObject<RenderParagraph>(
          find.descendant(of: nav, matching: find.text(section.label)),
        );
        expect(
          label.size.width,
          greaterThanOrEqualTo(label.getMaxIntrinsicWidth(double.infinity) - 0.5),
          reason: '« ${section.label} » est coupé',
        );
      }
      await tearDownApp(tester, controller);
    });
  }

  for (final entry in {
    'tablette': const Size(1280, 800),
    'téléphone paysage': const Size(780, 360),
    'téléphone': const Size(412, 915),
  }.entries) {
    testWidgets('menu masqué puis rappelé par le petit bouton — ${entry.key}', (tester) async {
      final controller = await pumpApp(tester, entry.value);
      expect(find.byKey(const ValueKey('nav-dashboard')), findsOneWidget);
      expect(find.byTooltip('Masquer le menu').hitTestable(), findsOneWidget, reason: 'visible sans défiler');

      await tester.tap(find.byTooltip('Masquer le menu'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('nav-dashboard')), findsNothing);
      expect(controller.settings.navHidden, isTrue, reason: 'choix mémorisé');
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('Afficher le menu'));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.byKey(const ValueKey('nav-dashboard')), findsOneWidget);
      expect(controller.settings.navHidden, isFalse);

      await tearDownApp(tester, controller);
    });
  }

  testWidgets('thème sombre : toutes les pages s’affichent sans débordement', (tester) async {
    SharedPreferences.setMockInitialValues({'sdash.settings': '{"theme":"dark"}'});
    final controller = await pumpApp(tester, const Size(1280, 800));
    expect(controller.settings.theme, AppThemeMode.dark);
    expect(Theme.of(tester.element(find.byType(Shell))).brightness, Brightness.dark);
    for (final section in AppSection.values) {
      await tester.tap(find.byKey(ValueKey('nav-${section.name}')));
      await tester.pump(const Duration(milliseconds: 450));
      await tester.pump(const Duration(milliseconds: 450));
      expect(tester.takeException(), isNull, reason: 'page ${section.label}');
    }
    await tearDownApp(tester, controller);
  });

  testWidgets('taille de l’affichage : réduite sur téléphone en auto, réglable', (tester) async {
    double logicalWidth() => MediaQuery.sizeOf(tester.element(find.byType(Shell))).width;

    var controller = await pumpApp(tester, const Size(412, 915));
    expect(logicalWidth(), closeTo(412 / 0.8, 0.01), reason: 'auto : 80 % sur téléphone');
    await controller.updateSettings(controller.settings.copyWith(uiSize: UiSize.normal));
    await tester.pump(const Duration(milliseconds: 300));
    expect(logicalWidth(), closeTo(412, 0.01));
    await tearDownApp(tester, controller);

    controller = await pumpApp(tester, const Size(1280, 800));
    expect(logicalWidth(), closeTo(1280, 0.01), reason: 'auto : taille normale sur tablette');
    await controller.updateSettings(controller.settings.copyWith(uiSize: UiSize.small));
    await tester.pump(const Duration(milliseconds: 300));
    expect(logicalWidth(), closeTo(1280 / 0.7, 0.01));
    expect(tester.takeException(), isNull);
    await tearDownApp(tester, controller);
  });

  testWidgets('thème automatique : clair par défaut', (tester) async {
    final controller = await pumpApp(tester, const Size(1280, 800));
    expect(controller.settings.theme, AppThemeMode.auto);
    expect(Theme.of(tester.element(find.byType(Shell))).brightness, Brightness.light);
    await tearDownApp(tester, controller);
  });

  testWidgets('accueil : un appui sur la tuile d’une pièce éteint ses lumières', (tester) async {
    final controller = await pumpApp(tester, const Size(1280, 800));
    bool kitchenOn() => controller.state.lights.any((l) => l.roomId == 'cuisine' && l.isOn);

    expect(kitchenOn(), isTrue);
    await tester.tap(find.widgetWithText(ToggleTile, 'Cuisine'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(kitchenOn(), isFalse);

    await tester.tap(find.widgetWithText(ToggleTile, 'Cuisine'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(kitchenOn(), isTrue);

    await tearDownApp(tester, controller);
  });

  testWidgets('accueil : les boutons − et + règlent la consigne du chauffage', (tester) async {
    final controller = await pumpApp(tester, const Size(1280, 800));
    double target() => controller.state.climates.firstWhere((c) => c.id == 'climate.salon').targetTemp;

    expect(target(), 21.5);
    await tester.tap(find.byTooltip('Augmenter Salon'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(target(), 22.0);
    await tester.tap(find.byTooltip('Baisser Salon'));
    await tester.tap(find.byTooltip('Baisser Salon'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(target(), 21.0);

    await tester.pump(const Duration(seconds: 1));
    await tearDownApp(tester, controller);
  });

  testWidgets('accueil : les boutons d’un volet envoient la commande', (tester) async {
    final controller = await pumpApp(tester, const Size(1280, 800));
    CoverDevice cover() => controller.state.covers.firstWhere((c) => c.id == 'cover.chambre');

    expect(cover().position, 0);
    await tester.tap(find.byTooltip('Ouvrir Chambre'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(cover().motion, CoverMotion.opening);

    await tearDownApp(tester, controller);
  });

  testWidgets('accueil : le bouton de l’aspirateur lance le nettoyage', (tester) async {
    final controller = await pumpApp(tester, const Size(1280, 800));
    VacuumDevice robot() => controller.state.vacuums.single;

    expect(robot().state, VacuumState.docked);
    await tester.ensureVisible(find.byTooltip('Lancer Robot aspirateur'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.byTooltip('Lancer Robot aspirateur'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(robot().state, VacuumState.cleaning);

    await tearDownApp(tester, controller);
  });

  testWidgets('accueil : la télé s’allume et son volume se règle', (tester) async {
    final controller = await pumpApp(tester, const Size(412, 915));
    MediaDevice tv() => controller.state.media.single;

    await tester.ensureVisible(find.byTooltip('Allumer Télévision'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(
      tester.widget<SquareButton>(find.widgetWithIcon(SquareButton, Icons.volume_up_rounded)).onPressed,
      isNull,
      reason: 'volume inactif tant que la télé est éteinte',
    );
    await tester.tap(find.byTooltip('Allumer Télévision'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tv().isOn, isTrue);

    await tester.tap(find.byTooltip('Monter le volume de Télévision'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(tv().volume, closeTo(0.35, 0.001));
    expect(find.text('35 %'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tearDownApp(tester, controller);
  });

  testWidgets('un appui sur une tuile de la page Lumières allume la lampe', (tester) async {
    final controller = await pumpApp(tester, const Size(1280, 800));
    await tester.tap(find.byKey(const ValueKey('nav-lights')));
    await tester.pump(const Duration(milliseconds: 900));

    expect(controller.state.lights.firstWhere((l) => l.id == 'light.chambre_chevet').isOn, isFalse);
    await tester.ensureVisible(find.text('Chevet'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Chevet'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(controller.state.lights.firstWhere((l) => l.id == 'light.chambre_chevet').isOn, isTrue);

    await tearDownApp(tester, controller);
  });

  testWidgets('réglages : une entité d’extinction est refusée dans le champ « pour allumer »', (tester) async {
    final controller = await pumpApp(tester, const Size(412, 915));
    await tester.tap(find.byKey(const ValueKey('nav-settings')));
    await tester.pump(const Duration(milliseconds: 900));
    await tester.ensureVisible(find.text('Ajouter'));
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Ajouter'));
    await tester.pump(const Duration(milliseconds: 400));

    await tester.enterText(find.widgetWithText(TextFormField, 'Nom'), 'NAS');
    final turnOn = find.widgetWithText(TextFormField, 'Entité Home Assistant pour allumer (facultatif)');
    await tester.ensureVisible(turnOn);
    await tester.enterText(turnOn, 'button.nas_shut_down');
    await tester.tap(find.descendant(of: find.byType(AlertDialog), matching: find.text('Enregistrer')));
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Elle éteint la machine : mettez-la dans « pour éteindre »'), findsOneWidget);
    expect(find.byType(AlertDialog), findsOneWidget, reason: 'le formulaire reste ouvert');
    expect(tester.takeException(), isNull);

    await tearDownApp(tester, controller);
  });

  testWidgets('page Chauffage : réglage par paliers et changement de mode', (tester) async {
    final controller = await pumpApp(tester, const Size(1280, 800));
    await tester.tap(find.byKey(const ValueKey('nav-climate')));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 450));
    ClimateDevice salon() => controller.state.climates.firstWhere((c) => c.id == 'climate.salon');

    await tester.tap(find.byTooltip('Augmenter Salon'));
    await tester.pump(const Duration(milliseconds: 100));
    expect(salon().targetTemp, 22.0);

    final card = find.widgetWithText(ClimateCard, 'Salon');
    await tester.tap(find.descendant(of: card, matching: find.text('Arrêt')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(salon().mode, ClimateMode.off);

    await tester.pump(const Duration(seconds: 1));
    await tearDownApp(tester, controller);
  });

  testWidgets('page Chauffage : un radiateur à modes seuls n’a pas de − / +, et passe en « Auto »', (tester) async {
    final controller = await pumpApp(tester, const Size(412, 915));
    await tester.tap(find.byKey(const ValueKey('nav-climate')));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump(const Duration(milliseconds: 450));
    ClimateDevice bedroom() => controller.state.climates.firstWhere((c) => c.id == 'climate.chambre');

    expect(find.byTooltip('Augmenter Chambre'), findsNothing);
    expect(find.text('Mode du radiateur'), findsOneWidget);
    final card = find.widgetWithText(ClimateCard, 'Chambre');
    await tester.ensureVisible(card);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.descendant(of: card, matching: find.text('Auto')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(bedroom().mode, ClimateMode.auto);
    expect(tester.takeException(), isNull);

    await tester.pump(const Duration(seconds: 1));
    await tearDownApp(tester, controller);
  });
}
