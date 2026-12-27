#!/usr/bin/env zsh
# Test: the key tables in src/neovim/keymaps/ list exactly the mappings that exist
#
# Boots the whole configuration in headless Neovim with a private HOME, opens a buffer of each
# kind that has mappings of its own, and compares the live <leader> mappings with KEYMAPS.md in
# both directions. The installed plugins are only read: Mason is replaced by a stand-in, and
# CI=true keeps lazy.nvim from installing anything.

export TEST_DIR="${TEST_DIR:-$(cd "$(dirname "$0")/../.." && pwd)}"
export DOTFILES_DIR="${DOTFILES_DIR:-$(cd "$TEST_DIR/.." && pwd)}"
export TEST_TMP_DIR="${TEST_TMP_DIR:-$(mktemp -d)}"
source "$TEST_DIR/lib/test_helpers.zsh"

if ! command -v nvim >/dev/null 2>&1; then
  echo "[SKIP] nvim is not installed"
  exit 77
fi
if ! nvim_plugins_synced; then
  echo "[SKIP] the Neovim plugins are not installed"
  exit 77
fi

setup_test

plugin_data="${XDG_DATA_HOME:-$HOME/.local/share}/nvim"
sandbox="${TEST_TMP_DIR:A}/keymaps-doc"
export HOME="$sandbox/home"
export XDG_CONFIG_HOME="$HOME/.config" XDG_DATA_HOME="$HOME/.local/share"
export XDG_STATE_HOME="$HOME/.local/state" XDG_CACHE_HOME="$HOME/.cache"
export CI=true GIT_CONFIG_NOSYSTEM=1
unset NVIM NVIM_APPNAME VIMRUNTIME TMUX KITTY_LISTEN_ON MACHINE_TYPE HOSTNAME
mkdir -p "$XDG_CONFIG_HOME" "$XDG_DATA_HOME/nvim" "$XDG_STATE_HOME/nvim/lazy" "$XDG_CACHE_HOME"
ln -s "$DOTFILES_DIR/src/neovim" "$XDG_CONFIG_HOME/nvim"
# The installed plugins, with a matcher for blink.cmp that belongs to another release. blink.cmp
# would download the right one into its directory, and note in the file "version" that it did.
# lazy.nvim does not take a link for a plugin, so only the entries of each one are links.
zmodload -F zsh/files b:zf_mkdir b:zf_ln
matcher="$XDG_DATA_HOME/nvim/lazy/blink.cmp/target/release"
zf_mkdir -p "$matcher"
touch "$matcher"/libblink_cmp_fuzzy.{dylib,so}
print -n v1.0.0 >"$matcher/version"
for plugin in "$plugin_data"/lazy/*(-/); do
  zf_mkdir -p "$XDG_DATA_HOME/nvim/lazy/${plugin:t}"
  for entry in "$plugin"/*(DN); do
    [[ "$entry" == */blink.cmp/target ]] \
      || zf_ln -s "$entry" "$XDG_DATA_HOME/nvim/lazy/${plugin:t}/${entry:t}"
  done
done
[[ -d "$plugin_data/site" ]] && ln -s "$plugin_data/site" "$XDG_DATA_HOME/nvim/site"
# A fresh time of the last check keeps lazy.nvim from fetching updates.
print "{\"checker\":{\"last_check\":$(date +%s)}}" >"$XDG_STATE_HOME/nvim/lazy/state.json"
# Dotfiles without a private clone, so that no work mapping appears.
mkdir -p "$sandbox/dotfiles" "$sandbox/repo"
ln -s "$DOTFILES_DIR/src" "$sandbox/dotfiles/src"
(
  cd "$sandbox/repo" || exit 1
  touch tracked.lua note.md paper.tex
  git init -q && git add . \
    && git -c user.name=test -c user.email=test@example.invalid commit -qm files
) || fail "could not create the test repository"

cat >"$sandbox/before.lua" <<'LUA'
local function nothing() end
vim.lsp.enable = nothing
-- The byte-code cache puts a file's whole path in one file name, which gets too long here.
vim.loader.enable = nothing
-- For its matcher in Lua, blink.cmp needs neither a download nor a note in its own directory.
package.preload["plugins.completion"] = function()
  local options = dofile(vim.fn.stdpath("config") .. "/plugins/completion.lua")
  options.fuzzy.implementation = "lua"
  return options
end
for name, module in pairs({
  ["mason"] = { setup = nothing },
  ["mason-lspconfig"] = { setup = nothing },
  ["mason-registry"] = {
    refresh = nothing,
    on = nothing,
    sources = { append = nothing },
    get_installed_package_names = function() return {} end,
    has_package = function() return false end,
  },
}) do
  package.preload[name] = function() return module end
end
LUA

# Writes one line per finding to the file $REPORT, and "done" at the end.
cat >"$sandbox/compare.lua" <<'LUA'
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

  -- Documented keys. In a section titled "Name (`<leader>x`)" the keys omit <leader>.
  local documented, prefix, prefixes = {}, nil, {}
  local markdown_table, for_markdown = {}, false
  for line in io.lines(vim.env.KEYMAP_DOCS .. "/KEYMAPS.md") do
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
          documented["<leader>b" .. number] = true
        end
      elseif prefix and vim.startswith(key, prefix) and key ~= prefix then
        documented["<leader>" .. key] = true
      elseif for_markdown then
        local mode = cell:find("(visual)", 1, true) and "x" or cell:find("(i)", 1, true) and "i"
        markdown_table[name_of(mode or "n", key)] = true
      end
    end
    for key in line:gsub("\\|", "|"):gmatch("`(<leader>[^`]+)`") do
      if not title then
        documented[key] = true
      end
    end
  end
  assert(vim.tbl_count(documented) > 100, "KEYMAPS.md could not be read")

  for key in vim.spairs(documented) do
    if not live[key] then
      say("KEYMAPS.md lists", key, "which does not exist")
    end
  end
  for key, desc in vim.spairs(live) do
    if not documented[key] then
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

test_the_key_tables_match_the_live_mappings() {
  export REPORT="$sandbox/report" KEYMAP_DOCS="$DOTFILES_DIR/src/neovim/keymaps"
  local errors
  errors="$(cd "$sandbox/repo" && DOTFILES="$sandbox/dotfiles" timeout 90 \
    nvim --headless -i NONE --cmd "luafile $sandbox/before.lua" \
    -c "luafile $sandbox/compare.lua" 2>&1 </dev/null)"
  [[ -f "$REPORT" ]] || { fail "the comparison did not finish: $errors"; return }
  assert_equals "$(<"$REPORT")" "done" || return
  assert_equals "$(<"$matcher/version")" v1.0.0 "blink.cmp changed the installed plugin"
}

run_test_functions
run_tests
rc=$?
cleanup_test
exit $rc
