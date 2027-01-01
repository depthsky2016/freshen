// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "Upkeep",
    platforms: [.macOS(.v14)],
    targets: [
        .target(name: "HelperShared", path: "Sources/HelperShared"),
        .target(name: "UpkeepCore", dependencies: ["HelperShared"], path: "Sources/UpkeepCore"),
        // 免密更新小助手（系统守护进程，用户在系统设置里确认一次）
        .executableTarget(name: "FreshenHelper", dependencies: ["HelperShared"], path: "Sources/FreshenHelper"),
        // 家族导流共用逻辑（登记表、挑选、轮换、链接），无第三方依赖；按原样拷自家族导流共用小包
        .target(name: "GatheonFamily", path: "Sources/GatheonFamily"),
        .executableTarget(name: "Upkeep", dependencies: ["UpkeepCore", "GatheonFamily"], path: "Sources/Upkeep"),
        .executableTarget(name: "upk", dependencies: ["UpkeepCore"], path: "Sources/upk"),
        .testTarget(name: "UpkeepCoreTests", dependencies: ["UpkeepCore", "HelperShared", "GatheonFamily"], path: "Tests/UpkeepCoreTests"),
    ]
)
