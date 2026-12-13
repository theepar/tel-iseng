import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:tel_iseng/core/storage/local_store.dart';
import 'package:tel_iseng/core/tiles/offline_tiles.dart';
import 'package:tel_iseng/core/tiles/offline_tiles_io.dart';

Uint8List _buildMbtiles(Directory dir) {
  final path = '${dir.path}/src.mbtiles';
  final db = sqlite3.open(path);
  db.execute('CREATE TABLE metadata (name TEXT, value TEXT)');
  db.execute(
    'CREATE TABLE tiles (zoom_level INTEGER, tile_column INTEGER, tile_row INTEGER, tile_data BLOB)',
  );
  db.execute("INSERT INTO metadata VALUES ('format', 'png')");
  final stmt = db.prepare('INSERT INTO tiles VALUES (?, ?, ?, ?)');
  for (var i = 0; i < 200; i++) {
    stmt.execute([
      14,
      13000 + i,
      (1 << 14) - 1 - 7000,
      Uint8List.fromList(List.filled(512, i % 256)),
    ]);
  }
  stmt.close();
  db.close();
  return File(path).readAsBytesSync();
}

void main() {
  test('downloads, resumes after a cut and serves tiles offline', () async {
    final tmp = await Directory.systemTemp.createTemp('tiles_test');
    final bytes = _buildMbtiles(tmp);
    var served = bytes;
    var requests = 0;
    final ranges = <String?>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      requests++;
      final range = req.headers.value('range');
      ranges.add(range);
      if (requests == 1) {
        final socket = await req.response.detachSocket(writeHeaders: false);
        socket.add(
          'HTTP/1.1 200 OK\r\nContent-Length: ${bytes.length}\r\nConnection: close\r\n\r\n'
              .codeUnits,
        );
        socket.add(bytes.sublist(0, bytes.length ~/ 2));
        await socket.flush();
        socket.destroy();
        return;
      }
      if (range == null) {
        req.response.contentLength = served.length;
        req.response.add(served);
        await req.response.close();
        return;
      }
      final start = int.parse(
        RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!,
      );
      req.response.statusCode = 206;
      req.response.headers.set(
        'content-range',
        'bytes $start-${bytes.length - 1}/${bytes.length}',
      );
      req.response.contentLength = bytes.length - start;
      req.response.add(bytes.sublist(start));
      await req.response.close();
    });

    SharedPreferences.setMockInitialValues({});
    final store = await LocalStore.open();
    final tiles = IoOfflineTiles(
      regionSlug: 'test-region',
      apiBaseUrl: 'http://127.0.0.1:${server.port}',
      store: store,
      directory: '${tmp.path}/out',
    );
    await tiles.init();
    final info = {
      'version': '${bytes.length}',
      'url': '/tiles/test-region.mbtiles',
      'size_bytes': bytes.length,
    };

    await tiles.ensure(info);
    expect(tiles.state, OfflineTilesState.paused);
    expect(
      File('${tmp.path}/out/test-region.mbtiles.part').existsSync(),
      isTrue,
    );

    await tiles.ensure(info);
    expect(tiles.state, OfflineTilesState.ready);
    expect(ranges.last, startsWith('bytes='));
    expect(ranges.last, isNot('bytes=0-'));
    expect(tiles.installedBytes, bytes.length);

    final t = tiles.tile(14, 13005, 7000);
    expect(t, isNotNull);
    expect(t!.first, 5);
    expect(tiles.tile(14, 13005, 7001), isNull);
    expect(tiles.tile(15, 26010, 14000), isNull);

    final before = requests;
    await tiles.ensure(info);
    expect(requests, before);

    final savedRevision = tiles.revision;
    final source = '${tmp.path}/src.mbtiles';
    final db = sqlite3.open(source);
    db.execute('UPDATE tiles SET tile_data = ? WHERE tile_column = ?', [
      Uint8List.fromList(List.filled(512, 99)),
      13005,
    ]);
    db.close();
    served = File(source).readAsBytesSync();
    expect(served.length, bytes.length);
    await tiles.ensure({...info, 'version': 'replacement'});
    expect(tiles.state, OfflineTilesState.ready);
    expect(tiles.revision, greaterThan(savedRevision));
    expect(tiles.tile(14, 13005, 7000)!.first, 99);

    tiles.dispose();
    await server.close(force: true);
    await tmp.delete(recursive: true);
  });
}
