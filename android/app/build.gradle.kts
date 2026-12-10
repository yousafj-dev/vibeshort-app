import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // NOTE: no google-services plugin — VibeShort configures Firebase
    // with explicit FirebaseOptions in Dart (no google-services.json).
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing: Play App Signing UPLOAD key.
// Google holds the app signing key; this upload key is ours and
// must stay secret. NEVER hardcode its password or a keystore path
// here, and NEVER commit a keystore or key.properties.
// Sources, in priority order: key.properties (local dev) then
// environment variables (CI: KEYSTORE_FILE, KEYSTORE_PASSWORD,
// KEY_ALIAS, KEY_PASSWORD).
// When no upload key is configured (plain checkout, no
// key.properties / env vars) the release build falls back to the
// TEST keystore below — NEVER to debug signing. Debug signing
// BREAKS LOGIN (proven by test-apk-136, 11 Dec 2026): the Firebase
// API key is restricted in Google Cloud to the test keystore's
// SHA-1 (618389DAED7A51D942A3582619338A5220D6E316, see
// auth_service.dart _restCertSha1). A debug-signed APK sends a
// different SHA-1, Google refuses the plugin sign-in with
// 'unknown', and the app shows "Your credentials are correct,
// but this device could not sign you in." The test keystore
// (android/app/vibeshort-test.keystore, in the repo since day
// one) and its password are already public in the repo's git
// history — this fallback discloses nothing new. The Play upload
// key above stays secret and is the only key used for the AAB.
// key.properties location: android/key.properties (official Flutter
// location). Keys: storeFile, storePassword, keyAlias, keyPassword.
// storeFile may be absolute, or relative to android/app
// (e.g. "upload.keystore" when CI decodes it there).
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}
val hasUploadKey = (keystoreProperties.getProperty("storeFile") ?: System.getenv("KEYSTORE_FILE")) != null
    && (keystoreProperties.getProperty("storePassword") ?: System.getenv("KEYSTORE_PASSWORD")) != null
    && (keystoreProperties.getProperty("keyAlias") ?: System.getenv("KEY_ALIAS")) != null
    && (keystoreProperties.getProperty("keyPassword") ?: System.getenv("KEY_PASSWORD")) != null

// ABI policy for APK splits (proven by run #135, 10 Dec 2026):
// the workflow builds two APKs, one per --target-platform
// (android-arm64, then android-arm). Flutter's --target-platform only
// restricts the Dart snapshot (libapp.so); plugin native libs (.so,
// e.g. FFmpeg) follow Gradle's abiFilters. With no abiFilters, every
// APK shipped all 4 ABIs' plugin libs and ballooned to ~290 MB.
// So the filter follows this build's target-platform property
// (check arm64 BEFORE arm: "android-arm64" contains "android-arm").
// AAB builds (bundleRelease, no --target-platform) keep ALL ABIs —
// Play splits the bundle per device, so nothing is filtered there.
val targetPlatform = (project.findProperty("target-platform") as String?) ?: ""
val isBundleBuild = gradle.startParameter.taskNames.any { it.contains("bundle", ignoreCase = true) }
val targetAbi: String? = when {
    isBundleBuild -> null
    targetPlatform.contains("android-arm64") -> "arm64-v8a"
    targetPlatform.contains("android-arm") -> "armeabi-v7a"
    targetPlatform.contains("android-x64") -> "x86_64"
    targetPlatform.contains("android-x86") -> "x86"
    else -> "arm64-v8a"
}

android {
    namespace = "com.vibeshort.app"
    compileSdk = flutter.compileSdkVersion
    // NDK not required: pure-Dart app with no native code.

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    signingConfigs {
        create("release") {
            keyAlias = keystoreProperties.getProperty("keyAlias") ?: System.getenv("KEY_ALIAS")
            keyPassword = keystoreProperties.getProperty("keyPassword") ?: System.getenv("KEY_PASSWORD")
            storeFile = (keystoreProperties.getProperty("storeFile") ?: System.getenv("KEYSTORE_FILE"))?.let { file(it) }
            storePassword = keystoreProperties.getProperty("storePassword") ?: System.getenv("KEYSTORE_PASSWORD")
        }
        // Test builds (CI APKs): the persistent test keystore that
        // signed every build from 121 to 132. Its SHA-1 is the one
        // registered for the Firebase API key, so login works.
        // Password: env override if set, else the historic test
        // password (already public in this repo's git history).
        create("test") {
            storeFile = file("vibeshort-test.keystore")
            storePassword = System.getenv("TEST_KEYSTORE_PASSWORD") ?: "vibeshort123"
            keyAlias = "vibeshort"
            keyPassword = System.getenv("TEST_KEY_PASSWORD") ?: "vibeshort123"
        }
    }

    defaultConfig {
        applicationId = "com.vibeshort.app"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        // One ABI per APK (see the targetAbi mapping above): the
        // arm64 build ships arm64-v8a plugin libs only, the arm build
        // ships armeabi-v7a only. No x86/x86_64 (emulators only).
        // Do NOT add a gradle splits block — Flutter's plugin rejects
        // a manual splits config (proven by runs #105-106, 23 Nov 2026).
        if (targetAbi != null) {
            ndk {
                abiFilters += listOf(targetAbi)
            }
        }
    }

    buildTypes {
        release {
            // Signed with the Play upload key when configured.
            // Without it (fresh local checkout, no key.properties /
            // env vars) falls back to the TEST keystore so login
            // keeps working — never debug signing (see the note at
            // the top of this file). A Play Store AAB MUST be built
            // with the upload key configured (key.properties or CI
            // secrets).
            signingConfig = signingConfigs.getByName(if (hasUploadKey) "release" else "test")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
