--
-- Comment tags for every filetype - LuaSnip adds the "all" snippets to each buffer
--

local ls = require("luasnip")
local t = ls.text_node
local i = ls.insert_node
local c = ls.choice_node
local f = ls.function_node

-- Filetypes where these triggers are ordinary words. The completion menu preselects its
-- first item, so offering them there would turn "todo<CR>" into a comment.
local PROSE = {
  asciidoc = true,
  gitcommit = true,
  mail = true,
  markdown = true,
  org = true,
  plaintex = true,
  rst = true,
  tex = true,
  text = true,
  typst = true,
}

-- The text around a comment in this buffer, e.g. "#", "" or "<!--", "-->".
local function comment_markers()
  return vim.bo.commentstring:match("^%s*(.-)%s*%%s%s*(.-)%s*$")
end

local function in_comment(before, open)
  return before:find(open, 1, true) ~= nil
    -- A continuation line of a C-style block comment: " * todo"
    or (open:match("^/[/*]$") ~= nil and before:match("^%s*%*%s") ~= nil)
end

-- A snippet whose nodes are wrapped in the buffer's comment markers, unless the trigger was
-- typed inside a comment. It does not expand where the filetype has no comment syntax.
local function tag(trig, nodes)
  table.insert(
    nodes,
    1,
    f(function(_, snip)
      return snip.env.COMMENT_OPEN
    end)
  )
  table.insert(
    nodes,
    f(function(_, snip)
      return snip.env.COMMENT_CLOSE
    end)
  )
  table.insert(nodes, i(0))

  return ls.snippet({
    trig = trig,
    -- Shown in the menu preview, which has no buffer to take the markers from.
    docstring = trig:upper(),
    show_condition = function()
      return not PROSE[vim.bo.filetype] and comment_markers() ~= nil
    end,
    resolveExpandParams = function(_, line_to_cursor, match)
      local open, close = comment_markers()
      if not open then
        return nil
      end
      if in_comment(line_to_cursor:sub(1, -#match - 1), open) then
        open, close = "", ""
      end
      return {
        env_override = {
          COMMENT_OPEN = open == "" and "" or open .. " ",
          COMMENT_CLOSE = close == "" and "" or " " .. close,
        },
      }
    end,
  }, nodes)
end

return {
  tag("todo", { t("TODO: "), i(1) }),
  tag("fixme", { t("FIXME: "), i(1) }),
  tag("hack", { t("HACK: "), i(1) }),

  -- TODO with author
  tag("todoa", { t("TODO("), i(1, vim.env.USER or "author"), t("): "), i(2) }),

  -- TODO with priority
  tag("todop", {
    c(1, { t("TODO"), t("FIXME"), t("NOTE") }),
    t(": ["),
    c(2, { t("HIGH"), t("MED"), t("LOW") }),
    t("] "),
    i(3),
  }),
}
