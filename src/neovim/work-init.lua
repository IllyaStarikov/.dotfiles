-- Work initialization helper module
-- This module handles early initialization of work-specific configurations
-- with comprehensive error handling and fallback mechanisms

local M = {}

-- Cache the machine type detection result
local cached_machine_type = nil

-- Return the company of the first pattern in the text of hosts.json that matches a hostname.
-- The file is one flat object of "pattern": "company" strings. It is not decoded as JSON,
-- because a Lua table would lose the order, and check-machine tries the patterns in file order.
-- Globs: * is any characters, ? is exactly one. Everything else is literal, including the
-- "-" and "." that are magic in Lua patterns. A pattern has to match the whole hostname.
local function match_host(hosts, hostname)
  for glob, company in hosts:gmatch('"([^"]+)"%s*:%s*"([^"]+)"') do
    local pattern = vim.pesc(glob):gsub("%%%*", ".*"):gsub("%%%?", ".")
    if hostname:match("^" .. pattern .. "$") then
      return company
    end
  end
  return nil
end

-- Look this machine up in config/hosts.json. The hostname patterns live in the private repo
-- because this one is public. An exported HOSTNAME overrides the system hostname, as it does
-- for the private repo's check-machine.
local function company_from_hosts_file()
  local hosts_file = vim.g.dotfiles .. "/.dotfiles.private/config/hosts.json"
  if vim.fn.filereadable(hosts_file) == 0 then
    return nil
  end
  local hostname = vim.env.HOSTNAME
  if not hostname or hostname == "" then
    hostname = vim.fn.hostname()
  end
  return match_host(table.concat(vim.fn.readfile(hosts_file), "\n"), hostname)
end

-- MACHINE_TYPE is what check-machine told the interactive shell; it may know a fuller hostname
-- than vim.fn.hostname() returns. A Neovim started outside that shell does not have it.
-- Running check-machine here instead would add a process to every startup.
local function company_from_shell()
  local machine_type = vim.env.MACHINE_TYPE
  if machine_type == "" or machine_type == "personal" or machine_type == "unknown" then
    return nil
  end
  return machine_type
end

-- Returns the company this machine belongs to, or "personal". Remembers the answer.
function M.detect_machine_type()
  if not cached_machine_type then
    cached_machine_type = vim.g.work_machine_type
      or company_from_shell()
      or company_from_hosts_file()
      or "personal"
    vim.g.work_machine_type = cached_machine_type
  end
  return cached_machine_type
end

-- Forget the remembered answer and detect the machine again
function M.refresh()
  cached_machine_type = nil
  vim.g.work_machine_type = nil
  return M.detect_machine_type()
end

-- Initialize work environment
function M.init()
  local machine_type = M.detect_machine_type()

  if vim.env.NVIM_DEBUG_WORK then
    vim.notify("Work init: Detected machine type: " .. machine_type, vim.log.levels.INFO)
  end

  -- Skip if personal machine
  if machine_type == "personal" then
    return false
  end

  -- Set work environment flags
  vim.g.work_machine_type = machine_type
  vim.g.work_profile = machine_type
  vim.g.work_lsp_override = true

  return true
end

-- Check if we're in a work environment
function M.is_work_env()
  local machine_type = M.detect_machine_type()
  return machine_type ~= "personal" and machine_type ~= "unknown"
end

-- Get the current work profile
function M.get_profile()
  if M.is_work_env() then
    return {
      type = M.detect_machine_type(),
      active = true,
      lsp_override = vim.g.work_lsp_override,
    }
  end
  return {
    type = "personal",
    active = false,
    lsp_override = false,
  }
end

return M
