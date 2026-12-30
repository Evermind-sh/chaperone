-- The network in an e2e run: blocked, with answers from routes. A spec never reaches a real server; a game's request
-- is answered from the routes the project config (config.network) and the test (`t:route`) give, and fails as an
-- unreachable server's would when none matches. Every request is kept for `t:requests()`.
--
-- The modules LÖVE ships for the network are replaced in package.loaded: LuaSocket (`socket`, `socket.core`,
-- `socket.http`, `socket.ftp`, `socket.smtp`), `ssl.https` for a game that brings LuaSec, and lua-enet (`enet`).
-- `socket.http` and `ssl.https` answer from the routes; the rest connect to nothing. `socket.url`, `ltn12` and `mime`
-- touch no network and stay as they are. A game with an HTTP client of its own calls `chaperone.request` instead in an
-- e2e run (README, "Sound and the network"). Pure Lua, so busted covers it.
local record network
	-- A request the game made.
	record Request
		method: string
		url: string
		headers: {string: string}
		body: string
	end

	-- A route's answer: `status` (default 200), `body` and `headers`; or `error`, what the client returns in place
	-- of an answer ("timeout", say).
	record Response
		status: integer
		body: string
		headers: {string: string}
		error: string
	end

	-- What a route answers with: a Response, or a function of the request that returns one (or nil: unreachable).
	type Route = Response | function(r: Request): Response

	record Network
		-- The project's routes (config.network) and the current test's (`t:route`), which come first.
		routes: {string: Route}
		test_routes: {string: Route}
		requests: {Request}

		-- The answer to `r` (nil and an error when no route matches), keeping `r`.
		request: function(self: Network, r: Request): Response, string
		-- Adds a route for the current test.
		route: function(self: Network, key: string, answer: Route)
		-- Drops the test's routes and the requests so far: a new test.
		reset: function(self: Network)
	end

	-- The network in the current e2e run, once installed; nil outside one.
	current: Network
end

local Network = network.Network

-- The route for `method url` in `routes`: a key "METHOD url" or "url" (any method), exactly; else the longest key
-- ending in "*" that the request starts with ("GET http://api.example/v1/*", "http://api.example/*").
local function find(routes: {string: network.Route}, method: string, url: string): network.Route
	local exact = routes[method .. " " .. url] or routes[url]
	if exact ~= nil then
		return exact
	end
	local best: network.Route
	local best_len = -1
	for key, answer in pairs(routes) do
		local prefix = key:match("^(.*)%*$")
		if prefix then
			local m, rest = prefix:match("^(%u+) (.*)$")
			local against = url
			if m then
				prefix = rest
				if m ~= method then
					against = nil
				end
			end
			if against and against:sub(1, #prefix) == prefix and #prefix > best_len then
				best, best_len = answer, #prefix
			end
		end
	end
	return best
end

function Network:request(r: network.Request): network.Response, string
	r.method = (r.method or "GET"):upper()
	r.headers = r.headers or {}
	self.requests[#self.requests + 1] = r
	local answer = find(self.test_routes, r.method, r.url)
	if answer == nil then
		answer = find(self.routes, r.method, r.url)
	end
	local response: network.Response
	if answer is function(network.Request): network.Response then
		response = answer(r)
	else
		response = answer as network.Response
	end
	if not response then
		return nil, ("chaperone: no route for %s %s (an e2e run blocks the network; give one in config.network or "
			.. "with t:route)"):format(r.method, r.url)
	end
	if response.error then
		return nil, response.error
	end
	return {
		status = response.status or 200,
		body = response.body or "",
		headers = response.headers or {},
	}
end

function Network:route(key: string, answer: network.Route)
	self.test_routes[key] = answer
end

function Network:reset()
	self.test_routes, self.requests = {}, {}
end

local mt: metatable<network.Network> = { __index = Network }

-- A network answering from `routes`.
function network.new(routes?: {string: network.Route}): network.Network
	return setmetatable({ routes = routes or {}, test_routes = {}, requests = {} }, mt)
end

local BLOCKED = "chaperone: an e2e run blocks the network"

local function blocked(): any, string
	return nil, BLOCKED
end

-- LuaSocket's helpers that touch no network, as LuaSocket defines them, for code that uses them through `socket`.
local function helpers(s: {string: any})
	s.skip = function(d: integer, ...: any): any...
		return select(d + 1, ...)
	end
	s.newtry = function(finalizer?: function()): function(...: any): any...
		return function(...: any): any...
			if not (...) then
				if finalizer then
					pcall(finalizer)
				end
				error({ (select(2, ...)) }, 0)
			end
			return ...
		end
	end
	s.try = (s.newtry as function(): any)()
	s.protect = function(f: function(...: any): any...): function(...: any): any...
		return function(...: any): any...
			local function settle(ok: boolean, ...: any): any...
				if ok then
					return ...
				end
				local e = ...
				if e is table then
					return nil, (e as {any})[1]
				end
				error(e, 0)
			end
			return settle(pcall(f, ...))
		end
	end
end

-- Reads an ltn12 source to its end.
local function drain(source: function(): string): string
	local parts: {string} = {}
	while true do
		local chunk = source()
		if not chunk then
			break
		end
		parts[#parts + 1] = chunk
	end
	return table.concat(parts)
end

-- An HTTP client with LuaSocket's `request` (socket.http's, which LuaSec's ssl.https shares) over `net`: the simple
-- form `request(url[, body])` returns the body, status, headers and status line; the generic form `request{url=,
-- method=, headers=, source=, sink=}` writes the body to `sink` and returns 1 and the same.
local function http_client(net: network.Network): {string: any}
	local client: {string: any} = { TIMEOUT = 60, USERAGENT = "LuaSocket 3.0", PORT = 80 }
	client.request = function(req: any, body?: string): any...
		if req is string then
			local r: network.Request = { method = body and "POST" or "GET", url = req, body = body }
			if body then
				r.headers = {
					["content-type"] = "application/x-www-form-urlencoded",
					["content-length"] = tostring(#body),
				}
			end
			local response, err = net:request(r)
			if not response then
				return nil, err
			end
			local status = response.status
			return response.body, status, response.headers, ("HTTP/1.1 %d"):format(status)
		end
		local t = req as {string: any}
		local source = t.source as function(): string
		local r: network.Request = {
			method = (t.method as string) or (source and "POST" or "GET"),
			url = t.url as string,
			headers = t.headers as {string: string},
			body = source and drain(source) or nil,
		}
		local response, err = net:request(r)
		if not response then
			return nil, err
		end
		local sink = t.sink as function(string): any
		if sink then
			sink(response.body)
			sink(nil)
		end
		local status = response.status
		return 1, status, response.headers, ("HTTP/1.1 %d"):format(status)
	end
	return client
end

-- The modules to put in package.loaded for a run on `net`, `now` the virtual clock for `socket.gettime`.
function network.modules(net: network.Network, now: function(): number): {string: any}
	local socket: {string: any} = {
		_VERSION = "LuaSocket 3.0 (chaperone: blocked)",
		gettime = now,
		sleep = function() end,
		select = function(): {any}, {any}, string
			return {}, {}, "timeout"
		end,
		dns = {
			toip = blocked,
			tohostname = blocked,
			getaddrinfo = blocked,
			getnameinfo = blocked,
			gethostname = function(): string
				return "localhost"
			end,
		},
	}
	for _, name in ipairs({
		"tcp",
		"tcp4",
		"tcp6",
		"udp",
		"udp4",
		"udp6",
		"connect",
		"connect4",
		"connect6",
		"bind",
	}) do
		socket[name] = blocked
	end
	helpers(socket)
	local http = http_client(net)
	local https = http_client(net)
	local mail = { send = blocked }
	local ftp = { get = blocked, put = blocked, command = blocked }
	local enet = {
		host_create = blocked,
		linked_version = function(): string
			return "chaperone: blocked"
		end,
	}
	socket.http, socket.smtp, socket.ftp = http, mail, ftp
	return {
		["socket"] = socket,
		["socket.core"] = socket,
		["socket.http"] = http,
		["socket.smtp"] = mail,
		["socket.ftp"] = ftp,
		["ssl.https"] = https,
		["enet"] = enet,
	}
end

-- Blocks the network for this process: the modules above in `loaded` (package.loaded), answering from `routes`.
function network.install(
	loaded: {string: any},
	routes: {string: network.Route},
	now: function(): number
): network.Network
	local net = network.new(routes)
	for name, module in pairs(network.modules(net, now)) do
		loaded[name] = module
	end
	network.current = net
	return net
end

return network
