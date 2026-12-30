// Phase U1 — Flutter Android platform plugin library module.
//
// Mirrors the proven AGP 9.1.0 recipe in packages/vpn_engine_android/android:
// AGP 9 publishes no plugin-marker artifact for com.android.library, so
// settings.gradle.kts maps the plugin id onto AGP's real coordinates.
//
// Kotlin: AGP 9.x provides built-in Kotlin, so org.jetbrains.kotlin.android is
// deliberately NOT applied. AGP 9 already includes src/main/kotlin and
// src/test/kotlin by default, so no deprecated sourceSets/srcDirs override is
// needed.
buildscript {
    repositories {
        google()
        mavenCentral()
    }
    dependencies {
        classpath("com.android.tools.build:gradle:9.1.0")
    }
}

plugins {
    id("com.android.library")
}

group = "dev.brickvpn.app_updater_android"
version = "1.0-SNAPSHOT"

android {
    namespace = "dev.brickvpn.updater"
    compileSdk = 37

    defaultConfig {
        minSdk = 24
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        consumerProguardFiles("proguard-rules.pro")
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    testOptions {
        unitTests {
            isIncludeAndroidResources = true
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

// runner 1.3.0 transitively requests the ancient annotation 1.0.0 jar; align
// only the androidTest configurations with the 1.8.1 module already used
// across the Android workspace.
configurations.configureEach {
    if (name.contains("AndroidTest", ignoreCase = true)) {
        resolutionStrategy {
            force("androidx.annotation:annotation:1.8.1")
        }
    }
}

dependencies {
    implementation("org.jetbrains.kotlinx:kotlinx-coroutines-core:1.8.1")

    // Flutter embedding is compileOnly (never implementation) so the plugin
    // compiles and unit-tests standalone without forcing a Flutter runtime
    // onto a native consumer. Pinned to Flutter 3.47.4's engine revision.
    compileOnly("io.flutter:flutter_embedding_debug:1.0.0-06a2e2a110089dff50fe635cffd2a61e1b24fbcd")

    // Host-JVM unit tests — JUnit 4 deliberately (AGP 9 + JUnit 5 can discover
    // zero tests and still report BUILD SUCCESSFUL).
    testImplementation("junit:junit:4.13.2")
    testImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.8.1")
    testImplementation("io.flutter:flutter_embedding_debug:1.0.0-06a2e2a110089dff50fe635cffd2a61e1b24fbcd")

    // Instrumented tests verify the real Android PackageManager/archive paths
    // on a device (the API 29 test device exercises the pre-API-31 flow).
    // Versions are pinned to artifacts already present in the workspace
    // Gradle cache (runner 1.3.0 + monitor 1.3.0); plain JUnit 4 tests avoid
    // needing androidx.test.ext:junit.
    androidTestImplementation("androidx.test:runner:1.3.0")
    androidTestImplementation("androidx.test:monitor:1.3.0")
    androidTestImplementation("junit:junit:4.13.2")
    androidTestImplementation("org.jetbrains.kotlinx:kotlinx-coroutines-test:1.8.1")
}
