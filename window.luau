-- Window half: the shell chooser for new local tabs, PowerShell and WSL
-- commands, status line labels and on-demand diagnostics.
local C = require("./common")
local CONFIG = C.CONFIG
local GROUP = C.GROUP
local ID = tern.plugin.id

-- Tern's cached view of the current host, read by the status formatter.
local cachedHost: { signature: string, value: ManagedHost }? = nil
local diagnosing = false

local function num(v: any): number?
	return if type(v) == "number" then v else nil
end

local function currentHost(cx): ManagedHost?
	local ok, host = pcall(function() return cx.hosts:current() end)
	if ok and host ~= nil then return host end
	return nil
end

-- Shells ---------------------------------------------------------------------

local function openWsl(cx)
	local ok, err = pcall(function() cx.hosts:terminal("local", { cwd = C.wslHome() }) end)
	if not ok then cx:toast("error", "Could not open " .. CONFIG.distro, tostring(err)) end
end

local function openPowerShell(cx)
	local ok, err = pcall(function()
		cx.hosts:terminal("local", { cwd = C.windowsHome(), command = C.MARKER })
	end)
	if not ok then cx:toast("error", "Could not open PowerShell", tostring(err)) end
end

local function chooseShell(cx)
	cx:pick({ placeholder = "New local tab — choose a shell", icon = "terminal", action = "open", items = {
		{ label = CONFIG.distro .. " WSL", detail = CONFIG.distro .. " / " .. CONFIG.user, shell = "wsl" },
		{ label = "Windows PowerShell", detail = "Native Windows shell", shell = "powershell" },
	} }):next(function(item, err, fresh)
		if not fresh then return end
		if err then fresh:toast("error", "Could not show the shell chooser", err); return end
		if not item then return end -- Escape: no tab
		if item.shell == "powershell" then openPowerShell(fresh) else openWsl(fresh) end
	end)
end

-- Palette entries only make sense where WSL and PowerShell exist.
local function onWindows(_cx): boolean
	return C.isWindows()
end

tern.command({ id = "choose", title = "New tab: Choose WSL or Windows PowerShell", group = GROUP,
	available = onWindows, run = chooseShell })
tern.command({ id = "powershell", title = "Windows: Open PowerShell tab", group = GROUP,
	available = onWindows, run = openPowerShell })
tern.command({ id = "home", title = "WSL: Open Ubuntu home", group = GROUP,
	available = onWindows, run = openWsl })
tern.command({ id = "omarchy", title = "WSL: SSH to Omarchy over LAN", group = GROUP,
	available = onWindows,
	run = function(cx)
		-- A local tab in Tern's configured WSL shell, so ssh keeps its interactive passphrase prompt.
		local ok, err = pcall(function()
			cx.hosts:terminal("local", { cwd = C.wslHome(), command = "ssh " .. CONFIG.ssh_host })
		end)
		if not ok then cx:toast("error", "Could not open an ssh tab", tostring(err)) end
	end })

-- + and Ctrl+Shift+T on the local host ask which shell; remote hosts keep the built-in.
-- Returning false (or raising) runs the built-in new tab.
tern.override("new_tab", function(cx)
	if not C.isWindows() then return false end
	local host = currentHost(cx)
	if not host or host.kind ~= "local" then return false end
	chooseShell(cx)
	return true
end)

-- Chrome ---------------------------------------------------------------------

tern.chrome.tab_title(function(tab)
	if tab.name == C.MARKER or (tab.title or ""):find(C.MARKER, 1, true) then return "Windows PowerShell" end
	return nil
end)

local function isWslCwd(cwd: string): boolean
	local lower = cwd:lower()
	local distro = CONFIG.distro:lower()
	return lower:sub(1, 6) == "/home/"
		or lower:find("wsl.localhost\\" .. distro .. "\\", 1, true) ~= nil
		or lower:find("wsl$\\" .. distro .. "\\", 1, true) ~= nil
end

-- Pure: reads only its input and the cache refresh() fills.
tern.chrome.status(function(pane)
	local host = cachedHost and cachedHost.value
	if host and host.kind == "remote" then
		local label = host.name .. " / " .. host.state
		local rtt = num(host.rtt_ms)
		if rtt then label ..= string.format(" / %.0f ms", rtt) end
		return { { text = label, command = "plugin." .. ID .. ".hosts",
			tone = if host.state == "connected" then "muted" else "error" } }
	end
	if not C.isWindows() then return nil end
	local program = (pane.program or ""):lower()
	if program:find("powershell", 1, true) or program:find("pwsh", 1, true) then
		return { { text = "Windows / PowerShell", tone = "muted", command = "plugin." .. ID .. ".choose" } }
	end
	if (pane.kind == "terminal" or pane.kind == "agent") and isWslCwd(pane.cwd or "") then
		return { { text = "WSL / " .. CONFIG.distro, tone = "muted", command = "plugin." .. ID .. ".diagnose" } }
	end
	return nil
end)

-- Redraws the status line only when the host's state actually changed.
local function refresh(cx)
	local host = currentHost(cx)
	if not host then return end
	local rtt = num(host.rtt_ms)
	local signature = table.concat({ tostring(host.id), tostring(host.name), tostring(host.kind),
		tostring(host.state), if rtt then tostring(math.floor(rtt + 0.5)) else "" }, "|")
	if not cachedHost or cachedHost.signature ~= signature then
		cachedHost = { signature = signature, value = host }
		tern.chrome.refresh()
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
	cx:pick({ placeholder = title, action = "copy", items = items }):next(function(item, err, fresh)
		if not fresh then return end
		if err then fresh:toast("error", "Could not show the report", err); return end
		if item then
			fresh:copy(item.copy)
			fresh:toast("info", "Copied to clipboard")
		end
	end)
end

tern.command({ id = "hosts", title = "WSL: Show Tern connection health", group = GROUP,
	run = function(cx)
		local ok, hosts = pcall(function() return cx.hosts:list() end)
		if not ok then
			cx:toast("error", "Could not list Tern's hosts", tostring(hosts))
			return
		end
		local lines = { "Tern native connections; separate from an ssh command inside WSL." }
		for _, host in ipairs(hosts) do
			local rtt = num(host.rtt_ms)
			table.insert(lines, string.format("%s: %s / %s / RTT %s", tostring(host.name), tostring(host.kind),
				tostring(host.state), if rtt then string.format("%.1f ms", rtt) else "not reported"))
			if type(host.address) == "string" then table.insert(lines, "Address: " .. host.address) end
			if type(host.detail) == "table" and type(host.detail.error) == "string" then
				table.insert(lines, "Error: " .. host.detail.error)
			end
		end
		present(cx, "Tern connection health", lines)
	end })

-- Runs inside WSL; $1 is the ssh alias and $2 the LAN address, passed as
-- arguments so they are never parsed as shell code.
local DIAGNOSTIC = [[
host=$1
addr=$2
printf 'Distribution: %s\n' "$WSL_DISTRO_NAME"
printf 'User: %s\n' "$(id -un)"
printf 'Home: %s\n' "$HOME"
printf 'Shell: %s\n' "$(getent passwd "$(id -un)" | cut -d: -f7)"
printf 'Kernel: %s\n' "$(uname -r)"
for tool in ssh git node npm python3 cargo; do
  path=$(command -v "$tool" 2>/dev/null)
  printf '%s: %s\n' "$tool" "${path:-not installed}"
done
printf '\nSSH configuration for %s (not an authentication test):\n' "$host"
ssh -G "$host" 2>/dev/null | sed -n '/^hostname /p; /^user /p; /^controlmaster /p; /^controlpersist /p'
printf '\nLAN probe to %s:\n' "$addr"
ping -n -c 3 -W 1 "$addr"
]]

local function report(result: ProcessResult): { string }
	local lines = C.lines(result.stdout)
	if result.timed_out then
		table.insert(lines, string.format("Diagnostics timed out after %d ms", CONFIG.diagnose_timeout_ms))
	elseif result.status ~= 0 then
		table.insert(lines, string.format("One or more checks failed (exit %d)", result.status))
	end
	if result.status ~= 0 then C.lines(result.stderr, lines) end
	if #lines == 0 then table.insert(lines, "No output from wsl.exe") end
	return lines
end

tern.command({ id = "diagnose", title = "WSL: Diagnose Ubuntu and Omarchy", group = GROUP,
	available = onWindows,
	run = function(cx)
		if diagnosing then
			cx:toast("info", "WSL diagnostics are already running")
			return
		end
		diagnosing = true
		cx:toast("info", "Checking " .. CONFIG.distro .. " and LAN connectivity…")
		local ok, err = pcall(tern.process.run, {
			"wsl.exe", "--distribution", CONFIG.distro, "--user", CONFIG.user,
			"--exec", "/bin/bash", "-lc", DIAGNOSTIC, "wsl-helper", CONFIG.ssh_host, CONFIG.lan_address,
		}, { timeout_ms = CONFIG.diagnose_timeout_ms }, function(result: ProcessResult, fresh)
			diagnosing = false
			if fresh then present(fresh, CONFIG.distro .. " WSL diagnostics", report(result)) end
		end)
		if not ok then
			diagnosing = false
			cx:toast("error", "Could not start WSL diagnostics", tostring(err))
		end
	end })

-- Events ---------------------------------------------------------------------

-- Reads Tern's cached connection metadata; no network probing or subprocess polling.
local function tick(cx)
	if cx then
		local ok, err = pcall(refresh, cx)
		if not ok then tern.log.warn("wsl-helper: status refresh", err) end
	end
	tern.timer(CONFIG.status_refresh_ms, tick)
end

tern.on("window_start", function(cx) pcall(refresh, cx) end)
tern.on("focus", function(_ev, cx) pcall(refresh, cx) end)
tern.timer(0, tick)
