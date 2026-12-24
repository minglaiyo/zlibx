pluginManagement {
    val flutterSdkPath = run {
        val properties = java.util.Properties()
        file("local.properties").inputStream().use { properties.load(it) }
        val flutterSdkPath = properties.getProperty("flutter.sdk")
        require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
        flutterSdkPath
    }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        // China mirrors for faster downloads
        maven { url = uri("https://maven.aliyun.com/repository/google") }
        maven { url = uri("https://maven.aliyun.com/repository/central") }
        maven { url = uri("https://maven.aliyun.com/repository/gradle-plugin") }
        maven { url = uri("https://maven.aliyun.com/repository/public") }
        // Fallback to original
        google()
        mavenCentral()
        // Flutter engine artifacts (io.flutter:*); the flutter gradle
        // plugin adds this repo at project level, which PREFER_SETTINGS
        // ignores, so declare it centrally.
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
        gradlePluginPortal()
    }
}

// Dependency repositories are declared centrally here (Flutter 3.50 /
// AGP 9 template). Gradle 9.5 + AGP 9.3.1 reject project-level
// `repositories {}` in build files, which is what the old
// allprojects block in android/build.gradle.kts did.
//
// PREFER_SETTINGS, not PREFER_SETTINGS: several Flutter plugin
// modules still add their own repositories (flutter_inappwebview_android
// does `rootProject.allprojects { repositories { google();
// mavenCentral() } }`), and FAIL would just move the failure into
// plugin evaluation. PREFER_SETTINGS ignores those declarations (with
// a warning) and resolves everything from the list below, which
// contains the same google()/mavenCentral(). No plugin in pubspec.yaml
// needs an extra repository (no jitpack etc.); if one ever does, add
// it here, not in a build file.
//
// Aliyun mirrors keep the old opt-in: only with `useCnMirror=true`
// (command line -P, android/gradle.properties, or
// ~/.gradle/gradle.properties), so CI resolves from google()/
// mavenCentral() directly as before.
val useCnMirror: Boolean = run {
    val fromCommandLine = gradle.startParameter.projectProperties["useCnMirror"]
    if (fromCommandLine != null) return@run fromCommandLine.toBoolean()
    listOf(
        file("gradle.properties"),
        java.io.File(gradle.gradleUserHomeDir, "gradle.properties"),
    ).firstNotNullOfOrNull { propertiesFile ->
        if (!propertiesFile.exists()) {
            null
        } else {
            java.util.Properties().apply {
                propertiesFile.inputStream().use { load(it) }
            }.getProperty("useCnMirror")
        }
    }?.toBoolean() == true
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.PREFER_SETTINGS)
    repositories {
        if (useCnMirror) {
            maven { url = uri("https://maven.aliyun.com/repository/google") }
            maven { url = uri("https://maven.aliyun.com/repository/central") }
            maven { url = uri("https://maven.aliyun.com/repository/gradle-plugin") }
            maven { url = uri("https://maven.aliyun.com/repository/public") }
        }
        google()
        mavenCentral()
        // Flutter engine artifacts (io.flutter:*); the flutter gradle
        // plugin adds this repo at project level, which PREFER_SETTINGS
        // ignores, so declare it centrally.
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "9.3.1" apply false
    id("org.jetbrains.kotlin.android") version "2.4.20" apply false
}

include(":app")

// Apply the Kotlin plugin to Flutter plugin modules (e.g. dynamic_color).
// Their build scripts use the `kotlin { compilerOptions { } }` DSL, which
// requires the plugin. The Flutter plugin loader applies the Android library
// plugin during settings evaluation, so by `beforeProject` time it is already
// present for those modules. The `:app` module applies Kotlin via its own
// `plugins {}` block.
gradle.beforeProject {
    if (plugins.hasPlugin("com.android.library")) {
        apply(plugin = "org.jetbrains.kotlin.android")
    }
}

// The settings plugins above (flutter-plugin-loader on Flutter 3.50)
// can switch the mode to PREFER_SETTINGS during settings
// evaluation; re-assert PREFER_SETTINGS afterwards so plugin modules
// that declare their own repositories warn instead of failing the
// build. Registered after the plugins block is applied, so this hook
// runs after any hook the loader registered.
gradle.settingsEvaluated {
    dependencyResolutionManagement
        .repositoriesMode.set(RepositoriesMode.PREFER_SETTINGS)
}

