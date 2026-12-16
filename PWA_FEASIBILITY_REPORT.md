# Axon — Flutter Web PWA Feasibility Report (iPhone distribution)

Date: 2026-10-22 · Scope: whole repo (Flutter `lib/`, Django backend, `deploy/`, `web/`) · Analysis only, no source code changed.

Evidence base: static review of all 80 Dart files (~14k lines) and the Django apps, plus one real `flutter build web --release` run (Flutter 3.44.8, the version pinned in `codemagic.yaml`). The build output went to the git-ignored `build/web/`.

---

## 1. Overall verdict

**Partially. Axon can run as an iPhone PWA with feature parity on everything except a few areas, but it does not work today, and three things need real engineering:**

| Area | Today on web | After the work in §8 |
|---|---|---|
| Login / roles / routing | **Broken**: app hangs on the splash screen (see §3, item 1) | Works |
| Cases, treatments, sessions, AttackEvent, evaluations, charts | Code is web-safe (pure Dio + widgets) | Works, same as native |
| Text chat | Works (polling) | Works |
| Voice messages: record | **Broken** (`path_provider`, `dart:io` File) | Works on iOS 16.4+, with caveats (§9) |
| Voice messages: upload | **Broken** (`MultipartFile.fromFile`), and the backend would very likely reject Safari recordings (§4.3) | Works after a backend fix |
| Voice messages: playback | **Broken** (file cache on disk) | Works, with an iOS autoplay caveat |
| Push notifications | **Silently off** (no web Firebase config; on iPhone the code also takes the "iOS without push" early return) | Works **only** on iOS 16.4+, **only** after Add to Home Screen, **only** after the user taps an "enable notifications" button |
| In-app update (APK) | **Crashes** the splash flow | Not needed on web (deploys are instant) |

The build compiles: `flutter build web` succeeds, and the only warnings are Wasm-incompatibility in `flutter_secure_storage_web`. **Nothing in the codebase makes a PWA impossible.** The work is moderate (≈ 2–3 developer-weeks, §8). The remaining gap to native is a set of iOS Safari limitations that no code can remove (§9).

---

## 2. Package compatibility (`pubspec.yaml`)

| Package | Version | Flutter Web | Notes / alternative |
|---|---|---|---|
| flutter, flutter_localizations | sdk | ✅ | — |
| flutter_riverpod | ^2.5.1 | ✅ | — |
| go_router | ^14.2.0 | ✅ | Default hash URLs (`/#/…`) are fine for a PWA. Path URLs need an nginx `try_files` fallback. |
| dio | ^5.5.0 | ✅ (browser XHR adapter) | `MultipartFile.fromFile` is **not** supported on web; use `MultipartFile.fromBytes`. Custom response headers (`X-Case-Status`) are only readable cross-origin if the server exposes them (§5). |
| fl_chart | ^0.69.0 | ✅ | — |
| flutter_secure_storage | ^9.2.2 | ⚠️ Works but **is not secure on web** | v9's web impl (`flutter_secure_storage_web 1.2.1`) stores the AES key **in `localStorage` next to the ciphertext** (verified in the package source), so it is obfuscation only. It is also not Wasm-compatible (build warning). See §4.1 for the recommended token design. |
| package_info_plus | ^8.0.0 | ✅ | Reads `version.json` on web. |
| url_launcher | ^6.3.0 | ✅ | `LaunchMode.externalApplication` opens Safari from a standalone PWA. Fine for the developer link. |
| firebase_core | ^3.6.0 | ✅ | Needs explicit `FirebaseOptions` for web. `Firebase.initializeApp()` with no options throws on web (today this is caught, so push is silently off). |
| firebase_messaging | ^15.1.3 | ✅ (web) | Needs `firebase-messaging-sw.js`, a VAPID key, and `getToken(vapidKey:)`. `getAPNSToken()` and `onBackgroundMessage` (Dart) do not apply on web; background handling moves into the service worker. |
| record | ^7.1.2 | ✅ (`record_web 2.1.3`) | On web `start(path:)` is ignored and `stop()` returns a **`blob:` URL**, not a file path. `AudioEncoder.aacLc` maps to `audio/mp4;codecs=mp4a(.40.2)`, which Safari supports. Browsers without MP4 recording throw `"aacLc not supported"`; fall back to `AudioEncoder.opus` (`audio/webm;codecs=opus`). |
| just_audio | ^0.10.6 | ✅ (`just_audio_web`, HTML `<audio>`) | `setFilePath` is unusable on web. Use `setUrl(blobUrl)`. The `<audio>` element cannot send an `Authorization` header, so fetch bytes with Dio, then use a Blob URL. |
| path_provider | ^2.1.6 | ❌ No web implementation | `getTemporaryDirectory()` throws `MissingPluginException`. Workaround: no file system on web. Keep the recording as a blob URL/bytes and cache voice notes in memory (`Map<int, Uint8List>` or blob URLs), revoked on logout. |
| flutter_launcher_icons (dev) | ^0.14.3 | ✅ | Can also generate `web/icons/*` (`web: generate: true, background_color/theme_color`). |

Not present (so not a concern): image_picker, file_picker, local notifications, sqflite/hive, connectivity, background_fetch, permission_handler.

---

## 3. Platform-specific code that breaks on web

| # | File:line | Code | Effect on web | Fix |
|---|---|---|---|---|
| 1 | `lib/core/update/app_update_provider.dart:1,21` | `import 'dart:io' show Platform;` … `if (!Platform.isAndroid) return null;` | `Platform.isAndroid` throws `UnsupportedError` on web. The provider fails, and `lib/features/auth/splash_screen.dart:101` `await ref.read(appUpdateProvider.future)` rethrows, so `_enter()` aborts **before** `splashEnteredProvider` is set. **The user is stuck on the splash screen. This is a hard blocker.** | `if (kIsWeb \|\| defaultTargetPlatform != TargetPlatform.android) return null;` |
| 2 | `lib/features/chat/presentation/voice_message_widgets.dart:2,6,59-63` | `dart:io`, `getTemporaryDirectory()`, `start(..., path: '${dir.path}/voice_….m4a')` | Recording fails (`MissingPluginException`) and the user sees "failed". | On web, pass a dummy path; `stop()` returns a blob URL. |
| 3 | `voice_message_widgets.dart:126-131` | `_deleteFile` → `File(path).exists()/delete()` | Throws asynchronously (already `.ignore()`d, so it's harmless but noisy). | On web, `URL.revokeObjectURL` instead. |
| 4 | `voice_message_widgets.dart` (playback, ~`toggle`) | `VoiceCache.fileFor` + `file.exists()` + `_player.setFilePath(file.path)` | Playback is broken. | Web: bytes → Blob URL (memory cache) → `setUrl`. |
| 5 | `lib/features/chat/data/voice_cache.dart:1,3,11,16` | `Directory`/`File` under the temp dir | Throws on web. | Conditional import: in-memory cache on web. `clear()` revokes the URLs. |
| 6 | `lib/features/chat/data/chat_repository.dart:1,76-80` | `MultipartFile.fromFile(filePath, filename: 'voice.m4a', contentType: audio/mp4)` | `UnsupportedError` on web. | Fetch the blob URL's bytes, then `MultipartFile.fromBytes(..., filename/contentType per actual mime)`. |
| 7 | `chat_repository.dart:100-102` | `File('$savePath.part').writeAsBytes(...).rename(...)` | Throws on web. | Return bytes instead of writing a file. |
| 8 | `lib/core/notifications/fcm_service.dart:56,58,62` | `_isIOS => defaultTargetPlatform == TargetPlatform.iOS`; `if (_isIOS && !_iosPushEnabled) return;` | On web, `defaultTargetPlatform` follows the **browser OS**, so on an iPhone the PWA reports iOS and **exits init early: no push**. If it got further, `_platform` would send `'ios'`, and `_waitForApnsToken()` calls `getAPNSToken()`, which is unsupported on web. | Add a `kIsWeb` branch: platform `'web'`, no APNs wait, `getToken(vapidKey: …)`. |
| 9 | `fcm_service.dart:83` | `requestPermission()` called automatically after login | On iOS Safari, notification permission **must be requested from a user gesture** inside an installed PWA. An automatic call is rejected/ignored. | On web, show an explicit "تفعيل الإشعارات" button (e.g. in Settings or a banner) that calls `requestPermission()`. |
| 10 | `lib/main.dart:19-20` | `Firebase.initializeApp()` (no options); `FirebaseMessaging.onBackgroundMessage(...)` | Throws on web without options (caught, so push is off). `onBackgroundMessage` is not used on web. | `DefaultFirebaseOptions.currentPlatform` with a `web` entry; skip `onBackgroundMessage` when `kIsWeb`. |
| 11 | `lib/core/update/update_dialog.dart:33` | Opens the APK URL | Unreachable on web once #1 is fixed. | No change needed. |

Checked and found clean: no `dart:html`, no `MethodChannel`, no other `Platform.` use, no `image_picker`/file pickers, no `Image.file`. All models, repositories (except chat voice), screens, charts, the calendar and `baghdad_time.dart` are pure Dart/Flutter.

---

## 4. Feature-by-feature review (patient / doctor / engineer)

All three roles share the same auth, network, and chat stack. Role-specific screens (`features/patient`, `features/doctor`, `features/engineer`, `case_summary`, `attack_stats`) are plain widgets on top of Dio repositories, with no platform code. So the per-role picture differs only in which features each role uses.

| Feature | Patient | Doctor | Engineer | Web status |
|---|---|---|---|---|
| Login / session restore / logout / delete account | ✓ | ✓ | ✓ | Works after §3 #1; token storage needs redesign (§4.1) |
| Cases list/details, evaluations, treatment plan | view | create/edit | view (device side) | ✅ as-is |
| Treatment sessions (+ device parameters JSON) | view | create/edit | view/setup | ✅ as-is |
| AttackEvent logging + monthly confirmation + stats chart | log | view | — | ✅ as-is |
| Devices / clinics / device types | — | — | manage | ✅ as-is (date picker, forms) |
| Text chat (medical / technical) | ✓ | ✓ | ✓ inbox | ✅ (8 s polling in chat, 15 s unread badge) |
| Voice messages | ✓ | ✓ | ✓ | ❌ until §3 #2–7 and the backend fix |
| Push (new message, attack reminder) | ✓ | ✓ | ✓ | ❌ until §4.4 |

### 4.1 Authentication and token storage

- **Now:** JWT access (30 min) + refresh (7 days, rotated and blacklisted) via SimpleJWT. Stored with `flutter_secure_storage` (`lib/core/auth/token_storage.dart`), which uses Keystore/Keychain on native. `ApiClient` adds `Authorization: Bearer` and does single-flight refresh (`lib/core/network/api_client.dart`).
- **On web as-is:** both tokens end up in `localStorage`, with the encryption key in the same `localStorage`. Any script running on the origin (XSS, a compromised CDN script) can read a 7-day refresh token. That is a credential to a patient's medical record.
- **Recommended web design** (medium effort, backend + client):
  1. Serve the PWA **same-origin** with the API (§5.1).
  2. **Refresh token in an `HttpOnly; Secure; SameSite=Strict; Path=/api/auth/` cookie**, set by `login/` and `refresh/` and cleared by `logout/` and `delete-account/`. The response body omits `refresh` for web clients (e.g. request flag `client=web`). Native keeps the current body-based flow unchanged.
  3. **Access token in memory only** (a Dart variable). On reload, call `refresh/` (the cookie is sent automatically) to get a new access token.
  4. CSRF: with `SameSite=Strict` and same-origin, the cookie is never sent cross-site. Add a cheap check on `refresh/` anyway: require a custom header such as `X-Requested-With: axon` (which forces a CORS preflight) or a double-submit token.
  5. Keep rotation + blacklist. That already limits a stolen refresh token.
- **Cheaper fallback** (small effort): keep tokens in `localStorage` but shorten `REFRESH_TOKEN_LIFETIME` for web clients and ship a strict CSP (§7). This is acceptable for a pilot but weaker.
- **iOS specifics:** a Home Screen PWA has **its own storage and cookie jar, separate from Safari**. Logging in inside Safari does not log the installed app in, and vice versa. WebKit's 7-day storage eviction does not apply to Home Screen apps, and the refresh token expires after 7 days anyway, so patients who don't open the app for a week log in again. Native has the same behavior.

### 4.2 Cases, treatments, sessions, AttackEvent, evaluations

Pure REST through Dio, so these work unchanged. Points to check during QA:
- `getAllPages` builds `?page=` itself, which avoids the http/https `next` issue. Fine on web.
- `fl_chart` and the custom session calendar render identically under CanvasKit.
- Forms use `TextInputType.number/phone/email`. iOS Safari shows the right keyboards, but Flutter-web text editing on iOS (cursor handles, selection, Arabic RTL caret movement, autocorrect bar) is noticeably less polished than native (§9).
- Date pickers (`showDatePicker`) work. Time zone logic (`baghdad_time.dart`) is pure Dart.

### 4.3 Text chat and voice messages

**Text chat:** works. Polling uses `Timer.periodic`, which runs while the PWA is in the foreground. iOS suspends a backgrounded PWA within seconds, so the Timer stops and resumes on return. That is fine. Native behaves similarly.

**Recording:**
- iPhone Safari / Home Screen PWA: `MediaRecorder` with `audio/mp4;codecs=mp4a.40.2`, i.e. **AAC in MP4, the same codec as native**. Mic access via `getUserMedia` works in standalone PWAs, but iOS may **re-prompt for microphone permission on each app launch/session** (long-standing WebKit behavior for Home Screen apps).
- Android Chrome / desktop Chrome (only relevant if Android users or doctors use the web app instead of the APK): recent Chrome versions can record `audio/mp4` (AAC), but some versions and browsers only offer `audio/webm;codecs=opus`. `record_web` throws if `aacLc` is unsupported, so the client must fall back to `AudioEncoder.opus`.

**Upload — backend gate (`chat/voice.py`):**
- Only `.m4a` + `audio/mp4|m4a|x-m4a|aac` is accepted, and `aac_duration_seconds()` reads the duration from `moov/trak/mdia/mdhd`.
- Safari's `MediaRecorder` writes **fragmented MP4** (`ftyp, moov(mvex), moof, mdat, …`). In fragmented files the `mdhd` duration is normally **0**, because the real duration lives in the `moof/trun` boxes. The current validator would then return `0` and reject with "الرسالة الصوتية فارغة.", or with "صيغة … غير مدعومة" if the blob's MIME type carries a `;codecs=` suffix. The suffix is stripped by `split(';')`, so that part is probably fine. **This is very likely to reject every iPhone-PWA voice note.** Confirm with one real Safari recording before deciding on the fix.
- WebM/Opus uploads (Chrome fallback) are rejected outright (`'audio track is not AAC'` / extension check).

**Recommendation: normalize on the server to one format (AAC-LC mono 64 kbps, non-fragmented `.m4a`, `+faststart`).**
- Install `ffmpeg` on the server. For uploads that are not already a "plain" m4a (fragmented MP4 or WebM), run `ffmpeg -i in -vn -ac 1 -c:a aac -b:a 64k -movflags +faststart out.m4a`, then run the existing duration check on the output. Use `ffprobe` or the existing parser.
- Cost: about 0.1–0.3 s CPU per 2-minute note. Run it synchronously in the request (notes are ≤ 2 min / ≤ 5 MB) with a timeout. Keep the 120 s limit, which should be checked via `ffprobe` *before* transcoding.
- Result: every stored file is identical whatever the sender (native Android, native iOS, iPhone PWA, Chrome). Playback is guaranteed everywhere: ExoPlayer, AVPlayer, and Safari/Chrome `<audio>` all play AAC m4a. No client-side format negotiation is needed, and the DB/storage model (`*.m4a`, `audio/mp4`) stays unchanged.
- Cheaper alternative if you only target iPhone PWA + native: extend `aac_duration_seconds` to handle fragmented MP4 (sum `trun` sample durations, or read `mvex/mehd`) and accept the file as-is. Native players handle fragmented AAC fine. This is less robust than transcoding and does not cover Chrome/WebM.

**Playback:**
- The audio endpoint requires `Authorization: Bearer` (good: voice files are private and served via X-Accel, `Cache-Control: private, no-store`). An `<audio src>` cannot send that header, so on web: Dio GET (bytes) → `Blob` → `URL.createObjectURL` → `just_audio.setUrl(blobUrl)`. Keep blobs in memory and revoke them on logout, which replaces `VoiceCache.clear()`.
- **iOS autoplay rule:** Safari only allows `play()` inside a user gesture. The current flow is tap → `await downloadVoice(...)` → `play()`, and the async download breaks the gesture chain, so the first tap on an uncached note may download and then **not play** (`NotAllowedError`), needing a second tap. Mitigation: start/unlock the player synchronously on tap (e.g. set the source and call `play()` immediately on a pre-created element), or prefetch voice notes when the chat opens. Must be tested on a real iPhone.
- Cross-device: with server-side normalization, every client plays every message. Without it, iPhone Safari can play WebM/Opus only on recent iOS versions, and older native Android players may struggle with fragmented MP4. That's another reason to normalize.

### 4.4 Push notifications

**Now:**
- Backend: `firebase-admin` → `messaging.send_each_for_multicast` (`notifications/services.py`), with tokens in `DeviceToken(platform ∈ {android, ios})`. Triggered by new chat messages (`chat/notifications.py`) and `send_attack_reminders` (systemd timer).
- Client: `firebase_messaging` with FCM token registration at `/api/fcm-token/`, a foreground SnackBar, and tap → chat route. No local-notifications package.

**What iOS Web Push requires (iOS/iPadOS 16.4+):**
1. The PWA must be **installed via Share → Add to Home Screen**. Web Push is **not available in a normal Safari tab**. (Since iOS 16.4, Chrome/Edge on iOS can also add to Home Screen.)
2. A `manifest.json` with `display: standalone` (already there).
3. A **service worker** handling `push` and `notificationclick`. With FCM this is `web/firebase-messaging-sw.js` (imports the Firebase compat SDK, `messaging.onBackgroundMessage`, and click → `clients.openWindow('/#/…chat route…')`).
4. A **VAPID key pair**. With FCM, generate it in Firebase Console → Cloud Messaging → Web Push certificates, and pass the public key to `getToken(vapidKey:)`.
5. **Permission requested from a user tap** (§3 #9). If the user declines, iOS will not ask again; they have to enable it in Settings → Notifications → Axon.
6. **No silent pushes:** every push must display a notification, or WebKit may revoke the subscription. The backend already always sends a `notification` block. Keep it that way.

**Recommended approach: keep FCM.** FCM Web supports Safari/iOS Web Push (it wraps the standard Web Push protocol + VAPID), so the backend sender stays the same. Changes:
- Client: a web branch in `FcmService` (platform `'web'`, no APNs wait, `getToken(vapidKey:)`, gesture-triggered permission), `firebase_options.dart` with a `web` entry, `firebase-messaging-sw.js`.
- Backend: add `Platform.WEB = "web"` (migration; `max_length=10` is fine). In `send_push_to_users`, add a `webpush=messaging.WebpushConfig(notification=…, fcm_options=messaging.WebpushFCMOptions(link="https://…/#/…"))` so taps deep-link, and use `data` to carry `case_id`. Prune tokens on `UnregisteredError`, which already happens.
- Alternative: self-hosted Web Push via `pywebpush` + your own VAPID keys + a `WebPushSubscription` model. This removes the Google dependency for web, but it's more code. Not worth it while FCM already runs for Android.

**Expected reliability:** iOS Web Push delivery is generally good when installed, but reports of dropped/delayed notifications and subscriptions silently expiring are more common than with native APNs. The in-app polling (8 s / 15 s) remains the safety net while the app is open.

### 4.5 File/image uploads and downloads

- Uploads: only voice notes (covered above). No image/document upload exists today.
- Downloads: voice notes (above) and the APK update link (Android-only, irrelevant on web). No PDF/report export exists.
- Admin APK upload (`client_max_body_size 200m`, `/media/`) is admin-side and unaffected.

### 4.6 Offline behavior and background tasks

- **Offline:** none today (no local DB, no request queue). The current Flutter version generates a *cleanup* service worker (`build/web/flutter_service_worker.js` unregisters itself; the old offline-caching SW is gone), so the web app needs the network to load at all. Recommendation: precache only the static shell (JS/wasm/fonts/icons) in your own SW so launches are fast and survive flaky networks. **Never cache API responses or voice notes** (PHI).
- **Background tasks on the client:** none, apart from the FCM background handler, which is a no-op. On web this role moves to the service worker. Attack reminders are server-side (systemd timer + push), so they work through Web Push.
- **iOS:** no background execution for PWAs (no background fetch/sync), so the app cannot refresh data while closed. Same as today in practice.

---

## 5. Backend (Django / nginx) changes

### 5.1 Hosting topology (decide first)

**Recommended: same origin.** Serve the PWA from `https://axon.tera-software1.com/app/` (`flutter build web --base-href /app/`) via an nginx `location /app/ { alias /var/www/axon/web/; try_files $uri $uri/ /app/index.html; }`, with the API staying at `/api/`. Benefits:
- **No CORS at all.** The custom header `X-Case-Status` is readable, there are no preflight round-trips on every authenticated request (which matters on weak connections), and the cookie-based refresh is simple.
- The existing Cloudflare/TLS/HSTS setup covers it.

If you choose a separate subdomain (e.g. `app.axon…`) instead:
- `CORS_ALLOWED_ORIGINS=https://app.axon…`; `CORS_ALLOW_HEADERS` must include `authorization`, `content-type` (both are in the default list), and any custom header you add.
- **`CORS_EXPOSE_HEADERS = ['x-case-status']`.** Without it `response.headers.value('x-case-status')` returns null on web, and the chat input will not hide on closed cases (`chat_repository.dart:47`).
- `CORS_PREFLIGHT_MAX_AGE = 86400` to cut preflight latency.
- `CORS_ALLOW_CREDENTIALS = True` + `SameSite=None` cookies if you use the refresh cookie (weaker than same-origin `Strict`).

### 5.2 HTTPS

Already in place: TLS via Cloudflare + nginx, `SECURE_SSL_REDIRECT`, HSTS (`SECURE_HSTS_SECONDS` env, currently starting at 1 h). The PWA, service workers, `getUserMedia`, Web Crypto and Web Push **all require HTTPS**, so this is satisfied. Raise HSTS to 1 year once stable.

### 5.3 CSRF / cookies

- Today: auth is JWT-in-header only (`TrackingJWTAuthentication`; no `SessionAuthentication` in DRF), so **the API is not CSRF-exposed**. Nothing needs changing as long as tokens stay in headers.
- If you adopt the refresh-cookie design (§4.1), add: cookie attributes `HttpOnly; Secure; SameSite=Strict; Path=/api/auth/`, a custom-header check on `refresh/`, and a `logout/` that clears the cookie and blacklists the token. `CSRF_TRUSTED_ORIGINS` is only for Django's own CSRF middleware (admin), so no change there.

### 5.4 Web Push sending

- `notifications.models.Platform`: add `WEB` + migration; `DeviceTokenSerializer` then accepts `platform: "web"`.
- `notifications/services.py`: add a `webpush=` config (link for click-through, optional `badge`/`icon`). Everything else (multicast, invalid-token pruning) works for web tokens unchanged.
- Optional: per-platform payload tweaks (iOS Web Push shows `title` + `body` + the app icon; no custom sounds).

### 5.5 Audio conversion

- `apt install ffmpeg`. In `chat/voice.py`, accept `audio/mp4` (fragmented) and `audio/webm` uploads (extension `.m4a`/`.mp4`/`.webm`), probe the duration with `ffprobe` (≤ 120.5 s, ≤ 5 MB unchanged), transcode to AAC-LC mono 64k `+faststart` m4a, store as today, and keep `duration_seconds` from the probe.
- Add tests with a real Safari-recorded fragmented MP4 and a Chrome WebM sample.

### 5.6 nginx / Cloudflare for the static app

- `location /app/` (above). MIME `application/wasm` for `.wasm` (it's in nginx's default `mime.types` on current Debian/Ubuntu; verify). Add `application/wasm` to `gzip_types`; Cloudflare also compresses at the edge.
- **Caching:** `index.html`, `flutter_bootstrap.js`, `main.dart.js`, `version.json`, `manifest.json` and the service workers get `Cache-Control: no-cache` (they are not content-hashed). `canvaskit/*` and `assets/fonts/*` can be cached long. Make sure Cloudflare doesn't edge-cache `index.html` with a long TTL, or users get stale builds.
- Security headers for `/app/` (§7): CSP, `Permissions-Policy: microphone=(self)`, `X-Frame-Options: DENY` (already global in Django; add it in nginx for static files), `Referrer-Policy`.
- Throttling: `anon 60/min` and `user 1200/min` are fine for web. The login `limit_req` stays.

### 5.7 Other

- The `app_updates` endpoint is unused by web. No change.
- `ALLOWED_HOSTS` is unchanged with same-origin hosting. Add the subdomain if you use one.
- Account deletion, audit and data scoping (`cases/scoping.py`) are client-agnostic. No change.

---

## 6. PWA setup requirements

| Item | Current (`web/`) | Needed |
|---|---|---|
| `manifest.json` name | `"axon"`, description "A new Flutter project." | `"name": "Axon"`, `"short_name": "Axon"`, Arabic `description`, `"lang": "ar"`, `"dir": "rtl"`, `"start_url": "./"` (or `/app/`), `"scope"` matching the base-href, `"id"` |
| Colors | `#0175C2` (Flutter default) | `"theme_color": "#1abc9c"`, `"background_color"` matching the splash (`_AppPalette.navyDeep`), and `<meta name="theme-color" content="#1abc9c">` in `index.html` |
| Display | `standalone`, `portrait-primary` | Keep |
| Icons | Default Flutter icons | Generate 192/512 + maskable from `assets/images/logo.png` (flutter_launcher_icons `web:` section), plus **`apple-touch-icon` 180×180 opaque PNG** (iOS ignores manifest icons for the home screen) |
| iOS meta | `mobile-web-app-capable`, status bar `black`, title `axon` | Add `apple-mobile-web-app-capable`, title `Axon`, status bar `black-translucent` if the UI paints under the notch (respect `SafeArea`), optional `apple-touch-startup-image` splash images |
| `<html>` | no `lang`/`dir` | `<html lang="ar" dir="rtl">` |
| Service worker | Flutter's cleanup SW only (self-unregisters) | One SW: `firebase-messaging-sw.js` (push + notificationclick) + optional static-shell precache (versioned, no API caching). Register it from `index.html`. Make sure Flutter's cleanup SW does not unregister it (give FCM's SW its own scope, which is FCM's default `/firebase-cloud-messaging-push-scope`, or don't register Flutter's). |
| Install prompt | — | iOS has no install prompt API. Add an in-app Arabic guide shown when `kIsWeb` and not standalone (`display-mode: standalone` media query / `navigator.standalone`): "اضغط مشاركة ← إضافة إلى الشاشة الرئيسية". It is required for push. |

**RTL / Arabic fonts (important for CanvasKit):**
- CanvasKit draws text itself and does **not** use iOS system fonts. The app declares no font family, so Flutter falls back to Roboto, and for Arabic glyphs it **downloads Noto Sans Arabic from `fonts.gstatic.com` at runtime** (the build output references `gstatic.com/s/`). On a slow network, Arabic text first renders as boxes/blank and then pops in, and it adds a third-party request.
- **Fix:** bundle an Arabic font as an asset (e.g. Noto Sans Arabic, Cairo or Tajawal; ~100–250 KB for the needed weights) and set `fontFamily` in `ThemeData`. Bundle a Latin font with it for digits/English. This removes the runtime fetch and lets the CSP block third-party fonts.
- `Directionality`/RTL already comes from `locale: Locale('ar')` + `GlobalWidgetsLocalizations`; `LtrScope` widgets are unaffected.

**Renderer choice:**
- This Flutter version ships CanvasKit (default for the JS build) plus skwasm (Wasm build). The old HTML renderer no longer exists.
- **Use CanvasKit (default `flutter build web`).** The Wasm/skwasm build is currently blocked by `flutter_secure_storage_web` (`dart:html`/`js_util`, per the build warning). skwasm also needs cross-origin isolation headers for its multi-threaded mode, and its Safari support is newer.
- Self-host the engine with `--no-web-resources-cdn`. Today `canvaskit.wasm` is loaded from `www.gstatic.com/flutter-canvaskit/…`. Self-hosting removes a third-party dependency, keeps the CSP tight, and works if gstatic is slow or blocked.

**Initial load size (measured from this build):**

| Resource | Raw | gzip |
|---|---|---|
| `main.dart.js` | 4.4 MB | **1.24 MB** |
| `canvaskit/canvaskit.wasm` (+ .js) | 7.2 MB | **2.9 MB** |
| `assets/images/logo.png` | **3.6 MB** | ~3.5 MB (already-compressed PNG) |
| `login_background.jpg` + `wall.png` | 0.2 MB | 0.2 MB |
| Arabic fallback font (runtime, gstatic) | — | ~0.1–0.2 MB |
| **First visit total** | | **≈ 8 MB** |

At a weak 1 Mbps 3G connection that is about **65 s** to first screen. At 5 Mbps it's about 13 s. Repeat launches come from the HTTP cache/SW and are near-instant if caching is set right.

Easy wins:
- **Shrink `logo.png`** from 3.6 MB to ~30–60 KB (resize to ≤ 512 px, or use WebP). This alone saves ~45 % of the first load.
- Defer-load rarely used screens (`deferred as` imports for doctor/engineer-only modules) to cut `main.dart.js`.
- Show a lightweight HTML/CSS splash in `index.html` while CanvasKit loads, so users don't stare at a white screen.
- Brotli via Cloudflare saves another ~15–20 % on JS/wasm.

Realistic target after these: **≈ 4.3–4.5 MB first visit** (~35 s at 1 Mbps, ~7 s at 5 Mbps).

---

## 7. Security considerations for a health-data app in the browser

1. **Token theft via XSS** is the main new risk compared to native. Mitigate with the HttpOnly refresh cookie + in-memory access token (§4.1) and a strict CSP. Flutter CanvasKit renders into a canvas (little DOM injection surface), but third-party scripts (Firebase JS from gstatic, the CanvasKit CDN) run with full origin privileges.
2. **Content-Security-Policy** for `/app/`, e.g. `default-src 'self'; script-src 'self' 'wasm-unsafe-eval' https://www.gstatic.com; connect-src 'self' https://*.googleapis.com https://fcmregistrations.googleapis.com https://firebaseinstallations.googleapis.com; img-src 'self' data: blob:; media-src 'self' blob:; font-src 'self'; worker-src 'self'; frame-ancestors 'none'`. Self-host CanvasKit and fonts so gstatic is needed only for the Firebase SDK, which can also be self-hosted.
3. **No PHI in caches:** API and voice responses already send `no-store` for audio. Add `Cache-Control: no-store` to all `/api/` JSON responses (middleware) so Safari's HTTP cache and Cloudflare never keep medical data. The service worker must never cache `/api/`.
4. **Voice notes in memory only** (Blob URLs, revoked on logout). Never persist them to IndexedDB/Cache Storage.
5. **Shared/borrowed devices:** a browser is more likely than an installed APK to be used on a shared phone or PC. Keep the 30-min access token. Consider an idle auto-logout for doctor/engineer web sessions. Logout must clear the in-memory token and blobs and call `logout/` to blacklist the refresh token.
6. **Push payload privacy:** notification text appears on the lock screen. Keep bodies generic (e.g. "رسالة جديدة من طبيبك"), with no diagnosis or message content. Check `chat/notifications.py` and the attack-reminder text.
7. **Clickjacking / framing:** `X-Frame-Options: DENY` / `frame-ancestors 'none'` on the app's HTML too, not just Django responses.
8. **Permissions-Policy:** `microphone=(self), camera=(), geolocation=()`.
9. **Supply chain:** pin and self-host the Firebase SDK version used by the service worker. Use Subresource Integrity if loading from a CDN.
10. **Regulatory note:** distributing outside the App Store removes Apple's review but **not** your obligations around health data (privacy policy, consent, data residency, breach handling). A web app is also discoverable by anyone with the URL, so keep registration closed (staff-created accounts, as today) and rate limits on.

---

## 8. Prioritized change list with effort

Effort: **S** ≤ 0.5 day, **M** 1–3 days, **L** 4+ days (one developer familiar with the codebase).

### P0 — required for the PWA to work at all
| # | Change | Where | Effort |
|---|---|---|---|
| 1 | Guard the update check for web (fixes the splash hang) | `app_update_provider.dart` | S |
| 2 | Same-origin hosting `/app/` + nginx location + cache headers + `--base-href /app/` build/deploy script | `deploy/nginx-axon.conf`, deploy docs | S–M |
| 3 | Manifest/index.html: name, `#1abc9c`, icons, apple-touch-icon, `lang/dir`, loading splash | `web/` | S |
| 4 | Bundle an Arabic (+ Latin) font, set `fontFamily`; self-host CanvasKit (`--no-web-resources-cdn`) | `pubspec.yaml`, theme, build flags | S |
| 5 | Shrink `logo.png` (3.6 MB → < 100 KB) | `assets/images` | S |

### P1 — feature parity
| # | Change | Where | Effort |
|---|---|---|---|
| 6 | Voice record/upload on web: blob URL → bytes → `MultipartFile.fromBytes`, opus fallback, conditional imports replacing `dart:io`/`path_provider` | `voice_message_widgets.dart`, `chat_repository.dart`, `voice_cache.dart` | M |
| 7 | Voice playback on web: bytes → Blob URL → `setUrl`, in-memory cache, iOS gesture/autoplay handling | same | M |
| 8 | Backend audio normalization with ffmpeg (accept fragmented MP4 + WebM, probe, transcode to AAC m4a) + tests with real Safari/Chrome samples | `chat/voice.py`, server packages | M |
| 9 | Web push client: `firebase_options.dart` (web), `firebase-messaging-sw.js`, VAPID `getToken`, `kIsWeb` branch in `FcmService`, platform `'web'`, permission button, notification-tap routing | `main.dart`, `fcm_service.dart`, `web/` | M |
| 10 | Web push backend: `Platform.WEB` + migration, `WebpushConfig` link | `notifications/` | S |
| 11 | "Add to Home Screen" guide for iPhone when not standalone | new small widget | S |

### P2 — security hardening (strongly recommended before real patients use it)
| # | Change | Where | Effort |
|---|---|---|---|
| 12 | Web token design: HttpOnly refresh cookie + in-memory access token (backend login/refresh/logout/delete + web `TokenStorage` impl) | `accounts/`, `token_storage.dart`, `api_client.dart` | M–L |
| 13 | CSP, Permissions-Policy, frame-ancestors for `/app/`; `no-store` on all API responses | nginx, Django middleware | S |
| 14 | Generic push texts (no PHI on the lock screen) | `chat/notifications.py`, reminders | S |

### P3 — performance and polish
| # | Change | Where | Effort |
|---|---|---|---|
| 15 | Static-shell precache in the SW (versioned), update-available reload prompt | `web/` | M |
| 16 | Deferred imports for role-specific modules | `app_router.dart` | M |
| 17 | iOS QA pass: text input/keyboard/RTL caret, safe areas, scroll physics, date pickers, mic re-prompt, audio autoplay, push on 16.4 / 17 / 18 / 26 | — | M |

**Total estimate:**
- P0 + P1 (working parity, minimal security): **≈ 8–11 developer-days**.
- P0–P2 (what I'd ship to real patients): **≈ 11–15 developer-days**.
- All of P0–P3: **≈ 15–20 developer-days (3–4 weeks)**, including real-device testing on several iPhones/iOS versions.

Android native (APK) behavior is unaffected by all of this if the changes use `kIsWeb` and conditional imports.

---

## 9. Risks and limitations on iOS web that cannot be fixed

1. **Push only works after Add to Home Screen on iOS 16.4+**, and only after the user taps to allow it. Patients who stay in a Safari tab, or are on iOS ≤ 16.3, get **no notifications at all**. Delivery is somewhat less reliable than native APNs, and subscriptions can silently lapse (e.g. after long non-use or storage clearing). You need an in-app "notifications are off" indicator and re-subscribe flow.
2. **No background work.** No background refresh, no background audio, no scheduled local notifications from the client. Reminders depend entirely on server push.
3. **Microphone permission may be re-asked** each time the Home Screen app is relaunched. Users will see the prompt more often than in a native app.
4. **Audio autoplay restrictions:** the first play of a not-yet-downloaded voice note may need a second tap unless worked around. Audio stops when the app goes to the background or the screen locks.
5. **Flutter-web feel on iOS:** text fields (selection handles, Arabic caret, autocorrect/autofill, keyboard covering inputs), scrolling inertia and accessibility (VoiceOver works through Flutter's semantics tree but is weaker than native) are noticeably below the native Flutter app. CanvasKit also uses more memory, and iOS may reload the PWA after it has been in the background for a while (state such as an unsent text draft is lost).
6. **First-launch download** of ≈ 4–8 MB. That's slow on weak mobile networks, and every app update re-downloads `main.dart.js` (~1.2 MB gz).
7. **Separate storage from Safari.** Installing to the Home Screen means a fresh login. Deleting the Home Screen icon wipes the session and push subscription. iOS may also evict data under storage pressure.
8. **No App Store presence or trust signals.** Patients must be told the URL and the install steps. Some will find "Add to Home Screen" confusing (plan for staff to help at the clinic).
9. **Apple policy dependency:** Apple briefly disabled Home Screen web apps in the EU in iOS 17.4 before reversing. PWA capabilities on iOS remain at Apple's discretion. This is low risk for your region but non-zero.
10. **No hardware or deep OS integration** (Bluetooth to the therapeutic device, Siri, widgets, HealthKit, Face ID unlock). None are used today, but any future plan to talk to the device directly from the phone would need a native app (and therefore an App Store organization account or the EU-only alternatives).

**Bottom line:** for an invite-only clinical pilot where staff help patients install it, an iPhone PWA is a workable stopgap. Expect ~3 weeks of work and clearly weaker notifications and polish than native. The biggest product risk is patients who never install to the Home Screen and so never receive message or attack-reminder notifications.
