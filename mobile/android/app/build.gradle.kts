import java.util.Properties

plugins {
    id("com.android.application")
    id("dev.flutter.flutter-gradle-plugin")
}

// Release signing comes from android/key.properties (never committed; CI
// writes it from secrets). Without it, release builds fall back to the debug
// key so a fresh clone still builds.
val keystoreProperties = Properties().apply {
    val file = rootProject.file("key.properties")
    if (file.exists()) file.inputStream().use { load(it) }
}

val gitCommitPattern = Regex("^[0-9a-fA-F]{40}([0-9a-fA-F]{24})?$")
val gitCommitHash = runCatching {
    providers.exec {
        workingDir(rootProject.projectDir)
        commandLine("git", "rev-parse", "--verify", "HEAD")
    }.standardOutput.asText.get().trim()
}.getOrNull()?.takeIf(gitCommitPattern::matches)
    ?: providers.environmentVariable("GITHUB_SHA").orNull
        ?.takeIf(gitCommitPattern::matches).orEmpty()

android {
    namespace = "com.osmium.osmium_mobile"
    compileSdk = 36
    ndkVersion = "28.2.13676358"

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    buildFeatures {
        buildConfig = true
    }

    defaultConfig {
        applicationId = "com.osmium.osmium_mobile"
        minSdk = 26
        targetSdk = 36
        versionCode = flutter.versionCode
        versionName = if (Regex("^\\d+\\.\\d+\\.\\d+$").matches(flutter.versionName)) {
            "${flutter.versionName}.0"
        } else {
            flutter.versionName
        }
        buildConfigField("String", "GIT_COMMIT_HASH", "\"$gitCommitHash\"")

        // Flutter assigns ABI filters to each split when --split-per-abi is set.
        if (providers.gradleProperty("split-per-abi").orNull != "true") {
            ndk {
                abiFilters += listOf("arm64-v8a", "x86_64")
            }
        }

        externalNativeBuild {
            cmake {
                cppFlags += listOf("-std=c++20", "-O2", "-fexceptions", "-frtti")
                arguments += listOf(
                    "-DANDROID_STL=c++_shared",
                    "-DANDROID_WEAK_API_DEFS=ON",
                    "-DENABLE_TESTING=OFF",
                    "-DENABLE_PROGRAMS=OFF",
                    "-DOPUS_BUILD_TESTING=OFF",
                    "-DOPUS_BUILD_PROGRAMS=OFF",
                    "-DOPUS_BUILD_SHARED_LIBRARY=OFF",
                    "-DOPUS_INSTALL_PKG_CONFIG_MODULE=OFF",
                    "-DOPUS_INSTALL_CMAKE_CONFIG_MODULE=OFF"
                )
            }
        }
    }

    externalNativeBuild {
        cmake {
            path = file("src/main/cpp/CMakeLists.txt")
            version = "3.22.1"
        }
    }

    signingConfigs {
        if (keystoreProperties.containsKey("storeFile")) {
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
            signingConfig = signingConfigs.findByName("release")
                ?: signingConfigs.getByName("debug")
            isMinifyEnabled = true
            isShrinkResources = true
            val optimizedRules = getDefaultProguardFile("proguard-android-optimize.txt")
            val appRules = file("proguard-rules.pro")
            if (optimizedRules !in proguardFiles) proguardFile(optimizedRules)
            if (appRules !in proguardFiles) proguardFile(appRules)
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}
