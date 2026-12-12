#!/bin/sh
# Builds the program. Usage: [PLATFORM=macos] ./build.sh [output]   (default output: phpto)

set -e

out="${1:-phpto}"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

# The platform file: platform_metal.m, or, with PLATFORM=macos, platform_macos.m (Core Animation).
platform="platform_${PLATFORM:-metal}.m"

smolang c . > "$dir/main.c"
clang -fobjc-arc -Wall -O2 -march=native -ffp-contract=off -fno-strict-aliasing -Wl,-stack_size,0x20000000 \
    -framework Cocoa -framework QuartzCore -framework Metal "$platform" "$dir/main.c" -o "$out" -lm
