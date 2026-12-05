load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "LumigramHooks",
    module_name = "LumigramHooks",
    package_name = "Lumigram",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Lumigram/LumigramBase:LumigramBase",
    ],
    visibility = [
        "//visibility:public",
    ],
)
