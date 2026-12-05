-- Window half: the shell chooser for new local tabs, PowerShell and WSL
-- commands, the status segment and widget, settings and on-demand diagnostics.
local C = require("./common")
local GROUP = C.GROUP
local ACTION = "plugin." .. tern.plugin.id .. "."
-- Every picker and prompt of ours starts its placeholder with this: wsl-helper.css
-- recognises them by it and centers them over the window instead of the focused pane.
local ASK = GROUP .. ": "
local WINDOWS = C.isWindows()

-- The settings as last read. Chrome formatters and "available" checks have
-- 4 ms and read this copy; handlers read the store again through settings().
local S = C.settings()

-- Set further down; declared here because settings() and the events use them.
local register: () -> ()
local refreshChrome: () -> ()

-- Reads the settings again and, when another window or the host half changed
-- them, brings this window's palette titles and status line up to date.
local function settings(): C.Settings
	local now = C.settings()
	local changed = false
	for _, field in ipairs(C.FIELDS) do
		if (now :: any)[field.key] ~= (S :: any)[field.key] then changed = true end
	end
	S = now
	if changed then
		register()
		refreshChrome()
	end
	return now
end

local function num(v: any): number?
	return if type(v) == "number" and v == v then v else nil
end

local function str(v: any): string?
	return if type(v) == "string" and v ~= "" then v else nil
end

-- Leaves plain words as they are and single-quotes anything else for a shell.
local function quote(s: string): string
	if s:match("^[%w%-%._/:@%+=,]+$") then return s end
	return "'" .. s:gsub("'", "'\\''") .. "'"
end

local function currentHost(cx): ManagedHost?
	local ok, host = pcall(function() return cx.hosts:current() end)
	if ok and type(host) == "table" then return host end
	return nil
end

-- Shells ---------------------------------------------------------------------

local function powershellName(s: C.Settings): string
	return if s.prefer_pwsh then "PowerShell 7" else "Windows PowerShell"
end

-- Opens a tab on the local host; toasts and returns nil when Tern refuses.
local function openTab(cx, what: string, opts: { cwd: string?, command: string? }): number?
	local ok, pane = pcall(function() return cx.hosts:terminal("local", opts) end)
	if ok then return pane end
	cx:toast("error", "Could not open " .. what, C.firstLine(pane))
	return nil
end

local function openWsl(cx)
	local s = settings()
	openTab(cx, s.distro, { cwd = C.wslHome(s) })
end

-- A local tab whose command is the marker; the host half's spawn hook starts
-- native PowerShell in its place.
local function openPowerShell(cx)
	local s = settings()
	openTab(cx, powershellName(s), { cwd = C.windowsHome(s), command = C.MARKER })
end

-- A local tab in Tern's configured WSL shell, so ssh keeps its interactive
-- passphrase prompt. The host comes from checked settings and is quoted anyway.
local function openSsh(cx)
	local s = settings()
	openTab(cx, "an ssh tab", { cwd = C.wslHome(s), command = "ssh " .. quote(s.ssh_host) })
end

local function chooseShell(cx)
	local s = settings()
	cx:pick({ placeholder = ASK .. "choose a shell for the new tab", icon = "terminal", action = "open", items = {
		{ label = s.distro .. " WSL", detail = s.distro .. " / " .. s.user, shell = "wsl" },
		{ label = powershellName(s), detail = "Native Windows shell", shell = "powershell" },
	} }):next(function(item, err, fresh)
		if not fresh then return end
		if err then
			fresh:toast("error", "Could not show the shell chooser", C.firstLine(err))
			return
		end
		if not item then return end -- Escape: no tab
		if item.shell == "powershell" then openPowerShell(fresh) else openWsl(fresh) end
	end)
end

-- + and Ctrl+Shift+T on the local host ask which shell; remote hosts keep the built-in.
-- Returning false (or raising) runs the built-in new tab.
tern.override("new_tab", function(cx)
	if not WINDOWS then return false end
	local host = currentHost(cx)
	if not host or host.kind ~= "local" then return false end
	chooseShell(cx)
	return true
end)

-- Chrome ---------------------------------------------------------------------

-- Tern titles a PowerShell tab after its command, the marker. A name the user
-- gave the tab wins.
tern.chrome.tab_title(function(tab)
	local name = tab.name
	local named = name ~= nil and name ~= ""
	if named and not (name :: string):find(C.MARKER, 1, true) then return nil end
	if named or (tab.title or ""):find(C.MARKER, 1, true) then
		return if (tab.program or ""):lower():find("pwsh", 1, true) then "PowerShell 7" else "Windows PowerShell"
	end
	return nil
end)

-- Tern's cached state of the host the window shows, kept only for a remote
-- one: what the status line shows there. Filled by refreshHost.
type HostView = { name: string, state: string, rtt: number?, address: string?, error: string? }
local remote: HostView? = nil
local signature = ""

-- What the status segment and the widget show for a pane.
type Look = { text: string, tone: string, command: string, title: string }

local function remoteLook(host: HostView): Look
	local text = host.name .. " / " .. host.state
	local title = "Host: " .. host.name .. "\nState: " .. host.state
	if host.rtt then
		text ..= string.format(" / %.0f ms", host.rtt)
		title ..= string.format("\nRTT: %.1f ms", host.rtt)
	end
	if host.address then title ..= "\nAddress: " .. host.address end
	if host.error then title ..= "\nError: " .. host.error end
	local tone = if host.state == "connected" then "muted" elseif host.state == "failed" then "error" else "warn"
	return { text = text, tone = tone, command = ACTION .. "hosts", title = title }
end

-- Pure: reads only its input, the settings copy and what refreshHost cached.
local function look(pane: StatusPaneInfo?): Look?
	if remote then return remoteLook(remote) end
	if not WINDOWS or not pane then return nil end
	local kind = pane.kind
	if kind ~= nil and kind ~= "terminal" and kind ~= "agent" then return nil end
	local cwd = pane.cwd or ""
	local program = (pane.program or ""):lower()
	if program:find("powershell", 1, true) or program:find("pwsh", 1, true) then
		return { text = "Windows / PowerShell", tone = "muted", command = ACTION .. "choose",
			title = "Shell: " .. (if program:find("pwsh", 1, true) then "PowerShell 7" else "Windows PowerShell")
				.. "\nDirectory: " .. cwd }
	end
	-- A WSL pane reports a \\wsl.localhost\<distro>\… directory, or a Linux path.
	local distro = C.distroOf(cwd) or (if cwd:sub(1, 6):lower() == "/home/" then S.distro else nil)
	if distro then
		return { text = "WSL / " .. distro, tone = "muted", command = ACTION .. "diagnose",
			title = "Distribution: " .. distro .. "\nDirectory: " .. cwd }
	end
	return nil
end

tern.chrome.status(function(pane)
	local l = look(pane)
	if not l then return nil end
	return { { text = l.text, tone = l.tone, command = l.command } }
end)

-- Widgets came after status segments; older Terns only have the segment.
if type(tern.chrome.widget) == "function" then
	tern.chrome.widget("shell", {
		name = "Shell and host",
		description = "WSL or PowerShell for the focused pane, or a remote host's connection state",
		icon = "terminal",
		render = function(pane)
			local l = look(pane)
			if not l then return nil end
			return { text = l.text, tone = l.tone, command = l.command, title = l.title }
		end,
	})
end

function refreshChrome()
	local ok, err = pcall(tern.chrome.refresh)
	if not ok then tern.log.warn("wsl-helper: chrome refresh", C.firstLine(err)) end
end

-- Reads Tern's cached connection metadata (no network probing, no subprocess)
-- and redraws the status line only when it changed. Returns whether the window
-- shows a remote host.
local function refreshHost(cx): boolean
	local host = currentHost(cx)
	local view: HostView? = nil
	local sig = ""
	if host and host.kind == "remote" then
		local detail = host.detail
		local seen: HostView = {
			name = str(host.name) or "remote",
			state = str(host.state) or "unknown",
			rtt = num(host.rtt_ms),
			address = str(host.address),
			error = if type(detail) == "table" then str(detail.error) else nil,
		}
		view = seen
		sig = table.concat({ seen.name, seen.state, if seen.rtt then tostring(math.floor(seen.rtt + 0.5)) else "",
			seen.address or "", seen.error or "" }, "|")
	end
	remote = view
	if sig ~= signature then
		signature = sig
		refreshChrome()
	end
	return view ~= nil
end

-- A remote host's state changes without any window event, so it is watched on
-- a timer, but only while one is shown: with the local host the window runs
-- no Lua of ours between events.
local watch: TimerHandle? = nil
local sync: (cx: WindowCx) -> ()

local function scheduleWatch()
	if watch then return end
	watch = tern.timer(C.STATUS_REFRESH_MS, function(cx)
		watch = nil
		if cx then sync(cx) end
	end)
end

function sync(cx)
	local ok, shown = pcall(refreshHost, cx)
	if not ok then
		tern.log.warn("wsl-helper: status refresh", C.firstLine(shown))
		return
	end
	if shown then
		scheduleWatch()
	elseif watch then
		watch:cancel()
		watch = nil
	end
end

-- Reports --------------------------------------------------------------------

-- A searchable report: ↵ on a row copies it, or the whole report.
local function present(cx, title: string, lines: { string })
	local report = title .. "\n" .. table.concat(lines, "\n")
	local items = { { label = "Copy full report", detail = title, copy = report } }
	for _, line in ipairs(lines) do
		if line ~= "" then table.insert(items, { label = line, copy = line }) end
	end
	cx:pick({ placeholder = ASK .. title, icon = "stethoscope", action = "copy", items = items }):next(function(item, err, fresh)
		if not fresh then return end
		if err then
			fresh:toast("error", "Could not show the report", C.firstLine(err))
			return
		end
		if item then
			fresh:copy(item.copy)
			fresh:toast("info", "Copied to clipboard")
		end
	end)
end

local function showHosts(cx)
	local ok, hosts = pcall(function() return cx.hosts:list() end)
	if not ok or type(hosts) ~= "table" then
		cx:toast("error", "Could not list Tern's hosts", C.firstLine(hosts))
		return
	end
	local lines = { "Tern native connections; separate from an ssh command inside WSL." }
	for _, host in ipairs(hosts) do
		local rtt = num(host.rtt_ms)
		table.insert(lines, string.format("%s: %s / %s / RTT %s", tostring(host.name), tostring(host.kind),
			tostring(host.state), if rtt then string.format("%.1f ms", rtt) else "not reported"))
		local address = str(host.address)
		if address then table.insert(lines, "Address: " .. address) end
		local detail = host.detail
		local failure = if type(detail) == "table" then str(detail.error) else nil
		if failure then table.insert(lines, "Error: " .. failure) end
	end
	present(cx, "Tern connection health", lines)
end

-- Diagnostics ----------------------------------------------------------------

-- The first line the script prints: how a report is told from a login
-- profile's own output, and how a run that outlived a reload is recognised.
local DIAGNOSTIC_HEADER = "wsl-helper diagnostics 1"

-- Runs inside WSL; $1 is the ssh alias and $2 the LAN address, passed as
-- arguments so they are never parsed as shell code. It reads ssh's resolved
-- configuration and pings; it never reads keys and never connects with ssh.
local DIAGNOSTIC = [[
host=$1
addr=$2
fail=0
printf '%s\n' 'wsl-helper diagnostics 1'
printf 'Distribution: %s\n' "${WSL_DISTRO_NAME:-unknown}"
printf 'User: %s\n' "$(id -un)"
printf 'Home: %s\n' "$HOME"
printf 'Shell: %s\n' "$(getent passwd "$(id -un)" | cut -d: -f7)"
printf 'Kernel: %s\n' "$(uname -r)"
for tool in ssh git node npm python3 cargo; do
  path=$(command -v "$tool" 2>/dev/null)
  printf '%s: %s\n' "$tool" "${path:-not installed}"
done
if [ -n "$host" ]; then
  printf 'SSH configuration for %s (not an authentication test):\n' "$host"
  if command -v ssh >/dev/null 2>&1; then
    ssh -G "$host" 2>/dev/null | sed -n '/^hostname /p; /^user /p; /^port /p; /^controlmaster /p; /^controlpersist /p'
  else
    printf 'ssh is not installed\n'
    fail=1
  fi
fi
if [ -n "$addr" ]; then
  printf 'LAN probe to %s:\n' "$addr"
  if command -v ping >/dev/null 2>&1; then
    ping -n -c 3 -W 1 "$addr" || fail=1
  else
    printf 'ping is not installed\n'
    fail=1
  fi
fi
exit "$fail"
]]

type Ended = { status: number, stdout: string, stderr: string, timed_out: boolean }

local function report(result: Ended): { string }
	local lines = {}
	for _, line in ipairs(C.lines(result.stdout)) do
		if line ~= DIAGNOSTIC_HEADER then table.insert(lines, line) end
	end
	if result.timed_out then
		table.insert(lines, string.format("Diagnostics timed out after %d ms", C.DIAGNOSE_TIMEOUT_MS))
	elseif result.status ~= 0 then
		table.insert(lines, string.format("One or more checks failed (exit %d)", result.status))
	end
	if result.status ~= 0 then C.lines(result.stderr, lines) end
	if #lines == 0 then table.insert(lines, "No output from wsl.exe") end
	return lines
end

-- When the run under way started (tern.now), or nil. A run whose callback
-- never came (its hook was paused, say) stops blocking new runs after a while.
local diagnosing: number? = nil

local function diagnose(cx)
	local s = settings()
	local now = tern.now()
	if diagnosing and now - diagnosing < C.DIAGNOSE_TIMEOUT_MS + 5000 then
		cx:toast("info", "WSL diagnostics are already running")
		return
	end
	local title = s.distro .. " WSL diagnostics"
	-- WSL_UTF8 makes wsl.exe's own messages (an unknown distribution, say) UTF-8
	-- instead of UTF-16.
	local ok, err = pcall(tern.process.run, {
		"wsl.exe", "--distribution", s.distro, "--user", s.user,
		"--exec", "/bin/bash", "-lc", DIAGNOSTIC, "wsl-helper", s.ssh_host, s.lan_address,
	}, { timeout_ms = C.DIAGNOSE_TIMEOUT_MS, env = { WSL_UTF8 = "1" } }, function(result: ProcessResult, fresh)
		diagnosing = nil
		if fresh then present(fresh, title, report(result)) end
	end)
	if not ok then
		cx:toast("error", "Could not start WSL diagnostics", C.firstLine(err))
		return
	end
	diagnosing = now
	cx:toast("info", "Checking " .. s.distro .. " and LAN connectivity…")
end

-- Settings -------------------------------------------------------------------

local function shown(s: C.Settings, field: C.Field): string
	local value = (s :: any)[field.key]
	if field.kind == "flag" then return if value then "on" else "off" end
	if field.key == "home" then return C.linuxHome(s) end
	if field.key == "windows_home" then return C.windowsHome(s) end
	return tostring(value)
end

-- Adopts the saved settings in this window and says so.
local function saved(cx, text: string, sub: string?)
	settings()
	cx:toast("success", text, sub)
end

-- Asks WSL itself: the default distribution, its default user and that user's
-- home are what Tern's wsl.exe shell starts, so they are the right settings.
local DETECT = [[printf 'distro=%s\nuser=%s\nhome=%s\n' "$WSL_DISTRO_NAME" "$(id -un)" "$HOME"]]

local function detect(cx)
	local ok, err = pcall(tern.process.run, { "wsl.exe", "--exec", "/bin/sh", "-c", DETECT },
		{ timeout_ms = 8000, env = { WSL_UTF8 = "1" } }, function(result: ProcessResult, fresh)
			if not fresh then return end
			local found: { [string]: string } = {}
			for _, line in ipairs(C.lines(result.stdout)) do
				local key, value = line:match("^(%l+)=(.*)$")
				if key then found[key] = value end
			end
			if result.status ~= 0 or not found.distro or not found.user or not found.home then
				local why = if result.timed_out then "wsl.exe did not answer in time"
					else C.lines(result.stderr)[1] or C.lines(result.stdout)[1] or ("wsl.exe exited with " .. result.status)
				fresh:toast("error", "Could not detect the WSL defaults", why)
				return
			end
			local home: string? = found.home
			if home == "/home/" .. found.user then home = nil end
			for _, change in ipairs({ { "distro", found.distro }, { "user", found.user }, { "home", home } } :: { { any } }) do
				local good, why = C.set(change[1], change[2])
				if not good then
					fresh:toast("error", "Could not save the detected " .. change[1], why)
					return
				end
			end
			saved(fresh, "Detected " .. found.distro .. " / " .. found.user, found.home)
		end)
	if not ok then cx:toast("error", "Could not run wsl.exe", C.firstLine(err)) end
end

local function editField(cx, field: C.Field)
	local s = settings()
	if field.kind == "flag" then
		local value = not (s :: any)[field.key]
		local ok, why = C.set(field.key, value)
		if ok then
			saved(cx, field.label .. (if value then ": on" else ": off"))
		else
			cx:toast("error", "Could not save " .. field.label, why)
		end
		return
	end
	cx:prompt({ value = tostring((s :: any)[field.key]), placeholder = ASK .. field.label .. " (" .. field.hint .. ")",
		icon = "sliders", action = "save" }):next(function(text, err, fresh)
		if not fresh then return end
		if err then
			fresh:toast("error", "Could not ask for " .. field.label, C.firstLine(err))
			return
		end
		if text == nil then return end -- dismissed
		local value = C.trim(text)
		-- An empty answer goes back to the default.
		local ok, why = C.set(field.key, if value == "" then nil else value)
		if ok then
			saved(fresh, field.label .. " saved", shown(C.settings(), field))
		else
			fresh:toast("error", field.label .. " not saved", why)
		end
	end)
end

local function editSettings(cx)
	local s = settings()
	local items = {}
	for _, field in ipairs(C.FIELDS) do
		local default = (C.DEFAULTS :: any)[field.key] == (s :: any)[field.key]
		table.insert(items, { label = field.label, detail = shown(s, field) .. (if default then " · default" else ""),
			field = field })
	end
	table.insert(items, { label = "Detect from WSL", icon = "search", detect = true,
		detail = "Read the default distribution, user and home with wsl.exe" })
	table.insert(items, { label = "Reset to defaults", icon = "undo", reset = true,
		detail = "Forget every saved setting" })
	cx:pick({ placeholder = ASK .. "settings", icon = "sliders", action = "change", items = items })
		:next(function(item, err, fresh)
			if not fresh then return end
			if err then
				fresh:toast("error", "Could not show the settings", C.firstLine(err))
				return
			end
			if not item then return end
			if item.detect then
				detect(fresh)
			elseif item.reset then
				local ok, why = C.reset()
				if ok then
					saved(fresh, "WSL Helper settings reset to defaults")
				else
					fresh:toast("error", "Could not reset the settings", why)
				end
			else
				editField(fresh, item.field)
			end
		end)
end

-- Palette --------------------------------------------------------------------

-- Palette rows only show where WSL and PowerShell exist. The check runs for
-- every palette open under 4 ms: a constant.
local function onWindows(_cx): boolean
	return WINDOWS
end

-- A key bound to a Windows-only command still runs it elsewhere.
local function windowsOnly(run: (cx: WindowCx) -> ()): (cx: WindowCx) -> ()
	return function(cx)
		if WINDOWS then
			run(cx)
		else
			cx:toast("info", "WSL Helper only works on Windows")
		end
	end
end

-- Titles name the configured distribution and host, so the rows are registered
-- again (which replaces them) whenever the settings change.
function register()
	tern.command({ id = "choose", title = "New tab: Choose WSL or Windows PowerShell", group = GROUP,
		icon = "terminal", available = onWindows, run = windowsOnly(chooseShell) })
	tern.command({ id = "powershell", title = "Windows: Open PowerShell tab", group = GROUP,
		icon = "terminal", available = onWindows, run = windowsOnly(openPowerShell) })
	tern.command({ id = "home", title = "WSL: Open " .. S.distro .. " home", group = GROUP,
		icon = "folder", available = onWindows, run = windowsOnly(openWsl) })
	tern.command({ id = "omarchy", title = "WSL: SSH to " .. S.ssh_host, group = GROUP,
		icon = "server", available = onWindows, run = windowsOnly(openSsh) })
	tern.command({ id = "hosts", title = "WSL: Show Tern connection health", group = GROUP,
		icon = "activity", run = showHosts })
	tern.command({ id = "diagnose", title = "WSL: Diagnose " .. S.distro .. " and " .. S.ssh_host, group = GROUP,
		icon = "stethoscope", available = onWindows, run = windowsOnly(diagnose) })
	tern.command({ id = "settings", title = "WSL Helper: Settings…", group = GROUP,
		icon = "sliders", available = onWindows, run = windowsOnly(editSettings) })
end
register()

-- Events ---------------------------------------------------------------------

-- An event Tern added after the plugin API's first release raises on a Tern
-- that predates it; the plugin works without.
local function listen(name: string, fn: (...any) -> ...any)
	local ok, err = pcall(tern.on :: any, name, fn)
	if not ok then tern.log.warn("wsl-helper: this Tern has no " .. name .. " event", C.firstLine(err)) end
end

tern.on("window_start", function(cx) sync(cx) end)
-- A tab, session or host switch moves the focus: the one event that can change
-- which host the window shows.
tern.on("focus", function(_ev, cx)
	settings()
	sync(cx)
end)
-- window_start doesn't run again after a reload, so every load looks once too.
tern.timer(0, function(cx)
	if cx then sync(cx) end
end)

-- Diagnostics that were running when the plugin reloaded: their callback went
-- with the old VM, and their result arrives here instead.
listen("process_exit", function(ev: Ended, cx)
	if type(ev) ~= "table" or type(ev.stdout) ~= "string" then return end
	if not ev.stdout:find(DIAGNOSTIC_HEADER, 1, true) then return end
	present(cx, S.distro .. " WSL diagnostics", report(ev))
end)

-- A hook of ours that ran over its budget is paused by Tern (5 s, then longer):
-- say so in the log, where "why did nothing happen" gets looked up.
listen("budget", function(ev, cx)
	if type(ev) ~= "table" then return end
	if ev.state == "paused" then
		tern.log.warn(string.format("wsl-helper: Tern paused its %s hook for %.0f s after a call ran over %s ms",
			tostring(ev.hook), (num(ev.paused_ms) or 0) / 1000, tostring(ev.ms)))
	elseif ev.state == "resumed" then
		sync(cx)
	end
end)
