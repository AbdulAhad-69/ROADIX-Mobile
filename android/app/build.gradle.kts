import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.roadix.roadix_mobile"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.roadix.roadix_mobile"
        // Google Maps SDK for Android requires API 24+.
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName

        val envFile = rootProject.file("../.env")
        var mapsApiKey = project.findProperty("MAPS_API_KEY")?.toString() ?: ""
        if (mapsApiKey.isBlank() && envFile.exists()) {
            envFile.readLines().forEach { line ->
                val trimmed = line.trim()
                if (!trimmed.startsWith("#") && trimmed.contains("=")) {
                    val idx = trimmed.indexOf("=")
                    val k = trimmed.substring(0, idx).trim()
                    val v = trimmed.substring(idx + 1).trim().trim('"', '\'')
                    if ((k == "GOOGLE_MAPS_API_KEY" || k == "MAPS_API_KEY") && v.isNotEmpty()) {
                        mapsApiKey = v
                    }
                }
            }
        }
        manifestPlaceholders["MAPS_API_KEY"] = mapsApiKey
    }

    val keystorePropertiesFile = rootProject.file("key.properties")
    val keystoreProperties = Properties()
    if (keystorePropertiesFile.exists()) {
        FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
    }
    val requiredSigningKeys = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
    val hasReleaseSigning = keystorePropertiesFile.exists() &&
        requiredSigningKeys.all { !keystoreProperties.getProperty(it).isNullOrBlank() }

    if (hasReleaseSigning) {
        signingConfigs {
            create("release") {
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile").trim())
                storePassword = keystoreProperties.getProperty("storePassword").trim()
                keyAlias = keystoreProperties.getProperty("keyAlias").trim()
                keyPassword = keystoreProperties.getProperty("keyPassword").trim()
            }
        }
    }

    buildTypes {
        release {
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            } else if (gradle.startParameter.taskNames.any { it.contains("Release", ignoreCase = true) }) {
                throw GradleException(
                    "Missing android/key.properties for release signing. Copy android/key.properties.example to android/key.properties and configure your upload keystore."
                )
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
