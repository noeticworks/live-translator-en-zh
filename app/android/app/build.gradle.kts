import java.nio.file.Files
import java.nio.file.LinkOption
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// A private build keeps its own installed id and name with `flutter build apk -P appId=... -P appLabel=...`.
val appId = providers.gradleProperty("appId").orNull ?: "livetranslator.enzh"
val appLabel = providers.gradleProperty("appLabel").orNull ?: "Live Translator"
// -P debugSigned=true signs with this machine's debug key, to update an app that was installed with it.
val debugSigned = providers.gradleProperty("debugSigned").orNull == "true"

android {
    namespace = "livetranslator.enzh"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    // The native audio package can contribute more ABIs than Flutter compiled. Advertise only
    // architectures with a Dart runtime.
    val abiByTarget = mapOf("android-arm" to "armeabi-v7a", "android-arm64" to "arm64-v8a",
        "android-x64" to "x86_64", "android-x86" to "x86")
    val targets = providers.gradleProperty("target-platform").orNull?.split(',')
    if (!targets.isNullOrEmpty() && targets.all { it in abiByTarget }) {
        val included = targets.map { abiByTarget.getValue(it) }
        packaging.jniLibs.excludes.addAll((abiByTarget.values - included.toSet()).map { "**/$it/*.so" })
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = appId
        manifestPlaceholders["appLabel"] = appLabel
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // Only a missing file or debugSigned opts out. A broken release configuration must never produce a debug-signed APK.
    val signingFile = rootProject.file("key.properties").takeIf {
        !debugSigned && !Files.notExists(it.toPath(), LinkOption.NOFOLLOW_LINKS)
    }
    if (signingFile != null) {
        val props = Properties()
        signingFile.inputStream().use { props.load(it) }
        for (field in listOf("storeFile", "storePassword", "keyAlias", "keyPassword")) {
            require(!props.getProperty(field).isNullOrBlank()) { "Missing or blank $field in android/key.properties" }
        }
        // Resolve relative paths beside key.properties.
        val keystore = rootProject.file(props.getProperty("storeFile").trim())
        require(keystore.isFile) { "storeFile in android/key.properties must point to an existing keystore file" }
        signingConfigs.create("release") {
            storeFile = keystore
            storePassword = props.getProperty("storePassword")
            keyAlias = props.getProperty("keyAlias")
            keyPassword = props.getProperty("keyPassword")
        }
    }

    buildTypes {
        release {
            signingConfig = if (signingFile == null) {
                signingConfigs.getByName("debug")
            } else {
                signingConfigs.getByName("release")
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
