-- The plain files an e2e run reads and writes outside LÖVE's sandbox (goldens, recordings, reports, JSON beside the
-- report): whole files, and the `mkdir -p` the output folders need. Pure Lua `io`, so busted covers it; the save folder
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

-- `mkdir -p path`, quoted for the shell.
function files.mkdir(path: string)
	os.execute("mkdir -p " .. shell.quote(path))
end

return files
