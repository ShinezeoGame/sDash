import 'dart:convert';

import 'network/net_tools.dart' as net;
import 'system_bridge.dart';

/// Version publiée sur GitHub (Releases), avec son APK.
class ReleaseInfo {
  const ReleaseInfo({required this.name, required this.build, required this.apkUrl});

  /// Nom affiché, ex. « 1.0.25 ».
  final String name;

  /// Numéro de compilation, comparé au versionCode de l'appli installée.
  final int build;
  final String apkUrl;
}

/// Numéro de compilation d'une étiquette de version : « v1.0.25 » → 25.
/// Les versions sont publiées par le CI avec `--build-name=1.0.N --build-number=N`.
int? buildFromTag(String tag) {
  final match = RegExp(r'^v?\d+\.\d+\.(\d+)$').firstMatch(tag.trim());
  return match == null ? null : int.tryParse(match.group(1)!);
}

/// Lit la réponse de l'API GitHub « dernière version » ; `null` si elle n'a pas d'APK.
ReleaseInfo? parseLatestRelease(Map<String, dynamic> json) {
  final tag = json['tag_name'];
  if (tag is! String) return null;
  final build = buildFromTag(tag);
  if (build == null) return null;
  final assets = json['assets'];
  if (assets is! List) return null;
  for (final asset in assets.whereType<Map<String, dynamic>>()) {
    final url = asset['browser_download_url'];
    if (asset['name'] == 'sdash.apk' && url is String) {
      return ReleaseInfo(name: tag.trim().replaceFirst(RegExp('^v'), ''), build: build, apkUrl: url);
    }
  }
  return null;
}

/// Ce dont le contrôleur de mises à jour a besoin : remplaçable dans les tests.
abstract class UpdateSource {
  Future<({String name, int code})?> currentVersion();

  Future<ReleaseInfo?> latestRelease();

  Future<bool> canInstall();

  Future<void> openInstallSettings();

  /// Télécharge l'APK et renvoie son chemin ; [onProgress] reçoit une valeur entre 0 et 1.
  Future<String> download(ReleaseInfo release, void Function(double progress) onProgress);

  Future<void> install(String apkPath);
}

/// Mises à jour publiées dans les Releases GitHub du dépôt sDash.
class GithubUpdateSource implements UpdateSource {
  const GithubUpdateSource();

  static const latestUrl = 'https://api.github.com/repos/ShinezeoGame/sDash/releases/latest';

  @override
  Future<({String name, int code})?> currentVersion() =>
      net.netToolsSupported ? SystemBridge.appVersion() : Future.value(null);

  @override
  Future<ReleaseInfo?> latestRelease() async {
    final body = await net.httpGetText(
      latestUrl,
      headers: const {'Accept': 'application/vnd.github+json', 'User-Agent': 'sDash'},
    );
    final json = jsonDecode(body);
    return json is Map<String, dynamic> ? parseLatestRelease(json) : null;
  }

  @override
  Future<bool> canInstall() => SystemBridge.canInstallPackages();

  @override
  Future<void> openInstallSettings() => SystemBridge.openInstallSettings();

  @override
  Future<String> download(ReleaseInfo release, void Function(double progress) onProgress) async {
    final dir = await SystemBridge.updatesDir();
    if (dir == null) throw StateError('Dossier de téléchargement indisponible');
    await net.clearDirectory(dir);
    final path = '$dir/sdash-${release.build}.apk';
    await net.downloadFile(
      release.apkUrl,
      path,
      onProgress: (received, total) {
        if (total != null && total > 0) onProgress(received / total);
      },
    );
    return path;
  }

  @override
  Future<void> install(String apkPath) => SystemBridge.installApk(apkPath);
}
