local assert = require("luassert")
local agent_host = require("chaperone.cli.agent_host")
local cli = require("chaperone.cli")

-- The fixtures (spec/fixtures/), which stay Lua: a fake ACP agent and a fake game, so no real agent or LÖVE runs.
local function fixtures(): string
	local p = io.popen("pwd")
	local cwd = p:read("*l")
	p:close()
	return cwd .. "/packages/chaperone/spec/fixtures"
end
local FIXTURES = fixtures()

local function write(path: string, text: string)
	local f = io.open(path, "wb")
	assert.is_not_nil(f)
	f:write(text)
	f:close()
end

local function quoted(list: {string}): string
	local out: {string} = {}
	for _, s in ipairs(list) do
		out[#out + 1] = ("%q"):format(s)
	end
	return "[" .. table.concat(out, ",") .. "]"
end

describe("an agent run with an ACP agent", function()
	local dir: string
	local printed: {string}
	local sys: cli.System
	local load_acp = cli.load_acp

	-- The fake agent as a custom agent's JSON, playing `steps` (JSON) and starting with `flags`.
	local function fake(steps: string, ...: string): string
		write(dir .. "/play.json", steps)
		local command = { "luajit", FIXTURES .. "/fake_agent.lua", "--play=" .. dir .. "/play.json", ... }
		return ('{"fake": {"command": %s, "env": {"LUA_PATH": %q}}}'):format(quoted(command), package.path)
	end

	-- Plays a run whose game behaves as `purpose` says (spec/fixtures/fake_game.lua).
	local function play(purpose: string, ...: string): integer
		write(dir .. "/run.json", ('{"purpose": %q, "seed": {"purpose": "fresh"}}'):format(purpose))
		local argv = { "agent", "--game", "game", "--love", dir .. "/bin/love", "run.json", ... }
		return cli.main(argv, sys)
	end

	local function has(pattern: string): boolean
		for _, line in ipairs(printed) do
			if line:find(pattern, 1, true) then
				return true
			end
		end
		return false
	end

	before_each(function()
		dir = os.tmpname()
		os.remove(dir)
		os.execute(("mkdir -p '%s/game/e2e' '%s/bin'"):format(dir, dir))
		write(dir .. "/game/main.lua", "")
		write(dir .. "/bin/love", ('#!/bin/sh\nexec luajit %q "$@"\n'):format(FIXTURES .. "/fake_game.lua"))
		os.execute(("chmod +x '%s/bin/love'"):format(dir))
		printed = {}
		sys = cli.system()
		sys.print = function(text: string)
			printed[#printed + 1] = text
		end
		local real = sys.getenv
		sys.getenv = function(name: string): string
			if name == "PWD" then
				return dir
			elseif name:match("^CHAPERONE_") then
				return nil
			end
			return real(name)
		end
		sys.cwd = function(): string
			return dir
		end
	end)

	after_each(function()
		cli.load_acp = load_acp
		os.execute(("rm -rf '%s'"):format(dir))
	end)

	it("gives the agent the run's commands as MCP tools, and passes each to the game", function()
		local agents = fake([=[[
			{"list": true},
			{"echo": true},
			{"call": "observe"},
			{"call": "act", "arguments": {"held": ["right"], "frames": 3}},
			{"call": "shoot"},
			{"call": "ask", "arguments": {"sql": "SELECT 1"}},
			{"call": "schema"},
			{"call": "dance"},
			{"permission": "mcp__chaperone__act"},
			{"permission": "Write a file"},
			{"say": "done"},
			{"chunk": "and that is all"}
		]]=])
		assert.are.equal(0, play("reach the end", "--agent", "fake", "--agents", agents))
		assert.matches("^chaperone: the agent is fake: luajit .*fake_agent%.lua", printed[1])
		assert.is_true(has("the game's own print"))
		assert.is_true(has("agent: tools: observe act shoot ask schema"))
		assert.is_true(
			has("agent: You are playing a LÖVE game through chaperone's agent mode. Your goal: reach the end")
		)
		assert.is_true(has('agent: The game started from this seed: {"purpose":"fresh"}.'))
		assert.is_true(has("agent: Each frame is 0.016666666666667 seconds."))
		assert.is_true(has('chaperone: act {"cmd":"act","frames":3,"held":["right"]}'))
		assert.is_true(has('agent: act: {"observation":{"acted":1,"over":false,"state":{"x":10}},"ok":true'))
		assert.is_true(has("type\":\"shot\"} | image image/png UE5H"))
		assert.is_true(has('agent: ask: {"answer":{"rows":[[1]]},"ok":true,"type":"answer"}'))
		assert.is_true(has('agent: schema: {"ok":true,"schema":{"tables":[]},"type":"schema"}'))
		assert.is_true(has("agent: dance failed: "))
		assert.is_true(has('agent: permission: {"optionId":"yes","outcome":"selected"}'))
		assert.is_true(has("chaperone: refused the agent's request to Write a file"))
		assert.is_true(has('agent: permission: {"outcome":"cancelled"}') or has('agent: permission: {"optionId":"no"'))
		assert.is_true(has("agent: done"))
		assert.is_true(has("agent: and that is all"))
		assert.is_true(has("bye"))
		assert.are.equal("chaperone: the agent stopped (end_turn); the game exited with code 0", printed[#printed])
	end)

	it("reads the agent and custom agents from chaperone.config.lua and a JSON agents file", function()
		write(dir .. "/agents.json", '{"agents": ' .. fake('[{"call": "observe"}]') .. "}")
		write(dir .. "/chaperone.config.lua", 'return { agent = "fake", agents_file = "agents.json" }')
		assert.are.equal(0, play("look"))
		assert.is_true(has('agent: observe: {"observation":{"acted":0'))
		-- the file's table, as Lua
		write(dir .. "/chaperone.config.lua", ([[return {
			agent = "fake",
			agents = { fake = { command = { "luajit", %q, "--play=%s/play.json" }, env = { LUA_PATH = %q } } },
		}]]):format(FIXTURES .. "/fake_agent.lua", dir, package.path))
		printed = {}
		assert.are.equal(0, play("look"))
		assert.is_true(has('agent: observe: {"observation":{"acted":0'))
	end)

	it("fails when the game ends the run under the agent, or exits badly, or the turn ends otherwise", function()
		local agents = fake('[{"call": "act"}, {"call": "observe"}, {"call": "observe"}]')
		assert.are.equal(0, play("short", "--agent", "fake", "--agents", agents))
		assert.is_true(has('"over":true'))
		assert.is_true(has("agent: observe failed: the game exited with code 0"))
		assert.is_true(has("agent: observe failed: the run has ended: the game exited with code 0"))
		printed = {}
		assert.are.equal(1, play("fails", "--agent", "fake", "--agents", fake("[]")))
		assert.are.equal("chaperone: the agent stopped (end_turn); the game exited with code 1", printed[#printed])
		printed = {}
		assert.are.equal(1, play("play", "--agent", "fake", "--agents", fake("[]", "--stop=max_tokens")))
		assert.are.equal("chaperone: the agent stopped (max_tokens); the game exited with code 0", printed[#printed])
	end)

	it("says when the game doesn't start", function()
		local agents = fake("[]")
		assert.are.equal(1, play("broken", "--agent", "fake", "--agents", agents))
		assert.are.equal(
			'chaperone: the game did not start: this app has no e2e.expose("agent_world")',
			printed[#printed]
		)
		assert.are.equal(1, play("crash", "--agent", "fake", "--agents", agents))
		assert.are.equal("chaperone: the game did not start: the game exited with code 3", printed[#printed])
		assert.are.equal(1, play("silent", "--agent", "fake", "--agents", agents, "--stall", "0.2"))
		assert.are.equal(
			"chaperone: the game did not start: the game answered nothing for 0.2 seconds",
			printed[#printed]
		)
		assert.are.equal(1, play("play", "--agent", "fake", "--agents", agents, "--love", "no-such-love-here"))
		assert.matches("^chaperone: cannot start no%-such%-love%-here", printed[#printed])
	end)

	it("says when the agent can't start, sign in, offer MCP or finish its turn", function()
		local cases: {{string}} = {
			{ "--no-acp", "MCP" },
			{ "--auth", "sign in" },
			{ "--version=2", "ACP version 2" },
			{ "--crash", "the agent's turn failed" },
		}
		for _, case in ipairs(cases) do
			printed = {}
			assert.are.equal(1, play("play", "--agent", "fake", "--agents", fake("[]", case[1])))
			assert.is_true(has(case[2]), case[1] .. ": " .. table.concat(printed, "\n"))
			assert.is_true(has("bye"))
		end
		printed = {}
		assert.are.equal(1, play("play", "--agent", "fake", "--agents", '{"fake": {"command": "no-such-agent-here"}}'))
		assert.is_true(has("chaperone: cannot start no-such-agent-here"))
	end)

	it("resolves the agent first, and says how to install one that isn't", function()
		local a = agent_host.load()
		local before = a.registry.installed["claude-acp"]
		a.registry.installed["claude-acp"] = "no-such-claude-agent-acp"
		local code = play("play", "--agent", "claude-acp")
		a.registry.installed["claude-acp"] = before
		assert.are.equal(2, code)
		assert.matches("^chaperone: cannot start the agent claude%-acp%.\n", printed[1])
		assert.matches("npm install %-g @agentclientprotocol/claude%-agent%-acp", printed[1])
		assert.matches("chaperone never installs agents%.$", printed[1])
		assert.are.equal(1, #printed)
		assert.are.equal(2, play("play", "--agent", "no-such-agent-here"))
		assert.matches("unknown agent no%-such%-agent%-here", printed[#printed])
		assert.are.equal(2, play("play", "--agent", "fake", "--agents-file", "missing.json"))
		assert.matches("cannot read .*missing%.json", printed[#printed])
	end)

	it("needs LuaJIT, lua-acp-client, and macOS or Linux", function()
		cli.load_acp = function(): agent_host.Acp, string
			return agent_host.load(function(): any
				error("module 'acp' not found", 0)
			end)
		end
		assert.are.equal(2, play("play", "--agent", "fake"))
		assert.are.equal("chaperone: an --agent run needs lua-acp-client on LuaJIT: module 'acp' not found", printed[1])
		sys.windows = true
		assert.are.equal(2, play("play", "--agent", "fake"))
		assert.matches("need macOS or Linux", printed[2])
	end)
end)

describe("the agent host", function()
	it("allows only its own tools, however the agent titles them", function()
		for _, title in ipairs({
			"mcp__chaperone__act",
			"`mcp__chaperone__observe`",
			"chaperone/shoot",
			"chaperone.ask",
			"chaperone: schema",
			"Tool: chaperone/act",
			"act (chaperone)",
		}) do
			assert.is_true(agent_host.own_tool(title), title)
		end
		for _, title in ipairs({
			"Edit chaperone.config.lua",
			"Write a file",
			"rm -rf chaperone/act",
			"Run chaperone act",
			"mcp__chaperone__dance",
			"mcp__other__act",
			"dance (chaperone)",
			"",
		}) do
			assert.is_false(agent_host.own_tool(title), title)
		end
	end)

	it("says what will run", function()
		assert.are.equal("Claude Agent (claude-acp): claude-agent-acp", agent_host.describe({
			id = "claude-acp",
			name = "Claude Agent",
			command = { "claude-agent-acp" },
		}))
		assert.are.equal("mine: mine --acp", agent_host.describe({ id = "mine", command = { "mine", "--acp" } }))
		assert.are.equal("./bin/agent --acp", agent_host.describe({ command = { "./bin/agent", "--acp" } }))
	end)

	it("encodes an image in base64", function()
		assert.are.same({ "", "TQ==", "TWE=", "TWFu", "TWFueQ==", "/w==" }, {
			agent_host.base64(""),
			agent_host.base64("M"),
			agent_host.base64("Ma"),
			agent_host.base64("Man"),
			agent_host.base64("Many"),
			agent_host.base64("\255"),
		})
	end)
end)
