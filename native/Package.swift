// swift-tools-version: 6.0
import Foundation
import PackageDescription

let packageDir = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let repoRoot = packageDir.deletingLastPathComponent()
let cefRoot = repoRoot.appendingPathComponent(".cache/cef/extracted").path
let cefWrapperLibDir = repoRoot.appendingPathComponent(".cache/cef/extracted/build/libcef_dll_wrapper").path
let hasCefSdk = FileManager.default.fileExists(atPath: cefWrapperLibDir + "/libcef_dll_wrapper.a")
let enableCefSandbox = ProcessInfo.processInfo.environment["ARKO_ENABLE_CEF_SANDBOX"] == "1"

var cefCxxSettings: [CXXSetting] = [
    .unsafeFlags([
        "-I", cefRoot,
        "-fno-exceptions",
        "-fno-rtti",
        "-fno-threadsafe-statics",
        "-fobjc-arc",
        "-Wno-unused-parameter"
    ])
]
if hasCefSdk {
    cefCxxSettings.append(.define("ARKO_HAS_CEF_SDK", to: "1"))
}
if enableCefSandbox {
    cefCxxSettings.append(.define("ARKO_ENABLE_CEF_SANDBOX", to: "1"))
}

var cefLinkerSettings: [LinkerSetting] = [
    .linkedFramework("AppKit"),
    .linkedFramework("Cocoa"),
    .linkedFramework("CoreVideo"),
    .linkedFramework("IOSurface"),
    .linkedFramework("Metal"),
    .linkedFramework("QuartzCore")
]
if hasCefSdk {
    cefLinkerSettings.append(
        .unsafeFlags([
            "-L", cefWrapperLibDir,
            "-lcef_dll_wrapper"
        ])
    )
}

let package = Package(
    name: "ArkoNative",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "ArkoBrowserCore",
            targets: ["ArkoBrowserCore"]
        ),
        .executable(
            name: "arko-mac-host",
            targets: ["ArkoMacHost"]
        )
    ],
    targets: [
        .target(
            name: "CEFBridgeObjC",
            path: "Sources/CEFBridgeObjC",
            publicHeadersPath: "include",
            cxxSettings: cefCxxSettings,
            linkerSettings: cefLinkerSettings
        ),
        .target(
            name: "ArkoBrowserCore",
            dependencies: [],
            path: "Sources/ArkoBrowserCore",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "ArkoMacHost",
            dependencies: ["ArkoBrowserCore", "CEFBridgeObjC"],
            path: "Sources/ArkoMacHost"
        ),
        .testTarget(
            name: "ArkoBrowserCoreTests",
            dependencies: ["ArkoBrowserCore", "CEFBridgeObjC"],
            path: "Tests/ArkoBrowserCoreTests"
        )
    ],
    cxxLanguageStandard: .cxx20
)
