// swift-tools-version:5.9
import PackageDescription
let package = Package(
  name: "Nook",
  platforms: [.macOS("15.0")],
  targets: [.executableTarget(name: "Nook", path: "Sources/Nook",
    linkerSettings: [.linkedFramework("AppKit"), .linkedFramework("SwiftUI"), .linkedFramework("CoreAudio"), .linkedFramework("IOKit"), .linkedFramework("AudioToolbox"), .linkedFramework("IOBluetooth"), .linkedFramework("EventKit"), .linkedFramework("Intents"), .linkedFramework("Accelerate")])]
)
