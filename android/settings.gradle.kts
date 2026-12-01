pluginManagement {
    val flutterSdkPath =
        run {
            val properties = java.util.Properties()
            file("local.properties").inputStream().use { properties.load(it) }
            val flutterSdkPath = properties.getProperty("flutter.sdk")
            require(flutterSdkPath != null) { "flutter.sdk not set in local.properties" }
            flutterSdkPath
        }

    includeBuild("$flutterSdkPath/packages/flutter_tools/gradle")

    repositories {
        google()
        mavenCentral()
        gradlePluginPortal()
    }
}

plugins {
    id("dev.flutter.flutter-plugin-loader") version "1.0.0"
    id("com.android.application") version "8.11.1" apply false
    // Pinned Kotlin Gradle Plugin (AGP 8.x does not have built-in Kotlin). Declared versionless
    // in app/build.gradle.kts so Flutter 3.47.6's plugin detection regex matches and it does not
    // re-apply `kotlin-android` itself (which would conflict with a pinned version).
    id("org.jetbrains.kotlin.android") version "2.2.21" apply false
    // START: FlutterFire Configuration
    id("com.google.gms.google-services") version("4.4.1") apply false
    // END: FlutterFire Configuration
    // org.jetbrains.kotlin.android plugin is no longer needed with built-in Kotlin (AGP 9.0+)
}

include(":app")
