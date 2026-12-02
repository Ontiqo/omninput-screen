// This Source Code Form is subject to the terms of the Mozilla Public License, v. 2.0.
// If a copy of the MPL was not distributed with this file, You can obtain one at https://mozilla.org/MPL/2.0/.

import java.util.Properties

plugins {
    id("com.android.application")
    id("org.jetbrains.kotlin.android")
}

// Release signing: the upload key named in android/signing.properties (never in the repository: storeFile,
// storePassword, keyAlias, keyPassword), or the same as OMNINPUT_SCREEN_* environment variables (CI). Without
// either, release builds are left unsigned.
val signing = Properties().apply {
    val f = rootProject.file("signing.properties")
    if (f.exists()) f.inputStream().use { load(it) }
}
fun signingValue(key: String, env: String): String? = signing.getProperty(key) ?: System.getenv(env)

android {
    namespace = "app.omninput.screen"
    compileSdk = 36

    defaultConfig {
        applicationId = "app.omninput.screen"
        // Android 7: every Android TV and Google TV device still in use, and Fire TV.
        minSdk = 24
        targetSdk = 36
        versionCode = 100
        versionName = "1.0.0"
        ndk { abiFilters += listOf("arm64-v8a", "armeabi-v7a", "x86_64") }
    }

    signingConfigs {
        create("release") {
            signingValue("storeFile", "OMNINPUT_SCREEN_STORE_FILE")?.let { storeFile = file(it) }
            storePassword = signingValue("storePassword", "OMNINPUT_SCREEN_STORE_PASSWORD")
            keyAlias = signingValue("keyAlias", "OMNINPUT_SCREEN_KEY_ALIAS")
            keyPassword = signingValue("keyPassword", "OMNINPUT_SCREEN_KEY_PASSWORD")
        }
    }

    buildTypes {
        release {
            isMinifyEnabled = true
            isShrinkResources = true
            proguardFiles(getDefaultProguardFile("proguard-android-optimize.txt"), "proguard-rules.pro")
            if (signingValue("storeFile", "OMNINPUT_SCREEN_STORE_FILE") != null) {
                signingConfig = signingConfigs.getByName("release")
            }
        }
    }
    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }
    kotlinOptions {
        jvmTarget = "17"
    }
}

dependencies {
    // The playout's tests (src/test): plain JVM, no device.
    testImplementation("junit:junit:4.13.2")
}
