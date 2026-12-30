-- A stand-in for LuaSocket's `socket.http` that answers from a table of routes and keeps every request it was sent.
-- The game looks the client up with `require` on each call, so putting this in package.loaded is enough.
local fake_http = {}

-- Installs a fake answering `routes` ({ [url] = { body, code } }); any other URL fails like a network that is down.
function fake_http.install(routes)
	local real = package.loaded["socket.http"]
	local fake = { requests = {}, routes = routes }
	function fake.request(url, body)
		fake.requests[#fake.requests + 1] = { url = url, body = body, method = body and "POST" or "GET" }
		local answer = fake.routes[url]
		if not answer then
			return nil, "host not found"
		end
		return answer[1], answer[2] or 200, {}, "HTTP/1.1 200 OK"
	end
	function fake.remove()
		package.loaded["socket.http"] = real
	end
	package.loaded["socket.http"] = fake
	return fake
end

return fake_http
