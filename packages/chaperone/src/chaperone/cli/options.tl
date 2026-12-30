-- The `chaperone` command line: which command, the folders it works in, and what each LÖVE process is told.
local record options
	USAGE: string

	enum Command
		"run"
		"replay"
		"agent"
		"help"
		"version"
	end

	record Options
		command: Command
		-- The game folder `love` runs (with main.lua), default ".".
		game: string
		-- The folder of compiled spec files (`*_e2e.lua`), default "<game>/e2e".
		specs: string
		-- Where goldens live, one folder per spec file, default "<specs>/__snapshots__".
		snapshots: string
		-- Where reports, failed screenshots and recordings go, default ".chaperone".
		out: string
		-- Spec names to run (every spec when empty); for `replay`, the recording; for `agent`, the run file.
		files: {string}
		grep: string
		update_snapshots: boolean
		save_screenshots: boolean
		headed: boolean
		workers: integer
		record: boolean
		record_frames: boolean
		skip_draw: boolean
		config: string
		seed: integer
		clock: number
		timeout: number
		-- The LÖVE executable, default $CHAPERONE_LOVE or "love".
		love: string
		-- Seconds a process may go without a frame, and in all, before it is killed.
		stall: number
		wall: number
	end
end

options.USAGE = [[
Usage: chaperone <command> [options]

Commands:
  run [spec ...]         Run the game's e2e specs (every *_e2e.lua in the specs folder, or the named ones)
  replay <file>          Replay a recording of real play (CHAPERONE_RECORD=1) as one test
  agent <run.json>       Let an outside process play the game over stdin and stdout
  help, version

Options:
  --game <dir>           The game folder love runs (default .)
  --specs <dir>          Compiled spec files, *_e2e.lua (default <game>/e2e)
  --snapshots <dir>      Goldens, one folder per spec file (default <specs>/__snapshots__)
  --out <dir>            Reports, failed screenshots and recordings (default .chaperone)
  --grep <text>          Only tests whose full title contains this
  --update-snapshots     Write screenshots as the new goldens
  --save-screenshots     Keep each screenshot beside the report and compare none
  --headed               Show the window instead of drawing offscreen
  --workers <n>          Processes at once (default: free cores, at least 2)
  --record               Record each test's video and timeline (needs ffmpeg on the PATH)
  --record-frames        With --record, a PNG sequence per test instead of an MP4
  --skip-draw            Draw only the frames a test screenshots
  --config <module>      The project config module (default e2e.config when it exists)
  --seed <n>, --clock <seconds since the epoch>, --timeout <game seconds>
  --love <command>       The LÖVE executable (default $CHAPERONE_LOVE or love)
  --stall <seconds>      Kill a spec process that steps no frame for this long (default 600)
  --wall <seconds>       Kill a spec process that runs this long in all (default 7200)
]]

local VALUE: {string: string} = {
	["--game"] = "string",
	["--specs"] = "string",
	["--snapshots"] = "string",
	["--out"] = "string",
	["--grep"] = "string",
	["--config"] = "string",
	["--love"] = "string",
	["--workers"] = "integer",
	["--seed"] = "integer",
	["--clock"] = "number",
	["--timeout"] = "number",
	["--stall"] = "number",
	["--wall"] = "number",
}

local FLAG: {string: boolean} = {
	["--update-snapshots"] = true,
	["--save-screenshots"] = true,
	["--headed"] = true,
	["--record"] = true,
	["--record-frames"] = true,
	["--skip-draw"] = true,
}

local COMMANDS: {string: options.Command} = {
	run = "run",
	replay = "replay",
	agent = "agent",
	help = "help",
	["--help"] = "help",
	["-h"] = "help",
	version = "version",
	["--version"] = "version",
}

-- `argv` (without the program name) as Options, or nil and why not. `env` reads the environment (os.getenv).
function options.parse(argv: {string}, env: function(string): string): options.Options, string
	local o: options.Options = { files = {}, stall = 600, wall = 7200 }
	local raw: {string: any} = {}
	local i = 1
	while i <= #argv do
		local a = argv[i]
		if not o.command then
			local c = COMMANDS[a]
			if not c then
				return nil, ("unknown command %q"):format(a)
			end
			o.command = c
		elseif FLAG[a] then
			raw[a:sub(3)] = true
		elseif VALUE[a] then
			local v = argv[i + 1]
			if v == nil then
				return nil, a .. " needs a value"
			end
			if VALUE[a] ~= "string" then
				local n = tonumber(v)
				if not n or (VALUE[a] == "integer" and n % 1 ~= 0) then
					return nil, ("%s takes a number, not %q"):format(a, v)
				end
				raw[a:sub(3)] = n
			else
				raw[a:sub(3)] = v
			end
			i = i + 1
		elseif a:sub(1, 2) == "--" then
			return nil, ("unknown option %q"):format(a)
		else
			o.files[#o.files + 1] = a
		end
		i = i + 1
	end
	o.command = o.command or "help"
	if (o.command == "replay" or o.command == "agent") and #o.files ~= 1 then
		return nil, ("%s takes one file"):format(o.command)
	end
	local function strip(dir: string): string
		return (dir:gsub("(.)/+$", "%1"))
	end
	o.game = strip(raw.game as string or ".")
	o.specs = strip(raw.specs as string or (o.game .. "/e2e"))
	o.snapshots = strip(raw.snapshots as string or (o.specs .. "/__snapshots__"))
	o.out = strip(raw.out as string or ".chaperone")
	o.grep = raw.grep as string
	o.config = raw.config as string
	o.love = raw.love as string or env("CHAPERONE_LOVE") or "love"
	o.workers = raw.workers as integer
	o.seed = raw.seed as integer
	o.clock = raw.clock as number
	o.timeout = raw.timeout as number
	o.stall = raw.stall as number or o.stall
	o.wall = raw.wall as number or o.wall
	o.update_snapshots = raw["update-snapshots"] == true
	o.save_screenshots = raw["save-screenshots"] == true
	o.headed = raw.headed == true
	o.record = raw.record == true
	o.record_frames = raw["record-frames"] == true
	o.skip_draw = raw["skip-draw"] == true
	if o.workers and o.workers < 1 then
		return nil, "--workers takes 1 or more"
	end
	if o.record_frames and not o.record then
		return nil, "--record-frames needs --record"
	end
	return o, nil
end

return options
