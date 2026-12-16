# Task: Prepare care_path (axon) for iOS test builds — free Apple account, no Mac

Write all reports in English only. Do not change any app UI text (Arabic stays Arabic).
Commit your work on main in one commit with a clear message. Do NOT push — I push myself.

## Context (read before doing anything)

- Flutter app (Riverpod, go_router, Dio, flutter_secure_storage, Firebase/FCM, voice messages in chat, in-app update check). Django backend is already deployed at axon.tera-software1.com (HTTPS, Cloudflare).
- I develop on Windows. I have NO Mac and NO paid Apple Developer Program membership.
- Plan: Codemagic (cloud macOS) builds an UNSIGNED iOS release build → packaged as `axon.ipa` → I sign and install it myself on 2 iPhones with Sideloadly using a FREE Apple ID (7-day expiry, re-install weekly).
- Consequences of free signing you must design around:
  - NO push notifications (no APNs entitlement). FCM must fail silently on iOS, never crash or block login.
  - No App Groups, no Sign in with Apple, no other paid capabilities. Do not add any entitlements.
  - Sideloadly may change the bundle ID when signing, so nothing in the app may depend on the bundle ID at runtime.
- Later (not now) I will buy the $99 membership and publish properly; keep the setup easy to switch to signed builds then.

## Step 1 — Investigate first, report, then implement

Report briefly (English) before changing code:
1. Does `ios/` exist and is it healthy? If missing, create it with `flutter create --platforms=ios .` without touching other platforms or lib/.
2. Current bundle identifier, display name, version/build (from pubspec), and iOS deployment target in Podfile / project.pbxproj.
3. Every plugin in pubspec.yaml that needs iOS setup (Info.plist usage-description keys, Podfile macros e.g. permission_handler, minimum iOS version). Give a table: plugin → required iOS change.
4. Every Android-only code path that could crash or misbehave on iOS: APK update download/install, file paths, `Platform.isAndroid` assumptions, notification channels, cleartext/debug network config, anything reading `android/`-only config.
5. How Firebase is initialized today (firebase_options.dart via FlutterFire? `Firebase.initializeApp()` without options?) and what iOS needs to start without a crash.

## Step 2 — Implement

### 2.1 iOS project config
- Bundle ID: `com.terasoftware.axon` (if a different ID is already set, keep it and tell me).
- Display name: `Axon`. Version/build taken from pubspec.yaml.
- Deployment target: the lowest version that satisfies ALL plugins (likely 13.0–15.0); set it consistently in Podfile, project.pbxproj (all configurations).
- Info.plist:
  - `NSMicrophoneUsageDescription` (voice messages) — Arabic text, e.g. "يحتاج التطبيق إلى الميكروفون لإرسال الرسائل الصوتية."
  - Any other usage descriptions required by plugins found in Step 1 (photos, camera, files...), Arabic text.
  - `CFBundleLocalizations` with `ar` and `en`; development region as appropriate.
  - Do NOT add NSAllowsArbitraryLoads. Production uses HTTPS. If debug cleartext exists for Android, mirror it on iOS only for Debug builds, never Release.
  - Remove/avoid `UIBackgroundModes remote-notification` for now if it would require the push entitlement (report what you decide).
- Podfile: correct platform line, plugin macros (e.g. PERMISSION_MICROPHONE=1 if permission_handler is used), `post_install` setting IPHONEOS_DEPLOYMENT_TARGET for all pods.
- App icon: generate iOS icons from the existing Android/launcher icon source (flutter_launcher_icons if already configured, otherwise configure it). No alpha channel in the iOS 1024 icon.

### 2.2 Firebase on iOS
- I will add an iOS app in the Firebase console with the bundle ID above and give you `GoogleService-Info.plist`. Until then, the build must still work.
- Do NOT commit `GoogleService-Info.plist` to Git (add to .gitignore). Codemagic will write it from a base64 env var (see 2.4).
- Make sure the file is referenced in the Runner target (Xcode project) so when present at build time it is bundled.
- If the app uses `firebase_options.dart`, add/adjust iOS options in a way that does not require me to run flutterfire CLI on a Mac; explain what you did.
- Make the whole FCM flow non-fatal on iOS: initialize, permission request, `getAPNSToken`/`getToken`, token upload to backend, onTokenRefresh — all wrapped so any failure is logged in debug and ignored. Login, logout, chat, and everything else must work with no push.
- The backend token registration endpoint must not be called with a null/empty token.

### 2.3 Android-only features on iOS
- In-app update check: on iOS it must NOT download/install an APK. Either hide it completely on iOS, or show a simple Arabic message that a new version is available and must be installed from the developer (no download). Pick the simpler, report it.
- Guard every other Android-only path found in Step 1 with platform checks.
- Android behavior must remain exactly as it is now. Run `flutter analyze` and make sure the Android release build config is untouched.

### 2.4 Codemagic workflow (`codemagic.yaml` at repo root)
Create a workflow `ios-unsigned` that:
- Runs on mac_mini_m2 (or the current default free macOS instance), triggered manually only (no auto triggers).
- Uses the same Flutter version as the project (pin the version I use locally — read it from `.metadata` / `pubspec.lock` hints / ask me in the report if unclear; otherwise `stable`).
- Environment group `axon_ios` containing:
  - `GOOGLE_SERVICE_INFO_PLIST` — base64 of GoogleService-Info.plist (secure).
  - `API_BASE_URL` — production API base URL.
- Scripts:
  1. Decode `GOOGLE_SERVICE_INFO_PLIST` into `ios/Runner/GoogleService-Info.plist` if the variable is set; if not set, print a warning and continue.
  2. `flutter pub get`
  3. `cd ios && pod install --repo-update` (only if needed; flutter build usually handles it — choose the reliable option).
  4. `flutter build ios --release --no-codesign --dart-define=API_BASE_URL=$API_BASE_URL` (plus any other dart-defines the app requires — check how Android release is built and mirror it).
  5. Package: create `Payload/`, copy `build/ios/iphoneos/Runner.app` into it, zip to `axon-<version>-<build>-unsigned.ipa`.
- Artifacts: the .ipa and the flutter build logs.
- Add a commented-out second workflow skeleton `ios-appstore` for later signed builds (App Store Connect API key + automatic signing), clearly marked as not usable yet.

### 2.5 Documentation
Create `docs/IOS_TESTING.md` (English) covering:
- What works / doesn't work with free signing (no push, 7-day expiry, max 3 sideloaded apps per device, re-install weekly keeps data if the app is not deleted).
- How to set the Codemagic env group values (including the PowerShell command to base64-encode GoogleService-Info.plist on Windows: `[Convert]::ToBase64String([IO.File]::ReadAllBytes("GoogleService-Info.plist"))`).
- How to start the build and download the .ipa.
- Sideloadly install steps on Windows, iPhone Developer Mode, trusting the developer profile, and weekly re-install.
- A short manual test checklist for iPhone covering every role: patient (login, start/end session, log attack, calendar, chat incl. voice message send/play, account settings/delete account screen), doctor (cases list, case details, statistics, chat), engineer (devices, clinics, messages inbox, overview), plus Arabic RTL rendering, keyboard covering inputs, safe areas/notch, dark mode if supported, and what to do if the app crashes on launch.
- Notes for switching to the paid account later (bundle ID, signing, enabling push: APNs key into Firebase, Push Notifications capability, background modes).

## Step 3 — Verify
- `flutter analyze` clean (no new warnings).
- `flutter build apk --release` still works locally (if key.properties exists) — or at least Gradle config untouched.
- Re-read Info.plist, Podfile, project.pbxproj changes and codemagic.yaml once more for mistakes (YAML indentation, paths).
- Final report (English): list of changed files, decisions made, anything I must do manually, and anything you could not verify because there is no Mac.
