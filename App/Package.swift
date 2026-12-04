// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Upkeep",
    platforms: [.macOS(.v14)],
    targets: [
        // 家族导流共用逻辑（登记表、挑选、轮换、链接），无第三方依赖；按原样拷自家族导流共用小包
        .target(name: "GatheonFamily", path: "Sources/GatheonFamily"),
        .target(name: "UpkeepCore", path: "Sources/UpkeepCore"),
        .executableTarget(name: "Upkeep", dependencies: ["UpkeepCore", "GatheonFamily"], path: "Sources/Upkeep"),
        .executableTarget(name: "upk", dependencies: ["UpkeepCore"], path: "Sources/upk"),
        .testTarget(name: "UpkeepCoreTests", dependencies: ["UpkeepCore"], path: "Tests/UpkeepCoreTests"),
    ]
)
