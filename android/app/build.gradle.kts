import java.util.Properties

plugins {
    id("com.android.application")
    id("com.google.gms.google-services") apply false
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Upload key for Google Play. android/key.properties (gitignored) names the
// keystore; see docs/google-play.md. Without it, release builds fall back to
// the debug key so `flutter run --release` and tool/install_android.sh work.
val keystoreProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

// Separate local build for testing beside an installation signed by Google Play.
val voicePreview = providers.gradleProperty("hobcrewVoicePreview").orNull == "true"
if (!voicePreview) {
    apply(plugin = "com.google.gms.google-services")
}

android {
    namespace = "com.hobcrew.app"
    // receive_sharing_intent 1.9 (share sheet) compiles against API 37.
    compileSdk = maxOf(flutter.compileSdkVersion, 37)
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // flutter_local_notifications needs java.time on older Android.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = if (voicePreview) "com.hobcrew.app.voicepreview" else "com.hobcrew.app"
        manifestPlaceholders["hobcrewLabel"] = if (voicePreview) "HobCrew Náhled" else "HobCrew"
        manifestPlaceholders["hobcrewHost"] = if (voicePreview) "preview.hobcrew.invalid" else "hobcrew.com"
        manifestPlaceholders["hobcrewScheme"] = if (voicePreview) "hobcrew-preview" else "hobcrew"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (keystoreProperties.isNotEmpty()) {
            create("upload") {
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.findByName("upload")
                ?: signingConfigs.getByName("debug")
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

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
