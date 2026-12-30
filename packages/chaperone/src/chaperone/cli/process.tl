-- One spec file's LÖVE process for the chaperone runner, watched for progress and killed when it hangs. On macOS and
-- Linux it goes through `sh`, so the rock needs no C module: started in the background with its output in a log file,
-- its pid and exit code written to files beside it. On Windows chaperone.cli.windows starts it (Proc is the same).
--
-- A process is killed when it stops advancing, not when it is slow: with CHAPERONE_HEARTBEAT=1 the driver writes a
-- heartbeat to stderr every 120 frames, so a log that stops growing for `stall` seconds belongs to a spec that steps
-- no frames (a loop that never yields, a process blocked on a pipe). `wall` is the backstop for one that keeps stepping
-- forever. On a busy machine a spec only gets slower, which neither limit punishes.
local shell = require("chaperone.shell")

local record process
	HEARTBEAT: string

	-- A started process, on any system: where its output goes, how it has gone so far, and how to ask whether it
	-- finished (its exit code, or nil) and to kill it.
	record Proc
		log: string
		started: number
		progress: number
		size: integer
		killed: string
		finished: function(): integer
		kill: function()
	end
end

-- The heartbeat the driver writes (chaperone.host), removed from the output a person reads.
process.HEARTBEAT = "\0e2e-alive\n"

-- `env` and `argv` as one `sh` command: `env VAR='value' … 'arg' 'arg' …`, every word quoted, variables in sorted
-- order. Through `env` so the command can follow `exec`, which takes no assignments.
function process.command(env: {string: string}, argv: {string}): string
	local words: {string} = { "env" }
	local names: {string} = {}
	for k in pairs(env) do
		names[#names + 1] = k
	end
	table.sort(names)
	for _, k in ipairs(names) do
		assert(k:match("^[%a_][%w_]*$"), "not an environment variable name: " .. k)
		words[#words + 1] = k .. "=" .. shell.quote_sh(env[k])
	end
	for _, a in ipairs(argv) do
		words[#words + 1] = shell.quote_sh(a)
	end
	return table.concat(words, " ")
end

local function size_of(path: string): integer
	local f = io.open(path, "rb")
	if not f then
		return 0
	end
	local n = f:seek("end")
	f:close()
	return n
end

local function read(path: string): string
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local text = f:read("*a")
	f:close()
	return text
end

-- Starts `command` (process.command) in the background through `sh`, its output into `<base>.log`, its pid and exit
-- code into files beside it; `now` is the time it starts.
function process.start(base: string, command: string, now: number): process.Proc
	local pid_file, status_file = base .. ".pid", base .. ".status"
	os.remove(status_file)
	local log = base .. ".log"
	-- `exec` keeps the child's pid the one written, so a kill reaches LÖVE itself rather than a shell around it
	local script = ("(exec %s) > %s 2>&1 < /dev/null & echo $! > %s; wait $!; echo $? > %s"):format(
		command,
		shell.quote_sh(log),
		shell.quote_sh(pid_file),
		shell.quote_sh(status_file)
	)
	-- the outer shell's own stderr (its "Killed" notice when a stalled process is killed) is not the spec's output
	os.execute("sh -c " .. shell.quote_sh(script) .. " 2>/dev/null &")
	return {
		log = log,
		started = now,
		progress = now,
		size = 0,
		finished = function(): integer
			local status = read(status_file)
			if status and status:match("%d+") then
				return math.floor(tonumber(status:match("%d+")) as number)
			end
			return nil
		end,
		kill = function()
			local pid = read(pid_file)
			if pid and pid:match("^%s*%d+%s*$") then
				os.execute("kill -9 " .. pid:match("%d+") .. " 2>/dev/null")
			end
		end,
	}
end

-- The exit code once `p` has finished, else nil. Kills it first when it went `stall` seconds without output or ran
-- `wall` seconds in all, noting why in `p.killed`.
function process.poll(p: process.Proc, now: number, stall: number, wall: number): integer
	local code = p.finished()
	if code then
		return code
	end
	local size = size_of(p.log)
	if size ~= p.size then
		p.size, p.progress = size, now
	end
	if not p.killed then
		if now - p.progress > stall then
			p.killed = ("killed after %d s without a frame (limit %d s)"):format(
				math.floor(now - p.progress),
				math.floor(stall)
			)
		elseif now - p.started > wall then
			p.killed = ("killed after %d s (limit %d s)"):format(math.floor(now - p.started), math.floor(wall))
		end
		if p.killed then
			p.kill()
		end
	end
	return nil
end

-- What `p` printed, without heartbeats, plus why it was killed.
function process.output(p: process.Proc): string
	local text = (read(p.log) or ""):gsub("%z[^\n]*\n", "")
	if p.killed then
		text = text .. "\nchaperone: " .. p.killed .. "\n"
	end
	return text
end

-- os.execute's answer as an exit code: LuaJIT and Lua 5.1 return the wait status as one number, 5.2 and later
-- true or nil, then "exit" or "signal", then the code.
function process.exit_code(ok: any, how?: any, code?: any): integer
	if type(ok) == "number" then
		local n = ok as integer
		return n > 255 and math.floor(n / 256) or n
	end
	if how == "exit" then
		return code as integer
	end
	return 1
end

-- Runs `command` in the foreground with this process's stdin and stdout (an agent run talks over them), returning
-- its exit code.
function process.run(command: string): integer
	return process.exit_code(os.execute(command) as (any, any, any))
end

return process
