-- Files the unit specs can't reach: LÖVE-only glue, covered by the example game's e2e specs instead.
return {
	exclude = {
		["src/chaperone/driver.tl"] = "It replaces love.run, the screen canvas and LÖVE input. "
			.. "Every e2e spec of the example game (examples/basic/e2e/) runs through it.",
		["src/chaperone/host.tl"] = "It holds the run's state and frame loop over LÖVE's events, update and draw. "
			.. "The example game's e2e specs step every frame through it.",
		["src/chaperone/virtual.tl"] = "It replaces LÖVE's timer, keyboard, joystick and canvas. "
			.. "The example game's e2e specs (examples/basic/e2e/) run on it.",
		["src/chaperone/shots.tl"] = "It reads the screen canvas and decodes goldens. "
			.. "The example game's screenshot specs cover it.",
		["src/chaperone/timing.tl"] = "It times the game's update, draw and present on the real clock. "
			.. "The example game's e2e specs cover it.",
		["src/chaperone/agent_run.tl"] = "It plays the game an agent drives through the virtual pad. "
			.. "The example game's e2e specs cover it.",
		["src/chaperone/tester.tl"] = "It builds the `t` over the host and the save folder. "
			.. "Every e2e spec of the example game uses it.",
		["src/chaperone/cli/bounded.tl"] = "Its lines run under its own step-counting hook, which stands in for the "
			.. "coverage tool's while they run. cli_config_file_spec runs it to the end and past its limit.",
		["src/chaperone/cli/kernel32.tl"] = "Raw Win32 calls through LuaJIT's FFI, which only run on Windows. "
			.. "chaperone.cli.windows, which decides everything over them, is covered with a fake kernel32; "
			.. "on other systems the spec run checks only that its declarations parse.",
		["src/chaperone/capture.tl"] = "It wraps the game's love callbacks and reads the save folder. "
			.. "The example game's e2e specs cover it.",
	},
}
