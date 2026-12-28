-- Run by tests/run.sh with `rex do`, against a throwaway Rex server. Panes and
-- processes are real; only the CLI and the person's answers are faked.
local root, log = rex.args.root, rex.args.log
package.path = root .. "/?.lua;" .. package.path
local plugin = require("init")

local function setup(extra)
  local o = { bin = root .. "/tests/fake-cli" }
  for k, v in pairs(extra or {}) do o[k] = v end
  plugin.setup(o)
end
setup()

-- Prompts answer from this queue. An answer may be a function of the prompt.
local answers, asked = {}, {}
rex.ui = {
  pick = function(spec)
    asked[#asked + 1] = spec
    local a = table.remove(answers, 1)
    if type(a) == "function" then a = a(spec) end
    if a == nil then return nil, "cancelled" end
    return a
  end,
}

local function calls(path)
  local out, f = {}, io.open(path or log)
  if f then
    for line in f:lines() do out[#out + 1] = line end
    f:close()
  end
  return out
end

local failed, passed = 0, 0
local function check(name, ok, got)
  if ok then passed = passed + 1 else
    failed = failed + 1
    print("FAIL " .. name .. ": got " .. tostring(got))
  end
end

-- Runs an action; returns its result, its error, and the CLI calls it made.
local function run(name, args, ...)
  io.open(log, "w"):close()
  answers, asked = { ... }, {}
  local r, err = rex.invoke(name, args or {})
  return r, err, calls()
end

local function has(list, text)
  for _, line in ipairs(list) do
    if line:find(text, 1, true) then return true end
  end
  return false
end

local function pane_ran(text)
  for _ = 1, 200 do
    if has(calls(log .. ".panes"), text) then return true end
    rex.sleep(0.05)
  end
  return false
end

local function screen(block_id, text)
  for _ = 1, 100 do
    local s = rex.call("block.method", {
      session_id = rex.session_id, block_id = block_id,
      method = "format", args = {},
    })
    local dump = s and rex.json.encode(s) or ""
    if dump:find(text, 1, true) then return true end
    rex.sleep(0.05)
  end
  return false
end

local r, err, c

-- A new sandbox opens a pane that runs connect, without asking anything.
r, err, c = run("anona_new")
check("new: id", r and r.sandbox_id == "new33333cccc", err)
check("new: flags", c[1] == "--json create --timeout=1h --auto-pause", c[1])
check("new: no prompt", #asked == 0, #asked)
check("new: pane opened", r and r.block_id ~= nil, err)
check("new: pane ran connect", pane_ran("fake-cli connect new33333cccc"), "nothing")

r, err, c = run("anona_new", { template = "--all; rm" })
check("new: template stays one argument", has(c, "--template=--all; rm"), c[1])

setup{ auto_pause = false, timeout = "10m", template = "node", direction = "vertical" }
r, err, c = run("anona_new")
check("options reach the CLI", c[1] == "--json create --timeout=10m --template=node", c[1])
setup()

-- Templates: only ready ones are offered, and a typed name works.
r, err, c = run("anona_new_from_template", {}, "my-env")
check("template: offered", #asked[1].items == 1 and asked[1].items[1].id == "my-env", #asked[1].items)
check("template: used", has(c, "--template=my-env"), table.concat(c, " | "))
r, err, c = run("anona_new_from_template", {}, { text = " python " })
check("template: typed", has(c, "--template=python"), table.concat(c, " | "))
r, err, c = run("anona_new_from_template")
check("template: cancel creates nothing", err == nil and not has(c, "create"), err)

-- Connect resumes a paused sandbox, and only a paused one.
r, err, c = run("anona_connect", {}, "pau22222bbbb")
check("connect: resumes paused", has(c, "resume pau22222bbbb --timeout=1h"), table.concat(c, " | "))
r, err, c = run("anona_connect", {}, "run11111aaaa")
check("connect: leaves running", r and not has(c, "resume"), err)
check("connect: shows name, else template",
  asked[1].items[1].title == "api-box" and asked[1].items[2].title == "python", asked[1].items[1].title)
r, err, c = run("anona_connect")
check("connect: cancel", r == nil and err == nil and #c == 1, err)

r, err, c = run("anona_pause", { sandbox = "run11111aaaa" })
check("pause", r and r.status == "paused", err)
r, err, c = run("anona_pause", { sandbox = "pau22222bbbb" })
check("pause: refuses a paused one", err and not has(c, "pause pau"), err)
r, err = run("anona_resume", {}, "pau22222bbbb")
check("resume", r and r.status == "resumed", err)
r, err, c = run("anona_fork", {}, "run11111aaaa")
check("fork", r and r.sandbox_id == "frk44444dddd", err)

-- Delete never runs without a yes.
r, err, c = run("anona_delete", {}, "run11111aaaa", "keep")
check("delete: keep", not has(c, "delete"), table.concat(c, " | "))
r, err, c = run("anona_delete", {}, "run11111aaaa")
check("delete: cancel", not has(c, "delete"), table.concat(c, " | "))
r, err, c = run("anona_delete", { confirm = true }, "run11111aaaa")
check("delete: confirm alone still asks", #asked == 2 and not has(c, "delete"), #asked)
r, err, c = run("anona_delete", {}, "run11111aaaa", "delete")
check("delete: yes", r and r.status == "killed" and has(c, "delete run11111aaaa"), err)
r, err, c = run("anona_delete", { sandbox = "run11111aaaa", confirm = true })
check("delete: scripted", r and r.status == "killed" and #asked == 0, err)

-- Errors people will meet.
setup{ bin = root .. "/tests/fake-signed-out" }
r, err = run("anona_new")
check("signed out", err and err:find("not signed in", 1, true) and err:find("anona-compute login", 1, true), err)
setup{ bin = "anona-compute-not-installed" }
r, err = run("anona_new")
check("missing CLI", err and err:find("npm install -g", 1, true), err)

-- A failed connection stays on screen.
setup{ bin = root .. "/tests/fake-broken-connect" }
r, err = run("anona_new")
check("failed connect stays readable", r and screen(r.block_id, "exited with status 7"), err)

-- The CLI is only on the PATH the person's shell sets up, as with nvm. The test
-- home's ~/.profile and ~/.zshrc add tests/ to it. Both the action and the pane
-- have to find it.
setup{ bin = "fake-on-path" }
r, err = run("anona_new")
check("shell PATH: action", r and r.sandbox_id == "new33333cccc", err)
check("shell PATH: pane", pane_ran("fake-on-path connect new33333cccc"), "nothing")

check("bad direction", not pcall(plugin.setup, { direction = "left" }), "accepted")
check("bad key name", not pcall(plugin.setup, { keys = { nope = "ctrl+a" } }), "accepted")

print(passed .. " passed, " .. failed .. " failed")
rex.stop(failed == 0 and 0 or 1)
