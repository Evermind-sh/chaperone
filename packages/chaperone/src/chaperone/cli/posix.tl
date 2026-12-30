-- The runner's machine on macOS and Linux (chaperone.cli.system): `sh` and the usual commands (test, ls, mkdir, find,
-- rm, sysctl or nproc), so the rock needs no C module.
local plan = require("chaperone.cli.plan")
local process = require("chaperone.cli.process")
local shell = require("chaperone.shell")
local type system = require("chaperone.cli.system")

local record posix
end

local q = shell.quote_sh

-- A command's whole output, or "" when it fails.
local function capture(command: string): string
	local p = assert(io.popen(command .. " 2>/dev/null"))
	local text = p:read("*a")
	p:close()
	return text
end

local function execute(command: string): boolean
	local ok = os.execute(command) as any
	return ok == true or ok == 0
end

-- The machine, with `home` where chaperone was loaded from.
function posix.system(home: string): system.System
	local sys: system.System
	sys = {
		now = function(): number
			-- os.time has whole seconds only; `date +%s.%N` has more on Linux, and GNU-less macOS gives "%N" back
			local text = capture("date +%s.%N")
			return tonumber(text:match("^(%d+%.%d+)")) or tonumber(text:match("^(%d+)")) or os.time()
		end,
		sleep = function(seconds: number)
			os.execute(("sleep %.2f"):format(seconds))
		end,
		print = print,
		getenv = os.getenv,
		home = home,
		windows = false,
		cwd = function(): string
			return sys.getenv("PWD") or (capture("pwd"):gsub("%s+$", ""))
		end,
		is_absolute = function(path: string): boolean
			return path:sub(1, 1) == "/"
		end,
		exists = function(path: string): boolean
			return execute("test -e " .. q(path))
		end,
		list = function(dir: string): {string}
			local names: {string} = {}
			for name in capture("ls " .. q(dir)):gmatch("[^\n]+") do
				names[#names + 1] = name
			end
			return names
		end,
		mkdir = function(path: string)
			execute("mkdir -p " .. q(path))
		end,
		remove = function(path: string)
			execute("rm -rf " .. q(path))
		end,
		empty = function(dir: string, keep?: string)
			local spare = keep and (" ! -name " .. q(keep)) or ""
			execute(
				("mkdir -p %s && find %s -mindepth 1 -maxdepth 1%s -exec rm -rf {} +"):format(q(dir), q(dir), spare)
			)
		end,
		machine = function(): integer, number
			return plan.machine(
				capture("sysctl -n hw.ncpu || nproc"),
				capture("sysctl -n vm.loadavg || cat /proc/loadavg")
			)
		end,
		translated = function(): boolean
			return capture("sysctl -n sysctl.proc_translated"):match("^1") ~= nil
		end,
		find_love = function(exe: string): string
			return exe
		end,
		start = function(base: string, env: {string: string}, argv: {string}, now: number): process.Proc
			return process.start(base, process.command(env, argv), now)
		end,
		poll = process.poll,
		run = function(env: {string: string}, argv: {string}): integer
			return process.run(process.command(env, argv))
		end,
	}
	return sys
end

return posix
