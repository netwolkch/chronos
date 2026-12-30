// swift-tools-version:6.2
// Chronos – Kern (Aufnahme, Speicher, OCR, Index), CLI (auch die Aufnahme) und UI.
// Kontext: wird im Benutzerkontext gebaut und ausgeführt, kein Admin, kein sudo.
import PackageDescription

let package = Package(
    name: "Chronos",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "ChronosKern", targets: ["ChronosKern"]),
        .executable(name: "chronos", targets: ["chronos"]),
        // UI (Menüleiste, Suche, Zeitleiste, Einstellungen). Heisst im Bundle Contents/MacOS/Chronos.
        // Der Produktname ist ChronosApp, weil "Chronos" und "chronos" auf APFS dieselbe Datei wären.
        .executable(name: "ChronosApp", targets: ["ChronosApp"]),
    ],
    targets: [
        .target(
            name: "ChronosKern",
            linkerSettings: [
                .linkedLibrary("sqlite3"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("VideoToolbox"),
                .linkedFramework("Vision"),
                .linkedFramework("IOKit"),
            ]
        ),
        .executableTarget(name: "chronos", dependencies: ["ChronosKern"]),
        .executableTarget(
            name: "ChronosApp",
            dependencies: ["ChronosKern"],
            linkerSettings: [
                .linkedFramework("ServiceManagement"),
                .linkedFramework("Carbon"),
                .linkedFramework("UserNotifications"),
            ]
        ),
        .testTarget(name: "ChronosKernTests", dependencies: ["ChronosKern"]),
    ],
    swiftLanguageModes: [.v5]
)
