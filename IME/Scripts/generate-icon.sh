#!/usr/bin/env bash
# Writes the input mode icon into a bundle Resources directory.
#
# Usage: Scripts/generate-icon.sh /path/to/Contents/Resources
set -euo pipefail

PROJECT_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
RESOURCES_DIR="${1:?usage: Scripts/generate-icon.sh RESOURCES_DIR}"
mkdir -p "$RESOURCES_DIR"

TEMP_DIRECTORY="$(mktemp -d -t keyi-icon)"
trap 'rm -rf "$TEMP_DIRECTORY"' EXIT
swiftc "$PROJECT_ROOT/Scripts/generate-icon.swift" -o "$TEMP_DIRECTORY/generate-icon"
"$TEMP_DIRECTORY/generate-icon" "$RESOURCES_DIR"
