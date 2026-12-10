plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
    // NOTE: no google-services plugin — VibeShort configures Firebase
    // with explicit FirebaseOptions in Dart (no google-services.json).
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.vibeshort.app"
    compileSdk = flutter.compileSdkVersion
    // NDK not required: pure-Dart app with no native code.

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    // Release signing: Play App Signing UPLOAD key.
    // Google holds the app signing key; this upload key is ours and
    // must stay secret. NEVER hardcode passwords or a keystore path
    // here, and NEVER commit a keystore or key.properties.
    // Priority: key.properties (local dev) -> env vars (CI) -> debug
    // signing fallback (so local builds don't break without a key).
    //
    // key.properties location: android/key.properties (official
    // Flutter location), or android/app/key.properties as fallback.
    // Keys: storeFile, storePassword, keyAlias, keyPassword.
    // storeFile may be absolute, or relative to android/app
    // (e.g. "upload.keystore" when CI decodes it there).
    // CI env vars: KEYSTORE_FILE, KEYSTORE_PASSWORD, KEY_ALIAS,
    // KEY_PASSWORD.
    val keystoreProperties = java.util.Properties()
    val keystorePropertiesFile = rootProject.file("key.properties").takeIf { it.exists() }
        ?: file("key.properties")
    if (keystorePropertiesFile.exists()) {
        keystoreProperties.load(java.io.FileInputStream(keystorePropertiesFile))
    }

    val storeFileValue = keystoreProperties.getProperty("storeFile")
        ?: System.getenv("KEYSTORE_FILE")
    val storeFileObj = storeFileValue?.let {
        val f = java.io.File(it)
        if (f.isAbsolute) f else file(it)
    }
    val storePasswordValue = keystoreProperties.getProperty("storePassword")
        ?: System.getenv("KEYSTORE_PASSWORD")
    val keyAliasValue = keystoreProperties.getProperty("keyAlias")
        ?: System.getenv("KEY_ALIAS")
    val keyPasswordValue = keystoreProperties.getProperty("keyPassword")
        ?: System.getenv("KEY_PASSWORD")

    val hasReleaseSigning = storeFileObj?.exists() == true
        && storePasswordValue != null
        && keyAliasValue != null
        && keyPasswordValue != null

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = storeFileObj
                storePassword = storePasswordValue
                keyAlias = keyAliasValue
                keyPassword = keyPasswordValue
            }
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
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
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
