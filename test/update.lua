-- Test of the update check against metadata files in a temporary directory (file:// URLs):
--   nvim --headless --clean -u NONE -l test/update.lua
-- Needs curl, as `:ZigAnalyzer install` does.
local root = vim.fn.fnamemodify(debug.getinfo(1, 'S').source:sub(2), ':p:h:h')
vim.opt.runtimepath:prepend(root)

local update = require('zig-analyzer.update')

local failures = 0
local function check(cond, what)
  print((cond and 'ok   ' or 'FAIL ') .. what)
  if not cond then failures = failures + 1 end
end

-- Compare as SemVer does, with the `v` prefix and build metadata of the release tags
local versions = {
  { 'v0.2.0', '0.1.2', 1 },
  { '0.1.10', '0.1.9', 1 },
  { '0.1.2', '0.1.2+3.gabc1234', 0 },
  { 'v0.1.2', '0.1.2', 0 },
  { '0.1.2', '0.1.2-dev+d8b0905', 1 },
  { '0.1.2-rc.1', '0.1.2', -1 },
  { '0.1.2-alpha', '0.1.2-alpha.1', -1 },
  { '0.1.2-alpha.2', '0.1.2-alpha.10', -1 },
  { 'nightly', '0.1.2', nil },
}
for _, v in ipairs(versions) do
  check(update.compare(v[1], v[2]) == v[3], ('compare(%s, %s) is %s'):format(v[1], v[2], tostring(v[3])))
end

local dir = vim.fn.tempname()
vim.fn.mkdir(dir, 'p')
local function write(name, text)
  local f, err = io.open(dir .. '/' .. name, 'wb')
  if not f then error(err, 0) end
  f:write(text)
  f:close()
end
write('newer.json', '{"schema":1,"latest":"v9.9.9","versions":[]}\n')
write('equal.json', '{"schema":1,"latest":"v0.1.2","versions":[]}\n')
write('schema.json', '{"schema":2,"latest":"v9.9.9","versions":[]}\n')
write('tag.json', '{"schema":1,"latest":"nightly","versions":[]}\n')
write('invalid.json', 'not json\n')

local seen = {}
local function notify(message) table.insert(seen, message) end

local function run(opts)
  local result
  update.check(opts, function(tag, current, status) result = { tag = tag, current = current, status = status } end)
  vim.wait(5000, function() return result ~= nil end, 50)
  return result
end

local function url(name) return 'file://' .. dir .. '/' .. name end

seen = {}
local r = run({ version = '0.1.2', url = url('newer.json'), force = true, notify = notify })
check(r and r.status == 'newer' and r.tag == 'v9.9.9' and #seen == 1 and seen[1]:find('v9.9.9', 1, true) ~= nil,
  'a newer release is reported')

seen = {}
r = run({ version = '0.1.2', url = url('equal.json'), force = true, notify = notify })
check(r and r.status == 'up to date' and #seen == 0, 'an equal release is not reported')

seen = {}
r = run({ version = '0.1.2', url = url('newer.json'), notify = notify })
check(r and r.status == 'reported' and #seen == 0, 'a tag is reported once')

for _, name in ipairs({ 'schema.json', 'tag.json', 'invalid.json' }) do
  seen = {}
  r = run({ version = '0.1.2', url = url(name), force = true, notify = notify })
  check(r and r.status == 'invalid' and #seen == 0, name .. ' is ignored')
end

seen = {}
r = run({ version = '0.1.2', url = url('missing.json'), force = true, notify = notify })
check(r and r.status == 'no data' and #seen == 0, 'a missing metadata file gives no update')

seen = {}
r = run({ version = '0.1.2', url = url('newer.json'), force = true, notify = notify })
check(r and r.status == 'newer' and #seen == 1, 'a forced check reports again')

-- With no client or running server, the installed release directory supplies the version
local data_home = vim.fn.tempname()
local old_data_home = vim.env.XDG_DATA_HOME
vim.env.XDG_DATA_HOME = data_home
local install = require('zig-analyzer.install')
local install_dir = install.dir()
seen = {}
r = run({ url = url('newer.json'), force = true, notify = notify, notify_no_version = true })
check(r and r.status == 'no version' and #seen == 1 and seen[1] == 'no running server or installed release to check',
  'a check without a client or installed release explains that neither is available')
local exe_name = vim.fn.has('win32') == 1 and 'zig-analyzer.exe' or 'zig-analyzer'
local function install_release(release)
  local exe = vim.fs.joinpath(install_dir, release, exe_name)
  vim.fn.mkdir(vim.fs.dirname(exe), 'p')
  if vim.fn.has('win32') == 1 then
    assert(vim.uv.fs_copyfile(vim.v.progpath, exe))
  else
    vim.fn.writefile({ '#!/bin/sh', 'exit 0' }, exe)
    assert(vim.uv.fs_chmod(exe, 493))
  end
  vim.fn.writefile({ release }, vim.fs.joinpath(install_dir, 'current'))
end
write('installed-stable.json', '{"schema":1,"latest":"v9.9.9","versions":[]}\n')
write('installed-pre.json', '{"schema":1,"latest":"v9.9.8-rc.1","versions":[]}\n')
install_release('zig-analyzer-v9.9.9-aarch64-macos-ReleaseSafe')
seen = {}
r = run({ url = url('installed-stable.json'), force = true, notify = notify })
check(r and r.status == 'up to date' and r.current == 'v9.9.9' and #seen == 0,
  'an installed release gives its tag without the platform suffix')
install_release('zig-analyzer-v9.9.8-rc.1-aarch64-linux-ReleaseFast')
seen = {}
r = run({ url = url('installed-pre.json'), force = true, notify = notify })
check(r and r.status == 'up to date' and r.current == 'v9.9.8-rc.1' and #seen == 0,
  'an installed pre-release keeps its pre-release tag')
seen = {}
r = run({ client = { initialized = false }, url = url('newer.json'), force = true, notify = notify, notify_no_version = true })
check(r and r.status == 'starting' and #seen == 1 and seen[1]:find('starting', 1, true) ~= nil,
  'an initializing client does not fall back to the installed release')
seen = {}
r = run({ client = { initialized = true }, url = url('newer.json'), force = true, notify = notify, notify_no_version = true })
check(r and r.status == 'no version' and #seen == 1 and seen[1] == 'the running server reports no version',
  'a running client without a version does not fall back to the installed release')
vim.env.XDG_DATA_HOME = old_data_home
vim.fn.delete(data_home, 'rf')

vim.fn.delete(dir, 'rf')
print(failures == 0 and 'all checks passed' or (failures .. ' checks failed'))
os.exit(failures == 0 and 0 or 1)
