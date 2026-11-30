import 'dart:io';

import 'package:flutter/services.dart';

/// Charge la vraie police pour que les mesures de texte correspondent à l'appareil
/// (la police de test par défaut est bien plus large).
Future<void> loadOutfit() async {
  final loader = FontLoader('Outfit');
  for (final weight in ['300Light', '400Regular', '500Medium', '600SemiBold']) {
    final bytes = File('assets/fonts/Outfit_$weight.ttf').readAsBytesSync();
    loader.addFont(Future.value(ByteData.view(bytes.buffer)));
  }
  await loader.load();
}
