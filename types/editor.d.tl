-- The editor's global environment (tlconfig.lua's global_env_def): the language server takes one module, so this one
-- loads both. The compiler (tools/teal/compile.lua) doesn't use it; it loads busted only for files under spec/.
require("love")
require("busted")
