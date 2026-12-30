-- What the chaperone runner asks of the machine it runs on, so the runner itself is the same everywhere and a spec can
-- stand in for any part: chaperone.cli.posix answers it through `sh` on macOS and Linux, chaperone.cli.windows through
-- kernel32 on Windows.
local type process = require("chaperone.cli.process")

local record system
	record System
		-- Seconds on a monotonic-enough clock, and a pause of that many.
		now: function(): number
		sleep: function(seconds: number)
		print: function(text: string)
		getenv: function(name: string): string
		-- Where this module was loaded from (package.searchpath's answer for "chaperone"), to put on LUA_PATH.
		home: string

		-- Whether this is Windows, where a path may also use "\\" between its parts.
		windows: boolean
		-- The folder the runner was started in, with "/" between its parts on every system.
		cwd: function(): string
		-- Whether `path` starts from a root ("/x", "C:/x", "//server/x") rather than the current folder.
		is_absolute: function(path: string): boolean
		-- Whether anything is at `path`.
		exists: function(path: string): boolean
		-- The names in the folder `dir`, or none.
		list: function(dir: string): {string}
		-- Makes the folder `path` and every missing one above it.
		mkdir: function(path: string)
		-- Deletes `path`, a folder with everything in it.
		remove: function(path: string)
		-- Makes the folder `dir` if missing and deletes everything in it but the entry named `keep`.
		empty: function(dir: string, keep?: string)
		-- How many cores the machine has and its load average (0 where there is none).
		machine: function(): integer, number
		-- Whether this process runs translated under Rosetta on Apple Silicon.
		translated: function(): boolean
		-- The LÖVE executable to run for `love` (the --love option, $CHAPERONE_LOVE or "love").
		find_love: function(love: string): string

		-- Starts `argv` with `env` added to this process's environment, in the background, its output into
		-- `<base>.log`; `now` is when it starts.
		start: function(base: string, env: {string: string}, argv: {string}, now: number): process.Proc
		-- The exit code once `p` finished, else nil; kills it first when it went `stall` seconds without output or ran
		-- `wall` seconds in all (process.poll).
		poll: function(p: process.Proc, now: number, stall: number, wall: number): integer
		-- Runs `argv` with `env` added in the foreground, with this process's stdin and stdout; its exit code.
		run: function(env: {string: string}, argv: {string}): integer
	end
end

return system
