allprojects {
    repositories {
        google()
        mavenCentral()
    }
}

val newBuildDir: Directory =
    rootProject.layout.buildDirectory
        .dir("../../build")
        .get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)

    // Older pub plugins (e.g. `health` 12.2.1) hardcode `compileSdk 34` while
    // pulling AndroidX AARs that require `compileSdk >= 35` under AGP 9.
    // Raise any library subproject below 36 via `finalizeDsl` after its own
    // `android {}` block runs.
    plugins.withId("com.android.library") {
        extensions.configure(
            com.android.build.api.variant.LibraryAndroidComponentsExtension::class.java
        ) {
            finalizeDsl { ext ->
                if ((ext.compileSdk ?: 0) < 36) {
                    ext.compileSdk = 36
                }
                ext.lint.checkReleaseBuilds = false
            }
        }
    }
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
