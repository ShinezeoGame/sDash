// Conversion des données brutes de Home Assistant vers les modèles de sDash.
// Fonctions pures : testables sans connexion réseau.

import '../../models/home.dart';
import '../settings.dart';

typedef Json = Map<String, dynamic>;

/// Domaines Home Assistant exploités par l'application.
const haRelevantDomains = {
  'light',
  'climate',
  'cover',
  'switch',
  'scene',
  'script',
  'weather',
  'button',
  'input_boolean',
  'vacuum',
  'media_player',
  // Seuls les capteurs de connexion (intégration Ping) sont gardés (voir [haKeepEntity]).
  'binary_sensor',
  // Seuls les capteurs de batterie sont gardés (voir [haKeepEntity]).
  'sensor',
};

/// Vrai si l'entité intéresse l'application. Parmi les capteurs, seuls ceux de
/// batterie sont gardés : les autres changent sans cesse et ne servent à rien ici.
bool haKeepEntity(String entityId, Map<String, dynamic>? state) {
  final domain = haDomain(entityId);
  if (!haRelevantDomains.contains(domain)) return false;
  final attrs = state?['attributes'];
  if (domain == 'binary_sensor') return attrs is Map && attrs['device_class'] == 'connectivity';
  if (domain != 'sensor') return true;
  return attrs is Map && attrs['device_class'] == 'battery';
}

const _awayPresets = ['away', 'frost_protection', 'frost', 'hors_gel', 'hors-gel', 'antifreeze'];

String haDomain(String entityId) {
  final dot = entityId.indexOf('.');
  return dot < 0 ? entityId : entityId.substring(0, dot);
}

/// Pièces et visibilité des entités, issues des registres Home Assistant.
class HaRegistry {
  const HaRegistry({
    this.areas = const [],
    this.entityArea = const {},
    this.entityDevice = const {},
    this.deviceMac = const {},
    this.hidden = const {},
  });

  static const empty = HaRegistry();

  /// Pièces dans l'ordre défini dans Home Assistant.
  final List<Room> areas;
  final Map<String, String> entityArea;

  /// Appareil auquel appartient chaque entité (relie l'aspirateur à son capteur de batterie).
  final Map<String, String> entityDevice;

  /// Adresse MAC connue de chaque appareil (sert à réveiller une télé par le réseau).
  final Map<String, String> deviceMac;

  /// Entités masquées, désactivées ou techniques (configuration / diagnostic).
  final Set<String> hidden;

  factory HaRegistry.fromLists({
    List<dynamic> areas = const [],
    List<dynamic> entities = const [],
    List<dynamic> devices = const [],
  }) {
    final rooms = <Room>[
      for (final a in areas.whereType<Json>())
        if (a['area_id'] is String)
          Room(
            id: a['area_id'] as String,
            name: (a['name'] as String?) ?? a['area_id'] as String,
            kind: guessRoomKind((a['name'] as String?) ?? ''),
          ),
    ];
    final deviceArea = <String, String>{
      for (final d in devices.whereType<Json>())
        if (d['id'] is String && d['area_id'] is String) d['id'] as String: d['area_id'] as String,
    };
    final deviceMac = <String, String>{};
    for (final d in devices.whereType<Json>()) {
      final connections = d['connections'];
      if (d['id'] is! String || connections is! List) continue;
      for (final c in connections) {
        if (c is List && c.length == 2 && c[0] == 'mac' && c[1] is String) {
          deviceMac[d['id'] as String] = c[1] as String;
        }
      }
    }
    final entityArea = <String, String>{};
    final entityDevice = <String, String>{};
    final hidden = <String>{};
    for (final e in entities.whereType<Json>()) {
      final id = e['entity_id'];
      if (id is! String) continue;
      final area = e['area_id'] as String? ?? deviceArea[e['device_id']];
      if (area != null) entityArea[id] = area;
      final device = e['device_id'];
      if (device is String) entityDevice[id] = device;
      if (e['hidden_by'] != null || e['disabled_by'] != null || e['entity_category'] != null) {
        hidden.add(id);
      }
    }
    return HaRegistry(
      areas: rooms,
      entityArea: entityArea,
      entityDevice: entityDevice,
      deviceMac: deviceMac,
      hidden: hidden,
    );
  }
}

String _friendlyName(String entityId, Json state) {
  final attrs = state['attributes'];
  final name = attrs is Json ? attrs['friendly_name'] : null;
  if (name is String && name.trim().isNotEmpty) return name.trim();
  final objectId = entityId.contains('.') ? entityId.split('.').last : entityId;
  final words = objectId.replaceAll('_', ' ');
  return words.isEmpty ? entityId : words[0].toUpperCase() + words.substring(1);
}

/// Retire le nom de la pièce, en tête ou en fin de nom :
/// « Salon Plafonnier » ou « Plafonnier Salon » → « Plafonnier ».
String _stripRoom(String name, String? roomName) {
  if (roomName == null) return name;
  final lower = name.toLowerCase();
  final room = roomName.toLowerCase();
  String? rest;
  if (lower.startsWith('$room ') && name.length > roomName.length + 1) {
    rest = name.substring(roomName.length + 1).trim();
  } else if (lower.endsWith(' $room') && name.length > roomName.length + 1) {
    rest = name.substring(0, name.length - roomName.length - 1).trim();
  }
  if (rest == null || rest.isEmpty) return name;
  return rest[0].toUpperCase() + rest.substring(1);
}

double? _num(dynamic v) => v is num ? v.toDouble() : (v is String ? double.tryParse(v) : null);

List<String> _strings(dynamic v) => v is List ? v.whereType<String>().toList() : const [];

/// Construit l'état complet de la maison à partir des entités Home Assistant.
HomeState mapHomeAssistant({
  required Map<String, Json> states,
  HaRegistry registry = HaRegistry.empty,
  List<ComputerConfig> computers = const [],
  List<double>? energyWeek,
  String energyUnit = 'kWh',
  Map<String, double>? brightnessMemory,
}) {
  final memory = brightnessMemory ?? <String, double>{};
  final roomNames = {for (final r in registry.areas) r.id: r.name};
  final computerEntities = {for (final c in computers) c.haEntity.trim()};

  final lights = <LightDevice>[];
  final climates = <ClimateDevice>[];
  final covers = <CoverDevice>[];
  final switches = <SwitchDevice>[];
  final scenes = <SceneItem>[];
  final vacuums = <VacuumDevice>[];
  final media = <MediaDevice>[];
  double? outdoorTemp;
  var weather = WeatherKind.unknown;

  final ids = states.keys.toList()..sort();

  // Appareils déjà présentés comme thermostats : leur interrupteur marche / arrêt (ex.
  // « Interrupteur de l'appareil » d'un radiateur Voltalis) ferait double emploi.
  final climateDevices = {
    for (final id in ids)
      if (haDomain(id) == 'climate' && registry.entityDevice[id] != null) registry.entityDevice[id]!,
  };

  // Charge de batterie connue pour chaque appareil (capteurs « battery »).
  final deviceBattery = <String, int>{};
  for (final id in ids) {
    if (haDomain(id) != 'sensor') continue;
    final attrs = states[id]!['attributes'];
    final device = registry.entityDevice[id];
    final level = _num(states[id]!['state']);
    if (attrs is Json && attrs['device_class'] == 'battery' && device != null && level != null) {
      deviceBattery[device] = level.round();
    }
  }

  for (final id in ids) {
    if (registry.hidden.contains(id) || computerEntities.contains(id)) continue;
    final s = states[id]!;
    final state = s['state'] as String? ?? 'unknown';
    final attrs = s['attributes'] is Json ? s['attributes'] as Json : const <String, dynamic>{};
    final roomId = registry.entityArea[id];
    final name = _stripRoom(_friendlyName(id, s), roomNames[roomId]);
    final available = state != 'unavailable';

    switch (haDomain(id)) {
      case 'light':
        final modes = _strings(attrs['supported_color_modes']);
        final dimmable = modes.isEmpty
            ? attrs.containsKey('brightness')
            : !(modes.length == 1 && modes.first == 'onoff');
        final raw = _num(attrs['brightness']);
        if (raw != null) memory[id] = (raw / 255).clamp(0.01, 1.0);
        lights.add(
          LightDevice(
            id: id,
            name: name,
            roomId: roomId,
            isOn: state == 'on',
            brightness: memory[id] ?? 1.0,
            dimmable: dimmable,
            available: available,
          ),
        );
      case 'climate':
        final presets = _strings(attrs['preset_modes']);
        final hvacModes = _strings(attrs['hvac_modes']);
        final preset = attrs['preset_mode'] as String?;
        final features = _num(attrs['supported_features'])?.toInt();
        final mode = state == 'off'
            ? ClimateMode.off
            : state == 'auto'
            ? ClimateMode.auto
            : preset == 'eco'
            ? ClimateMode.eco
            : (_awayPresets.contains(preset) ? ClimateMode.away : ClimateMode.comfort);
        climates.add(
          ClimateDevice(
            id: id,
            name: name,
            roomId: roomId,
            currentTemp: _num(attrs['current_temperature']),
            targetTemp: _num(attrs['temperature']) ?? _num(attrs['target_temp_low']) ?? 19,
            minTemp: _num(attrs['min_temp']) ?? 7,
            maxTemp: _num(attrs['max_temp']) ?? 30,
            step: _num(attrs['target_temp_step']) ?? 0.5,
            mode: mode,
            isHeating: attrs['hvac_action'] == 'heating',
            humidity: _num(attrs['current_humidity']),
            supportedModes: {
              if (hvacModes.contains('auto')) ClimateMode.auto,
              ClimateMode.comfort,
              if (presets.contains('eco')) ClimateMode.eco,
              if (presets.any(_awayPresets.contains)) ClimateMode.away,
              if (hvacModes.contains('off')) ClimateMode.off,
            },
            // Consigne réglable (TARGET_TEMPERATURE ou plage) ; inconnu = on suppose que oui.
            canSetTarget: features == null || features & 3 != 0,
            available: available,
          ),
        );
      case 'cover':
        final pos = _num(attrs['current_position']);
        covers.add(
          CoverDevice(
            id: id,
            name: name,
            roomId: roomId,
            position: pos?.round() ?? (state == 'open' || state == 'opening' ? 100 : 0),
            motion: switch (state) {
              'opening' => CoverMotion.opening,
              'closing' => CoverMotion.closing,
              _ => CoverMotion.idle,
            },
            supportsPosition: pos != null,
            available: available,
          ),
        );
      case 'switch':
        if (climateDevices.contains(registry.entityDevice[id])) continue;
        switches.add(
          SwitchDevice(
            id: id,
            name: name,
            roomId: roomId,
            isOn: state == 'on',
            kind: guessSwitchKind(name),
            available: available,
          ),
        );
      case 'vacuum':
        final battery = _num(attrs['battery_level'])?.round() ?? deviceBattery[registry.entityDevice[id]];
        vacuums.add(
          VacuumDevice(
            id: id,
            name: name,
            roomId: roomId,
            state: vacuumStateFromHomeAssistant(state),
            battery: battery,
            available: available,
          ),
        );
      case 'media_player':
        final features = _num(attrs['supported_features'])?.toInt() ?? 0;
        bool has(int flag) => features & flag != 0;
        final title = [
          attrs['media_title'],
          attrs['media_artist'],
        ].whereType<String>().where((t) => t.trim().isNotEmpty).join(' — ');
        media.add(
          MediaDevice(
            id: id,
            name: name,
            roomId: roomId,
            kind: guessMediaKind('${_friendlyName(id, s)} $id', attrs['device_class'] as String?),
            isOn: !const {'off', 'standby', 'unavailable', 'unknown'}.contains(state),
            isPlaying: state == 'playing',
            volume: _num(attrs['volume_level'])?.clamp(0.0, 1.0),
            muted: attrs['is_volume_muted'] == true,
            title: title.isNotEmpty ? title : (attrs['app_name'] as String? ?? attrs['source'] as String?),
            available: available,
            // Fonctions annoncées par Home Assistant (MediaPlayerEntityFeature).
            canTurnOn: has(128),
            canTurnOff: has(256),
            canVolume: has(4) || has(1024),
            canMute: has(8),
            canPlayPause: has(1) || has(16384),
            wakeMac: has(128) ? null : registry.deviceMac[registry.entityDevice[id]],
          ),
        );
      case 'scene' || 'script':
        scenes.add(SceneItem(id: id, name: name, kind: guessSceneKind(name)));
      case 'weather':
        if (outdoorTemp == null) {
          outdoorTemp = _num(attrs['temperature']);
          weather = weatherFromHomeAssistant(state);
        }
    }
  }

  final computerDevices = <ComputerDevice>[
    for (final c in computers)
      if (c.usesHomeAssistant)
        ComputerDevice(
          id: 'pc:${c.id}',
          name: c.name,
          state: switch (states[c.haEntity.trim()]?['state']) {
            'on' => PowerState.on,
            'off' => PowerState.off,
            _ => PowerState.unknown,
          },
          detail: c.host.isNotEmpty ? c.host : c.haEntity.trim(),
          canShutdown: haDomain(c.haEntity.trim()) != 'button' || c.haShutdownEntity.trim().isNotEmpty,
          isServer: c.isServer,
        ),
  ];

  // Une télé qui ne sait pas s'éteindre (DLNA) s'éteint avec la passerelle branchée dessus,
  // par HDMI-CEC : on retient celle de la même pièce qui sait s'éteindre.
  for (var i = 0; i < media.length; i++) {
    final m = media[i];
    if (m.kind != MediaKind.tv || m.canTurnOff || m.roomId == null) continue;
    final via = media.where((o) => o.kind == MediaKind.streamer && o.roomId == m.roomId && o.canTurnOff).firstOrNull;
    if (via != null) media[i] = m.copyWith(offVia: via.id);
  }

  // Ne garde que les pièces réellement utilisées.
  final usedRooms = {
    ...lights.map((d) => d.roomId),
    ...climates.map((d) => d.roomId),
    ...covers.map((d) => d.roomId),
    ...switches.map((d) => d.roomId),
    ...vacuums.map((d) => d.roomId),
    ...media.map((d) => d.roomId),
  };

  return HomeState(
    rooms: registry.areas.where((r) => usedRooms.contains(r.id)).toList(),
    lights: lights,
    climates: climates,
    covers: covers,
    switches: switches,
    computers: computerDevices,
    vacuums: vacuums,
    media: media,
    scenes: scenes,
    outdoorTemp: outdoorTemp,
    weather: weather,
    energyWeek: energyWeek,
    energyUnit: energyUnit,
  );
}

/// Service qui « déclenche » une entité d'action : appui sur un bouton, lancement
/// d'un script, ou extinction d'un interrupteur.
(String, String) triggerService(String entityId) {
  final domain = haDomain(entityId);
  return switch (domain) {
    // Commande REST déclarée dans configuration.yaml (ex. appel du service d'extinction d'un PC).
    'rest_command' => (domain, entityId.substring(domain.length + 1)),
    'button' || 'input_button' => (domain, 'press'),
    'script' || 'scene' => (domain, 'turn_on'),
    _ => (domain, 'turn_off'),
  };
}

/// Commande Home Assistant correspondant à un changement de mode de chauffage.
/// Renvoie une liste de couples (service, données) à exécuter dans l'ordre.
List<(String, Json)> climateModeCalls(Json? entityState, ClimateMode mode) {
  final attrs = entityState?['attributes'] is Json ? entityState!['attributes'] as Json : const <String, dynamic>{};
  final presets = _strings(attrs['preset_modes']);
  final hvacModes = _strings(attrs['hvac_modes']);
  if (mode == ClimateMode.off) {
    return [
      ('set_hvac_mode', {'hvac_mode': 'off'}),
    ];
  }
  if (mode == ClimateMode.auto) {
    return [
      ('set_hvac_mode', {'hvac_mode': 'auto'}),
    ];
  }
  final calls = <(String, Json)>[];
  final current = entityState?['state'];
  if (current == 'off' || current == 'auto') {
    // Un mode manuel quitte l'arrêt ou le programme.
    final heatMode = [
      'heat',
      'heat_cool',
      if (current == 'off') 'auto',
    ].firstWhere(hvacModes.contains, orElse: () => 'heat');
    calls.add(('set_hvac_mode', {'hvac_mode': heatMode}));
  }
  String? preset;
  switch (mode) {
    case ClimateMode.comfort:
      preset = presets.contains('comfort')
          ? 'comfort'
          : (presets.contains('home') ? 'home' : (presets.contains('none') ? 'none' : null));
    case ClimateMode.eco:
      preset = presets.contains('eco') ? 'eco' : null;
    case ClimateMode.away:
      preset = _awayPresets.firstWhere(presets.contains, orElse: () => '');
      if (preset.isEmpty) preset = null;
    case ClimateMode.off || ClimateMode.auto:
      break;
  }
  if (preset != null) calls.add(('set_preset_mode', {'preset_mode': preset}));
  return calls;
}

/// Agrège les statistiques journalières (`recorder/statistics_during_period`)
/// en 7 valeurs, de J-6 à aujourd'hui.
List<double>? parseEnergyWeek(dynamic result, String statisticId, DateTime now) {
  if (result is! Map) return null;
  final rows = result[statisticId];
  if (rows is! List) return null;
  final today = DateTime(now.year, now.month, now.day);
  final days = List<double>.filled(7, 0);
  for (final row in rows.whereType<Map>()) {
    final start = row['start'];
    DateTime? date;
    if (start is num) {
      date = DateTime.fromMillisecondsSinceEpoch(start.toInt());
    } else if (start is String) {
      date = DateTime.tryParse(start)?.toLocal();
    }
    final change = _num(row['change']);
    if (date == null || change == null) continue;
    final day = DateTime(date.year, date.month, date.day);
    final ago = (today.difference(day).inHours / 24).round();
    final index = 6 - ago;
    if (index >= 0 && index < 7) days[index] += change;
  }
  return days;
}

/// Service `media_player` et données correspondant à une commande multimédia.
///
/// Une télé dont le volume se règle directement monte ou descend de 2 % : le pas par
/// défaut de Home Assistant (10 %) est trop grand pour une télé.
(String, Json) mediaService(MediaCommand command, Json? state) {
  final attrs = (state?['attributes'] as Json?) ?? const <String, dynamic>{};
  final volume = _num(attrs['volume_level']);
  final canSet = (_num(attrs['supported_features'])?.toInt() ?? 0) & 4 != 0;
  final isTv =
      guessMediaKind(
        '${attrs['friendly_name'] ?? ''} ${state?['entity_id'] ?? ''}',
        attrs['device_class'] as String?,
      ) ==
      MediaKind.tv;
  if (isTv && canSet && volume != null) {
    if (command == MediaCommand.volumeUp) return ('volume_set', {'volume_level': (volume + 0.02).clamp(0.0, 1.0)});
    if (command == MediaCommand.volumeDown) return ('volume_set', {'volume_level': (volume - 0.02).clamp(0.0, 1.0)});
  }
  return _mediaDefaultService(command, attrs);
}

(String, Json) _mediaDefaultService(MediaCommand command, Json attrs) => switch (command) {
  MediaCommand.turnOn => ('turn_on', const {}),
  MediaCommand.turnOff => ('turn_off', const {}),
  MediaCommand.playPause => ('media_play_pause', const {}),
  MediaCommand.volumeUp => ('volume_up', const {}),
  MediaCommand.volumeDown => ('volume_down', const {}),
  MediaCommand.toggleMute => ('volume_mute', {'is_volume_muted': attrs['is_volume_muted'] != true}),
};

/// État d'une machine vu par Home Assistant, d'après le capteur de l'intégration Ping qui la
/// surveille : `binary_sensor.192_168_1_112`, ou un capteur renommé du nom de l'ordinateur.
/// `null` si aucun capteur ne la suit ou s'il est indisponible.
bool? haHostOnline(Map<String, Json> states, String host, {String? name}) {
  final ip = host.trim();
  if (ip.isEmpty) return null;
  final byId = 'binary_sensor.${ip.replaceAll('.', '_')}';
  final wanted = {ip.toLowerCase(), if (name != null && name.trim().isNotEmpty) name.trim().toLowerCase()};
  for (final entry in states.entries) {
    if (haDomain(entry.key) != 'binary_sensor') continue;
    final attrs = entry.value['attributes'];
    if (attrs is! Map || attrs['device_class'] != 'connectivity') continue;
    final friendly = (attrs['friendly_name'] as String? ?? '').trim().toLowerCase();
    if (entry.key != byId && !wanted.contains(friendly)) continue;
    return switch (entry.value['state']) {
      'on' => true,
      'off' => false,
      _ => null,
    };
  }
  return null;
}
