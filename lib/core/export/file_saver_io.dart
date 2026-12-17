import 'dart:io';
import 'dart:typed_data';
import 'dart:ui';

import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Writes [bytes] to the app's temporary folder and opens the share sheet.
/// [origin]: where the share popover points on iPad / desktop.
Future<void> saveExportedFile(
  Uint8List bytes,
  String filename,
  String mimeType, {
  Rect? origin,
}) async {
  final dir = Directory('${(await getTemporaryDirectory()).path}/exports');
  if (dir.existsSync()) {
    // Only the latest export is kept (patient data; no pile-up of copies)
    for (final old in dir.listSync()) {
      try {
        old.deleteSync();
      } catch (_) {}
    }
  } else {
    dir.createSync(recursive: true);
  }
  final file = File('${dir.path}/$filename');
  await file.writeAsBytes(bytes, flush: true);
  await SharePlus.instance.share(ShareParams(
    files: [XFile(file.path, mimeType: mimeType, name: filename)],
    subject: filename,
    sharePositionOrigin: origin,
  ));
}
