local M = {}

local function references()
  local file = assert(vim.env.NEONIX_PROFILE, "Start Neovim through Neonix") .. "/manifest-neonix.json"
  local refs = vim.json.decode(table.concat(vim.fn.readfile(file), "\n"))
  local status
  for _, item in ipairs(refs) do
    if item.disabled then
      item.version = "disabled"
    elseif item.manager then
      if not status then
        local output = vim.fn.system({ vim.env.NEONIX_PROFILE .. "/neonix-tools", "--status" })
        if vim.v.shell_error ~= 0 then error(output) end
        status = vim.json.decode(output)
      end
      local entry = status[item.manager .. "." .. item.name]
      item.version = type(entry.actual) == "string" and entry.actual or "missing"
      if not entry.satisfied then
        item.problem = "expected " .. (type(entry.version) == "string" and entry.version or "installed")
          .. ", found " .. item.version
      end
    end
  end
  return refs
end

function M.list(query)
  local result = {}
  for _, item in ipairs(references()) do
    if not query or item.ref:find(query, 1, true) or item.path:find(query, 1, true) then
      table.insert(result, ("%s  %s  (%s)"):format(item.ref, type(item.version) == "string" and item.version or "", item.origin))
    end
  end
  return #result > 0 and table.concat(result, "\n") or "No matching Neonix packages"
end

local running

function M.update()
  local function notify(message, level)
    vim.notify(message, level or vim.log.levels.INFO, { title = "Neonix" })
  end
  if running then return notify("An update is already running") end
  local exe = vim.env.NEONIX_PROFILE .. "/neonix-tools"
  if vim.fn.executable(exe) == 0 then return notify("No enabled third-party packages declared") end

  local ok, job = pcall(vim.system, { exe, "--update" }, { text = true }, vim.schedule_wrap(function(result)
    running = nil
    if result.code == 75 then return notify("Another Neonix install or update is running") end
    local message = vim.trim(result.stdout or "")
    if result.code ~= 0 then
      if message == "" then message = "Update failed" end
      local detail = vim.trim(result.stderr or ""):sub(-800)
      return notify(message .. (detail ~= "" and ("\n" .. detail) or ""), vim.log.levels.ERROR)
    end
    notify(message)
  end))
  if not ok then return notify(tostring(job), vim.log.levels.ERROR) end
  running = job
  if #vim.api.nvim_list_uis() == 0 then return end

  local progress = require("neonix.progress")
  local file = vim.env.NEONIX_STATE .. "/install-progress.json"
  local function attach()
    if running == job and not progress.watch(file, job.pid) then vim.defer_fn(attach, 120) end
  end
  vim.defer_fn(attach, 80)
end

function M.check()
  vim.health.start("Neonix")
  local ok, refs = pcall(references)
  if not ok then
    vim.health.error(tostring(refs))
    return
  end
  local seen, count = {}, 0
  for _, item in ipairs(refs) do
    if item.problem then
      vim.health.error(item.ref .. " (" .. item.origin .. ") " .. item.problem)
    end
    local key = item.manager and (item.manager .. "." .. item.name) or item.path
    if not seen[key] then
      seen[key] = true
      if item.disabled then
        vim.health.warn(item.manager .. " is disabled. Skipped " .. item.ref .. " (" .. item.origin .. ")")
      else
        count = count + 1
        if item.manager and not item.problem then
          vim.health.ok(key .. "@" .. item.version)
        elseif not item.manager and vim.fn.isdirectory(item.path) == 0 then
          vim.health.error(item.ref .. " is missing (" .. item.origin .. ")")
        end
      end
    end
  end
  vim.health.info(("%d packages in %s"):format(count, vim.env.NEONIX_PROFILE))
  for _, exe in ipairs(vim.fn.glob(vim.env.NEONIX_PROFILE .. "/bin/*", false, true)) do
    local name = vim.fn.fnamemodify(exe, ":t")
    local found = vim.fn.exepath(name)
    if found == "" then
      vim.health.error(name .. " is missing")
    elseif vim.fn.resolve(found) ~= vim.fn.resolve(exe) then
      vim.health.warn(name .. " is shadowed by " .. found)
    else
      vim.health.ok(name)
    end
  end
end

return M
