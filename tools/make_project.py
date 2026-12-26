#!/usr/bin/env python3
"""Writes SolarLenz.xcodeproj. Source folders are synchronized groups, so new files need no edits here.

Run from the repository root only when build settings or targets change: python3 tools/make_project.py
"""
import hashlib, pathlib

def uid(name): return hashlib.md5(name.encode()).hexdigest()[:24].upper()

TEAM = "A7Z9N924HY"
BUNDLE = "edu.psu.djr6005.-D-SolarSystem"  # kept from the first SolarLenz so it updates in place
DEPLOY = "26.0"

project_common = {
    "ALWAYS_SEARCH_USER_PATHS": "NO", "CLANG_ENABLE_MODULES": "YES", "CLANG_ENABLE_OBJC_ARC": "YES",
    "ENABLE_USER_SCRIPT_SANDBOXING": "YES", "GCC_NO_COMMON_BLOCKS": "YES",
    "IPHONEOS_DEPLOYMENT_TARGET": DEPLOY, "SDKROOT": "iphoneos", "SWIFT_VERSION": "5.0",
    "LOCALIZATION_PREFERS_STRING_CATALOGS": "YES", "DEVELOPMENT_TEAM": TEAM,
}
project_cfg = {
    "Debug": {**project_common, "ONLY_ACTIVE_ARCH": "YES", "ENABLE_TESTABILITY": "YES", "DEBUG_INFORMATION_FORMAT": "dwarf",
              "GCC_OPTIMIZATION_LEVEL": "0", "SWIFT_OPTIMIZATION_LEVEL": "-Onone", "SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG"},
    "Release": {**project_common, "DEBUG_INFORMATION_FORMAT": "dwarf-with-dsym", "SWIFT_COMPILATION_MODE": "wholemodule",
                "VALIDATE_PRODUCT": "YES"},
}
orient = "UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight"
app = {
    "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon", "ASSETCATALOG_COMPILER_GLOBAL_ACCENT_COLOR_NAME": "AccentColor",
    "CODE_SIGN_STYLE": "Automatic", "CURRENT_PROJECT_VERSION": "1", "MARKETING_VERSION": "2.0",
    "GENERATE_INFOPLIST_FILE": "YES", "INFOPLIST_FILE": "SolarLenz-Info.plist",
    "INFOPLIST_KEY_CFBundleDisplayName": "SolarLenz",
    "INFOPLIST_KEY_LSApplicationCategoryType": "public.app-category.education",
    "INFOPLIST_KEY_NSCameraUsageDescription": "SolarLenz uses the camera to place planets in your room.",
    "INFOPLIST_KEY_NSLocationWhenInUseUsageDescription": "SolarLenz uses your location to work out which stars and planets are above you. It stays on your phone.",
    "INFOPLIST_KEY_NSMicrophoneUsageDescription": "SolarLenz listens when you tap Ask, so you can ask questions out loud.",
    "INFOPLIST_KEY_NSSpeechRecognitionUsageDescription": "SolarLenz turns your question into text so it can answer.",
    "INFOPLIST_KEY_UIApplicationSceneManifest_Generation": "YES",
    "INFOPLIST_KEY_UILaunchScreen_Generation": "YES",
    "INFOPLIST_KEY_UISupportedInterfaceOrientations": orient,
    "INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad": orient + " UIInterfaceOrientationPortraitUpsideDown",
    "LD_RUNPATH_SEARCH_PATHS": ["$(inherited)", "@executable_path/Frameworks"],
    "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE, "PRODUCT_NAME": "$(TARGET_NAME)",
    "SWIFT_DEFAULT_ACTOR_ISOLATION": "MainActor", "SWIFT_APPROACHABLE_CONCURRENCY": "YES",
    "TARGETED_DEVICE_FAMILY": "1,2",
}
tests = {"CODE_SIGN_STYLE": "Automatic", "CURRENT_PROJECT_VERSION": "1", "MARKETING_VERSION": "2.0", "GENERATE_INFOPLIST_FILE": "YES",
         "PRODUCT_NAME": "$(TARGET_NAME)", "TARGETED_DEVICE_FAMILY": "1,2"}
unit = {**tests, "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE + "Tests", "BUNDLE_LOADER": "$(TEST_HOST)",
        "TEST_HOST": "$(BUILT_PRODUCTS_DIR)/SolarLenz.app/$(BUNDLE_EXECUTABLE_FOLDER_PATH)/SolarLenz"}
ui = {**tests, "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE + "UITests", "TEST_TARGET_NAME": "SolarLenz"}

objs = []
def q(v):
    if isinstance(v, list): return "(" + ", ".join(q(x) for x in v) + ")"
    if isinstance(v, dict): return "{ " + " ".join(f"{q(k)} = {q(x)};" for k, x in v.items()) + " }"
    return v if v and all(c.isalnum() or c in "._/" for c in v) else '"' + v.replace('"', '\\"') + '"'
def add(name, isa, /, **kw):
    objs.append(f"\t\t{uid(name)} = {{isa = {isa}; " + " ".join(f"{k} = {q(v)};" for k, v in kw.items()) + "};")
    return uid(name)

def cfglist(name, cfgs):
    ids = [add(f"{name}-{c}", "XCBuildConfiguration", name=c, buildSettings=s) for c, s in cfgs.items()]
    return add(f"{name}-list", "XCConfigurationList", buildConfigurations=ids, defaultConfigurationIsVisible="0",
               defaultConfigurationName="Release")

targets = [("SolarLenz", "com.apple.product-type.application", "SolarLenz.app", "wrapper.application", app),
           ("SolarLenzTests", "com.apple.product-type.bundle.unit-test", "SolarLenzTests.xctest", "wrapper.cfbundle", unit),
           ("SolarLenzUITests", "com.apple.product-type.bundle.ui-testing", "SolarLenzUITests.xctest", "wrapper.cfbundle", ui)]

folders = []
for f in ("Content", "Media", "Shaders"):
    folders.append(add("folder" + f, "PBXFileReference", lastKnownFileType="folder", path=f, sourceTree="<group>"))
    add("build" + f, "PBXBuildFile", fileRef=uid("folder" + f))
add("resGroup", "PBXGroup", children=folders, path="Resources", sourceTree="<group>")
add("info", "PBXFileReference", lastKnownFileType="text.plist.xml", path="SolarLenz-Info.plist", sourceTree="<group>")

products, tids = [], []
for name, ptype, prod, ftype, settings in targets:
    group = add("src" + name, "PBXFileSystemSynchronizedRootGroup", path=name, sourceTree="<group>")
    products.append(add("prod" + name, "PBXFileReference", explicitFileType=ftype, includeInIndex="0", path=prod,
                        sourceTree="BUILT_PRODUCTS_DIR"))
    res = [uid("build" + f) for f in ("Content", "Media", "Shaders")] if name == "SolarLenz" else []
    phases = [add(p + name, p, buildActionMask="2147483647", files=(res if "Resources" in p else []),
                  runOnlyForDeploymentPostprocessing="0")
              for p in ("PBXSourcesBuildPhase", "PBXFrameworksBuildPhase", "PBXResourcesBuildPhase")]
    deps = []
    if name != "SolarLenz":
        proxy = add("proxy" + name, "PBXContainerItemProxy", containerPortal=uid("project"), proxyType="1",
                    remoteGlobalIDString=uid("targetSolarLenz"), remoteInfo="SolarLenz")
        deps = [add("dep" + name, "PBXTargetDependency", target=uid("targetSolarLenz"), targetProxy=proxy)]
    tids.append(add("target" + name, "PBXNativeTarget", buildConfigurationList=cfglist(name, {"Debug": settings, "Release": settings}),
                    buildPhases=phases, buildRules=[], dependencies=deps, fileSystemSynchronizedGroups=[group], name=name,
                    productName=name, productReference=uid("prod" + name), productType=ptype))
add("products", "PBXGroup", children=products, name="Products", sourceTree="<group>")
add("root", "PBXGroup", children=[uid("srcSolarLenz"), uid("resGroup"), uid("srcSolarLenzTests"), uid("srcSolarLenzUITests"),
                                   uid("info"), uid("products")], sourceTree="<group>")
add("project", "PBXProject", attributes={"BuildIndependentTargetsInParallel": "1", "LastUpgradeCheck": "2600"},
    buildConfigurationList=cfglist("projectcfg", project_cfg), developmentRegion="en", hasScannedForEncodings="0",
    knownRegions=["en", "Base"], mainGroup=uid("root"), preferredProjectObjectVersion="77", productRefGroup=uid("products"),
    projectDirPath="", projectRoot="", targets=tids)

out = pathlib.Path("SolarLenz.xcodeproj")
(out / "xcshareddata/xcschemes").mkdir(parents=True, exist_ok=True)
(out / "project.pbxproj").write_text("// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {};\n\tobjectVersion = 77;\n\tobjects = {\n"
    + "\n".join(objs) + f"\n\t}};\n\trootObject = {uid('project')};\n}}\n")

def ref(name, prod):
    return (f'<BuildableReference BuildableIdentifier="primary" BlueprintIdentifier="{uid("target"+name)}" '
            f'BuildableName="{prod}" BlueprintName="{name}" ReferencedContainer="container:SolarLenz.xcodeproj"/>')
appref = ref("SolarLenz", "SolarLenz.app")
(out / "xcshareddata/xcschemes/SolarLenz.xcscheme").write_text(f'''<?xml version="1.0" encoding="UTF-8"?>
<Scheme LastUpgradeVersion="2600" version="1.7">
  <BuildAction parallelizeBuildables="YES" buildImplicitDependencies="YES"><BuildActionEntries>
    <BuildActionEntry buildForTesting="YES" buildForRunning="YES" buildForProfiling="YES" buildForArchiving="YES" buildForAnalyzing="YES">{appref}</BuildActionEntry>
  </BuildActionEntries></BuildAction>
  <TestAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" shouldUseLaunchSchemeArgsEnv="YES"><Testables>
    <TestableReference skipped="NO">{ref("SolarLenzTests", "SolarLenzTests.xctest")}</TestableReference>
    <TestableReference skipped="NO">{ref("SolarLenzUITests", "SolarLenzUITests.xctest")}</TestableReference>
  </Testables></TestAction>
  <LaunchAction buildConfiguration="Debug" selectedDebuggerIdentifier="Xcode.DebuggerFoundation.Debugger.LLDB" selectedLauncherIdentifier="Xcode.DebuggerFoundation.Launcher.LLDB" launchStyle="0" useCustomWorkingDirectory="NO" ignoresPersistentStateOnLaunch="NO" debugDocumentVersioning="YES" allowLocationSimulation="YES">
    <BuildableProductRunnable runnableDebuggingMode="0">{appref}</BuildableProductRunnable>
  </LaunchAction>
  <ProfileAction buildConfiguration="Release" shouldUseLaunchSchemeArgsEnv="YES"><BuildableProductRunnable runnableDebuggingMode="0">{appref}</BuildableProductRunnable></ProfileAction>
  <AnalyzeAction buildConfiguration="Debug"/>
  <ArchiveAction buildConfiguration="Release" revealArchiveInOrganizer="YES"/>
</Scheme>
''')
