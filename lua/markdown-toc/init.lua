-- markdown-toc.nvim
-- A treesitter-driven right-column TOC sidebar for markdown buffers.
-- The sidebar uses filetype=markdown so render-markdown.nvim styles it.

local M = {}

-- Defaults; override via setup({ ... })
-- Toggle defaults to `gO` so it replaces neovim's built-in popup-style TOC
-- (`gO` from runtime/ftplugin/markdown.lua). Override to `go` or any other
-- key via setup.
M.config = {
  width = 36,
  keymaps = {
    toggle      = "gO",   -- toggle TOC sidebar in source buffer; also closes from inside.
    parent_next = "]h",   -- jump to next parent heading from source buffer.
    parent_prev = "[h",
    sidebar = {
      enter   = "<CR>",          -- jump + close + focus source
      open    = "o",             -- jump + leave sidebar open + focus source
      preview = "<Tab>",         -- jump but stay in sidebar
      close   = { "q", "gO" },   -- close
    },
  },
}

---@param buf integer
---@return { row: integer, level: integer }[]
local function headings(buf)
  local out = {}
  local ok, parser = pcall(vim.treesitter.get_parser, buf, "markdown")
  if not ok or not parser then return out end
  local tree = parser:parse()[1]
  if not tree then return out end
  local query = vim.treesitter.query.parse("markdown", "(atx_heading) @h")
  for _, node in query:iter_captures(tree:root(), buf, 0, -1) do
    local row = node:range()
    local marker = node:child(0)
    local level = nil
    if marker then
      local m = marker:type():match("^atx_h(%d)_marker$")
      if m then level = tonumber(m) end
    end
    if level then table.insert(out, { row = row, level = level }) end
  end
  table.sort(out, function(a, b) return a.row < b.row end)
  return out
end

---@param backward boolean
local function jump_parent(backward)
  local hs = headings(0)
  if #hs == 0 then return end
  local cur = vim.api.nvim_win_get_cursor(0)[1] - 1
  -- Find the heading we're currently under (most recent heading at or before cur).
  local cur_level
  for _, h in ipairs(hs) do
    if h.row <= cur then cur_level = h.level else break end
  end
  -- If no heading above, parent target level is 1.
  local target_level = cur_level and math.max(1, cur_level - 1) or 1
  local target
  if backward then
    for i = #hs, 1, -1 do
      if hs[i].row < cur and hs[i].level <= target_level then
        target = hs[i].row; break
      end
    end
  else
    for _, h in ipairs(hs) do
      if h.row > cur and h.level <= target_level then
        target = h.row; break
      end
    end
  end
  if target then vim.api.nvim_win_set_cursor(0, { target + 1, 0 }) end
end

local function set(keys, fn, buf, desc)
  if type(keys) == "string" then keys = { keys } end
  for _, k in ipairs(keys) do
    vim.keymap.set("n", k, fn, { buffer = buf, desc = desc })
  end
end

local function open(src_buf, src_win)
  local hs = headings(src_buf)
  if #hs == 0 then
    vim.notify("markdown-toc: no headings", vim.log.levels.WARN)
    return
  end

  vim.cmd("botright vnew")
  local toc_win = vim.api.nvim_get_current_win()
  local toc_buf = vim.api.nvim_get_current_buf()
  vim.api.nvim_win_set_width(toc_win, M.config.width)
  vim.b[src_buf].mdtoc_win = toc_win
  -- Flag this buffer so any external markdown FileType autocmd can skip it.
  vim.b[toc_buf].is_mdtoc = true
  vim.bo[toc_buf].buftype = "nofile"
  vim.bo[toc_buf].bufhidden = "wipe"
  vim.bo[toc_buf].swapfile = false
  vim.wo[toc_win].number = false
  vim.wo[toc_win].relativenumber = false
  vim.wo[toc_win].signcolumn = "no"
  vim.wo[toc_win].cursorline = true
  vim.wo[toc_win].winfixwidth = true

  -- Bare heading lines (no indent) so render-markdown matches them.
  local lines = {}
  local src_lines = vim.api.nvim_buf_get_lines(src_buf, 0, -1, false)
  for _, h in ipairs(hs) do
    local raw = src_lines[h.row + 1] or ""
    local text = raw:gsub("^#+%s*", "")
    table.insert(lines, string.rep("#", h.level) .. " " .. text)
  end
  vim.api.nvim_buf_set_lines(toc_buf, 0, -1, false, lines)
  vim.bo[toc_buf].modifiable = false
  -- filetype LAST so render-markdown sees a populated buffer.
  vim.bo[toc_buf].filetype = "markdown"

  local function close_toc()
    if vim.api.nvim_win_is_valid(toc_win) then
      vim.api.nvim_win_close(toc_win, true)
    end
    if vim.api.nvim_buf_is_valid(src_buf) then
      vim.b[src_buf].mdtoc_win = nil
    end
  end

  local function jump_to(opts)
    opts = opts or {}
    local row = vim.api.nvim_win_get_cursor(toc_win)[1]
    local h = hs[row]
    if not h or not vim.api.nvim_win_is_valid(src_win) then return end
    vim.api.nvim_win_set_cursor(src_win, { h.row + 1, 0 })
    vim.api.nvim_win_call(src_win, function() vim.cmd("normal! zz") end)
    if opts.close then close_toc() end
    if not opts.keep_focus then
      vim.api.nvim_set_current_win(src_win)
    end
  end

  local km = M.config.keymaps.sidebar
  set(km.enter,   function() jump_to({ close = true }) end,        toc_buf, "TOC: jump + close")
  set(km.open,    function() jump_to() end,                        toc_buf, "TOC: jump")
  set("<2-LeftMouse>", function() jump_to() end,                   toc_buf, "TOC: jump (mouse)")
  set(km.preview, function() jump_to({ keep_focus = true }) end,   toc_buf, "TOC: preview")
  set(km.close,   close_toc,                                       toc_buf, "TOC: close")
end

function M.toggle()
  local src_buf = vim.api.nvim_get_current_buf()
  local src_win = vim.api.nvim_get_current_win()
  local existing = vim.b[src_buf].mdtoc_win
  if existing and vim.api.nvim_win_is_valid(existing) then
    vim.api.nvim_win_close(existing, true)
    vim.b[src_buf].mdtoc_win = nil
    return
  end
  open(src_buf, src_win)
end

function M.headings_at(buf) return headings(buf or 0) end

function M.setup(user)
  M.config = vim.tbl_deep_extend("force", M.config, user or {})

  vim.api.nvim_create_autocmd("FileType", {
    pattern = "markdown",
    group = vim.api.nvim_create_augroup("markdown_toc", { clear = true }),
    callback = function(ev)
      if vim.b[ev.buf].is_mdtoc then return end
      local km = M.config.keymaps
      vim.keymap.set("n", km.toggle,      M.toggle,                       { buffer = ev.buf, desc = "TOC (right column)" })
      vim.keymap.set("n", km.parent_next, function() jump_parent(false) end, { buffer = ev.buf, desc = "next parent heading" })
      vim.keymap.set("n", km.parent_prev, function() jump_parent(true) end,  { buffer = ev.buf, desc = "prev parent heading" })
    end,
  })
end

return M
