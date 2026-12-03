#!/usr/bin/env bash

set -euo pipefail

configuration="${1:-Release}"
script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
plugin_root="$(cd "${script_dir}/.." && pwd)"
configuration_dir="$(printf '%s' "${configuration}" | tr '[:upper:]' '[:lower:]')"
build_dir="${plugin_root}/build/web-wasm-emscripten/${configuration_dir}"
asset_dir="${plugin_root}/assets/web"

for command_name in emcmake cmake ninja; do
  if ! command -v "${command_name}" >/dev/null 2>&1; then
    echo "Required command '${command_name}' is not available." >&2
    exit 1
  fi
done

build_variant() {
  local name="$1" webgpu="$2"
  local directory="${build_dir}/${name}"
  emcmake cmake \
    -G Ninja \
    -S "${plugin_root}/web" \
    -B "${directory}" \
    -DCMAKE_BUILD_TYPE="${configuration}" \
    -DFLUTTER_WHISPER_WEBGPU="${webgpu}"

  cmake --build "${directory}" --config "${configuration}" --parallel

  install -m 0644 "${directory}/${name}.js" "${asset_dir}/${name}.js"
  install -m 0644 "${directory}/${name}.wasm" "${asset_dir}/${name}.wasm"
}

build_variant flutter_whisper OFF
build_variant flutter_whisper_webgpu ON

echo "WebAssembly artifacts copied to ${asset_dir}"
