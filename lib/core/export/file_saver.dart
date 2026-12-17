// Saving an exported file, per platform: Android / iOS / desktop write it to
// a temporary file and open the share sheet (save to Files / Drive, send by
// WhatsApp or email...); the web app (PWA) starts a normal browser download.
export 'file_saver_io.dart' if (dart.library.js_interop) 'file_saver_web.dart';
