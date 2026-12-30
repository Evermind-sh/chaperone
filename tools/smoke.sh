#!/usr/bin/env bash
# Installs the packed rock (tools/pack.lua) into a scratch LuaRocks tree the way a user would, then runs the example
# games' specs with the installed `chaperone` command and the installed modules only: proves the rock is complete.
#
#   tools/smoke.sh [<rockspec>]     default: the one in dist/rock (the `pack` target's)
#
# The rockspec's URL is pointed at the tarball beside it (same MD5), so this installs exactly what a release uploads,
# before the GitHub release that will serve it exists.
set -euo pipefail
cd "$(dirname "$0")/.."
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT
rockspec="${1:-$(ls dist/rock/*.rockspec)}"
dir="$(cd "$(dirname "$rockspec")" && pwd)"
tarball="$(sed -n 's|.*url = ".*/\([^/"]*\.tar\.gz\)".*|\1|p' "$rockspec")"
test -f "$dir/$tarball" || {
  echo "smoke: no $tarball beside $rockspec" >&2
  exit 1
}
sed "s|url = \".*\"|url = \"file://$dir/$tarball\"|" "$rockspec" > "$scratch/$(basename "$rockspec")"
rockspec="$scratch/$(basename "$rockspec")"
luajit_dir="$(dirname "$(dirname "$(command -v luajit)")")"
luarocks --tree "$scratch/tree" --lua-version 5.1 --lua-dir "$luajit_dir" install "$rockspec" > "$scratch/install.log" 2>&1 || {
  cat "$scratch/install.log" >&2
  exit 1
}
"$scratch/tree/bin/chaperone" version
test -f "$scratch/tree/share/lua/5.1/chaperone/init.tl" || {
  echo "smoke: the rock installed no Teal sources" >&2
  exit 1
}
# each example, copied away from this checkout so nothing here can stand in for the installed rock
for example in basic nectar-drift; do
  cp -R "examples/$example" "$scratch/$example"
  rm -rf "$scratch/$example/node_modules" "$scratch/$example/project.json" "$scratch/$example/package.json"
  if [ -f "$scratch/$example/chaperone.config.lua" ]; then
    # from a folder below the config file, with no options: it is found, and its paths are from its own folder
    (cd "$scratch/$example/e2e" && LUA_PATH= "$scratch/tree/bin/chaperone" run)
    report="$scratch/$example/.chaperone/report.json"
  else
    (cd "$scratch" && LUA_PATH= "$scratch/tree/bin/chaperone" run --game "$example" --out "$scratch/out-$example")
    report="$scratch/out-$example/report.json"
  fi
  grep -q '"ok":true' "$report"
done
echo "smoke: the installed rock ran the examples' specs"
