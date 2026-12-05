load("@build_bazel_rules_swift//swift:swift.bzl", "swift_library")
load("@rules_cc//cc:objc_library.bzl", "objc_library")

objc_library(
    name = "LumigramUIRegistration",
    srcs = [
        "Registration/LumigramUIRegistration.m",
    ],
    alwayslink = True,
)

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
        "//Lumigram/LumigramHooks:LumigramHooks",
        "//Lumigram/LumigramUIHooks:LumigramUIHooks",
        "//Lumigram/LumigramBase:LumigramBase",
        "//Lumigram/LumigramText:LumigramText",
        ":LumigramUIRegistration",
    ],
    visibility = [
        "//visibility:public",
    ],
)
