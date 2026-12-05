load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "LumigramCoreRegistration",
    srcs = [
        "Registration/LumigramCoreRegistration.m",
    ],
    alwayslink = True,
)

swift_library(
    name = "LumigramCore",
    module_name = "LumigramCore",
    package_name = "Lumigram",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Lumigram/LumigramBase:LumigramBase",
        "//Lumigram/LumigramHooks:LumigramHooks",
        "//Lumigram/LumigramText:LumigramText",
        ":LumigramCoreRegistration",
    ],
    visibility = [
        "//visibility:public",
    ],
)
