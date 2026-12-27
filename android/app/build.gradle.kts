import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties().apply {
    // Path to key.properties is provided via BTC_KEYSTORE_PROPERTIES so no
    // signing secrets live in the repo. Unset = debug signing fallback below.
    System.getenv("BTC_KEYSTORE_PROPERTIES")?.let { path ->
        val f = File(path)
        if (f.exists()) f.inputStream().use { load(it) }
    }
}
val hasReleaseKeystore = keystoreProperties.getProperty("storeFile")?.isNotBlank() == true

if (!hasReleaseKeystore) {
    logger.warn(
        "WARNING: BTC_KEYSTORE_PROPERTIES is unset or invalid — release builds will be " +
            "DEBUG-SIGNED. Do not distribute such an APK: it is trivially modifiable and " +
            "installing it over the real cert forces a data-wiping reinstall."
    )
}

android {
    namespace = "com.openbitcointracker.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        applicationId = "com.openbitcointracker.app"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        // Keep only the shipped UI locales to drop unused AndroidX strings.
        resourceConfigurations += listOf("en", "es", "pt", "ru", "tr", "vi", "ja", "fr", "de", "it")
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                storeFile = rootProject.file(keystoreProperties.getProperty("storeFile"))
                storePassword = keystoreProperties.getProperty("storePassword")
                keyAlias = keystoreProperties.getProperty("keyAlias")
                keyPassword = keystoreProperties.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            // Use the real release key when android/key.properties is present
            // (required for Play Store uploads). Falls back to debug signing so
            // `flutter run --release` still works locally without a keystore.
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            // Ship only the requested ARM ABIs in release. x86_64 in an Android
            // bundle targets emulators and a handful of Intel-based Android
            // devices. Scoped to `release` only so debug runs on x86_64
            // emulators still work. Respect Flutter's `-Ptarget-platform`
            // property so arm64-only builds do not bundle armeabi-v7a plugin .so files.
            val requestedPlatforms = (project.findProperty("target-platform") as String?)
                ?.split(",")
                ?.map { it.trim() }
                ?.filter { it.isNotEmpty() }
                .orEmpty()
            val releaseAbis = if (requestedPlatforms.isNotEmpty()) {
                requestedPlatforms.mapNotNull {
                    when (it) {
                        "android-arm" -> "armeabi-v7a"
                        "android-arm64" -> "arm64-v8a"
                        else -> null
                    }
                }.ifEmpty { listOf("armeabi-v7a", "arm64-v8a") }
            } else {
                listOf("armeabi-v7a", "arm64-v8a")
            }
            ndk {
                // Replace Flutter defaults, which also include x86_64.
                abiFilters.clear()
                abiFilters += releaseAbis
            }
        }
    }

    packaging {
        resources {
            excludes += listOf(
                "META-INF/androidx/**",
                "DebugProbesKt.bin",
                "kotlin-tooling-metadata.json",
                "kotlin/**/*.kotlin_builtins",
            )
        }
    }
}

// Flutter writes the project's absolute path into libapp.so, so an official APK
// built inside a home folder exposes the maintainer's name. Release-signed builds
// must come from tools/release.sh, which builds in a neutral folder.
if (hasReleaseKeystore) {
    gradle.taskGraph.whenReady {
        val signsRelease = allTasks.any {
            it.project == project && (it.name == "packageRelease" || it.name == "bundleRelease")
        }
        val home = File(System.getProperty("user.home")).canonicalFile
        if (signsRelease && rootProject.projectDir.canonicalFile.startsWith(home)) {
            throw GradleException(
                "Release-signed builds inside your home folder would expose its name. " +
                    "Use tools/release.sh, or unset BTC_KEYSTORE_PROPERTIES for a local debug-signed build."
            )
        }
    }
}

flutter {
    source = "../.."
}
