#!/bin/sh

set -e

clang -fobjc-arc -Wall -framework Cocoa -framework QuartzCore platform_macos.m main.c -o phpto
