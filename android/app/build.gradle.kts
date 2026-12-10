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

        // ABI policy: do NOT add abiFilters or a gradle splits block
        // here — Flutter's gradle plugin rejects a manual splits
        // config when the build runs without --split-per-abi (build
        // fails in seconds; proven by runs #105-106, 23 Nov 2026). ABI
        // selection lives in the release build command instead:
        // .github/workflows/build-apk.yml builds with
        //   flutter build apk --release --split-per-abi
        //     --target-platform android-arm,android-arm64
        // producing two standalone APKs — arm64-v8a (modern 64-bit
        // phones) and armeabi-v7a (older 32-bit phones) — and no
        // x86/x86_64 (emulators only). The old arm64-only abiFilters
        // made the app uninstallable on 32-bit phones ("App isn't
        // compatible with your phone"); the all-ABI universal APK
        // ballooned to 326 MB. Splits are the middle path.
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
