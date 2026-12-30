-- chaperone.cli.windows: the runner's machine on Windows, over a fake kernel32 with an in-memory disk.
local assert = require("luassert")
local windows = require("chaperone.cli.windows")

-- A kernel32 with folders and files in a table (path → true for a folder, false for a file), a clock, and processes
-- that finish with the code their command line names ("exit 3") once waited on `runs` times.
local function fake(): windows.Api, {string: boolean}, {string: any}
	local disk: {string: boolean} = { ["C:"] = true, ["C:/work"] = true }
	local seen: {string: any} = { spawned = {}, closed = 0, terminated = 0, slept = 0 }
	local function parent(path: string): string
		return path:match("^(.*)/[^/]*$")
	end
	local api: windows.Api = {
		ticks = function(): number
			return 1500
		end,
		sleep = function(ms: integer)
			seen.slept = ms
		end,
		cwd = function(): string
			return "C:\\work"
		end,
		attributes = function(path: string): windows.Entry
			local d = disk[path]
			if d == nil then
				return nil
			end
			return { name = path, directory = d }
		end,
		create_directory = function(path: string): boolean
			if disk[parent(path)] ~= true then
				return false
			end
			disk[path] = true
			return true
		end,
		remove_directory = function(path: string): boolean
			disk[path] = nil
			return true
		end,
		delete_file = function(path: string): boolean
			disk[path] = nil
			return true
		end,
		list = function(dir: string): {windows.Entry}
			local out: {windows.Entry} = {}
			for path, d in pairs(disk) do
				if parent(path) == dir then
					out[#out + 1] = { name = path:match("[^/]*$"), directory = d }
				end
			end
			return out
		end,
		cpus = function(): integer
			return 0
		end,
		environment = function(): {string}
			return { "Path=C:\\Windows", "=C:=C:\\work", "lua_path=old" }
		end,
		spawn = function(command_line: string, env: {string}, log?: string): any, any
			table.insert(seen.spawned as {any}, { command_line, env, log })
			if command_line:find("missing", 1, true) then
				return nil, "error 2"
			end
			return { code = tonumber(command_line:match("exit (%d+)")), waits = 0 }, "job"
		end,
		wait = function(child: any, ms: integer): integer
			local c = child as {string: any}
			c.waits = (c.waits as integer) + 1
			if ms == 0 and (c.waits as integer) < 2 then
				return nil
			end
			return c.code as integer
		end,
		terminate = function(_: any)
			seen.terminated = (seen.terminated as integer) + 1
		end,
		close = function(_: any, _: any)
			seen.closed = (seen.closed as integer) + 1
		end,
	}
	return api, disk, seen
end

describe("the runner on Windows", function()
	it("writes a command line the C runtime splits back into the same arguments", function()
		assert.are.equal(
			'love.exe "C:\\Program Files\\x" "say \\"hi\\"" end\\ a\\b ""',
			windows.command_line({ "love.exe", "C:\\Program Files\\x", 'say "hi"', "end\\", "a\\b", "" })
		)
	end)

	it("sets a process's variables over this one's, ignoring case, sorted", function()
		assert.are.same(
			{ "=C:=C:\\work", "LUA_PATH=new", "Path=C:\\Windows", "Z=1" },
			windows.environment(
				{ "Path=C:\\Windows", "lua_path=old", "=C:=C:\\work", "broken" },
				{ LUA_PATH = "new", Z = "1" }
			)
		)
	end)

	it("knows a path from a root", function()
		assert.is_true(windows.is_absolute("C:/x"))
		assert.is_true(windows.is_absolute("c:\\x"))
		assert.is_true(windows.is_absolute("//server/share"))
		assert.is_true(windows.is_absolute("\\x"))
		assert.is_false(windows.is_absolute("x/y"))
		assert.is_false(windows.is_absolute("C:x"))
	end)

	it("finds LÖVE on PATH, then in Program Files, preferring its console build", function()
		local here: {string: boolean} = {
			["C:\\tools\\love.exe"] = true,
			["C:\\Program Files\\LOVE\\lovec.exe"] = true,
		}
		local env: {string: string} = { PATH = '"C:\\tools\\";C:\\other', ProgramFiles = "C:\\Program Files" }
		local function getenv(k: string): string
			return env[k]
		end
		local function exists(p: string): boolean
			return here[p] == true
		end
		assert.are.equal("C:\\tools\\love.exe", windows.find_love("love", getenv, exists))
		env.PATH = nil
		assert.are.equal("C:\\Program Files\\LOVE\\lovec.exe", windows.find_love("love", getenv, exists))
		here = {}
		assert.are.equal("love", windows.find_love("love", getenv, exists))
		assert.are.equal("D:/love/love.exe", windows.find_love("D:/love/love.exe", getenv, exists))
	end)

	it("answers the clock, the folder and the machine", function()
		local api, _, seen = fake()
		local sys = windows.system(api, "C:/rocks/chaperone/init.lua", function(k: string): string
			return k == "PATH" and "" or nil
		end)
		assert.is_true(sys.windows)
		assert.are.equal(1.5, sys.now())
		sys.sleep(0.1)
		assert.are.equal(100, seen.slept)
		assert.are.equal("C:/work", sys.cwd())
		assert.is_true(sys.is_absolute("C:/x"))
		assert.is_false(sys.translated())
		assert.are.same({ 1, 0 }, { sys.machine() })
		assert.are.equal("love", sys.find_love("love"))
		assert.are.equal("C:/rocks/chaperone/init.lua", sys.home)
		assert.is_function(windows.system(api, nil).getenv)
	end)

	it("makes, lists, empties and removes folders with no shell", function()
		local api, disk = fake()
		local sys = windows.system(api, nil)
		sys.mkdir("C:\\work\\out\\record")
		assert.is_true(disk["C:/work/out/record"])
		disk["C:/work/out/a.json"] = false
		disk["C:/work/out/record/1.mp4"] = false
		assert.are.same({ "a.json", "record" }, sys.list("C:/work/out"))
		assert.is_true(sys.exists("C:/work/out/a.json"))
		sys.empty("C:/work/out", "record")
		assert.are.same({ "record" }, sys.list("C:/work/out"))
		sys.empty("C:/work/out")
		assert.are.same({}, sys.list("C:/work/out"))
		sys.remove("C:/work/out")
		assert.is_nil(disk["C:/work/out"])
		sys.remove("C:/work/nothing")
	end)

	it("starts processes in the background, polls their exit codes and kills them", function()
		local api, _, seen = fake()
		local sys = windows.system(api, nil)
		local p = sys.start("C:/work/out/.a_e2e", { LUA_PATH = "x" }, { "love.exe", "exit", "exit 3" }, 0)
		local spawned = (seen.spawned as {{any}})[1]
		assert.are.equal('love.exe exit "exit 3"', spawned[1])
		assert.are.same({ "=C:=C:\\work", "LUA_PATH=x", "Path=C:\\Windows" }, spawned[2])
		assert.are.equal("C:/work/out/.a_e2e.log", spawned[3])
		assert.is_nil(sys.poll(p, 1, 60, 600))
		assert.are.equal(3, sys.poll(p, 2, 60, 600))
		assert.are.equal(3, sys.poll(p, 3, 60, 600))
		assert.are.equal(1, seen.closed)

		local hung = sys.start("C:/work/out/.b_e2e", {}, { "love.exe" }, 0)
		(hung as {string: any}).finished = function(): integer
			return nil
		end
		assert.is_nil(sys.poll(hung, 100, 5, 600))
		assert.are.equal(1, seen.terminated)
	end)

	it("says when a process can't start, in its log", function()
		local api = fake()
		local sys = windows.system(api, nil)
		local dir = os.tmpname()
		local p = sys.start(dir, {}, { "missing.exe" }, 0)
		assert.are.equal(127, sys.poll(p, 1, 60, 600))
		local f = io.open(dir .. ".log", "rb")
		assert.matches("could not start missing.exe: error 2", f:read("*a"))
		f:close()
		os.remove(dir .. ".log")
		os.remove(dir)
		p.kill()
		local nowhere = sys.start("/no/such/folder/x", {}, { "missing.exe" }, 0)
		assert.are.equal(127, sys.poll(nowhere, 1, 60, 600))
	end)

	it("runs a process in the foreground, waiting for it", function()
		local api, _, seen = fake()
		local sys = windows.system(api, nil)
		assert.are.equal(4, sys.run({}, { "love.exe", "exit 4" }))
		assert.is_nil((seen.spawned as {{any}})[1][3])
		local printed = print
		local said: string
		_G.print = function(text: string)
			said = text
		end
		local code = sys.run({}, { "missing.exe" })
		_G.print = printed
		assert.are.equal(127, code)
		assert.matches("could not start missing.exe", said)
	end)
end)

describe("kernel32", function()
	it("declares its Win32 calls in a form LuaJIT's FFI parses", function()
		local load_module = require as function(string): any
		if not (pcall(load_module, "ffi")) then
			return
		end
		local kernel32 = require("chaperone.cli.kernel32") as {string: function(): windows.Api}
		local api = kernel32.api()
		for _, name in ipairs({ "spawn", "wait", "terminate", "close", "list", "environment", "cpus", "cwd" }) do
			assert.is_function((api as {string: any})[name])
		end
	end)
end)
