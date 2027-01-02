import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.codebyruman.learnmateai"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    val keystorePropertiesFile = rootProject.file("key.properties")
    val keystoreProperties = Properties()
    if (keystorePropertiesFile.exists()) {
        FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
    }

    fun signingProp(propKey: String, envKey: String): String {
        val fromFile = keystoreProperties.getProperty(propKey)?.trim().orEmpty()
        if (fromFile.isNotEmpty()) return fromFile
        return System.getenv(envKey)?.trim().orEmpty()
    }

    val releaseStorePath = signingProp("storeFile", "LEARNMATE_KEYSTORE_PATH")
    val releaseStorePassword = signingProp("storePassword", "LEARNMATE_KEYSTORE_PASSWORD")
    val releaseKeyAlias = signingProp("keyAlias", "LEARNMATE_KEY_ALIAS")
    val releaseKeyPassword = signingProp("keyPassword", "LEARNMATE_KEY_PASSWORD")
    val hasReleaseSigning =
        releaseStorePath.isNotEmpty() &&
            releaseStorePassword.isNotEmpty() &&
            releaseKeyAlias.isNotEmpty() &&
            releaseKeyPassword.isNotEmpty()

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "com.codebyruman.learnmateai"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        create("release") {
            if (hasReleaseSigning) {
                storeFile = rootProject.file(releaseStorePath)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            // Release builds never fall back to debug signing keys.
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }

    gradle.taskGraph.whenReady {
        val runningReleaseTask = allTasks.any { task ->
            task.project == project &&
                task.name.contains("Release", ignoreCase = false) &&
                (task.name.startsWith("assemble") ||
                    task.name.startsWith("bundle") ||
                    task.name.startsWith("package") ||
                    task.name.startsWith("validateSigning"))
        }
        if (runningReleaseTask) {
            if (!hasReleaseSigning) {
                throw GradleException(
                    "Release signing credentials are missing. " +
                        "Provide android/key.properties (see android/key.properties.example) " +
                        "or set LEARNMATE_KEYSTORE_PATH, LEARNMATE_KEYSTORE_PASSWORD, " +
                        "LEARNMATE_KEY_ALIAS, and LEARNMATE_KEY_PASSWORD."
                )
            }
            val resolvedStoreFile = rootProject.file(releaseStorePath)
            if (!resolvedStoreFile.exists()) {
                throw GradleException(
                    "Configured release keystore file does not exist."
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
