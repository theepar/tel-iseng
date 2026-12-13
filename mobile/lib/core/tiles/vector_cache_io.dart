import 'dart:io';

import 'package:path_provider/path_provider.dart';

Future<Directory> vectorCacheFolder(String version) async {
  final temp = await getTemporaryDirectory();
  return Directory('${temp.path}/vector_tiles/$version');
}
