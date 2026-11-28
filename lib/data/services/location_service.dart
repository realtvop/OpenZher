import 'package:geolocator/geolocator.dart';

class DeviceLocation {
  final double latitude;
  final double longitude;
  final double accuracyMeters;

  const DeviceLocation({
    required this.latitude,
    required this.longitude,
    required this.accuracyMeters,
  });
}

class AppLocationException implements Exception {
  final String message;

  const AppLocationException(this.message);

  @override
  String toString() => message;
}

abstract interface class LocationProvider {
  Future<void> ensurePermission();

  Future<DeviceLocation> getCurrentLocation();
}

class GeolocatorLocationService implements LocationProvider {
  @override
  Future<void> ensurePermission() async {
    if (!await Geolocator.isLocationServiceEnabled()) {
      throw const AppLocationException('请先开启系统定位服务');
    }

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    if (permission == LocationPermission.deniedForever) {
      throw const AppLocationException('定位权限已被永久拒绝，请在系统设置中允许定位');
    }
    if (permission == LocationPermission.denied) {
      throw const AppLocationException('需要定位权限才能使用自动解锁');
    }

    final accuracy = await Geolocator.getLocationAccuracy();
    if (accuracy == LocationAccuracyStatus.reduced) {
      throw const AppLocationException('自动解锁需要精确定位，请在系统设置中开启精确位置');
    }
  }

  @override
  Future<DeviceLocation> getCurrentLocation() async {
    try {
      await ensurePermission();
      final position =
          await _readRecentPosition() ??
          await Geolocator.getCurrentPosition(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              timeLimit: Duration(seconds: 12),
            ),
          );
      return DeviceLocation(
        latitude: position.latitude,
        longitude: position.longitude,
        accuracyMeters: position.accuracy,
      );
    } on AppLocationException {
      rethrow;
    } catch (error) {
      throw AppLocationException('无法获取当前位置：$error');
    }
  }

  Future<Position?> _readRecentPosition() async {
    try {
      final position = await Geolocator.getLastKnownPosition();
      if (position == null) return null;

      final age = DateTime.now().difference(position.timestamp);
      if (!age.isNegative &&
          age <= const Duration(seconds: 30) &&
          position.accuracy <= 30) {
        return position;
      }
    } catch (_) {
      // A cached fix may be unavailable on this platform.
    }
    return null;
  }
}
