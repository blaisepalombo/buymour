plugins {
    id("com.android.application")
    // START: FlutterFire Configuration
    id("com.google.gms.google-services")
    // END: FlutterFire Configuration
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val mapsApiKey = System.getenv("BUYMOUR_ANDROID_MAPS_API_KEY")?.trim().orEmpty()
require(mapsApiKey.isNotEmpty()) {
    "BUYMOUR_ANDROID_MAPS_API_KEY must contain an Android-restricted Google Maps API key."
}

val releaseKeystorePath = System.getenv("BUYMOUR_ANDROID_KEYSTORE")?.trim()?.takeIf { it.isNotEmpty() }
val releaseKeystorePassword = System.getenv("BUYMOUR_ANDROID_KEYSTORE_PASSWORD")?.takeIf { it.isNotEmpty() }
val releaseKeyAlias = System.getenv("BUYMOUR_ANDROID_KEY_ALIAS")?.trim()?.takeIf { it.isNotEmpty() }
val releaseKeyPassword = System.getenv("BUYMOUR_ANDROID_KEY_PASSWORD")?.takeIf { it.isNotEmpty() }
val releaseSigningConfigured = listOf(
    releaseKeystorePath,
    releaseKeystorePassword,
    releaseKeyAlias,
    releaseKeyPassword,
).all { it != null }

if (gradle.startParameter.taskNames.any { it.contains("release", ignoreCase = true) } && !releaseSigningConfigured) {
    throw GradleException(
        "Release signing is not configured. Set the four BUYMOUR_ANDROID_KEY* environment variables documented in docs/BETA_BUILD.md.",
    )
}

android {
    namespace = "com.buymour.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.buymour.app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["MAPS_API_KEY"] = mapsApiKey
    }

    signingConfigs {
        if (releaseSigningConfigured) {
            create("release") {
                storeFile = file(releaseKeystorePath!!)
                storePassword = releaseKeystorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            if (releaseSigningConfigured) {
                signingConfig = signingConfigs.getByName("release")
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
