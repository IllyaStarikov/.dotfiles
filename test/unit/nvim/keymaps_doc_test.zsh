#!/usr/bin/env zsh
# Test: the key tables in src/neovim/keymaps/ list exactly the mappings that exist
#
# Boots the whole configuration in headless Neovim (see test/lib/nvim_full.zsh for its private
# HOME), opens a buffer of each kind that has mappings of its own, and compares the live <leader>
# mappings with KEYMAPS.md in both directions. Some keys exist on macOS only, and their rows say
# so, so the comparison runs once as macOS and once as Linux, on any machine.

source "${0:A:h:h:h}/lib/test_helpers.zsh"
source "$TEST_DIR/lib/nvim_full.zsh"

nvim_full_setup || exit $?
trap nvim_full_cleanup EXIT

export GIT_CONFIG_NOSYSTEM=1
(
  cd "$NVIM_FULL_FILES" || exit 1
  touch tracked.lua note.md paper.tex
  git init -q && git add . \
    && git -c user.name=test -c user.email=test@example.invalid commit -qm files
) || fail "could not create the test repository"

cat >"$NVIM_FULL/before.lua" <<'LUA'
dofile(vim.env.TEST_DIR .. "/lib/nvim_offline.lua").setup()
-- No language server is needed here.
vim.lsp.enable = function() end
-- The configuration sees the system in $KEYMAP_SYSTEM, whatever this machine is.
local has = vim.fn.has
local systems = { mac = "macOS", macunix = "macOS", osx = "macOS", linux = "Linux" }
vim.fn.has = function(feature)
  if systems[feature] then
    return systems[feature] == vim.env.KEYMAP_SYSTEM and 1 or 0
  end
  return has(feature)
end
LUA

# Writes one line per finding to the file $REPORT, and "done" at the end.
cat >"$NVIM_FULL/compare.lua" <<'LUA'
local report = {}
local function say(...)
  table.insert(report, table.concat({ ... }, " "))
end

-- Live mappings: "<leader>xy" -> description
local live = {}
local function collect(maps)
  for _, map in ipairs(maps) do
    local keys = map.lhs:match("^ (.*)$") or map.lhs:match("^<Space>(.*)$")
    -- VimTeX's own keys are in its help.
    local own = not vim.startswith(map.rhs or "", "<Plug>(vimtex-")
    if keys and keys ~= "" and own then
      live["<leader>" .. keys:gsub("^ $", "<leader>"):gsub("<lt>", "<")] = map.desc or map.rhs or ""
    end
  end
end

-- One spelling for a key and its mode: "n <C-S>", "x gs"
local function name_of(mode, key)
  key = vim.api.nvim_replace_termcodes(key:gsub("<leader>", "<Space>"), true, true, true)
  return mode .. " " .. vim.fn.keytrans(key)
end

-- The mappings of a Markdown buffer
local in_markdown = {}

local function compare()
  vim.api.nvim_exec_autocmds("User", { pattern = "VeryLazy" })
  for file, attached in pairs({
    ["tracked.lua"] = "<Space>hs",
    ["note.md"] = "<Space>lmP",
    ["paper.tex"] = "<Space>llc",
  }) do
    vim.cmd("edit " .. file)
    if not vim.wait(10000, function() return vim.fn.maparg(attached, "n") ~= "" end, 10) then
      say(attached, "never appeared in", file)
    end
    for _, mode in ipairs({ "n", "x" }) do
      collect(vim.api.nvim_buf_get_keymap(0, mode))
      collect(vim.api.nvim_get_keymap(mode))
    end
    if file == "note.md" then
      for _, mode in ipairs({ "n", "x", "i" }) do
        for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, mode)) do
          in_markdown[mode .. " " .. vim.fn.keytrans(map.lhsraw)] = map
        end
      end
    end
  end

  -- A key of its own in a buffer hides the same global key there.
  vim.cmd("edit tracked.lua")
  for _, map in ipairs(vim.api.nvim_buf_get_keymap(0, "n")) do
    if vim.startswith(map.lhs, " ") then
      for _, global in ipairs(vim.api.nvim_get_keymap("n")) do
        if global.lhs == map.lhs then
          say("<leader>" .. map.lhs:sub(2), "in a tracked file hides", global.desc or global.lhs)
        end
      end
    end
  end

  -- Documented keys, and whether this system should have them: a line with "(macOS)" or "(Linux)"
  -- is about keys that only that one has. In a section titled "Name (`<leader>x`)" the keys omit
  -- <leader>.
  local system = vim.env.KEYMAP_SYSTEM
  local documented, here, prefix, prefixes = {}, true, nil, {}
  local function document(key)
    documented[key] = documented[key] or here
  end
  local markdown_table, for_markdown = {}, false
  for line in io.lines(vim.env.KEYMAP_DOCS .. "/KEYMAPS.md") do
    local only = line:match("%((macOS)%)") or line:match("%((Linux)%)")
    here = only == nil or only == system
    local title = line:match("^##+ (.*)$")
    if title then
      prefix = title:match("^.-`<leader>(%l+)`")
      for_markdown = vim.startswith(title, "Markdown")
    end
    local group = line:match("^| `(%l)` +|")
    if group and not prefix then
      prefixes[group] = true
    end
    local cell = line:match("^| (`.-) +|") or ""
    for key in cell:gsub("\\|", "|"):gmatch("`([^`]+)`") do
      local first, last = key:match("^b(%d)%-(%d)$")
      if prefix and first then
        for number = first, last do
          document("<leader>b" .. number)
        end
      elseif prefix and vim.startswith(key, prefix) and key ~= prefix then
        document("<leader>" .. key)
      elseif for_markdown then
        local mode = cell:find("(visual)", 1, true) and "x" or cell:find("(i)", 1, true) and "i"
        markdown_table[name_of(mode or "n", key)] = true
      end
    end
    for key in line:gsub("\\|", "|"):gmatch("`(<leader>[^`]+)`") do
      if not title then
        document(key)
      end
    end
  end
  assert(vim.tbl_count(documented) > 100, "KEYMAPS.md could not be read")

  for key, expected in vim.spairs(documented) do
    if expected and not live[key] then
      say("KEYMAPS.md lists", key, "which does not exist")
    elseif live[key] and not expected then
      say("KEYMAPS.md lists", key, "for another system only, but", system, "has it too")
    end
  end
  for key, desc in vim.spairs(live) do
    if documented[key] == nil then
      say("KEYMAPS.md lacks", key, "(" .. desc .. ")")
    end
    local group = key:match("^<leader>(%l)..-$")
    if group and not prefixes[group] then
      say("the prefix table lacks", group)
      prefixes[group] = true
    end
  end

  for key in vim.spairs(markdown_table) do
    if not in_markdown[key] then
      say("KEYMAPS.md lists", key, "for Markdown, which does not exist")
    end
  end
  local styles = 0
  for key, map in vim.spairs(in_markdown) do
    -- The leader keys are compared above.
    if vim.startswith(map.rhs or "", "<Plug>(markdown_") and not key:find("<Space>", 1, true) then
      styles = styles + 1
      if not markdown_table[key] then
        say("KEYMAPS.md lacks", key, "for Markdown", "(" .. (map.desc or map.rhs) .. ")")
      end
    end
  end
  assert(styles > 0, "markdown.nvim mapped no key")

  -- A buffer-local gr that does not wait hides Neovim's own keys that start with it.
  local reference = io.open(vim.env.KEYMAP_DOCS .. "/KEYMAPS.md"):read("*a")
  local hidden = 0
  for _, map in ipairs(vim.api.nvim_get_keymap("n")) do
    if map.lhs:match("^gr.$") then
      hidden = hidden + 1
      if not reference:find("`" .. map.lhs .. "`", 1, true) then
        say("KEYMAPS.md does not say that gr hides", map.lhs)
      end
    end
  end
  assert(hidden > 0, "Neovim maps no key that starts with gr")

  local readme = io.open(vim.env.KEYMAP_DOCS .. "/README.md"):read("*a")
  for key in readme:gmatch("<leader>[^%s`\"']+") do
    local is_prefix = false
    for existing in pairs(live) do
      is_prefix = is_prefix or vim.startswith(existing, key)
    end
    if not is_prefix then
      say("README.md mentions", key, "which does not exist")
    end
  end
end

local ok, err = xpcall(compare, debug.traceback)
say(ok and "done" or err)
vim.fn.writefile(vim.split(table.concat(report, "\n"), "\n"), vim.env.REPORT)
vim.cmd("qall!")
LUA

describe "Keymap documentation"

# Compares the tables with the mappings on one system: macOS or Linux.
compare_on() {
  export KEYMAP_SYSTEM="$1" REPORT="$NVIM_FULL/report"
  export KEYMAP_DOCS="$DOTFILES_DIR/src/neovim/keymaps"
  local errors
  rm -f "$REPORT"
  errors="$(cd "$NVIM_FULL_FILES" && timeout 90 \
    nvim --headless -i NONE --cmd "luafile $NVIM_FULL/before.lua" \
    -c "luafile $NVIM_FULL/compare.lua" 2>&1 </dev/null)"
  [[ -f "$REPORT" ]] || { fail "the comparison did not finish: $errors"; return }
  assert_equals "$(<"$REPORT")" "done"
}

test_the_key_tables_match_the_live_mappings_on_macos() {
  compare_on macOS
}

test_the_key_tables_match_the_live_mappings_on_linux() {
  compare_on Linux
}

run_test_functions
run_tests
