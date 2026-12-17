import 'dart:async';
import 'dart:js_interop';
import 'dart:typed_data';
import 'dart:ui';

import 'package:web/web.dart' as web;

/// Normal browser download through a temporary blob URL and an
/// <a download> link. Desktop browsers save it to Downloads; iPhone Safari
/// shows its download prompt (the file lands in Files > Downloads).
Future<void> saveExportedFile(
  Uint8List bytes,
  String filename,
  String mimeType, {
  Rect? origin,
}) async {
  final blob = web.Blob(<JSAny>[bytes.toJS].toJS, web.BlobPropertyBag(type: mimeType));
  final url = web.URL.createObjectURL(blob);
  final anchor = web.HTMLAnchorElement()
    ..href = url
    ..download = filename
    ..style.display = 'none';
  web.document.body!.append(anchor);
  anchor.click();
  anchor.remove();
  // Safari reads the blob after click() returns; free it a bit later
  Timer(const Duration(seconds: 60), () => web.URL.revokeObjectURL(url));
}
