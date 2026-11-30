import 'dart:async';

import '../models/home.dart';
import 'home_backend.dart';
import 'network/net_tools.dart' as net;
import 'network/wake_on_lan.dart';
import 'settings.dart';

/// Ordinateurs pilotés par leur adresse MAC et leur IP : réveil par paquet magique,
/// état déduit d'une sonde réseau, extinction via une URL ou une entité Home Assistant.
///
/// En mode Home Assistant, tout passe de préférence par Home Assistant, qui est à la maison :
/// les commandes marchent aussi quand la tablette ou le téléphone est ailleurs.
class DirectComputers {
  DirectComputers(this.configs, {this.trigger, this.wake, this.online, this.onlineReady});

  final List<ComputerConfig> configs;

  /// Déclenche une entité Home Assistant (extinction par `haShutdownEntity`) ;
  /// nul hors mode Home Assistant.
  final Future<void> Function(String entityId)? trigger;

  /// Réveil relayé par Home Assistant (service `wake_on_lan.send_magic_packet`).
  final Future<void> Function(String mac, String broadcast)? wake;

  /// État vu par Home Assistant (capteur de l'intégration Ping) : `null` si aucun capteur.
  final bool? Function(String host, String name)? online;

  /// Vrai une fois l'état de Home Assistant reçu. Avant, aucun ordinateur n'est sondé : une
  /// sonde directe faite hors de la maison peut tomber sur un autre appareil et afficher
  /// « Allumé » à tort.
  final bool Function()? onlineReady;

  bool _canShutdown(ComputerConfig c) =>
      c.shutdownUrl.trim().isNotEmpty || (c.haShutdownEntity.trim().isNotEmpty && trigger != null);

  static const _idPrefix = 'pc:';
  static const _bootTimeout = Duration(minutes: 3);
  static const _idleProbeInterval = Duration(seconds: 15);

  final _updates = StreamController<List<ComputerDevice>>.broadcast();
  final Map<String, PowerState> _states = {};
  final Map<String, DateTime> _busySince = {};
  final Map<String, DateTime> _lastProbe = {};
  final Set<String> _probing = {};
  Timer? _timer;

  Stream<List<ComputerDevice>> get updates => _updates.stream;

  static String deviceId(ComputerConfig c) => '$_idPrefix${c.id}';

  bool owns(String deviceId) => configs.any((c) => DirectComputers.deviceId(c) == deviceId);

  List<ComputerDevice> get current => [
    for (final c in configs)
      ComputerDevice(
        id: deviceId(c),
        name: c.name,
        state: _states[c.id] ?? PowerState.unknown,
        detail: c.host.isNotEmpty ? c.host : (c.mac.isNotEmpty ? c.mac.toUpperCase() : null),
        canShutdown: _canShutdown(c),
        isServer: c.isServer,
      ),
  ];

  void start() {
    if (configs.isEmpty) return;
    _timer = Timer.periodic(const Duration(seconds: 4), (_) => _probeDue());
    _probeDue();
  }

  Future<void> dispose() async {
    _timer?.cancel();
    await _updates.close();
  }

  void _publish() {
    if (!_updates.isClosed) _updates.add(current);
  }

  /// Nouvel état reçu de Home Assistant : les ordinateurs qu'il surveille sont mis à jour
  /// tout de suite, sans attendre la prochaine sonde.
  void refresh() {
    if (onlineReady != null && !onlineReady!()) return;
    for (final c in configs) {
      final neverProbed = !_lastProbe.containsKey(c.id);
      if (neverProbed || online?.call(c.host, c.name) != null) unawaited(_probe(c));
    }
  }

  void _probeDue() {
    final now = DateTime.now();
    for (final c in configs) {
      final busy = _busySince.containsKey(c.id);
      final last = _lastProbe[c.id];
      if (busy || last == null || now.difference(last) >= _idleProbeInterval) {
        unawaited(_probe(c));
      }
    }
  }

  Future<void> _probe(ComputerConfig c) async {
    if (onlineReady != null && !onlineReady!()) return;
    final viaHa = online?.call(c.host, c.name);
    if ((!net.netToolsSupported && viaHa == null) || _probing.contains(c.id)) return;
    if (c.host.trim().isEmpty) {
      // Sans adresse à sonder, l'état réel est inconnu : on lève l'indicateur « démarrage ».
      final since = _busySince[c.id];
      if (since != null && DateTime.now().difference(since) > const Duration(seconds: 45)) {
        _busySince.remove(c.id);
        _states[c.id] = PowerState.unknown;
        _publish();
      }
      return;
    }
    _probing.add(c.id);
    _lastProbe[c.id] = DateTime.now();
    try {
      final reachable = viaHa ?? await net.isHostReachable(c.host, extraPorts: extraProbePorts(c));
      final previous = _states[c.id];
      final since = _busySince[c.id];
      PowerState next;
      if (previous == PowerState.starting && since != null) {
        next = reachable
            ? PowerState.on
            : (DateTime.now().difference(since) > _bootTimeout ? PowerState.off : PowerState.starting);
      } else if (previous == PowerState.stopping && since != null) {
        next = !reachable
            ? PowerState.off
            : (DateTime.now().difference(since) > _bootTimeout ? PowerState.on : PowerState.stopping);
      } else {
        next = reachable ? PowerState.on : PowerState.off;
      }
      if (!next.isBusy) _busySince.remove(c.id);
      if (next != previous) {
        _states[c.id] = next;
        _publish();
      }
    } finally {
      _probing.remove(c.id);
    }
  }

  Future<void> setPower(String deviceId, bool on) async {
    final config = configs.where((c) => DirectComputers.deviceId(c) == deviceId).firstOrNull;
    if (config == null) throw const BackendException('Ordinateur introuvable');
    // L'extinction par Home Assistant est préférée : elle marche aussi hors de la maison.
    final viaHomeAssistant = !on && config.haShutdownEntity.trim().isNotEmpty && trigger != null;
    if (!net.netToolsSupported && !viaHomeAssistant && !(on && wake != null)) {
      throw const BackendException('Le pilotage réseau n’est disponible que sur la tablette.');
    }
    if (on) {
      if (!isValidMac(config.mac)) {
        throw BackendException('Adresse MAC manquante ou invalide pour « ${config.name} ».');
      }
      await _sendWake(config);
      _states[config.id] = PowerState.starting;
    } else {
      if (viaHomeAssistant) {
        await trigger!(config.haShutdownEntity.trim());
      } else if (config.shutdownUrl.trim().isNotEmpty) {
        await net.sendHttpCommand(config.shutdownUrl);
      } else {
        throw BackendException('Aucune commande d’extinction configurée pour « ${config.name} ».');
      }
      _states[config.id] = PowerState.stopping;
    }
    _busySince[config.id] = DateTime.now();
    _publish();
  }

  /// Réveil : par Home Assistant d'abord (à la maison, toujours sur le bon réseau), puis
  /// directement depuis la tablette si Home Assistant n'a pas pu l'envoyer.
  Future<void> _sendWake(ComputerConfig config) async {
    final relay = wake;
    if (relay != null) {
      try {
        await relay(config.mac, config.broadcast);
        return;
      } catch (e) {
        if (!net.netToolsSupported) rethrow;
      }
    }
    await net.sendMagicPacket(config.mac, broadcast: config.broadcast);
  }
}

/// Ports à sonder en plus des ports habituels : celui de l'URL d'extinction quand elle vise la
/// même machine (le service installé par tools/windows/installer-extinction.ps1 écoute sur 8765).
List<int> extraProbePorts(ComputerConfig c) {
  final uri = Uri.tryParse(c.shutdownUrl.trim());
  if (uri == null || !uri.hasPort || uri.host != c.host.trim()) return const [];
  return [uri.port];
}
