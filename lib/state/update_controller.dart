import 'dart:async';

import 'package:flutter/foundation.dart';

import '../data/updates.dart';

enum UpdateStatus {
  /// Mises à jour depuis l'appli indisponibles (aperçu web, version inconnue).
  unsupported,
  checking,
  upToDate,
  available,

  /// Android doit d'abord autoriser sDash à installer des applis.
  needsPermission,
  downloading,

  /// L'installateur d'Android est ouvert : l'utilisateur confirme.
  installing,
  error,
}

/// Recherche, télécharge et fait installer les nouvelles versions de sDash.
class UpdateController extends ChangeNotifier {
  UpdateController({UpdateSource? source}) : _source = source ?? const GithubUpdateSource();

  final UpdateSource _source;

  /// Nouvelle recherche périodique : la tablette murale reste allumée des semaines.
  static const checkInterval = Duration(hours: 6);

  UpdateStatus _status = UpdateStatus.unsupported;
  UpdateStatus get status => _status;

  ({String name, int code})? _current;
  String? get currentName => _current?.name;

  ReleaseInfo? _latest;
  ReleaseInfo? get latest => _latest;

  double _progress = 0;
  double get progress => _progress;

  String? _error;
  String? get error => _error;

  /// Une mise à jour attend d'être installée.
  bool get hasUpdate => switch (_status) {
    UpdateStatus.available ||
    UpdateStatus.needsPermission ||
    UpdateStatus.downloading ||
    UpdateStatus.installing => true,
    _ => false,
  };

  Timer? _timer;
  bool _disposed = false;

  Future<void> start() async {
    _current = await _source.currentVersion();
    if (_current == null) return;
    await check();
    _timer = Timer.periodic(checkInterval, (_) {
      if (_status != UpdateStatus.downloading && _status != UpdateStatus.installing) unawaited(check());
    });
  }

  Future<void> check() async {
    final current = _current;
    if (current == null) return;
    _set(UpdateStatus.checking);
    try {
      final latest = await _source.latestRelease();
      _latest = latest;
      _set(latest != null && latest.build > current.code ? UpdateStatus.available : UpdateStatus.upToDate);
    } catch (e) {
      _error = 'Impossible de vérifier les mises à jour';
      _set(UpdateStatus.error);
    }
  }

  Future<void> install() async {
    final latest = _latest;
    if (latest == null) return;
    try {
      if (!await _source.canInstall()) {
        // Première fois : Android demande d'autoriser sDash à installer ses mises à jour.
        _set(UpdateStatus.needsPermission);
        await _source.openInstallSettings();
        return;
      }
      _progress = 0;
      _set(UpdateStatus.downloading);
      final path = await _source.download(latest, (p) {
        // Une notification par pour cent suffit à l'affichage.
        if ((p * 100).floor() != (_progress * 100).floor()) {
          _progress = p;
          _notify();
        }
      });
      _set(UpdateStatus.installing);
      await _source.install(path);
    } catch (e) {
      _error = 'Échec de la mise à jour, réessayez';
      _set(UpdateStatus.error);
    }
  }

  void _set(UpdateStatus status) {
    _status = status;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
