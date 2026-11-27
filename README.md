# tern-wsl-helper

WSL and native PowerShell tabs in Tern, plus connection diagnostics. Written in Luau.
Windows only: on other systems it loads but does nothing.

```sh
tern plugin install github.com/Justar96/tern-wsl-helper
# or, to edit a local checkout in place
tern plugin link <path-to-checkout>
tern plugin list        # should show: wsl-helper … window  ready
```

## What it does

- **New tab chooser.** On the local host, `+` and `Ctrl+Shift+T` ask which shell to
  open: Ubuntu WSL or Windows PowerShell. Escape opens nothing. Remote hosts keep
  Tern's normal new tab.
- **Native PowerShell.** PowerShell is not nested inside WSL. The window half opens a
  local tab whose command is a marker string; the host half's `spawn` hook sees that
  marker and swaps the program for `powershell.exe -NoLogo` (or `pwsh.exe`, see
  below) in your Windows home. No other spawn is touched.
- **Status line.** Labels `WSL / Ubuntu` and `Windows / PowerShell` panes, and shows
  a remote host's connection state and Tern-reported RTT. Click a label for
  diagnostics or connection health.
- **Diagnostics on demand.** Runs a short script in WSL (user, shell, tools, ssh
  config for the Omarchy alias, a LAN ping) and shows a searchable report; ↵ copies a
  row or the whole report. It never reads private SSH keys.

## Palette

| Command | Action |
|---|---|
| New tab: Choose WSL or Windows PowerShell | `plugin.wsl-helper.choose` |
| Windows: Open PowerShell tab | `plugin.wsl-helper.powershell` |
| WSL: Open Ubuntu home | `plugin.wsl-helper.home` |
| WSL: SSH to Omarchy over LAN | `plugin.wsl-helper.omarchy` |
| WSL: Show Tern connection health | `plugin.wsl-helper.hosts` |
| WSL: Diagnose Ubuntu and Omarchy | `plugin.wsl-helper.diagnose` |

Bind any of them in `settings.json` `keybinds`, e.g. `"ctrl+shift+p": "plugin.wsl-helper.powershell"`.

## Settings

Everything machine-specific is in `CONFIG` at the top of `common.luau`:

- `distro`, `user`: the WSL distribution and Linux user (default `Ubuntu`, `jtar-wsl`).
- `windows_home`: where PowerShell tabs start; default `%USERPROFILE%`.
- `prefer_pwsh`: open PowerShell 7 when installed (default `false`).
- `ssh_host`, `lan_address`: the ssh alias and LAN address of Omarchy.
- `status_refresh_ms`, `diagnose_timeout_ms`.

After editing an installed copy, run **Reload plugins** from the palette or
`tern plugin reload wsl-helper`. A linked checkout reloads on save.

## Files

- `plugin.toml`: the manifest.
- `common.luau`: settings and helpers shared by both halves.
- `host.luau`: the `spawn` hook that launches native PowerShell.
- `window.luau`: commands, the `new_tab` override, status line and diagnostics.

For type checking, `tern plugin types .` writes `tern.d.luau` (git-ignored), then:

```sh
luau-lsp analyze --platform=standard --definitions=@tern=tern.d.luau common.luau host.luau window.luau
```

## Not included

No new default key bindings, automatic reconnects, background network checks,
shell injection into existing panes, or changes to Tern's default shell or host
profiles. The Omarchy ssh tab is a local WSL tab running `ssh`, separate from
Tern's own remote connection to that machine.
