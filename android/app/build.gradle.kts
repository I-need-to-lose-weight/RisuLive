import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.plugin.compose") version "2.2.10"
}

// Release signing: keystore.properties (not in git) with
// storeFile, storePassword, keyAlias, keyPassword.
// Debug builds work without it; release builds fail if it is missing or invalid,
// so a debug-signed APK is never shipped as a release (it couldn't update existing installs).
val keystoreProps = rootProject.file("keystore.properties").takeIf { it.exists() }?.let { f ->
    Properties().apply { f.inputStream().use { load(it) } }
}
val signingKeys = listOf("storeFile", "storePassword", "keyAlias", "keyPassword")
val releaseSigningError: String? = when {
    keystoreProps == null ->
        "android/keystore.properties not found."
    signingKeys.any { keystoreProps.getProperty(it).isNullOrBlank() } ->
        "android/keystore.properties is missing: " +
            signingKeys.filter { keystoreProps.getProperty(it).isNullOrBlank() }.joinToString()
    !rootProject.file(keystoreProps.getProperty("storeFile")).isFile ->
        "Release keystore not found: ${rootProject.file(keystoreProps.getProperty("storeFile"))}"
    else -> null
}

android {
    namespace = "com.pocketrisu.app"
    compileSdk = 36

    defaultConfig {
        applicationId = "com.pocketrisu.app"
        minSdk = 29
        targetSdk = 36
        versionCode = 6
        versionName = "1.1.0"
    }

    buildFeatures {
        buildConfig = true
        compose = true
    }

    signingConfigs {
        if (keystoreProps != null && releaseSigningError == null) {
            create("release") {
                storeFile = rootProject.file(keystoreProps.getProperty("storeFile"))
                storePassword = keystoreProps.getProperty("storePassword")
                keyAlias = keystoreProps.getProperty("keyAlias")
                keyPassword = keystoreProps.getProperty("keyPassword")
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"))
            signingConfig = signingConfigs.findByName("release")
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
}

// Fail any release build (assembleRelease, bundleRelease, ...) when the signing key is unavailable.
releaseSigningError?.let { error ->
    val message = "Release signing is not configured: $error\n" +
        "Create android/keystore.properties with storeFile, storePassword, keyAlias, keyPassword."
    tasks.configureEach {
        if (name == "preReleaseBuild") {
            doFirst { throw GradleException(message) }
        }
    }
}

dependencies {
    implementation("androidx.compose.material3:material3:1.4.0")
    implementation("androidx.compose.material:material-icons-core:1.7.8")
    implementation("androidx.core:core-ktx:1.17.0")
    implementation("androidx.activity:activity-ktx:1.11.0")
    implementation("androidx.webkit:webkit:1.14.0")
}
