# Historical checkpoint — October 22, 2026

This file records the 0.1.4 and 0.1.5 builds. See [Build status](BUILD-STATUS.md) for the current APK and validation.

## Checkpoint 0.1.5 (6)

Composer clearing, stale speech rejection, blank startup with loaded History,
idle host-close reset, semantic backup validation and overwrite protection added.
Previous 0.1.4 background generation, notification Cancel and Retry retained.
The Test package ID and signing key remain unchanged. Original 0.1.1 is separate.
41 Flutter tests passed and analyzer is clean. Android APK build verification
is recorded in BUILD-INFO-v0.1.5.txt. Physical iQOO/Android16 testing is pending.
Actual prior data-loss cause, slow inference and model answer accuracy remain
unconfirmed. There is no vision-model image understanding; images use OCR.
No user Git commits, pushes or repository mutations were performed.

---

# Current checkpoint — 0.1.4

Device: iQOO15R, Android16, 8GB RAM, 256GB storage. User requested uninterrupted generation while switching apps/locking screen, notification Cancel, and Retry of incomplete or unsatisfactory answers including image/file queries.

Nexasis-ni-AI 0.1.4 (5) — Background generation and Retry
22 October 2026

Package: com.varinghub.nexasisni.testing; label: Nexasis-ni-AI Test.
Signed with the same development key as 0.1.2/0.1.3. Install as an update,
without uninstalling or clearing data. Original 0.1.1 package is separate.
Allow notification permission to see background progress and Cancel.

Implementation:
- User-started specialUse foreground service begins before OCR and inference.
- Notification progress and request-specific Cancel; stale actions ignored.
- Process-owned Flutter engine, model worker and OCR executor survive Activity
  detach/recreation. Returning attaches to the same engine and request.
- Partial CPU wake lock with 10-minute bounds, renewed every nine minutes while
  active. Activity screen stays awake only while a request is active.
- Completion, error and Cancel stop the service and release power/window flags.
- Retry in the conversation toolbar reuses the last question, extracted image/
  file text and original prompt context, excluding the prior answer. A new
  exchange is appended, retaining the previous answer. Restored saved chats
  support Retry too. Before-OCR interruptions can require reattaching a file
  if the original cache copy has disappeared. No automatic retry loop.
- Existing atomic history, interrupted-request journal and model restore retained.
- Hidden synchronization temporary files excluded from packaged native libraries.

Validation:
35 Flutter tests passed, including image Retry after completion/history restore,
foreground-task coverage around OCR, failed service-start cleanup, streaming,
request-specific notification cancellation and prior persistence/copy tests.
3 Android service tests passed using Robolectric4.17 on Android15/API35 and JDK17:
renewed CPU lease after nine minutes, cleanup on completion, stale Cancel safety,
and cancellation/release if the service is unexpectedly destroyed.
Flutter analyze: no issues. Kotlin/Java and ARM64 native build succeeded.
Final assembleDebug succeeded, reusing the verified unchanged native library
(the JNI bridge and CMake match 0.1.3 byte-for-byte).
APK integrity, v2 signature, 16KB ZIP/ELF alignment and ARM64-only contents passed.
Private specialUse service and required permissions verified; no INTERNET
permission. No partial hidden native files in the final APK.

Limits:
No physical iQOO/Android16 device was attached. Real phone background switching,
screen lock and manufacturer battery management must still be verified. Force-
stop, process death, severe RAM pressure or OEM restrictions can terminate work;
the recovery journal remains the fallback. This does not fix slow inference or
establish model answer accuracy. Text/OCR-only image handling remains unchanged.

Build requirements: Flutter3.47.7/Dart3.13.5, JDK17, SDK36/build-tools36.0.0,
NDK27.0.12077973, CMake3.22.1, Gradle9.3.1, ARM64.
See README.md and docs/BACKGROUND-AND-RETRY-v0.1.4.md.
Test signing key is included in android/test-signing/ for future test updates;
it is public development material, not a production signing key.
Certificate SHA256:
503a7d8fde7ef528a3d8f89c120fc2ac3afb5bf00d66095053e83ed08122cecd
APK SHA256: 67d7c70f62442af437685f4372775ac35d59168b8abeeb0f58ddabe374c29056

Prior issue: user described refresh/reload after image query; only completed Hi chat remained. Process restart was not confirmed. 0.1.3 added recovery and auto-model-restore. 0.1.2 added newline, full-chat copy, files and English OCR, mmap preflight correction and repetition safeguards. Original gibberish, slow generation, actual memory fit and OEM background behavior still require phone diagnosis.
No user Git repository operations performed.
