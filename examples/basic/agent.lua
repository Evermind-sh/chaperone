-- What an agent run needs from the game (chaperone.agent_run): how to see it, how its actions press keys, and how to
-- seed a state. Exposed only when chaperone is loaded (main.lua), so a release build carries none of it. This game
-- has no database, so `ask` and `schema` say so, and it keeps no event log.
local agent = {}

local KEYS = { left = "left", right = "right", up = "up", down = "down", reset = "space" }

-- How an action becomes a key on chaperone's virtual keyboard.
agent.control = {
	new = function(_, keyboard, controls)
		return { keyboard = keyboard, keys = controls }
	end,
	pressed = function(c, action)
		c.keyboard:down(agent.control.key(c, action))
	end,
	released = function(c, action)
		c.keyboard:up(agent.control.key(c, action))
	end,
	key = function(c, action)
		local key = c.keys[action]
		if not key then
			error("nothing binds the action " .. tostring(action))
		end
		return key, false
	end,
	release_all = function(c)
		c.keyboard:release_all()
	end,
}

function agent.expose(expose, game)
	expose("agent_world", function()
		return game
	end)
	expose("agent_title", function() end)
	expose("agent_skip_opening", function() end)
	-- a seed's state: { x = …, y = …, score = … }
	expose("agent_seed", function(g, seed)
		g.x, g.y, g.score = seed.x or g.x, seed.y or g.y, seed.score or g.score
	end)
	expose("agent_reopen", function() end)
	expose("agent_see", function()
		return { x = game.x, y = game.y, score = game.score, coin = { x = game.coin.x, y = game.coin.y } }
	end)
	expose("agent_control", agent.control)
	expose("agent_controls", function()
		return KEYS
	end)
	expose("agent_over", function()
		return false
	end)
	expose("agent_log", function()
		return {}
	end)
	expose("agent_ask", function()
		return { error = "this game has no database" }
	end)
	expose("agent_schema", function()
		return {}
	end)
end

return agent
