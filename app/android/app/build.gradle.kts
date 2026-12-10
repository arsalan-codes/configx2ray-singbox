plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "dev.arsalan.arsalan_confs"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    defaultConfig {
        applicationId = "dev.arsalan.arsalan_confs"
        // flutter_sing_box (libbox + MMKV) requires Android 8.0+.
        minSdk = 26
        targetSdk = 37
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // Signed with the debug key so `flutter build apk --release` installs
            // directly. Replace with a release keystore before publishing.
            signingConfig = signingConfigs.getByName("debug")
        }
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.5")
    // Keep the Flutter MMKV runtime and the plugin's AAR on the same version.
    implementation("com.tencent:mmkv:2.4.3")
    modules {
        module("com.tencent:mmkv-static") {
            replacedBy("com.tencent:mmkv", "Using mmkv for flutter")
        }
        module("com.tencent:mmkv-shared") {
            replacedBy("com.tencent:mmkv", "Using mmkv for flutter")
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
