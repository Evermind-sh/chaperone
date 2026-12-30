-- Two small pieces every module that shells out or reads system files needs: an argument single-quoted for the shell,
-- and a call that answers a fallback instead of raising. Pure Lua, so a game and the runner can share one copy.
local record shell
end

-- `text` as one shell argument, whatever it holds. A quote inside closes the string, escapes itself and reopens it, so
-- a network called "Bob's Wi-Fi" or a folder with a quote in it reaches the command intact instead of breaking it (or
-- running whatever followed the quote).
function shell.quote(text: string): string
	return "'" .. text:gsub("'", "'\\''") .. "'"
end

-- What `f` returns, or `fallback` when it raises. A signal that lands while a file or a pipe is read (something
-- stopping the app, a child exiting) makes LuaJIT raise "Interrupted system call" from inside the read; callers that
-- promise never to raise run their reads under this and answer like a missing file, to ask again later.
function shell.quiet<T>(fallback: T, f: function(): T): T
	local ok, out = pcall(f)
	if ok then
		return out
	end
	return fallback
end

return shell
