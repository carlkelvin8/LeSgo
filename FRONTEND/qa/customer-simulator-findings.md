# Customer simulator findings — 2026-11-14

Device: iPhone 18 Pro, iOS 27.0. API: production `feature-auth`.

## Latest repair status

- The QA customer is signed in. The earlier 401 finding below is historical;
  Home, Profile, Settings, and the Saved Addresses empty state were subsequently
  observed. They do not constitute full feature coverage.
- Maps setup now rejects absent/placeholder keys and requires a successful
  native SDK initialization before customer routes open. Native channel waits
  are bounded to 5 seconds and the mobile config request to 20 seconds.
- Startup renders a loading frame before initialization. Retry reuses completed
  dependency setup and resets a partially registered container after failure.
- Restoring a verified customer session no longer awaits notification token
  registration or notification refresh; their failure cannot reject restoration.
- The latest code changes require a completed build and simulator retest. The
  earlier 181 passing tests predate these latest repairs.
- Latest validation: targeted Dart analysis reported no issues; all 15 existing
  biometric/session restoration tests passed. Xcode's simulator build stalled
  over five minutes without compiler output or a child process and was stopped.
  Device Hub observation also timed out and reset its control connection. The
  latest repairs remain unverified in a newly installed simulator build.

## Confirmed findings

1. **Simulator build cannot use Keychain when built without signing.** The UI
   submitted the form but failed with `Secure storage unavailable` before any
   HTTP login request. Fixed the simulator build procedure: keep derived data
   outside the synced workspace and use simulator ad hoc signing. Retest passed
   this stage and sent the login request.
2. **Earlier QA account login attempt was rejected by the API.** The integration test verified
   that both the field controllers and outgoing request contain the supplied QA
   credentials exactly. The signed simulator build received HTTP 401 with
   `The provided credentials are incorrect.` This is still unresolved. Account
   existence/password hash must be checked or the isolated QA password repaired.
3. **Automation harness problems corrected.** The runner now uses a prebuilt
   simulator app, deterministic test keyboard input, bounded UI waits, and the
   Login page's actual Riverpod auth instance. It records whether the request
   was sent, HTTP status, and transient auth errors without logging credentials.
4. **Signup control was below the simulator viewport in the smoke test.** The
   first run exposed a test harness issue: it tapped the off-screen control,
   then failed to find the terms dialog. The test now scrolls Signup into view
   before tapping it. The rerun passed on the iPhone 18 Pro simulator.

Earlier app fixes in this workspace include stable per-install `device_name`
on login, email autocorrection disabled, and stale field validation corrected.
The earlier unit/widget suite completed with 181 passing tests. That is not
full feature coverage on the simulator.

3. **Saved Addresses > Add Address crashes the iOS app when Maps key is absent.**
   The simulator log showed `GMSServicesException`: Google Maps SDK was used
   before an API key was configured. Installed `Info.plist` had an unresolved
   `$(GOOGLE_MAPS_API_KEY)` placeholder, and local secrets files are absent.
   Added iOS runtime key configuration through the public mobile config API,
   plus native method-channel setup before the first map widget. The iOS
   simulator app builds successfully and the Flutter test suite passes 181
   tests. The updated build has **not yet been installed or retested in the
   simulator** because Xcode and Device Hub became unresponsive during UI
   control; therefore the crash fix is not yet simulator-verified.
4. **Cold launch can remain on a blank native screen during initialization.**
   `main()` previously waited for the production mobile-config request, Maps
   setup, secure storage, and local services before calling `runApp()`. Added
   an immediate Flutter bootstrap/loading screen with retry on initialization
   errors. Targeted Dart analysis passed. The follow-up iOS build was
   interrupted while Xcode's command-line build service was stalled, so this
   latest startup change is not yet compiled or simulator-verified.

## Coverage

Verified on iPhone 18 Pro simulator: empty login fields, exact email entry,
empty recovery submission, signup terms display and decline. The latest QA
login run also exercises actual password entry, Keychain access, device-name
serialization, and the production login response (HTTP 401). The simulator
smoke test passed after the off-screen Signup tap was fixed. Targeted analyzer
check of the three auth integration/unit-test files reported no issues. The
isolated store-branch tests passed (2/2), and the full Flutter unit/widget suite
passed (181 tests). Full `flutter analyze` reports 571 informational
lint/deprecation items across the project.

Not yet verified in the current rebuilt simulator app: Add Address form/map, Home, service/booking flows, address
management, wallet and transactions, payments, order history/tracking,
favorites, offers, inbox/chat, notifications, referrals, loyalty/missions,
support, profile/settings, security/account actions. No order/payment
submission or production deployment occurred. Simulator retest is currently
blocked by an unresponsive Device Hub/Xcode UI.

## Reproduce the QA login test

Provide a temporary, private JSON file with `QA_EMAIL` and `QA_PASSWORD` keys.
Do not commit it. From `FRONTEND/`, use:

```sh
flutter build ios --simulator --config-only --no-codesign \
  --target integration_test/customer_qa_login_test.dart \
  --dart-define-from-file=/absolute/path/to/private-qa.json

cd ios
xcodebuild -quiet -workspace Runner.xcworkspace -scheme Runner \
  -configuration Debug -sdk iphonesimulator \
  -destination 'id=YOUR_SIMULATOR_ID' \
  -derivedDataPath /tmp/lesgo-customer-qa-derived \
  CODE_SIGNING_ALLOWED=YES CODE_SIGN_IDENTITY=- build
cd ..

flutter drive -d YOUR_SIMULATOR_ID \
  --use-application-binary=/tmp/lesgo-customer-qa-derived/Build/Products/Debug-iphonesimulator/Runner.app \
  --target=integration_test/customer_qa_login_test.dart \
  --driver=test_driver/customer_integration_driver.dart --timeout=120
```

After testing, regenerate configuration for `lib/main.dart` and rebuild/install
the normal app. Remove the temporary credential file.
