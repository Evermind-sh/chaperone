<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="brand/logo-dark.svg">
    <img alt="chaperone" src="brand/logo-light.svg" width="320">
  </picture>
</p>

# chaperone

End-to-end tests for [LÖVE](https://love2d.org) games, in the style of Playwright. A spec drives the real game inside
LÖVE: it steps frames at a fixed `dt`, sets the clock, presses keys and gamepad buttons, reads game state and compares
screenshots. The `chaperone` command runs spec files in parallel, each in its own `love` process. chaperone can also
measure frame times, record videos, replay real play and let another program or an AI agent play the game. It is
written in [Teal](https://teal-language.org) and installed as plain Lua.

```lua
-- e2e/player_e2e.lua
local chaperone = require("chaperone")

return chaperone.file(function(s)
	s:before_each(function(t)
		t:reset() -- empty save folder, then love.load: a fresh install
	end)

	s:test("walks right while the key is held", function(t)
		local player = t:get("player")
		t.keyboard:hold("right", 0.5)
		t:expect(player.x):to_be_close_to(160, 0.01)
		t:screenshot("walked")
	end)
end)
```

## Contents

- [Install](#install)
  - [Supported systems](#supported-systems)
- [Set up a game](#set-up-a-game)
- [Write specs](#write-specs)
  - [Time](#time)
  - [Input](#input)
  - [State and saves](#state-and-saves)
  - [Quitting](#quitting)
  - [The game's own loop](#the-games-own-loop)
  - [Sound and the network](#sound-and-the-network)
  - [Expectations](#expectations)
  - [Screenshots](#screenshots)
    - [Goldens on more than one system](#goldens-on-more-than-one-system)
  - [Tests and hooks](#tests-and-hooks)
  - [Project config and fixtures](#project-config-and-fixtures)
  - [Timed and measured runs](#timed-and-measured-runs)
- [Run specs](#run-specs)
  - [Configuration file](#configuration-file)
- [Recordings](#recordings)
  - [UI marks](#ui-marks)
- [Record and replay real play](#record-and-replay-real-play)
  - [The .replay format](#the-replay-format)
- [Agent mode](#agent-mode)
  - [The run file](#the-run-file)
  - [Commands](#commands)
  - [What the game exposes](#what-the-game-exposes)
  - [With an ACP agent](#with-an-acp-agent)
- [Environment variables](#environment-variables)
- [Limits](#limits)
- [Contributing](#contributing)
- [License](#license)

## Install

```sh
luarocks install chaperone
```

The rock has one dependency, [lua-acp-client](https://github.com/Evermind-sh/lua-acp-client), which LuaRocks installs
with it. It is the client chaperone hosts an AI agent with ([agent mode](#with-an-acp-agent)) and is pure LuaJIT, with
no dependencies or C of its own.

You need:

- Linux or macOS. Windows support is experimental: see [supported systems](#supported-systems).
- LÖVE 11.5. The runner starts `love` from your `PATH`; name another executable with `--love` or `CHAPERONE_LOVE` (on
  macOS, `/Applications/love.app/Contents/MacOS/love`). On Windows it looks for `lovec.exe` (the console build, whose
  output it can read) or `love.exe` on `PATH`, then in `Program Files\LOVE`.
- LuaJIT, which LÖVE runs on. Install the rock for it (Lua 5.1): `luarocks --lua-version 5.1 install chaperone` if your
  LuaRocks defaults to another version. On Windows the runner must run on LuaJIT: it starts and stops processes
  through LuaJIT's FFI rather than a shell.
- ffmpeg on your `PATH`, only for `--record`.
- For agent mode with `--agent`: LuaJIT running the `chaperone` command (lua-acp-client starts the agent through
  LuaJIT's FFI), macOS or Linux, and the agent itself, which you install ([with an ACP agent](#with-an-acp-agent)).

### Supported systems

| System  | Support      | How it is tested                                                                                  |
| ------- | ------------ | ------------------------------------------------------------------------------------------------- |
| Linux   | Supported    | CI runs every check on each pull request: Ubuntu 24.04, x86-64, Xvfb and Mesa's software renderer |
| macOS   | Supported    | The full check is run on macOS during development, but not in CI                                  |
| Windows | Experimental | Never run on Windows. Its runner is tested only against a stand-in for Windows' system calls      |

On Windows, run chaperone under [WSL](https://learn.microsoft.com/windows/wsl/), which is Linux and so supported.
The native Windows runner may work, but nothing has checked that it does; if you try it, please report what happens.
Only LÖVE 11.5 is supported, on every system.

## Set up a game

In `main.lua`, attach chaperone before anything else runs:

```lua
local found, chaperone = pcall(require, "chaperone")
if found then
	chaperone.attach(arg)
end
```

In `conf.lua`, let it keep the window out of sight during a run:

```lua
function love.conf(t)
	t.identity = "my-game"
	local found, chaperone = pcall(require, "chaperone")
	if found then
		chaperone.window(arg, t.window)
	end
end
```

The runner puts chaperone on `LUA_PATH` for the `love` processes it starts, so nothing has to be copied into the game.
Without it the `pcall` fails and the game runs as usual, so a release build neither loads nor ships any of chaperone.

Then expose what specs should reach:

```lua
local player = {}
if found then
	chaperone.expose("player", player)
end
```

Put specs in `e2e/`, in files named `*_e2e.lua`, and run them from the game's folder:

```sh
chaperone run --update-snapshots # the first time, to record the golden screenshots
chaperone run
```

Commit the goldens (`e2e/__snapshots__/`) and ignore `.chaperone/`, where the output goes.
[examples/basic](examples/basic) is a complete game with specs. [examples/nectar-drift](examples/nectar-drift) is a
bigger one made up to exercise all of chaperone: menus, a save file, a seed, the clock, gamepad and mouse controls,
sound, a stencil, an online feature and a main loop of its own.

If you write specs in Teal, compile them to Lua first; the runner only looks for `.lua` files.

A game can ask which kind of run it is in:

| Function                | True when                                                                      |
| ----------------------- | ------------------------------------------------------------------------------ |
| `chaperone.running()`   | chaperone drives the game: a spec, a replay or an agent run                    |
| `chaperone.scripted()`  | the same, except in a replay, which must take the path the recorded play took  |
| `chaperone.measuring()` | the run measures frame times with `--perf` ([below](#timed-and-measured-runs)) |

## Write specs

A spec file returns `chaperone.file(function(s) ... end)`. `s` registers tests and hooks, and each one receives `t`,
which drives the game. Everything is synchronous: `t` steps frames when you ask it to, and the game stands still in
between. A second argument to `chaperone.file`, a list of strings, is passed to the game's first `love.load`.

[context.tl](packages/chaperone/src/chaperone/context.tl) declares every method of `t`.

### Time

Each frame calls `love.update(dt)` and `love.draw()` with the same `dt`, 1/60 s unless the config sets another. A game
with a `love.run` of its own runs that loop instead, a frame at a time ([the game's own loop](#the-games-own-loop)).

| Call                                 | What it does                                                              |
| ------------------------------------ | ------------------------------------------------------------------------- |
| `t:frames(n)`                        | Steps `n` frames                                                          |
| `t:advance(seconds)`                 | Steps the frames that cover `seconds` of game time                        |
| `t:wait_for(ready, timeout?, what?)` | Steps until `ready()` is true; fails after `timeout` game seconds         |
| `t:step(dt, wall?)`                  | Steps one frame of `dt` seconds, optionally setting the wall clock        |
| `t.clock:set(when)`                  | Sets the wall clock: seconds since the epoch, or a date table read as UTC |
| `t.clock:advance(seconds)`           | Moves the wall clock forward without stepping frames                      |
| `t.clock.wall`, `t.clock.mono`       | The wall clock, and the seconds of game time since the run started        |
| `t.dt`                               | Seconds of game time per frame                                            |

`love.timer`, `os.time` and `os.date` read these virtual clocks, so a spec can cross midnight or skip a week at once.
The clocks are always UTC, whatever `TZ` says. The wall clock starts at 2026-01-01 12:00 UTC unless the config or
`--clock` says otherwise.

### Input

Input goes through the game's own callbacks (`love.keypressed`, `love.gamepadpressed` and so on), and
`love.keyboard.isDown` and `love.joystick.getJoysticks()` report it. Real keys and gamepads are ignored.

| `t.keyboard`          | `t.gamepad`              | What it does                                                      |
| --------------------- | ------------------------ | ----------------------------------------------------------------- |
| `:down(key)`          | `:down(button)`          | Presses and keeps holding; `down` on a held key is a key repeat   |
| `:up(key)`            | `:up(button)`            | Releases                                                          |
| `:press(key)`         | `:press(button)`         | Holds for one frame                                               |
| `:hold(key, seconds)` | `:hold(button, seconds)` | Holds for `seconds` of game time                                  |
| `:is_down(...)`       | `:is_down(...)`          | Whether any of them is held                                       |
| `:release_all()`      | `:release_all()`         | Releases everything held                                          |
| `:type(text)`         |                          | Sends `love.textinput` for each character, a frame after each     |
| `:input(text)`        |                          | Sends all of `text` as one `love.textinput`                       |
|                       | `:axis(name, value)`     | Sets an axis (`leftx`, `triggerleft`, ...) to -1..1 until changed |
|                       | `:get_axis(name)`        | Reads an axis                                                     |

The mouse and the touchscreen are virtual too. Their events reach the game's `love.mousemoved`, `love.mousepressed`
(with LÖVE's `istouch` and `presses`, which counts double clicks), `love.mousereleased`, `love.wheelmoved`,
`love.touchpressed`, `love.touchmoved` and `love.touchreleased`. `love.mouse` (`getPosition`, `isDown`, relative mode,
visibility and grab) and `love.touch` (`getTouches`, `getPosition`, `getPressure`) report them. As SDL does on a
desktop, the first finger also moves and presses the mouse's left button, with `istouch` true.

| Call                                    | What it does                                                               |
| --------------------------------------- | -------------------------------------------------------------------------- |
| `t:click(x, y, button?)`                | Moves the mouse there and clicks `button` (1, the left, by default)        |
| `t:click_mark(name, button?)`           | Clicks the middle of the first [UI mark](#ui-marks) of that kind or text   |
| `t:mouse_move(x, y)`                    | Moves the mouse                                                            |
| `t:drag(x1, y1, x2, y2, seconds?, b?)`  | Presses at x1, y1, moves to x2, y2 over `seconds` (default 0.25), lets go  |
| `t:wheel(dx, dy)`                       | Turns the wheel: `dy` positive is up                                       |
| `t:tap(x, y)`                           | A finger down for one frame                                                |
| `t:touch_down(id, x, y, pressure?)`     | Puts finger `id` (any value) down; `touch_move` and `touch_up` take the id |
| `t.mouse:down(b)`, `:up(b)`, `:move_by` | Holds a button, lets go, moves by an offset (only motion in relative mode) |
| `t.touch.touches`, `t.mouse.x`, `.y`    | The fingers down, in order, and where the mouse is                         |

`t:focus(focused)` tells the game its window gained or lost focus.

### State and saves

Each worker process has its own save folder, emptied when the run starts, so a run never touches your real saves.

| Call                           | What it does                                                            |
| ------------------------------ | ----------------------------------------------------------------------- |
| `t:get(name)`                  | What the game passed to `chaperone.expose(name, value)`                 |
| `t:reload(seed?, args?)`       | Runs `love.load(args)` again, seeding `love.math` and `math.random`     |
| `t:reset()`                    | Empties the save folder, then reloads: a fresh install                  |
| `t:clear()`                    | Empties the save folder without reloading                               |
| `t:write_save(path, contents)` | Writes a file into the save folder                                      |
| `t:read_save(path)`            | Reads one, or returns nil                                               |
| `t:save_dir()`                 | The save folder's absolute path                                         |
| `t.store`                      | A table shared by the hooks and tests of one spec process               |
| `t.info`, `t.worker`           | The running test's `path` and `title`, and this process's worker number |

`love.load` has to reset all of the game's state for `t:reload` and `t:reset` to give a clean start. To test closing and
reopening the game, call `t:quit()` and then `t:reload()`.

### Quitting

`love.event.quit(status)` (and `love.event.quit("restart")`) works as in LÖVE: on the next frame `love.quit` runs, and
unless it returns true to abort, the game has quit. From then on it steps no frames until `t:reload()` or `t:reset()`
starts it again. A test has to say it expects the quit; one it doesn't expect fails it, with the exit status.

| Call                               | What it does                                                                     |
| ---------------------------------- | -------------------------------------------------------------------------------- |
| `t:expect_quit(status?, timeout?)` | Steps frames until the game quits, with `status` (0, 1, `"restart"`) if given    |
| `t:quit()`                         | Closes the window: `love.quit` runs and may abort; returns whether the game quit |

`t:expect_quit` passes at once for a quit that already happened, so it can follow the press that quits.
`love.event.push` and `love.event.poll` work on the game's own queue: what it pushes reaches `love.handlers` (or its
own loop) on the next frame.

### The game's own loop

A game that sets `love.run` (after `chaperone.attach`, as main.lua does) is run on that loop: chaperone keeps its own
`love.run` in place and calls the game's, and each frame is one call of the step function it returned. `t:reload()`
calls the game's `love.run` again, which calls `love.load` with the reload's arguments. What the loop gets:

- `love.timer.step()` returns the frame's `dt`, and `love.timer.getTime()` the virtual clock, so a fixed-step
  accumulator steps as it would at 60 frames a second. `love.timer.sleep` returns at once.
- `love.event.pump()` does nothing, and `love.event.poll()` yields the game's own events and its quit. Real input is
  dropped, as always; the virtual keyboard, gamepad, mouse and touch call the game's callbacks directly.
- What it draws before `love.graphics.present()` lands on the screen canvas, which screenshots read. A frame of the
  loop always draws, even under `--skip-draw`.
- A step function that returns a value has quit, with that exit status.

`t:measure` and `t:timed` still call `love.update` and `love.draw` themselves.

### Sound and the network

An e2e run makes no sound and reaches no server.

`love.audio` is virtual: Sources play on the virtual clock, report `isPlaying`, `tell`, looping, volume and pitch as
LÖVE's do, stop by themselves at their end, and take every other setter without doing anything. Every sound the game
starts is logged for the test, and on a recording's timeline. `t:reload()` stops them all. `audio = false` in the config
keeps the real `love.audio`.

| Call                              | What it does                                                                          |
| --------------------------------- | ------------------------------------------------------------------------------------- |
| `t:sounds()`                      | The sounds started in this test: `name`, `source`, `at`, `looping`, `volume`, `pitch` |
| `t:expect_sound(sound, timeout?)` | Steps frames until `sound` plays (its Source, or its file: `"sfx/hit.ogg"`, `"hit"`)  |

The network is blocked. LuaSocket (`socket`, `socket.http` and the rest), `ssl.https` and `enet` are replaced, so a
request is answered from routes, and fails as an unreachable server's would (`nil, "chaperone: no route for ..."`)
when none matches. `network = false` in the config leaves the real network to the game.

```lua
-- e2e/config.lua: answers every test gets
network = {
	["GET https://api.example/v1/daily"] = { body = "seed=42" },
	["https://cdn.example/*"] = { status = 404 }, -- a prefix, any method
},

-- in a test: for this test only, before the config's
t:route("POST https://api.example/v1/scores", function(request)
	return { status = 201, body = "ok" } -- or nil: unreachable; or { error = "timeout" }
end)
t:expect(t:requests()[1].body):to_be("score=3")
```

A game with an HTTP client of its own (a C library, or one in a `love.thread`) can ask chaperone first:
`chaperone.request({ method = "GET", url = url, headers = {}, body = nil })` returns the routed response in an e2e
run, and `nil, "not blocked"` outside one, where the game makes the request itself.

### Expectations

`t:expect(value)` checks once. `t:poll(read, timeout?)` calls `read()` again after every frame until the check passes,
and fails after `timeout` game seconds (5 by default).

```lua
t:expect(game.score):to_be(3)
t:expect(game.name).never:to_match("^%s*$")
t:poll(function() return game.screen end):to_be("shop")
```

| Matcher                            | Passes when the value                                              |
| ---------------------------------- | ------------------------------------------------------------------ |
| `:to_be(x)`                        | is `x` (`==`)                                                      |
| `:to_equal(x)`                     | equals `x`, comparing tables key by key                            |
| `:to_be_truthy()`, `:to_be_nil()`  | is neither nil nor false; is nil                                   |
| `:to_be_close_to(n, within?)`      | is within `within` of `n` (1e-6 by default)                        |
| `:to_be_greater_than(n)`           | is a number above `n`                                              |
| `:to_be_less_than(n)`              | is a number below `n`                                              |
| `:to_match(pattern)`               | is a string that matches the Lua pattern                           |
| `:to_contain(item)`                | is a string containing `item`, or a table with a value equal to it |
| `:to_satisfy(check, description?)` | makes `check(value)` return true                                   |

`.never` before a matcher negates it.

### Screenshots

`t:screenshot(name, opts?)` compares the screen with the golden `<specs>/__snapshots__/<spec>/<name>.png`. The game
draws into an offscreen canvas the size of its window, so screenshots don't depend on the window being visible. That
canvas has what the window has: a stencil buffer, a depth buffer when `love.conf` sets `t.window.depth`, and the
window's multisampling. `love.graphics.setCanvas()` means it, and `love.graphics.getCanvas()` answers nil while it is
the target, as it does for the window.

- `opts.threshold`: how far a channel may differ (0 to 1) and still match. The default, 2/255, absorbs the rounding
  differences between GPUs; 0 asks for an exact match.
- `opts.max_diff_pixels`: how many pixels may differ, 0 by default.
- `opts.mask`: parts of the screen to leave out, such as a clock or an animation. Each is a rectangle
  `{ x =, y =, w =, h = }` in the canvas's pixels, or the name of a [UI mark](#ui-marks): every mark of that kind (`k`)
  or with that text (`s`) on the frame. Masked parts are painted magenta in the screenshot and in the golden it
  records, and what the golden has painted is left out too, so a masked element may move. A name that matches no mark
  fails the screenshot. Naming marks needs the config's `marks`.
- `opts.anti_aliasing`: lets a differing pixel match when each image has the other's colour within one pixel of it,
  which is how GPUs differ along the anti-aliased edges of shapes and text. A dot that appears on a flat area still
  fails.
- `opts.platform`: keeps this golden per system, as the config's `platform_snapshots` does for all of them.

A mismatch fails the test and leaves `-actual.png` and `-diff.png` files in the output folder, the differing pixels in
magenta. A missing golden also fails; record it with `--update-snapshots`.

```lua
t:screenshot("playing", { mask = { "clock", { x = 0, y = 0, w = 64, h = 16 } }, anti_aliasing = true })
```

#### Goldens on more than one system

GPUs blend edges and text a little differently, so goldens recorded on a laptop may fail in CI. In order of preference:

1. Record them where CI runs. CI on Linux usually draws with Mesa's software renderer under Xvfb, which a container
   reproduces on any machine (below).
2. Mask what is drawn differently, turn on `anti_aliasing`, raise `threshold`, or allow a few stray pixels with
   `max_diff_pixels`.
3. Keep goldens per system: `platform_snapshots = true` in the config (or `platform = true` on one screenshot) reads
   and writes them in `__snapshots__/<macos|linux|windows>/<spec>/`, and falls back to the shared
   `__snapshots__/<spec>/` golden when a system has none of its own.
4. Use `--save-screenshots` on machines whose pixels you don't want to judge.

To record goldens the way a Linux CI on Ubuntu 24.04 does, build an image once with Docker or Podman:

```dockerfile
# Dockerfile
FROM ubuntu:24.04
# the image leaves out man pages, and the love package's install script links its own
RUN echo 'path-include=/usr/share/man/man6/love*' > /etc/dpkg/dpkg.cfg.d/zz-love-man && mkdir -p /usr/share/man/man6 \
 && apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -y -q --no-install-recommends \
    luajit libluajit-5.1-dev build-essential unzip curl ca-certificates love xvfb xauth
# Ubuntu's own luarocks is too old (see Install); check the tarball's SHA-256 before trusting it
RUN curl -fsSL https://luarocks.github.io/luarocks/releases/luarocks-3.13.0.tar.gz | tar -xz \
 && cd luarocks-3.13.0 && ./configure --with-lua=/usr --lua-version=5.1 && make && make install \
 && cd .. && rm -rf luarocks-3.13.0 && luarocks install chaperone
```

and run the specs in it from the game's folder (`--platform linux/amd64` matches an x86-64 CI on an Arm machine, but
slow; `linux/arm64` runs natively, but its Mesa blends some edges differently from x86-64's). `--init` matters:
without it xvfb-run is the container's first process and waits forever for Xvfb:

```sh
docker build --platform linux/amd64 -t goldens .
docker run --rm --init --platform linux/amd64 -v "$PWD:/game" -w /game -e SDL_AUDIODRIVER=dummy goldens \
  xvfb-run -a -s "-screen 0 1280x1024x24" chaperone run --update-snapshots
```

In this repository, `tools/linux.sh <command>` does the same with the checkout's own build
(`CHAPERONE_LINUX_PLATFORM=linux/arm64` runs natively on an Arm machine, for a quick check rather than goldens).

### Tests and hooks

| Call                                        | What it does                                                          |
| ------------------------------------------- | --------------------------------------------------------------------- |
| `s:test(title, body)`                       | Registers a test                                                      |
| `s:skip(title, body)`                       | Registers one that doesn't run and is reported as skipped             |
| `s:only(title, body)`                       | While a file has any, its other tests are skipped                     |
| `s:describe(title, function(s) ... end)`    | Groups tests; groups nest and have their own hooks                    |
| `s:before_all(hook)`, `s:after_all(hook)`   | Run once around the group's tests                                     |
| `s:before_each(hook)`, `s:after_each(hook)` | Run around each test, outer groups' first before it and last after it |

After hooks run even when the test failed. A failing `before_all` fails every test in its group.

An error inside the game's `love.draw` or `love.update` fails only its own test. Before the next frame chaperone pops
the pushes it left, sets the screen back as the target and puts back the graphics state (colour, font, scissor,
shader, stencil and depth tests, blend mode and the rest) that the last frame to finish ended with.

Keep the tests of a file independent of each other: the runner may split a long file across processes, and each one
runs `before_all` for its own share.

### Project config and fixtures

`e2e/config.lua` is optional and applies to every spec file. Every field is optional too.

```lua
local chaperone = require("chaperone")

return chaperone.config({
	clock = { year = 2026, month = 3, day = 14, hour = 9 },
	seed = 42,
	fixtures = {
		saved_game = function(t)
			t:write_save("save.txt", "3")
			t:reload()
			return t:get("game"), function() end -- the value, and an optional cleanup
		end,
	},
})
```

| Field                       | What it is                                                                      |
| --------------------------- | ------------------------------------------------------------------------------- |
| `setup`, `teardown`         | Hooks run once per process: before the first load, and after all tests          |
| `before_each`, `after_each` | Hooks around every test of every file, outside the file's own                   |
| `fixtures`                  | Values a test gets with `t:use(name)`, built on first use, cleaned up after it  |
| `load`                      | Whether to call `love.load` before the first test (default true)                |
| `dt`                        | Seconds of game time per frame (default 1/60)                                   |
| `timeout`                   | Default `t:poll` and `t:wait_for` timeout in game seconds (default 5)           |
| `clock`                     | The wall clock's start: seconds since the epoch, or a date table read as UTC    |
| `seed`                      | The random seed `t:reload` uses (default 1)                                     |
| `identity`                  | `function(base, worker)` returning the save identity, different for each worker |
| `marks`                     | The game's [UI marks](#ui-marks) module, for recordings and screenshot masks    |
| `platform_snapshots`        | Keep goldens per system (`__snapshots__/<platform>/`), falling back to shared   |
| `audio`                     | `false` keeps the real `love.audio` (default: a silent one that logs sounds)    |
| `network`                   | Routes answering the game's requests, or `false` for the real network           |

`--seed`, `--clock` and `--timeout` override the config.

### Timed and measured runs

These use the machine's real clock, so their numbers depend on the hardware.

**`t:timed(label, probe, body)`** times every frame `body` steps, for a load or a transition. `probe()` is called after
each frame and says what is on screen: return `"loading"` while a loading screen is up. The result separates frames
under a loading screen (`covered`, `covered_frames`, `covered_ms`) from the slowest frame that isn't (`max`, in
milliseconds, and `at`, its number): the hitch a player sees.

```lua
local load = t:timed("open level", function()
	return game.loading and "loading" or "playing"
end, function()
	t.keyboard:press("return")
	t:wait_for(function() return not game.loading end)
end)
t:expect(load.max):to_be_less_than(50)
```

**`t:measure(label, opts?)`** runs frames of the current scene and times their parts: update, draw, present and the
rest, each with mean, p50, p95, p99 and max. It also counts dropped frames, draw calls, canvas and shader switches and
kilobytes allocated per frame. It returns a list of results.

| Option       | What it is                                                                                      |
| ------------ | ----------------------------------------------------------------------------------------------- |
| `warmup`     | Frames to run first, not measured (default 30; at most 5 in a short run)                        |
| `counters`   | A function returning numbers of the game's own, written to the report                           |
| `operations` | `{ [name] = { object = module, method = "fn" } }`: functions to time, which return nothing      |
| `offscreen`  | A function returning the draw calls made into the game's own canvases so far, to leave them out |

A game with its own main loop can `chaperone.expose("frame", function(dt) ... end)`, one step of that loop, to have it
measured instead of LÖVE's default loop.

Under `chaperone run` a measured run is short: 15 frames with vsync off, enough to check draw calls. For real frame
times, start one spec yourself with `--perf <seconds>`, which measures that long with vsync on and then off:

```sh
eval "$(luarocks --lua-version 5.1 path)" # puts chaperone on LUA_PATH
love . --e2e e2e.timing_e2e --perf 10 --out "$PWD/.chaperone/perf-run"
```

Results are printed and written as JSON to `loads/` and `perf/` in the output folder. Two variables add detail:

- `CHAPERONE_PROFILE=<ms>` samples with LuaJIT's profiler and reports where the updates slower than `<ms>` milliseconds
  spent their time (whole frames, in `t:timed`), into `profile/`.
- `CHAPERONE_ALLOC=1` counts the bytes each source line allocates during `t:measure`, into `alloc/`.

Both slow the game down, so don't judge frame times from those runs.

## Run specs

```sh
chaperone run                              # every spec
chaperone run player shop_e2e              # some of them; _e2e may be left off
chaperone run --grep "walks right"         # tests whose full title contains this
chaperone run --headed --workers 1         # watch
chaperone run --file tmp/one.lua --module e2e.scenarios.one   # one spec file from outside the specs folder
xvfb-run -a chaperone run                  # Linux without a display, as in CI
```

| Option                 | What it does                                                                                         |
| ---------------------- | ---------------------------------------------------------------------------------------------------- |
| `--game <dir>`         | The game folder `love` runs (default `.`)                                                            |
| `--specs <dir>`        | The compiled specs (default `<game>/e2e`); its name must be a Lua module name                        |
| `--snapshots <dir>`    | The goldens, one folder per spec file (default `<specs>/__snapshots__`)                              |
| `--out <dir>`          | Reports, failed screenshots and recordings (default `.chaperone`)                                    |
| `--file <path.lua>`    | Run this one compiled spec file instead of the specs folder's ([below](#a-spec-file-from-elsewhere)) |
| `--module <name>`      | With `--file`, the module name it runs as (default `<specs folder's name>.<file name>`)              |
| `--grep <text>`        | Only tests whose full title (`group › test`) contains this plain text                                |
| `--update-snapshots`   | Write screenshots as the new goldens                                                                 |
| `--save-screenshots`   | Keep each screenshot in the output folder and compare none                                           |
| `--headed`             | Show the window                                                                                      |
| `--workers <n>`        | Processes at once (default: the free cores, at least 2)                                              |
| `--no-shard`           | Never split a long spec file across processes                                                        |
| `--timing <path>`      | A timing file shared by checkouts, read when the output folder has none and written after every run  |
| `--record`             | Record each test's video and timeline                                                                |
| `--record-frames`      | With `run --record`, a PNG sequence per test instead of an MP4                                       |
| `--skip-draw`          | Draw only the frames a test screenshots; ignored with `--headed` and `--record`                      |
| `--config <module>`    | The config module (default: `config` in the specs folder, when it exists)                            |
| `--seed <n>`           | The random seed                                                                                      |
| `--clock <seconds>`    | The wall clock's start, in seconds since the epoch                                                   |
| `--timeout <seconds>`  | The default poll timeout, in game seconds                                                            |
| `--love <command>`     | The LÖVE executable (default `love`)                                                                 |
| `--stall <seconds>`    | Kill a spec process that steps no frame for this long (default 600)                                  |
| `--wall <seconds>`     | Kill a spec process that runs this long in all (default 7200)                                        |
| `--agent <agent>`      | With `agent`: the ACP agent that plays ([with an ACP agent](#with-an-acp-agent))                     |
| `--agents <json>`      | Custom ACP agents by id, as a JSON object                                                            |
| `--agents-file <path>` | A JSON file of custom ACP agents                                                                     |
| `--config-file <path>` | Read this file instead of the `chaperone.config.lua` found from here ([below](#configuration-file))  |
| `--no-config-file`     | Read no `chaperone.config.lua`                                                                       |

The exit code is 0 when everything passed, 1 when a test failed or a process crashed, and 2 for a mistake in the command
line or setup. `chaperone help` prints the options and `chaperone version` the version.

**The output folder is emptied at the start of every run**, except for `record/` when the run doesn't record. Don't
point `--out` at a folder that holds anything else. It ends up with `report.json` (every file and test) and
`timing.json`.

How a run stays fast:

- Files start longest first, by the times in the last run's `timing.json`.
- A file that took 30 s or more and has at least 4 tests is split over up to 4 processes, and its results are merged
  back in order. This doesn't happen while recording, or with `--no-shard` (`shard = false`, `CHAPERONE_SHARD=0`):
  use that when a file's tests depend on running in one process, such as screenshots numbered in order across tests.
- `--timing <path>` names a timing file outside the output folder, so a fresh checkout or worktree, whose output folder
  has no `timing.json` yet, still schedules by the last run's times. It is read only when `<out>/timing.json` is
  missing, and after every run it is written beside it, merged with what it already holds, so several checkouts can
  share one (say `~/.cache/<game>/timing.json`). Its folder is made if missing; a run that can't write it says so and
  still passes or fails on its tests.
- The default number of processes is the machine's cores less its load average, so a busy machine isn't overloaded.
- Vsync is off, so frames run as fast as the machine allows.
- `--skip-draw` saves the drawing no test looks at. Use it only if the game's `love.draw` changes no state.

The window is made borderless and placed far outside every display before it opens, so it doesn't flash or take focus.
On macOS the process also stays out of the Dock.

### A spec file from elsewhere

`--file <path.lua>` runs one compiled spec file that lives outside the specs folder, such as a one-off scenario written
for a review, as that run's only spec. It runs like the specs folder's own: the specs folder's parent is still on the
Lua path, so the file can `require("e2e.helpers")`, the specs folder's `config.lua` still wraps it, and its report,
screenshots and recordings go to `--out` as usual. Give it its own `--out` to keep them apart from the full suite's.

```sh
chaperone run --file .scratch/night/build/scenario.lua --module e2e.scenarios.night --out .scratch/night/out
```

`--module` is the module name the file runs as, which names it in the output, its goldens folder
(`<snapshots>/scenarios.night`) and its recorded stack frames. It defaults to the specs folder's name and the file's
name (`e2e.scenario`). `--file` takes no spec names, and is only for `run`.

### Configuration file

Every option above can be checked in as `chaperone.config.lua`, a Lua file that returns a table, and set in the
environment as `CHAPERONE_<KEY>`. The key is the option's name in snake_case:

```lua
-- chaperone.config.lua
return {
	game = "game",
	specs = "build/e2e",
	workers = 4,
	headed = false,
	only = { "menu", "online" }, -- the spec names after `chaperone run`
	config = "e2e.config",
}
```

```sh
CHAPERONE_WORKERS=1 CHAPERONE_HEADED=1 chaperone run
```

Each place wins over the one before it: **the defaults, then the file, then the command line, then the environment.**
So a checked-in file holds the project's settings, a flag changes one run, and a variable (say in CI) wins over both.

- **Finding it.** chaperone reads the `chaperone.config.lua` in the folder it runs in, or else the nearest one above
  it, stopping at the repository's root (the folder with `.git`). `--config-file <path>` or `CHAPERONE_CONFIG_FILE`
  names another file; `--no-config-file` or `CHAPERONE_NO_CONFIG_FILE=1` reads none. `help` and `version` read none.
- **Paths** in the file (`game`, `specs`, `snapshots`, `out`, `file`, `timing`, `agents_file`, and `love` when it has
  a `/`) are from the file's folder; on the command line and in the environment they are from the folder chaperone
  runs in.
- **Values** are checked as the command line checks them: `workers = "4"` is refused, as `--workers four` is. In the
  environment, booleans are `1`, `0`, `true` or `false` (so `CHAPERONE_HEADED=0` turns off a file's `headed = true`),
  and `CHAPERONE_ONLY` takes spec names separated by commas or spaces. `agents` is a Lua table in the file and a JSON
  object on the command line and in the environment.
- **Errors** name where the value came from: `chaperone.config.lua: workers takes a number, not "four"`,
  `--workers takes 1 or more`, `CHAPERONE_HEADED takes 1, 0, true or false, not "yes"`. A key the file doesn't know is
  refused with its name, so a misspelt option can't be ignored quietly.
- **It is data.** The file runs with nothing in reach: no globals (`os`, `io`, `require`), no string methods, no
  bytecode, and a limit on the steps it takes. It can compute a value from another but can't read the machine.

| Key                | Environment variable         | Command line         |
| ------------------ | ---------------------------- | -------------------- |
| `game`             | `CHAPERONE_GAME`             | `--game`             |
| `specs`            | `CHAPERONE_SPECS`            | `--specs`            |
| `snapshots`        | `CHAPERONE_SNAPSHOTS`        | `--snapshots`        |
| `out`              | `CHAPERONE_OUT`              | `--out`              |
| `only`             | `CHAPERONE_ONLY`             | the spec names       |
| `file`             | `CHAPERONE_FILE`             | `--file`             |
| `module`           | `CHAPERONE_MODULE`           | `--module`           |
| `grep`             | `CHAPERONE_GREP`             | `--grep`             |
| `update_snapshots` | `CHAPERONE_UPDATE_SNAPSHOTS` | `--update-snapshots` |
| `save_screenshots` | `CHAPERONE_SAVE_SCREENSHOTS` | `--save-screenshots` |
| `headed`           | `CHAPERONE_HEADED`           | `--headed`           |
| `workers`          | `CHAPERONE_WORKERS`          | `--workers`          |
| `shard`            | `CHAPERONE_SHARD`            | `--no-shard`         |
| `timing`           | `CHAPERONE_TIMING`           | `--timing`           |
| `record`           | `CHAPERONE_RECORD_TESTS`     | `--record`           |
| `record_frames`    | `CHAPERONE_RECORD_FRAMES`    | `--record-frames`    |
| `skip_draw`        | `CHAPERONE_SKIP_DRAW`        | `--skip-draw`        |
| `config`           | `CHAPERONE_CONFIG`           | `--config`           |
| `seed`             | `CHAPERONE_SEED`             | `--seed`             |
| `clock`            | `CHAPERONE_CLOCK`            | `--clock`            |
| `timeout`          | `CHAPERONE_TIMEOUT`          | `--timeout`          |
| `love`             | `CHAPERONE_LOVE`             | `--love`             |
| `stall`            | `CHAPERONE_STALL`            | `--stall`            |
| `wall`             | `CHAPERONE_WALL`             | `--wall`             |
| `agent`            | `CHAPERONE_AGENT`            | `--agent`            |
| `agents`           | `CHAPERONE_AGENTS`           | `--agents`           |
| `agents_file`      | `CHAPERONE_AGENTS_FILE`      | `--agents-file`      |
|                    | `CHAPERONE_CONFIG_FILE`      | `--config-file`      |
|                    | `CHAPERONE_NO_CONFIG_FILE`   | `--no-config-file`   |

`shard` is on by default, so its flag turns it off: `--no-shard` is `shard = false` and `CHAPERONE_SHARD=0`. `record`
is the one whose variable isn't its key's: `CHAPERONE_RECORD=1` already means recording real play
([Record and replay real play](#record-and-replay-real-play)), so a run's videos are `CHAPERONE_RECORD_TESTS=1`.
`chaperone help` lists the same, from the same table the runner reads.

This file is the runner's. The project config, `e2e/config.lua`, still holds the hooks, fixtures and the game's run
defaults (clock, seed, timeout); the runner's file, command line and environment win over those defaults.
[examples/nectar-drift](examples/nectar-drift/chaperone.config.lua) has one.

## Recordings

`chaperone run --record` writes these for each test, under `<out>/record/<spec module>/`:

- `<nn>-<test>.mp4`: every frame the test drew, as H.264.
- `<nn>-<test>.timeline.jsonl`: one JSON object per video frame, then one with the result.
- `index.json`: every test's title, result, files and frame count, and the video's size and frame rate.

With `--record-frames`, a folder of PNGs (`00000.png`, `00001.png`, ...) replaces each MP4, for cutting frame by frame.

Frames are captured at half the window's width and height, and the MP4 is scaled back up by two with hard pixel edges.
This loses nothing in a pixel-art game drawn at 2x, but halves the detail of a game drawn at the window's own
resolution.

A timeline line looks like this:

```json
{ "f": 12, "t": 0.2, "mono": 1.45, "wall": 1773478801.45, "stack": [{ "file": "e2e/player_e2e.lua", "line": 11 }] }
```

| Field          | Meaning                                                                                                                   |
| -------------- | ------------------------------------------------------------------------------------------------------------------------- |
| `f`, `t`       | The frame's number from 0, and its time in the video in seconds                                                           |
| `mono`, `wall` | The game's clocks                                                                                                         |
| `stack`        | The spec lines running, outermost first, from files in the specs folder; written only when it changed since the last line |
| `events`       | What happened since the last frame, each with a `kind`                                                                    |
| `end`          | True on the last line, which also has the test's `status` and `error`                                                     |

Event kinds are `key`, `key_up`, `text`, `button`, `button_up`, `axis`, `mouse_move`, `mouse_down`, `mouse_up`,
`wheel`, `touch_down`, `touch_move`, `touch_up`, `sound`, `quit`, `clock`, `reload`, `screenshot`, `ui` and `mark`. `t:mark(name)` adds a `mark` event of your own, for example to cut a video on; it does nothing when not
recording.

### UI marks

A recording can also note where the game drew each UI element. The game keeps a small module of its own for this, so it
doesn't depend on chaperone, and the config passes it in as `marks = require("marks")`. chaperone uses three fields:

- `on`: set to true while recording. The game adds marks only then.
- `transform`: set to `love.graphics.transformPoint`, to map drawing coordinates to canvas pixels.
- `take()`: called once per drawn frame; returns the marks added since the last call and starts a new list.

A mark is `{ k = kind, x = , y = , w = , h = , s = text, l = layer }`; `s` and `l` are optional. They appear in the
timeline as a `ui` event's `rects`, in pixels of the full-size canvas, not of the half-size frame.
[examples/basic/marks.lua](examples/basic/marks.lua) is a complete module.

## Record and replay real play

A bug found while playing can be recorded, then replayed frame for frame. chaperone has to be on `LUA_PATH` while you
play:

```sh
eval "$(luarocks --lua-version 5.1 path)"
CHAPERONE_RECORD=1 love .
```

The session goes to `recordings/<date>-<time>.replay` in the game's save folder. It is written out about once a
second, on quitting and before the error screen, so a crash keeps what led to it. Replay it with:

```sh
chaperone replay path/to/session.replay           # add --headed to watch, --record for a video
```

The replay runs as a single test, with its output in `.chaperone/replay/<name>/`. It restores the recorded save files
into a test save folder, sets the clocks and the random seed, calls `love.load` with the recorded arguments, and plays
every event and frame with its original `dt`. It passes if the game doesn't fail.

A recording holds a copy of every file in the save folder except `recordings/`, `backups/`, `logs/` and `*-shm`. If the
game keeps saves elsewhere, name them with `CHAPERONE_SAVES` (the folder) and `CHAPERONE_SAVE_FILES` (file names,
separated by commas). They are restored into the save folder under the same names. Check what a save contains before
sharing a recording.

The mouse, its wheel and the touchscreen are recorded and replayed too. Touch ids, which LÖVE makes anew each run, are
numbered from 1 in the order fingers went down; the mouse events SDL makes from a touch are not recorded, since the
replayed touch makes them again.

Anything else the game reads is not recorded: the network, other files, or the time read by other means.

### The .replay format

Version 2 is text, one item per line, words separated by spaces. Names and text are percent-escaped (`%20` is a space,
`%25` a percent sign). Numbers have 17 significant digits, so they read back exactly.

| Line                   | Meaning                                                           |
| ---------------------- | ----------------------------------------------------------------- |
| `game-replay 2`        | The format's name and version; always the first line              |
| `seed <n>`             | The seed of `love.math` and `math.random`                         |
| `clock <seconds>`      | `os.time()` at `love.load`                                        |
| `mono <seconds>`       | `love.timer.getTime()` at `love.load`                             |
| `arg <word>`           | One of `love.load`'s arguments, in order                          |
| `save <path> <base64>` | A save file as it was at `love.load`; `-` for an empty one        |
| `---`                  | The end of the header                                             |
| `key <key> [repeat]`   | `love.keypressed`; `repeat` for a key repeat                      |
| `key_up <key>`         | `love.keyreleased`                                                |
| `text <text>`          | `love.textinput`                                                  |
| `button <button>`      | `love.gamepadpressed`                                             |
| `button_up <button>`   | `love.gamepadreleased`                                            |
| `axis <axis> <value>`  | `love.gamepadaxis`                                                |
| `focus 0`, `focus 1`   | `love.focus`                                                      |
| `wall <seconds>`       | `os.time()` changed; the frames after this line see the new value |
| `frame <dt>`           | One `love.update(dt)`, after the events above it                  |

Version 2 added the mouse and touch lines, and chaperone reads version 1 files as before:

| Line                           | Meaning                                                                |
| ------------------------------ | ---------------------------------------------------------------------- |
| `mouse_move <x> <y> <dx> <dy>` | `love.mousemoved`; the pointer ends at x, y                            |
| `mouse_down <b> <x> <y> <n>`   | `love.mousepressed` of button `b` at x, y, its `n`th click in a row    |
| `mouse_up <b> <x> <y> <n>`     | `love.mousereleased`                                                   |
| `wheel <dx> <dy>`              | `love.wheelmoved`                                                      |
| `touch_down <id> <x> <y> <p>`  | `love.touchpressed` of finger `id` (numbered from 1) with pressure `p` |
| `touch_move <id> <x> <y> <p>`  | `love.touchmoved`                                                      |
| `touch_up <id> <x> <y> <p>`    | `love.touchreleased`                                                   |

## Agent mode

`chaperone agent <run.json>` lets another process play the game, such as a script or an AI agent. It writes commands to
stdin and reads replies from stdout, one JSON object per line. The game stands still between commands. With `--agent`,
chaperone instead starts an AI agent itself and gives it the same commands as tools
([with an ACP agent](#with-an-acp-agent)).

### The run file

```json
{ "purpose": "reach level 2", "seed": { "purpose": "fresh" }, "shots": "/tmp/run/shots" }
```

| Field        | Meaning                                              |
| ------------ | ---------------------------------------------------- |
| `purpose`    | Why the run was started, repeated in the first reply |
| `seed`       | An object describing the state to start from         |
| `shots`      | The absolute path of the folder for screenshots      |
| `max_frames` | The most frames one `act` may step (default 3600)    |
| `max_acts`   | The most `act` commands in the run (default 20000)   |

`seed.purpose` picks the start:

- `"fresh"`: a new game.
- `"title"`: the game's first boot, with no game started.
- Anything else, such as `"seeded"`: a game set up from the seed's other fields, whose meaning is the game's own. It is
  then saved with `love.quit()`, which the game must define, and loaded again, so it starts as a player would find it.

`seed.date` (`"YYYY-MM-DD"`) and `seed.hour` (0 up to 24, fractions allowed) set the wall clock before the game loads.
`seed.past_opening = false` keeps the game's opening instead of skipping it.

### Commands

| Command                                                                  | Reply                                 |
| ------------------------------------------------------------------------ | ------------------------------------- |
| `{"cmd": "observe"}`                                                     | An observation                        |
| `{"cmd": "act", "held": [], "pressed": [], "released": [], "frames": n}` | An observation, after stepping        |
| `{"cmd": "act", "click": {"x": 10, "y": 20}, "tap": [...]}`              | The same, after clicking or tapping   |
| `{"cmd": "shoot"}`                                                       | `{"ok": true, "type": "shot", ...}`   |
| `{"cmd": "ask", "sql": "SELECT ...", "params": []}`                      | `{"ok": true, "type": "answer", ...}` |
| `{"cmd": "schema"}`                                                      | `{"ok": true, "type": "schema", ...}` |
| `{"cmd": "end"}`                                                         | None: the run ends                    |

The game writes a `ready` line first, then answers each command:

```
{"dt":0.016666666666667,"ok":true,"purpose":"reach level 2","seed":{"purpose":"fresh"},"type":"ready"}
> {"cmd":"act","held":["right"],"frames":30,"released":["right"]}
{"observation":{"acted":1,"changes":[],"over":false,"perf":{...},"seen":1,"state":{...}},"ok":true,"type":"observation"}
```

In an `act`, names are the game's actions, not keys, and every field is optional:

- `held` goes down and stays down, into later acts too, until something releases it.
- `pressed` is tapped: each goes down for one frame, in order, with a frame between taps. The taps count towards
  `frames`.
- `released` comes up before the frames step, or after them if the same act also holds it.
- `click` and `tap` are points on the screen, `{"x": 10, "y": 20}` or a list of them; a click may name its
  `button` (1, the left, by default). Each goes down for one frame after the `pressed` taps, in the order given, and
  counts towards `frames` the same way.
- `frames` is how many to step (default 1).

An observation has `state` (what the game shows the agent), `changes` (what its event log gained since the last one),
`over`, the counts `seen` and `acted`, and after an `act` also `perf`: how long its frames took on the real clock.

The answer, schema or screenshot path is in the reply's `answer`, `schema` or `path`. Closing stdin ends the run too.

A failure is `{"ok": false, "error": "..."}`. Most leave the run going: a line that isn't a command, an unknown action
or too many frames. An `ask` without a `sql` string or an `act` past `max_acts` ends it. The run also ends when `over`
is true. Read any line that isn't JSON as the game's own output, since its `print` goes to stdout too.

### What the game exposes

A game supports agents by exposing these with `chaperone.expose`. [examples/basic/agent.lua](examples/basic/agent.lua)
implements them all in about 60 lines.

| Name                 | What it is                                                                        |
| -------------------- | --------------------------------------------------------------------------------- |
| `agent_see`          | `function()` returning the observation's `state`                                  |
| `agent_control`      | A table that turns actions into input; see below                                  |
| `agent_controls`     | `function()` returning the game's key bindings, handed to `agent_control.new`     |
| `agent_over`         | `function()`: whether the game is over for good                                   |
| `agent_log`          | `function()` returning a list of events, oldest first; see below                  |
| `agent_ask`          | `function(sql, params)` querying the save; the game must keep it read-only        |
| `agent_schema`       | `function()` describing the tables `agent_ask` can read                           |
| `agent_world`        | `function()` returning the game in progress, or nil                               |
| `agent_seed`         | `function(world, seed)` applying a seed                                           |
| `agent_reopen`       | `function(seed)` applying what a save doesn't keep, once the game is loaded again |
| `agent_title`        | `function()` going to a first boot, for `"title"`                                 |
| `agent_skip_opening` | `function(world)` skipping the opening, so the game takes input                   |

`agent_control` has `new(gamepad, keyboard, controls)`, which returns a control, and `pressed(control, action)`,
`released(control, action)`, `key(control, action)` and `release_all(control)`. `key` must raise an error for an action
nothing binds.

An event in `agent_log` is `{ kind = "item_bought", time = 90 }`, with optional integers `actor`, `target`, `item` and
`amount`. A game without a log or a database can return `{}` from `agent_log` and `agent_schema`.

A spec can test all this without another process: `t:agent(seed)` sets the game up in the same way and returns an object
with `see()`, `pressed(action)`, `released(action)`, `knows(action)`, `frames(n)`, `perf()`, `over()`, `log()`,
`ask(sql, params)` and `schema()`.

### With an ACP agent

`--agent` makes chaperone the host of an AI agent: any agent that speaks the
[Agent Client Protocol](https://agentclientprotocol.com) (ACP), such as Claude Code, Codex or Gemini CLI, through
[lua-acp-client](https://github.com/Evermind-sh/lua-acp-client). chaperone starts the game, gives the agent the
[commands](#commands) as tools of an MCP server named `chaperone` (`observe`, `act`, `shoot`, `ask` and `schema`),
prompts it with the run's `purpose`, seed and frame time, and passes each tool call to the game and its reply back.
`shoot` also shows the agent the screenshot.

```sh
chaperone agent run.json --agent claude-acp                    # Claude Code, by its ACP registry id
chaperone agent run.json --agent codex-acp                     # Codex
chaperone agent run.json --agent "cmd acp"                     # any command that starts an ACP agent
chaperone agent run.json --agent "pnpm exec claude-agent-acp"  # an adapter your project installed
```

The value goes to lua-acp-client as it is, and is one of:

- an id from the [ACP registry](https://github.com/agentclientprotocol/registry), such as `claude-acp`, `codex-acp`,
  `gemini`, `github-copilot-cli`, `cursor` or `opencode` (lua-acp-client's
  [list of agents](https://github.com/Evermind-sh/lua-acp-client#registry-agents)). chaperone starts the agent's
  installed program from your `PATH`, such as `claude-agent-acp` for `claude-acp`;
- the id of a custom agent (below);
- any other command line, split on spaces (quotes group words; no shell runs it).

**chaperone never installs an agent.** It works out what will run before the game starts and prints it
(`chaperone: the agent is Claude Agent (claude-acp): claude-agent-acp`). When a registry agent isn't installed, it
prints how to install it, from the registry's entry, and exits with code 2 before anything starts:

```text
chaperone: cannot start the agent codex-acp.
cannot start Codex (codex-acp): codex-acp is not on PATH; lua-acp-client never installs agents; install it yourself:
  - npm install -g @agentclientprotocol/codex-acp@2.18.0 (needs Node.js)
  See https://github.com/agentclientprotocol/codex-acp.
Or give a custom agent with a command that starts it: agents = { ["codex-acp"] = { command = "..." } } or the same entry in a config file.
chaperone never installs agents.
```

Claude Code and Codex speak ACP through adapters published as npm packages (`@agentclientprotocol/claude-agent-acp`
and `@agentclientprotocol/codex-acp`), so installing them needs Node.js; chaperone and lua-acp-client don't, and
neither do agents with ACP built in. The agent itself must be installed and signed in with its own tools first (for
example `claude`, or `codex login`). To run an adapter through `npx`, which downloads it, say so with a custom agent:
`["claude-acp"] = { command = "npx -y @agentclientprotocol/claude-agent-acp" }`.

The agent and custom agents can be checked in with the [configuration file](#configuration-file):

```lua
-- chaperone.config.lua
return {
	agent = "command-code",
	agents = {
		-- not in the registry
		["command-code"] = { command = "cmd acp" },
		-- replaces the registry's claude-acp with your repository's own copy
		["claude-acp"] = { command = { "./node_modules/.bin/claude-agent-acp" } },
		mine = { command = "/opt/agents/bin/mine", args = { "--acp" }, env = { MINE_LOG = "debug" } },
	},
	-- more custom agents, in the shape editors such as Zed use
	agents_file = "acp-agents.json",
}
```

```json
{ "agents": { "command-code": { "command": "cmd", "args": ["acp"] } } }
```

A custom agent has `command` (a string or a list) and may have `args`, `env`, `name` and `cwd`. `agents` wins over the
file's entries, and a custom agent with a registry id replaces that agent. On the command line and in the environment,
`--agents` and `CHAPERONE_AGENTS` take the same table as JSON. A custom agent's command and `cwd`, when relative, are
from the folder chaperone runs in.

While it plays:

- The agent's session works in the game folder. chaperone allows the agent's calls to its own tools and refuses every
  other permission request the agent makes (editing files, running commands). An agent that runs its own tools
  without asking isn't stopped by this.
- The agent needs MCP over ACP (`mcpCapabilities.acp`) to reach the tools; one without it fails with a message saying
  so.
- chaperone prints the agent's text (`agent: ...`), each tool call (`chaperone: act {...}`) and the game's own output.
- `--stall` is how long the game may take to answer one tool call, and `--wall` how long the agent's turn may take.
- The run ends when the agent ends its turn, and when the game is over or past `max_acts`: then the tools answer that
  the run has ended.

The exit code is 0 when the agent ended its turn normally and the game exited cleanly, 1 when either didn't, and 2 when
the agent can't be started.

## Environment variables

| Variable               | What it does                                                                                         |
| ---------------------- | ---------------------------------------------------------------------------------------------------- |
| `CHAPERONE_<KEY>`      | Any runner option, such as `CHAPERONE_LOVE` or `CHAPERONE_WORKERS` ([the list](#configuration-file)) |
| `CHAPERONE_RECORD`     | `1` records a normal run of the game for replaying                                                   |
| `CHAPERONE_SAVES`      | With `CHAPERONE_RECORD`, a folder outside the save folder that holds save files                      |
| `CHAPERONE_SAVE_FILES` | The names of the files in it to record, separated by commas                                          |
| `CHAPERONE_PROFILE`    | Milliseconds: profile the updates slower than this in `t:measure`, and frames in `t:timed`           |
| `CHAPERONE_ALLOC`      | `1` counts the bytes each line allocates in `t:measure`                                              |
| `CHAPERONE_GC_STEP`    | For a game that steps the garbage collector itself: its step in KB. The game reads it                |

chaperone uses `CHAPERONE_GC_STEP` only to refuse `CHAPERONE_ALLOC=1` beside it, since collecting inside a counted frame
would make the counts wrong.

## Limits

- Code in a `love.thread` or a C library has its own network modules, which chaperone can't replace. Have it ask
  [`chaperone.request`](#sound-and-the-network) first, or expose a seam a spec can stub.
- GPUs draw blended edges and text differently, which chaperone can't change. If goldens recorded on one machine fail
  on another, see [goldens on more than one system](#goldens-on-more-than-one-system).
- Windows is experimental and untested on Windows itself ([supported systems](#supported-systems)). Use WSL.
- `--agent` runs on macOS and Linux only, under LuaJIT, as lua-acp-client does.

## Contributing

See [CONTRIBUTING.md](CONTRIBUTING.md). Report security problems [privately](SECURITY.md).

## License

[MIT](LICENSE)
