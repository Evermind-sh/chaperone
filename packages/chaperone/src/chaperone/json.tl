-- A small JSON reader and writer, for run files, reports and the agent's wire. Objects decode to tables with string
-- keys, arrays to lists, null to nil.
local json = {}

local ESCAPES: {string: string} = {
	['"'] = '"',
	["\\"] = "\\",
	["/"] = "/",
	b = "\b",
	f = "\f",
	n = "\n",
	r = "\r",
	t = "\t",
}

-- The UTF-8 bytes of a code point.
local function utf8_char(code: integer): string
	if code < 0x80 then
		return string.char(code)
	elseif code < 0x800 then
		return string.char(0xC0 + math.floor(code / 0x40), 0x80 + code % 0x40)
	elseif code < 0x10000 then
		return string.char(0xE0 + math.floor(code / 0x1000), 0x80 + math.floor(code / 0x40) % 0x40, 0x80 + code % 0x40)
	end
	return string.char(
		0xF0 + math.floor(code / 0x40000),
		0x80 + math.floor(code / 0x1000) % 0x40,
		0x80 + math.floor(code / 0x40) % 0x40,
		0x80 + code % 0x40
	)
end

function json.decode(text: string): any
	local pos = 1

	local function fail(what: string)
		error(("json: %s at byte %d"):format(what, pos), 0)
	end

	local function skip()
		pos = text:find("[^ \t\r\n]", pos) or #text + 1
	end

	local function hex4(at: integer): integer
		local digits = text:match("^%x%x%x%x", at)
		if not digits then
			pos = at - 2
			fail("bad \\u escape")
		end
		return math.floor(tonumber(digits, 16))
	end

	local function read_string(): string
		local parts: {string} = {}
		local start = pos
		pos = pos + 1
		while true do
			local stop = text:find('["\\]', pos)
			if not stop then
				pos = start
				fail("unterminated string")
			end
			parts[#parts + 1] = text:sub(pos, stop - 1)
			if text:sub(stop, stop) == '"' then
				pos = stop + 1
				return table.concat(parts)
			end
			local escape = text:sub(stop + 1, stop + 1)
			if escape == "u" then
				local code = hex4(stop + 2)
				pos = stop + 6
				-- a pair only with a low surrogate after it; any other escape is read on its own
				if code >= 0xD800 and code < 0xDC00 and text:sub(pos, pos + 1) == "\\u" then
					local low = hex4(pos + 2)
					if low >= 0xDC00 and low < 0xE000 then
						code = 0x10000 + (code - 0xD800) * 0x400 + (low - 0xDC00)
						pos = pos + 6
					end
				end
				parts[#parts + 1] = utf8_char(code)
			else
				local char = ESCAPES[escape]
				if not char then
					pos = stop
					fail("bad escape")
				end
				parts[#parts + 1] = char
				pos = stop + 2
			end
		end
	end

	local read_value: function(): any

	local function read_array(): {any}
		local list: {any} = {}
		pos = pos + 1
		skip()
		if text:sub(pos, pos) == "]" then
			pos = pos + 1
			return list
		end
		while true do
			list[#list + 1] = read_value()
			skip()
			local char = text:sub(pos, pos)
			if char ~= "]" and char ~= "," then
				fail("expected , or ]")
			end
			pos = pos + 1
			if char == "]" then
				return list
			end
		end
	end

	local function read_object(): {string: any}
		local object: {string: any} = {}
		pos = pos + 1
		skip()
		if text:sub(pos, pos) == "}" then
			pos = pos + 1
			return object
		end
		while true do
			skip()
			if text:sub(pos, pos) ~= '"' then
				fail("expected a key")
			end
			local key = read_string()
			skip()
			if text:sub(pos, pos) ~= ":" then
				fail("expected :")
			end
			pos = pos + 1
			object[key] = read_value()
			skip()
			local char = text:sub(pos, pos)
			if char ~= "}" and char ~= "," then
				fail("expected , or }")
			end
			pos = pos + 1
			if char == "}" then
				return object
			end
		end
	end

	local LITERALS: {string: any} = { ["true"] = true, ["false"] = false }

	read_value = function(): any
		skip()
		local char = text:sub(pos, pos)
		if char == "{" then
			return read_object()
		elseif char == "[" then
			return read_array()
		elseif char == '"' then
			return read_string()
		end
		local number = text:match("^-?%d+%.?%d*[eE]?[-+]?%d*", pos)
		if number then
			-- the pattern also takes "1-2", "1e" or "1.", which are no number: fail rather than read nil
			local n = tonumber(number)
			if not n then
				fail("bad number")
			end
			pos = pos + #number
			return n
		end
		for word, literal in pairs(LITERALS) do
			if text:sub(pos, pos + #word - 1) == word then
				pos = pos + #word
				return literal
			end
		end
		if text:sub(pos, pos + 3) == "null" then
			pos = pos + 4
			return nil
		end
		fail("unexpected character")
	end

	local value = read_value()
	skip()
	if pos <= #text then
		fail("trailing data")
	end
	return value
end

local NAMED: {string: string} = { ['"'] = '\\"', ["\\"] = "\\\\", ["\n"] = "\\n", ["\r"] = "\\r", ["\t"] = "\\t" }

local function escape(char: string): string
	return NAMED[char] or ("\\u%04x"):format(char:byte())
end

-- `s` as a JSON string: quotes, backslashes, newline, return and tab by name, any other control character as \u.
-- The e2e report writes its strings with it.
function json.string(s: string): string
	return '"' .. s:gsub('[%c"\\]', escape) .. '"'
end
local encode_string = json.string

-- A table marked as a list, so an empty one encodes as `[]` and not `{}`: `json.array({})`. A table with a [1] is
-- already an array; the mark also settles the empty case, which a table can't say about itself.
local ARRAYS = setmetatable({}, { __mode = "k" }) as {any: boolean}

-- `value`, which `json.encode` writes as an array (an empty one as `[]`). Generic, so it keeps its element type.
function json.array<T>(value: {T}): {T}
	ARRAYS[value as any] = true
	return value
end

-- Encodes strings, finite numbers, booleans and tables: a table with a [1], or one `json.array` marked, is an array;
-- any other an object with its keys sorted, so the same value always gives the same text.
function json.encode(value: any): string
	if value is string then
		return encode_string(value)
	elseif value is number then
		if value ~= value or value == math.huge or value == -math.huge then
			error("json: cannot encode " .. tostring(value), 2)
		end
		return ("%.14g"):format(value)
	elseif value is boolean then
		return tostring(value)
	elseif value is {any: any} then
		local parts: {string} = {}
		if value[1] ~= nil or ARRAYS[value] then
			for _, item in ipairs(value as {any}) do
				parts[#parts + 1] = json.encode(item)
			end
			return "[" .. table.concat(parts, ",") .. "]"
		end
		local keys: {string} = {}
		for key in pairs(value) do
			-- an object's keys are strings: another key would be looked up as its string and encode null
			if not key is string then
				error("json: cannot encode a " .. type(key) .. " key", 2)
			end
			keys[#keys + 1] = key as string
		end
		table.sort(keys)
		for _, key in ipairs(keys) do
			parts[#parts + 1] = encode_string(key) .. ":" .. json.encode(value[key])
		end
		return "{" .. table.concat(parts, ",") .. "}"
	end
	error("json: cannot encode a " .. type(value), 2)
end

return json
