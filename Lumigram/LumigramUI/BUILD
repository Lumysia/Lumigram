load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")

swift_library(
    name = "LumigramUI",
    module_name = "LumigramUI",
    srcs = glob([
        "Sources/**/*.swift",
    ]),
    copts = [
        "-warnings-as-errors",
    ],
    deps = [
        "//submodules/SSignalKit/SwiftSignalKit:SwiftSignalKit",
        "//submodules/Display:Display",
        "//submodules/UIKitRuntimeUtils:UIKitRuntimeUtils",
        "//submodules/TelegramPresentationData:TelegramPresentationData",
        "//submodules/ItemListUI:ItemListUI",
        "//submodules/AccountContext:AccountContext",
        "//submodules/TelegramUIPreferences:TelegramUIPreferences",
        "//submodules/PresentationDataUtils:PresentationDataUtils",
        "//submodules/TextFormat:TextFormat",
        "//submodules/SettingsUI:SettingsUI",
        "//submodules/TelegramCore:TelegramCore",
        "//submodules/TelegramStringFormatting:TelegramStringFormatting",
        "//submodules/ContextUI:ContextUI",
        "//submodules/ChatPresentationInterfaceState:ChatPresentationInterfaceState",
        "//submodules/AppBundle:AppBundle",
        "//submodules/AsyncDisplayKit:AsyncDisplayKit",
        "//submodules/QrCodeUI:QrCodeUI",
        "//submodules/UndoUI:UndoUI",
        "//submodules/OverlayStatusController:OverlayStatusController",
        "//Lumigram/LumigramPGP:LumigramPGP",
        "//Lumigram/LumigramCore:LumigramCore",
        "//Lumigram/LumigramBase:LumigramBase",
        "//Lumigram/LumigramText:LumigramText",
    ],
    visibility = [
        "//visibility:public",
    ],
)
