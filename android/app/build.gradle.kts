plugins {
    id("com.android.application")
    // Required for AGP 8.x (Flutter 3.47.6 plugin expects the legacy Android DSL).
    id("org.jetbrains.kotlin.android")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.example.safenav"
    compileSdk = 36
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        // Enable core library desugaring for Java 8+ APIs (required by flutter_local_notifications)
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.example.safenav"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://flutter.dev/to/review-gradle-config.flutter)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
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

    // Tell AGP a CMake build exists so Flutter's Gradle plugin skips its automatic
    // NDK download (forceNdkDownload returns early when cmake.path is non-null).
    // This project has no native C++ sources; the CMakeLists.txt is a no-op stub.
    externalNativeBuild {
        cmake {
            path = project.file("src/main/cpp/CMakeLists.txt")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

// Disable Kotlin incremental compilation to avoid daemon crashes due to cache deletion issues
tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile> {
    compilerOptions {
        freeCompilerArgs.add("-Xincremental=false")
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Core library desugaring for Java 8+ APIs (required by flutter_local_notifications)
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.0.4")
}

// Force older versions of transitive dependencies that have compileSdk requirements
// incompatible with objectbox_flutter_libs 4.3.1 (compiled with compileSdk 31)
configurations.all {
    resolutionStrategy {
        // androidx.arch.core:core-runtime 2.2.0 requires compileSdk 33+, force 2.1.0
        force("androidx.arch.core:core-runtime:2.1.0")
        // androidx.window:window 1.2.0+ requires compileSdk 33+, force 1.1.0
        force("androidx.window:window:1.1.0")
        force("androidx.window:window-core:1.1.0")
        force("androidx.window:window-java:1.1.0")
        force("androidx.window:window-runtime:1.1.0")
    }
}