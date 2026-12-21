# ArkoMobileCore

The Swift package the native iPhone app links to reach the shared Rust core.

- `ArkoMobileFFI` is a binary target: `ArkoMobileFFI.xcframework`, one static library per slice (device and
  simulator) built from `crates/arko-mobile`, which also carries the `packages/core-rs` C functions.
- `ArkoMobile` is the Swift that UniFFI 0.33 generates from that library.
- `ArdiaCoreKit` is the small hand-written layer the app imports: `CoreClient`, `CoreEvents` (an `AsyncSequence`
  over the core's event stream), typed `throws(CoreError)` wrappers, `Task` cancellation wired to the core's
  `CancelToken`, and an `os.Logger` backed `CoreLogger`.

The XCFramework and the generated Swift are build products and are not committed. Build them before opening the
package:

```sh
scripts/mobile/build-core.sh
```

The script hashes its inputs and skips the build when nothing changed (`--force` rebuilds). It builds
`aarch64-apple-ios` and `aarch64-apple-ios-sim` with the `mobile` cargo profile, generates the Swift with the
`arko-uniffi-bindgen` built from the same pinned UniFFI, and puts the C header and its module map in an
`ArkoMobileFFI` subfolder so the module map never collides with another package's.

Run the Swift tests on a simulator:

```sh
cd packages/mobile-core
xcodebuild test -scheme ArkoMobileCore -destination 'platform=iOS Simulator,name=iPhone 17'
```

After a build, `Sources/ArkoMobile/ArkoMobile.swift` is the exact generated API; the `ArdiaCoreKit` sources are
the rest.
