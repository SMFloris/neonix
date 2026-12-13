local M = {}

local function references()
  local file = assert(vim.env.NEONIX_PROFILE, "Start Neovim through Neonix") .. "/manifest-neonix.json"
  return vim.json.decode(table.concat(vim.fn.readfile(file), "\n"))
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

function M.check()
  vim.health.start("Neonix")
  local ok, refs = pcall(references)
  if not ok then
    vim.health.error(tostring(refs))
    return
  end
  local seen, count = {}, 0
  for _, item in ipairs(refs) do
    if not seen[item.path] then
      seen[item.path] = true
      count = count + 1
      if vim.fn.isdirectory(item.path) == 0 then
        vim.health.error(item.ref .. " is missing (" .. item.origin .. ")")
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
