plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.varinghub.nexasisni"
    compileSdk = 36
    buildToolsVersion = "36.0.0"
    ndkVersion = "27.0.12077973"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.varinghub.nexasisni"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        ndk { abiFilters.clear(); abiFilters += "arm64-v8a" }
        externalNativeBuild { cmake { abiFilters += "arm64-v8a" } }
        manifestPlaceholders["appLabel"] = "Nexasis-ni-AI"
        minSdk = 33
        targetSdk = 36
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Set -PsideBySide=true when the original signing key is unavailable.
    if (providers.gradleProperty("sideBySide").orNull == "true") {
        defaultConfig.applicationId = "com.varinghub.nexasisni.testing"
        defaultConfig.manifestPlaceholders["appLabel"] = "Nexasis-ni-AI Test"
        signingConfigs.getByName("debug") {
            storeFile = rootProject.file("test-signing/nexasis-testing.jks")
            storePassword = "android"
            keyAlias = "androiddebugkey"
            keyPassword = "android"
        }
    }

    externalNativeBuild {
        cmake { path = file("src/main/cpp/CMakeLists.txt"); version = "3.22.1" }
    }
    // Ignore temporary hidden files created by workspace synchronization.
    packaging {
        jniLibs.excludes += setOf("**/.*", "**/.rsync-tmp/**")
        resources.excludes += setOf("**/.*", "**/.rsync-tmp/**")
    }
    testOptions { unitTests.isIncludeAndroidResources = true }
    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.robolectric:robolectric:4.17")
    implementation("androidx.exifinterface:exifinterface:1.4.2")
    implementation("cz.adaptech.tesseract4android:tesseract4android:4.9.0")
}

flutter {
    source = "../.."
}

// Keep local Android tests within the same memory budget as native compilation.
tasks.withType<Test>().configureEach {
    maxHeapSize = "1g"
    systemProperty("robolectric.dependency.repo.url", "https://repo.maven.apache.org/maven2")
    listOf("https.proxyHost", "https.proxyPort", "http.proxyHost", "http.proxyPort").forEach { key ->
        System.getProperty(key)?.let { systemProperty(key, it) }
    }
}

// Flutter's copied assets are inputs of AGP's resource-enabled local test APK.
tasks.matching { it.name == "packageDebugUnitTestForUnitTest" }.configureEach {
    dependsOn("copyFlutterAssetsDebug")
}
