import com.android.build.api.variant.LibraryAndroidComponentsExtension
import org.jetbrains.kotlin.gradle.dsl.JvmTarget
import org.jetbrains.kotlin.gradle.tasks.KotlinJvmCompile

plugins {
    id("com.android.application") apply false
    id("org.jetbrains.kotlin.android") apply false
}

allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val sharedBuildDir: Directory = rootProject.layout.projectDirectory.dir("../build")
rootProject.layout.buildDirectory.value(sharedBuildDir)

subprojects {
    val rootDrive = rootProject.projectDir.toPath().root?.toString()
    val projectDrive = project.projectDir.toPath().root?.toString()
    val buildDir =
        if (
            rootDrive != null &&
            projectDrive != null &&
            rootDrive.equals(projectDrive, ignoreCase = true)
        ) {
            sharedBuildDir.dir(project.name)
        } else {
            project.layout.projectDirectory.dir("build")
        }
    project.layout.buildDirectory.value(buildDir)
}
// home_widget 0.9.0 targets JVM 8, but its WorkManager inline API needs JVM 11.
// Keep this override local to the dependency; remove it when upstream aligns the targets.
subprojects {
    if (name == "home_widget") {
        pluginManager.withPlugin("com.android.library") {
            extensions.configure<LibraryAndroidComponentsExtension> {
                finalizeDsl { library ->
                    library.compileOptions.sourceCompatibility = JavaVersion.VERSION_11
                    library.compileOptions.targetCompatibility = JavaVersion.VERSION_11
                }
            }
        }

        tasks.withType<KotlinJvmCompile>().configureEach {
            compilerOptions.jvmTarget.set(JvmTarget.JVM_11)
        }
    }
}

subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
