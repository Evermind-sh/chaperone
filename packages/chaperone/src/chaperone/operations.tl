-- Real-clock costs of individual procedures during a measured run. Probes exist only inside t:measure,
-- so a shipped frame has no timers, branches or counters for them.
local measure = require("chaperone.measure")

local record operations
	-- A module function or instance method with no return values. Calls on a cached local bypass the probe.
	record Target
		object: {string: any}
		method: string
	end

	record Watch
		active: boolean
		times: {string: {number}}
		restore: {function()}
	end
end

local function wrap(w: operations.Watch, label: string, target: operations.Target, now: function(): number)
	local obj, key = target.object, target.method
	local original = rawget(obj, key)
	local call = obj[key] as function(...: any)
	local times: {number} = {}
	w.times[label] = times
	w.restore[#w.restore + 1] = function()
		obj[key] = original
	end
	obj[key] = function(...: any)
		if not w.active then
			call(...)
			return
		end
		local start = now()
		call(...)
		times[#times + 1] = now() - start
	end
end

function operations.watch(targets: {string: operations.Target}, now: function(): number): operations.Watch
	local w: operations.Watch = { active = false, times = {}, restore = {} }
	for label, target in pairs(targets) do
		wrap(w, label, target, now)
	end
	return w
end

function operations.finish(w: operations.Watch): {string: measure.Operation}
	for i = #w.restore, 1, -1 do
		w.restore[i]()
	end
	local out: {string: measure.Operation} = {}
	for label, times in pairs(w.times) do
		out[label] = { calls = #times, ms = measure.spread(times) }
	end
	return out
end

return operations
