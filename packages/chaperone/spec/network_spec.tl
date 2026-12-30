-- chaperone.network: the blocked network, its routes, and the modules that stand in for LuaSocket and friends.
local assert = require("luassert")
local network = require("chaperone.network")

describe("network routes", function()
	it("answer exactly, by method and url or url alone, then by the longest prefix", function()
		local net = network.new({
			["GET http://a.test/x"] = { body = "get x" },
			["http://a.test/y"] = { body = "any y", status = 201, headers = { ["x-y"] = "1" } },
			["http://a.test/*"] = { body = "anything" },
			["http://a.test/deep/*"] = { body = "deeper" },
			["POST http://a.test/form/*"] = { body = "posted" },
		})
		assert.equal("get x", (net:request({ url = "http://a.test/x" })).body)
		local y = net:request({ method = "put", url = "http://a.test/y" })
		assert.same({ status = 201, body = "any y", headers = { ["x-y"] = "1" } }, y)
		assert.equal("anything", (net:request({ method = "POST", url = "http://a.test/x" })).body)
		assert.equal("deeper", (net:request({ url = "http://a.test/deep/z" })).body)
		assert.equal("posted", (net:request({ method = "POST", url = "http://a.test/form/1" })).body)
		assert.equal("anything", (net:request({ url = "http://a.test/form/1" })).body)
		assert.equal(6, #net.requests)
		assert.equal("PUT", net.requests[2].method)
		assert.same({}, net.requests[1].headers)
	end)

	it("fail as an unreachable server does when none matches, or with the route's error", function()
		local net = network.new()
		local response, err = net:request({ url = "http://b.test/" })
		assert.is_nil(response)
		assert.matches("no route for GET http://b.test/", err)
		net:route("http://b.test/", { error = "timeout" })
		response, err = net:request({ url = "http://b.test/" })
		assert.is_nil(response)
		assert.equal("timeout", err)
	end)

	it("take a test's routes first, from functions too, until the next test", function()
		local net = network.new({ ["http://c.test/"] = { body = "project" } })
		net:route("http://c.test/", function(r: network.Request): network.Response
			return { body = "test saw " .. r.method }
		end)
		local answer = net:request({ url = "http://c.test/" })
		assert.same({ status = 200, body = "test saw GET", headers = {} }, answer)
		net:route("http://c.test/none", function(): network.Response
			return nil
		end)
		assert.is_nil(net:request({ url = "http://c.test/none" }))
		net:reset()
		assert.equal("project", (net:request({ url = "http://c.test/" })).body)
		assert.equal(1, #net.requests)
	end)
end)

describe("network modules", function()
	local function install(): {string: any}, network.Network
		local loaded: {string: any} = {}
		local net = network.install(loaded, {
			["http://d.test/"] = { body = "hello" },
			["POST http://d.test/post"] = function(r: network.Request): network.Response
				return { body = "got " .. r.body, status = 202 }
			end,
		}, function(): number
			return 12.5
		end)
		return loaded, net
	end

	it("put stand-ins for every network module in package.loaded", function()
		local loaded, net = install()
		assert.equal(net, network.current)
		for _, name in ipairs({
			"socket",
			"socket.core",
			"socket.http",
			"socket.smtp",
			"socket.ftp",
			"ssl.https",
			"enet",
		}) do
			assert.is_table(loaded[name])
		end
	end)

	it("answer socket.http's simple form", function()
		local loaded, net = install()
		local http = loaded["socket.http"] as {string: function(...: any): any...}
		local body, status, headers, line = http.request("http://d.test/")
		assert.same({ "hello", 200, {}, "HTTP/1.1 200" }, { body, status, headers, line })
		body, status = http.request("http://d.test/post", "a=1")
		assert.same({ "got a=1", 202 }, { body, status })
		assert.same({
			["content-type"] = "application/x-www-form-urlencoded",
			["content-length"] = "3",
		}, net.requests[2].headers)
		local none, err = http.request("http://d.test/missing")
		assert.is_nil(none)
		assert.matches("no route", err as string)
	end)

	it("answer the generic form through ltn12 sources and sinks", function()
		local loaded, net = install()
		local https = loaded["ssl.https"] as {string: function(...: any): any...}
		local chunks = { "a=", "2" }
		local out: {string} = {}
		local one, status, _, line = https.request({
			url = "http://d.test/post",
			source = function(): string
				return table.remove(chunks, 1)
			end,
			sink = function(chunk: string): boolean
				out[#out + 1] = chunk
				return true
			end,
		})
		assert.same({ 1, 202, "HTTP/1.1 202" }, { one, status, line })
		assert.same({ "got a=2" }, out)
		assert.equal("POST", net.requests[1].method)
		one, status = https.request({ url = "http://d.test/", method = "HEAD", headers = { a = "b" } })
		assert.same({ 1, 200 }, { one, status })
		local none, err = https.request({ url = "http://d.test/missing" })
		assert.is_nil(none)
		assert.matches("no route", err as string)
	end)

	it("connect LuaSocket, its mail and file clients and enet to nothing", function()
		local loaded = install()
		local socket = loaded["socket"] as {string: any}
		for _, name in ipairs({ "tcp", "udp", "connect", "bind" }) do
			local made, err = (socket[name] as function(): any, string)()
			assert.is_nil(made)
			assert.matches("blocks the network", err)
		end
		local dns = socket.dns as {string: function(): any, string}
		assert.is_nil((dns.toip()))
		assert.equal("localhost", dns.gethostname())
		assert.equal(12.5, (socket.gettime as function(): number)())
		(socket.sleep as function(number))(1)
		local r, w, err = (socket.select as function(): {any}, {any}, string)()
		assert.same({ {}, {}, "timeout" }, { r, w, err })
		assert.is_nil(((loaded["socket.smtp"] as {string: function(): any}).send)())
		assert.is_nil(((loaded["socket.ftp"] as {string: function(): any}).get)())
		local enet = loaded["enet"] as {string: function(): any}
		assert.is_nil(enet.host_create())
		assert.matches("blocked", enet.linked_version() as string)
	end)

	it("keep LuaSocket's helpers that touch no network", function()
		local socket = install()["socket"] as {string: any}
		local skip = socket.skip as function(integer, ...: any): any...
		assert.same({ "c" }, { skip(2, "a", "b", "c") })
		local closed = false
		local try = (socket.newtry as function(function()): function(...: any): any...)(function()
			closed = true
		end)
		assert.equal("fine", (try("fine")))
		local protect = socket.protect as function(function(...: any): any...): function(...: any): any...
		local guarded = protect(function(ok: boolean): any...
			return try(ok, "went wrong")
		end)
		assert.same({ true, "went wrong" }, { guarded(true) })
		assert.same({ nil, "went wrong" }, { guarded(false) })
		assert.is_true(closed)
		assert.has_error(function()
			protect(function()
				error("a real error", 0)
			end)()
		end, "a real error")
		assert.has_error(function()
			(socket.try as function(...: any))(nil, "plain")
		end)
	end)
end)
