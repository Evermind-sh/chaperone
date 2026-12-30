#!/usr/bin/env bash
# Installs the pinned Lua tools into lua_modules/ (a LuaRocks tree for this checkout): tl (the Teal compiler), busted
# (the unit specs), luacov and cluacov (the coverage gate), and the rock's one dependency, lua-acp-client. Needs luajit
# and luarocks on the PATH; `love` and ffmpeg are needed only to run e2e specs and recordings. Safe to run again: a rock
# already at its version is skipped.
set -euo pipefail
cd "$(dirname "$0")/.."
for tool in luajit luarocks; do
  command -v "$tool" > /dev/null || {
    echo "setup: $tool is not on the PATH" >&2
    exit 1
  }
done
luajit_dir="$(dirname "$(dirname "$(command -v luajit)")")"
luarocks="luarocks --tree lua_modules --lua-version 5.1 --lua-dir $luajit_dir"
rock() {
  $luarocks show "$1" 2> /dev/null | grep -q "^$1 $2" && return
  $luarocks install "$1" "$2"
}
rock tl 0.24.8
rock busted 2.3.0
rock luacov 0.17.0
# the rock's one dependency (tools/pack.lua), for `chaperone agent --agent` and its specs
rock lua-acp-client 0.1.0
rock cluacov 1.0.0 || echo "setup: cluacov did not build; coverage uses LuaCov's slower Lua hook" >&2
command -v love > /dev/null || echo "setup: love (LÖVE 11.5) is not on the PATH; e2e specs need it" >&2
echo "setup: done"
