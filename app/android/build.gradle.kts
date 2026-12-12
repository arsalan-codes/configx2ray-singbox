allprojects {
    repositories {
        google()
        mavenCentral()
        // flutter_sing_box pulls libbox (the sing-box Android core) from JitPack.
        maven("https://jitpack.io")
    }
    // The plugin requests a floating range [2.4.3, 2.5), which stops resolving
    // when Maven metadata cannot be refreshed. Pin the exact version we already
    // test with; the app declares the same version on its own compile classpath.
    configurations.all {
        resolutionStrategy.force("com.tencent:mmkv:2.4.3")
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
}
subprojects {
    project.evaluationDependsOn(":app")
}

tasks.register<Delete>("clean") {
    delete(rootProject.layout.buildDirectory)
}
