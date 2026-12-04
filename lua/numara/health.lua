local M = {}

function M.check()
  local health = vim.health
  local cfg = require("numara").config
  local server = require("numara.server")
  health.start("numara.nvim")

  local out = vim.system({ cfg.node, "--version" }, { text = true }):wait()
  local major = tonumber((out.stdout or ""):match("^v(%d+)"))
  if out.code ~= 0 or not major then
    health.error(("`%s` not found"):format(cfg.node), { "Install Node.js 22+ or set `node` in setup()" })
  elseif major < 22 then
    health.error("Node " .. vim.trim(out.stdout) .. " is too old; 22+ is required", {
      "Older Node versions no longer get security fixes, and the sandbox needs 22",
    })
  else
    health.ok("Node " .. vim.trim(out.stdout))
  end

  -- What the server would start with (or is running with).
  local sb = server.sandbox or select(2, server.sandbox_args(cfg))
  if not sb.enabled then
    health.warn("sandbox off (sandbox = false): the server runs with your full user rights")
  else
    if sb.permissions then
      health.ok(("sandbox: Node permission model (%s): reads only the plugin, config and cache folders, writes only the cache, no child processes%s"):format(
        sb.permissions,
        sb.network and "" or ", no network"
      ))
    else
      health.warn("sandbox: this Node has no usable permission model, so the server isn't confined", {
        "Use Node 22+, or set `node` in setup()",
      })
    end
  end

  local root = server.root
  if server.bundled then
    -- scripts/build.mjs writes the engine commit and dependency versions into the bundle's header.
    local head = table.concat(vim.fn.readfile(server.script, "", 6), "\n")
    local commit = head:match("// numara%-core (%x+)")
    local deps = head:match("// dependencies ([^\n]+)")
    health.ok(("bundled server (dist/index.js): Numara engine %s"):format(commit and commit:sub(1, 7) or "?"))
    if deps then
      health.info("bundled dependencies: " .. deps)
    end
    if not vim.uv.fs_stat(root .. "/dist/worker.js") then
      health.error("dist/worker.js is missing", { "Reinstall the plugin, or run `npm run build` in " .. root })
    end
  else
    local commit_file = root .. "/vendor/numara-core/COMMIT"
    if vim.uv.fs_stat(commit_file) then
      health.ok("running from source; Numara engine vendored at " .. (vim.fn.readfile(commit_file)[1] or "?"):sub(1, 7))
    else
      health.error("vendor/numara-core is missing", { "Run scripts/sync-core.sh <commit> in " .. root })
    end

    -- From source, the engine needs exactly the versions Numara pins (package.json, set by sync-core.sh).
    local ok_pkg, pkg = pcall(function()
      return vim.json.decode(table.concat(vim.fn.readfile(root .. "/package.json"), "\n"))
    end)
    local missing, mismatched = {}, {}
    for dep, want in pairs(ok_pkg and pkg.dependencies or {}) do
      local file = root .. "/node_modules/" .. dep .. "/package.json"
      if not vim.uv.fs_stat(file) then
        table.insert(missing, dep)
      else
        local got = vim.json.decode(table.concat(vim.fn.readfile(file), "\n")).version
        if got ~= want then
          table.insert(mismatched, ("%s %s (pinned %s)"):format(dep, got, want))
        end
      end
    end
    if #missing > 0 then
      health.error("server dependencies missing: " .. table.concat(missing, ", "), {
        "Run `npm install` in " .. root,
        "Or run `npm run build` there to use the bundled server",
      })
    elseif #mismatched > 0 then
      health.warn("dependency versions differ from Numara's: " .. table.concat(mismatched, ", "), { "Run `npm install` in " .. root })
    else
      health.ok("server dependencies match Numara's pinned versions")
    end
  end

  if pcall(vim.treesitter.language.inspect, "markdown") then
    health.ok("markdown tree-sitter parser found (fences inside lists and quotes work)")
  else
    health.warn("no markdown tree-sitter parser; using a line scan for ```numara blocks")
  end

  local dir = server.config_dir()
  for _, f in ipairs({ "functions.json", "units.json" }) do
    if vim.uv.fs_stat(dir .. "/" .. f) then
      health.ok("user definitions: " .. dir .. "/" .. f)
    end
  end

  health.info("server " .. (server.running() and "running" or "not started"))
end

return M
