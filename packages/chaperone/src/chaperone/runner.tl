-- The test registry and runner: a spec file builds a tree of groups, tests and lifecycle hooks through a Suite, and
-- `run` walks it in order with a context value the caller supplies (the driver's `T`). Everything is synchronous: a
-- test steps the game by calling into the context, so there are no coroutines and a failure is a plain error.
--
-- Hooks follow Playwright: `before_all`/`after_all` run once per group around the tests in it that run (and not at all
-- if none do); `before_each` runs outermost group first, `after_each` innermost first, and every after hook runs even
-- when the test or an earlier hook failed. A failing `before_all` fails every test in its group without running them.
local expect = require("chaperone.expect")

local record runner
	enum Status
		"passed"
		"failed"
		"skipped"
	end

	type Hook<C> = function(t: C)

	-- One registered test or group (Teal has no record unions, so one record with a `kind`).
	record Node<C>
		kind: Kind
		title: string
		parent: Node<C>
		-- tests
		body: Hook<C>
		mode: Mode
		-- groups
		children: {Node<C>}
		before_all: {Hook<C>}
		after_all: {Hook<C>}
		before_each: {Hook<C>}
		after_each: {Hook<C>}
	end

	enum Kind
		"group"
		"test"
	end

	enum Mode
		"run"
		"skip"
		"only"
	end

	-- What a spec file's body is handed to register tests and hooks.
	record Suite<C>
		test: function(self: Suite<C>, title: string, body: Hook<C>)
		-- Registered but not run (reported as skipped).
		skip: function(self: Suite<C>, title: string, body: Hook<C>)
		-- While any test in the file is `only`, the others are skipped.
		only: function(self: Suite<C>, title: string, body: Hook<C>)
		describe: function(self: Suite<C>, title: string, body: function(s: Suite<C>))
		before_all: function(self: Suite<C>, hook: Hook<C>)
		after_all: function(self: Suite<C>, hook: Hook<C>)
		before_each: function(self: Suite<C>, hook: Hook<C>)
		after_each: function(self: Suite<C>, hook: Hook<C>)
	end

	-- A spec file's tests, ready to run.
	record File<C>
		root: Node<C>
		-- The command line the game's first load gets, as a launch with those arguments would (nil: none).
		args: {string}
	end

	record Result
		-- Group titles and the test title, outermost first.
		path: {string}
		title: string
		status: Status
		-- The test's place in the file, 1-based, in registration order: a shard reports its own tests' orders, and
		-- the chaperone runner merges a file's shards back by them.
		order: integer
		-- @optional
		error: string
		-- Seconds as measured by `Options.now` (game time in the driver).
		duration: number
	end

	record Options<C>
		-- Only tests whose full title ("group › test") contains this (plain text, not a pattern).
		-- @optional
		grep: string
		-- Run only this process's share of the selected tests, round robin in registration order: a long file's
		-- independent tests split across processes (`chaperone run`). Absent runs them all.
		-- @optional
		shard: Shard
		-- The current time, for durations. Defaults to 0 (no timing).
		-- @optional
		now: function(): number
		-- @optional
		on_start: function(path: {string}, title: string)
		-- @optional
		on_result: function(r: Result)
	end

	-- The 1-based `index` of `total` shards a process runs.
	record Shard
		index: integer
		total: integer
	end
end

local type Hook = runner.Hook
local type Node = runner.Node
local type Result = runner.Result

local function group<C>(title: string, parent: Node<C>): Node<C>
	return {
		kind = "group",
		title = title,
		parent = parent,
		children = {},
		before_all = {},
		after_all = {},
		before_each = {},
		after_each = {},
	}
end

local function suite_for<C>(g: Node<C>): runner.Suite<C>
	local s: runner.Suite<C> = {}
	local function add(title: string, body: Hook<C>, mode: runner.Mode)
		assert(type(title) == "string" and type(body) == "function", "a test needs a title and a body")
		table.insert(g.children, { kind = "test", title = title, parent = g, body = body, mode = mode })
	end
	function s:test(title: string, body: Hook<C>)
		add(title, body, "run")
	end
	function s:skip(title: string, body: Hook<C>)
		add(title, body, "skip")
	end
	function s:only(title: string, body: Hook<C>)
		add(title, body, "only")
	end
	function s:describe(title: string, body: function(s: runner.Suite<C>))
		local child = group(title, g)
		table.insert(g.children, child)
		body(suite_for(child))
	end
	function s:before_all(hook: Hook<C>)
		table.insert(g.before_all, hook)
	end
	function s:after_all(hook: Hook<C>)
		table.insert(g.after_all, hook)
	end
	function s:before_each(hook: Hook<C>)
		table.insert(g.before_each, hook)
	end
	function s:after_each(hook: Hook<C>)
		table.insert(g.after_each, hook)
	end
	return s
end

-- Registers a file's tests: `body` receives the top-level Suite.
function runner.file<C>(body: function(s: runner.Suite<C>), args?: {string}): runner.File<C>
	local root = group("", nil as Node<C>)
	body(suite_for(root))
	return { root = root, args = args }
end

local function path_of<C>(n: Node<C>): {string}
	local out: {string} = {}
	local g = n.parent
	while g and g.parent do
		table.insert(out, 1, g.title)
		g = g.parent
	end
	return out
end

-- "group › sub › test".
function runner.full_title(path: {string}, title: string): string
	local parts: {string} = {}
	for _, p in ipairs(path) do
		parts[#parts + 1] = p
	end
	parts[#parts + 1] = title
	return table.concat(parts, " › ")
end

local function has_only<C>(n: Node<C>): boolean
	if n.kind == "test" then
		return n.mode == "only"
	end
	for _, c in ipairs(n.children) do
		if has_only(c) then
			return true
		end
	end
	return false
end

-- The spec-file line an error came from, picked out of a traceback (`*_e2e.lua:<line>`).
local function spec_line(trace: string): string
	for line in trace:gmatch("[^\n]+") do
		local where = line:match("([^%s]*_e2e%.lua:%d+)")
		if where then
			return where
		end
	end
	return nil
end

-- A readable message for an error raised by a hook or test: expectation failures keep their message plus the spec
-- line; crashes keep the traceback.
function runner.describe_error(e: any, trace: string): string
	if expect.is_failure(e) then
		local message = (e as expect.Failure).message
		local where = spec_line(trace)
		return where and (where .. ": " .. message) or message
	end
	return tostring(e) .. "\n" .. trace
end

local function call<C>(fn: Hook<C>, t: C): string
	local err: string
	xpcall(function()
		fn(t)
	end, function(e: any): any
		err = runner.describe_error(e, debug.traceback("", 2))
		return e
	end)
	return err
end

-- Runs a list of hooks in order and returns the first error; with `all`, keeps going after a failure.
local function call_all<C>(hooks: {Hook<C>}, t: C, all: boolean): string
	local first: string
	for _, h in ipairs(hooks) do
		local err = call(h, t)
		first = first or err
		if err and not all then
			return first
		end
	end
	return first
end

-- The groups from the root down to `g`.
local function chain<C>(g: Node<C>): {Node<C>}
	local out: {Node<C>} = {}
	while g do
		table.insert(out, 1, g)
		g = g.parent
	end
	return out
end

-- Runs every test in `file` with context `t`, in registration order, and returns the results. With `o.shard`, only
-- that process's share runs (round robin, so uneven test durations balance); orders number every test either way.
function runner.run<C>(file: runner.File<C>, t: C, opts?: runner.Options<C>): {Result}
	local o: runner.Options<C> = opts or {}
	local now = o.now or function(): number
		return 0
	end
	local only = has_only(file.root)
	local results: {Result} = {}
	local shard = o.shard or { index = 1, total = 1 }

	local function grepped(n: Node<C>): boolean
		return not o.grep or runner.full_title(path_of(n), n.title):find(o.grep, 1, true) ~= nil
	end

	-- Whether test `n` is picked to run at all (groups ask `runs`, which also weighs the shard).
	local function selected(n: Node<C>): boolean
		if n.mode == "skip" or (only and n.mode ~= "only") then
			return false
		end
		return grepped(n)
	end

	-- Every test a shard may report, in the file's order: one pass before anything runs, so the order doesn't depend
	-- on which shard is reading it. A test counts whether it runs or is reported skipped (a `skip`, or not the `only`
	-- one), so the shards merge back into the file's order.
	local order_of: {Node<C>: integer} = {}
	local count = 0
	local function number(n: Node<C>)
		if n.kind == "group" then
			for _, c in ipairs(n.children) do
				number(c)
			end
		elseif grepped(n) then
			count = count + 1
			order_of[n] = count
		end
	end
	number(file.root)

	-- Whether this process runs (or, skipped, reports) a test: round robin over the file's reported tests.
	local function mine(n: Node<C>): boolean
		return (order_of[n] - 1) % shard.total == shard.index - 1
	end

	-- Whether this process runs a test of `n`: a group's hooks run only for a shard that runs one of its tests.
	local function runs(n: Node<C>): boolean
		if n.kind == "group" then
			for _, c in ipairs(n.children) do
				if runs(c) then
					return true
				end
			end
			return false
		end
		return selected(n) and mine(n)
	end

	local function report(n: Node<C>, status: runner.Status, err: string, started: number)
		local r: Result = {
			path = path_of(n),
			title = n.title,
			status = status,
			order = order_of[n] or 0,
			error = err,
			duration = now() - started,
		}
		results[#results + 1] = r
		if o.on_result then
			o.on_result(r)
		end
	end

	local function run_test(n: Node<C>, broken: string)
		if not selected(n) then
			-- skipped tests are reported, by the one shard that owns them; ones the grep filters out are not reported
			-- at all
			if grepped(n) and mine(n) then
				report(n, "skipped", nil, now())
			end
			return
		end
		-- another process's share of this file runs it, so this one says nothing about it
		if not mine(n) then
			return
		end
		local path = path_of(n)
		if o.on_start then
			o.on_start(path, n.title)
		end
		local started = now()
		if broken then
			report(n, "failed", "before_all failed: " .. broken, started)
			return
		end
		local groups = chain(n.parent)
		local err: string
		local entered = 0
		for i, g in ipairs(groups) do
			entered = i
			err = call_all(g.before_each, t, false)
			if err then
				break
			end
		end
		if not err then
			err = call(n.body, t)
		end
		for i = entered, 1, -1 do
			local after = call_all(groups[i].after_each, t, true)
			err = err or after
		end
		report(n, err and "failed" or "passed", err, started)
	end

	local function run_group(g: Node<C>, broken: string)
		local active = runs(g)
		local own: string
		if active and not broken then
			own = call_all(g.before_all, t, false)
		end
		for _, c in ipairs(g.children) do
			if c.kind == "group" then
				run_group(c, broken or own)
			else
				run_test(c, broken or own)
			end
		end
		if active and not broken then
			local after = call_all(g.after_all, t, true)
			if after then
				-- an after_all failure is reported against the group, since its tests already finished
				local r: Result = {
					path = path_of(g),
					title = (g.title ~= "" and g.title or "file") .. " (after_all)",
					status = "failed",
					-- last in its file, after the tests it wrapped
					order = count + 1,
					error = after,
					duration = 0,
				}
				results[#results + 1] = r
				if o.on_result then
					o.on_result(r)
				end
			end
		end
	end

	run_group(file.root, nil)
	return results
end

-- Counts of each status.
function runner.summary(results: {Result}): {runner.Status: integer}
	local out: {runner.Status: integer} = { passed = 0, failed = 0, skipped = 0 }
	for _, r in ipairs(results) do
		out[r.status] = out[r.status] + 1
	end
	return out
end

return runner
