plugins {
    id("com.android.application")
    id("kotlin-android")
    id("dev.flutter.flutter-gradle-plugin")
    id("com.google.gms.google-services")
}

import java.io.FileInputStream
import java.util.Properties

fun loadGoogleMapsApiKey(rootDir: java.io.File): String {
    val secretsFile = rootDir.resolve("secrets.json")
    if (secretsFile.exists()) {
        val match = Regex(""""GOOGLE_MAPS_API_KEY"\s*:\s*"([^"]*)"""")
            .find(secretsFile.readText())
        val key = match?.groupValues?.getOrNull(1)?.trim().orEmpty()
        if (key.isNotBlank()) return key
    }

    val legacyKeyFile = rootDir.resolve("google_maps_api_key.txt")
    if (legacyKeyFile.exists()) {
        return legacyKeyFile.readText().trim()
    }

    return (project.findProperty("GOOGLE_MAPS_API_KEY") as String?)?.trim().orEmpty()
}

fun loadKeystoreProperties(): Properties {
    val props = Properties()
    val file = rootProject.file("key.properties")
    if (file.exists()) {
        props.load(FileInputStream(file))
    }
    return props
}

fun requireKeystoreProperty(props: Properties, name: String): String {
    val value = props.getProperty(name)?.trim().orEmpty()
    if (value.isEmpty() || value.startsWith("your-")) {
        throw GradleException(
            "Missing or placeholder '$name' in android/key.properties. " +
                "Run: powershell -ExecutionPolicy Bypass -File android/tool/generate_release_keystore.ps1"
        )
    }
    return value
}

val googleMapsApiKey = loadGoogleMapsApiKey(rootProject.projectDir.parentFile)
val keystoreProperties = loadKeystoreProperties()
val keystorePropertiesFile = rootProject.file("key.properties")
val requestedTaskNames = gradle.startParameter.taskNames.map { it.lowercase() }
val releaseBuildRequested = requestedTaskNames.any { it.contains("release") }
val releaseKeystorePresent = keystorePropertiesFile.exists()

if (releaseBuildRequested && !releaseKeystorePresent) {
    throw GradleException(
        "android/key.properties not found. " +
            "Run: powershell -ExecutionPolicy Bypass -File android/tool/generate_release_keystore.ps1"
    )
}

android {
    namespace = "com.lesgo.app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = "28.2.13676358"

    compileOptions {
        isCoreLibraryDesugaringEnabled = true
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlin {
        compilerOptions {
            jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        }
    }

    signingConfigs {
        if (releaseKeystorePresent) {
            create("release") {
                keyAlias = requireKeystoreProperty(keystoreProperties, "keyAlias")
                keyPassword = requireKeystoreProperty(keystoreProperties, "keyPassword")
                storePassword = requireKeystoreProperty(keystoreProperties, "storePassword")
                storeFile = rootProject.file(requireKeystoreProperty(keystoreProperties, "storeFile"))
                if (!storeFile!!.exists()) {
                    throw GradleException("Keystore not found at ${storeFile!!.absolutePath}")
                }
            }
        }
    }

    defaultConfig {
        applicationId = "com.lesgo_customer"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
        manifestPlaceholders["GOOGLE_MAPS_API_KEY"] = googleMapsApiKey
    }

    buildTypes {
        release {
            if (releaseKeystorePresent) {
                signingConfig = signingConfigs.getByName("release")
            }
            // R8 shrinking/obfuscation. Keep rules live in proguard-rules.pro; if a plugin breaks
            // only in release, add a keep rule there instead of turning minification off.
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
        }
    }
}

flutter {
    source = "../.."
}

dependencies {
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
}
