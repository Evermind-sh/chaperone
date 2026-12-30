-- For editors' Teal language servers and `tl check`; builds use tools/compile.lua. Modules resolve from types/ (global
-- environments and declarations), from packages/chaperone/src and from lua_modules (lua-acp-client).
return {
	include_dir = { "types", "packages/chaperone/src", "lua_modules/share/lua/5.1" },
	global_env_def = "editor",
	gen_target = "5.1",
	gen_compat = "off",
	build_dir = "dist",
}
