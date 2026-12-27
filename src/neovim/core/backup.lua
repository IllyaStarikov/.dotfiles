-- Backup, swap, and undo settings

local opt = vim.opt
local fn = vim.fn

-- Backup settings
-- 'writebackup' stays on (the default): the copy only exists while a file is being written,
-- and without a swap file it is all that survives a write that fails halfway.
opt.swapfile = false -- Default: true (disable to avoid clutter)

-- Persistent undo
opt.undofile = true -- Default: false (enable persistent undo)
opt.undolevels = 50000 -- Default: 1000 (more undo history)
opt.undoreload = 50000 -- Default: 10000 (reload more lines)
local undo_dir = fn.stdpath("data") .. "/undo"
fn.mkdir(undo_dir, "p", tonumber("700", 8)) -- does nothing when it is already there
opt.undodir = undo_dir

-- An undo file keeps every earlier version of the text, so a key that has been replaced would
-- stay readable in it. Files that usually hold secrets get undo for the session only.
-- BufWritePre is for a buffer that gets such a name later, from :saveas or its first :write.
vim.api.nvim_create_autocmd({ "BufReadPre", "BufNewFile", "BufWritePre" }, {
  group = vim.api.nvim_create_augroup("no_undo_file_for_secrets", { clear = true }),
  pattern = {
    ".env",
    ".env.*",
    "*.env",
    "*.key",
    "*.pem",
    ".netrc",
    "*/.aws/*",
    "*/.gnupg/*",
    "*/.ssh/*",
    "/dev/shm/*", -- where password managers put the entry that is being edited
  },
  callback = function(args)
    -- `:write other.pem` writes a copy, and this buffer keeps its own name. That name has the
    -- links of its directory resolved, and the name in the event is as it was typed.
    local own_name = vim.fn.resolve(vim.api.nvim_buf_get_name(args.buf))
    if args.event == "BufWritePre" and vim.fn.resolve(args.match) ~= own_name then
      return
    end
    vim.bo[args.buf].undofile = false
  end,
  desc = "Keep the text of secret files out of the undo directory",
})
