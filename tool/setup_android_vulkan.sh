#!/usr/bin/env bash
set -euo pipefail

if [[ $# != 1 || $1 != /* ]]; then
  echo "Usage: bash tool/setup_android_vulkan.sh /absolute/install/prefix" >&2
  exit 2
fi

prefix="$1"
work="$prefix/.build"
mkdir -p "$work"
tag=vulkan-sdk-1.4.321.0

for project in Vulkan-Headers SPIRV-Headers; do
  if [[ ! -d "$work/$project/.git" ]]; then
    git clone --depth 1 --branch "$tag" "https://github.com/KhronosGroup/$project.git" "$work/$project"
  fi
  cmake -S "$work/$project" -B "$work/$project-build" -DCMAKE_INSTALL_PREFIX="$prefix"
  cmake --install "$work/$project-build"
done
