# Current build — 0.1.11 (12)

Built on December 11, 2026 from the local Android project.

| Item | Value |
| --- | --- |
| APK | `build/app/outputs/flutter-apk/app-debug.apk` |
| Size | 103,314,594 bytes |
| SHA-256 | `98685e23bf2e9808e614aaba94291bf7085930f631dc5d8aff0343aff7cd96b7` |
| Application ID | `com.varinghub.nexasisni` |
| Version | 0.1.11 (12) |
| Platform | ARM64 only, min SDK 33, compile and target SDK 36 |
| Debug certificate SHA-256 | `fbcf362cc5967bd6deb5a95ead9a4abdce69ac47ffec0c9a7a899d2052c18691` |

## Verified

- Flutter 3.47.7, Dart 3.13.5, JDK 17, build-tools 36.0.0, NDK 27.0.12077973, CMake 3.22.1, Gradle 8.14, AGP 8.11.1, and Kotlin 2.2.20.
- Dependency resolution succeeded. Flutter analysis of `lib` and `test` reported no issues. All 46 Flutter tests passed.
- ARM64 debug build succeeded. APK signature v2, ZIP integrity, 16 KiB ZIP alignment, and Android manifest were verified. The manifest declares zero INTERNET permissions. The ARM64 JNI library exports media generation and projector loading.
- The certificate matches the local 0.1.10 debug build. The local 0.1.9 APK has a different certificate and requires its original key for an in-place update.

## Phone checks still pending

ADB listed zero Android devices during verification. The tests exercise media routing with mocked native responses. The APK contains no model weights.

1. Upgrade an installation signed with the matching 0.1.10 certificate. Confirm saved chats and attachments are still in History.
2. Pair and load a compatible model and projector. Confirm the expected Vision and Audio labels. Ask for a description of a photo that contains no text, then retry it from History.
3. Ask for an English text extraction from a screenshot. Try a DOCX or XLSX and a PDF with a visual layout.
4. Ask the model about a short audio file and then a video. Check that it describes the sampled frames and limits its claims to the available audio.
5. Background the app during generation, return to it, and exercise notification Cancel and partial-answer recovery on the target phone.
