--
-- TypeScript snippets. The JavaScript ones are offered too: see plugins/snippets.lua
--

local ls = require("luasnip")
local s = ls.snippet
local t = ls.text_node
local i = ls.insert_node

return {
  -- Interface
  s("int", {
    t("interface "),
    i(1, "Name"),
    t(" {"),
    t({ "", "" }),
    t({ "  " }),
    i(2, "property: type"),
    t({ "", "" }),
    t({ "}" }),
    i(0),
  }),

  -- Type alias
  s("type", {
    t("type "),
    i(1, "Name"),
    t(" = "),
    i(2, "string"),
  }),
}
