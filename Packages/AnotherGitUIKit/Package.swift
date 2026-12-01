// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "AnotherGitUIKit",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "Shell", targets: ["Shell"]),
        .library(name: "GHAuth", targets: ["GHAuth"]),
        .library(name: "Diff", targets: ["Diff"]),
        .library(name: "GitHubAPI", targets: ["GitHubAPI"]),
        .library(name: "AppState", targets: ["AppState"]),
        .library(name: "AppUI", targets: ["AppUI"]),
    ],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-subprocess.git", exact: "1.0.2"),
    ],
    targets: [
        .target(name: "Shell", dependencies: [.product(name: "Subprocess", package: "swift-subprocess")]),
        .target(name: "GHAuth", dependencies: ["Shell"]),
        .target(name: "Diff"),
        .target(name: "GitHubAPI", dependencies: ["Diff"]),
        .target(name: "AppState", dependencies: ["GHAuth", "GitHubAPI"]),
        .target(name: "AppUI", dependencies: ["AppState", "GHAuth", "GitHubAPI", "Diff"]),
        .testTarget(name: "ShellTests", dependencies: ["Shell"]),
        .testTarget(name: "GHAuthTests", dependencies: ["GHAuth", "Shell"]),
        .testTarget(name: "DiffTests", dependencies: ["Diff"]),
        .testTarget(name: "GitHubAPITests", dependencies: ["GitHubAPI", "GHAuth", "Shell"]),
        .testTarget(name: "AppStateTests", dependencies: ["AppState", "GHAuth", "GitHubAPI"]),
        .testTarget(name: "AppUITests", dependencies: ["AppUI", "AppState", "GHAuth", "GitHubAPI", "Diff"]),
    ],
    swiftLanguageModes: [.v6]
)
