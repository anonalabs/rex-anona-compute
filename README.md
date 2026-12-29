# Anona Compute for Rex

Create, open, pause, resume, fork and delete [Anona Compute](https://compute.anonalabs.com) sandboxes from the [Rex](https://www.superlogical.com/rex) command palette.

## Before you install

The plugin runs the `anona-compute` CLI. Install it and sign in:

```sh
npm install -g @anona-labs/anona-compute
anona-compute login
```

## Install

With [rexpkg](https://github.com/bedirhangull/rexpkg), once the plugin is listed in the [community registry](https://rexpluginmarketplace.com):

```sh
rexpkg install anona-compute
```

Options then go in `rexpkg/options.lua`, under `anona-compute`.

Or by hand:

```sh
git clone https://github.com/anonalabs/rex-anona-compute ~/.config/rex/plugins/anona-compute
```

Add this line to `~/.config/rex/init.lua`:

```lua
require("plugins.anona-compute").setup()
```

Then load it:

```sh
rex config reload
```

## Actions

Search for "Anona" in the command palette.

| Action | Name | What it does |
| --- | --- | --- |
| New Anona Sandbox | `anona_new` | Creates a sandbox and opens a shell in it, in a split |
| New Anona Sandbox from Template | `anona_new_from_template` | The same, from a template you pick or type |
| Connect to Anona Sandbox | `anona_connect` | Opens a shell in a sandbox, resuming it first if it is paused |
| Pause Anona Sandbox | `anona_pause` | Pauses a running sandbox, keeping memory and disk |
| Resume Anona Sandbox | `anona_resume` | Resumes a paused sandbox without opening it |
| Fork Anona Sandbox | `anona_fork` | Copies a running sandbox and opens a shell in the copy |
| Delete Anona Sandbox | `anona_delete` | Deletes a sandbox, after asking |

In a sandbox shell, type `Ctrl-]` then `d` to detach. Closing the pane does not delete the sandbox.

Scripts can skip the prompts:

```sh
rex do anona_new template=python
rex do anona_connect sandbox=SANDBOX_ID
rex do anona_delete sandbox=SANDBOX_ID confirm=true
```

## Options

Everything is optional. These are the defaults, apart from `keys`, which binds nothing unless you set it:

```lua
require("plugins.anona-compute").setup{
  bin        = "anona-compute", -- the CLI to run, a name or a path
  template   = nil,             -- template for new sandboxes; nil uses the CLI's default
  timeout    = "1h",            -- lifetime given on create, resume and fork
  auto_pause = true,            -- when it runs out: true pauses a new sandbox, false deletes it
  direction  = "horizontal",    -- "horizontal" opens beside, "vertical" opens below
  keys       = { anona_new = "cmd+shift+a" },
}
```

`auto_pause` applies to sandboxes this plugin creates. The CLI has no such setting for forks.

## Good to know

- **Cost.** New sandboxes and forks are billed to your Anona Compute organization like any other.
- **Remote hosts.** Rex for Mac runs actions on your Mac, but a pane opens on the host of the session you are in. If that is another machine, install the CLI and sign in there too.
- **What it runs.** Only the `anona-compute` CLI, and your login shell once to find its `PATH` if the CLI is not on Rex's own. It does not read your credentials or contact anything itself.
- **Platforms.** Needs a Rex server on macOS or Linux, version 1.0.1 or later.

## Develop

```sh
tests/run.sh                     # or: REX=/path/to/rex tests/run.sh
```

The tests start a throwaway Rex server and use a fake CLI, so they need no Anona account.

## License

[Apache-2.0](LICENSE)
