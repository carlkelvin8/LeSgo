# LesGo release QA

Production sign-off is pending. This pass made code changes only in local working copies; the only production operation was the explicitly requested read-only aggregate phone count query.

## Flutter regression comparison

The baseline is monorepo commit `d53ded05`. The baseline suite returned 399 passes and 10 failures. The final candidate returned 401 passes and the same 10 failures. All ten matched by test name, with no failures unique to the final candidate.

| Area | Pre-existing failures |
| --- | --- |
| Missions | Retired paused follow state, mission Back button, drawer return, and Back navigation at 320, 390 and 600 pixels |
| Home | Enlarged text layout at 320 and 390 pixels |
| Checkout | Adoption of a newly added address |
| Favorites | Wide phone tabs fill the width |

The registration submit handler now stops before issuing a registration request if OTP proof is missing. It also omits personal information and raw response bodies from registration logs. A new test exercises the missing-proof case.

The earlier full analyzer run found 0 errors, 2 warnings and 444 informational findings. Both warnings were in untouched order tracking and map banner code. The focused analyzer run for the newly changed submit handler and test found no issues.

An iPhone 18 Pro simulator run of `integration_test/customer_auth_smoke_test.dart` passed after correcting the test to unfocus the login form before opening password recovery. It checked local login validation, recovery validation and declining signup terms. The configured local API endpoint was unavailable, and the test deliberately did not create an account, accept terms, use Google/Apple credentials, or send SMS; it is not provider or OTP integration evidence.

## API and admin

The monorepo API passed 544 tests. The separate API candidate based on deployment branch `feature/auth` passed 583 tests. The release port keeps the deployment branch's profile image checks and Google account conflict handling, and uses a single transactional phone proof check in place of the legacy phone cache check. The new tests preserve successful signup and phone update coverage and assert rejection of reused proof.

The admin suite passed 246 tests. A legacy identity file can be recovered from the original customer-scoped upload key even when a stored URL expires, provided the configured disk still contains the file. Access requires the corresponding profile, an admin session and verification permission. Regression tests include an existing object in a different customer's upload directory that is refused. Role-scoped lists, search, pagination and profile routes are covered by the Laravel suite.

Changed-file scope: the API candidate changes Apple, Google, email registration and profile update controllers/requests, adds the registration phone proof service and aggregate audit command, and updates API auth/profile tests. The Flutter candidate changes email/social signup proof handling, OTP and phone update/profile state, DTO serialization, and registration/phone-flow tests. The admin worktree changes customer/driver/partner query scoping and statistics, profile identity attachments and authorization, dashboard counts, and Laravel feature tests. Full per-file diffs remain in their separate working copies; none was committed or pushed in this pass. No schema migrations or production data writes were made; production queries were aggregate and read-only.

The deployment API candidate is in a separate local checkout based on `feature/auth` at `d27620a`. After this pass, its full Laravel suite passed **589/589 tests (2,337 assertions)**. The admin candidate is a local, uncommitted worktree and its latest full suite passed **250/250 tests (60,545 assertions)**. Neither candidate has been pushed or deployed.

## Private identity document release gate (2026-11-28)

The candidate now routes customer registration IDs, rider/merchant registration documents and `context=document` uploads to a dedicated `identity_documents` S3 disk, configured with a separate bucket and `visibility=private`. Public profile photos, product assets and other media continue to use the existing media disk. `document_urls` are stored as `private://` references. Mobile-compatible responses return one-hour signed preview links; expired or tampered links fail. New submissions reject arbitrary URLs and private references owned by another account. The API attachment endpoint requires Sanctum authentication and either document ownership or the API admin role. Admin profile viewers stream private references behind `verifications.manage`, `drivers.manage` and `partners.manage` authorization. The customer legacy resolver still supports the prior registration and `uploads/document/{customer_id}` key layouts when the object remains available.

New targeted API coverage passed for private upload isolation, preview expiry and tampering, URL ownership checks, authenticated document streaming, missing/private-reference errors and registration storage behavior. The admin attachment/profile tests passed **11/11**, including private rider and partner registration documents and a restricted administrator denial. Full API/admin suites passed after correcting fixtures to model the new separate private bucket. No migration or production object was changed.

This code does **not** make the existing shared production bucket private. Production API and admin still use the same public `lesgo` bucket. The candidate requires a separate private identity bucket with public access blocked and `IDENTITY_AWS_ACCESS_KEY_ID`, `IDENTITY_AWS_SECRET_ACCESS_KEY`, `IDENTITY_AWS_DEFAULT_REGION`, `IDENTITY_AWS_BUCKET`, and any required endpoint/path-style settings configured in both environments. That bucket and its access policy have not been provisioned or tested, and legacy public ID objects have not been migrated or removed. A public object URL can therefore remain directly accessible until the storage migration is completed and verified. Do not deploy this candidate before the private bucket setup and migration plan are ready.

## Mobile release build preparation

The customer app wrapper was updated from Gradle 8.12 to 8.14.3, and Android Gradle Plugin was updated from 8.9.1 to 8.11.1 to satisfy the installed Flutter SDK's minimums. Flutter also inserted its `android.builtInKotlin=false` and `android.newDsl=false` migration flags. The Android release build passed Gradle/AGP dependency setup but stopped at `FRONTEND/android/app/build.gradle.kts:56`: `android/key.properties` and the existing release keystore are absent. No APK was produced. The repository contains an older customer APK dated Nov 22, but it is not a build of this candidate and does not supply the signing key. A replacement key must not be generated because it would not preserve the installed app's signing identity. Build output and dependency caches consumed most of the free space; 321 MiB remained after the attempt.

An iOS device release compile completed with `flutter build ios --release --no-codesign --no-pub`. The unsigned `Runner.app` is at `/private/tmp/lesgo_customer_build/ios/iphoneos/Runner.app` (89.3 MB, customer bundle `com.lesgo.customer`, version 1.1.8 build 37). It is not a signed IPA and has not been installed on a device. Signing inspection found an Apple Distribution identity on this Mac, but no unexpired App Store provisioning profile for `com.lesgo.customer`: the installed App Store profiles are for `com.lesgo.rider` and an unrelated `io.pilotforms.app`, and the customer profile embedded in the preserved archive expired on Nov 14, 2026. The previous Nov 23 IPA and archive were preserved. A matching customer App Store profile (and authorized export) is still needed before signing or TestFlight distribution.

## Backup, rollback and rollout

An isolated SQLite database was migrated, backed up, restored to a separate file and checked with `PRAGMA integrity_check`. The aggregate phone audit command succeeded on that isolated database. Laravel Cloud has 7-day point-in-time recovery. On 2026-11-28 I resumed the detached restore cluster `lesgo_api_qa_restore_20261128`, verified the `production` and `lesgo_api` databases and no attached app environments, then stopped it and verified the stopped state. The Cloud UI exposed connection credentials but no SQL console; I did not copy sensitive production data or credentials into another tool, so table contents, row counts, integrity and critical relationships remain unverified. No separate on-demand backup identifier was created.

Read-only production inspection in Laravel Cloud confirmed the API deployment is `d27620a` from five days earlier and the admin deployment is `f3e29c9` from three hours earlier. `php artisan customers:audit-phone-verification` is not present in the deployed API revision. Equivalent aggregate queries in production Tinker returned **3 customers with no linked number** and **1 with a linked but unverified number**. No customer rows were changed. Production API and admin both show the shared `lesgo` object bucket attached as the default `public` disk. This confirms the candidate's authenticated viewer does not by itself make existing ID objects private; direct public object access needs a separate storage access-control fix and verification before describing these documents as secure.

Production release gates still include validating restored table contents and integrity, provisioning and testing the separate private bucket, migrating existing legacy ID objects, Google/Apple/SMS staging tests on supported app builds, actual device verification, preparing release-signed Android/iOS builds, and an authorized coordinated release. The phone-count audit and isolated restore startup/shutdown are recorded. No production deployment or post-deployment smoke test occurred. The candidate release is **not ready**. See [the release runbook](LESGO_CLIENT_RELEASE_RUNBOOK.md).

## Pre-push verification (2026-11-29)

Fresh pre-push checks passed: the deployment API candidate on `feature/auth` returned **589/589 tests passed (2,337 assertions)**. The admin candidate returned **250/250 tests passed (60,545 assertions)** with an ephemeral test-only `APP_KEY`; the first run without that test configuration was invalid and failed during Laravel encryption-key setup. `git diff --check` passed for both candidate worktrees. These checks verify local suites and whitespace only; they do not establish that staging providers, production storage, or older installed mobile clients work with the release.

No push was made. Pushing the API `feature/auth` branch triggers Laravel Cloud production deployment. Production still has no dedicated private identity bucket/configuration or verified migration for legacy public ID objects, and the OTP change has not passed staging compatibility tests against supported older app versions. Those are mandatory release gates in the client runbook; deployment at this point could fail identity uploads and block old-client registration. The admin candidate remains local as well so the API and admin changes can be released together after those gates pass.

## Cloud release-gate recheck (2026-11-29)

After the Mac was unlocked, Laravel Cloud was checked read-only. The organization lists only the deployed `lesgo-api` (`feature/auth`), `lesgo-admin-panel` (`production`), and legacy `lesgo-admin` (`production`) environments; no staging environment is listed. The API environment still has only the `lesgo` object-storage bucket attached, with disk `public` and default enabled. The Object Storage page lists only that bucket as Public. The isolated restore cluster remains Stopped and lists databases `production` and `lesgo_api`.

The Cloud UI's new-bucket dialog defaults to Private, creates a new access key with Read and write permission, and shows pricing of $0.02/GB/month plus usage. Approval was then requested and the bucket was created as documented below. At this recheck, no application had the new bucket attached and no environment variable or secret had been changed. No push was made; the API branch still auto-deploys to production and private-storage and OTP staging gates remain open.

## Private identity bucket provisioned (2026-11-29)

Following the user's approval, Laravel Cloud created `lesgo-identity-documents` as a Private bucket with one `default_access_key` set to Read and write. The existing `lesgo` public bucket was left unchanged. The new access key is not attached to any environment, so no application uses the new bucket yet. No environment variables or secrets were changed. An admin-specific Read only key is available as a separate permission option and should be used for least privilege.

Before assigning storage credentials, obtain action-time confirmation to transmit the API read/write credentials to the `lesgo-api` `feature/auth` production environment and create/transmit a separate admin read-only key to the `lesgo-admin-panel` `production` environment as `IDENTITY_AWS_*` secrets. These exact environment changes grant the API write access and admin read access to identity documents. Staging still does not exist, so production deployment remains blocked until the OTP/client compatibility plan and end-to-end verification are completed.

The isolated restore cluster was resumed again on 2026-11-29 under the existing restore-verification instruction, then stopped once the accessible Cloud UI exposed only connection credentials and a deeplink, with no SQL query console or usable local database-client path. Cloud confirmed it is Stopped afterward, so compute billing is off. Database contents, exact record counts, integrity checks and critical relationships remain **unverified**; the prior local SQLite restore check is not a substitute. No query or write was run against either production or the restore database.

## Legacy identity migration tooling (2026-11-29)

The API candidate now includes `identity-documents:migrate-legacy`, which defaults to a dry run and supports an explicit `--apply`. It recognizes only absolute URLs from the configured media host and known legacy registration layouts (`registrations/customers`, `registrations/drivers`, `registrations/merchants`), scans verification records and driver/partner profile document references, copies to the separate private identity disk, verifies SHA-256 equality, and switches references only after the copy verifies. Before each switch, it records the original URL and new reference in a private per-run manifest. `identity-documents:rollback {manifest}` restores only DB references that still match that manifest; it keeps both object copies and skips changed or missing records. Missing source objects are skipped and failures are counted. Tests cover dry run, copy/integrity/source retention, customer verification records, rider and partner profiles, and reference rollback. The complete API suite passed **592/592 tests (2,359 assertions)** and `git diff --check` was clean.

This is local candidate tooling only. It has not been run against production or staging. The original public bucket remains public and source objects remain directly addressable until a separately backed-up migration and controlled removal/ACL change is performed. The private bucket is still unattached to application environments because action-time approval to transmit its credentials has not been received. Consequently this does not clear the production identity-document security gate.
