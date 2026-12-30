-- A virtual love.audio for e2e runs: Sources that play on the virtual clock and make no sound, and a log of every
-- sound the game started, for `t:sounds()` and `t:expect_sound(...)`. A Source keeps everything LÖVE's does that a
-- game reads back (playing, looping, volume, pitch, position in it), stops by itself when a sound that doesn't loop
-- reaches its end, and takes every other setter (effects, filters, position in space) without doing anything. Pure Lua
-- over a clock and a way to read a sound's length, so busted covers it; chaperone.virtual installs it over
-- love.audio.
local record audio
	-- What a sound is, from what it was made of: seconds long (nil: not known), samples a second and channels.
	record Info
		duration: number
		rate: number
		channels: integer
	end

	-- A sound the game started.
	record Play
		-- The file it was loaded from, or nil for one made from sound data.
		name: string
		source: Source
		-- The virtual monotonic clock when it started.
		at: number
		looping: boolean
		-- Its own volume and the master volume, multiplied.
		volume: number
		pitch: number
		-- Started again after a pause, not from the start or a stop.
		resumed: boolean
	end

	record Source
		name: string
		kind: string
		mixer: Mixer
		-- What it was made from, and what that is (read on first need).
		what: any
		info: Info
		playing: boolean
		paused: boolean
		looping: boolean
		volume: number
		pitch: number
		-- Seconds into the sound at `since` on the clock.
		offset: number
		since: number
		-- Every other setter's last values, so the matching getter answers them.
		settings: {string: {any}}

		play: function(self: Source): boolean
		stop: function(self: Source)
		pause: function(self: Source)
		isPlaying: function(self: Source): boolean
		setLooping: function(self: Source, on: boolean)
		isLooping: function(self: Source): boolean
		setVolume: function(self: Source, v: number)
		getVolume: function(self: Source): number
		setPitch: function(self: Source, p: number)
		getPitch: function(self: Source): number
		seek: function(self: Source, offset: number, unit?: string)
		tell: function(self: Source, unit?: string): number
		getDuration: function(self: Source, unit?: string): number
		getChannelCount: function(self: Source): integer
		getType: function(self: Source): string
		clone: function(self: Source): Source
		queue: function(self: Source, data: any): boolean
		getFreeBufferCount: function(self: Source): integer
		release: function(self: Source): boolean
		type: function(self: Source): string
		typeOf: function(self: Source, name: string): boolean
	end

	record Mixer
		plays: {Play}
		sources: {Source}
		volume: number
		-- The virtual monotonic clock.
		now: function(): number
		-- What a sound made from `what` is (a file name, a File, FileData, Decoder or SoundData).
		describe: function(what: any): Info
		-- Called with each play, once it is logged.
		on_play: function(p: Play)

		-- A new Source over `what`, of `kind` ("static", "stream" or "queue").
		source: function(self: Mixer, what: any, kind: string): Source
		-- love.audio.play, stop and pause: each takes Sources or a list of them; stop and pause with none take every
		-- Source, and pause returns the Sources it paused.
		play: function(self: Mixer, ...: any): boolean
		stop: function(self: Mixer, ...: any)
		pause: function(self: Mixer, ...: any): {Source}
		-- How many Sources are playing.
		active: function(self: Mixer): integer
	end
end

local Source = audio.Source
local Mixer = audio.Mixer

-- The file a sound was loaded from, if it was.
local function name_of(what: any): string
	if what is string then
		return what
	end
	local o = what as {string: any}
	if type(what) == "userdata" or type(what) == "table" then
		local get = o.getFilename as function(any): string
		if get then
			local ok, name = pcall(get, what)
			if ok and name ~= "" then
				return name
			end
		end
	end
	return nil
end

local function read_info(s: audio.Source): audio.Info
	if not s.info then
		s.info = s.mixer.describe(s.what) or {}
	end
	return s.info
end

-- Seconds into the sound now, wrapped when it loops; and whether it ran past its end.
local function position(s: audio.Source): number, boolean
	local at = s.offset
	if s.playing then
		at = at + (s.mixer.now() - s.since) * s.pitch
	end
	local duration = read_info(s).duration
	if duration and duration > 0 and at >= duration then
		if s.looping then
			return at % duration, false
		end
		return duration, true
	end
	return at, false
end

-- Stops a Source that played to its end on the clock.
local function settle(s: audio.Source)
	if s.playing then
		local _, ended = position(s)
		if ended then
			s.playing, s.offset = false, 0
		end
	end
end

local function to_seconds(s: audio.Source, value: number, unit?: string): number
	if unit == "samples" then
		return value / (read_info(s).rate or 44100)
	end
	return value
end

local function from_seconds(s: audio.Source, value: number, unit?: string): number
	if unit == "samples" then
		return math.floor(value * (read_info(s).rate or 44100))
	end
	return value
end

function Source:play(): boolean
	settle(self)
	if self.playing then
		return true
	end
	local resumed = self.paused
	self.playing, self.paused, self.since = true, false, self.mixer.now()
	local m = self.mixer
	local p: audio.Play = {
		name = self.name,
		source = self,
		at = self.since,
		looping = self.looping,
		volume = self.volume * m.volume,
		pitch = self.pitch,
		resumed = resumed,
	}
	m.plays[#m.plays + 1] = p
	if m.on_play then
		m.on_play(p)
	end
	return true
end

function Source:stop()
	self.playing, self.paused, self.offset = false, false, 0
end

function Source:pause()
	settle(self)
	if self.playing then
		self.offset = position(self)
		self.playing, self.paused = false, true
	end
end

function Source:isPlaying(): boolean
	settle(self)
	return self.playing
end

function Source:setLooping(on: boolean)
	if self.playing then
		self.offset, self.since = position(self), self.mixer.now()
	end
	self.looping = on
end

function Source:isLooping(): boolean
	return self.looping
end

function Source:setVolume(v: number)
	self.volume = v
end

function Source:getVolume(): number
	return self.volume
end

function Source:setPitch(p: number)
	if self.playing then
		self.offset, self.since = position(self), self.mixer.now()
	end
	self.pitch = p
end

function Source:getPitch(): number
	return self.pitch
end

function Source:seek(offset: number, unit?: string)
	self.offset, self.since = to_seconds(self, offset, unit), self.mixer.now()
end

function Source:tell(unit?: string): number
	settle(self)
	return from_seconds(self, (position(self)), unit)
end

function Source:getDuration(unit?: string): number
	local duration = read_info(self).duration
	if not duration then
		return -1
	end
	return from_seconds(self, duration, unit)
end

function Source:getChannelCount(): integer
	return read_info(self).channels or 1
end

function Source:getType(): string
	return self.kind
end

function Source:clone(): audio.Source
	local c = self.mixer:source(self.what, self.kind)
	c.info, c.looping, c.volume, c.pitch = self.info, self.looping, self.volume, self.pitch
	for k, v in pairs(self.settings) do
		c.settings[k] = v
	end
	return c
end

-- A queueable Source takes its data and plays on as if it were playing it.
function Source:queue(_: any): boolean
	return true
end

function Source:getFreeBufferCount(): integer
	return 8
end

function Source:release(): boolean
	self:stop()
	return true
end

function Source:type(): string
	return "Source"
end

function Source:typeOf(name: string): boolean
	return name == "Source" or name == "Object"
end

-- Any other method LÖVE's Source has: a setter keeps its arguments for the matching getter (`setPosition` for
-- `getPosition`), and a getter of nothing set returns nothing. Nil for any other name, so an unset field reads nil.
local function other(name: string): function(any, ...: any): any...
	local field = name:match("^set(%u.*)$")
	if field then
		return function(self: any, ...: any)
			(self as audio.Source).settings[field] = { ... }
		end
	end
	local read = name:match("^get(%u.*)$") or name:match("^is(%u.*)$")
	if read then
		local unpack = (_G as {string: any}).unpack as function({any}): any...
		return function(self: any): any...
			local kept = (self as audio.Source).settings[read]
			if kept then
				return unpack(kept)
			end
		end
	end
	return nil
end

local source_mt: metatable<audio.Source> = {
	__index = function(_: audio.Source, name: any): any
		local method = (Source as {any: any})[name]
		if method ~= nil then
			return method
		end
		if name is string then
			return other(name)
		end
	end,
}

function Mixer:source(what: any, kind: string): audio.Source
	local s: audio.Source = setmetatable({
		name = name_of(what),
		kind = kind or "static",
		mixer = self,
		what = what,
		playing = false,
		paused = false,
		looping = false,
		volume = 1,
		pitch = 1,
		offset = 0,
		since = 0,
		settings = {},
	}, source_mt)
	self.sources[#self.sources + 1] = s
	return s
end

-- The Sources in `...`: each argument a Source or a list of them.
local function each(...: any): {audio.Source}
	local list: {audio.Source} = {}
	for i = 1, select("#", ...) do
		local a = select(i, ...)
		if getmetatable(a as table) == source_mt as metatable<table> then
			list[#list + 1] = a as audio.Source
		elseif a is table then
			for _, s in ipairs(a as {audio.Source}) do
				list[#list + 1] = s
			end
		end
	end
	return list
end

function Mixer:play(...: any): boolean
	for _, s in ipairs(each(...)) do
		s:play()
	end
	return true
end

function Mixer:stop(...: any)
	local list = select("#", ...) == 0 and self.sources or each(...)
	for _, s in ipairs(list) do
		s:stop()
	end
end

function Mixer:pause(...: any): {audio.Source}
	local list = select("#", ...) == 0 and self.sources or each(...)
	local paused: {audio.Source} = {}
	for _, s in ipairs(list) do
		if s:isPlaying() then
			s:pause()
			paused[#paused + 1] = s
		end
	end
	return paused
end

function Mixer:active(): integer
	local n = 0
	for _, s in ipairs(self.sources) do
		if s:isPlaying() then
			n = n + 1
		end
	end
	return n
end

local mixer_mt: metatable<audio.Mixer> = { __index = Mixer }

-- A mixer on the clock `now`, reading sounds with `describe`.
function audio.mixer(now: function(): number, describe: function(what: any): audio.Info): audio.Mixer
	return setmetatable({ plays = {}, sources = {}, volume = 1, now = now, describe = describe }, mixer_mt)
end

-- Whether play `p` is the sound `wanted`: its Source, or its file name (the whole name, or its last part without the
-- extension: "sfx/chime.ogg", "chime.ogg" and "chime" all name sfx/chime.ogg).
function audio.matches(p: audio.Play, wanted: any): boolean
	if wanted == p.source then
		return true
	end
	local name = p.name
	if not (wanted is string) or not name then
		return false
	end
	if name == wanted then
		return true
	end
	local file = name:match("[^/\\]*$")
	return file == wanted or file:match("^(.*)%.[^.]*$") == wanted
end

-- A play's name for a message: its file, or the order its Source was made in.
function audio.describe(p: audio.Play, m: audio.Mixer): string
	if p.name then
		return p.name
	end
	for i, s in ipairs(m.sources) do
		if s == p.source then
			return ("source #%d"):format(i)
		end
	end
	return "a source"
end

return audio
