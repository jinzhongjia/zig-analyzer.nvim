local M = {}

local function version(cmd)
  local ok, result = pcall(function() return vim.system(cmd, { text = true }):wait(5000) end)
  if not ok or result.code ~= 0 then return nil end
  return vim.trim(result.stdout)
end

local function local_time(at_ms) return os.date('%Y-%m-%d %H:%M:%S', math.floor(at_ms / 1000)) end

local function present(v) return v ~= nil and v ~= vim.NIL and v ~= '' end

--- What the running server says about its state (`zig-analyzer/health`): zig, the projects, the
--- problems that hold now, and the recent warnings. `client` is each running server.
local function server_health(client)
  local label = ('server %d'):format(client.id)
  local h, reason = require('zig-analyzer').health_sync(client)
  if not h then
    vim.health.warn(('%s: health is not available: %s'):format(label, reason))
    return
  end
  local report = h.level == 'ok' and vim.health.ok or h.level == 'error' and vim.health.error or vim.health.warn
  if h.level == 'loading' then report = vim.health.info end
  report(('%s (%s): %s'):format(label, h.level, h.summary))
  local zig = h.zig
  if present(zig.version) then
    local line = ('zig %s%s'):format(zig.version, present(zig.path) and (' (' .. zig.path .. ')') or '')
    if zig.supported == false then
      vim.health.error(line .. ' is not supported by the server')
    elseif zig.matches_build == false then
      vim.health.info(line .. ' differs from the version the server was built with')
    else
      vim.health.ok(line)
    end
  elseif h.level == 'loading' then
    vim.health.info('zig has not been run yet: the server is still starting')
  else
    vim.health.error(('zig could not be run%s'):format(present(zig.error) and (': ' .. zig.error) or ''))
  end
  for _, p in ipairs(h.projects) do
    local line = ('project %s: %s%s'):format(vim.fn.fnamemodify(p.root, ':~'), p.state, present(p.reason) and (': ' .. p.reason) or '')
    if p.state == 'failed' then
      vim.health.error(line)
    elseif p.state == 'loaded' or p.state == 'building' then
      vim.health.ok(line)
    else
      vim.health.info(line)
    end
  end
  for _, p in ipairs(h.problems) do
    local report_problem = p.severity == 'error' and vim.health.error or vim.health.warn
    report_problem(('problem (%s): %s'):format(p.source, p.message))
  end
  if #h.warnings > 0 then
    vim.health.info('recent warnings (oldest first):')
    for _, w in ipairs(h.warnings) do
      vim.health.info(('  %s (%s): %s'):format(local_time(w.at_ms), w.source, w.message))
    end
  end
  vim.health.info('`:ZigAnalyzer report` copies this information for an issue')
end

function M.check()
  vim.health.start('zig-analyzer')
  if vim.fn.has('nvim-0.12') == 0 then vim.health.error('Neovim 0.12 or later is required') end

  local config = vim.lsp.config.zig_analyzer or {}
  local install = require('zig-analyzer.install')
  local cmd = type(config.cmd) == 'table' and config.cmd[1] or nil
  if config.cmd == install.cmd then
    local exe, source = install.command()
    if exe then
      vim.health.ok(('server (%s): %s (%s)'):format(source, vim.fn.exepath(exe), version({ exe, '--version' }) or 'unknown version'))
    else
      vim.health.error('zig-analyzer is not installed', { 'Run `:ZigAnalyzer install`, or set `cmd` in setup()' })
    end
  elseif not cmd then
    vim.health.info('`cmd` is a function; the server executable is not checked')
  elseif vim.fn.executable(cmd) == 1 then
    vim.health.ok(('server (`cmd`): %s (%s)'):format(vim.fn.exepath(cmd), version({ cmd, '--version' }) or 'unknown version'))
  else
    vim.health.error(('`%s` (`cmd`) is not executable'):format(cmd), { 'Fix `cmd` in setup(), or remove it and run `:ZigAnalyzer install`' })
  end

  local settings = (config.settings or {})['zig-analyzer'] or {}
  local zig = (settings.zig or {}).path or 'zig'
  if vim.fn.executable(zig) == 1 then
    local v = version({ zig, 'version' }) or 'unknown'
    if v:match('^0%.17%.[01]') then
      vim.health.ok(('zig: %s (%s)'):format(vim.fn.exepath(zig), v))
    else
      vim.health.warn(('zig %s: projects with build.zig need Zig 0.17.0 or 0.17.1'):format(v))
    end
  else
    vim.health.warn(('`%s` is not executable: projects with build.zig are not loaded'):format(zig))
  end

  local enabled = vim.lsp.is_enabled and vim.lsp.is_enabled('zig_analyzer')
  if enabled then
    vim.health.ok('zig_analyzer is enabled')
  else
    vim.health.warn('zig_analyzer is not enabled', { "Call require('zig-analyzer').setup()" })
  end

  vim.health.start('zig-analyzer: running server')
  local clients = vim.lsp.get_clients({ name = 'zig_analyzer' })
  if #clients == 0 then
    vim.health.info('no server is running; open a Zig file to start it, then run :checkhealth zig-analyzer again')
  end
  for _, client in ipairs(clients) do server_health(client) end
end

return M
