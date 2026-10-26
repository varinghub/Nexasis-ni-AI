# Nexasis AI

A professional Flutter Android client for an Ollama server running on a laptop
or another computer on the same local network.

## Version

- App version: `1.1.1`
- Android version code: `5`
- Application ID: `com.localaiassistant.local_ai_assistant`
- Minimum Android version: Android 7.0 / API 24
- Target and compile SDK: supplied by the installed Flutter stable toolchain
- Release APK: test-signed with the Android debug key for direct installation

The user-facing default name is centralized in:

- `lib/config/app_config.dart` for Flutter UI
- `android/app/src/main/res/values/strings.xml` for the launcher label

## Features

- Configurable local Ollama host; default chat endpoint is
  `http://192.168.137.1:11434/api/chat`
- Connectivity check through `GET /api/version`
- Dynamic model discovery through `GET /api/tags`
- Capability discovery through `POST /api/show`
- Chat through `POST /api/chat` with `stream: false` and `think: false`
- Separate preferred text and vision models
- One automatic compatible-model retry after an empty HTTP 200 response
- Colorful visual cards for steps, flowcharts, comparisons, timelines, and charts
- Fresh launches open a clean screen while saved conversations remain in History
- Images from camera/gallery, PDFs, and supported UTF-8 text files
- PDF pages rendered locally and sent to a vision model; all processed page
  counts are shown. PDFs over 20 pages are rejected before any page is sent.
- Local, upgrade-safe multi-session chat history
- Lazy-rendered full conversation transcripts for responsive long-chat loading
- Adaptive chat-health status with locally estimated conversation load
- Fast, Balanced, Detailed, and Custom Ollama context modes
- Non-destructive AI context reset that retains saved/visible history
- Editable Continue in New Chat handoff with local conversation/file references
- Markdown headings, paragraphs, lists, tables, inline code, and fenced code
  blocks with a Copy button on every code block
- Copy full answer, Android share sheet, optional TTS with Stop, and speech input
- Pinch-to-zoom conversation text from 85% to 200%, with a visible scale and reset action
- Specific error types, Retry, request cancellation, and diagnostic request IDs
- No prompt, file content, image data, or full response is written to logs

## Project structure

```text
lib/
  config/       Central app/runtime constants and endpoint validation
  controllers/  Chat lifecycle and UI state orchestration
  models/       Settings, messages, sessions, attachments, failures, models
  services/     Ollama, model discovery, storage, attachments, speech bridge
  ui/screens/   Chat, history, and settings screens
  ui/widgets/   Input, output, status, and Markdown/code rendering
android/
  app/src/main/kotlin/  Camera, picker, speech, TTS, share, PDF bridge
  app/src/main/res/xml/ Network security and FileProvider configuration
```

## Ollama laptop configuration

The phone and laptop must be on the same Wi-Fi/hotspot network. Ollama must
listen beyond laptop loopback. On Windows PowerShell, configure Ollama according
to the installed Ollama version, then verify from the laptop:

```powershell
curl.exe http://127.0.0.1:11434/api/version
curl.exe http://127.0.0.1:11434/api/tags
```

Also allow inbound TCP `11434` in Windows Firewall only for the relevant
Private network profile. In the app, enter the laptop IP such as
`http://192.168.137.1:11434`, tap **Test Connection**, then **Load Models**.

## Install the APK

1. Copy `Nexasis-AI-v1.1.1-release.apk` to the Android phone.
2. Open the APK and allow installation from that file-manager/browser source.
3. Install it. When upgrading, install the newer APK over the existing app;
   do not uninstall first if local history must be preserved.
4. Grant Camera and Microphone permissions only when those features are used.
5. Open Settings, test the Ollama address, load models, and select preferred
   text and vision models.

If Android reports a signing conflict during a future production-key build,
the test-signed APK must be uninstalled first. Uninstalling deletes local chat
history.

## Build from source

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release
```

The output is `build/app/outputs/flutter-apk/app-release.apk`. For public
distribution, replace debug signing in `android/app/build.gradle.kts` with a
protected production upload/release keystore configuration.

## Test checklist

- [ ] App launches without content under the status bar, cutout, or navigation bar.
- [ ] Input remains visible and the output area resizes when the keyboard opens.
- [ ] Keyboard Send and the Send button each create only one request.
- [ ] Second microphone tap stops listening; recognized text is not auto-sent.
- [ ] `/api/version` connectivity and dynamic `/api/tags` model list work.
- [ ] Text model is used for normal prompts and a vision model for image/PDF.
- [ ] An Ansible prompt returns prerequisites, inventory, complete YAML,
      execution, verification, firewall notes, and idempotency explanation.
- [ ] Every fenced code block scrolls horizontally and its Copy button works.
- [ ] Copy Full Answer, Share, Speak, and Stop Speech work.
- [ ] Two-finger pinch changes conversation text size; the percentage action resets it to 100%.
- [ ] Camera, gallery, PDF, TXT, MD, CSV, JSON, XML, YAML, and LOG work.
- [ ] Unsupported audio/video/binary files show a specific error.
- [ ] A PDF shows the exact processed page count; over-limit PDFs process zero pages.
- [ ] Cancel stops an in-flight request and keeps the selected attachment.
- [ ] Empty HTTP 200 content retries once on another suitable installed model.
- [ ] New Chat creates no history row until the first answer succeeds.
- [ ] History restores follow-up context; delete and Clear All confirmations work.
- [ ] Context modes control only Ollama context and do not delete visible history.
- [ ] Heavy-chat warning supports handoff, context reset, reminder, and dismissal.
- [ ] Handoff opens a clean chat as an editable draft and is not auto-submitted.
- [ ] App upgrade preserves settings and history.

## Diagnostic logs

Linux/macOS:

```bash
adb logcat -v time | grep '\[LocalAI\]'
```

Windows PowerShell:

```powershell
adb logcat -v time | Select-String "\[LocalAI\]"
```

Logs contain event names, request IDs, selected/fallback model names, response
character counts, and failure categories. They intentionally exclude prompts,
personal content, attachment content, and image/PDF bytes.

## Network security

Android cleartext transport is enabled because Ollama commonly serves HTTP on a
private LAN. The Dart endpoint validator permits cleartext only for loopback,
RFC1918 private IPv4, local hostnames, and local IPv6 ranges. The application
does not use HTTP for any other service and rejects credentials, query strings,
fragments, and unexpected API paths in the configured address.
