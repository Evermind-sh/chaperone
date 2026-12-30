-- The text wire an agent drives a game over: one JSON object a line, the host's commands in and
-- the game's observations out, over whatever pair of handles the caller gives (the real run uses stdin and stdout,
-- chaperone.driver). Pure: it reads and writes through `wire.Read` / `wire.Write` and never touches love or io.
--
-- A message is `{ ok = true, type = "ready" | "observation" | "shot", … }` or `{ ok = false, error = "…" }`. A command
-- is `{ cmd = "observe" | "act" | "shoot" | "end", … }`. A line that isn't JSON, or isn't an object, is refused with a
-- `{ ok = false }` reply rather than raising: an agent typing into a pipe can always send nonsense, and the game must
-- answer it and stay playable.
local json = require("chaperone.json")

local record wire
	-- One line from the host, or nil at the end of the input.
	type Read = function(): string
	-- One line to the host.
	type Write = function(text: string)

	record Wire
		read: Read
		write: Write
	end

	-- A command from the host: its `cmd` and whatever it carries (`act`, say). Anything JSON can decode.
	type Command = {string: any}
end

-- A wire over `read` and `write`.
function wire.of(read: wire.Read, write: wire.Write): wire.Wire
	return { read = read, write = write }
end

-- The next command, or nil once the host has closed the pipe or ended the conversation.
function wire.command(w: wire.Wire): wire.Command
	while true do
		local line = w.read()
		if not line then
			return nil
		end
		if line:match("%S") then
			local ok, value = pcall(json.decode, line)
			if ok and type(value) == "table" then
				local command = value as wire.Command
				if command.cmd == "end" then
					return nil
				elseif type(command.cmd) == "string" then
					return command
				end
			end
			-- a line the host didn't mean us to read: say so and carry on, so one typo doesn't strand the game
			w.write(json.encode({ ok = false, error = "not a command" }))
		end
	end
end

-- One line of `message` to the host.
function wire.reply(w: wire.Wire, message: {string: any})
	w.write(json.encode(message))
end

-- Says what the game is: the first line of an agent run.
function wire.ready(w: wire.Wire, info?: {string: any})
	local message: {string: any} = { ok = true, type = "ready" }
	for key, value in pairs(info or {}) do
		message[key] = value
	end
	wire.reply(w, message)
end

-- An observation of the game's state, or the error that stopped it from reading one.
function wire.observed(w: wire.Wire, observation: {string: any})
	wire.reply(w, { ok = true, type = "observation", observation = observation })
end

function wire.failed(w: wire.Wire, reason: string)
	wire.reply(w, { ok = false, error = reason })
end

return wire
