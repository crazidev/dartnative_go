import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    id("kotlin-android")
    // The DartNative Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("com.dartnative.gradle-plugin")
}

// Disable icon tree-shaking: interpreted guest code constructs IconData at runtime.
project.ext.set("tree-shake-icons", "false")

// Release signing credentials are loaded from `android/key.properties` when
// present (generated from GitHub Secrets on CI, or created locally and ignored
// by git). When absent, release builds fall back to the debug keystore so
// local `dn run --release` and fork PR builds still work.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseKeystore = keystorePropertiesFile.exists()
if (hasReleaseKeystore) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

android {
    namespace = "com.example.dartnative_go"
    compileSdk = dartnative.compileSdkVersion
    ndkVersion = dartnative.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
        isCoreLibraryDesugaringEnabled = true
    }

    kotlinOptions {
        jvmTarget = JavaVersion.VERSION_17.toString()
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "com.beatcodestudio.dngo"
        // You can update the following values to match your application needs.
        minSdk = 26
        targetSdk = dartnative.targetSdkVersion
        versionCode = dartnative.versionCode
        versionName = dartnative.versionName
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
        }
    }

    signingConfigs {
        if (hasReleaseKeystore) {
            create("release") {
                val storePath = requireNotNull(
                    keystoreProperties.getProperty("storeFile")?.takeIf { it.isNotBlank() },
                ) {
                    "Missing 'storeFile' in ${keystorePropertiesFile.path}"
                }
                val resolvedStore = file(storePath).let { candidate ->
                    if (candidate.isAbsolute || candidate.exists()) {
                        candidate
                    } else {
                        rootProject.file(storePath)
                    }
                }
                require(resolvedStore.exists()) {
                    "Keystore file not found: ${resolvedStore.path} " +
                        "(from storeFile=$storePath in ${keystorePropertiesFile.path})"
                }
                storeFile = resolvedStore
                storePassword = requireNotNull(
                    keystoreProperties.getProperty("storePassword")?.takeIf { it.isNotBlank() },
                ) {
                    "Missing 'storePassword' in ${keystorePropertiesFile.path}"
                }
                keyAlias = requireNotNull(
                    keystoreProperties.getProperty("keyAlias")?.takeIf { it.isNotBlank() },
                ) {
                    "Missing 'keyAlias' in ${keystorePropertiesFile.path}"
                }
                keyPassword = requireNotNull(
                    keystoreProperties.getProperty("keyPassword")?.takeIf { it.isNotBlank() },
                ) {
                    "Missing 'keyPassword' in ${keystorePropertiesFile.path}"
                }
            }
        }
    }

    buildTypes {
        release {
            signingConfig = if (hasReleaseKeystore) {
                signingConfigs.getByName("release")
            } else {
                // Fall back to the debug key when android/key.properties is
                // absent, so local `dn run --release` and unsigned PR builds work.
                signingConfigs.getByName("debug")
            }
        }
    }
}

dartnative {
    source = "../.."
}

dependencies {
    // dartnative MainActivity extends DartNativeActivity (AppCompat-based);
    // com.dartnative.* classes come transitively from the dartnative_android
    // dependency via the plugin auto-inclusion.
    coreLibraryDesugaring("com.android.tools:desugar_jdk_libs:2.1.4")
    implementation("androidx.appcompat:appcompat:1.6.1")
    implementation("androidx.core:core-ktx:1.12.0")
}
