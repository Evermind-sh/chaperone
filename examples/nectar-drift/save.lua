-- The save file: `key=value` lines in the save folder. Read on love.load, written on love.quit and after a round.
local save = { FILE = "save.txt" }

local DEFAULTS = { best = 0, plays = 0, muted = false, name = "" }

function save.read()
	local data = {}
	for k, v in pairs(DEFAULTS) do
		data[k] = v
	end
	local text = love.filesystem.read(save.FILE)
	for key, value in (text or ""):gmatch("([%w_]+)=([^\n]*)") do
		if type(DEFAULTS[key]) == "number" then
			data[key] = tonumber(value) or DEFAULTS[key]
		elseif type(DEFAULTS[key]) == "boolean" then
			data[key] = value == "1"
		elseif DEFAULTS[key] ~= nil then
			data[key] = value
		end
	end
	return data
end

function save.write(data)
	local lines = {}
	for _, key in ipairs({ "best", "plays", "muted", "name" }) do
		local v = data[key]
		if type(v) == "boolean" then
			v = v and "1" or "0"
		end
		lines[#lines + 1] = key .. "=" .. tostring(v)
	end
	love.filesystem.write(save.FILE, table.concat(lines, "\n") .. "\n")
end

return save
