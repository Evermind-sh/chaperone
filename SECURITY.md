# Security policy

## Supported versions

Only the latest release receives fixes.

## Reporting a vulnerability

Report it privately through
[GitHub's private vulnerability reporting](https://github.com/Evermind-sh/chaperone/security/advisories/new).
Don't open a public issue. Include the version, how to reproduce it and what it lets an attacker do. You will get a
reply within a week, and a fix or a plan once the report is confirmed.

## What to know when using it

- chaperone is a development tool. It runs the game, its specs and its config with your user's permissions, so run only
  code you trust.
- A `.replay` file contains the save folder of the game it was recorded from, and `chaperone replay` writes those files
  into a test save folder and loads the game on them. Check a recording before you share it, and replay only ones you
  trust.
- Set up as the [README](README.md#set-up-a-game) describes, a release build of a game contains no part of chaperone.

## How releases are protected

Releases run only through the repo's Release workflow, never from a laptop. See [docs/RELEASING.md](docs/RELEASING.md).
