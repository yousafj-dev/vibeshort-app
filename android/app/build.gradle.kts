import java.io.FileInputStream
import java.net.URL
import java.security.MessageDigest
import java.util.Base64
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
// but this device could not sign you in." The test keystore file
// was REMOVED from the public repo (F1, Dec 2026) and is restored
// at build time from the TEST_KEYSTORE_BASE64 secret (see the
// "test" signing config below) — never commit it again. Its
// password is already public in the repo's git history, so this
// fallback discloses nothing new. The Play upload key above stays
// secret and is the only key used for the AAB.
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

// F1 restore (Dec 2026): the test keystore file was deleted from the
// public repo. Restore it HERE — at the top level, before android {}
// configures any signing config — so it runs no matter which signing
// config the build picks. (Run #143 failed because the restore lived
// only inside the "test" signing config and the file was never
// created.) Only the LENGTH of the secret is ever printed, never
// its value. Skipped entirely when an upload key is configured
// (hasUploadKey), because the AAB then does not need the test keystore.
val testKeystoreFile = rootProject.file("app/vibeshort-test.keystore")
if (!testKeystoreFile.exists() && !hasUploadKey) {
    val testB64 = System.getenv("TEST_KEYSTORE_BASE64")
    if (!testB64.isNullOrBlank()) {
        println("VibeShort: restoring test keystore from TEST_KEYSTORE_BASE64 (length=${testB64.length})")
        try {
            testKeystoreFile.writeBytes(Base64.getDecoder().decode(testB64.trim()))
        } catch (e: IllegalArgumentException) {
            throw org.gradle.api.GradleException(
                "TEST_KEYSTORE_BASE64 is not valid base64 (length=${testB64.length}) — the saved secret looks truncated. " +
                "Re-save the full 3520-char value as the TEST_KEYSTORE_BASE64 GitHub secret."
            )
        }
        println("VibeShort: test keystore restored (${testKeystoreFile.length()} bytes)")
    } else {
        // TEMPORARY BRIDGE (Dec 2026): the GitHub secret could not be
        // saved (no working GitHub sign-in), so the build fetches the
        // keystore from the old commit where it still exists in git
        // history. Those bytes were already public in the repo's
        // history since Nov 2026, so this adds no new exposure, and
        // the tree stays clean. REMOVE this bridge as soon as the
        // TEST_KEYSTORE_BASE64 secret is set — the secret path above
        // takes priority whenever it is present. The download is
        // verified by SHA-256 before use.
        val bridgeUrl = "https://raw.githubusercontent.com/yousafj-dev/vibeshort-app/5b5dcf6ad0d65ed82a9a3eab50b4d72d6e2ce094/android/app/vibeshort-test.keystore"
        val expectedSha256 = "75f917acf1e5be302d1c06d501bea2601b24d0d9360d96743accc0823858031b"
        println("VibeShort: TEST_KEYSTORE_BASE64 is empty — using temporary bridge download (remove once the secret is set)")
        try {
            val conn = URL(bridgeUrl).openConnection()
            conn.connectTimeout = 15000
            conn.readTimeout = 30000
            val bytes = conn.getInputStream().readBytes()
            val actualSha256 = MessageDigest.getInstance("SHA-256").digest(bytes)
                .joinToString("") { "%02x".format(it.toInt() and 0xFF) }
            if (!actualSha256.equals(expectedSha256, ignoreCase = true)) {
                throw org.gradle.api.GradleException(
                    "VibeShort: bridge keystore SHA-256 mismatch (got $actualSha256) — refusing to use it."
                )
            }
            testKeystoreFile.writeBytes(bytes)
            println("VibeShort: test keystore restored from bridge (${testKeystoreFile.length()} bytes, SHA-256 verified)")
        } catch (e: org.gradle.api.GradleException) {
            throw e
        } catch (e: Exception) {
            throw org.gradle.api.GradleException(
                "VibeShort test keystore is missing AND TEST_KEYSTORE_BASE64 is empty, and the temporary bridge download failed (${e.message}). " +
                "Re-save the TEST_KEYSTORE_BASE64 GitHub secret (base64 of vibeshort-test.keystore, 3520 chars)."
            )
        }
    }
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
        // F1: the keystore file is NO LONGER in the public repo. When
        // it is missing, restore it from the TEST_KEYSTORE_BASE64
        // secret (base64 of the exact same keystore — the SHA-1 must
        // stay identical or login breaks). The CI workflow must pass
        // that secret as an env var on the build step. If neither the
        // file nor the secret exists, the build fails at signing time
        // with a clear missing-file error — never silently debug-signed.
        create("test") {
            val testKeystoreFile = file("vibeshort-test.keystore")
            if (!testKeystoreFile.exists()) {
                val b64 = System.getenv("TEST_KEYSTORE_BASE64")
                if (!b64.isNullOrBlank()) {
                    testKeystoreFile.writeBytes(
                        Base64.getDecoder().decode(b64.trim())
                    )
                }
            }
            storeFile = testKeystoreFile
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
