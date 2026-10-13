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
  final Set<String> disabledDoorLocationKeys;

  const AutoUnlockSettings({
    this.enabled = false,
    this.radiusMeters = defaultRadiusMeters,
    this.priority = AutoUnlockPriority.remoteFirst,
    this.doorLocations = const {},
    this.disabledDoorLocationKeys = const {},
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
    final disabledDoorLocationKeys = switch (json['disabledDoorLocationKeys']) {
      final List<dynamic> values =>
        values
            .map((value) => value.toString())
            .where((value) => value.isNotEmpty)
            .toSet(),
      _ => <String>{},
    };
    return AutoUnlockSettings(
      enabled: json['enabled'] == true,
      radiusMeters: radius
          .clamp(minimumRadiusMeters, maximumRadiusMeters)
          .toDouble(),
      priority: priority,
      doorLocations: Map.unmodifiable(locations),
      disabledDoorLocationKeys: Set.unmodifiable(disabledDoorLocationKeys),
    );
  }

  Map<String, Object> toJson() => {
    'enabled': enabled,
    'radiusMeters': radiusMeters,
    'priority': priority.name,
    'doorLocations': {
      for (final entry in doorLocations.entries)
        entry.key: entry.value.toJson(),
    },
    'disabledDoorLocationKeys': disabledDoorLocationKeys.toList(),
  };

  double get correctionThresholdMeters => math.max(30, radiusMeters * 2);

  AutoUnlockSettings copyWith({
    bool? enabled,
    double? radiusMeters,
    AutoUnlockPriority? priority,
    Map<String, DoorLocation>? doorLocations,
    Set<String>? disabledDoorLocationKeys,
  }) {
    return AutoUnlockSettings(
      enabled: enabled ?? this.enabled,
      radiusMeters: (radiusMeters ?? this.radiusMeters)
          .clamp(minimumRadiusMeters, maximumRadiusMeters)
          .toDouble(),
      priority: priority ?? this.priority,
      doorLocations: Map.unmodifiable(doorLocations ?? this.doorLocations),
      disabledDoorLocationKeys: Set.unmodifiable(
        disabledDoorLocationKeys ?? this.disabledDoorLocationKeys,
      ),
    );
  }

  AutoUnlockSettings withDoorLocation(DoorLocation location) {
    return copyWith(
      doorLocations: {...doorLocations, location.deviceKey: location},
    );
  }

  AutoUnlockSettings withoutDoorLocation(String deviceKey) {
    final updatedLocations = Map<String, DoorLocation>.of(doorLocations)
      ..remove(deviceKey);
    return copyWith(doorLocations: updatedLocations);
  }

  AutoUnlockSettings withDoorLocationDisabled(
    String deviceKey, {
    required bool disabled,
  }) {
    final updatedKeys = Set<String>.of(disabledDoorLocationKeys);
    if (disabled) {
      updatedKeys.add(deviceKey);
    } else {
      updatedKeys.remove(deviceKey);
    }
    return copyWith(disabledDoorLocationKeys: updatedKeys);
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
