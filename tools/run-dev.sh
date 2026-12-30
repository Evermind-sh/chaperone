#!/usr/bin/env bash
# The chaperone runner from this checkout's build (dist/), not an installed rock: `tools/run-dev.sh run --game …`.
set -euo pipefail
src="dist/packages/chaperone/src"
LUA_PATH="$src/?.lua;$src/?/init.lua;;" exec luajit packages/chaperone/bin/chaperone.lua "$@"
