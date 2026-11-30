// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Havada",
    platforms: [.macOS(.v15)],
    targets: [
        // Saf mantık: AppKit/AVFoundation/Vision import etmez, kamerasız test edilir.
        .target(name: "HavadaCore"),
        // ponytail: kabuk Swift 5 dil modunda; AVFoundation/Vision delegate'leri Swift 6 katı
        // eşzamanlılığında gürültü üretiyor. Kabuk büyürse hedef bazında v6'ya geçilir.
        .executableTarget(
            name: "Havada",
            dependencies: ["HavadaCore"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .testTarget(name: "HavadaCoreTests", dependencies: ["HavadaCore"]),
    ]
)
