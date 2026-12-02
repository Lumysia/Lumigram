load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "LumigramCore",
    module_name = "LumigramCore",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//Lumigram/LumigramBase:LumigramBase",
        "//Lumigram/LumigramText:LumigramText",
    ],
    visibility = [
        "//visibility:public",
    ],
)
