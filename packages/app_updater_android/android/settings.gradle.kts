// Phase U1 — standalone Gradle project for the updater plugin module.
//
// Same AGP 9.1.0 recipe as packages/vpn_engine_android/android: AGP 9 does not
// publish a plugin-marker artifact for com.android.library, so the plugin id
// is mapped onto AGP's real coordinates. When the plugin is consumed by
// apps/mobile, Flutter's plugin loader supplies the build wiring and the
// consuming app's settings file takes precedence.
pluginManagement {
    repositories {
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
        google {
            content {
                includeGroupByRegex("com\\.android.*")
                includeGroupByRegex("com\\.google.*")
                includeGroupByRegex("androidx.*")
            }
        }
        mavenCentral()
        gradlePluginPortal()
    }
    resolutionStrategy {
        eachPlugin {
            if (requested.id.id == "com.android.library") {
                val version = requested.version ?: "9.1.0"
                useModule("com.android.tools.build:gradle:$version")
            }
        }
    }
}

dependencyResolutionManagement {
    repositoriesMode.set(RepositoriesMode.PREFER_SETTINGS)
    repositories {
        maven { url = uri("https://storage.googleapis.com/download.flutter.io") }
        google()
        mavenCentral()
    }
}

rootProject.name = "app_updater_android"
