-- Talks to the Node server (dist/index.js, or server/index.js without a build) over newline-delimited JSON.
local M = {}

local proc, partial = nil, ""
local handlers = {}
local pending, next_id = {}, 0 -- request id → callback

local root = vim.fn.fnamemodify(debug.getinfo(1, "S").source:sub(2), ":h:h:h")
M.root = root
-- The bundled server needs only Node; the sources need `npm install`. NUMARA_SOURCE=1 forces the sources.
M.bundled = vim.env.NUMARA_SOURCE ~= "1" and vim.uv.fs_stat(root .. "/dist/index.js") ~= nil
M.script = root .. (M.bundled and "/dist/index.js" or "/server/index.js")

--- Where functions.json and units.json live.
function M.config_dir()
  return vim.fn.stdpath("config") .. "/numara"
end

--- Exchange-rate cache; the only place the server may write.
function M.cache_dir()
  return vim.fn.stdpath("cache") .. "/numara"
end

local versions = {} -- node command → { major, minor } | false
function M.node_version(node)
  if versions[node] == nil then
    local ok, out = pcall(function()
      return vim.system({ node, "--version" }, { text = true }):wait(5000)
    end)
    local major, minor = (ok and out.code == 0 and out.stdout or ""):match("^v(%d+)%.(%d+)")
    versions[node] = major and { tonumber(major), tonumber(minor) } or false
  end
  return versions[node] or nil
end

--- Node's permission-model flag for this version, or nil before Node 22 (unsupported). The
--- model is `--permission` from 22.13, experimental on 22.0–22.12.
function M.permission_flag(node)
  local v = M.node_version(node)
  if not v then
    return nil
  end
  local major, minor = v[1], v[2]
  if major > 22 or (major == 22 and minor >= 13) then
    return "--permission"
  elseif major == 22 then
    return "--experimental-permission"
  end
end

--- Node flags that confine the server, and what they do (for :checkhealth): Node's permission
--- model, so the server reads only the plugin, config and cache folders, writes only the cache,
--- and can't start programs or load native addons (worker threads are allowed: the engine runs
--- in one). Numara's engine doesn't need more; this limits what an expression could do if it
--- ever got past the engine's sandbox.
--- Code generation from strings (--disallow-code-generation-from-strings) is deliberately not
--- blocked: nerdamer compiles formulas to JavaScript for numerical integration and solving, and
--- without it those fail or, worse, return wrong answers. functions.json bodies need it too.
function M.sandbox_args(opts)
  local args, info = {}, { enabled = opts.sandbox ~= false, permissions = false }
  if info.enabled then
    local cache = M.cache_dir()
    vim.fn.mkdir(cache, "p") -- a folder that doesn't exist yet can't be granted
    local flag = M.permission_flag(opts.node)
    if flag then
      local function real(p)
        return vim.uv.fs_realpath(p) or p
      end
      vim.list_extend(args, { flag, "--disable-warning=SecurityWarning", "--disable-warning=ExperimentalWarning" })
      table.insert(args, "--allow-worker")
      for _, dir in ipairs({ root, M.config_dir(), cache }) do
        table.insert(args, "--allow-fs-read=" .. real(dir))
      end
      table.insert(args, "--allow-fs-write=" .. real(cache))
      info.permissions = flag
      -- Node 25+ also gates the network: allow it only for exchange rates.
      info.network = M.node_version(opts.node)[1] < 25 or not opts.offline
      if M.node_version(opts.node)[1] >= 25 and not opts.offline then
        table.insert(args, "--allow-net")
      end
    end
  end
  return args, info
end

--- How the running server is confined (nil when not running).
M.sandbox = nil

function M.on(type, fn)
  handlers[type] = fn
end

local function reply(msg)
  local cb = msg.id and pending[msg.id]
  if cb then
    pending[msg.id] = nil
    cb(msg)
  end
end

local function dispatch(line)
  if line == "" then
    return
  end
  local ok, msg = pcall(vim.json.decode, line, { luanil = { object = true, array = true } })
  if not ok or type(msg) ~= "table" then
    return
  end
  if msg.id and pending[msg.id] then
    return reply(msg) -- an answer to M.request
  end
  local fn = handlers[msg.type]
  if fn then
    fn(msg)
  end
end

local warned_old_node = false

function M.start(opts)
  if proc then
    return true
  end
  local version = M.node_version(opts.node)
  if version and version[1] < 22 and not warned_old_node then
    warned_old_node = true
    vim.notify(
      ("numara: Node %d is no longer supported (no security fixes, and no sandbox). Use Node 22+."):format(version[1]),
      vim.log.levels.WARN
    )
  end
  local sandbox, info = M.sandbox_args(opts)
  local cmd = { opts.node }
  vim.list_extend(cmd, sandbox)
  vim.list_extend(cmd, { M.script, "--config", M.config_dir(), "--cache", M.cache_dir() })
  if opts.offline then
    table.insert(cmd, "--offline")
  end
  local ok, p = pcall(vim.system, cmd, {
    stdin = true,
    stdout = function(_, data)
      if not data then
        return
      end
      partial = partial .. data
      local lines = vim.split(partial, "\n", { plain = true })
      partial = table.remove(lines)
      vim.schedule(function()
        for _, l in ipairs(lines) do
          dispatch(l)
        end
      end)
    end,
    stderr = function(_, data)
      if data and data:match("%S") then
        vim.schedule(function()
          vim.notify("numara: " .. vim.trim(data), vim.log.levels.WARN)
        end)
      end
    end,
  }, function(out)
    proc, partial, M.sandbox = nil, "", nil
    vim.schedule(function()
      for id, cb in pairs(pending) do
        pending[id] = nil
        cb(nil)
      end
    end)
    if out.code ~= 0 and out.signal ~= 15 then
      vim.schedule(function()
        vim.notify(("numara: server exited (%d). Run :checkhealth numara"):format(out.code), vim.log.levels.ERROR)
      end)
    end
  end)
  if not ok then
    vim.notify("numara: could not start " .. opts.node .. ": " .. tostring(p), vim.log.levels.ERROR)
    return false
  end
  proc, M.sandbox = p, info
  M.send({ type = "settings", settings = next(opts.settings or {}) and opts.settings or vim.empty_dict() })
  return true
end

function M.send(msg)
  if proc then
    proc:write(vim.json.encode(msg) .. "\n")
  end
end

--- Send msg with an id; cb(reply) runs when the server answers with that id.
function M.request(msg, cb)
  if not proc then
    return cb(nil)
  end
  next_id = next_id + 1
  msg.id = next_id
  pending[next_id] = cb
  M.send(msg)
  return next_id
end

function M.cancel_request(id)
  pending[id] = nil
end

function M.running()
  return proc ~= nil
end

function M.stop()
  if proc then
    proc:write(nil) -- close stdin; the server exits on EOF
    proc, M.sandbox = nil, nil
  end
end

return M
