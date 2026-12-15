import java.io.FileInputStream
import java.util.Base64
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing key ("upload key" for Google Play). android/key.properties
// and the keystore are gitignored and must never be committed; see README,
// "Release signing". Without them, release APKs fall back to the debug key
// (fine for testing on a phone) and store bundles refuse to build.
val keystorePropertiesFile = rootProject.file("key.properties")
val keystoreProperties = Properties().apply {
    if (keystorePropertiesFile.exists()) {
        FileInputStream(keystorePropertiesFile).use { load(it) }
    }
}
val hasReleaseKey = keystorePropertiesFile.exists()

android {
    namespace = "de.dfki.harapp"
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
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "de.dfki.harapp"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseKey) {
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
            signingConfig = signingConfigs.getByName(if (hasReleaseKey) "release" else "debug")
        }
    }
}

flutter {
    source = "../.."
}

// Release builds must have the backend URL + API key compiled in, or the app
// builds fine but silently has no upload option. Flutter passes the
// --dart-define(-from-file) values as comma-separated base64 "NAME=value".
// iOS does the same check in tool/check_backend_config.sh.
val dartDefines: Map<String, String> =
    (project.findProperty("dart-defines") as String?)
        .orEmpty()
        .split(",")
        .filter { it.isNotEmpty() }
        .map { String(Base64.getDecoder().decode(it)) }
        .filter { it.contains("=") }
        .associate { it.substringBefore("=") to it.substringAfter("=") }
val backendConfigProblem: String? = when {
    dartDefines["HAR_BACKEND_URL"].isNullOrBlank() || dartDefines["HAR_API_KEY"].isNullOrBlank() ->
        "HAR_BACKEND_URL and/or HAR_API_KEY are not set"
    dartDefines["HAR_BACKEND_URL"] == "https://har.example.org" ->
        "config/backend.json still has the example values"
    else -> null
}

tasks.matching { it.name == "preReleaseBuild" }.configureEach {
    doFirst {
        if (backendConfigProblem != null) {
            throw GradleException(
                "Release build without backend config: $backendConfigProblem. " +
                    "Build with --dart-define-from-file=config/backend.json " +
                    "(see config/backend.example.json).",
            )
        }
    }
}

// A store bundle signed with the debug key would be rejected by Google Play,
// so fail early instead.
gradle.taskGraph.whenReady {
    if (!hasReleaseKey && allTasks.any { it.name == "bundleRelease" }) {
        throw GradleException(
            "Store bundle without a release key: create android/key.properties " +
                "(see README, \"Release signing\").",
        )
    }
}
