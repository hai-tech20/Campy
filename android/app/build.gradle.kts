import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Firebase Cloud Messaging needs the Google services plugin, but that plugin
// fails the build unless a google-services.json is present. Apply it only when
// the file exists, so the app keeps building today and remote push switches on
// as soon as the Firebase config is dropped into android/app/.
if (file("google-services.json").exists()) {
    apply(plugin = "com.google.gms.google-services")
}

// Release signing credentials.
//
// On Codemagic the values come from the uploaded keystore, which is exposed
// through the CM_* variables as soon as the keystore is listed under
// `android_signing` in codemagic.yaml. Locally they can come from a
// android/key.properties file. When neither is present the release build falls
// back to the debug key, so local and CI builds never break.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

val cmKeystorePath: String? = System.getenv("CM_KEYSTORE_PATH")
val localKeystorePath: String? = keystoreProperties.getProperty("storeFile")
val hasReleaseSigning = cmKeystorePath != null || localKeystorePath != null

android {
    namespace = "com.campy.app.campy"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications pulls in java.time APIs, which need core
        // library desugaring on older Android versions. Without this the release
        // build fails at :app:checkReleaseAarMetadata.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // Must match the package name registered in the Firebase console and
        // the google-services.json that is dropped into android/app/.
        applicationId = "com.skybuildtechnologies.campy"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (cmKeystorePath != null) {
                storeFile = file(cmKeystorePath)
                storePassword = System.getenv("CM_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("CM_KEY_ALIAS")
                keyPassword = System.getenv("CM_KEY_PASSWORD")
            } else if (localKeystorePath != null) {
                storeFile = file(localKeystorePath)
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                // Keeps `flutter run --release` working before a keystore exists.
                signingConfigs.getByName("debug")
            }
        }
    }
}

dependencies {
    // Backport of the java.time / java.util.function APIs required by
    // flutter_local_notifications. Version must match the one the plugin ships.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
