-- Matchers for e2e specs, Playwright style: `t:expect(v):to_be(x)` checks once; `t:poll(fn):to_be(x)` re-reads `fn`
-- every frame until it passes or its timeout (game time) runs out. `.never` negates either.
--
-- Nothing here touches love.*: a poll is handed a `wait` function that advances one frame, so the matchers run
-- headless in specs.
local record expect
	-- A failed expectation: raised as an error value so the runner can tell it from a crash.
	record Failure
		message: string
		-- Always true; marks the table as a failure.
		e2e_failure: boolean
	end

	-- Advances the game one frame and returns the game seconds that frame covered.
	type Wait = function(): number

	record Expectation<T>
		never: Expectation<T>
		to_be: function(self: Expectation<T>, expected: T)
		to_equal: function(self: Expectation<T>, expected: T)
		to_be_truthy: function(self: Expectation<T>)
		to_be_nil: function(self: Expectation<T>)
		to_be_close_to: function(self: Expectation<T>, expected: number, within?: number)
		to_be_greater_than: function(self: Expectation<T>, n: number)
		to_be_less_than: function(self: Expectation<T>, n: number)
		to_match: function(self: Expectation<T>, pattern: string)
		to_contain: function(self: Expectation<T>, item: any)
		to_satisfy: function(self: Expectation<T>, check: (function(T): boolean), description?: string)
	end

	-- Raises a failed expectation with `message` (for spec helpers).
	fail: function(message: string)
end

-- True when `e` is a failed expectation (as opposed to a crash in the spec or the game).
function expect.is_failure(e: any): boolean
	return type(e) == "table" and (e as expect.Failure).e2e_failure == true
end

local function fail(message: string)
	local f: expect.Failure = { message = message, e2e_failure = true }
	error(f, 0)
end

local function sorted_keys(t: {any: any}): {any}
	local keys: {any} = {}
	for k in pairs(t) do
		keys[#keys + 1] = k
	end
	table.sort(keys, function(a: any, b: any): boolean
		if type(a) == type(b) and (type(a) == "number" or type(a) == "string") then
			return (a as string) < (b as string)
		end
		return type(a) < type(b)
	end)
	return keys
end

-- A short, stable, readable rendering of a value for failure messages.
function expect.show(v: any, depth?: integer): string
	depth = depth or 0
	if type(v) == "string" then
		return ("%q"):format(v as string)
	elseif type(v) ~= "table" then
		return tostring(v)
	elseif depth >= 3 then
		return "{...}"
	end
	local t = v as {any: any}
	local parts: {string} = {}
	local n = #(t as {any})
	for i = 1, n do
		parts[#parts + 1] = expect.show(t[i], depth + 1)
	end
	for _, k in ipairs(sorted_keys(t)) do
		local listed = type(k) == "number" and (k as number) % 1 == 0 and (k as number) >= 1 and (k as number) <= n
		if not listed then
			local key = type(k) == "string" and (k as string):match("^[%a_][%w_]*$") and k as string
				or "[" .. expect.show(k, depth + 1) .. "]"
			parts[#parts + 1] = key .. " = " .. expect.show(t[k], depth + 1)
		end
	end
	return "{ " .. table.concat(parts, ", ") .. " }"
end

-- Deep equality: tables compare key by key, everything else with ==.
function expect.equal(a: any, b: any): boolean
	if a == b then
		return true
	end
	if type(a) ~= "table" or type(b) ~= "table" then
		return false
	end
	local ta, tb = a as {any: any}, b as {any: any}
	for k, v in pairs(ta) do
		if not expect.equal(v, tb[k]) then
			return false
		end
	end
	for k in pairs(tb) do
		if ta[k] == nil then
			return false
		end
	end
	return true
end

-- One check: returns whether `actual` passes and the message to show if it doesn't (written for the un-negated form;
-- `never` turns "expected X" into "expected not X").
local type Check = function(actual: any): boolean, string

local function contains(haystack: any, item: any): boolean
	if type(haystack) == "string" and type(item) == "string" then
		return (haystack as string):find(item as string, 1, true) ~= nil
	elseif type(haystack) == "table" then
		for _, v in pairs(haystack as {any: any}) do
			if expect.equal(v, item) then
				return true
			end
		end
	end
	return false
end

local function number_check(op: string, n: number, test: function(number, number): boolean): Check
	return function(actual: any): boolean, string
		local ok = type(actual) == "number" and test(actual as number, n)
		return ok, ("expected %s to be %s %s"):format(expect.show(actual), op, expect.show(n))
	end
end

-- Builds an Expectation whose matchers run `run(check)`; `run` decides between once and polling.
local function build<T>(run: function(check: Check, negate: boolean)): expect.Expectation<T>
	local function make(negate: boolean): expect.Expectation<T>
		local e: expect.Expectation<T> = {}
		local function m(check: Check)
			run(check, negate)
		end
		function e:to_be(expected: T)
			m(function(actual: any): boolean, string
				return actual == expected, ("expected %s to be %s"):format(expect.show(actual), expect.show(expected))
			end)
		end
		function e:to_equal(expected: T)
			m(function(actual: any): boolean, string
				local ok = expect.equal(actual, expected)
				return ok, ("expected %s to equal %s"):format(expect.show(actual), expect.show(expected))
			end)
		end
		function e:to_be_truthy()
			m(function(actual: any): boolean, string
				return actual ~= nil and actual ~= false, ("expected %s to be truthy"):format(expect.show(actual))
			end)
		end
		function e:to_be_nil()
			m(function(actual: any): boolean, string
				return actual == nil, ("expected %s to be nil"):format(expect.show(actual))
			end)
		end
		function e:to_be_close_to(expected: number, within?: number)
			local eps = within or 1e-6
			m(function(actual: any): boolean, string
				local ok = type(actual) == "number" and math.abs(actual as number - expected) <= eps
				return ok, ("expected %s to be within %s of %s"):format(expect.show(actual), eps, expected)
			end)
		end
		function e:to_be_greater_than(n: number)
			m(number_check("greater than", n, function(a: number, b: number): boolean
				return a > b
			end))
		end
		function e:to_be_less_than(n: number)
			m(number_check("less than", n, function(a: number, b: number): boolean
				return a < b
			end))
		end
		function e:to_match(pattern: string)
			m(function(actual: any): boolean, string
				local ok = type(actual) == "string" and (actual as string):match(pattern) ~= nil
				return ok, ("expected %s to match %q"):format(expect.show(actual), pattern)
			end)
		end
		function e:to_contain(item: any)
			m(function(actual: any): boolean, string
				return contains(actual, item), ("expected %s to contain %s"):format(
					expect.show(actual),
					expect.show(item)
				)
			end)
		end
		function e:to_satisfy(check: (function(T): boolean), description?: string)
			m(function(actual: any): boolean, string
				local what = description or "the check"
				return check(actual as T) == true, ("expected %s to satisfy %s"):format(expect.show(actual), what)
			end)
		end
		return e
	end
	local e = make(false)
	e.never = make(true)
	return e
end

local function verdict(check: Check, actual: any, negate: boolean): boolean, string
	local ok, message = check(actual)
	if negate then
		return not ok, (message:gsub("^expected (.-) to ", "expected %1 not to "))
	end
	return ok, message
end

-- An expectation on a value, checked once.
function expect.value<T>(actual: T): expect.Expectation<T>
	return build(function(check: Check, negate: boolean)
		local ok, message = verdict(check, actual, negate)
		if not ok then
			fail(message)
		end
	end)
end

-- An expectation on `read()`, re-read after each `wait()` until it passes or `timeout` game seconds have gone by.
function expect.poll<T>(read: function(): T, wait: expect.Wait, timeout: number): expect.Expectation<T>
	return build(function(check: Check, negate: boolean)
		local waited: number = 0
		while true do
			local ok, message = verdict(check, read(), negate)
			if ok then
				return
			elseif waited >= timeout then
				fail(("%s (polled for %.2f s)"):format(message, waited))
			end
			waited = waited + wait()
		end
	end)
end

expect.fail = fail

return expect
