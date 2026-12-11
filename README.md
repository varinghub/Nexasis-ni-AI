# Nexasis-ni-AI 0.1.11

Nexasis-ni-AI is an offline Android 13+ assistant for ARM64 phones. Flutter provides the chat UI. The vendored llama.cpp v0.7.0 runtime runs GGUF models and media encoders on the phone. The app ships without model weights and declares zero INTERNET permissions.

## Install or update

Build or locate `build/app/outputs/flutter-apk/app-debug.apk`. The default package is `com.varinghub.nexasisni`, version 0.1.11 (12).

You can update the 0.1.10 debug build signed with the same certificate while keeping its chats, imported models, and saved attachments. Android checks the package ID and signing certificate. The local 0.1.9 APK uses a different signing certificate. If Android reports a signature mismatch, keep the existing app installed to preserve its private data. See [Build status](docs/BUILD-STATUS.md) for the certificate fingerprint and APK checksum.

## Load a model

1. Open **Model Library** and tap **Import GGUF**.
2. For media, choose a compatible multimodal GGUF and tap **Pair projector** on its model card. Select the matching `mmproj` GGUF for that exact model variant.
3. Tap **Load**. Check the model card for **Vision** or **Audio** before attaching media.

A text-only GGUF is sufficient for chat, document text, and English OCR. Load success depends on free RAM and storage. The app attempts to restore the last successfully loaded model after restart. After an interrupted restore, select a model manually. See the [Gemma 4 E4B model notes](docs/GEMMA4-E4B.txt) for storage and memory considerations.

## Attachments

Open the paperclip menu and choose **Browse documents, audio or video**, **Screenshot or image**, or **Camera**. Enter a question or tap **Send** with just the attachment to use a default prompt.

| Input | Processing |
| --- | --- |
| Photo or screenshot | A vision-capable model receives the image for description. Requests to read text or explain an error can use bundled English OCR. |
| PDF | A vision-capable model can analyze up to the first three page images. English OCR supports PDFs with up to five pages. |
| Audio | An audio-capable model receives up to the first 20 seconds from a file Android can decode. |
| Video | A vision-capable model receives up to three sampled frames. With audio support and a decodable track, it also receives up to the first 20 seconds of audio. |
| Text and code | Reads UTF-8 or BOM-marked UTF-16, up to 1 MB. Long content is passed as an excerpt. |
| Office and OpenDocument | Extracts readable text from DOCX, PPTX, XLSX, ODT, ODP, and ODS. |

Picked files are limited to 25 MB. Media codec support depends on the phone. Legacy binary Office files, arbitrary archives, and executables are unsupported. For image-only Office documents, export the relevant pages as PDF or images.

## Chat and recovery

- Enter adds a newline. **Send** submits. Each reply records the model filename, elapsed time, and generated token count when available.
- A fresh launch opens a blank chat. **History** keeps saved conversations and their attachment links. Retry reuses the last question and its attachment context, keeps earlier answers, and avoids duplicating the user message.
- Android's foreground service keeps an active request running when the app moves to the background. The notification offers **Cancel** when permission is granted. If Android stops the process, History can recover text up to the last saved checkpoint. New attachments are kept in app-private storage.
- Offline dictation and text-to-speech depend on device services and installed language data.

## Build locally

Use Flutter 3.47.7, Dart 3.13.5, JDK 17, Android SDK 36, build-tools 36.0.0, NDK 27.0.12077973, and CMake 3.22.1. The project pins Gradle 8.14, Android Gradle Plugin 8.11.1, and Kotlin 2.2.20. Configure `android/local.properties` with the local SDK paths. The first build may download build dependencies.

```sh
flutter pub get
flutter analyze
flutter test
flutter build apk --debug --target-platform android-arm64
```

The default command builds `com.varinghub.nexasisni`. Use the default package for updates to the compatible 0.1.10 debug build. Historical notes for earlier packages are in [docs](docs/).

The C++ build uses the local [vendored engine](third_party/LLAMA-VERSION.txt). A Linux text-model JNI harness is available in [test/native_smoke](test/native_smoke/README.md).
