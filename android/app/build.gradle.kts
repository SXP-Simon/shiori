import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.util.Properties
import java.util.zip.ZipFile

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")

if (keystorePropertiesFile.exists()) {
    keystorePropertiesFile.inputStream().use { keystoreProperties.load(it) }
}

val releaseStoreFilePath =
    keystoreProperties.getProperty("storeFile") ?: System.getenv("ANDROID_KEYSTORE_PATH")
val releaseStorePassword =
    keystoreProperties.getProperty("storePassword") ?: System.getenv("ANDROID_KEYSTORE_PASSWORD")
val releaseKeyAlias =
    keystoreProperties.getProperty("keyAlias") ?: System.getenv("ANDROID_KEY_ALIAS")
val releaseKeyPassword =
    keystoreProperties.getProperty("keyPassword") ?: System.getenv("ANDROID_KEY_PASSWORD")

val hasReleaseSigning =
    !releaseStoreFilePath.isNullOrBlank() &&
        !releaseStorePassword.isNullOrBlank() &&
        !releaseKeyAlias.isNullOrBlank() &&
        !releaseKeyPassword.isNullOrBlank() &&
        rootProject.file(releaseStoreFilePath).exists()

android {
    namespace = "io.shiori.nouveau.shiori"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        applicationId = "io.shiori.nouveau.shiori"
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        versionCode = flutter.versionCode
        versionName = flutter.versionName
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = rootProject.file(releaseStoreFilePath!!)
                storePassword = releaseStorePassword
                keyAlias = releaseKeyAlias
                keyPassword = releaseKeyPassword
            }
        }
    }

    buildTypes {
        release {
            signingConfig =
                if (hasReleaseSigning) {
                    signingConfigs.getByName("release")
                } else {
                    // Fallback for local contributors without the private keystore.
                    signingConfigs.getByName("debug")
                }
        }
    }
}

androidComponents {
    onVariants(selector().withBuildType("release")) { variant ->
        // GitHub distributes standalone APKs. Flutter normally offsets each
        // split by up to 4000, making a later universal APK a downgrade.
        // Reserve the last four digits for Flutter's architecture offsets.
        val releaseCode = Math.multiplyExact(flutter.versionCode, 10_000)
        variant.outputs.forEach { it.versionCode.set(releaseCode) }

        // A universal APK carries all three engines. Android extracts only
        // the device ABI on install. Keep per-ABI APKs directly mappable:
        // compressing those would make the installed application larger.
        val split = providers.gradleProperty("split-per-abi").orNull.toBoolean()
        val targets = providers.gradleProperty("target-platform").orNull?.split(',')
        if (!split && targets != null && targets.size >= 3) {
            variant.packaging.jniLibs.useLegacyPackaging
                .set(true)
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

dependencies {
    testImplementation("junit:junit:4.13.2")
}

flutter {
    source = "../.."
}

// Do this in the staging tasks, before AGP aligns and signs the APK. Never
// change the Flutter SDK, the pub cache or the input files of another task.
abstract class ReleaseTools
    @Inject
    constructor(
        val workers: WorkerExecutor,
        val processes: ExecOperations,
    )

val releaseTools = objects.newInstance<ReleaseTools>()
val toolDir = rootProject.file("../tool/android")
val filterAssets = toolDir.resolve("filter_assets.dart")
val packLibraries = toolDir.resolve("pack_libraries.dart")
val flutterRoot =
    Properties()
        .apply {
            rootProject.file("local.properties").inputStream().use { load(it) }
        }.getProperty("flutter.sdk")
val executableSuffix = if (File.separatorChar == '\\') ".exe" else ""
val dart = File(flutterRoot, "bin/cache/dart-sdk/bin/dart$executableSuffix")
val toolsVersion = android.buildToolsVersion
val zipalign =
    androidComponents.sdkComponents.sdkDirectory.map {
        it.file("build-tools/$toolsVersion/zipalign$executableSuffix")
    }
val patchedMpv =
    listOf(
        "arm" to "shioriArmMpv",
        "arm64" to "shioriArm64Mpv",
        "x64" to "shioriX64Mpv",
    ).mapNotNull { (target, key) ->
        providers.gradleProperty(key).orNull?.let { target to file(it) }
    }
val supportsPackedRelocations = (android.defaultConfig.minSdk ?: 1) >= 23

tasks.withType<Copy>().configureEach {
    if (name == "copyFlutterAssetsRelease") {
        inputs.file(filterAssets)
        inputs.file(zipalign)
        doLast {
            val assets = destinationDir.resolve("flutter_assets")
            releaseTools.processes.exec {
                commandLine(
                    dart,
                    filterAssets,
                    assets,
                    "--omit-display-italic",
                    "--zipalign",
                    zipalign.get().asFile,
                )
            }
        }
    }
}

tasks.configureEach {
    if (name == "stripReleaseDebugSymbols" && supportsPackedRelocations) {
        inputs.file(packLibraries)
        patchedMpv.forEach { (target, library) -> inputs.file(library).withPropertyName("mpv-$target") }
        doLast {
            releaseTools.workers.await()
            val libraries =
                outputs.files.asFileTree.matching {
                    include("**/arm64-v8a/libech_http.so")
                    if (patchedMpv.any { it.first == "arm" }) include("**/armeabi-v7a/libmpv.so")
                    for (abi in listOf("arm64-v8a", "x86_64")) {
                        include(
                            "**/$abi/libflutter.so",
                            "**/$abi/libmpv.so",
                            "**/$abi/libmediakitandroidhelper.so",
                        )
                    }
                }
            releaseTools.processes.exec {
                commandLine(dart, packLibraries)
                patchedMpv.forEach { (target, library) ->
                    args("--mpv-$target=${library.absolutePath}")
                }
                args(libraries.files)
            }
        }
    }

    // Each compressed asset is a one-entry ZIP. Zopfli produces ordinary
    // Deflate streams, so the runtime and installed asset layout stay the same.
    if (name == "compressReleaseAssets") {
        inputs.file(zipalign)
        doLast {
            releaseTools.workers.await()
            val assets =
                outputs.files.asFileTree.matching {
                    include("**/flutter_assets/**/*.jar")
                }
            for (asset in assets) {
                val optimized = temporaryDir.resolve(asset.name)
                releaseTools.processes.exec {
                    commandLine(zipalign.get().asFile, "-f", "-z", "4", asset, optimized)
                }
                if (optimized.length() >= asset.length()) continue
                ZipFile(asset).use { before ->
                    ZipFile(optimized).use { after ->
                        val a = before.entries().toList().single()
                        val b = after.entries().toList().single()
                        check(a.name == b.name && a.method == b.method && a.size == b.size)
                        val original = before.getInputStream(a).use { it.readBytes() }
                        val result = after.getInputStream(b).use { it.readBytes() }
                        check(original.contentEquals(result)) { "Recompression changed ${a.name}" }
                    }
                }
                Files.move(optimized.toPath(), asset.toPath(), StandardCopyOption.REPLACE_EXISTING)
            }
        }
    }
}
