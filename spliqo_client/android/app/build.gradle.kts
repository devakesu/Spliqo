import java.io.File

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// SECURITY: Android signing credentials are injected strictly via environment variables
// from Infisical (/ci) into RAM (/dev/shm) by spliqo_client/tool/flutter_infisical.sh or CI.
// Never load key.properties or fall back to an on-disk debug keystore.
val envKeystorePath = System.getenv("ANDROID_KEYSTORE_PATH")?.takeIf { it.isNotBlank() }
val envStorePassword = System.getenv("ANDROID_STORE_PASSWORD")?.takeIf { it.isNotBlank() }
val envKeyAlias = System.getenv("ANDROID_KEY_ALIAS")?.takeIf { it.isNotBlank() }
val envKeyPassword = System.getenv("ANDROID_KEY_PASSWORD")?.takeIf { it.isNotBlank() }

android {
    namespace = "com.devakesu.apps.spliqo"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.devakesu.apps.spliqo"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        // Minimum SDK 24 required by cunning_document_scanner (ML Kit).
        minSdk = maxOf(flutter.minSdkVersion, 24)
        targetSdk = flutter.targetSdkVersion
        // Uses the version code from pubspec.yaml. When using split APKs, 1000 * ABI_VERSION
        // is added automatically by Flutter. (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (
            envKeystorePath != null &&
            envStorePassword != null &&
            envKeyAlias != null &&
            envKeyPassword != null
        ) {
            create("infisical") {
                val ksFile = File(envKeystorePath)
                if (!ksFile.isFile) {
                    throw GradleException(
                        "ANDROID_KEYSTORE_PATH does not point to an existing file: $envKeystorePath",
                    )
                }
                storeFile = ksFile
                storePassword = envStorePassword
                keyAlias = envKeyAlias
                keyPassword = envKeyPassword
            }
        }
    }

    buildTypes {
        debug {
            signingConfig = signingConfigs.findByName("infisical")
        }
        release {
            signingConfig = signingConfigs.findByName("infisical")
        }
    }
}

gradle.taskGraph.whenReady {
    val needsSigning =
        allTasks.any { task ->
            task.project == project &&
                (task.name.startsWith("package") ||
                    task.name.startsWith("validateSigning") ||
                    task.name.startsWith("sign"))
        }
    if (needsSigning && android.signingConfigs.findByName("infisical") == null) {
        throw GradleException(
            "Missing Android signing environment variables " +
                "(ANDROID_KEYSTORE_PATH, ANDROID_STORE_PASSWORD, ANDROID_KEY_ALIAS, ANDROID_KEY_PASSWORD). " +
                "Run via spliqo_client/tool/flutter_infisical.sh so Infisical (/ci) keys are loaded into /dev/shm.",
        )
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
    implementation("androidx.core:core-ktx:1.15.0")
}
