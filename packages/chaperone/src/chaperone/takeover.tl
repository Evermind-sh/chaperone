-- Taking over one field of a table while keeping what the owner sets it to later. chaperone.attach runs first in
-- main.lua and replaces love.run, but a game with a main loop of its own assigns love.run after that, further down
-- main.lua, and would silently undo the replacement. Taken over, the field always reads as chaperone's, and what the
-- game assigns is kept for chaperone to drive (chaperone.host) or call through (chaperone.capture).
--
-- Pure Lua over any table, so busted covers it; a release build keeps it, since recording real play uses it.
local record takeover
end

-- Makes `t[key]` read as `ours` from now on. Returns a function answering what was assigned to `t[key]` since, or
-- nil. Other fields of `t` are set and read as before.
function takeover.field(t: table, key: string, ours: any): function(): any
	local theirs: any = nil
	local raw = t as {string: any}
	raw[key] = nil
	local old = getmetatable(t as {any: any})
	local old_index = old and old.__index
	local old_newindex = old and old.__newindex
	local mt: metatable<{any: any}> = {}
	if old then
		for k, v in pairs(old as {any: any}) do
			(mt as {any: any})[k] = v
		end
	end
	mt.__index = function(self: {any: any}, k: any): any
		if k == key then
			return ours
		end
		if old_index is function then
			return (old_index as function({any: any}, any): any)(self, k)
		elseif old_index then
			return (old_index as {any: any})[k]
		end
		return nil
	end
	mt.__newindex = function(self: {any: any}, k: any, v: any)
		if k == key then
			theirs = v
		elseif old_newindex then
			(old_newindex as function({any: any}, any, any))(self, k, v)
		else
			rawset(self, k, v)
		end
	end
	setmetatable(t as {any: any}, mt)
	return function(): any
		return theirs
	end
end

return takeover
