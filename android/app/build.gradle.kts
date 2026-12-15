import java.util.Base64

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "de.dfki.har_app"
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
        applicationId = "de.dfki.har_app"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
