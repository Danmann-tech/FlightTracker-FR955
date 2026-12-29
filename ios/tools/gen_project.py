"""Writes FlightTracker.xcodeproj/project.pbxproj for the iPhone companion app.

Run after adding or removing source files:
    python3 ios/tools/gen_project.py            # with the Garmin Connect IQ SDK package
    python3 ios/tools/gen_project.py --no-connectiq --name FlightTrackerNoSDK
The second form builds without Garmin's SDK (simulated watch only); it is used
for build checks without downloading the SDK and is not committed.

Targets:
  FlightTracker         the app (Companion/, Shared/, local package FlightKit)
  FlightTrackerWidgets  Live Activity extension (Widgets/, Shared/)
"""
import argparse
import hashlib
from pathlib import Path

IOS = Path(__file__).resolve().parent.parent
BUNDLE_ID = "com.danmanntech.flighttracker"   # the widget extension is BUNDLE_ID + ".widgets"
TEAM = "9AC3WR6W75"                          # Apple team for signing (Xcode › Signing & Capabilities)
CONNECTIQ_URL = "https://github.com/garmin/connectiq-companion-app-sdk-ios"


def uid(*parts: str) -> str:
    return hashlib.sha1("/".join(parts).encode()).hexdigest()[:24].upper()


def files(folder: str, exts: tuple[str, ...]) -> list[Path]:
    return sorted(p.relative_to(IOS) for p in (IOS / folder).rglob("*") if p.suffix in exts and p.is_file())


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--no-connectiq", action="store_true")
    ap.add_argument("--name", default="FlightTracker")
    a = ap.parse_args()
    with_ciq = not a.no_connectiq

    app_src = files("Companion", (".swift",)) + files("Shared", (".swift",))
    app_res = files("Companion/Resources", (".json", ".jpg", ".bin")) + [Path("Companion/Assets.xcassets")]   # app icon
    wid_src = files("Widgets", (".swift",)) + files("Shared", (".swift",))

    objs: list[str] = []
    def add(s: str) -> None:
        objs.append(s)

    # File references
    refs: dict[Path, str] = {}
    for p in sorted(set(app_src + app_res + wid_src + [Path("Companion/Info.plist"), Path("Widgets/Info.plist"),
                                                         Path("Companion/Companion.entitlements")])):
        r = uid("ref", str(p))
        refs[p] = r
        ftype = {".swift": "sourcecode.swift", ".json": "text.json", ".plist": "text.plist.xml",
                 ".entitlements": "text.plist.entitlements", ".xcassets": "folder.assetcatalog", ".jpg": "image.jpeg", ".bin": "file"}[p.suffix]
        add(f'{r} = {{isa = PBXFileReference; lastKnownFileType = {ftype}; path = "{p}"; sourceTree = SOURCE_ROOT; }};')
    app_product = uid("product", "app")
    wid_product = uid("product", "widgets")
    add(f'{app_product} = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = FlightTracker.app; sourceTree = BUILT_PRODUCTS_DIR; }};')
    add(f'{wid_product} = {{isa = PBXFileReference; explicitFileType = "wrapper.app-extension"; includeInIndex = 0; path = FlightTrackerWidgets.appex; sourceTree = BUILT_PRODUCTS_DIR; }};')
    pkg_ref = uid("ref", "FlightKit")
    add(f'{pkg_ref} = {{isa = PBXFileReference; lastKnownFileType = wrapper; path = FlightKit; sourceTree = SOURCE_ROOT; }};')

    # Build files
    def build_files(target: str, paths: list[Path]) -> list[str]:
        out = []
        for p in paths:
            b = uid("build", target, str(p))
            add(f'{b} = {{isa = PBXBuildFile; fileRef = {refs[p]}; }};')
            out.append(b)
        return out

    app_src_b = build_files("app", app_src)
    app_res_b = build_files("app-res", app_res)
    wid_src_b = build_files("wid", wid_src)
    kit_dep = uid("pkgdep", "FlightKit")
    kit_b = uid("build", "app", "FlightKit")
    add(f'{kit_b} = {{isa = PBXBuildFile; productRef = {kit_dep}; }};')
    ciq_dep = uid("pkgdep", "ConnectIQ")
    ciq_b = uid("build", "app", "ConnectIQ")
    ciq_pkg = uid("pkg", "ConnectIQ")
    if with_ciq:
        add(f'{ciq_b} = {{isa = PBXBuildFile; productRef = {ciq_dep}; }};')
    embed_b = uid("build", "embed", "widgets")
    add(f'{embed_b} = {{isa = PBXBuildFile; fileRef = {wid_product}; settings = {{ATTRIBUTES = (RemoveHeadersOnCopy, ); }}; }};')

    # Groups
    main_group = uid("group", "main")
    products_group = uid("group", "products")
    def group(name: str, paths: list[Path]) -> str:
        g = uid("group", name)
        kids = ", ".join(refs[p] for p in paths)
        add(f'{g} = {{isa = PBXGroup; children = ({kids}, ); name = {name}; sourceTree = "<group>"; }};')
        return g
    g_app = group("Companion", [p for p in sorted(refs) if str(p).startswith("Companion")])
    g_shared = group("Shared", [p for p in sorted(refs) if str(p).startswith("Shared")])
    g_wid = group("Widgets", [p for p in sorted(refs) if str(p).startswith("Widgets")])
    add(f'{products_group} = {{isa = PBXGroup; children = ({app_product}, {wid_product}, ); name = Products; sourceTree = "<group>"; }};')
    add(f'{main_group} = {{isa = PBXGroup; children = ({pkg_ref}, {g_app}, {g_shared}, {g_wid}, {products_group}, ); sourceTree = "<group>"; }};')

    # Phases
    def phase(kind: str, name: str, bfs: list[str], extra: str = "") -> str:
        p = uid("phase", name)
        add(f'{p} = {{isa = {kind}; buildActionMask = 2147483647; files = ({", ".join(bfs)}{", " if bfs else ""}); {extra}runOnlyForDeploymentPostprocessing = 0; }};')
        return p
    app_phases = [
        phase("PBXSourcesBuildPhase", "app-src", app_src_b),
        phase("PBXFrameworksBuildPhase", "app-fw", [kit_b] + ([ciq_b] if with_ciq else [])),
        phase("PBXResourcesBuildPhase", "app-res", app_res_b),
        phase("PBXCopyFilesBuildPhase", "app-embed", [embed_b], 'dstPath = ""; dstSubfolderSpec = 13; name = "Embed Foundation Extensions"; '),
    ]
    wid_phases = [
        phase("PBXSourcesBuildPhase", "wid-src", wid_src_b),
        phase("PBXFrameworksBuildPhase", "wid-fw", []),
        phase("PBXResourcesBuildPhase", "wid-res", []),
    ]

    # Build settings
    def config_list(name: str, settings: dict[str, str]) -> str:
        ids = []
        for cfg in ("Debug", "Release"):
            c = uid("config", name, cfg)
            s = dict(settings)
            if cfg == "Debug":
                s.update({"SWIFT_ACTIVE_COMPILATION_CONDITIONS": "DEBUG", "SWIFT_OPTIMIZATION_LEVEL": '"-Onone"',
                          "DEBUG_INFORMATION_FORMAT": "dwarf", "ONLY_ACTIVE_ARCH": "YES"})
            else:
                s.update({"SWIFT_COMPILATION_MODE": "wholemodule", "DEBUG_INFORMATION_FORMAT": '"dwarf-with-dsym"'})
            body = " ".join(f"{k} = {v};" for k, v in sorted(s.items()))
            add(f'{c} = {{isa = XCBuildConfiguration; buildSettings = {{{body}}}; name = {cfg}; }};')
            ids.append(c)
        l = uid("configlist", name)
        add(f'{l} = {{isa = XCConfigurationList; buildConfigurations = ({", ".join(ids)}, ); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }};')
        return l

    common = {"DEVELOPMENT_TEAM": TEAM, "IPHONEOS_DEPLOYMENT_TARGET": "17.0", "SDKROOT": "iphoneos", "SWIFT_VERSION": "5.0",
              "TARGETED_DEVICE_FAMILY": "1", "CODE_SIGN_STYLE": "Automatic", "CLANG_ENABLE_MODULES": "YES",
              "ENABLE_USER_SCRIPT_SANDBOXING": "YES", "MARKETING_VERSION": "1.0", "CURRENT_PROJECT_VERSION": "1"}
    proj_cfg = config_list("project", {"ALWAYS_SEARCH_USER_PATHS": "NO", "IPHONEOS_DEPLOYMENT_TARGET": "17.0",
                                       "SDKROOT": "iphoneos", "SWIFT_VERSION": "5.0"})
    app_cfg = config_list("app", {**common, "PRODUCT_NAME": "FlightTracker", "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID,
                                  "INFOPLIST_FILE": "Companion/Info.plist", "GENERATE_INFOPLIST_FILE": "NO",
                                  "CODE_SIGN_ENTITLEMENTS": "Companion/Companion.entitlements",
                                  "ASSETCATALOG_COMPILER_APPICON_NAME": "AppIcon",
                                  "OTHER_LDFLAGS": '"-ObjC"', "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks"'})
    wid_cfg = config_list("wid", {**common, "PRODUCT_NAME": "FlightTrackerWidgets",
                                  "PRODUCT_BUNDLE_IDENTIFIER": BUNDLE_ID + ".widgets",
                                  "INFOPLIST_FILE": "Widgets/Info.plist", "GENERATE_INFOPLIST_FILE": "NO",
                                  "SKIP_INSTALL": "YES",
                                  "LD_RUNPATH_SEARCH_PATHS": '"$(inherited) @executable_path/Frameworks @executable_path/../../Frameworks"'})

    # Targets
    app_t, wid_t = uid("target", "app"), uid("target", "widgets")
    dep, proxy = uid("dep", "widgets"), uid("proxy", "widgets")
    project = uid("project")
    add(f'{proxy} = {{isa = PBXContainerItemProxy; containerPortal = {project}; proxyType = 1; remoteGlobalIDString = {wid_t}; remoteInfo = FlightTrackerWidgets; }};')
    add(f'{dep} = {{isa = PBXTargetDependency; target = {wid_t}; targetProxy = {proxy}; }};')
    pkg_deps = [kit_dep] + ([ciq_dep] if with_ciq else [])
    add(f'{app_t} = {{isa = PBXNativeTarget; buildConfigurationList = {app_cfg}; buildPhases = ({", ".join(app_phases)}, ); '
        f'buildRules = ( ); dependencies = ({dep}, ); name = FlightTracker; packageProductDependencies = ({", ".join(pkg_deps)}, ); '
        f'productName = FlightTracker; productReference = {app_product}; productType = "com.apple.product-type.application"; }};')
    add(f'{wid_t} = {{isa = PBXNativeTarget; buildConfigurationList = {wid_cfg}; buildPhases = ({", ".join(wid_phases)}, ); '
        f'buildRules = ( ); dependencies = ( ); name = FlightTrackerWidgets; productName = FlightTrackerWidgets; '
        f'productReference = {wid_product}; productType = "com.apple.product-type.app-extension"; }};')

    # Packages
    local_pkg = uid("pkg", "FlightKit")
    add(f'{local_pkg} = {{isa = XCLocalSwiftPackageReference; relativePath = FlightKit; }};')
    add(f'{kit_dep} = {{isa = XCSwiftPackageProductDependency; productName = FlightKit; }};')
    pkg_refs = [local_pkg]
    if with_ciq:
        add(f'{ciq_pkg} = {{isa = XCRemoteSwiftPackageReference; repositoryURL = "{CONNECTIQ_URL}"; '
            f'requirement = {{branch = main; kind = branch; }}; }};')
        add(f'{ciq_dep} = {{isa = XCSwiftPackageProductDependency; package = {ciq_pkg}; productName = ConnectIQ; }};')
        pkg_refs.append(ciq_pkg)

    add(f'{project} = {{isa = PBXProject; attributes = {{BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 1520; LastUpgradeCheck = 1520; }}; '
        f'buildConfigurationList = {proj_cfg}; compatibilityVersion = "Xcode 14.0"; developmentRegion = en; hasScannedForEncodings = 0; '
        f'knownRegions = (en, Base, ); mainGroup = {main_group}; packageReferences = ({", ".join(pkg_refs)}, ); '
        f'productRefGroup = {products_group}; projectDirPath = ""; projectRoot = ""; targets = ({app_t}, {wid_t}, ); }};')

    text = "// !$*UTF8*$!\n{\n\tarchiveVersion = 1;\n\tclasses = {\n\t};\n\tobjectVersion = 60;\n\tobjects = {\n"
    text += "".join(f"\t\t{o}\n" for o in objs)
    text += f"\t}};\n\trootObject = {project};\n}}\n"
    out = IOS / f"{a.name}.xcodeproj"
    out.mkdir(exist_ok=True)
    (out / "project.pbxproj").write_text(text)
    print(f"wrote {out}/project.pbxproj: {len(app_src)} app sources, {len(wid_src)} widget sources, {len(app_res)} resources"
          + ("" if with_ciq else " (no Connect IQ SDK)"))


if __name__ == "__main__":
    main()
