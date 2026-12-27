--
-- TSX snippets: those of typescript.lua, built anew because LuaSnip needs separate objects for
-- each filetype. Extending the filetype with "typescript" instead would list every
-- friendly-snippets TypeScript entry twice.
--

-- LuaSnip's own dofile also loads this file again when typescript.lua is saved.
local load_file = getfenv().ls_tracked_dofile or dofile
local this_file = debug.getinfo(1, "S").source:sub(2)

return load_file(vim.fs.joinpath(vim.fs.dirname(this_file), "typescript.lua"))
