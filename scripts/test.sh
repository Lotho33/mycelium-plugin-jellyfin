#!/usr/bin/env bash
# Runs the plugin's tests (tests/*.lua) with mycelium's plugintest: the real
# mycelium.* SDK, network answered by the routes each test declares.
#   MYCELIUM_CORE=/path/to/mycelium scripts/test.sh [tests/x_test.lua ...]
# Without MYCELIUM_CORE a shallow clone of github.com/Lotho33/mycelium is used.
# Each test file gets a fresh copy of the plugin: a run leaves cache files
# (mycelium.cache on disk) in the plugin folder that would leak into the next.
set -euo pipefail
here="$(cd "$(dirname "$0")/.." && pwd)"
core="${MYCELIUM_CORE:-}"
tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
if [[ -z "$core" ]]; then
  git clone -q --depth 1 https://github.com/Lotho33/mycelium.git "$tmp/core"
  core="$tmp/core"
fi
(cd "$core" && CGO_ENABLED=0 go build -o "$tmp/plugintest" ./cmd/plugintest)
files=("$@"); [[ ${#files[@]} -gt 0 ]] || files=("$here"/tests/*_test.lua)
fail=0
for t in "${files[@]}"; do
  rm -rf "$tmp/plugin" && mkdir "$tmp/plugin"
  cp "$here"/manifest.yaml "$here"/*.lua "$here"/icon.svg "$tmp/plugin/"
  "$tmp/plugintest" -plugin "$tmp/plugin" \
    -set jellyfin_url=http://jf.test -set jellyfin_api_key=K "$(cd "$(dirname "$t")" && pwd)/$(basename "$t")" || fail=1
done
exit $fail
