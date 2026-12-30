#!/usr/bin/env bash
# The chaperone runner from this checkout's build (dist/), not an installed rock: `tools/run-dev.sh run --game …`.
set -euo pipefail
src="dist/packages/chaperone/src"
# lua_modules/ has the rock's dependency, lua-acp-client (tools/setup.sh)
rocks="lua_modules/share/lua/5.1"
LUA_PATH="$src/?.lua;$src/?/init.lua;$rocks/?.lua;$rocks/?/init.lua;;" exec luajit packages/chaperone/bin/chaperone.lua "$@"
