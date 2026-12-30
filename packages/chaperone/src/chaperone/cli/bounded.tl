-- Runs a function for at most a number of Lua steps, under a count hook. Its own lines run while that hook stands in
-- for any other (a coverage tool's), which comes back afterward.
local record bounded
end

local G = _G as {string: any}
local sethook = debug.sethook as function(...: any)
local gethook = debug.gethook as function(): any, any, any
local jit = G.jit as {string: function(any, boolean)}

-- `f`'s pcall results, or false and `why` once it has run `steps` steps.
function bounded.call(f: function(): any, steps: integer, why: string): boolean, any
	-- LuaJIT runs compiled loops without calling hooks, so `f` runs interpreted
	if jit then
		jit.off(f, true)
	end
	local hook, mask, count = gethook()
	sethook(function()
		error(why, 2)
	end, "", steps)
	local ok, result = pcall(f)
	sethook(hook, mask, count)
	return ok, result
end

return bounded
