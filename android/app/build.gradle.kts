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
// must stay secret. NEVER hardcode passwords or a keystore path
// here, and NEVER commit a keystore or key.properties.
// Sources, in priority order: key.properties (local dev) then
// environment variables (CI: KEYSTORE_FILE, KEYSTORE_PASSWORD,
// KEY_ALIAS, KEY_PASSWORD). When no key is configured (plain
// checkout, no key.properties / env vars) the release build falls
// back to debug signing so local builds don't break. A Play Store
// AAB MUST be built with the upload key configured.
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
            // env vars) falls back to debug signing so local builds
            // don't break. A Play Store AAB MUST be built with the
            // upload key configured (key.properties or CI secrets).
            signingConfig = signingConfigs.getByName(if (hasUploadKey) "release" else "debug")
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
