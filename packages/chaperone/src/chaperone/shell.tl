-- Two small pieces every module that shells out or reads system files needs: an argument single-quoted for the shell,
-- and a call that answers a fallback instead of raising. Pure Lua, so a game and the runner can share one copy.
local record shell
	-- Whether commands go to Windows' command line rather than `sh`, as this Lua's package.config says; a spec may
	-- set it.
	windows: boolean
end

shell.windows = package.config:sub(1, 1) == "\\"

-- `text` as one `sh` argument, whatever it holds. A quote inside closes the string, escapes itself and reopens it, so a
-- network called "Bob's Wi-Fi" or a folder with a quote in it reaches the command intact instead of breaking it (or
-- running whatever followed the quote).
function shell.quote_sh(text: string): string
	return "'" .. text:gsub("'", "'\\''") .. "'"
end

-- `text` as one argument of a Windows command line, read back as the C runtime splits one (CommandLineToArgvW's
-- rules): left bare when it has no space, tab or quote, else quoted, with each run of backslashes doubled where a
-- quote follows it.
function shell.quote_windows(text: string): string
	if text ~= "" and not text:find('[ \t\n\v"]') then
		return text
	end
	local quoted = text:gsub('(\\*)"', function(slashes: string): string
		return slashes .. slashes .. '\\"'
	end):gsub("(\\+)$", "%1%1")
	return '"' .. quoted .. '"'
end

-- `text` as one argument for this machine's command line.
function shell.quote(text: string): string
	if shell.windows then
		return shell.quote_windows(text)
	end
	return shell.quote_sh(text)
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
