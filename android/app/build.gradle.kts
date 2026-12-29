import java.security.KeyStore

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Your own key, so an update can be installed over the last version. Without it
// the build is signed with a throwaway debug key. See "Android" in README.md.
val keystore: String? = System.getenv("ANDROID_KEYSTORE")?.takeIf { it.isNotEmpty() }

// Google returns to its client ID written back to front.
val googleClient: String = System.getenv("GOOGLE_CLIENT_ID").orEmpty()

android {
    namespace = "io.github.alexnguyen96.canto"
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.github.alexnguyen96.canto"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["googleScheme"] =
            if (googleClient.isEmpty()) "canto.google" else googleClient.split(".").reversed().joinToString(".")
    }

    signingConfigs {
        if (keystore != null) {
            create("release") {
                val password = System.getenv("ANDROID_KEYSTORE_PASSWORD")
                storeFile = file(keystore)
                storePassword = password
                // The file holds one key, whatever its name.
                keyAlias = KeyStore.getInstance(file(keystore), password.toCharArray())
                    .aliases().nextElement()
                keyPassword = password
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (keystore != null) "release" else "debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation("androidx.appcompat:appcompat:1.7.1")
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
