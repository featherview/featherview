// swift-tools-version:6.0
import PackageDescription

// libjxl's build settings, for its C (brotli) and C++ files alike. skcms's AVX2 and AVX-512 paths don't compile for
// x86_64 with Xcode's clang (target features missing); Intel Macs use its baseline (SSE) path.
let cjpegxlDefines = [("JPEGXL_ENABLE_SKCMS", "1"), ("JPEGXL_ENABLE_TRANSCODE_JPEG", "0"), ("JPEGXL_ENABLE_BOXES", "1"),
                      ("SKCMS_DISABLE_SKX", "1"), ("SKCMS_DISABLE_HSW", "1")]
let cjpegxlHeaderPaths = ["libjxl", "libjxl/lib", "highway", "brotli/include", "skcms"]

let package = Package(
    name: "Featherview",
    platforms: [.macOS(.v14)],
    products: [
        // Decode and browse timings without a window; not part of the app bundle.
        .executable(name: "featherview-bench", targets: ["FeatherviewBench"]),
        // The disk image background per language, for scripts/dmg.sh; not part of the app bundle.
        .executable(name: "featherview-dmg", targets: ["FeatherviewDMG"]),
    ],
    dependencies: [
        // libwebp (BSD), compiled from Google's C sources by SwiftPM; only WebPEncoder uses it.
        .package(url: "https://github.com/SDWebImage/libwebp-Xcode.git", exact: "1.6.0"),
        // Sparkle (MIT): automatic updates (spec "Updates"). Its package ships a prebuilt framework, which the maintainer allowed.
        .package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.11.1"),
    ],
    targets: [
        // Everything testable without a window: scanning, decoding, caching, metadata, rotation, batch.
        .target(name: "FeatherviewCore", dependencies: [.product(name: "libwebp", package: "libwebp-Xcode"), "CJPEGXR"]),
        // JPEG XL writing (libjxl). Only the app links it, so the Finder and Quick Look extensions stay without libjxl:
        // every public and async symbol of FeatherviewCore survives dead-stripping. The app hands it to ImageEncoder.jxlEncoder.
        .target(name: "FeatherviewJXL", dependencies: ["FeatherviewCore", "CJPEGXL"]),
        // jxrlib (BSD-2-Clause, Microsoft), vendored from github.com/mircomir/jxrlib 1.5.0 (2eacf72), without its
        // unmaintained x86 files, plus our fixes for damaged files, each marked `featherview patch:` and offered upstream;
        // only JPEGXRDecoder uses it. The encoder sources are there because the glue links them.
        .target(name: "CJPEGXR", exclude: ["jxrlib/LICENSE"],
                cSettings: [
                    .define("__ANSI__"), .define("DISABLE_PERF_MEASUREMENT"),
                    .define("NDEBUG"),  // as upstream builds it: a damaged file fails the decode instead of stopping the app
                    .headerSearchPath("jxrlib/common/include"), .headerSearchPath("jxrlib/image/sys"),
                    .headerSearchPath("jxrlib/jxrgluelib"),
                    .unsafeFlags(["-w", "-O2"]),  // third-party code: no warnings; optimised in debug too, for the tests
                ]),
        // libjxl 0.13.0 (BSD-3-Clause + patent grant) with highway (Apache-2.0 or BSD-3-Clause), brotli (MIT) and
        // skcms (BSD-3-Clause), vendored from github.com/libjxl/libjxl at v0.13.0 (5a7da834; highway 457c8917,
        // brotli db24a98a, skcms 96d9171c), only what the encoder needs; only JXLEncoder uses it. Our own files
        // are the four headers CMake would generate (include/jxl/{jxl,jxl_cms,jxl_threads}_export.h, version.h).
        .target(name: "CJPEGXL",
                exclude: ["libjxl/LICENSE", "libjxl/PATENTS", "highway/LICENSE", "highway/LICENSE-BSD3",
                          "brotli/LICENSE", "skcms/LICENSE"],
                cSettings: cjpegxlDefines.map { .define($0.0, to: $0.1) } + cjpegxlHeaderPaths.map { .headerSearchPath($0) }
                    + [.unsafeFlags(["-w", "-O2"])],  // third-party code we don't edit: no warnings; optimised in debug too, for the tests
                cxxSettings: cjpegxlDefines.map { .define($0.0, to: $0.1) } + cjpegxlHeaderPaths.map { .headerSearchPath($0) }
                    + [.unsafeFlags(["-w", "-O2"])]),
        // PhotoKit access (Photos library pictures, albums, adding batch outputs). Only the app and the bench link it,
        // so the Finder and Quick Look extensions stay without Photos.framework.
        // AppKit too: Photos hands pictures over as NSImage, and returns nil without one when nothing else loads AppKit (the bench).
        .target(name: "FeatherviewPhotos", dependencies: ["FeatherviewCore"],
                linkerSettings: [.linkedFramework("Photos"), .linkedFramework("AppKit")]),
        // The SwiftUI app, shared by all editions. Thin: wires FeatherviewCore to windows, menus and keys.
        .target(name: "Featherview", dependencies: ["FeatherviewCore", "FeatherviewJXL", "FeatherviewPhotos"]),
        // One small executable per edition (Edition.swift); scripts/bundle.sh makes the apps. Only the direct one has Sparkle.
        .executableTarget(name: "FeatherviewDirect",
                          dependencies: ["Featherview", "FeatherviewCore", .product(name: "Sparkle", package: "Sparkle")],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .executableTarget(name: "FeatherviewStore", dependencies: ["Featherview"]),
        // Finder thumbnails. SwiftPM can't make app extensions: scripts/bundle.sh wraps this binary in an .appex.
        .executableTarget(name: "FeatherviewThumbnail", dependencies: ["FeatherviewCore"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]),
        // Quick Look previews (Space); wrapped in an .appex by scripts/bundle.sh like the thumbnails.
        .executableTarget(name: "FeatherviewPreview", dependencies: ["FeatherviewCore"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-e", "-Xlinker", "_NSExtensionMain"])]),
        .executableTarget(name: "FeatherviewBench", dependencies: ["FeatherviewCore", "FeatherviewPhotos"]),
        .executableTarget(name: "FeatherviewDMG", dependencies: ["FeatherviewCore"]),
        .testTarget(name: "FeatherviewCoreTests", dependencies: ["FeatherviewCore", "FeatherviewJXL"]),
        .testTarget(name: "FeatherviewBenchTests", dependencies: ["FeatherviewBench"]),
        .testTarget(name: "FeatherviewPhotosTests", dependencies: ["FeatherviewPhotos"]),
    ],
    cxxLanguageStandard: .cxx17
)
