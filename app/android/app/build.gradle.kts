plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

android {
    namespace = "com.danielbill.pi_flash_app"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        minSdk = flutter.minSdkVersion
        // 必须钉 28：targetSdk>=29 的 APP 跑在 untrusted_app 域，SELinux 禁 exec app 数据目录下的文件
        // （avc: denied execute_no_trans tcontext=app_data_file），files/runtime/usr/bin/node 起不来（DSH Go 同做法）。
        // 代价：Android 13+ 的通知权限弹窗由系统在 startForeground 时自动弹，无法用代码关掉。
        targetSdk = 28
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    // 环境/架构分流（flutter build apk --flavor dev|prod）：
    //   dev  = 测试：applicationId 加 .dev 后缀（可与正式版同装），x86_64 libflutter 跑模拟器，
    //          runtime.bin 仍是 aarch64，靠系统 ARM 转译执行
    //   prod = 发布：arm64 真机原生，正式 applicationId
    flavorDimensions += "env"
    productFlavors {
        create("dev") {
            dimension = "env"
            applicationIdSuffix = ".dev"
            versionNameSuffix = "-dev"
            ndk { abiFilters += listOf("x86_64") }
        }
        create("prod") {
            dimension = "env"
            ndk { abiFilters += listOf("arm64-v8a") }
        }
    }

    // Flutter 引擎 .so 要落地可执行（不走 ReLinker 转译）→ legacy 打包（DSH Go 同做法）；
    // runtime.bin 本身已是 gzip tar，APK 内必须 STORED（首启直接流式解 tar，省一层无意义解压 + 内存）
    packagingOptions { jniLibs { useLegacyPackaging = true } }
    // runtime.bin 本身已是 gzip tar，APK 内必须 STORED（首启直接流式解 tar，省一层无意义解压 + 内存）
    androidResources { noCompress += listOf("bin") }

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
