#!/bin/sh
# Runs the TarnFSKit tests in Docker, so no Mac is needed. Extra arguments go to `swift test`.
set -eu

image=swift:6.1
root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
cache=$HOME/.cache/tarnfs-kit-tests
mkdir -p "$cache/home"

docker run --rm --memory 3g --cpus 3 --user "$(id -u):$(id -g)" \
    -e HOME=/cache/home \
    -v "$cache:/cache" \
    -v "$root/TarnFSKit:/kit" \
    "$image" swift test -j 2 --package-path /kit --scratch-path /cache/build "$@"
