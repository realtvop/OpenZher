import 'dart:math' as math;

enum AutoUnlockPriority {
  remoteFirst,
  bluetoothFirst;

  String get label => switch (this) {
    AutoUnlockPriority.remoteFirst => '网络优先',
    AutoUnlockPriority.bluetoothFirst => '蓝牙优先',
  };
}

class DoorLocation {
  final String deviceKey;
  final String deviceName;
  final double latitude;
  final double longitude;
  final double accuracyMeters;
  final DateTime savedAt;

  const DoorLocation({
    required this.deviceKey,
    required this.deviceName,
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
    required this.savedAt,
  });

  factory DoorLocation.fromJson(Map<String, dynamic> json) {
    return DoorLocation(
      deviceKey: json['deviceKey']?.toString() ?? '',
      deviceName: json['deviceName']?.toString() ?? '',
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
      accuracyMeters: (json['accuracyMeters'] as num?)?.toDouble() ?? 0,
      savedAt:
          DateTime.tryParse(json['savedAt']?.toString() ?? '')?.toUtc() ??
          DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
    );
  }

  Map<String, Object> toJson() => {
    'deviceKey': deviceKey,
    'deviceName': deviceName,
    'latitude': latitude,
    'longitude': longitude,
    'accuracyMeters': accuracyMeters,
    'savedAt': savedAt.toUtc().toIso8601String(),
  };
}

class AutoUnlockSettings {
  static const double minimumRadiusMeters = 5;
  static const double maximumRadiusMeters = 20;
  static const double defaultRadiusMeters = 10;

  final bool enabled;
  final double radiusMeters;
  final AutoUnlockPriority priority;
  final Map<String, DoorLocation> doorLocations;
  final List<String> doorOrder;

  const AutoUnlockSettings({
    this.enabled = false,
    this.radiusMeters = defaultRadiusMeters,
    this.priority = AutoUnlockPriority.remoteFirst,
    this.doorLocations = const {},
    this.doorOrder = const [],
  });

  factory AutoUnlockSettings.fromJson(Map<String, dynamic> json) {
    final rawLocations = json['doorLocations'];
    final locations = <String, DoorLocation>{};
    if (rawLocations is Map) {
      for (final entry in rawLocations.entries) {
        if (entry.value is! Map) continue;
        final location = DoorLocation.fromJson(
          (entry.value as Map).map(
            (key, value) => MapEntry(key.toString(), value),
          ),
        );
        if (location.deviceKey.isNotEmpty) {
          locations[entry.key.toString()] = location;
        }
      }
    }

    final rawPriority = json['priority']?.toString();
    final priority = AutoUnlockPriority.values.firstWhere(
      (value) => value.name == rawPriority,
      orElse: () => AutoUnlockPriority.remoteFirst,
    );
    final radius =
        (json['radiusMeters'] as num?)?.toDouble() ?? defaultRadiusMeters;
    final rawDoorOrder = json['doorOrder'];
    final doorOrder = rawDoorOrder is List
        ? rawDoorOrder.map((value) => value.toString()).toList()
        : const <String>[];

    return AutoUnlockSettings(
      enabled: json['enabled'] == true,
      radiusMeters: radius
          .clamp(minimumRadiusMeters, maximumRadiusMeters)
          .toDouble(),
      priority: priority,
      doorLocations: Map.unmodifiable(locations),
      doorOrder: List.unmodifiable(doorOrder),
    );
  }

  Map<String, Object> toJson() => {
    'enabled': enabled,
    'radiusMeters': radiusMeters,
    'priority': priority.name,
    'doorOrder': orderedDoorKeys,
    'doorLocations': {
      for (final entry in doorLocations.entries)
        entry.key: entry.value.toJson(),
    },
  };

  double get correctionThresholdMeters => math.max(30, radiusMeters * 2);

  List<String> get orderedDoorKeys {
    final seen = <String>{};
    return List.unmodifiable(
      [...doorOrder, ...doorLocations.keys].where(
        (key) => doorLocations.containsKey(key) && seen.add(key),
      ),
    );
  }

  List<DoorLocation> get orderedDoorLocations =>
      List.unmodifiable(orderedDoorKeys.map((key) => doorLocations[key]!));

  AutoUnlockSettings copyWith({
    bool? enabled,
    double? radiusMeters,
    AutoUnlockPriority? priority,
    Map<String, DoorLocation>? doorLocations,
    List<String>? doorOrder,
  }) {
    return AutoUnlockSettings(
      enabled: enabled ?? this.enabled,
      radiusMeters: (radiusMeters ?? this.radiusMeters)
          .clamp(minimumRadiusMeters, maximumRadiusMeters)
          .toDouble(),
      priority: priority ?? this.priority,
      doorLocations: Map.unmodifiable(doorLocations ?? this.doorLocations),
      doorOrder: List.unmodifiable(doorOrder ?? this.doorOrder),
    );
  }

  AutoUnlockSettings withDoorLocation(DoorLocation location) {
    final order = [...orderedDoorKeys];
    if (!order.contains(location.deviceKey)) {
      order.add(location.deviceKey);
    }
    return copyWith(
      doorLocations: {...doorLocations, location.deviceKey: location},
      doorOrder: order,
    );
  }

  AutoUnlockSettings reorderDoors(List<String> orderedKeys) {
    final knownKeys = orderedKeys.where(doorLocations.containsKey).toList();
    return copyWith(
      doorOrder: [
        ...knownKeys,
        ...orderedDoorKeys.where((key) => !knownKeys.contains(key)),
      ],
    );
  }
}

double distanceBetweenCoordinates({
  required double latitudeA,
  required double longitudeA,
  required double latitudeB,
  required double longitudeB,
}) {
  const earthRadiusMeters = 6371000.0;
  final latitudeDelta = _toRadians(latitudeB - latitudeA);
  final longitudeDelta = _toRadians(longitudeB - longitudeA);
  final a =
      math.pow(math.sin(latitudeDelta / 2), 2) +
      math.cos(_toRadians(latitudeA)) *
          math.cos(_toRadians(latitudeB)) *
          math.pow(math.sin(longitudeDelta / 2), 2);
  final normalizedA = a.clamp(0, 1).toDouble();
  return earthRadiusMeters *
      2 *
      math.atan2(math.sqrt(normalizedA), math.sqrt(1 - normalizedA));
}

double _toRadians(double degrees) => degrees * math.pi / 180;
