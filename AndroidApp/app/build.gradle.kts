import java.net.URI

plugins {
    alias(libs.plugins.android.application)
    alias(libs.plugins.kotlin.android)
    alias(libs.plugins.kotlin.compose)
    alias(libs.plugins.kotlin.serialization)
    alias(libs.plugins.google.services)
}

val testSupabaseUrl = providers.gradleProperty("testSupabaseUrl").orNull
val testSupabasePublishableKey = providers.gradleProperty("testSupabasePublishableKey").orNull
val normalizedTestSupabaseHost = testSupabaseUrl?.let {
    runCatching { URI(it).host?.lowercase() }.getOrNull()
}
val testBackendConfigured = !testSupabaseUrl.isNullOrBlank() &&
    !testSupabasePublishableKey.isNullOrBlank() &&
    normalizedTestSupabaseHost != "hrqhckksrunniqnzqogk.supabase.co"
val isolatedSupabaseUrl = testSupabaseUrl.takeIf { testBackendConfigured }
    ?: "https://test-backend-not-configured.invalid"
val isolatedSupabaseKey = testSupabasePublishableKey.takeIf { testBackendConfigured }
    ?: "test-backend-not-configured"
fun buildConfigString(value: String) = "\"${value.replace("\\", "\\\\").replace("\"", "\\\"")}\""

android {
    namespace = "it.zgimpianti.dipendenti"
    compileSdk = 36
    sourceSets.getByName("main").java.srcDir("../../AndroidShared/src/main/java")

    defaultConfig {
        applicationId = "it.zgimpianti.dipendenti"
        minSdk = 26
        targetSdk = 35
        versionCode = 26
        versionName = "1.6.18"
        manifestPlaceholders["appLabel"] = "ZG Dipendenti"
        testInstrumentationRunner = "androidx.test.runner.AndroidJUnitRunner"
        buildConfigField("String", "SUPABASE_URL", "\"https://hrqhckksrunniqnzqogk.supabase.co\"")
        buildConfigField("String", "SUPABASE_PUBLISHABLE_KEY", "\"sb_publishable_5ELJc_IthD1LTrZ9P9v1NA_CpA5G-4j\"")
        buildConfigField("boolean", "IS_ISOLATED_BUILD", "false")
        buildConfigField("boolean", "IS_ISOLATED_BACKEND_CONFIGURED", "false")
        buildConfigField("boolean", "ATTENDANCE_DIAGNOSTICS", providers.gradleProperty("attendanceDiagnostics").orNull.toBoolean().toString())
    }

    buildFeatures {
        compose = true
        buildConfig = true
    }

    buildTypes {
        create("isolated") {
            initWith(getByName("debug"))
            applicationIdSuffix = ".test"
            versionNameSuffix = "-test"
            manifestPlaceholders["appLabel"] = "ZG Dipendenti Test"
            buildConfigField(
                "String",
                "SUPABASE_URL",
                buildConfigString(isolatedSupabaseUrl)
            )
            buildConfigField(
                "String",
                "SUPABASE_PUBLISHABLE_KEY",
                buildConfigString(isolatedSupabaseKey)
            )
            buildConfigField("boolean", "IS_ISOLATED_BUILD", "true")
            buildConfigField("boolean", "IS_ISOLATED_BACKEND_CONFIGURED", testBackendConfigured.toString())
        }
    }

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    kotlin {
        compilerOptions {
            jvmTarget.set(org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17)
        }
    }
}

tasks.configureEach {
    if (name == "processIsolatedGoogleServices") enabled = false
}

tasks.withType<org.jetbrains.kotlin.gradle.tasks.KotlinCompile>().configureEach {
    exclude("**/* 2.kt")
}

dependencies {
    implementation(platform(libs.androidx.compose.bom))
    implementation(libs.androidx.activity.compose)
    implementation(libs.androidx.compose.ui)
    implementation(libs.androidx.compose.ui.tooling.preview)
    implementation(libs.androidx.compose.material3)
    implementation(libs.androidx.compose.material.icons)
    implementation(libs.androidx.lifecycle.runtime.compose)
    implementation(libs.androidx.lifecycle.viewmodel.compose)
    implementation(libs.coil.compose)
    implementation(libs.poi)

    implementation(platform(libs.supabase.bom))
    implementation(libs.supabase.auth)
    implementation(libs.supabase.postgrest)
    implementation(libs.supabase.storage)
    implementation(libs.ktor.client.android)
    implementation(libs.kotlinx.serialization.json)
    implementation(libs.play.services.code.scanner)
    implementation(libs.play.services.location)
    implementation(platform(libs.firebase.bom))
    implementation(libs.firebase.messaging)
    implementation(libs.androidx.work)
    implementation(libs.coroutines.play.services)

    debugImplementation(libs.androidx.compose.ui.tooling)
    debugImplementation(libs.androidx.compose.ui.test.manifest)
    testImplementation(libs.junit)
    androidTestImplementation(platform(libs.androidx.compose.bom))
    androidTestImplementation(libs.androidx.compose.ui.test.junit4)
    androidTestImplementation(libs.androidx.test.runner)
}