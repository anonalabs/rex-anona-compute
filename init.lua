-- Anona Compute for Rex
-- Create, open, pause, resume, fork and delete Anona Compute sandboxes from
-- the command palette. Every action runs the anona-compute CLI, which holds
-- the sign-in; this plugin never reads a credential.
--
--   require("plugins.anona-compute").setup()
--
-- Options (all optional):
--   bin         the CLI to run                              "anona-compute"
--   template    template for new sandboxes                  the CLI's default
--   timeout     lifetime given on create, resume and fork   "1h"
--   auto_pause  pause, not delete, new sandboxes at timeout true
--   direction   "horizontal" (beside) or "vertical" (below) "horizontal"
--   keys        action name -> key, such as { anona_new = "cmd+shift+a" }

local M = {}

local SHELL = "com.superlogical.terminal.shell"

-- An action has 30 seconds in all. Stop a stuck command before that, so the
-- person reads our message and not a generic one.
local CLI_TIMEOUT = 20

-- Runs the CLI in a pane. The pane may be on another host than this file, so it
-- looks up its own shell's PATH when the CLI is not on the one it was given
-- (nvm, for one, sets PATH in ~/.zshrc). A pane closes with its program, which
-- would hide why a connection failed, so wait for Enter after a non-zero exit.
local PANE_SCRIPT = [[
if ! command -v "$1" >/dev/null 2>&1; then
  p=$("${SHELL:-/bin/sh}" -lic 'printf "\nANONA_PATH=%s\n" "$PATH"' </dev/null 2>/dev/null |
    sed -n 's/^ANONA_PATH=//p')
  if [ -n "$p" ]; then PATH=$p; export PATH; fi
fi
"$@"
code=$?
if [ "$code" -ne 0 ]; then
  printf '\n[anona-compute exited with status %s. Press Enter to close.]' "$code"
  read -r _
fi
exit "$code"]]

local opts

local function fail(message)
  error(message, 0)
end

local function trim(s)
  return (s or ""):gsub("^%s+", ""):gsub("%s+$", "")
end

----------------------------------------------------------------------------
-- Running the CLI

local shell_path

-- An app opened from the Dock does not have the PATH your shell sets up, so
-- ask the shell for it. fish also joins a quoted "$PATH" with colons.
local function find_shell_path()
  if shell_path then return shell_path end
  local r = rex.exec(
    { os.getenv("SHELL") or "/bin/sh", "-lic", [[printf '\nANONA_PATH=%s\n' "$PATH"]] },
    { timeout = 5 })
  shell_path = r and r.stdout:match("ANONA_PATH=([^\r\n]+)")
  return shell_path
end

-- Lines of JSON, or one JSON array, as a list of tables.
local function decode(text)
  local items = {}
  for line in text:gmatch("[^\r\n]+") do
    local value = rex.json.decode(line)
    if type(value) == "table" then
      if #value > 0 then
        for _, item in ipairs(value) do items[#items + 1] = item end
      elseif next(value) ~= nil then
        items[#items + 1] = value
      end
    end
  end
  return items
end

local function error_text(r)
  for _, stream in ipairs{ r.stderr, r.stdout } do
    for _, item in ipairs(decode(stream)) do
      if type(item.error) == "table" and item.error.message then
        return item.error.message
      end
    end
  end
  local text = trim(r.stderr)
  return text ~= "" and text or ("exit status " .. tostring(r.code))
end

local function cli(...)
  local argv = { opts.bin, "--json", ... }
  local env = shell_path and { PATH = shell_path } or nil
  local r, err = rex.exec(argv, { timeout = CLI_TIMEOUT, env = env })

  -- Not found, or its "#!/usr/bin/env node" was not. Either way the command
  -- never started, so running it again cannot create a second sandbox.
  if (r == nil or r.code == 127) and not shell_path and find_shell_path() then
    r, err = rex.exec(argv, { timeout = CLI_TIMEOUT, env = { PATH = shell_path } })
  end

  if r == nil or r.code == 127 then
    fail("Could not run " .. opts.bin .. ": " .. (err or error_text(r))
      .. ". Install it with: npm install -g @anona-labs/anona-compute")
  end
  if r.timed_out then
    fail("anona-compute " .. (...) .. " took longer than " .. CLI_TIMEOUT
      .. " seconds and was stopped. It may still have taken effect.")
  end
  if not r.ok then
    local text = error_text(r)
    if r.code == 3 then text = text .. " (run: anona-compute login)" end
    fail(text)
  end
  return decode(r.stdout)
end

----------------------------------------------------------------------------
-- Asking

-- The answer, or nil when the person closed the prompt.
local function pick(spec)
  local answer, why, detail = rex.ui.pick(spec)
  if answer == nil and why ~= "cancelled" and why ~= "timeout" then
    fail("Could not ask: " .. (detail or tostring(why)))
  end
  return answer
end

local function sandbox_name(s)
  for _, name in ipairs{ s.name or "", s.alias or "", s.template_id or "" } do
    if name ~= "" then return name end
  end
  return "sandbox"
end

-- The sandbox named by args.sandbox, or the one the person picks.
local function choose(args, title, state)
  local list = cli("list", "--state", state)

  if args.sandbox then
    for _, s in ipairs(list) do
      if s.sandbox_id == args.sandbox then return s end
    end
    fail("No " .. (state == "all" and "" or state .. " ") .. "sandbox " .. args.sandbox)
  end

  if #list == 0 then
    fail("No " .. (state == "all" and "" or state .. " ") .. "sandboxes")
  end

  local items, by_id = {}, {}
  for _, s in ipairs(list) do
    by_id[s.sandbox_id] = s
    items[#items + 1] = {
      id = s.sandbox_id,
      title = sandbox_name(s),
      subtitle = s.sandbox_id,
      detail = s.state,
      icon = "server",
    }
  end
  local id = pick{ title = title, placeholder = "Filter sandboxes", items = items }
  return id and by_id[id]
end

----------------------------------------------------------------------------
-- Panes

local function open(ctx, id, label)
  local layout = rex.layout.block{
    flavor = SHELL,
    options = {
      command = { "/bin/sh", "-c", PANE_SCRIPT, "anona", opts.bin, "connect", id },
    },
  }

  local result, err
  if ctx.block_id then
    result, err = rex.session.new_split{
      anchor_id = ctx.block_id,
      direction = opts.direction,
      side = "after",
      layout = layout,
      focus = true,
    }
  else
    result, err = rex.session.new_window{ layout = layout }
  end
  if err ~= nil then
    fail("Sandbox " .. id .. " is running, but its pane did not open: " .. tostring(err))
  end

  local block_id = result.block_ids and result.block_ids[1]
  if block_id then
    rex.session.set_block_label{ block_id = block_id, label = label .. " " .. id:sub(1, 8) }
  end
  return { sandbox_id = id, block_id = block_id }
end

local function create(ctx, template)
  local argv = { "create", "--timeout=" .. opts.timeout }
  if opts.auto_pause then argv[#argv + 1] = "--auto-pause" end
  if template then argv[#argv + 1] = "--template=" .. template end

  local s = cli(unpack(argv))[1]
  if not (s and s.sandbox_id) then fail("anona-compute create returned no sandbox ID") end
  return open(ctx, s.sandbox_id, template or sandbox_name(s))
end

----------------------------------------------------------------------------
-- Actions

local ACTIONS = {
  {
    name = "anona_new",
    title = "New Anona Sandbox",
    description = "Create a sandbox and open a shell in it.",
    args = { template = "string?" },
    run = function(ctx, args)
      return create(ctx, args.template or opts.template)
    end,
  },
  {
    name = "anona_new_from_template",
    title = "New Anona Sandbox from Template",
    description = "Pick a template, create a sandbox and open a shell in it.",
    run = function(ctx)
      local items, seen = {}, {}
      for _, t in ipairs(cli("template", "list")) do
        local name = t.name or (t.names and t.names[1]) or t.template_id
        if name and not seen[name] and (t.status == nil or t.status == "ready") then
          seen[name] = true
          items[#items + 1] = { id = name, subtitle = t.description, icon = "package" }
        end
      end
      if #items == 0 then items[1] = { id = "base", icon = "package" } end

      -- Built-in templates may be missing from the list, so take a typed name.
      local answer = pick{
        title = "New sandbox from template",
        placeholder = "Pick a template or type its name",
        items = items,
        allow_other = true,
      }
      if type(answer) == "table" then answer = trim(answer.text) end
      if answer == nil or answer == "" then return end
      return create(ctx, answer)
    end,
  },
  {
    name = "anona_connect",
    title = "Connect to Anona Sandbox",
    description = "Open a shell in a sandbox. Resumes it first when it is paused.",
    args = { sandbox = "string?" },
    run = function(ctx, args)
      local s = choose(args, "Connect to sandbox", "all")
      if not s then return end
      if s.state == "paused" then
        cli("resume", s.sandbox_id, "--timeout=" .. opts.timeout)
      end
      return open(ctx, s.sandbox_id, sandbox_name(s))
    end,
  },
  {
    name = "anona_pause",
    title = "Pause Anona Sandbox",
    description = "Pause a running sandbox. Its memory and disk are kept.",
    args = { sandbox = "string?" },
    run = function(_, args)
      local s = choose(args, "Pause sandbox", "running")
      if not s then return end
      return cli("pause", s.sandbox_id)[1]
    end,
  },
  {
    name = "anona_resume",
    title = "Resume Anona Sandbox",
    description = "Resume a paused sandbox without opening it.",
    args = { sandbox = "string?" },
    run = function(_, args)
      local s = choose(args, "Resume sandbox", "paused")
      if not s then return end
      return cli("resume", s.sandbox_id, "--timeout=" .. opts.timeout)[1]
    end,
  },
  {
    name = "anona_fork",
    title = "Fork Anona Sandbox",
    description = "Copy a running sandbox, memory included, and open a shell in the copy.",
    args = { sandbox = "string?" },
    run = function(ctx, args)
      local s = choose(args, "Fork sandbox", "running")
      if not s then return end
      local copy = cli("fork", s.sandbox_id, "--timeout=" .. opts.timeout)[1]
      if not (copy and copy.sandbox_id) then fail("anona-compute fork returned no sandbox ID") end
      return open(ctx, copy.sandbox_id, sandbox_name(s) .. " fork")
    end,
  },
  {
    name = "anona_delete",
    title = "Delete Anona Sandbox",
    description = "Delete a sandbox and everything in it. Asks first.",
    args = { sandbox = "string?", confirm = "boolean?" },
    run = function(_, args)
      local s = choose(args, "Delete sandbox", "all")
      if not s then return end
      -- confirm only counts beside an explicit ID, for scripts.
      if not (args.sandbox and args.confirm) then
        local answer = pick{
          title = "Delete " .. sandbox_name(s) .. " (" .. s.sandbox_id .. ")? This cannot be undone.",
          items = {
            { id = "keep", title = "Keep it" },
            { id = "delete", title = "Delete sandbox", subtitle = s.sandbox_id },
          },
        }
        if answer ~= "delete" then return end
      end
      return cli("delete", s.sandbox_id)[1]
    end,
  },
}

function M.setup(user)
  user = user or {}
  opts = {
    bin = user.bin or "anona-compute",
    template = user.template,
    timeout = user.timeout or "1h",
    auto_pause = user.auto_pause ~= false,
    direction = user.direction or "horizontal",
  }
  if opts.direction ~= "horizontal" and opts.direction ~= "vertical" then
    fail('anona-compute: direction must be "horizontal" or "vertical"')
  end

  local known = {}
  for _, action in ipairs(ACTIONS) do
    known[action.name] = true
    action.category = "Anona Compute"
    action.keywords = "anona compute sandbox vm"
    rex.action(action)
  end

  for name, key in pairs(user.keys or {}) do
    if not known[name] then fail("anona-compute: no action named " .. tostring(name)) end
    rex.bind(key, name)
  end
end

return M
