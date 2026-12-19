#!/usr/bin/env bash
set -eu
cd "$(dirname "$0")"
flutter create --no-pub --platforms=android --org com.varinghub --project-name nexasisagent .
cp native/*.kt android/app/src/main/kotlin/com/varinghub/nexasisagent/
shared=../android/app/src/main
cp "$shared"/kotlin/com/varinghub/nexasisni/{LocalLlamaBridge,LocalModelManager,OfflineDocument,OfflineMedia}.kt android/app/src/main/kotlin/
rm -f test/widget_test.dart android/app/src/{debug,profile}/AndroidManifest.xml
printf 'analyzer:\n  errors:\n    deprecated_member_use: info\n' > analysis_options.yaml
sed -i 's/minSdk = flutter.minSdkVersion/minSdk = 33\n        ndk { abiFilters.clear(); abiFilters += "arm64-v8a" }/' android/app/build.gradle.kts
echo 'disable-abi-filtering=true' >> android/gradle.properties
sed -i 's/android:label="nexasisagent"/android:allowBackup="false" android:label="Nexasis AI Agent"/' android/app/src/main/AndroidManifest.xml
sed -i '/<manifest/a\    <uses-permission android:name="android.permission.INTERNET" />' android/app/src/main/AndroidManifest.xml
sed -i '/<manifest/a\    <uses-permission android:name="com.android.alarm.permission.SET_ALARM" /><queries><intent><action android:name="android.intent.action.MAIN"/><category android:name="android.intent.category.LAUNCHER"/></intent></queries>' android/app/src/main/AndroidManifest.xml
sed -i '/<manifest/a\    <uses-permission android:name="android.permission.RECORD_AUDIO"/><uses-feature android:name="android.hardware.microphone" android:required="false"/><queries><intent><action android:name="android.speech.RecognitionService"/></intent></queries>' android/app/src/main/AndroidManifest.xml
sed -i '/release {/a\            isMinifyEnabled = false; isShrinkResources = false' android/app/build.gradle.kts
flutter pub get
