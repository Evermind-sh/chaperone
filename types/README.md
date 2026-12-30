# Type declarations

Teal declarations used to type-check chaperone and its specs. They are for development only.

| File            | What it declares                                                                                 |
| --------------- | ------------------------------------------------------------------------------------------------ |
| `love.d.tl`     | The LÖVE 11.5 API, from [love2d-tl](https://github.com/MikuAuahDark/love2d-tl); see below        |
| `busted.d.tl`   | The [busted](https://lunarmodules.github.io/busted/) globals the unit specs use                  |
| `luassert.d.tl` | The [luassert](https://lunarmodules.github.io/luassert/) assertions the specs use; add as needed |
| `editor.d.tl`   | Loads `love` and `busted` together for editors' language servers (`tlconfig.lua`)                |

## love.d.tl

It comes from <https://github.com/MikuAuahDark/love2d-tl> at commit `d7567cf407a705740884b0c9826e2be0cd9fa679`,
Copyright (c) 2020 Miku AuahDark, under the MIT license in [LICENSE-love2d-tl](LICENSE-love2d-tl).

This copy has been reformatted, and differs from that commit in these declarations:

- `love.keypressed` has only the `(key, scancode, isrepeat)` form; the `(key, isrepeat)` overload is removed.
- `size` is optional in both forms of `love.filesystem.read`.
- `RenderTargetSetup` and `CanvasSetup` use the `interface is {T}` syntax.
- The callback type of `World:rayCast` has no parentheses around it.

To update it, replace the file with a newer upstream one, make the changes above again where they are still needed, and
update this page and the license file.
