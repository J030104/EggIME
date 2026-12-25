// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "EggIME",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "EggIME", targets: ["EggIMEApp"]), .library(name:"EggIMECore",targets:["EggIMECore"])],
    targets: [
        .target(name: "EggEngineBridge", path: "Sources/EggEngineBridge", sources: [
            "Bridge.mm", "Vendor/Engine/AssociatedPhrasesV2.cpp", "Vendor/Engine/ByteBlockBackedDictionary.cpp",
            "Vendor/Engine/McBopomofoLM.cpp", "Vendor/Engine/MemoryMappedFile.cpp", "Vendor/Engine/ParselessPhraseDB.cpp",
            "Vendor/Engine/ParselessLM.cpp", "Vendor/Engine/PhraseReplacementMap.cpp", "Vendor/Engine/UTF8Helper.cpp",
            "Vendor/Engine/UserOverrideModel.cpp", "Vendor/Engine/UserPhrasesLM.cpp", "Vendor/Engine/VariantAnnotator.cpp",
            "Vendor/Engine/Mandarin/Mandarin.cpp", "Vendor/Engine/gramambular2/reading_grid.cpp"
        ], publicHeadersPath: "include", cxxSettings:[.headerSearchPath("Vendor/Engine")], linkerSettings:[.linkedFramework("Foundation")]),
        .target(name: "EggIMECore", dependencies:["EggEngineBridge"], resources:[.copy("Resources")]),
        .executableTarget(name: "EggIMEApp", dependencies:["EggIMECore"], linkerSettings:[.linkedFramework("AppKit"),.linkedFramework("InputMethodKit"),.linkedFramework("Carbon")]),
        .executableTarget(name: "EggIMEUpdater", dependencies: ["EggIMECore"]),
        .testTarget(name:"EggIMECoreTests",dependencies:["EggIMECore"])
    ], cxxLanguageStandard:.cxx20
)
