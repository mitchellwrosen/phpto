#!/bin/sh

set -e

./build.sh && ./phpto "$@"
