#!/bin/sh
# Regenerates TarnFSKit/Sources/TarnFSKit/Generated from the server's OpenAPI spec, in Docker.
# The spec is read from $TARNFS_OPENAPI, or ../server/openapi.json. It belongs to the private
# server repo: it is only mounted read-only and must never be copied into this repo.
set -eu

# Builds with Swift 6.1 and writes only Types.swift and Client.swift; 1.13 splits the types into more files.
version=1.12.2
image=swift:6.1

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
spec=${TARNFS_OPENAPI:-$root/../server/openapi.json}
if [ ! -f "$spec" ]; then
    echo "generate-api: no spec at $spec (set TARNFS_OPENAPI)" >&2
    exit 1
fi
spec=$(CDPATH= cd -- "$(dirname -- "$spec")" && pwd)/$(basename -- "$spec")
cache=$HOME/.cache/tarnfs-openapi-generator
mkdir -p "$cache/home" "$root/TarnFSKit/Sources/TarnFSKit/Generated"

docker run --rm --memory 3g --cpus 3 --user "$(id -u):$(id -g)" \
    -e HOME=/cache/home -e VERSION="$version" \
    -v "$cache:/cache" \
    -v "$root/TarnFSKit:/kit" \
    -v "$spec:/spec/openapi.json:ro" \
    "$image" sh -euc '
        source=/cache/source-$VERSION
        if [ ! -d "$source" ]; then
            rm -rf "$source.partial"
            git -c advice.detachedHead=false clone --quiet --depth 1 --branch "$VERSION" \
                https://github.com/apple/swift-openapi-generator "$source.partial"
            mv "$source.partial" "$source"
        fi
        swift build -j 2 --package-path "$source" --scratch-path "/cache/build-$VERSION" \
            --product swift-openapi-generator
        "/cache/build-$VERSION/debug/swift-openapi-generator" generate \
            --config /kit/openapi-generator-config.yaml \
            --output-directory /kit/Sources/TarnFSKit/Generated \
            /spec/openapi.json
    '
