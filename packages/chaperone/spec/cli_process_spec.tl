local assert = require("luassert")
local process = require("chaperone.cli.process")

local function wait(p: process.Proc, stall: number, wall: number, now: function(): number): integer
	for _ = 1, 200 do
		local code = process.poll(p, now(), stall, wall)
		if code then
			return code
		end
		os.execute("sleep 0.05")
	end
	error("the process never finished")
end

describe("chaperone run's processes", function()
	local dir: string

	before_each(function()
		dir = os.tmpname()
		os.remove(dir)
		os.execute(("mkdir -p '%s'"):format(dir))
	end)

	after_each(function()
		os.execute(("rm -rf '%s'"):format(dir))
	end)

	it("quotes every word and puts the environment first, in order", function()
		assert.are.equal(
			"env A='1' B='it'\\''s' 'love' 'a b'",
			process.command({ B = "it's", A = "1" }, { "love", "a b" })
		)
		assert.has_error(function()
			process.command({ ["A B"] = "x" }, {})
		end)
	end)

	it("runs a command in the background and reads its exit code and output, without heartbeats", function()
		local cmd = process.command(
			{ WHO = "spec" },
			{ "sh", "-c", "printf 'hi %s\\n\\0e2e-alive\\nbye\\n' \"$WHO\"; exit 3" }
		)
		local p = process.start(dir .. "/a", cmd, 0)
		assert.are.equal(3, wait(p, 60, 60, function(): number
			return 0
		end))
		assert.are.equal("hi spec\nbye\n", process.output(p))
	end)

	it("kills a process that stops writing, and one that runs too long", function()
		local t = 0.0
		local function now(): number
			t = t + 1
			return t
		end
		local p = process.start(dir .. "/stall", process.command({}, { "sleep", "30" }), 0)
		assert.are_not.equal(0, wait(p, 5, 1000, now))
		assert.matches("killed after %d+ s without a frame %(limit 5 s%)", process.output(p))

		t = 0
		local loud = process.command({}, { "sh", "-c", "while true; do echo .; sleep 0.01; done" })
		p = process.start(dir .. "/wall", loud, 0)
		local function busy(): number
			t = t + 1
			-- the log grows between polls, so only the wall limit can stop it
			os.execute("sleep 0.03")
			return t
		end
		assert.are_not.equal(0, wait(p, 1000, 5, busy))
		assert.matches("killed after %d+ s %(limit 5 s%)", process.output(p))
	end)

	it("runs a command in the foreground and returns its exit code", function()
		assert.are.equal(0, process.run("true"))
		assert.are.equal(4, process.run("sh -c 'exit 4'"))
	end)

	it("reads os.execute's answer from every Lua", function()
		assert.are.equal(3, process.exit_code(768))
		assert.are.equal(3, process.exit_code(3))
		assert.are.equal(3, process.exit_code(nil, "exit", 3))
		assert.are.equal(0, process.exit_code(true, "exit", 0))
		assert.are.equal(1, process.exit_code(nil, "signal", 9))
	end)
end)
