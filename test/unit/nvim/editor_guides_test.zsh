#!/usr/bin/env zsh
# Test: what the pages in doc/guides/editor tell you to type exists, and the settings they name are
# the ones in use.
#
# Boots the whole configuration in headless Neovim with a private HOME and compares it with the
# pages. The installed plugins are only read: Mason is replaced by a stand-in, and CI=true keeps
# lazy.nvim from installing anything. The cortex command lines are parsed, but not run, and latexmk
# starts a stand-in for LuaLaTeX.

export TEST_DIR="${TEST_DIR:-${0:A:h:h:h}}"
export DOTFILES_DIR="${DOTFILES_DIR:-${TEST_DIR:h}}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"

setup_test
setopt extended_glob

export GUIDES="$DOTFILES_DIR/doc/guides/editor"
# The pages that these tests cover
pages=(blink.md codecompanion.md cortex.md modern_plugins_guide.md neovim-config.md snacks.md
  snippets.md vimtex.md)

plugin_data="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
# The shims of pyenv look for their installation in HOME.
[[ -z "${PYENV_ROOT:-}" && -d "$HOME/.pyenv" ]] && export PYENV_ROOT="$HOME/.pyenv"
sandbox="${TEST_TMP_DIR:A}/editor-guides"
mkdir -p "$sandbox/files"

describe "Editor guides"

# GitHub's name for the anchor of a heading
heading_anchor() {
  local text="${(L)1##\#\# }"
  print -r -- "${${text//[^[:alnum:] _-]/}// /-}"
}

test_relative_links_resolve() {
  local page line link target anchor heading
  local -a broken anchors
  local -i checked=0
  for page in $pages; do
    while IFS= read -r line; do
      line="${line//\`[^\`]##\`/}" # a link in a piece of code is an example
      while [[ "$line" =~ '(\]\(|href=")([^)"]+)' ]]; do
        link="$match[2]"
        line="${line#*"$MATCH"}"
        [[ "$link" == [a-z]##:* ]] && continue
        checked+=1
        target="$GUIDES/${link%%\#*}"
        [[ "$link" == \#* ]] && target="$GUIDES/$page"
        if [[ ! -e "$target" ]]; then
          broken+=("$page: $link")
        elif [[ "$link" == *\#* ]]; then
          anchor="${link#*\#}"
          anchors=()
          while IFS= read -r heading; do
            anchors+=("$(heading_anchor "$heading")")
          done < <(grep -E '^#+ ' "$target")
          (( $anchors[(Ie)$anchor] )) || broken+=("$page: $link")
        fi
      done
    done <"$GUIDES/$page"
  done
  (( checked > 0 )) || { fail "no links found"; return 1; }
  (( $#broken == 0 )) || fail "broken links: ${(j:, :)broken}"
}

test_paths_in_the_repository_exist() {
  # Not as a part of another path, such as ~/.config/nvim
  local pattern='(^|[^[:alnum:]_./-])(~/\.dotfiles/)?(src|config|test|doc)/[[:alnum:]_./-]+'
  local page item
  local -a missing
  local -i checked=0
  for page in $pages; do
    for item in ${(f)"$(grep -oE "$pattern" "$GUIDES/$page")"}; do
      item="${item#[^[:alnum:]\~]}"
      checked+=1
      [[ -e "$DOTFILES_DIR/${item#\~/.dotfiles/}" ]] || missing+=("$page: $item")
    done
  done
  (( checked > 0 )) || { fail "no paths found"; return 1; }
  (( $#missing == 0 )) || fail "missing: ${(j:, :)missing}"
}

# --- Neovim -----------------------------------------------------------------

cat >"$sandbox/before.lua" <<'LUA'
local function nothing() end
vim.lsp.enable = nothing
-- The byte-code cache puts a file's whole path in one file name, which gets too long here.
vim.loader.enable = nothing
for name, module in pairs({
  -- The real commands, such as :Mason, which only look for packages when they are used
  ["mason"] = { setup = function() require("mason.api.command") end },
  ["mason-lspconfig"] = { setup = nothing },
  ["mason-registry"] = {
    refresh = nothing,
    on = nothing,
    sources = { append = nothing },
    get_installed_package_names = function() return {} end,
    get_all_package_names = function() return {} end,
    has_package = function() return false end,
  },
}) do
  package.preload[name] = function() return module end
end
-- A test must not download blink.cmp's matcher.
package.preload["plugins.completion"] = function()
  local options = dofile(vim.fn.stdpath("config") .. "/plugins/completion.lua")
  options.fuzzy.prebuilt_binaries = { download = false }
  return options
end
LUA

# Writes one line per finding to the file $REPORT, and "done" at the end.
cat >"$sandbox/compare.lua" <<'LUA'
local mac = vim.fn.has("mac") == 1
local report = {}
local function say(...)
  table.insert(report, table.concat({ ... }, " "))
end

local function read(page)
  return vim.fn.readfile(vim.env.GUIDES .. "/" .. page)
end

-- The body of the tables whose first column has this title: a list of rows, and the text of their
-- cells without backquotes. The second result has the pieces of code in each cell instead.
local function rows_of(page, title)
  local rows, codes, wanted = {}, {}, false
  for _, line in ipairs(read(page)) do
    local cells = line:match("^|(.*)|$")
    local row = cells and vim.tbl_map(vim.trim, vim.split(cells:gsub("`", "") .. "", "|"))
    if not row then
      wanted = false
    elseif row[1] == title then
      wanted = true
    elseif wanted and not row[1]:match("^%-+$") then
      table.insert(rows, row)
      table.insert(codes, vim.tbl_map(function(cell)
        return vim.iter(cell:gmatch("`([^`]+)`")):totable()
      end, vim.split(cells, "|")))
    end
  end
  if #rows == 0 then
    say(page, "has no table that starts with", title)
  end
  return rows, codes
end

-- One spelling for each key: "<leader>e" and " e" are "<Space>e"
local function name_of(key)
  key = vim.api.nvim_replace_termcodes(key:gsub("<leader>", "<Space>"), true, true, true)
  return (vim.fn.keytrans(key):gsub("<NL>", "<C-J>"))
end

-- The words of a text as a set, in lower case and without a plural s
local function words_of(text)
  local words = {}
  for word in text:lower():gmatch("%a+") do
    words[word:gsub("s$", "") .. ""] = true
  end
  return words
end

-- Check that each key in the tables with this title exists, and that the text next to it is about
-- that key: it has words in common with the key's description, and not more with the one of another
-- key in these tables. descriptions: name of a key -> what it does
local function compare_meanings(page, title, descriptions)
  local documented = {}
  for _, row in ipairs(rows_of(page, title)) do
    for key in vim.gsplit(row[1], ", ", { plain = true }) do
      -- What {motion} and the like stand for is typed after the key.
      key = name_of((key:gsub("{%a.*", "")))
      if descriptions[key] then
        documented[key] = words_of(row[2])
      else
        say(page, "lists", key .. ", which does not exist")
      end
    end
  end
  local function common(words, key)
    return vim.iter(pairs(words_of(descriptions[key]))):fold(0, function(count, word)
      return count + (words[word] and 1 or 0)
    end)
  end
  for key, words in vim.spairs(documented) do
    local best = key
    for other in vim.spairs(documented) do
      best = common(words, other) > common(words, best) and other or best
    end
    if best ~= key or common(words, key) == 0 then
      say(page, "is wrong about", key .. ", which is:", descriptions[key])
    end
  end
  return documented
end

-- Compare the table of options on a page with the current buffer
local function compare_options(page)
  for _, row in ipairs(rows_of(page, "Option")) do
    local option, value = unpack(row)
    local actual = vim.api.nvim_get_option_value(option, {})
    if type(actual) == "boolean" then
      actual = actual and "on" or "off"
    end
    if value ~= tostring(actual) then
      say(page, "says that", option, "is", value .. ", not", tostring(actual))
    end
  end
end

-- Type the examples on a page into the current buffer and compare the results. The cursor is at the
-- start of the line, or on this word.
local function compare_examples(page, word)
  for _, row in ipairs(rows_of(page, "You type")) do
    local keys, before, after = unpack(row)
    vim.api.nvim_buf_set_lines(0, 0, -1, true, { before })
    vim.api.nvim_win_set_cursor(0, { 1, word and before:find(word, 1, true) - 1 or 0 })
    vim.api.nvim_feedkeys(vim.keycode((keys:gsub("<leader>", "<Space>"))), "mx", false)
    local result = table.concat(vim.api.nvim_buf_get_lines(0, 0, -1, true), "\n")
    if vim.trim(result) ~= after then
      say(page, "says that", keys, "turns", before, "into", after .. ", not", result)
    end
  end
end

-- What the keys of blink.cmp do in the current buffer: name of a key in lower case -> description.
-- The plugin maps them when insert mode starts there.
local function completion_keys()
  local live = {}
  vim.wait(10000, function()
    vim.api.nvim_exec_autocmds("InsertEnter", {})
    for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, "i")) do
      if vim.startswith(map.desc or "", "blink.cmp: ") then
        live[vim.fn.keytrans(map.lhsraw):lower()] = map.desc
      end
    end
    return next(live) ~= nil
  end, 20)
  assert(next(live), "blink.cmp mapped no key")
  return live
end

local checks = {}

function checks.typed(pages)
  -- Live leader mappings of any mode, with <Space> for the leader
  local live
  local function is_mapped(key)
    key = name_of(key)
    for lhs in pairs(live) do
      if vim.startswith(lhs, key) then
        return true
      end
    end
    return false
  end

  local checked = 0
  for page in vim.gsplit(pages, " ") do
    -- VimTeX has its keys and commands only in TeX files.
    vim.cmd("silent edit " .. (page == "vimtex.md" and "typed.tex" or "typed.lua"))
    live = {}
    for _, mode in ipairs({ "n", "x" }) do
      for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
        live[vim.fn.keytrans(map.lhsraw)] = true
      end
      for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, mode)) do
        live[vim.fn.keytrans(map.lhsraw)] = true
      end
    end

    for _, line in ipairs(read(page)) do
      local codes = { line:match("^:.*") }
      vim.list_extend(codes, vim.iter(line:gmatch("`([^`]+)`")):totable())
      for _, code in ipairs(codes) do
        local command, argument = code:match("^:(%a+)%s*([%w._-]*)")
        local key = code:match("^<leader>[^%s{]+")
        checked = checked + ((command or key) and 1 or 0)
        -- Commands and keys that only macOS has say so on the same line.
        if mac or not line:find("macOS", 1, true) then
          if command and vim.fn.exists(":" .. command) ~= 2 then
            say(page, "mentions :" .. command .. ", which does not exist")
          elseif command and argument ~= "" and command ~= "checkhealth" then
            -- :checkhealth completes only plugins that are loaded.
            local any = vim.fn.getcompletion(command .. " ", "cmdline")
            local same = vim.fn.getcompletion(command .. " " .. argument, "cmdline")
            if #any > 0 and not vim.list_contains(same, argument) then
              say(page, "mentions", code .. ", but", argument, "is not an argument of it")
            end
          end
          if key and not is_mapped(key) then
            say(page, "mentions", key .. ", which is not mapped")
          end
        end
      end
    end
  end
  assert(checked > 0, "the pages could not be read")
end

function checks.completion()
  local config = require("blink.cmp.config")
  local live = completion_keys()
  local documented = {}
  for _, row in ipairs(rows_of("blink.md", "Key")) do
    for key in row[1]:gmatch("<[^>]+>") do
      key = vim.fn.keytrans(vim.api.nvim_replace_termcodes(key, true, true, true)):lower()
      documented[key] = true
      if not live[key] then
        say("blink.md lists", key .. ", which blink.cmp does not map")
      end
    end
  end
  for key in vim.spairs(live) do
    if not documented[key] then
      say("blink.md does not list", key)
    end
  end

  local sources = vim.tbl_map(function(row) return row[1] end, rows_of("blink.md", "Source"))
  local expected = table.concat(config.sources.default, ", ")
  if table.concat(sources, ", ") ~= expected then
    say("blink.md does not list the sources in this order:", expected)
  end

  vim.cmd("edit note.md")
  local text = table.concat(read("blink.md"), " ")
  for _, value in ipairs({
    config.completion.documentation.auto_show_delay_ms .. " ms",
    config.sources.min_keyword_length({ bufnr = 0 }) .. " characters",
    "at most " .. config.sources.providers.buffer.max_items,
  }) do
    if not text:find(value, 1, true) then
      say("blink.md does not say:", value)
    end
  end
end

function checks.assistant()
  local page = "codecompanion.md"
  local system = mac and "macOS" or "Linux"
  local function in_use()
    return vim.g.codecompanion_adapter, vim.g.codecompanion_model
  end

  require("codecompanion")
  local options = require("codecompanion.config")
  local adapter, model = in_use()
  local url = options.adapters.http[adapter]().env.url
  local row = vim.iter(rows_of(page, "System")):find(function(cells)
    return cells[1] == system
  end)
  if not vim.deep_equal(row, { system, adapter, model, url }) then
    say(page, "does not say that", system, "uses", adapter, model, url)
  end

  for _, name in ipairs({ "chat", "inline", "cmd", "background" }) do
    if options.interactions[name].adapter ~= adapter then
      say(name, "does not use the local adapter")
    end
  end

  local rows = rows_of(page, "Command")
  for _, cells in ipairs(rows) do
    vim.cmd(cells[1]:sub(2))
    local _, selected = in_use()
    local stated = cells[mac and 2 or 3]
    if stated ~= selected then
      say(page, "says that", cells[1], "selects", stated .. ", not", selected)
    end
  end
end

function checks.meanings()
  -- Snacks maps some of its keys only when there is a screen.
  vim.api.nvim_exec_autocmds("UIEnter", {})
  local mapped = {}
  for _, mode in ipairs({ "n", "x" }) do
    for _, map in ipairs(vim.api.nvim_get_keymap(mode)) do
      local key = vim.fn.keytrans(map.lhsraw)
      mapped[key] = (mapped[key] or "") .. " " .. (map.desc or "")
    end
  end
  compare_meanings("snacks.md", "Key", mapped)
  compare_meanings("modern_plugins_guide.md", "Key", mapped)

  -- The names of the actions say what they do, apart from these.
  local clearer = { confirm = "open", explorer_del = "delete", tcd = "change the directory" }
  local in_explorer = {}
  for key, action in pairs(Snacks.picker.config.get({ source = "explorer" }).win.list.keys) do
    action = type(action) == "table" and action[1] or action
    if type(action) == "string" then
      action = (clearer[action] or action):gsub("prev$", "previous"):gsub("_", " ")
      in_explorer[name_of(key)] = action
    end
  end
  compare_meanings("snacks.md", "In the explorer", in_explorer)

  local on_dashboard = {}
  for _, item in ipairs(Snacks.config.dashboard.preset.keys) do
    on_dashboard[item.key] = item.desc
  end
  local documented = compare_meanings("snacks.md", "On the dashboard", on_dashboard)
  for key, description in vim.spairs(on_dashboard) do
    if not documented[key] then
      say("snacks.md does not list", key, "of the dashboard:", description)
    end
  end

  require("aerial").sync_load()
  local in_outline = {}
  for key, action in pairs(require("aerial.config").keymaps) do
    in_outline[name_of(key)] = require("aerial.actions")[action:match("%.(.*)")].desc
  end
  compare_meanings("modern_plugins_guide.md", "In the outline", in_outline)
end

function checks.examples()
  local page = "modern_plugins_guide.md"
  vim.cmd("edit example.lua")
  compare_examples(page)

  -- The page says that these need queries which are not installed.
  local text = table.concat(read(page), "\n")
  vim.api.nvim_buf_set_lines(0, 0, -1, true, { "local function f()", "  return 1", "end" })
  for _, object in ipairs({ "if", "af", "ic", "ac", "io", "ao" }) do
    local works = pcall(MiniAi.find_textobject, object:sub(1, 1), object:sub(2))
    local listed = text:find("`" .. object .. "`", 1, true) ~= nil
    if works == listed then
      say(page, works and "says that" or "does not say that", object, "does not work")
    end
  end
end

function checks.replacements()
  local page = "modern_plugins_guide.md"
  local plugins = require("lazy.core.config").plugins
  -- A module of mini.nvim makes a global table when it is set up: mini.ai makes MiniAi.
  local in_use, mentioned = {}, {}
  for global in pairs(_G) do
    local module = global:match("^Mini(%u%l+)$")
    if module then
      in_use["mini." .. module:lower()] = true
    end
  end
  for module in table.concat(read(page), "\n"):gmatch("mini%.%l+") do
    mentioned[module] = module ~= "mini.nvim" or nil
  end
  for module in vim.spairs(in_use) do
    if not mentioned[module] then
      say(page, "does not mention", module)
    end
  end
  for module in vim.spairs(mentioned) do
    if not in_use[module] then
      say(page, "mentions", module .. ", which is not set up")
    end
  end

  for _, row in ipairs(rows_of(page, "Old plugin")) do
    local old, new = unpack(row)
    if plugins[old] or not (plugins[new] or in_use[new]) then
      say(page, "is wrong that", new, "took over from", old)
    end
  end
end

function checks.structure()
  local page = "neovim-config.md"
  local listed, exists = {}, {}
  for _, line in ipairs(read(page)) do
    local name = line:match("^%S+── (%S+)")
    if name then
      listed[name:gsub("/$", "") .. ""] = true
    end
  end
  for name in vim.fs.dir(vim.fn.stdpath("config")) do
    exists[name] = true
    if not listed[name] then
      say(page, "does not list", name)
    end
  end
  for name in vim.spairs(listed) do
    if not exists[name] then
      say(page, "lists", name .. ", which does not exist")
    end
  end

  compare_options(page)
  for _, row in ipairs(rows_of(page, "Option")) do
    local option, _, file = unpack(row)
    local state = vim.fn.execute("verbose set " .. option .. "?")
    if not state:find("/" .. file .. " line", 1, true) then
      say(page, "says that", file, "sets", option .. ":", vim.trim(state))
    end
  end

  local commands = {}
  for name, command in pairs(vim.api.nvim_get_commands({})) do
    -- Neovim 0.12 has the description of a Lua command in "definition".
    commands[":" .. name] = command.desc or command.definition
  end
  compare_meanings(page, "Command", commands)

  local plugins = require("lazy.core.config").plugins
  for _, row in ipairs(rows_of(page, "For")) do
    for name in vim.gsplit(row[2], ", ", { plain = true }) do
      if not plugins[name] then
        say(page, "lists the plugin", name .. ", which is not in plugins.lua")
      end
    end
  end
end

function checks.snippets()
  local page = "snippets.md"
  -- LuaSnip loads the snippets of a filetype when a buffer gets it.
  local luasnip = require("luasnip")
  vim.o.virtualedit = "onemore" -- lets the cursor sit after a trigger outside insert mode

  local function open(name)
    vim.cmd("enew!")
    vim.api.nvim_buf_set_name(0, vim.uv.cwd() .. "/" .. name)
    vim.bo.filetype = vim.filetype.match({ filename = name })
  end
  local function lines()
    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
  end
  local function without_blanks(text)
    return (text:gsub("%s+", ""))
  end

  -- Expand a trigger and return each text that it can insert: with the defaults, and with every
  -- alternative of its choices. Returns nil when it does not expand.
  local function expansions(trigger)
    vim.api.nvim_buf_set_lines(0, 0, -1, true, { trigger })
    vim.api.nvim_win_set_cursor(0, { 1, #trigger })
    if not luasnip.expand() then
      return nil
    end
    local texts = {}
    for _ = 1, 20 do
      table.insert(texts, without_blanks(table.concat(lines())))
      for _ = 1, luasnip.choice_active() and #luasnip.get_current_choices() or 0 do
        luasnip.change_choice(1)
        table.insert(texts, without_blanks(table.concat(lines())))
      end
      if not luasnip.jumpable(1) then
        break
      end
      luasnip.jump(1)
    end
    while luasnip.session.current_nodes[vim.api.nvim_get_current_buf()] do
      luasnip.unlink_current()
    end
    return texts
  end

  -- The example, typed with a real key. This comes first, because expansions from Lua leave keys
  -- waiting that LuaSnip meant for the user interface.
  local text = table.concat(read(page), "\n")
  local trigger, example = text:match("Type `(%w+)`.-\n```python\n(.-)\n```")
  assert(trigger, page .. " has no example")
  open("example.py")
  vim.api.nvim_feedkeys(vim.keycode("i" .. trigger .. "<C-l>"), "mx", false)
  if table.concat(lines(), "\n") ~= example then
    say(page, "shows another text than", trigger, "inserts:", table.concat(lines(), "\n"))
  end

  for title, name in vim.spairs({
    ["In any language"] = "my_file.lua",
    ["In C"] = "my_file.c",
    ["In C++"] = "my_file.cpp",
    ["In HTML"] = "my_file.html",
    ["In Java"] = "MyFile.java",
    ["In JavaScript"] = "MyFile.js",
    ["In LaTeX"] = "my_file.tex",
    ["In Markdown"] = "my_file.md",
    ["In Python"] = "my_file.py",
    ["In shell scripts"] = "my_file.sh",
    ["In TypeScript"] = "my_file.ts",
  }) do
    open(name)
    local rows, codes = rows_of(page, title)
    for n, row in ipairs(rows) do
      local triggers, inserted = unpack(codes[n])
      local texts = {}
      for i, trigger in ipairs(triggers) do
        texts[i] = expansions(trigger)
        if not texts[i] then
          say(page, "lists", trigger .. ", which does not expand", title:lower())
          texts[i] = {}
        end
      end
      -- As many pieces of code as triggers belong to them in this order.
      for i, code in ipairs(inserted) do
        local paired = #inserted == #triggers
        local found = vim.iter(paired and texts[i] or vim.iter(texts):flatten()):any(function(text)
          return text:find(without_blanks(code), 1, true) ~= nil
        end)
        if not found then
          say(page, "says that", paired and triggers[i] or row[1], "inserts", code, title:lower())
        end
      end
    end
  end

  local keys = {}
  for _, map in ipairs(vim.api.nvim_get_keymap("i")) do
    keys[vim.fn.keytrans(map.lhsraw)] = map.desc
  end
  for key, description in pairs(completion_keys()) do
    keys[name_of(key)] = description
  end
  -- Its description names no action; functional/nvim_completion_keys_test.zsh presses it.
  keys["<C-K>"] = keys["<C-K>"] and "Previous choice in snippet"
  compare_meanings(page, "Key", keys)
end

function checks.latex()
  local page = "vimtex.md"
  local function lines()
    return vim.api.nvim_buf_get_lines(0, 0, -1, true)
  end
  vim.cmd("silent edit paper.tex")
  if not vim.list_contains(lines(), "\\begin{document}") then
    say(page, "says that a new file starts with a template")
  end
  compare_options(page)

  -- What VimTeX or one of its commands does for each key: "VimtexTocToggle" -> "toc toggle"
  local clearer = { ["compile ss"] = "compile once", ["toggle main"] = "main file" }
  local mapped = {}
  for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
    local target = map.rhs
      and (map.rhs:match("^<Plug>%(vimtex%-(.*)%)$") or map.rhs:match("^<Cmd>Vimtex(.*)<CR>$"))
    if target then
      target = target:gsub("(%l)(%u)", "%1 %2"):gsub("!", " full"):gsub("%-", " "):lower()
      mapped[vim.fn.keytrans(map.lhsraw)] = clearer[target] or target
    end
  end
  compare_meanings(page, "In TeX files", mapped)

  -- Where the motions go from the middle of this document
  local document = {
    { "\\section{One}", "section" },
    { "\\begin{frame}", "frame" },
    { "\\end{frame}" },
    { "\\begin{center}", "begin" },
    { "\\end{center}", "end" },
    { "% note", "comment" },
    { "$x$", "math" },
    { "start" },
    { "$y$", "math" },
    { "% note", "comment" },
    { "\\begin{center}", "begin" },
    { "\\end{center}", "end" },
    { "\\begin{frame}", "frame" },
    { "\\end{frame}" },
    { "\\section{Two}", "section" },
  }
  local start = 8
  local text_of = vim.tbl_map(function(line) return line[1] end, document)
  vim.api.nvim_buf_set_lines(0, 0, -1, true, text_of)
  local destinations = {}
  local _, motions = rows_of(page, "Motion")
  for _, code in ipairs(motions) do
    for _, key in ipairs(code[1]) do
      vim.api.nvim_win_set_cursor(0, { start, 0 })
      vim.api.nvim_feedkeys(key, "mx", false)
      local line = vim.api.nvim_win_get_cursor(0)[1]
      if line ~= start then
        destinations[name_of(key)] = (line > start and "next " or "previous ") .. document[line][2]
      end
    end
  end
  compare_meanings(page, "Motion", destinations)
  compare_examples(page, "word")

  -- The two ways to name the main file, tried on a document that nothing else connects
  local text = table.concat(read(page), "\n")
  local directive = text:match("%% !TEX root = %S+") or say(page, "has no root directive") or ""
  vim.fn.mkdir("book/chapters", "p")
  vim.fn.writefile({ "\\documentclass{book}" }, "book/main.tex")
  for name, first in vim.spairs({ alone = "text", directed = directive }) do
    vim.fn.writefile({ first }, "book/chapters/" .. name .. ".tex")
    vim.cmd("silent edit book/chapters/" .. name .. ".tex")
    local main = vim.fs.basename(vim.api.nvim_eval("b:vimtex.tex"))
    if (main == "main.tex") ~= (name == "directed") then
      say(page, "is wrong about the main file: that of", name .. ".tex is", main)
    end
  end
  if not text:find("`main.tex.latexmain`", 1, true) then
    say(page, "does not mention main.tex.latexmain")
  end
  vim.fn.writefile({}, "book/main.tex.latexmain")
  vim.fn.writefile({ "text" }, "book/chapters/marked.tex")
  vim.cmd("silent edit book/chapters/marked.tex")
  if vim.fs.basename(vim.api.nvim_eval("b:vimtex.tex")) ~= "main.tex" then
    say(page, "is wrong about main.tex.latexmain")
  end

  -- The engine, without and with the line from the page that selects another one
  local names = { ["-lualatex"] = "LuaLaTeX", ["-pdf"] = "pdfLaTeX", ["-xelatex"] = "XeLaTeX" }
  local program = text:match("%% !TEX program = %w+") or say(page, "has no program directive") or ""
  for name, first in vim.spairs({ default = "text", selected = program }) do
    vim.fn.writefile({ first }, name .. ".tex")
    vim.cmd("silent edit " .. name .. ".tex")
    local engine = names[vim.api.nvim_eval("b:vimtex.compiler.get_engine()")]
    if not text:find(engine, 1, true) then
      say(page, "does not name the engine", engine)
    end
    local same = program:lower():find(engine:lower(), 1, true) ~= nil
    if same ~= (name == "selected") then
      say(page, "is wrong about the engine:", name, "is", engine)
    end
  end
end

local ok, err = xpcall(function()
  vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
  checks[vim.env.CHECK](vim.env.PAGES)
end, debug.traceback)
say(ok and "done" or err)
vim.fn.writefile(vim.split(table.concat(report, "\n"), "\n"), vim.env.REPORT)
vim.cmd("qall!")
LUA

# Compare the pages with the configured Neovim. Usage: compare_in_neovim <check>
compare_in_neovim() {
  if ! command -v nvim >/dev/null 2>&1; then
    skip "nvim is not installed"
    return 77
  fi
  if ! XDG_DATA_HOME="${plugin_data:h}" nvim_plugins_synced; then
    skip "the Neovim plugins are not installed"
    return 77
  fi

  local home="$sandbox/$1/home" entry output
  mkdir -p "$home/.config/nvim" "$home/.cache"
  mkdir -p "$home/.local/share/nvim" "$home/.local/state/nvim/lazy"
  # A copy of the lockfile, because lazy.nvim writes it next to the configuration
  for entry in "$DOTFILES_DIR"/src/neovim/*; do
    [[ "${entry:t}" == lazy-lock.json ]] || ln -s "$entry" "$home/.config/nvim/${entry:t}"
  done
  cp "$DOTFILES_DIR/src/neovim/lazy-lock.json" "$home/.config/nvim/"
  ln -s "$plugin_data/lazy" "$home/.local/share/nvim/lazy"
  [[ -d "$plugin_data/site" ]] && ln -s "$plugin_data/site" "$home/.local/share/nvim/site"
  ln -s "$DOTFILES_DIR/src/language/latexmkrc" "$home/.latexmkrc"
  # A fresh time of the last check keeps lazy.nvim from fetching updates.
  print "{\"checker\":{\"last_check\":$(date +%s)}}" >"$home/.local/state/nvim/lazy/state.json"
  # Dotfiles without a private clone, so that this is a personal machine
  mkdir -p "$sandbox/$1/dotfiles"
  ln -s "$DOTFILES_DIR/src" "$sandbox/$1/dotfiles/src"

  # With -V1, :verbose set names the Lua file that set an option.
  output="$(
    cd "$sandbox/files" || exit 1
    unset NVIM NVIM_APPNAME VIMRUNTIME TMUX KITTY_LISTEN_ON MACHINE_TYPE HOSTNAME
    export HOME="$home" XDG_CONFIG_HOME="$home/.config" XDG_CACHE_HOME="$home/.cache"
    export XDG_DATA_HOME="$home/.local/share" XDG_STATE_HOME="$home/.local/state"
    DOTFILES="$sandbox/$1/dotfiles" CI=true CHECK="$1" PAGES="$pages" REPORT="$sandbox/$1/report" \
      timeout 90 nvim -V1 --headless -i NONE --cmd "luafile $sandbox/before.lua" \
      -c "luafile $sandbox/compare.lua" 2>&1 </dev/null
  )"
  [[ -f "$sandbox/$1/report" ]] || { fail "the comparison did not finish: $output"; return 1; }
  assert_equals "$(<"$sandbox/$1/report")" "done"
}

test_commands_and_keys_exist() {
  compare_in_neovim typed
}

test_keys_do_what_the_pages_say() {
  compare_in_neovim meanings
}

test_editing_examples_give_the_result_they_show() {
  compare_in_neovim examples
}

test_plugin_page_names_the_plugins_in_use() {
  compare_in_neovim replacements
}

test_structure_page_matches_the_configuration() {
  compare_in_neovim structure
}

test_completion_page_matches_the_configuration() {
  compare_in_neovim completion
}

test_codecompanion_page_matches_the_configuration() {
  compare_in_neovim assistant
}

test_snippets_page_matches_the_snippets() {
  compare_in_neovim snippets
}

test_latex_page_matches_the_configuration() {
  compare_in_neovim latex
}

# --- LaTeX ------------------------------------------------------------------

# Print the first code block of a language on the LaTeX page. Usage: latex_code <language>
latex_code() {
  awk -v start='```'"$1" '$0 == "```" && found { exit } found; $0 == start { found = 1 }' \
    "$GUIDES/vimtex.md"
}

test_shell_escape_examples_turn_it_on() {
  if ! latexmk -v >/dev/null 2>&1; then
    skip "latexmk is not installed"
    return 77
  fi
  local dir="$sandbox/escape" command project
  command="$(latex_code bash | grep '^latexmk ')"
  project="$(latex_code perl)"
  [[ -n "$command" && -n "$project" ]] || { fail "vimtex.md lacks an example"; return 1; }

  mkdir -p "$dir/bin" "$dir/home"
  ln -s "$DOTFILES_DIR/src/language/latexmkrc" "$dir/home/.latexmkrc"
  # Stands in for the engine and records its arguments
  print -r -- $'#!/bin/sh\necho "$@" >engine.args' >"$dir/bin/lualatex"
  chmod +x "$dir/bin/lualatex"

  build() { # <name of a new directory> <file .latexmkrc> <command...>
    mkdir "$dir/$1" && cd "$dir/$1" || return 1
    print -r -- "$2" >.latexmkrc
    print -r -- '\documentclass{article}' >paper.tex
    # It fails, because the stand-in makes no PDF.
    HOME="$dir/home" PATH="$dir/bin:$PATH" "${@:3}" >output 2>&1
    [[ -f engine.args ]] && print -r -- "lualatex got: $(<engine.args)" || cat output
    cd "$DOTFILES_DIR"
  }
  local plain="$(build plain '' latexmk paper.tex)"
  assert_contains "$plain" "lualatex got:" "latexmk should run lualatex"
  assert_not_contains "$plain" "shell-escape" "It should be off by default"
  assert_contains "$(build option '' ${(z)command})" "-shell-escape" "$command"
  assert_contains "$(build project "$project" latexmk paper.tex)" "-shell-escape" "$project"
}

# --- cortex -----------------------------------------------------------------

test_cortex_command_lines_are_valid() {
  local missing output
  export PYTHONDONTWRITEBYTECODE=1 PYTHONPATH="$DOTFILES_DIR/src/cortex"
  # The last line of a traceback names the package
  if ! missing="$(python3 -c 'import cortex.cli' 2>&1)"; then
    skip "python3 lacks a package of src/cortex/setup.py: ${missing##*$'\n'}"
    return 77
  fi

  output="$(
    cd "$sandbox/files" && HOME="$sandbox/files" python3 - "$GUIDES"/$^pages 2>&1 <<'PYTHON'
import re
import shlex
import sys
from pathlib import Path

import click
from cortex.cli import cli
from cortex.config import StateDir

# Parse a command line completely, and then do nothing
for command in (cli, *cli.commands.values()):
    command.callback = None

pages = {path.name: path.read_text() for path in map(Path, sys.argv[1:])}
problems, used = [], set()
for page, text in pages.items():
    found = re.findall(r"`(cortex [^`\n]+)`", text)
    for block in re.findall(r"^```bash\n(.*?)^```", text, re.M | re.S):
        found += re.findall(r"^cortex\b.*", block, re.M)
    found += re.findall(r"\$\((cortex .*?)\)", text)
    for line in found:
        # A placeholder such as <path> stands for some value; "." is also a path that exists
        words = shlex.split(re.sub(r"<[^>]+>", ".", line), comments=True)[1:]
        used.add((page, *words[:1]))
        try:
            cli.main(words, prog_name="cortex", standalone_mode=False)
        except click.ClickException as error:
            problems.append(f"{page}: {line}: {error.format_message()}")

for name in cli.commands:
    if ("cortex.md", name) not in used:
        problems.append(f"cortex.md does not mention cortex {name}")

state = StateDir()
for path in (state.state_file, state.env_file, state.logs_dir, state.pid_file("mlx")):
    if path.name.replace("mlx", "*") not in pages["cortex.md"]:
        problems.append(f"cortex.md does not mention {path.name} in the state directory")
sys.exit("\n".join(problems) or 0)
PYTHON
  )"
  assert_success $? "$output"
}

run_test_functions
run_tests
rc=$?
cleanup_test
exit $rc
