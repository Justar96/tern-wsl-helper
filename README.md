# tern-wsl-helper

WSL and native PowerShell tabs in Tern, plus connection diagnostics. Written in Luau.
Windows only: on other systems its shell commands are unavailable and new tabs are
left to Tern.

```sh
tern plugin install github.com/Justar96/tern-wsl-helper
# or, to edit a local checkout in place
tern plugin link <path-to-checkout>
tern plugin list        # should show: wsl-helper … ready
```

## What it does

- **New tab chooser.** On the local host, `+` and `Ctrl+Shift+T` ask which shell to
  open: your WSL distribution or PowerShell. Escape opens nothing. Remote hosts keep
  Tern's normal new tab.
- **Native PowerShell.** PowerShell is not nested inside WSL. The window half opens a
  local tab whose command is a marker string; the host half's `spawn` hook sees that
  marker and swaps the program for `powershell.exe -NoLogo` (or `pwsh.exe`, see
  Settings) in your Windows home. No other spawn is touched, and a spawn the hook
  cannot rewrite is left as it was.
- **Shell label.** Labels `WSL / <distro>` and `Windows / PowerShell` panes, and shows a
  remote host's connection state and Tern-reported RTT. Click it for diagnostics, the
  shell chooser or connection health. It comes two ways: as the widget
  **Shell and host** (`wsl-helper/shell`; place it from palette › **Edit widgets…**),
  and as a segment in Tern's **Plugin segments** widget. Place one of the two, or the
  label shows twice.
- **Diagnostics on demand.** Runs a short script in WSL (user, shell, tools, the ssh
  config of your SSH host, a LAN ping) and shows a searchable report; ↵ copies a row
  or the whole report. It never reads private SSH keys.
- **Centered menus.** The chooser, the settings and the reports open centered over the
  window, like the command palette, whichever pane has the focus.

## Palette

| Command | Action |
|---|---|
| New tab: Choose WSL or Windows PowerShell | `plugin.wsl-helper.choose` |
| Windows: Open PowerShell tab | `plugin.wsl-helper.powershell` |
| WSL: Open *distro* home | `plugin.wsl-helper.home` |
| WSL: SSH to *host* | `plugin.wsl-helper.omarchy` |
| WSL: Show Tern connection health | `plugin.wsl-helper.hosts` |
| WSL: Diagnose *distro* and *host* | `plugin.wsl-helper.diagnose` |
| WSL Helper: Settings… | `plugin.wsl-helper.settings` |

The titles follow your settings (*distro*, *host*); the action names never change.
Bind any of them in `settings.json` `keybinds`, e.g.
`"ctrl+shift+p": "plugin.wsl-helper.powershell"`.

## Settings

Run **WSL Helper: Settings…**. Pick a row to change it; an empty answer puts the
default back. A value that does not look like what the row asks for is refused, and
the old one stays.

| Setting | Default | |
|---|---|---|
| WSL distribution | `Ubuntu` | as `wsl.exe --list` names it |
| Linux user | `jtar-wsl` | the user WSL tabs and diagnostics run as |
| Linux home directory | `/home/<user>` | where WSL tabs start |
| PowerShell start directory | `%USERPROFILE%` | |
| Prefer PowerShell 7 | off | open `pwsh.exe` when it is installed |
| SSH host | `omarchy` | an alias from `~/.ssh/config` inside WSL, or `user@host` |
| LAN address | `192.168.2.20` | the address diagnostics ping |

**Detect from WSL** asks your default distribution for its name, user and home and
saves them. **Reset to defaults** forgets every change.

Settings are kept outside the package, so an update or reinstall keeps them. A change
takes effect at once, without a reload; other open windows pick it up when they
next get the focus.

## What it runs and writes

- `wsl.exe`, for WSL tabs, for diagnostics and for **Detect from WSL**. Diagnostics run
  `ssh -G` (prints configuration, connects to nothing) and `ping` inside WSL, only when
  you ask.
- `powershell.exe` or `pwsh.exe`, for PowerShell tabs.
- `ssh <host>` in a local WSL tab, for **WSL: SSH to …**.
- One file: `%LOCALAPPDATA%\tern\plugin-data\wsl-helper\kv.json`, your settings.

Programs are started with argument lists, never through a shell line built from
settings. Nothing runs in the background: the only repeating timer refreshes the label while
a remote host is shown.

## Files

- `plugin.toml`: the manifest.
- `common.luau`: settings and helpers shared by both halves.
- `host.luau`: the host half, the `spawn` hook that launches native PowerShell.
- `window.luau`: the window half, with commands, the `new_tab` override, the label,
  settings and diagnostics.
- `wsl-helper.css`: centers the plugin's menus. Tern has no option for where a
  plugin's picker opens, so this sheet matches Tern's own picker markup. If a Tern
  update renames it, the menus open over the focused pane again and nothing else
  changes.

After editing an installed copy, run **Reload plugins** from the palette or
`tern plugin reload wsl-helper`. A linked checkout reloads on save.

For type checking, `tern plugin types .` writes `tern.d.luau` (git-ignored), then:

```sh
luau-lsp analyze --platform=standard --definitions=@tern=tern.d.luau common.luau host.luau window.luau
```

## Not included

No new default key bindings, automatic reconnects, background network checks,
shell injection into existing panes, or changes to Tern's default shell or host
profiles. The SSH tab is a local WSL tab running `ssh`, separate from Tern's own
remote connection to that machine.
