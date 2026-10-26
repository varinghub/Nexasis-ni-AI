# Nexasis-ni-AI 0.1.5 — offline Android assistant

Flutter + llama.cpp v0.7.0, Android 13+ / ARM64. Chat and attachment processing
run locally, with no Ollama server, RAG, runtime model downloads or INTERNET permission.
Model weights are not included.

## Install this test build

The APK uses `com.varinghub.nexasisni.testing`, labeled **Nexasis-ni-AI Test**.
It installs alongside 0.1.1 because the original APK signing key is unavailable.
Updates from Test versions 0.1.2–0.1.4 retain the same private storage and signing
key. Install directly over the Test app, without uninstalling or Clear data.
The original 0.1.1 app has separate private data and needs a separate GGUF import
on the first move to Test. The development signing key is included for updates.

Open Model Library → Import GGUF → Load. The last successfully loaded model is restored on launch. A failed/interrupted restore disables repeated auto-load attempts; choose a smaller model manually.
Gemma 4 E4B's roughly 5 GB GGUF may still exceed practical memory on an 8 GB phone;
this build corrects an overly strict preflight, not the phone's RAM capacity.

## Changes in 0.1.5 (6)

- Clear input stops dictation, removes its attachment and clears the editor.
  Delayed voice callbacks cannot refill a cleared or submitted prompt.
- Accepted Send clears the composer immediately; Retry retains the request.
- Cold launch loads History and opens a blank New Chat. Finishing the idle
  Android Activity clears the retained view. Switching apps/screen locking
  during generation preserves the current request and foreground service.
- History fallback validates conversation/message structure as well as JSON.
  Invalid primary files cannot replace a valid backup; original invalid bytes
  are retained separately when recovery succeeds. Unreadable history blocks
  replacement and new generation rather than overwriting old conversations.
- Same Test application ID, storage path and signing key as 0.1.2–0.1.4.
  Install over the existing Test app; uninstalling or Clear data erases private
  data. The original 0.1.1 app uses a separate ID and separate history.

## Changes and usage

- Enter inserts a newline. Tap the separate Send button to send.
- Toolbar Copy copies the complete current conversation, including questions.
  Each assistant response has a separate copy button.
- Paperclip opens document, image and camera options.
- UTF-8 code/config/text: TXT, Markdown, CSV, JSON, XML, YAML, logs, Bash, Python,
  Terraform/HCL, SQL, JavaScript/TypeScript, Dart, Kotlin/Java, HTML/CSS,
  INI/CONF/CFG, TOML, properties and Dockerfile. Limit: 1 MB.
- Images and PDFs: bundled open-source Tesseract English OCR extracts text for
  questions about screenshots/errors/logs. Images/PDFs up to 25 MB; PDF up to 5 pages.
  This is **OCR text analysis**, not visual image or diagram understanding.
  Word/Excel archives, ZIPs, executables and other binary formats are unsupported.
- Extracted attachment text is retained locally for follow-up questions.
- Context remains 2048 tokens including a reply of up to 256 tokens. Oversized
  prompts/files fail explicitly; split the file or clear AI context.
- Generation uses checked template tokenization, explicit positions, repetition
  penalties and a repeated-token-loop stop. The reported Android gibberish was
  not reproduced on Linux; resolution on the phone remains to be confirmed.

Offline voice/TTS requires device services and installed offline language data.
Typed chat and OCR work independently of them.

## Build

Flutter 3.47.7 / Dart 3.13.5; JDK17; Android SDK36/build-tools36.0.0;
NDK27.0.12077973; CMake3.22.1; Gradle9.3.1. A first build downloads dependencies.
Do not reuse another machine's `android/local.properties`.

```sh
export FLUTTER_SUPPRESS_ANALYTICS=true DART_SUPPRESS_ANALYTICS=true
export ORG_GRADLE_PROJECT_sideBySide=true
flutter pub get
flutter analyze
flutter test
flutter build apk --debug --target-platform android-arm64
```

PowerShell uses `$env:ORG_GRADLE_PROJECT_sideBySide='true'` and equivalent
`$env:` assignments for the analytics flags.
The test key in `android/test-signing/` is public development material, password
`android`, alias `androiddebugkey`. Never use it for production distribution.

Source includes the complete pinned engine under `third_party/llama-v0.7.0/`,
commit `620d2225cc436ab0b001e3200e590e3b286ef9ab`.
The exact same JNI can be built on Linux with `test/native_smoke/`.
See `docs/BUILD-INFO-v0.1.4.txt` for validation and limitations.

Legacy Ollama code is retained for baseline compatibility tests but not used
by normal startup/chat. No user Git repository was created or pushed.

## 0.1.3 recovery changes
Questions and attachment metadata are checkpointed before OCR/inference. Partial
text is checkpointed every two seconds; the latest uncheckpointed text can be
lost if the process is killed. On launch, interrupted requests are recovered with
an explicit incomplete-answer label. Original attachment bytes are not retained
in the recovery journal; reattach the image if you need to retry OCR.
History writes use atomic replacement with a last-good backup. Read errors are
visible instead of being silently presented as an empty history. The most recent
saved conversation is shown on launch. Already completed request IDs prevent
duplicate recovery if the process stops between history commit and journal clear.
This prevents unsaved-request loss; the image-triggered refresh/termination and
slow inference still need physical-phone diagnosis. Auto-restore cannot keep a
model in RAM after Android terminates the process, and large models can still fail.

## 0.1.4 background generation and Retry

Start a request while the app is open. A user-visible foreground service keeps
OCR, prompt processing and native generation running when switching apps or
locking the screen. Accept notification permission to see progress and Cancel.
The service holds a bounded, renewed partial wake lock while the request is
active. The app window stays awake while generating in the foreground; both
locks are released on completion, Cancel or error. No foreground service is
left running when idle.

The Flutter engine, JNI model manager and OCR worker are process-owned. Closing
or recreating the Activity no longer unloads the model or destroys an active
request. Returning to the app reconnects to that same engine and conversation.
Android force-stop/process termination and manufacturer battery restrictions
can still stop work; the recovery journal remains the fallback. No physical
iQOO was available to validate manufacturer-specific background behavior.

Use the conversation toolbar Retry button to regenerate the last question.
Completed image/file requests reuse their extracted text and original prompt
context, excluding the previous answer. This also works after reopening saved
history. Retry appends a new exchange so the previous answer remains visible.
If OCR itself was interrupted and the cached source file has been removed,
reattach the original file. Retry is explicit, never an automatic retry loop.

For local Android service tests (Robolectric Android15/API35 on JDK17):
`./android/gradlew -p android testDebugUnitTest -PsideBySide=true`
These check notification Cancel, stale request IDs, wake-lock renewal after nine
minutes, completion cleanup and unexpected service destruction. They do not
replace a real Android16 background/lock-screen test.
