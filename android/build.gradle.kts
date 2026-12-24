// Dependency repositories live in settings.gradle.kts
// (dependencyResolutionManagement), per the Flutter 3.50 / AGP 9
// template: Gradle 9.5 + AGP 9.3.1 reject project-level
// `repositories {}` ("Build was configured to prefer settings
// repositories over project repositories but repository 'Google' was
// added by build file ..."). Do not re-add an allprojects
// repositories block here.
//
// The buildscript block below is separate from dependency resolution
// and stays: plugin subprojects (e.g. flutter_inappwebview) resolve
// their buildscript classpath (their own AGP pin) from their own
// build.gradle's google()/mavenCentral(), which 403s on direct
// connections from China. Aliyun mirrors are opt-in via the
// `useCnMirror` Gradle property (e.g. `useCnMirror=true` in
// ~/.gradle/gradle.properties); CI and other builds resolve from
// google()/mavenCentral() directly. The same opt-in mirrors are
// declared for dependency resolution in settings.gradle.kts.
val useCnMirror: Boolean =
    (findProperty("useCnMirror") as String?)?.toBoolean() == true

fun RepositoryHandler.addCnMirrors() {
    if (!useCnMirror) return
    maven { url = uri("https://maven.aliyun.com/repository/google") }
    maven { url = uri("https://maven.aliyun.com/repository/central") }
    maven { url = uri("https://maven.aliyun.com/repository/gradle-plugin") }
    maven { url = uri("https://maven.aliyun.com/repository/public") }
}

allprojects {
    buildscript {
        repositories {
            addCnMirrors()
            google()
            mavenCentral()
        }
    }
}

val newBuildDir: Directory = rootProject.layout.buildDirectory.dir("../../build").get()
rootProject.layout.buildDirectory.value(newBuildDir)

subprojects {
    val newSubprojectBuildDir: Directory = newBuildDir.dir(project.name)
    project.layout.buildDirectory.value(newSubprojectBuildDir)
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
