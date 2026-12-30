-- The run's output: one progress line per test on stdout, and a JSON report the chaperone runner merges across workers.
local json = require("chaperone.json")
local runner = require("chaperone.runner")

local record report
end

local MARK: {runner.Status: string} = { passed = "ok", failed = "FAIL", skipped = "skip" }

-- The progress line for a result, plus its indented error.
function report.line(r: runner.Result): string
	local s = ("%-4s %s (%.2f s)"):format(MARK[r.status], runner.full_title(r.path, r.title), r.duration)
	if r.error then
		s = s .. "\n     " .. r.error:gsub("\n", "\n     ")
	end
	return s
end

local json_string = json.string

-- Encodes strings, numbers, booleans, lists and string-keyed tables (keys sorted) as JSON; an empty table is [].
function report.json(v: any): string
	local t = type(v)
	if t == "string" then
		return json_string(v as string)
	elseif t == "number" then
		local n = v as number
		assert(n == n and n ~= math.huge and n ~= -math.huge, "JSON has no NaN or infinity")
		return n % 1 == 0 and ("%d"):format(math.floor(n)) or ("%.17g"):format(n)
	elseif t == "boolean" then
		return tostring(v)
	elseif v == nil then
		return "null"
	end
	assert(t == "table", "cannot encode a " .. t .. " as JSON")
	local tbl = v as {any: any}
	local parts: {string} = {}
	if #(tbl as {any}) > 0 or next(tbl) == nil then
		for _, x in ipairs(tbl as {any}) do
			parts[#parts + 1] = report.json(x)
		end
		return "[" .. table.concat(parts, ",") .. "]"
	end
	local keys: {string} = {}
	for k in pairs(tbl) do
		assert(type(k) == "string", "JSON object keys must be strings")
		keys[#keys + 1] = k as string
	end
	table.sort(keys)
	for _, k in ipairs(keys) do
		parts[#parts + 1] = json_string(k) .. ":" .. report.json(tbl[k])
	end
	return "{" .. table.concat(parts, ",") .. "}"
end

-- The JSON report for one spec file's run (`shard`: this process's share of a sharded file, for the file name).
function report.encode(spec: string, worker: integer, results: {runner.Result}, shard?: runner.Shard): string
	local tests: {any} = {}
	for i, r in ipairs(results) do
		tests[i] = {
			path = r.path,
			title = r.title,
			status = r.status,
			order = r.order,
			error = r.error,
			duration = r.duration,
		}
	end
	return report.json({
		spec = spec,
		worker = worker,
		shard = shard and shard.index or nil,
		total = shard and shard.total or nil,
		summary = runner.summary(results),
		tests = tests,
	})
end

return report
