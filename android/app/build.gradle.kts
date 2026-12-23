plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.lnjianlong.earstash"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.lnjianlong.earstash"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Lean APK: arm64 only (CI also --target-platform android-arm64).
        // clear() first: the default set would otherwise add armeabi-v7a.
        ndk {
            abiFilters.clear()
            abiFilters += "arm64-v8a"
        }
    }

    // Fixed signing key shared by local and CI builds so every
    // release can overwrite the previous install. The keystore
    // file itself is NEVER committed: locally it lives at
    // signing/earstash.jks (repo root, gitignored), in CI it is
    // restored from the ANDROID_KEYSTORE_B64 repo secret.
    // NEVER fall back to the debug key for release: CI runners
    // generate a fresh random debug key per run, so debug-signed
    // releases each have a different signature, upgrade installs
    // fail with a signature conflict, and the forced uninstall
    // wipes subscriptions. That was the pre-fix behaviour.
    val releaseKeyFile = rootProject.file("../signing/earstash.jks")
    signingConfigs {
        create("release") {
            storeFile = releaseKeyFile
            storeType = "PKCS12"
            storePassword = "earstash"
            keyAlias = "earstash"
            keyPassword = "earstash"
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName("release")
        }
        // Debug/profile also use the fixed key when it is present,
        // so a locally built debug APK can overwrite the installed
        // release (and vice versa) without a signature conflict.
        // Fresh clones without the keystore keep the standard
        // debug key so `flutter run` still works for contributors.
        debug {
            if (releaseKeyFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
        // No bare profile accessor in Kotlin DSL: type-safe accessors
        // exist only for AGP's debug/release. The Flutter Gradle plugin
        // creates the profile build type (initWith debug) when applied
        // in the plugins block above, so getByName finds it; create()
        // would duplicate it and maybeCreate() could silently make a
        // bare one without the debug defaults. (ScreenBridge CI
        // 2026-12-23 #48: script compilation error on bare accessor.)
        getByName("profile") {
            if (releaseKeyFile.exists()) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

// Release builds FAIL without the fixed keystore instead of
// silently producing an incompatible debug-signed APK. Checked
// when a Release task is about to run (not at configuration
// time) so debug builds on a fresh clone without the keystore
// still work.
tasks.matching { it.name.contains("Release") }.configureEach {
    doFirst {
        val keyFile = rootProject.file("../signing/earstash.jks")
        if (!keyFile.exists()) {
            throw GradleException(
                "Release signing key missing: signing/earstash.jks " +
                "(repo root). Put the fixed Earstash keystore there " +
                "locally, or set the ANDROID_KEYSTORE_B64 repo secret " +
                "in CI. Refusing to fall back to debug signing: a " +
                "debug-signed APK cannot upgrade an existing install " +
                "and the forced uninstall wipes user data."
            )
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
