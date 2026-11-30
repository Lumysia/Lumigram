"""Builds a Rust static library with fat LTO, whatever the rest of the build uses.

Every Rust static library carries its own copy of std and of a panic runtime, and those symbols have the same
names in every library. Telegram's Rust libraries use panic=abort; linked next to them, ours could end up calling
their abort runtime, and `catch_unwind` would silently stop working. With fat LTO rustc merges the library into one
object and keeps only its C functions global, so ours keeps its own runtime.
"""

load("@rules_cc//cc/common:cc_info.bzl", "CcInfo")

def _fat_lto_impl(settings, attr):
    return {"@rules_rust//rust/settings:lto": "fat"}

_fat_lto = transition(
    implementation = _fat_lto_impl,
    inputs = [],
    outputs = ["@rules_rust//rust/settings:lto"],
)

def _lto_static_library_impl(ctx):
    library = ctx.attr.library[0]
    return [library[CcInfo], library[DefaultInfo]]

lto_static_library = rule(
    implementation = _lto_static_library_impl,
    attrs = {
        "library": attr.label(cfg = _fat_lto, mandatory = True, providers = [CcInfo]),
    },
)
