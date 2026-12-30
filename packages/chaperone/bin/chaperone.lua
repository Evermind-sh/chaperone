#!/usr/bin/env lua
-- The chaperone runner: `chaperone run`, `chaperone replay`, `chaperone agent` (chaperone.cli).
os.exit(require("chaperone.cli").main(arg))
