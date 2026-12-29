plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val enableSelfUpdate = project.findProperty("enableSelfUpdate")?.toString()?.toBoolean() == true ||
    (project.findProperty("dart-defines") as? String)
        ?.split(",")
        ?.mapNotNull { runCatching { String(java.util.Base64.getDecoder().decode(it)) }.getOrNull() }
        ?.any { it == "ENABLE_SELF_UPDATE=true" } == true

android {
    namespace = "com.krocpdf.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    if (enableSelfUpdate) {
        sourceSets {
            getByName("debug").manifest.srcFile("src/sideload/AndroidManifest.xml")
            getByName("release").manifest.srcFile("src/sideload/AndroidManifest.xml")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.krocpdf.app"
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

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

flutter {
    source = "../.."
}
