import os
import plistlib
import sys
import uuid

src_root = sys.argv[1]
bundle_id = sys.argv[2]
sources_dir = os.path.join(src_root, "Sources")
swift_files = sorted(
    f for f in os.listdir(sources_dir)
    if f.endswith(".swift") and os.path.isfile(os.path.join(sources_dir, f))
)
resource_files = sorted(
    f for f in os.listdir(sources_dir)
    if (f.endswith(".xcprivacy") and os.path.isfile(os.path.join(sources_dir, f)))
    or (f.endswith(".lproj") and os.path.isdir(os.path.join(sources_dir, f)))
)
fonts_dir = os.path.join(sources_dir, "Fonts")
font_files = sorted(f for f in os.listdir(fonts_dir) if f.endswith((".ttf", ".otf"))) if os.path.isdir(fonts_dir) else []
license_files = sorted(f for f in os.listdir(fonts_dir) if f.endswith(".txt")) if os.path.isdir(fonts_dir) else []
resource_files += [f"Fonts/{f}" for f in font_files + license_files]
if not swift_files:
    raise SystemExit("No .swift files found under Sources/")

def gen_id():
    return uuid.uuid4().hex[:24].upper()

proj_dir = os.path.join(src_root, "PixelMediaBox.xcodeproj")
os.makedirs(proj_dir, exist_ok=True)

# UIAppFonts is an array, which has no INFOPLIST_KEY_ setting, so the generated project gets its own
# copy of Info.plist with the bundled fonts added.
with open(os.path.join(sources_dir, "Info.plist"), "rb") as source:
    info = plistlib.load(source)
info["UIAppFonts"] = font_files
with open(os.path.join(proj_dir, "Info.plist"), "wb") as out:
    plistlib.dump(info, out)

main_g, src_g, prod_g, app_ref, target_id, proj_id = [gen_id() for _ in range(6)]
cfg_p, cfg_t, pd_id, pr_id, td_id, tr_id, phase_id = [gen_id() for _ in range(7)]
has_assets = os.path.isdir(os.path.join(src_root, "Assets.xcassets"))
has_resources = has_assets or bool(resource_files)
assets_ref, assets_bf, res_phase = [gen_id() for _ in range(3)]
def read_team_id():
    # Priority: TEAM_ID env var, then local .team_id file (git-ignored); empty means pick in Xcode.
    env = os.environ.get("TEAM_ID", "").strip()
    if env:
        return env
    for base in (src_root, os.path.dirname(os.path.abspath(__file__))):
        f = os.path.join(base, ".team_id")
        if os.path.isfile(f):
            return open(f, encoding="utf-8").read().strip()
    # Default team (Team IDs are not secret); override with TEAM_ID or .team_id
    return "JAG36BFG9V"

team_id = read_team_id()
assets_child = f"{assets_ref}, " if has_assets else ""
res_extra = f", {res_phase}" if has_resources else ""
target_extras = (
    (f"DEVELOPMENT_TEAM = {team_id}; " if team_id else "") + f"INFOPLIST_KEY_CFBundleDisplayName = \"PixelBox\"; "
    + ("ASSETCATALOG_COMPILER_APPICON_NAME = AppIcon; " if has_assets else "")
)
frefs = {f: gen_id() for f in swift_files + resource_files}
bfiles = {f: gen_id() for f in swift_files + resource_files}

pbx = [
    "// !$*UTF8*$!",
    "{",
    "\tarchiveVersion = 1; classes = {}; objectVersion = 56;",
    "\tobjects = {",
]
for f in swift_files:
    pbx.append(f"\t\t{bfiles[f]} /* {f} */ = {{isa = PBXBuildFile; fileRef = {frefs[f]}; }};")
    pbx.append(f"\t\t{frefs[f]} /* {f} */ = {{isa = PBXFileReference; lastKnownFileType = sourcecode.swift; path = {f}; sourceTree = \"<group>\"; }};")

for f in resource_files:
    pbx.append(f"\t\t{bfiles[f]} /* {f} in Resources */ = {{isa = PBXBuildFile; fileRef = {frefs[f]}; }};")
    pbx.append(f"\t\t{frefs[f]} /* {f} */ = {{isa = PBXFileReference; lastKnownFileType = {'folder' if f.endswith('.lproj') else 'file' if f.startswith('Fonts/') else 'text.xml'}; path = \"{f}\"; sourceTree = \"<group>\"; }};")

res_files = [bfiles[f] for f in resource_files]
if has_assets:
    pbx.append(f"\t\t{assets_bf} /* Assets.xcassets in Resources */ = {{isa = PBXBuildFile; fileRef = {assets_ref}; }};")
    pbx.append(f"\t\t{assets_ref} /* Assets.xcassets */ = {{isa = PBXFileReference; lastKnownFileType = folder.assetcatalog; path = Assets.xcassets; sourceTree = \"<group>\"; }};")
    res_files.append(assets_bf)
if has_resources:
    pbx.append(f"\t\t{res_phase} = {{isa = PBXResourcesBuildPhase; buildActionMask = 2147483647; files = ({', '.join(res_files)}); runOnlyForDeploymentPostprocessing = 0; }};")

pbx += [
    f"\t\t{app_ref} /* PixelMediaBox.app */ = {{isa = PBXFileReference; explicitFileType = wrapper.application; includeInIndex = 0; path = PixelMediaBox.app; sourceTree = BUILT_PRODUCTS_DIR; }};",
    f"\t\t{main_g} = {{isa = PBXGroup; children = ({src_g}, {assets_child}{prod_g}); sourceTree = \"<group>\"; }};",
    f"\t\t{prod_g} /* Products */ = {{isa = PBXGroup; children = ({app_ref}); name = Products; sourceTree = \"<group>\"; }};",
    f"\t\t{src_g} = {{isa = PBXGroup; children = ({', '.join(frefs.values())}); path = Sources; sourceTree = \"<group>\"; }};",
    f"\t\t{phase_id} = {{isa = PBXSourcesBuildPhase; buildActionMask = 2147483647; files = ({', '.join(bfiles[f] for f in swift_files)}); runOnlyForDeploymentPostprocessing = 0; }};",
    f"\t\t{target_id} = {{isa = PBXNativeTarget; buildConfigurationList = {cfg_t}; buildPhases = ({phase_id}{res_extra}); buildRules = (); dependencies = (); name = PixelMediaBox; productName = PixelMediaBox; productReference = {app_ref}; productType = \"com.apple.product-type.application\"; }};",
    f"\t\t{proj_id} = {{isa = PBXProject; attributes = {{BuildIndependentTargetsInParallel = 1; LastSwiftUpdateCheck = 2600; LastUpgradeCheck = 2600; }}; buildConfigurationList = {cfg_p}; compatibilityVersion = \"Xcode 14.0\"; developmentRegion = en; hasScannedForEncodings = 0; knownRegions = (en, Base, \"zh-Hant\", \"zh-Hans\", ja, ko); mainGroup = {main_g}; productRefGroup = {prod_g}; projectDirPath = \"\"; projectRoot = \"\"; targets = ({target_id}); }};",
    f"\t\t{pd_id} = {{isa = XCBuildConfiguration; buildSettings = {{ALWAYS_SEARCH_USER_PATHS = NO; CLANG_ENABLE_MODULES = YES; CLANG_ENABLE_OBJC_ARC = YES; DEAD_CODE_STRIPPING = YES; ENABLE_STRICT_OBJC_MSGSEND = YES; ENABLE_USER_SCRIPT_SANDBOXING = YES; GCC_NO_COMMON_BLOCKS = YES; STRING_CATALOG_GENERATE_SYMBOLS = YES; SWIFT_EMIT_LOC_STRINGS = YES; IPHONEOS_DEPLOYMENT_TARGET = 17.0; SDKROOT = iphoneos; SWIFT_VERSION = 5.0; }}; name = Debug; }};",
    f"\t\t{pr_id} = {{isa = XCBuildConfiguration; buildSettings = {{ALWAYS_SEARCH_USER_PATHS = NO; CLANG_ENABLE_MODULES = YES; CLANG_ENABLE_OBJC_ARC = YES; DEAD_CODE_STRIPPING = YES; ENABLE_STRICT_OBJC_MSGSEND = YES; ENABLE_USER_SCRIPT_SANDBOXING = YES; GCC_NO_COMMON_BLOCKS = YES; STRING_CATALOG_GENERATE_SYMBOLS = YES; SWIFT_EMIT_LOC_STRINGS = YES; IPHONEOS_DEPLOYMENT_TARGET = 17.0; SDKROOT = iphoneos; SWIFT_VERSION = 5.0; }}; name = Release; }};",
    f"\t\t{td_id} = {{isa = XCBuildConfiguration; buildSettings = {{CODE_SIGN_STYLE = Automatic; {target_extras}GENERATE_INFOPLIST_FILE = YES; INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES; INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents = YES; INFOPLIST_FILE = PixelMediaBox.xcodeproj/Info.plist; INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription = \"Saves your processed videos and photos to your photo library.\"; INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO; INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone = \"UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\"; INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = \"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\"; MARKETING_VERSION = 1.5; CURRENT_PROJECT_VERSION = 2027010201; PRODUCT_BUNDLE_IDENTIFIER = \"{bundle_id}\"; PRODUCT_NAME = \"$(TARGET_NAME)\"; TARGETED_DEVICE_FAMILY = \"1,2\"; }}; name = Debug; }};",
    f"\t\t{tr_id} = {{isa = XCBuildConfiguration; buildSettings = {{CODE_SIGN_STYLE = Automatic; {target_extras}GENERATE_INFOPLIST_FILE = YES; INFOPLIST_KEY_UIApplicationSceneManifest_Generation = YES; INFOPLIST_KEY_UIApplicationSupportsIndirectInputEvents = YES; INFOPLIST_FILE = PixelMediaBox.xcodeproj/Info.plist; INFOPLIST_KEY_NSPhotoLibraryAddUsageDescription = \"Saves your processed videos and photos to your photo library.\"; INFOPLIST_KEY_ITSAppUsesNonExemptEncryption = NO; INFOPLIST_KEY_UISupportedInterfaceOrientations_iPhone = \"UIInterfaceOrientationPortrait UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\"; INFOPLIST_KEY_UISupportedInterfaceOrientations_iPad = \"UIInterfaceOrientationPortrait UIInterfaceOrientationPortraitUpsideDown UIInterfaceOrientationLandscapeLeft UIInterfaceOrientationLandscapeRight\"; MARKETING_VERSION = 1.5; CURRENT_PROJECT_VERSION = 2027010201; PRODUCT_BUNDLE_IDENTIFIER = \"{bundle_id}\"; PRODUCT_NAME = \"$(TARGET_NAME)\"; TARGETED_DEVICE_FAMILY = \"1,2\"; }}; name = Release; }};",
    f"\t\t{cfg_p} = {{isa = XCConfigurationList; buildConfigurations = ({pd_id}, {pr_id}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }};",
    f"\t\t{cfg_t} = {{isa = XCConfigurationList; buildConfigurations = ({td_id}, {tr_id}); defaultConfigurationIsVisible = 0; defaultConfigurationName = Release; }};",
    "\t};",
    f"\trootObject = {proj_id};",
    "}",
]
with open(os.path.join(proj_dir, "project.pbxproj"), "w", encoding="utf-8") as out:
    out.write("\n".join(pbx) + "\n")
