-- The daily garden: a seed everyone plays on the same day, fetched from the game's server, and the scores sent back.
-- Plain HTTP through LuaSocket, which LÖVE ships. The game works offline: without an answer the day's seed comes from
-- the date, and a score that can't be sent is dropped.
local online = { BASE = "http://daily.nectar-drift.invalid/v1", TIMEOUT = 2 }

-- LuaSocket's HTTP client, looked up on each call (not at load) so the module a run puts in its place is the one used.
local function http()
	local found, client = pcall(require, "socket.http")
	if not found then
		return nil
	end
	client.TIMEOUT = online.TIMEOUT
	return client
end

-- The date's seed when the server can't be reached.
function online.local_seed(date)
	return tonumber((date:gsub("%-", "")))
end

-- The seed and name of `date`'s garden ("YYYY-MM-DD"), and whether they came from the server.
function online.daily(date)
	local client = http()
	if client then
		local ok, body, code = pcall(client.request, online.BASE .. "/daily?date=" .. date)
		if ok and code == 200 and type(body) == "string" then
			local seed = tonumber(body:match("seed=(%d+)"))
			local name = body:match("name=([^\n]+)")
			if seed then
				return seed, name or "Daily garden", true
			end
		end
	end
	return online.local_seed(date), "Daily garden", false
end

-- Sends a daily score; true when the server took it.
function online.submit(date, name, score)
	local client = http()
	if not client then
		return false
	end
	local body = ("date=%s&name=%s&score=%d"):format(date, name ~= "" and name or "anon", score)
	local ok, _, code = pcall(client.request, online.BASE .. "/scores", body)
	return ok and code == 200
end

return online
