import '../storage/local_store.dart';

enum TileNetwork { ask, wifiOnly, anyNetwork }

enum TileHold { none, needsChoice, waitingForWifi }

typedef MeteredProbe = Future<bool> Function();

class TilePolicy {
  TilePolicy(this._store, {MeteredProbe? isMetered})
    : _isMetered = isMetered ?? _unmetered;

  static const String storageKey = 'settings.tiles_network';
  static const int largeBytes = 25 * 1024 * 1024;

  final LocalStore _store;
  final MeteredProbe _isMetered;

  static Future<bool> _unmetered() async => false;

  TileNetwork get network => switch (_store.getString(storageKey)) {
    'wifi' => TileNetwork.wifiOnly,
    'any' => TileNetwork.anyNetwork,
    _ => TileNetwork.ask,
  };

  Future<void> setNetwork(TileNetwork value) =>
      _store.setString(storageKey, switch (value) {
        TileNetwork.ask => null,
        TileNetwork.wifiOnly => 'wifi',
        TileNetwork.anyNetwork => 'any',
      });

  Future<TileHold> check(int bytes) async {
    if (bytes < largeBytes) return TileHold.none;
    if (network == TileNetwork.anyNetwork) return TileHold.none;
    if (!await _isMetered()) return TileHold.none;
    return network == TileNetwork.wifiOnly
        ? TileHold.waitingForWifi
        : TileHold.needsChoice;
  }
}
