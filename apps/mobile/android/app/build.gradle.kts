import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keyProperties = Properties()
val keyPropertiesFile = rootProject.file("key.properties")
if (keyPropertiesFile.exists()) {
    FileInputStream(keyPropertiesFile).use { keyProperties.load(it) }
}

val keyPropertiesStoreFile = keyProperties.getProperty("storeFile")
val keyPropertiesStorePassword = keyProperties.getProperty("storePassword")
val keyPropertiesKeyAlias = keyProperties.getProperty("keyAlias")
val keyPropertiesKeyPassword = keyProperties.getProperty("keyPassword")
val keyPropertiesSigningValid = keyPropertiesFile.exists() &&
    !keyPropertiesStoreFile.isNullOrBlank() &&
    !keyPropertiesStorePassword.isNullOrBlank() &&
    !keyPropertiesKeyAlias.isNullOrBlank() &&
    !keyPropertiesKeyPassword.isNullOrBlank() &&
    file(keyPropertiesStoreFile).exists() &&
    file(keyPropertiesStoreFile).length() > 0L

// CI (P10-T1) injects the same values as environment variables instead of
// writing key.properties inside the checkout. Only accept them on GitHub
// Actions so a local release build always requires key.properties.
val ciStoreFile = System.getenv("BRICK_KEYSTORE_PATH")
val ciStorePassword = System.getenv("BRICK_KEYSTORE_PASSWORD")
val ciKeyAlias = System.getenv("BRICK_KEY_ALIAS")
val ciKeyPassword = System.getenv("BRICK_KEY_PASSWORD")
val ciSigningValid = System.getenv("GITHUB_ACTIONS") == "true" &&
    !ciStoreFile.isNullOrBlank() &&
    !ciStorePassword.isNullOrBlank() &&
    !ciKeyAlias.isNullOrBlank() &&
    !ciKeyPassword.isNullOrBlank() &&
    file(ciStoreFile).exists() && file(ciStoreFile).length() > 0L

val useKeyPropertiesSigning = keyPropertiesSigningValid
val hasReleaseSigning = useKeyPropertiesSigning || ciSigningValid
val releaseStoreFile = if (useKeyPropertiesSigning) keyPropertiesStoreFile else ciStoreFile
val releaseStorePassword =
    if (useKeyPropertiesSigning) keyPropertiesStorePassword else ciStorePassword
val releaseKeyAlias = if (useKeyPropertiesSigning) keyPropertiesKeyAlias else ciKeyAlias
val releaseKeyPassword =
    if (useKeyPropertiesSigning) keyPropertiesKeyPassword else ciKeyPassword

val releaseRequested = project.gradle.startParameter.taskNames.any { task ->
    val name = task.substringAfterLast(':')
    name.contains("release", ignoreCase = true) ||
        name == "assemble" ||
        name == "bundle" ||
        name == "build"
}

if (releaseRequested && !hasReleaseSigning) {
    throw GradleException(
        "Release signing is not configured. Create apps/mobile/android/key.properties " +
            "with storeFile, storePassword, keyAlias and keyPassword, and make sure " +
            "the keystore file exists. Debug builds do not require it. " +
            "Release builds never fall back to the debug signing key."
    )
}

android {
    namespace = "dev.brickvpn.mobile"
    compileSdk = 37
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.brickvpn.mobile"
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

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = file(releaseStoreFile!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
                enableV1Signing = false
                enableV2Signing = true
                enableV3Signing = true
            }
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(
                getDefaultProguardFile("proguard-android-optimize.txt"),
                "proguard-rules.pro",
            )
            if (hasReleaseSigning) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    implementation(files("../../../../packages/vpn_engine_android/android/libs/libbox.aar"))
}

flutter {
    source = "../.."
}
