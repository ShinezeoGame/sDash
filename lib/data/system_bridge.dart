import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Pont vers le code Android natif (voir `MainActivity.kt`).
class SystemBridge {
  static const _channel = MethodChannel('sdash/system');

  /// Empêche la mise en veille de l'écran (tablette murale).
  static Future<void> setKeepScreenOn(bool enabled) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('setKeepScreenOn', {'enabled': enabled});
    } on MissingPluginException {
      // Plateforme sans implémentation native : rien à faire.
    } on PlatformException {
      // Ignoré : fonctionnalité de confort uniquement.
    }
  }

  /// Version installée (nom et numéro de compilation), ou `null` hors Android.
  static Future<({String name, int code})?> appVersion() async {
    if (kIsWeb) return null;
    try {
      final v = await _channel.invokeMapMethod<String, Object?>('appVersion');
      final code = v?['code'];
      if (v == null || code is! int) return null;
      return (name: v['name'] as String? ?? '', code: code);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }

  /// Dossier où télécharger les mises à jour (partagé avec l'installateur d'Android).
  static Future<String?> updatesDir() => _channel.invokeMethod<String>('updatesDir');

  /// Vrai si Android autorise sDash à installer ses mises à jour.
  static Future<bool> canInstallPackages() async => await _channel.invokeMethod<bool>('canInstallPackages') ?? false;

  /// Ouvre le réglage Android « Installer des applis inconnues » pour sDash.
  static Future<void> openInstallSettings() => _channel.invokeMethod<void>('openInstallSettings');

  /// Ouvre l'installateur d'Android sur l'APK téléchargé.
  static Future<void> installApk(String path) => _channel.invokeMethod<void>('installApk', {'path': path});

  /// Plein écran immersif (barres système masquées, réapparaissent d'un glissement).
  static Future<void> setImmersive(bool enabled) =>
      SystemChrome.setEnabledSystemUIMode(enabled ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge);
}
