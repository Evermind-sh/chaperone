-- chaperone's own options for this game, read when `chaperone run` starts here or in a folder below (the README's
-- "Configuration file"). Each key is a command-line option in snake_case; the command line wins over this file, and a
-- CHAPERONE_<KEY> environment variable wins over both. Relative paths are from this folder.
--
-- The run's hooks, fixtures and game defaults (clock, seed, marks) stay in e2e/config.lua.
return {
	game = ".",
	specs = "e2e",
	out = ".chaperone",
	-- a spec process that steps no frame for two minutes has hung
	stall = 120,
}
