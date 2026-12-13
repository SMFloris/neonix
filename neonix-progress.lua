local api = vim.api
local uv = vim.uv or vim.loop
local M = {}

local function read(file)
  local ok, p = pcall(function()
    return vim.json.decode(vim.fn.readfile(file, "", 1)[1])
  end)
  if not ok or type(p) ~= "table" or type(p.pid) ~= "number" or p.pid <= 0
    or type(p.total) ~= "number" or p.total < 1
    or type(p.completed) ~= "number" or p.completed < 0 or p.completed > p.total
    or type(p.name) ~= "string" or type(p.manager) ~= "string" or type(p.size) ~= "number"
  then return end
  return p
end

function M.watch(file, pid)
  local first = read(file)
  if not first or (pid and first.pid ~= pid) or first.state ~= "installing" or not uv.kill(first.pid, 0) then return end

  local win, buf, tick = nil, nil, 0
  local function close()
    if win and api.nvim_win_is_valid(win) then api.nvim_win_close(win, true) end
  end

  local function update()
    if vim.v.exiting ~= vim.NIL or (win and not api.nvim_win_is_valid(win)) then return end
    local p = read(file)
    if not p or p.pid ~= first.pid then return close() end
    local done = p.state == "done"
    local failed = not done and (p.state ~= "installing" or not uv.kill(p.pid, 0))
    local width = math.min(48, vim.o.columns - 6)
    if width < 18 or vim.o.lines < 7 then return close() end

    local opts = {
      relative = "editor", anchor = "SE", row = vim.o.lines - math.max(2, vim.o.cmdheight + 1),
      col = vim.o.columns - 2, width = width, height = 2,
      focusable = false, style = "minimal", border = "rounded", title = " Neonix ",
    }
    if not win then
      buf = api.nvim_create_buf(false, true)
      vim.bo[buf].bufhidden = "wipe"
      win = api.nvim_open_win(buf, false, opts)
      vim.wo[win].wrap = false
    else
      api.nvim_win_set_config(win, opts)
    end

    local name = p.name .. (p.size > 1 and (" +" .. (p.size - 1)) or "")
    local action = p.updating and "Update" or "Install"
    local label = (p.updating and "Updating " or "Installing ") .. p.manager .. " · " .. name
    if done then label = p.updating and "Update complete" or "Installation complete" end
    if failed then label = action .. " failed · " .. p.manager .. " · " .. name end
    if vim.fn.strdisplaywidth(label) > width then label = vim.fn.strcharpart(label, 0, width - 1) .. "…" end
    local count = ("  %d/%d"):format(p.completed, p.total)
    local length = math.max(1, width - #count)
    local filled = math.floor(length * p.completed / p.total)
    local active = not done and not failed and filled < length
    local pulse = active and ({"⠋","⠙","⠹","⠸","⠼","⠴","⠦","⠧","⠇","⠏"})[tick % 10 + 1] or ""
    local bar = ("━"):rep(filled) .. pulse .. ("─"):rep(length - filled - (active and 1 or 0))
    api.nvim_buf_set_lines(buf, 0, -1, false, {label, bar .. count})
    local accent = failed and "DiagnosticError" or done and "DiagnosticOk" or "DiagnosticInfo"
    vim.wo[win].winhighlight = "FloatBorder:" .. accent .. ",FloatTitle:" .. accent
    if failed or done then
      vim.defer_fn(close, failed and 4000 or 800)
    else
      tick = tick + 1
      vim.defer_fn(update, 160)
    end
  end
  vim.schedule(update)
  return true
end

return M
