-- For editors' Teal language servers and `tl check`; builds use tools/compile.lua. Modules resolve from types/ (global
-- environments and declarations) and from packages/chaperone/src.
return {
	include_dir = { "types", "packages/chaperone/src" },
	global_env_def = "editor",
	gen_target = "5.1",
	gen_compat = "off",
	build_dir = "dist",
}
