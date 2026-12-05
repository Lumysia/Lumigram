load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@rules_cc//cc:cc_import.bzl", "cc_import")
load("@rules_cc//cc:objc_library.bzl", "objc_library")
load("@rules_rust//rust:defs.bzl", "rust_static_library")
load(":lto.bzl", "lto_static_library")

# panic=unwind, unlike Telegram's own Rust libraries: every incoming encrypted message is parsed automatically,
# and lib.rs catches panics so a malformed message is an error instead of a crash (of the app or the
# notification extension). lto.bzl and isolate.sh keep that working next to Telegram's panic=abort libraries.
rust_static_library(
    name = "lumigram_pgp_rust",
    crate_name = "lumigram_pgp",
    crate_root = "rust/src/lib.rs",
    srcs = glob(["rust/src/**/*.rs"]),
    edition = "2024",
    rustc_flags = [
        "-Copt-level=z",
        "-Ccodegen-units=1",
        "-Cpanic=unwind",
    ],
    tags = ["manual"],
    deps = [
        "@lumigram_pgp_crates//:aes-gcm",
        "@lumigram_pgp_crates//:hkdf",
        "@lumigram_pgp_crates//:hmac",
        "@lumigram_pgp_crates//:pgp",
        "@lumigram_pgp_crates//:rand",
        "@lumigram_pgp_crates//:serde",
        "@lumigram_pgp_crates//:serde_json",
        "@lumigram_pgp_crates//:sha2",
        "@lumigram_pgp_crates//:x25519-dalek",
        "@lumigram_pgp_crates//:zeroize",
    ],
)

lto_static_library(
    name = "lumigram_pgp_lto",
    library = ":lumigram_pgp_rust",
    tags = ["manual"],
)

config_setting(
    name = "exec_macos_arm64",
    constraint_values = [
        "@platforms//os:macos",
        "@platforms//cpu:arm64",
    ],
)

config_setting(
    name = "exec_macos_x86_64",
    constraint_values = [
        "@platforms//os:macos",
        "@platforms//cpu:x86_64",
    ],
)

alias(
    name = "llvm_tools",
    actual = select({
        ":exec_macos_arm64": "@lumigram_pgp_llvm_tools_aarch64_apple_darwin//:tools",
        ":exec_macos_x86_64": "@lumigram_pgp_llvm_tools_x86_64_apple_darwin//:tools",
    }),
)

genrule(
    name = "lumigram_pgp_isolated",
    srcs = [":lumigram_pgp_lto"],
    outs = ["liblumigram_pgp_isolated.a"],
    cmd = "$(location isolate.sh) $(location :llvm_nm) $(location :llvm_objcopy) $(location :lumigram_pgp_lto) $@",
    tools = [
        "isolate.sh",
        ":llvm_nm",
        ":llvm_objcopy",
        ":llvm_tools",
    ],
)

[
    alias(
        name = tool,
        actual = select({
            ":exec_macos_arm64": "@lumigram_pgp_llvm_tools_aarch64_apple_darwin//:" + tool,
            ":exec_macos_x86_64": "@lumigram_pgp_llvm_tools_x86_64_apple_darwin//:" + tool,
        }),
    )
    for tool in ["llvm_nm", "llvm_objcopy"]
]

cc_import(
    name = "lumigram_pgp_archive",
    static_library = ":lumigram_pgp_isolated",
)

objc_library(
    name = "LumigramPGPCore",
    module_name = "LumigramPGPCore",
    enable_modules = True,
    hdrs = ["include/LumigramPGPCore.h"],
    includes = ["include"],
    sdk_frameworks = ["Security"],
    deps = [":lumigram_pgp_archive"],
)

swift_library(
    name = "LumigramPGP",
    module_name = "LumigramPGP",
    srcs = glob(["Sources/**/*.swift"]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        ":LumigramPGPCore",
        "//Lumigram/LumigramCore:LumigramCore",
        "//Lumigram/LumigramHooks:LumigramHooks",
        "//Lumigram/LumigramBase:LumigramBase",
        "//Lumigram/LumigramText:LumigramText",
    ],
    visibility = [
        "//visibility:public",
    ],
)
