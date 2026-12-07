#!/bin/sh
# Builds the program. Usage: ./build.sh [output]   (default output: phpto)

set -e

out="${1:-phpto}"
dir=$(mktemp -d)
trap 'rm -rf "$dir"' EXIT

smolang c main.smol > "$dir/main.c"
clang -fobjc-arc -Wall -O2 -march=native -ffp-contract=off -fno-strict-aliasing -Wl,-stack_size,0x20000000 \
    -framework Cocoa -framework QuartzCore platform_macos.m "$dir/main.c" -o "$out" -lm
