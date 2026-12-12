import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:latlong2/latlong.dart';

enum LocationAccess { unknown, granted, denied, deniedForever, serviceOff }

class LocationService extends ChangeNotifier {
  LatLng? _position;
  double? _heading;

  static const double minSpeedForHeading = 1.0;
  LocationAccess _access = LocationAccess.unknown;
  StreamSubscription<Position>? _sub;
  Future<void>? _starting;
  int _generation = 0;

  LatLng? get position => _position;

  double? get heading => _heading;
  LocationAccess get access => _access;
  bool get granted => _access == LocationAccess.granted;

  Future<LocationAccess> refreshAccess() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return _setAccess(LocationAccess.serviceOff);
      }
      return _setAccess(_map(await Geolocator.checkPermission()));
    } catch (e) {
      debugPrint('location check failed: $e');
      return _access;
    }
  }

  Future<LocationAccess> request() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        return _setAccess(LocationAccess.serviceOff);
      }
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      final access = _setAccess(_map(permission));
      if (access == LocationAccess.granted) await start();
      return access;
    } catch (e) {
      debugPrint('location request failed: $e');
      return _access;
    }
  }

  Future<void> start() {
    if (!granted || (_sub != null && _position != null)) return Future.value();
    final generation = _generation;
    return _starting ??= _start(generation).whenComplete(() {
      if (generation == _generation) _starting = null;
    });
  }

  Future<void> _start(int generation) async {
    try {
      if (!kIsWeb) {
        final last = await Geolocator.getLastKnownPosition();
        if (generation != _generation) return;
        if (last != null && _position == null) _update(last);
      }
      final now = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 15),
        ),
      );
      if (generation != _generation) return;
      _update(now);
    } catch (e) {
      debugPrint('location fix failed: $e');
    }
    if (generation != _generation) return;
    try {
      _sub ??=
          Geolocator.getPositionStream(
            locationSettings: const LocationSettings(
              accuracy: LocationAccuracy.high,
              distanceFilter: 10,
            ),
          ).listen((position) {
            if (generation == _generation) _update(position);
          }, onError: (Object e) => debugPrint('location stream: $e'));
    } catch (e) {
      debugPrint('location stream failed to start: $e');
    }
  }

  void stop() {
    _generation++;
    _starting = null;
    unawaited(_sub?.cancel());
    _sub = null;
    _position = null;
    _heading = null;
  }

  Future<bool> openSettings() => Geolocator.openAppSettings();

  Future<bool> openLocationSettings() => Geolocator.openLocationSettings();

  void _update(Position p) {
    _position = LatLng(p.latitude, p.longitude);
    final moving = p.speed.isFinite && p.speed >= minSpeedForHeading;
    _heading = moving && p.heading.isFinite && p.heading >= 0
        ? p.heading % 360
        : null;
    notifyListeners();
  }

  LocationAccess _setAccess(LocationAccess a) {
    if (a != _access) {
      _access = a;
      if (!granted) stop();
      notifyListeners();
    }
    return a;
  }

  static LocationAccess _map(LocationPermission p) => switch (p) {
    LocationPermission.always ||
    LocationPermission.whileInUse => LocationAccess.granted,
    LocationPermission.deniedForever => LocationAccess.deniedForever,
    LocationPermission.denied => LocationAccess.denied,
    LocationPermission.unableToDetermine => LocationAccess.unknown,
  };

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
