-- A stand-in for an agent run's game (`love <game> --e2e <specs>.agent --agent <run.json>`, chaperone.driver): speaks
-- the same wire, one JSON object a line, with canned replies. The run file's `purpose` picks how it behaves:
--
--   "crash"    exits with code 3 before it is ready
--   "broken"   says it can't be played (ok: false) and exits with code 1
--   "silent"   never says anything
--   "short"    its first act ends the game: the observation is over, and it exits
--   "fails"    plays, then exits with code 1
--   anything else plays until the host ends the run
--
-- Every run prints a line of its own first, as a game's `print` would. Needs nothing but LuaJIT.
local run_file
for i = 1, #arg do
	if arg[i] == "--agent" then
		run_file = arg[i + 1]
	end
end
local f = assert(io.open(run_file, "rb"))
local text = f:read("*a")
f:close()
local purpose = text:match('"purpose"%s*:%s*"([^"]*)"') or ""

local function say(line)
	io.stdout:write(line, "\n")
	io.stdout:flush()
end

if purpose == "crash" then
	os.exit(3)
elseif purpose == "silent" then
	io.stdin:read("*a")
	os.exit(0)
end
say("the game's own print")
if purpose == "broken" then
	say('{"error":"this app has no e2e.expose(\\"agent_world\\")","ok":false}')
	os.exit(1)
end
say(('{"dt":0.016666666666667,"ok":true,"purpose":"%s","seed":{"purpose":"fresh"},"type":"ready"}'):format(purpose))

local shot = run_file:gsub("[^/]*$", "") .. "shot.png"
local acted = 0
for line in io.stdin:lines() do
	local cmd = line:match('"cmd":"([%w_]+)"')
	if cmd == "end" then
		say("bye")
		break
	elseif cmd == "observe" or cmd == "act" then
		if cmd == "act" then
			acted = acted + 1
		end
		local over = purpose == "short" and acted >= 1
		say(('{"observation":{"acted":%d,"over":%s,"state":{"x":%d}},"ok":true,"type":"observation"}'):format(
			acted,
			tostring(over),
			acted * 10
		))
		if over then
			os.exit(0)
		end
	elseif cmd == "shoot" then
		local png = assert(io.open(shot, "wb"))
		png:write("PNG")
		png:close()
		say(('{"ok":true,"path":"%s","type":"shot"}'):format(shot))
	elseif cmd == "ask" then
		say('{"answer":{"rows":[[1]]},"ok":true,"type":"answer"}')
	elseif cmd == "schema" then
		say('{"ok":true,"schema":{"tables":[]},"type":"schema"}')
	else
		say('{"error":"unknown command ' .. tostring(cmd) .. '","ok":false}')
	end
end
os.exit(purpose == "fails" and 1 or 0)
