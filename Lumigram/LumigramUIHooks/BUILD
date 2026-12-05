load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "LumigramUIHooks",
    module_name = "LumigramUIHooks",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/Display:Display",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/AccountContext:AccountContext",
        "//submodules/ContextUI:ContextUI",
        "//submodules/ChatPresentationInterfaceState:ChatPresentationInterfaceState",
        "//Lumigram/LumigramBase:LumigramBase",
        "//Lumigram/LumigramHooks:LumigramHooks",
    ],
    visibility = [
        "//visibility:public",
    ],
)
