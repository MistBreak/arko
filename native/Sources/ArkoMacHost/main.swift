import Foundation
import ArkoBrowserCore

@main
struct ArkoMacHostMain {
    static func main() {
        let runtime = ArkoNativeRuntime()
        let okSpace = runtime.registerSpace(spaceId: "space-default", profileDirectory: "Profile-Default")
        let tab = runtime.createTab(inSpace: "space-default", url: "dia://newtab", tier: .pinned)

        if CommandLine.arguments.contains("--self-check") {
            guard okSpace,
                  let created = tab,
                  created.url == "arko://newtab",
                  runtime.isDiaMojoAIEnabled,
                  runtime.isFullExtensionsEnabled
            else {
                fputs("ArkoMacHost self-check FAILED\n", stderr)
                exit(1)
            }
            print("ArkoMacHost OK | Chromium \(runtime.chromiumBaselineVersion) | scheme=\(runtime.internalScheme)://")
            exit(0)
        }

        print("Arko Native Swift+C++20 Shell initialized (Chromium \(runtime.chromiumBaselineVersion)). Pass --self-check for CI verification.")
    }
}
