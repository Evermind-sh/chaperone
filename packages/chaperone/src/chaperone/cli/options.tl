-- The `chaperone` command line: which command, the folders it works in, and what each LÖVE process is told.
--
-- Every option is set in one of three places, from one table (OPTIONS): the project's chaperone.config.lua (its
-- snake_case key), the command line (its flag) and the environment (CHAPERONE_<KEY>). Each wins over the one before
-- it, and all of them over the defaults.
local json = require("chaperone.json")

local record options
	USAGE: string

	enum Command
		"run"
		"replay"
		"agent"
		"help"
		"version"
	end

	-- What an option's value is. A list is the spec names: words on the command line, a table of strings in the file,
	-- names separated by commas or spaces in the environment.
	enum Kind
		"string"
		"integer"
		"number"
		"boolean"
		"list"
		-- Custom ACP agents by id: a table in the file, a JSON object on the command line and in the environment.
		"agents"
	end

	record Option
		-- The key in chaperone.config.lua, and the field of Options.
		key: string
		-- The command-line flag, or nil for the spec names (the words after `run`).
		flag: string
		-- The environment variable.
		env: string
		kind: Kind
		-- What the value is called in --help ("<dir>").
		arg: string
		help: string
		-- A folder, or a command that may be a path: a relative one in the file is from the file's folder.
		path: boolean
		-- Only on the command line and in the environment (which file to read, or none).
		no_file: boolean
		-- A boolean that is on unless turned off: its flag turns it off (`--no-shard`).
		off: boolean
	end

	-- Every option, in --help's order.
	OPTIONS: {Option}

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
		-- `run`: one compiled spec file from anywhere, run as the only spec, with the specs folder still on the Lua
		-- path for its requires and its config.
		file: string
		-- With `file`, the module name it runs as, default "<specs package>.<its name without .lua>".
		module: string
		-- Whether a long spec file may be split across processes (default true; never while recording).
		shard: boolean
		-- A timing file kept outside `out` (shared by checkouts): read when <out>/timing.json is missing, and
		-- written beside it after every run.
		timing: string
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
		-- The LÖVE executable, default "love".
		love: string
		-- Seconds a process may go without a frame, and in all, before it is killed.
		stall: number
		wall: number
		-- The chaperone.config.lua that was read, or nil.
		config_file: string
		-- `agent`'s ACP agent: a registry id, a custom agent's id or a command line (chaperone.cli.agent_host).
		agent: string
		-- Custom agents by id, as lua-acp-client takes them ({ command, args, env, name, cwd }).
		agents: {string: {string: any}}
		-- A JSON file of custom agents, { "agents": { "<id>": { "command": ... } } }.
		agents_file: string
	end

	-- Reads the project's config file: the one at `path` (from the command line or the environment), or when that is
	-- nil the one found from the folder chaperone runs in. Returns its values and its path, nil when there is none, or
	-- nil and why it can't be read.
	type Load = function(path: string): {string: any}, string, string
end

local O = options.Option

local function option(key: string, kind: options.Kind, shown: string, help: string, extra?: O): O
	local o: O = extra or {}
	o.key, o.kind, o.arg, o.help = key, kind, shown, help
	if o.flag == "" then
		o.flag = nil
	else
		o.flag = o.flag or ("--" .. key:gsub("_", "-"))
	end
	o.env = o.env or ("CHAPERONE_" .. key:upper())
	return o
end

options.OPTIONS = {
	option("game", "string", "<dir>", "The game folder love runs (default .)", { path = true }),
	option("specs", "string", "<dir>", "Compiled spec files, *_e2e.lua (default <game>/e2e)", { path = true }),
	option("snapshots", "string", "<dir>", "Goldens, one folder per spec file (default <specs>/__snapshots__)", {
		path = true,
	}),
	option("out", "string", "<dir>", "Reports, failed screenshots and recordings (default .chaperone)", {
		path = true,
	}),
	option("only", "list", "[spec ...]", "Only these spec files (the words after run; default every one)", {
		flag = "",
	}),
	option("file", "string", "<path.lua>", "Run this one compiled spec file instead of the specs folder's", {
		path = true,
	}),
	option("module", "string", "<name>", "With --file, the module it runs as (default <specs>.<file name>)"),
	option("grep", "string", "<text>", "Only tests whose full title contains this"),
	option("update_snapshots", "boolean", "", "Write screenshots as the new goldens"),
	option("save_screenshots", "boolean", "", "Keep each screenshot beside the report and compare none"),
	option("headed", "boolean", "", "Show the window instead of drawing offscreen"),
	option("workers", "integer", "<n>", "Processes at once (default: free cores, at least 2)"),
	option("shard", "boolean", "", "Never split a long spec file across processes (shard = false)", {
		flag = "--no-shard",
		off = true,
	}),
	option("timing", "string", "<path>", "A timing file shared by checkouts, used when <out> has none", {
		path = true,
	}),
	-- CHAPERONE_RECORD=1 already means "record real play" (`love .` with chaperone in the build)
	option("record", "boolean", "", "Record each test's video and timeline (needs ffmpeg on the PATH)", {
		env = "CHAPERONE_RECORD_TESTS",
	}),
	option("record_frames", "boolean", "", "With record, a PNG sequence per test instead of an MP4"),
	option("skip_draw", "boolean", "", "Draw only the frames a test screenshots"),
	option("config", "string", "<module>", "The project's e2e config module (default e2e.config when it exists)"),
	option("seed", "integer", "<n>", "The random seed"),
	option("clock", "number", "<seconds>", "The wall clock's start, in seconds since the epoch"),
	option("timeout", "number", "<seconds>", "Default t:poll and t:wait_for timeout, in game seconds"),
	option("love", "string", "<command>", "The LÖVE executable (default love)", { path = true }),
	option("stall", "number", "<seconds>", "Kill a spec process that steps no frame for this long (default 600)"),
	option("wall", "number", "<seconds>", "Kill a spec process that runs this long in all (default 7200)"),
	option(
		"agent",
		"string",
		"<agent>",
		"With agent: the ACP agent that plays, a registry id, a custom id or a command"
	),
	option("agents", "agents", "<json>", "Custom ACP agents by id, { id = { command = ... } } (JSON outside the file)"),
	option("agents_file", "string", "<path>", "A JSON file of custom ACP agents, { \"agents\": { ... } }", {
		path = true,
	}),
	option("config_file", "string", "<path>", "Read this file instead of chaperone.config.lua", { no_file = true }),
	option("no_config_file", "boolean", "", "Read no chaperone.config.lua", { no_file = true }),
}

local BY_FLAG: {string: O} = {}
local BY_KEY: {string: O} = {}
for _, o in ipairs(options.OPTIONS) do
	BY_KEY[o.key] = o
	if o.flag then
		BY_FLAG[o.flag] = o
	end
end

local function usage(): string
	local lines = {
		"Usage: chaperone <command> [options]",
		"",
		"Commands:",
		"  run [spec ...]         Run the game's e2e specs (every *_e2e.lua in the specs folder, or the named ones)",
		"  replay <file>          Replay a recording of real play (CHAPERONE_RECORD=1) as one test",
		"  agent <run.json>       Let an outside process play the game over stdin and stdout, or with --agent an ACP",
		"                         agent (Claude Code, Codex, Gemini CLI...) through chaperone's MCP tools",
		"  help, version",
		"",
		"Options (command line, then chaperone.config.lua key and environment variable):",
	}
	for _, o in ipairs(options.OPTIONS) do
		local left = o.flag and (o.flag .. (o.arg ~= "" and (" " .. o.arg) or "")) or o.arg
		local where = (o.no_file and "" or (o.key .. ", ")) .. o.env
		lines[#lines + 1] = ("  %-22s %s\n  %-22s   %s"):format(left, o.help, "", where)
	end
	lines[#lines + 1] = [[

Each option is read from chaperone.config.lua (a Lua file returning a table, found in the folder chaperone runs in or
the nearest one above it, up to the repository's root), then the command line, then the environment; each wins over
the one before it. Booleans in the environment are 1, 0, true or false; spec names are separated by commas or spaces.
Relative paths in the file are from the file's folder.
]]
	return table.concat(lines, "\n")
end

options.USAGE = usage()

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

-- How a value is named in an error: the flag, the variable, or the file and its key.
local enum Place
	"cli"
	"env"
	"file"
end

local record Value
	value: any
	place: Place
end

local function name(o: O, place: Place, file?: string): string
	if place == "cli" then
		return o.flag or "the spec names"
	elseif place == "env" then
		return o.env
	end
	return file .. ": " .. o.key
end

local function show(v: any): string
	if v is string then
		return ("%q"):format(v)
	end
	return type(v) == "table" and "a table" or tostring(v)
end

local function absolute(path: string): boolean
	return path:sub(1, 1) == "/" or path:sub(1, 1) == "\\" or path:match("^%a:[/\\]") ~= nil
end

local function strings(v: any): boolean
	if not v is table then
		return false
	end
	for k, item in pairs(v as {any: any}) do
		if not (k is number and item is string) then
			return false
		end
	end
	return true
end

local function string_map(v: any): boolean
	if not v is table then
		return false
	end
	for k, item in pairs(v as {any: any}) do
		if not (k is string and item is string) then
			return false
		end
	end
	return true
end

-- Custom agents by id, each lua-acp-client's custom entry: `command` (a string or a list of strings, or instead a
-- registry-style `distribution`), and optional `args`, `env`, `name` and `cwd`. JSON text on the command line and in
-- the environment. Nil and why not.
local function agents(what: string, v: any, place: Place): {string: {string: any}}, string
	local shape = "a table of custom agents, { id = { command = ... } }"
	if v is string and place ~= "file" then
		local ok, decoded = pcall(json.decode, v)
		if not ok then
			return nil, ("%s takes a JSON object of custom agents, not %s"):format(what, show(v))
		end
		v = decoded
	end
	if not v is table then
		return nil, ("%s takes %s, not %s"):format(what, shape, show(v))
	end
	for id, entry in pairs(v as {any: any}) do
		if not id is string or not entry is table then
			return nil, ("%s takes %s, not %s"):format(what, shape, show(v))
		end
		local e = entry as {string: any}
		local command = e.command
		local command_ok = command is string or strings(command) or (command == nil and type(e.distribution) == "table")
		if not command_ok then
			return nil, ("%s: the agent %q needs a command, a string or a list of strings"):format(what, id)
		end
		if not (e.args == nil or strings(e.args))
			or not (e.env == nil or string_map(e.env))
			or not (e.name == nil or type(e.name) == "string")
			or not (e.cwd == nil or type(e.cwd) == "string") then
			return nil, ("%s: the agent %q takes a list of args, a table of env strings, a name and a cwd"):format(
				what,
				id
			)
		end
	end
	return v as {string: {string: any}}
end

-- `v` (a word from the command line or the environment, or anything from the file) as `o`'s kind, or nil and why not.
local function check(o: O, v: any, place: Place, file?: string): any, string
	local what = name(o, place, file)
	local kind = o.kind
	if kind == "string" then
		if v is string then
			return v
		end
		return nil, ("%s takes a string, not %s"):format(what, show(v))
	elseif kind == "integer" or kind == "number" then
		local n = v is string and tonumber(v) or v is number and v or nil
		if not n or (kind == "integer" and n % 1 ~= 0) then
			return nil, ("%s takes a number, not %s"):format(what, show(v))
		end
		return n
	elseif kind == "boolean" then
		if v is boolean then
			return v
		elseif place == "env" and (v == "1" or v == "true") then
			return true
		elseif place == "env" and (v == "0" or v == "false") then
			return false
		end
		return nil, ("%s takes %s, not %s"):format(
			what,
			place == "env" and "1, 0, true or false" or "true or false",
			show(v)
		)
	elseif kind == "agents" then
		return agents(what, v, place)
	end
	-- a list
	local list: {string} = {}
	if v is string and place == "env" then
		for word in v:gmatch("[^,%s]+") do
			list[#list + 1] = word
		end
		return list
	elseif v is {any} then
		for k, item in pairs(v as {any: any}) do
			local n = k is number and k or 0
			if not (n % 1 == 0 and n >= 1 and n <= #v and item is string) then
				return nil, ("%s takes a list of names, not %s"):format(what, show(v))
			end
		end
		return v
	end
	return nil, ("%s takes a list of names, not %s"):format(what, show(v))
end

-- The command line's words: the command, the options it sets and the words left over.
local function read_argv(argv: {string}): options.Command, {string: any}, {string}, string
	local command: options.Command
	local set: {string: any} = {}
	local words: {string} = {}
	local i = 1
	while i <= #argv do
		local a = argv[i]
		local o = BY_FLAG[a]
		if not command then
			command = COMMANDS[a]
			if not command then
				return nil, nil, nil, ("unknown command %q"):format(a)
			end
		elseif o and o.kind == "boolean" then
			set[o.key] = not o.off
		elseif o then
			local v = argv[i + 1]
			if v == nil then
				return nil, nil, nil, a .. " needs a value"
			end
			local value, err = check(o, v, "cli")
			if err then
				return nil, nil, nil, err
			end
			set[o.key] = value
			i = i + 1
		elseif a:sub(1, 2) == "--" then
			return nil, nil, nil, ("unknown option %q"):format(a)
		else
			words[#words + 1] = a
		end
		i = i + 1
	end
	return command or "help", set, words, nil
end

-- The file's values, checked, with relative paths from the file's folder.
local function read_file(values: {string: any}, file: string, into: {string: Value}): string
	local keys: {string} = {}
	for k in pairs(values) do
		keys[#keys + 1] = tostring(k)
	end
	table.sort(keys)
	local dir = file:match("^(.*)[/\\][^/\\]*$") or "."
	for _, k in ipairs(keys) do
		local o = BY_KEY[k]
		if not o or o.no_file then
			return ("%s: unknown key %q"):format(file, k)
		end
		local v, err = check(o, values[k], "file", file)
		if err then
			return err
		end
		local s = v as string
		if o.path and not absolute(s) and (o.key ~= "love" or s:find("[/\\]")) then
			v = s == "." and dir or dir .. "/" .. s:gsub("^%./", "")
		end
		into[k] = { value = v, place = "file" }
	end
	return nil
end

-- `argv` (without the program name) as Options, or nil and why not. `env` reads the environment (os.getenv);
-- `read` gets the project's config file (none is read without it, or for help and version).
function options.parse(argv: {string}, env: (function(string): string), read?: options.Load): options.Options, string
	local command, cli, words, err = read_argv(argv)
	if not command then
		return nil, err
	end
	local values: {string: Value} = {}
	local from_env: {string: Value} = {}
	for _, o in ipairs(options.OPTIONS) do
		local raw = env(o.env)
		if raw ~= nil then
			local v, why = check(o, raw, "env")
			if why then
				return nil, why
			end
			from_env[o.key] = { value = v, place = "env" }
		end
	end
	local function setting(key: string): any
		if from_env[key] then
			return from_env[key].value
		end
		return cli[key]
	end
	local file: string
	if read and command ~= "help" and command ~= "version" and not setting("no_config_file") then
		local data, path, why = read(setting("config_file") as string)
		if why then
			return nil, why
		end
		if data then
			file = path
			why = read_file(data, path, values)
			if why then
				return nil, why
			end
		end
	end
	for k, v in pairs(cli) do
		values[k] = { value = v, place = "cli" }
	end
	if #words > 0 and command == "run" then
		values.only = { value = words, place = "cli" }
	end
	for k, v in pairs(from_env) do
		values[k] = v
	end
	local function get(key: string): any
		return values[key] and values[key].value
	end
	local function where(key: string): string
		local v = values[key]
		return name(BY_KEY[key], v.place, file)
	end

	local o: options.Options = { command = command, config_file = file }
	if command == "run" then
		o.files = (get("only") or {}) as {string}
	else
		o.files = words
	end
	if (command == "replay" or command == "agent") and #o.files ~= 1 then
		return nil, ("%s takes one file"):format(command)
	end
	local function strip(dir: string): string
		return (dir:gsub("(.)/+$", "%1"))
	end
	o.game = strip(get("game") as string or ".")
	o.specs = strip(get("specs") as string or (o.game .. "/e2e"))
	o.snapshots = strip(get("snapshots") as string or (o.specs .. "/__snapshots__"))
	o.out = strip(get("out") as string or ".chaperone")
	o.grep = get("grep") as string
	o.config = get("config") as string
	o.love = get("love") as string or "love"
	o.workers = get("workers") as integer
	o.seed = get("seed") as integer
	o.clock = get("clock") as number
	o.timeout = get("timeout") as number
	o.stall = get("stall") as number or 600
	o.wall = get("wall") as number or 7200
	o.update_snapshots = get("update_snapshots") == true
	o.save_screenshots = get("save_screenshots") == true
	o.headed = get("headed") == true
	o.record = get("record") == true
	o.record_frames = get("record_frames") == true
	o.skip_draw = get("skip_draw") == true
	o.agent = get("agent") as string
	o.agents = get("agents") as {string: {string: any}}
	o.agents_file = get("agents_file") as string
	o.file = get("file") as string
	o.module = get("module") as string
	o.shard = get("shard") ~= false
	o.timing = get("timing") as string
	if o.file and command ~= "run" then
		return nil, where("file") .. " is for run"
	elseif o.file and #o.files > 0 then
		return nil, where("file") .. " runs one file: leave out the spec names"
	elseif o.module and not o.file then
		local place = values.module.place
		local file_name = place == "file" and "file" or name(BY_KEY.file, place)
		return nil, ("%s needs %s"):format(where("module"), file_name)
	end
	if o.workers and o.workers < 1 then
		return nil, where("workers") .. " takes 1 or more"
	end
	if o.record_frames and not o.record then
		local place = values.record_frames.place
		local record = place == "file" and "record" or name(BY_KEY.record, place)
		return nil, ("%s needs %s"):format(where("record_frames"), record)
	end
	return o, nil
end

return options
