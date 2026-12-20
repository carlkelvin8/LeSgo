import com.android.build.api.variant.LibraryAndroidComponentsExtension
import com.android.build.gradle.LibraryExtension

// Old plugins compile against an SDK that is too old for current AndroidX resources
// (flutter_bluetooth_serial 0.4.0 ships compileSdkVersion 30 → "android:attr/lStar not found"
// in release builds). Raise them, never lower a plugin that already needs a newer SDK.
val minPluginCompileSdk = 34

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

gradle.beforeProject {
    val subproject = this
    pluginManager.withPlugin("com.android.library") {
        // finalizeDsl runs after the plugin's own build script, so its compileSdkVersion
        // can no longer overwrite this (setting it here directly ran too early).
        extensions.configure<LibraryAndroidComponentsExtension>("androidComponents") {
            finalizeDsl { android ->
                if ((android.compileSdk ?: 0) < minPluginCompileSdk) {
                    android.compileSdk = minPluginCompileSdk
                }
            }
        }
        extensions.configure<LibraryExtension>("android") {
            // Old plugins (e.g. flutter_bluetooth_serial 0.4.0) only declare their
            // package in AndroidManifest.xml; AGP 8+ requires a namespace.
            if (namespace == null) {
                val manifest = subproject.file("src/main/AndroidManifest.xml")
                if (manifest.exists()) {
                    Regex("""package\s*=\s*"([^"]+)"""")
                        .find(manifest.readText())
                        ?.let { namespace = it.groupValues[1] }
                }
            }
        }
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
