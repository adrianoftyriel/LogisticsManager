plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// CI sets LM_CHANNEL=production for builds from main; anything else (dev branch,
// local builds) is a dev build. A dev build installs as its own app so it can sit
// next to the production one on the same phone instead of replacing it.
val isDevBuild = (System.getenv("LM_CHANNEL") ?: "") != "production"

// Release signing comes from the environment so no key ever lives in the repo.
// Without it the build falls back to the debug key (fine locally, but such APKs
// cannot be installed over one signed with a different key).
val releaseKeystore = System.getenv("LM_KEYSTORE_PATH")

android {
    namespace = "ca.wallacenet.logistics_manager"
    // Newer androidx and notification libraries need to compile against API 37.
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        // Required by flutter_local_notifications.
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = if (isDevBuild) "ca.wallacenet.logistics_manager.dev" else "ca.wallacenet.logistics_manager"
        resValue("string", "app_name", if (isDevBuild) "Logistics Manager (Dev)" else "Logistics Manager")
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

    buildFeatures {
        resValues = true
    }

    signingConfigs {
        if (releaseKeystore != null) {
            create("ci") {
                storeFile = file(releaseKeystore)
                storePassword = System.getenv("LM_KEYSTORE_PASSWORD")
                keyAlias = System.getenv("LM_KEY_ALIAS")
                keyPassword = System.getenv("LM_KEY_PASSWORD")
            }
        }
    }

    buildTypes {
        release {
            signingConfig = signingConfigs.getByName(if (releaseKeystore != null) "ci" else "debug")
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}

flutter {
    source = "../.."
}
