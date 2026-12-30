-- The game's own event queue in an e2e run. love.event.push, love.event.quit and love.event.poll work on this queue,
-- not SDL's: what the game pushes reaches it on the next frame (chaperone.host hands each event to love.handlers, or
-- to the game's own love.run), while real input, which the run drops, stays in SDL's queue. Pure Lua, so busted covers
-- it.
local record events
	-- One event: its name, then its arguments.
	type Event = {any}

	record Queue
		items: {Event}
		-- Adds an event at the end.
		push: function(self: Queue, name: string, ...: any)
		-- Takes the first event, or nil.
		take: function(self: Queue): Event
		-- An iterator over the events, taking each, as love.event.poll's.
		poll: function(self: Queue): function(): any...
		clear: function(self: Queue)
	end
end

local unpack = (_G as {string: any}).unpack as function({any}, ?integer, ?integer): any...

local Queue = events.Queue

function Queue:push(name: string, ...: any)
	local event: events.Event = { name, ... }
	-- `{ name, ... }` loses trailing nils from the length; keep how many arguments came, so nil ones are passed on
	local counted = event as {string: any}
	counted.n = select("#", ...) + 1
	self.items[#self.items + 1] = event
end

function Queue:take(): events.Event
	return table.remove(self.items, 1)
end

function Queue:poll(): function(): any...
	return function(): any...
		local event = self:take()
		if event then
			return unpack(event, 1, (event as {string: any}).n as integer)
		end
	end
end

function Queue:clear()
	self.items = {}
end

local mt: metatable<events.Queue> = { __index = Queue }

function events.new(): events.Queue
	return setmetatable({ items = {} }, mt)
end

-- The love.event functions over `q`: push, poll, wait (which never blocks: a spec's frames don't wait), clear, pump
-- (a no-op: the host pumps SDL's queue itself) and quit, which pushes the quit event (exit status 0 by default, or
-- "restart").
function events.functions(q: events.Queue): {string: any}
	return {
		push = function(name: string, ...: any)
			q:push(name, ...)
		end,
		poll = function(): function(): any...
			return q:poll()
		end,
		wait = function(): any...
			local event = q:take()
			if event then
				return unpack(event, 1, (event as {string: any}).n as integer)
			end
		end,
		clear = function()
			q:clear()
		end,
		pump = function() end,
		quit = function(status?: any)
			if status == nil then
				status = 0
			end
			q:push("quit", status)
		end,
	}
end

return events
