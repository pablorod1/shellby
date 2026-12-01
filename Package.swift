// swift-tools-version: 5.10
import PackageDescription

let package = Package(
    name: "Shellby",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Shellby", targets: ["Shellby"]),
        .executable(name: "shellbyctl", targets: ["shellbyctl"]),
    ],
    targets: [
        // Núcleo de Ghostty compilado con `make ghostty` (Zig + Metal).
        .binaryTarget(
            name: "GhosttyKit",
            path: "vendor/ghostty/macos/GhosttyKit.xcframework"
        ),

        // Lógica sin AppKit: TOML, agrupación, uso de Claude, sesiones, IPC.
        .target(name: "ShellbyCore"),

        .executableTarget(
            name: "Shellby",
            dependencies: ["ShellbyCore", "GhosttyKit"],
            linkerSettings: [
                .linkedLibrary("c++"),
                .linkedFramework("Carbon"),
                .linkedFramework("Metal"),
                .linkedFramework("MetalKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("CoreText"),
                .linkedFramework("IOSurface"),
                .linkedFramework("UserNotifications"),
            ]
        ),

        // HUD (statusLine) y hooks de Claude Code. Arranque en milisegundos.
        .executableTarget(name: "shellbyctl", dependencies: ["ShellbyCore"]),

        .testTarget(name: "ShellbyCoreTests", dependencies: ["ShellbyCore"]),
    ]
)
