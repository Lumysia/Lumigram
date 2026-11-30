#!/bin/bash
# Usage: isolate.sh LLVM_NM LLVM_OBJCOPY IN.a OUT.a
#
# IN.a is our fat-LTO Rust archive: one object with all of our code and std, plus compiler-builtins members.
# rustc leaves a few std symbols global in that object, which other Rust libraries in the app define too. The
# personality routine becomes a weak definition: every copy is the same std code, and an image may have only three
# personality routines (compact unwind), so all Rust code shares one. The others are renamed. Then the build fails
# unless nothing else outside the C API is global and the panic runtime is our own.
set -euo pipefail
nm="$1" objcopy="$2" in="$3" out="$4"
map="$out.map"

# Symbols of our own object in archive $1, with llvm-nm flags $2...
ours() {
    "$nm" -A "${@:2}" --format=just-symbols "$1" 2>/dev/null | sed -n 's/^[^:]*:lumigram_pgp[^:]*: //p'
}

weaken=""
while read -r symbol; do
    case "$symbol" in
        lumigram_pgp_call | _lumigram_pgp_call | lumigram_pgp_free | _lumigram_pgp_free) ;;
        rust_eh_personality | _rust_eh_personality) weaken="$symbol" ;;
        _*) echo "$symbol _lumigram_pgp_private_$(printf '%s' "$symbol" | cksum | cut -d' ' -f1)" ;;
        *) echo "$symbol lumigram_pgp_private_$(printf '%s' "$symbol" | cksum | cut -d' ' -f1)" ;;
    esac
done < <(ours "$in" --defined-only --extern-only) > "$map"
if [ -z "$weaken" ]; then
    echo "isolate.sh: rust_eh_personality not found in $in" >&2
    exit 1
fi

"$objcopy" --redefine-syms="$map" --weaken-symbol="$weaken" "$in" "$out"
rm "$map"

unexpected="$(ours "$out" --defined-only --extern-only | grep -v -E '^_?(lumigram_pgp_call|lumigram_pgp_free|lumigram_pgp_private_[0-9]+|rust_eh_personality)$' || true)"
if [ -n "$unexpected" ]; then
    echo "isolate.sh: unexpected global symbols: $unexpected" >&2
    exit 1
fi
if ours "$out" --undefined-only | grep -q -E 'rust_start_panic|rust_panic_cleanup'; then
    echo "isolate.sh: the panic runtime would come from another library" >&2
    exit 1
fi
if [ -z "$(ours "$out" --defined-only --extern-only)" ]; then
    echo "isolate.sh: lumigram_pgp object not found in $in" >&2
    exit 1
fi
