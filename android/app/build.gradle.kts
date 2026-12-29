plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val upscaleModelRuntime = providers.gradleProperty("upscaleModelRuntime")
    .map { it.equals("true", ignoreCase = true) }.getOrElse(true)

android {
    namespace = "com.antigravity.gifolomora"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.antigravity.gifolomora"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 24
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        if (upscaleModelRuntime) {
            externalNativeBuild {
                cmake {
                    arguments += "-DGM_UPSCALE_MODEL_RUNTIME=ON"
                    cppFlags += "-std=c++17"
                    abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86", "x86_64")
                }
            }
        }
    }

    if (upscaleModelRuntime) {
        externalNativeBuild {
            cmake {
                path = file("../../native/upscale/CMakeLists.txt")
                version = "3.22.1"
            }
        }
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
        }
    }

    packagingOptions {
        jniLibs {
            useLegacyPackaging = true
            // Preserve the signed-off upstream bytes for package hash checks.
            keepDebugSymbols += "**/libonnxruntime.so"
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
