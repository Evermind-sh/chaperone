-- The project's chaperone.config.lua: found from the folder chaperone runs in, and read as plain data. The file is Lua
-- returning a table, run with nothing in reach: no globals, no string methods, no bytecode and a bounded number of
-- instructions, so a checked-in config can describe a run but not do anything.
local bounded = require("chaperone.cli.bounded")

local record config_file
	-- The file's name.
	NAME: string
	-- Steps a file may run before it is stopped, which is far more than any table of options needs.
	STEPS: integer
end

config_file.STEPS = 1000000

config_file.NAME = "chaperone.config.lua"
local NAME = config_file.NAME

-- Lua 5.1's, which Teal's standard library leaves out.
local type Chunk = function(): any
local G = _G as {string: any}
local loadstring = G.loadstring as function(string, string): Chunk, string
local setfenv = G.setfenv as function(Chunk, {string: any})

-- The nearest NAME from `dir` (an absolute path with "/" between its parts) upward, stopping at the folder that holds
-- `.git` (the repository's root) or at the top of the disk. Nil when there is none.
function config_file.find(dir: string, exists: function(string): boolean): string
	local d = dir:gsub("/+$", "")
	while d do
		local candidate = d .. "/" .. NAME
		if exists(candidate) then
			return candidate
		end
		if exists(d .. "/.git") then
			return nil
		end
		d = d:match("^(.*)/[^/]*$")
	end
	return nil
end

-- The table `text` returns, `name` shown in its errors, or nil and why not.
function config_file.load(text: string, name: string): {string: any}, string
	if text:sub(1, 1) == "\27" then
		return nil, name .. ": a config file is Lua source, not bytecode"
	end
	local chunk, syntax = loadstring(text, "@" .. name)
	if not chunk then
		return nil, syntax
	end
	setfenv(chunk, {})
	local strings = getmetatable("") as {string: any}
	local methods = strings.__index
	strings.__index = nil
	local ok, result = bounded.call(chunk, config_file.STEPS, name .. ": ran too long for a table of options")
	strings.__index = methods
	if not ok then
		return nil, tostring(result)
	elseif type(result) ~= "table" then
		return nil, ("%s: must return a table of options, not %s"):format(name, type(result))
	end
	return result as {string: any}, nil
end

-- Reads the file at `path`, or nil and why not.
function config_file.read(path: string): {string: any}, string
	local f = io.open(path, "rb")
	if not f then
		return nil, "no config file at " .. path
	end
	local text = f:read("*a")
	f:close()
	return config_file.load(text, path)
end

return config_file
