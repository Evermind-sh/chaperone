-- The plain files an e2e run reads and writes outside LÖVE's sandbox (goldens, recordings, reports, JSON beside the
-- report): whole files, and the folders they go in. Pure Lua `io`, so busted covers it; the save folder
-- is the driver's business (it goes through love.filesystem).
local shell = require("chaperone.shell")

local record files
end

-- The whole file at `path`, or nil when it can't be opened.
function files.read(path: string): string
	local f = io.open(path, "rb")
	if not f then
		return nil
	end
	local s = f:read("*a")
	f:close()
	return s
end

-- Writes `contents` to `path`, replacing it; raises when the file can't be opened.
function files.write(path: string, contents: string)
	local f = assert(io.open(path, "wb"))
	f:write(contents)
	f:close()
end

-- Makes the folder `path` and every one above it that is missing: `mkdir -p`, or on Windows cmd's `mkdir`, which
-- makes the folders above too.
function files.mkdir(path: string)
	if shell.windows then
		local native = shell.quote_windows((path:gsub("/", "\\")))
		os.execute("if not exist " .. native .. " mkdir " .. native)
	else
		os.execute("mkdir -p " .. shell.quote_sh(path))
	end
end

return files
