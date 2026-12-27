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

-- What a tag puts before and after its text: the markers, each with a space towards the tag.
local function comment_wrapper()
  local open, close = comment_markers()
  open, close = open or "", close or ""
  return open == "" and "" or open .. " ", close == "" and "" or " " .. close
end

-- Whether a line that starts with `before` is still in a comment there. `open` and `close` are the
-- buffer's comment markers.
local function in_comment(before, open, close)
  if close == "" and before:find(open, 1, true) then
    return true
  end
  local before_open = ""
  if open == "//" then
    -- These languages have block comments too. In a string such as "src/*.ts" none starts, so the
    -- marker counts only after white space or an opening bracket, as in JSX.
    open, close, before_open = "/*", "*/", "[%s(%[{]"
  end
  if close == "" then
    return false
  end
  local comment = (" " .. before):match(".*" .. before_open .. vim.pesc(open) .. "(.*)")
  if not comment and open == "/*" then
    -- A continuation line: " * todo"
    comment = before:match("^%s*%*%s(.*)")
  end
  return comment ~= nil and not comment:find(close, 1, true)
end

-- A snippet whose nodes are wrapped in the buffer's comment markers, unless the trigger was
-- typed inside a comment. It does not expand where the filetype has no comment syntax.
--
-- resolveExpandParams looks at the text before the trigger. blink.cmp skips it when it accepts a
-- partly typed trigger at the start of a line ("tod"). Nothing precedes the trigger there, so the
-- nodes then take the markers themselves.
local function tag(trig, nodes)
  table.insert(
    nodes,
    1,
    f(function(_, snip)
      return snip.env.COMMENT_OPEN or (comment_wrapper())
    end)
  )
  table.insert(
    nodes,
    f(function(_, snip)
      return snip.env.COMMENT_CLOSE or select(2, comment_wrapper())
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
      if not comment_markers() then
        return nil
      end
      local open, close = comment_wrapper()
      if in_comment(line_to_cursor:sub(1, -#match - 1), comment_markers()) then
        open, close = "", ""
      end
      return { env_override = { COMMENT_OPEN = open, COMMENT_CLOSE = close } }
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
