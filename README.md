# Nexasis-ni-AI

Offline Android AI assistant using local GGUF models through llama.cpp/JNI.

## Build target

- Android 13+ (minSdk 33)
- compile/target SDK 36
- ARM64 (arm64-v8a)
- Flutter 3.47.7
- Package: com.varinghub.nexasisni

## Persistent build policy

The repository stores application source, native bridge code, Gradle wrapper, and CI configuration. It does not store Android/Flutter SDKs, model files, signing keys, credentials, or build caches.

GitHub Actions caches Flutter pub packages and Gradle dependencies. Debug APKs are published as workflow artifacts. Release signing is intentionally not configured until a private keystore is supplied through GitHub Secrets.

## Current app version

0.1.8+9 internally; the app displays v0.1.8 in Settings.

## Build locally

After Flutter 3.47.7, Android SDK 36, NDK 27.0.12077973, and CMake 3.22.1 are installed:

    flutter pub get
    flutter test
    flutter analyze
    flutter build apk --debug --target-platform android-arm64
