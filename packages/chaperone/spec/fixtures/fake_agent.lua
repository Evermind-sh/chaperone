-- A fake ACP agent for the specs: speaks newline-delimited JSON-RPC on stdin and stdout, and on a prompt plays the
-- steps of a JSON file instead of thinking. Adapted from lua-acp-client's own spec fixture (MIT, same authors).
--
--   luajit fake_agent.lua --play=<steps.json> [--stop=<reason>] [--no-acp] [--auth] [--version=<n>] [--crash]
--
-- Each step is one of:
--   { "call": "<tool>", "arguments": { ... } }   calls a tool of the first ACP MCP server and says its result
--   { "list": true }                             says the server's tool names
--   { "permission": "<title>" }                  asks permission for a tool call with that title, says the answer
--   { "say": "<text>" }                          says the text, and a newline
--   { "chunk": "<text>" }                        says the text alone
--   { "echo": true }                             says the prompt it was given
-- --stop ends the turn with that stop reason (default end_turn); --crash exits during the prompt.
--
-- It needs acp.json on LUA_PATH.
local json = require("acp.json")

local flags = {}
for _, a in ipairs(arg) do
	local name, value = a:match("^%-%-([%w-]+)=?(.*)$")
	if name then
		flags[name] = value ~= "" and value or true
	end
end

local next_id = 1000
local inbox = {}
local acp_server

local function send(message)
	message.jsonrpc = "2.0"
	io.stdout:write(json.encode(message), "\n")
	io.stdout:flush()
end

local function read()
	if #inbox > 0 then
		return table.remove(inbox, 1)
	end
	local line = io.stdin:read("*l")
	if not line then
		os.exit(0)
	end
	return json.decode(line)
end

-- Reads until the answer to request `id`, keeping the other messages for later.
local function answer_to(id)
	local kept = {}
	while true do
		local message = read()
		if message.id == id and message.method == nil then
			for i = #kept, 1, -1 do
				table.insert(inbox, 1, kept[i])
			end
			return message
		end
		kept[#kept + 1] = message
	end
end

local function request(method, params)
	next_id = next_id + 1
	send({ id = next_id, method = method, params = params })
	return answer_to(next_id)
end

local function say(session, text)
	send({
		method = "session/update",
		params = {
			sessionId = session,
			update = { sessionUpdate = "agent_message_chunk", content = { type = "text", text = text .. "\n" } },
		},
	})
end

local function mcp(session, method, params)
	local response = request("mcp/message", {
		serverId = acp_server and acp_server.serverId or "missing",
		requestId = "r" .. next_id,
		method = method,
		params = params,
		sessionId = session,
	})
	-- the MCP server's own JSON-RPC answer, inside the ACP one
	local answer = response.result or response
	return answer.result or answer.error
end

local function steps()
	local f = assert(io.open(flags.play, "rb"))
	local text = f:read("*a")
	f:close()
	return json.decode(text)
end

local function play(session, prompt)
	if flags.crash then
		os.exit(3)
	end
	for _, step in ipairs(flags.play and steps() or {}) do
		if step.call then
			local result = mcp(session, "tools/call", { name = step.call, arguments = step.arguments or json.object({}) })
			local shown = { result.message }
			for _, c in ipairs(result.content or {}) do
				shown[#shown + 1] = c.type == "text" and c.text or (c.type .. " " .. c.mimeType .. " " .. c.data)
			end
			say(session, ("%s%s: %s"):format(step.call, (result.isError or result.code) and " failed" or "", table.concat(shown, " | ")))
		elseif step.list then
			local names = {}
			for _, tool in ipairs(mcp(session, "tools/list", json.object({})).tools) do
				names[#names + 1] = tool.name
			end
			say(session, "tools: " .. table.concat(names, " "))
		elseif step.permission then
			local response = request("session/request_permission", {
				sessionId = session,
				toolCall = { toolCallId = "t1", title = step.permission, kind = "other" },
				options = json.array({
					{ optionId = "yes", name = "Allow", kind = "allow_once" },
					{ optionId = "no", name = "Reject", kind = "reject_once" },
				}),
			})
			say(session, "permission: " .. json.encode(response.result.outcome))
		elseif step.say then
			say(session, step.say)
		elseif step.chunk then
			-- text with no newline after it
			send({
				method = "session/update",
				params = {
					sessionId = session,
					update = { sessionUpdate = "agent_message_chunk", content = { type = "text", text = step.chunk } },
				},
			})
		elseif step.echo then
			say(session, prompt)
		end
	end
	return flags.stop or "end_turn"
end

local handlers = {
	initialize = function()
		return {
			protocolVersion = tonumber(flags.version) or 1,
			agentCapabilities = {
				loadSession = false,
				mcpCapabilities = { http = false, sse = false, acp = not flags["no-acp"] },
				sessionCapabilities = json.object({}),
			},
			authMethods = json.array({}),
			agentInfo = { name = "fake-agent", version = "1.0.0" },
		}
	end,
	["session/new"] = function(params)
		if flags.auth then
			return nil, { code = -32000, message = "Authentication required" }
		end
		for _, server in ipairs(params.mcpServers) do
			if server.type == "acp" then
				acp_server = acp_server or server
			end
		end
		return { sessionId = "s1" }
	end,
}

while true do
	local message = read()
	if message.method == "session/prompt" then
		local blocks = message.params.prompt
		local stop = play(message.params.sessionId, blocks[1] and blocks[1].text or "")
		send({ id = message.id, result = { stopReason = stop } })
	elseif message.method and message.id ~= nil then
		local handler = handlers[message.method]
		if handler then
			local result, err = handler(message.params)
			if result then
				send({ id = message.id, result = result })
			else
				send({ id = message.id, error = err })
			end
		else
			send({ id = message.id, error = { code = -32601, message = "method not found: " .. message.method } })
		end
	end
end
