import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val releaseSigningFile = rootProject.file("key.properties")
val releaseSigning = Properties().apply {
    if (releaseSigningFile.isFile) {
        releaseSigningFile.inputStream().use { load(it) }
    }
}

fun releaseSigningValue(name: String): String =
    requireNotNull(releaseSigning.getProperty(name)?.takeIf { it.isNotBlank() }) {
        "Missing $name in android/key.properties"
    }

val bundledCores = rootProject.file("generated-cores")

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

    signingConfigs {
        if (releaseSigningFile.isFile) {
            create("production") {
                storeFile = rootProject.file(releaseSigningValue("storeFile"))
                storePassword = releaseSigningValue("storePassword")
                keyAlias = releaseSigningValue("keyAlias")
                keyPassword = releaseSigningValue("keyPassword")
            }
        }
    }

    packaging {
        jniLibs {
            // Xray is an executable installed in the APK native library directory.
            useLegacyPackaging = true
            keepDebugSymbols += "**/libdoom_xray.so"
            keepDebugSymbols += "**/libdoom_aether.so"
            keepDebugSymbols += "**/libdoom_pt.so"
            keepDebugSymbols += "**/libdoom_psiphon.so"
        }
    }

    sourceSets.getByName("main") {
        jniLibs.srcDir(bundledCores.resolve("jni"))
        assets.srcDir(bundledCores.resolve("assets"))
    }

    buildTypes {
        release {
            proguardFiles("proguard-rules.pro")
            // Local builds can use the development key. Preparing a public
            // update additionally verifies the certificate against the old APK.
            signingConfig = signingConfigs.findByName("production")
                ?: signingConfigs.getByName("debug")
        }
    }
}

tasks.named("preBuild") {
    doFirst {
        check(bundledCores.resolve("tor-android.aar").isFile) {
            "Run scripts/prepare_android_cores.py before building Android."
        }
    }
}

dependencies {
    implementation(files(bundledCores.resolve("tor-android.aar")))
    implementation("androidx.localbroadcastmanager:localbroadcastmanager:1.1.0")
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
