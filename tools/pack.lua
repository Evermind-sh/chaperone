-- Packs the rock from the build: the source tarball the release puts on GitHub, and the rockspec that points at it.
--
--   luajit tools/pack.lua [<version>] [--url <tarball url>]
--
-- Writes dist/rock/chaperone-<version>.tar.gz and dist/rock/chaperone-<version>-1.rockspec. The version defaults to
-- packages/chaperone/package.json's, which Nx Release writes. The tarball holds compiled Lua (users need no Teal
-- compiler), each module's Teal source beside it (so a Teal project type-checks against the rock), the `chaperone`
-- command, README and LICENSE. The rockspec names the tarball's GitHub release URL and its MD5, so what luarocks.org
-- serves is exactly what the release tested; `--url` points it elsewhere (tools/smoke.sh uses a file:// URL).
local OWNER_REPO = "Evermind-sh/chaperone"
local SRC = "packages/chaperone/src"
local BUILT = "dist/packages/chaperone/src"

local function sh(command)
	local ok = os.execute(command)
	assert(ok == true or ok == 0, "failed: " .. command)
end

local function capture(command)
	local p = assert(io.popen(command))
	local text = p:read("*a")
	p:close()
	return text
end

local function read(path)
	local f = assert(io.open(path, "rb"))
	local text = f:read("*a")
	f:close()
	return text
end

local function write(path, text)
	local f = assert(io.open(path, "wb"))
	f:write(text)
	f:close()
end

local version, url
local i = 1
while i <= #arg do
	if arg[i] == "--url" then
		url = assert(arg[i + 1], "--url needs a value")
		i = i + 1
	else
		version = arg[i]
	end
	i = i + 1
end
version = version or read("packages/chaperone/package.json"):match('"version"%s*:%s*"([^"]+)"')
assert(version and version:match("^%d+%.%d+%.%d+[%w%.%-]*$"), "not a version: " .. tostring(version))
-- LuaRocks versions are numbers and dots; a prerelease like 1.0.0-rc.1 becomes 1.0.0rc1
local rock_version = version:gsub("%-", ""):gsub("(%a+)%.(%d+)", "%1%2")
local name = "chaperone-" .. version
local out = "dist/rock"
local stage = out .. "/" .. name
sh(("rm -rf %q && mkdir -p %q/bin"):format(out, stage))

-- every compiled module, and the Teal source each came from
local modules, sources = {}, {}
for file in capture(("cd %q && find chaperone -name '*.lua' | sort"):format(BUILT)):gmatch("[^\n]+") do
	local module = file:gsub("%.lua$", ""):gsub("/init$", ""):gsub("/", ".")
	modules[#modules + 1] = { module = module, file = "lua/" .. file }
	local tl = file:gsub("%.lua$", ".tl")
	sh(("mkdir -p %q && cp %q %q && cp %q %q"):format(
		(stage .. "/lua/" .. file):match("^(.*)/"), BUILT .. "/" .. file, stage .. "/lua/" .. file,
		SRC .. "/" .. tl, stage .. "/lua/" .. tl))
	sources[#sources + 1] = { key = file:gsub("%.lua$", "_tl"):gsub("/", "."), file = "lua/" .. tl }
end
assert(#modules > 0, BUILT .. " has no modules: build first")

-- the version the command reports
local cli = stage .. "/lua/chaperone/cli/init.lua"
local text, n = read(cli):gsub('cli%.VERSION = "scm"', ('cli.VERSION = %q'):format(version))
assert(n == 1, "cli/init.lua no longer sets cli.VERSION")
write(cli, text)
sh(("cp packages/chaperone/bin/chaperone.lua %q/bin/chaperone.lua && cp README.md LICENSE %q/"):format(stage, stage))

-- COPYFILE_DISABLE keeps macOS's tar from adding ._ files
local tarball = name .. ".tar.gz"
sh(("cd %q && COPYFILE_DISABLE=1 tar -czf %q %q"):format(out, tarball, name))
local md5 = capture(("(md5 -q %q || md5sum %q) 2>/dev/null"):format(out .. "/" .. tarball, out .. "/" .. tarball))
	:match("%x+")
assert(md5 and #md5 == 32, "cannot hash the tarball")

local lines = {}
local function add(line)
	lines[#lines + 1] = line
end
add('rockspec_format = "3.0"')
add('package = "chaperone"')
add(('version = "%s-1"'):format(rock_version))
add("source = {")
add(('\turl = "%s",'):format(url or ("https://github.com/%s/releases/download/v%s/%s"):format(OWNER_REPO, version, tarball)))
add(('\tmd5 = "%s",'):format(md5))
add(('\tdir = "%s",'):format(name))
add("}")
add("description = {")
add('\tsummary = "Playwright-style end-to-end tests for LÖVE games",')
add("\tdetailed = [[")
add("Specs drive the real game inside LÖVE with a fixed dt, virtual clocks and virtual input, and check it with")
add("expectations and golden screenshots. Runs each spec file in its own process, records videos and timelines,")
add("replays recorded play, and lets an outside program or an ACP agent (through lua-acp-client) play the game.")
add("]],")
add(('\thomepage = "https://github.com/%s",'):format(OWNER_REPO))
add(('\tissues_url = "https://github.com/%s/issues",'):format(OWNER_REPO))
add('\tlicense = "MIT",')
add('\tlabels = { "love2d", "love", "testing", "e2e", "teal" },')
add("}")
-- the one dependency: lua-acp-client, which `chaperone agent --agent` hosts an ACP agent with (tools/setup.sh pins the
-- same version for development)
add('dependencies = { "lua >= 5.1", "lua-acp-client >= 0.1.0, < 0.2" }')
add("build = {")
add('\ttype = "builtin",')
add("\tmodules = {")
for _, m in ipairs(modules) do
	add(('\t\t["%s"] = "%s",'):format(m.module, m.file))
end
add("\t},")
add("\tinstall = {")
add("\t\t-- each module's Teal source beside its Lua, for Teal projects: the key's last part names no file, the")
add("\t\t-- source's own name is kept")
add("\t\tlua = {")
for _, s in ipairs(sources) do
	add(('\t\t\t["%s"] = "%s",'):format(s.key, s.file))
end
add("\t\t},")
add('\t\tbin = { chaperone = "bin/chaperone.lua" },')
add("\t},")
add("}")
local rockspec = ("%s/chaperone-%s-1.rockspec"):format(out, rock_version)
write(rockspec, table.concat(lines, "\n") .. "\n")
sh(("rm -rf %q"):format(stage))
print(rockspec)
print(out .. "/" .. tarball)
