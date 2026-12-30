# Nectar Drift

A small game made up for chaperone's own tests: a moth drifts around a garden drinking nectar before the round's 30
seconds run out. Nothing in it comes from another game; every shape is drawn with LÖVE's primitives and every sound is
made from sine waves when the game loads.

It exists to put every part of chaperone to work, so it has a little of everything a real game has:

| Part                    | Where                                                                                  |
| ----------------------- | -------------------------------------------------------------------------------------- |
| Menu, round and results | `main.lua`                                                                             |
| Keyboard and gamepad    | arrows or WASD, return, escape and `m`; the d-pad, left stick, A, B and Y              |
| Mouse and touch         | click or tap the menu and the speaker; hold the button or a finger to pull the moth    |
| Save file               | `save.lua`: the best score and its initials, the play count, the sound setting         |
| A seed                  | `garden.lua`: a round's flowers come from it                                           |
| The clock               | `sky.lua`: day, dusk and night from the wall clock; the daily garden from the date     |
| A stencil               | at night, only a circle of lantern light around the moth shows the garden              |
| Sound and music         | `sound.lua`                                                                            |
| An online feature       | `online.lua`: the daily garden's seed and its scores over HTTP, with an offline answer |
| Its own `love.run`      | `loop.lua`: a fixed 1/120 s step; `--variable-step` keeps LÖVE's default loop          |
| Quitting                | Quit in the menu; F5 restarts; closing the window mid-round pauses it first            |
| UI marks                | `marks.lua`                                                                            |
| A chaperone config file | `chaperone.config.lua`: `chaperone run` here needs no options                          |

Play it with `love examples/nectar-drift`, and run its specs with `pnpm nx e2e example-nectar-drift`, or with
`chaperone run` from this folder, which reads `chaperone.config.lua`.
