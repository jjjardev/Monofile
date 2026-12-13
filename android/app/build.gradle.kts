import java.util.Properties
import java.io.FileInputStream

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
if (keystorePropertiesFile.exists()) {
    keystoreProperties.load(FileInputStream(keystorePropertiesFile))
}

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.jjjardev.monofile"
    // Pinned explicitly (match CI SDK components) instead of delegating
    // to flutter.* defaults, so a Flutter bump cannot silently shift
    // compile/target SDK or NDK (B-05).
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.jjjardev.monofile"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = 26
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (keystorePropertiesFile.exists()) {
                // Fail with a named, actionable error (key NAMES only,
                // never values) instead of a cryptic NPE on partial config.
                val requiredKeys =
                    listOf("keyAlias", "keyPassword", "storeFile", "storePassword")
                val missing = requiredKeys.filter {
                    keystoreProperties.getProperty(it).isNullOrBlank()
                }
                require(missing.isEmpty()) {
                    "android/key.properties is missing required keys: ${missing.joinToString(", ")}"
                }
                val ksFile = file(keystoreProperties.getProperty("storeFile")!!)
                require(ksFile.exists()) {
                    "keystore file named by key.properties storeFile does not exist"
                }
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
                storeFile = ksFile
                storePassword = keystoreProperties.getProperty("storePassword")
            }
        }
    }

    buildTypes {
        release {
            // Signed with the release keystore when key.properties is
            // present; otherwise debug signing (CI verification builds
            // only, gated below so a local release never silently
            // debug-signs).
            signingConfig = if (keystorePropertiesFile.exists()) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

// Fail closed (Stage-0): a release-type task graph without
// key.properties requires the explicit MONOFILE_ALLOW_DEBUG_SIGNING=1
// opt-in that CI sets for verification artifacts. Debug builds and
// local signed releases are unaffected.
gradle.taskGraph.whenReady {
    val needsRelease = allTasks.any { it.name.contains("Release") }
    val debugAllowed = System.getenv("MONOFILE_ALLOW_DEBUG_SIGNING") == "1"
    if (needsRelease && !keystorePropertiesFile.exists() && !debugAllowed) {
        throw GradleException(
            "Release build without android/key.properties would be debug-signed. " +
                "Create key.properties for a signed release, or set MONOFILE_ALLOW_DEBUG_SIGNING=1 for a CI verification build."
        )
    }
}

flutter {
    source = "../.."
}
