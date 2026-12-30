-- The runner's machine on Windows (chaperone.cli.system), with no `sh`, find or rm: processes through CreateProcessW
-- in a job object (so a kill takes LÖVE and anything it started), waited on with WaitForSingleObject and read with
-- GetExitCodeProcess, folders made, listed and removed one entry at a time, and the core count from GetSystemInfo.
--
-- Everything here is plain Lua over `Api`, the few kernel32 calls it needs with UTF-8 strings in and out:
-- chaperone.cli.kernel32 binds them through LuaJIT's FFI, and a spec passes a fake. So the runner on Windows needs
-- LuaJIT (which LÖVE itself is built on), and no C module.
local process = require("chaperone.cli.process")
local shell = require("chaperone.shell")
local type system = require("chaperone.cli.system")

local record windows
	-- An entry of a folder.
	record Entry
		name: string
		directory: boolean
	end

	-- What kernel32 does for the runner, with UTF-8 paths and text. A handle is whatever the binding returns.
	record Api
		-- Milliseconds since the machine started (GetTickCount64), and a pause (Sleep).
		ticks: function(): number
		sleep: function(ms: integer)
		-- GetCurrentDirectoryW.
		cwd: function(): string
		-- GetFileAttributesW: nil when nothing is there, else whether it is a folder.
		attributes: function(path: string): Entry
		-- CreateDirectoryW, RemoveDirectoryW, DeleteFileW: whether each worked.
		create_directory: function(path: string): boolean
		remove_directory: function(path: string): boolean
		delete_file: function(path: string): boolean
		-- FindFirstFileW and FindNextFileW over `dir`, without "." and "..".
		list: function(dir: string): {Entry}
		-- GetSystemInfo's dwNumberOfProcessors.
		cpus: function(): integer
		-- GetEnvironmentStringsW, as "NAME=value" entries.
		environment: function(): {string}
		-- CreateProcessW of `command_line` with the environment block of `env` entries, in a new job object. With
		-- `log`, the process's stdout and stderr go to that file (made anew) and its stdin is empty; without, it shares
		-- this process's. Returns the process handle and the job's, or nil and why.
		spawn: function(command_line: string, env: {string}, log?: string): any, any
		-- WaitForSingleObject for `ms` (-1: until it ends), then GetExitCodeProcess: the exit code, or nil while it
		-- runs.
		wait: function(child: any, ms: integer): integer
		-- TerminateJobObject: ends the process and every one it started. `close` then CloseHandle on both handles.
		terminate: function(job: any)
		close: function(child: any, job: any)
	end
end

-- The C runtime's quoting of one argument (chaperone.shell).
local quote = shell.quote_windows

-- `argv` as one command line.
function windows.command_line(argv: {string}): string
	local words: {string} = {}
	for i, a in ipairs(argv) do
		words[i] = quote(a)
	end
	return table.concat(words, " ")
end

-- The environment block for a process: this process's `current` entries ("NAME=value") with `extra` set over them.
-- Names on Windows ignore case, so `extra`'s replace any spelling; the block is sorted by name, ignoring case, as
-- CreateProcessW wants.
function windows.environment(current: {string}, extra: {string: string}): {string}
	local by_name: {string: string} = {}
	local names: {string} = {}
	local function set(name: string, entry: string)
		local key = name:upper()
		if not by_name[key] then
			names[#names + 1] = key
		end
		by_name[key] = entry
	end
	for _, entry in ipairs(current) do
		-- "=C:=C:\x" and the like are the shell's per-drive folders: kept, by their whole name
		local name = entry:match("^(=?[^=]*)=")
		if name then
			set(name, entry)
		end
	end
	local extra_names: {string} = {}
	for k in pairs(extra) do
		extra_names[#extra_names + 1] = k
	end
	table.sort(extra_names)
	for _, k in ipairs(extra_names) do
		set(k, k .. "=" .. extra[k])
	end
	table.sort(names)
	local block: {string} = {}
	for i, key in ipairs(names) do
		block[i] = by_name[key]
	end
	return block
end

-- Whether `path` starts from a root: a drive ("C:/", "C:\"), a share ("//server", "\\server") or the current drive's
-- root ("/x").
function windows.is_absolute(path: string): boolean
	return path:match("^%a:[/\\]") ~= nil or path:match("^[/\\]") ~= nil
end

-- The LÖVE executable for `love`: a path as given; else, for "love", the console build (lovec.exe, whose output a
-- log can read) or love.exe found on PATH, then in Program Files' LOVE folder; else `love` itself, for
-- CreateProcessW's own search.
function windows.find_love(exe: string, getenv: function(string): string, exists: function(string): boolean): string
	if exe ~= "love" then
		return exe
	end
	local folders: {string} = {}
	for dir in (getenv("PATH") or ""):gmatch("[^;]+") do
		folders[#folders + 1] = (dir:gsub('"', ""))
	end
	for _, var in ipairs({ "ProgramFiles", "ProgramFiles(x86)" }) do
		local root = getenv(var)
		if root then
			folders[#folders + 1] = root .. "\\LOVE"
		end
	end
	for _, dir in ipairs(folders) do
		for _, file in ipairs({ "lovec.exe", "love.exe" }) do
			local path = (dir:gsub("[/\\]+$", "")) .. "\\" .. file
			if exists(path) then
				return path
			end
		end
	end
	return exe
end

-- The machine, through `api`, with `home` where chaperone was loaded from and `getenv` reading the environment.
function windows.system(api: windows.Api, home: string, getenv?: function(string): string): system.System
	getenv = getenv or os.getenv
	local function exists(path: string): boolean
		return api.attributes(path) ~= nil
	end
	local function mkdir(path: string)
		local built = ""
		for part, sep in path:gsub("\\", "/"):gmatch("([^/]*)(/?)") do
			built = built .. part
			-- the drive ("C:") and a share's leading slashes are not folders to make
			if part ~= "" and not part:match("^%a:$") and not exists(built) then
				api.create_directory(built)
			end
			built = built .. sep
		end
	end
	local function remove(path: string)
		local at = api.attributes(path)
		if not at then
			return
		end
		if at.directory then
			for _, e in ipairs(api.list(path)) do
				remove(path .. "/" .. e.name)
			end
			api.remove_directory(path)
		else
			api.delete_file(path)
		end
	end
	return {
		now = function(): number
			return api.ticks() / 1000
		end,
		sleep = function(seconds: number)
			api.sleep(math.floor(seconds * 1000))
		end,
		print = print,
		getenv = getenv,
		home = home,
		windows = true,
		cwd = function(): string
			return (api.cwd():gsub("\\", "/"))
		end,
		is_absolute = windows.is_absolute,
		exists = exists,
		list = function(dir: string): {string}
			local names: {string} = {}
			for i, e in ipairs(api.list(dir)) do
				names[i] = e.name
			end
			table.sort(names)
			return names
		end,
		mkdir = mkdir,
		remove = remove,
		empty = function(dir: string, keep?: string)
			mkdir(dir)
			for _, e in ipairs(api.list(dir)) do
				if e.name ~= keep then
					remove(dir .. "/" .. e.name)
				end
			end
		end,
		machine = function(): integer, number
			-- Windows keeps no load average
			return math.max(1, api.cpus()), 0
		end,
		translated = function(): boolean
			return false
		end,
		find_love = function(exe: string): string
			return windows.find_love(exe, getenv, exists)
		end,
		start = function(base: string, env: {string: string}, argv: {string}, now: number): process.Proc
			local log = base .. ".log"
			local child, job = api.spawn(windows.command_line(argv), windows.environment(api.environment(), env), log)
			if not child then
				-- it never started: say so in its log, as a shell would have, and finish at once
				local f = io.open(log, "wb")
				if f then
					f:write("chaperone: could not start ", argv[1], ": ", tostring(job), "\n")
					f:close()
				end
				return {
					log = log,
					started = now,
					progress = now,
					size = 0,
					finished = function(): integer
						return 127
					end,
					kill = function() end,
				}
			end
			local code: integer
			return {
				log = log,
				started = now,
				progress = now,
				size = 0,
				finished = function(): integer
					if code == nil then
						code = api.wait(child, 0)
						if code ~= nil then
							api.close(child, job)
						end
					end
					return code
				end,
				kill = function()
					api.terminate(job)
				end,
			}
		end,
		poll = process.poll,
		run = function(env: {string: string}, argv: {string}): integer
			local child, job = api.spawn(windows.command_line(argv), windows.environment(api.environment(), env))
			if not child then
				print(("chaperone: could not start %s: %s"):format(argv[1], tostring(job)))
				return 127
			end
			local code = api.wait(child, -1)
			api.close(child, job)
			return code
		end,
	}
end

return windows
