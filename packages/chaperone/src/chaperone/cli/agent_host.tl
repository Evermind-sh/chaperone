-- `chaperone agent <run.json> --agent <agent>`: chaperone hosts an ACP agent (Claude Code, Codex, Gemini CLI or any
-- other that speaks the Agent Client Protocol) and lets it play the game, through lua-acp-client.
--
-- The game runs as it does for any agent run (`love <game> --e2e <specs>.agent --agent <run.json>`, chaperone.driver),
-- answering one JSON command a line on stdin. Here chaperone writes those commands itself: it gives the agent an MCP
-- server over ACP (`acp.mcp`) whose tools (observe, act, shoot, ask, schema) are the run's commands, prompts it with
-- the run's purpose, and passes each tool call to the game and its reply back. The game stands still between calls, so
-- a tool call waits for the game's answer.
--
-- The agent is resolved once, before the game starts (`agent_host.resolve`): lua-acp-client never installs an agent,
-- so one that is missing is reported with how to install it, and the run doesn't start.
local type acp = require("acp")

local record agent_host
	-- lua-acp-client's module.
	type Acp = acp

	-- A run with an ACP agent: what the runner hands `play`.
	record Run
		-- The agent: a registry id ("claude-acp"), a custom agent's id, or a command line ("my-agent --acp").
		agent: string
		-- Custom agents by id, and a JSON file of more; `agents` wins over the file's.
		agents: {string: {string: any}}
		agents_file: string
		-- The game's command line and the variables added to its environment.
		argv: {string}
		env: {string: string}
		-- The game folder (the agent's session works in it), and the folder chaperone runs in.
		game: string
		cwd: string
		-- Seconds the game may take to answer one command, and the agent its whole turn.
		stall: number
		wall: number
		-- chaperone's version, sent to the agent.
		version: string
		print: function(text: string)
	end

	-- How long one look at the game's output waits, in milliseconds.
	POLL_MS: integer

	-- The MCP server's name, which is also how a permission request for one of its tools is recognized.
	SERVER: string
end

agent_host.POLL_MS = 50
agent_host.SERVER = "chaperone"

-- The tools the MCP server gives the agent.
local TOOLS: {string: boolean} = { observe = true, act = true, shoot = true, ask = true, schema = true }

-- Whether a permission request's title names one of chaperone's own tools, and nothing else. Agents title an MCP call
-- as the server and tool joined by punctuation ("mcp__chaperone__act", "chaperone/act", "Tool: chaperone.act") or as
-- the tool with the server after it ("act (chaperone)"). The whole title must be that: a request that only mentions
-- chaperone, such as "Edit chaperone.config.lua" or a shell command run in a chaperone folder, is not one of its tools.
function agent_host.own_tool(title: string): boolean
	local t = title:gsub("^[%s`]+", ""):gsub("[%s`]+$", "")
	local prefix, tool = t:match("^(.-)" .. agent_host.SERVER .. "[_/%.:%s]+(%a+)$")
	if prefix and (prefix:match("^[%w_]*$") or prefix:match("^Tool:%s*$")) then
		return TOOLS[tool] == true
	end
	tool = t:match("^(%a+)%s*%(" .. agent_host.SERVER .. "%)$")
	return tool ~= nil and TOOLS[tool] == true
end

-- lua-acp-client, or nil and why it can't be loaded (it needs LuaJIT). `load` is `require` unless a spec gives one.
function agent_host.load(loader?: function(string): any): acp, string
	local ok, loaded = pcall(loader or require, "acp")
	if not ok then
		return nil, "an --agent run needs lua-acp-client on LuaJIT: " .. tostring(loaded)
	end
	return loaded as acp, nil
end

-- How `r.agent` starts, or nil and why it can't (for a registry agent that isn't installed, how to install it).
function agent_host.resolve(a: acp, r: agent_host.Run): acp.registry.Launch, string
	return a.resolve(r.agent, { agents = r.agents as {string: acp.registry.Custom}, config = r.agents_file })
end

-- One line saying what will run: "Claude Agent (claude-acp): claude-agent-acp".
function agent_host.describe(launch: acp.registry.Launch): string
	local command = table.concat(launch.command, " ")
	if launch.id then
		local name = launch.name or launch.id
		return ("%s%s: %s"):format(name, name ~= launch.id and (" (" .. launch.id .. ")") or "", command)
	end
	return command
end

local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"

-- `data` in base64, for an image the agent is shown.
function agent_host.base64(data: string): string
	local out: {string} = {}
	for i = 1, #data, 3 do
		local a, b, c = data:byte(i, i + 2)
		local n = a * 65536 + (b or 0) * 256 + (c or 0)
		local chars = {
			math.floor(n / 262144) % 64 + 1,
			math.floor(n / 4096) % 64 + 1,
			math.floor(n / 64) % 64 + 1,
			n % 64 + 1,
		}
		out[#out + 1] = B64:sub(chars[1], chars[1])
			.. B64:sub(chars[2], chars[2])
			.. (b and B64:sub(chars[3], chars[3]) or "=")
			.. (c and B64:sub(chars[4], chars[4]) or "=")
	end
	return table.concat(out)
end

local INSTRUCTIONS = [[
These tools play a LÖVE game that chaperone runs. The game stands still between calls: nothing happens until you act.
Actions are the game's own names for its controls ("left", "jump"), not keys. Call observe first to see the state.]]

-- The prompt the agent gets: the run's purpose, seed and frame time, from the game's `ready` line.
function agent_host.prompt(a: acp, ready: {string: any}): string
	return table.concat({
		"You are playing a LÖVE game through chaperone's agent mode. Your goal: " .. tostring(ready.purpose),
		"",
		"The game started from this seed: " .. a.json.encode(ready.seed or a.json.object({})) .. ".",
		("Each frame is %s seconds."):format(tostring(ready.dt)),
		"Play it with the tools of the `" .. agent_host.SERVER .. "` MCP server. " .. INSTRUCTIONS,
		"The run ends when an observation says `over` is true, or when you stop. When you are done, stop and say what"
			.. " happened and whether you reached the goal.",
	}, "\n")
end

local function object(properties: {string: any}, required?: {string}): {string: any}
	return { type = "object", properties = properties, required = required }
end

local NAMES = { type = "array", items = { type = "string" } }
local POINTS = {
	description = 'A point {"x": 10, "y": 20} (a click may name its "button", 1 the left) or a list of them',
}

-- The tools, each sending its command with `send` (which returns the game's reply, or nil and why not).
function agent_host.tools(a: acp, send: function({string: any}): ({string: any}, string)): {acp.mcp.Tool}
	local function answer(reply: {string: any}, err: string): {string: any}
		if not reply or reply.ok == false then
			local why = reply and tostring(reply.error) or err
			return { content = { { type = "text", text = why } }, isError = true }
		end
		local content: {{string: any}} = { { type = "text", text = a.json.encode(reply) } }
		local path = reply.path
		if reply.type == "shot" and path is string then
			local f = io.open(path, "rb")
			if f then
				content[2] = { type = "image", mimeType = "image/png", data = agent_host.base64(f:read("*a")) }
				f:close()
			end
		end
		return { content = content }
	end
	local function tool(name: string, description: string, schema: {string: any}, read_only: boolean): acp.mcp.Tool
		return {
			name = name,
			description = description,
			input_schema = schema,
			annotations = { readOnlyHint = read_only },
			handler = function(arguments: {string: any}): any
				local command: {string: any} = {}
				for k, v in pairs(arguments or {}) do
					command[k] = v
				end
				command.cmd = name
				return answer(send(command))
			end,
		}
	end
	return {
		tool(
			"observe",
			"What the game shows now (state), what its event log gained since the last look (changes),"
				.. " whether it is over, and the counts seen and acted.",
			object({}),
			true
		),
		tool(
			"act",
			"Presses the game's actions and steps frames, then observes. held: actions that go down and stay"
				.. " down until released, into later acts too. pressed: actions tapped one frame each, in order. released:"
				.. " actions let go (after the frames when the same act holds them). click, tap: points on the screen."
				.. " frames: how many frames to step (default 1). The observation also has perf, the frames' cost.",
			object({
				held = NAMES,
				pressed = NAMES,
				released = NAMES,
				click = POINTS,
				tap = POINTS,
				frames = { type = "integer", minimum = 0 },
			}),
			false
		),
		tool("shoot", "A screenshot of the game now: its path, and the image.", object({}), true),
		tool("ask", "Runs a read-only SQL query against the game's save and returns its rows.", object({
			sql = { type = "string" },
			params = { type = "array" },
		}, { "sql" }), true),
		tool("schema", "The save's tables and their columns, which ask can read.", object({}), true),
	}
end

-- The game's process and what it has written that hasn't been read yet.
local record Game
	proc: acp.process.Process
	buffer: string
	-- Why it can take no more commands, once it can't.
	ended: string
end

-- The game's exit code: its own, or 128 and the signal's number when one killed it.
local function exit_code(exit: acp.process.Exit): integer
	return exit.code or (128 + (exit.signal or 0))
end

-- The game's next reply (a JSON object with `ok`), printing every other line it writes (its own `print`), or nil and
-- why there is none: it exited, or answered nothing for `stall` seconds.
local function reply(a: acp, g: Game, r: agent_host.Run): {string: any}, string
	local last = a.process.now()
	while true do
		local line, rest = g.buffer:match("^([^\n]*)\n(.*)$")
		if line then
			g.buffer = rest
			line = line:gsub("\r$", "")
			local ok, value = pcall(a.json.decode, line)
			if ok and value is table and type((value as {string: any}).ok) == "boolean" then
				return value as {string: any}
			end
			r.print(line)
		elseif g.proc.stdout_closed then
			local exit = g.proc:wait(2000) or g.proc:stop(0)
			g.ended = ("the game exited with code %d"):format(exit_code(exit))
			return nil, g.ended
		else
			local out = g.proc:poll(agent_host.POLL_MS)
			if out and out.stdout then
				g.buffer = g.buffer .. out.stdout
				last = a.process.now()
			elseif a.process.now() - last > r.stall * 1000 then
				g.proc:stop()
				g.ended = ("the game answered nothing for %g seconds"):format(r.stall)
				return nil, g.ended
			end
		end
	end
end

-- Ends the game: tells it the run is over, closes its stdin and waits for it to exit. Its exit code.
local function finish(a: acp, g: Game, r: agent_host.Run): integer
	if not g.ended then
		g.proc:write(a.json.encode({ cmd = "end" }) .. "\n")
		g.proc:close_stdin()
		-- whatever it still writes is its own output, until it exits or stops answering
		repeat
		until not reply(a, g, r)
	end
	local exit = g.proc:wait(0) or g.proc:stop(0)
	return exit_code(exit)
end

-- Plays the run with the agent `launch` starts; returns the exit code: 0 when the agent ended its turn and the game
-- exited cleanly, else 1.
function agent_host.play(a: acp, launch: acp.registry.Launch, r: agent_host.Run): integer
	local proc, err = a.process.spawn({ command = r.argv, env = r.env as {string: string | boolean}, cwd = r.cwd })
	if not proc then
		r.print("chaperone: " .. err)
		return 1
	end
	local g: Game = { proc = proc, buffer = "" }
	local ready, why = reply(a, g, r)
	if not ready or ready.ok == false then
		r.print("chaperone: the game did not start: " .. (why or tostring(ready.error)))
		finish(a, g, r)
		return 1
	end

	local function send(command: {string: any}): {string: any}, string
		r.print(("chaperone: %s %s"):format(command.cmd as string, a.json.encode(command)))
		if g.ended then
			return nil, "the run has ended: " .. g.ended
		end
		g.proc:write(a.json.encode(command) .. "\n")
		return reply(a, g, r)
	end
	local server = a.mcp.server({
		name = agent_host.SERVER,
		version = r.version,
		instructions = INSTRUCTIONS,
		tools = agent_host.tools(a, send),
	})
	-- the agent's text, a line at a time
	local said = ""
	local function say(text: string)
		said = said .. text
		for line in said:gmatch("([^\n]*)\n") do
			r.print("agent: " .. line)
		end
		said = said:match("([^\n]*)$")
	end
	local agent, spawn_err = a.spawn({
		command = launch.command,
		env = launch.env as {string: string | boolean},
		cwd = launch.cwd or r.cwd,
		client_info = { name = "chaperone", version = r.version },
		mcp = { [agent_host.SERVER] = server },
		on_update = function(update: {string: any})
			local content = update.content as {string: any}
			if update.sessionUpdate == "agent_message_chunk" and content and content.type == "text" then
				say(content.text as string)
			end
		end,
		-- the agent's calls to chaperone's own tools are allowed; anything else it asks (editing files, running
		-- commands) is refused: it is here to play the game
		on_permission = function(request: acp.client.PermissionRequest): any
			local title = tostring(request.tool_call.title or "")
			if agent_host.own_tool(title) then
				return request:option("allow_once")
			end
			r.print("chaperone: refused the agent's request to " .. title)
			return nil
		end,
	})
	local function fail(message: string): integer
		r.print("chaperone: " .. message)
		if agent then
			agent:close()
		end
		finish(a, g, r)
		return 1
	end
	if not agent then
		return fail(spawn_err)
	end
	local _, init_err = agent:initialize()
	if init_err then
		return fail(init_err)
	end
	local session, session_err = agent:new_session({ cwd = r.game })
	if not session then
		return fail(session_err)
	end
	local turn, turn_err = agent:prompt(session.id, agent_host.prompt(a, ready), { timeout_ms = r.wall * 1000 })
	if said ~= "" then
		say("\n")
	end
	if not turn then
		return fail("the agent's turn failed: " .. turn_err)
	end
	agent:close()
	local code = finish(a, g, r)
	r.print(("chaperone: the agent stopped (%s); the game exited with code %d"):format(turn.stop_reason, code))
	return (turn.stop_reason == "end_turn" and code == 0) and 0 or 1
end

return agent_host
