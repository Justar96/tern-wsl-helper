-- Shared by host.luau and window.luau: settings, the PowerShell launch marker
-- and small helpers. Edit CONFIG when moving to another machine.

local M = {}

M.CONFIG = {
	-- The WSL distribution and Linux user that "Ubuntu WSL" tabs and diagnostics use.
	distro = "Ubuntu",
	user = "jtar-wsl",
	-- Where Windows PowerShell tabs start; nil uses %USERPROFILE%, then %SystemDrive%\.
	windows_home = nil :: string?,
	-- Open PowerShell 7 (pwsh.exe) instead of Windows PowerShell 5.1 when it is installed.
	prefer_pwsh = false,
	-- The ssh alias (from ~/.ssh/config inside WSL) and LAN address the Omarchy
	-- command and diagnostics use.
	ssh_host = "omarchy",
	lan_address = "192.168.2.20",
	-- How often the status line re-reads Tern's cached host state (no network traffic).
	status_refresh_ms = 5000,
	-- Diagnostics are killed after this long.
	diagnose_timeout_ms = 12000,
}

-- The command a PowerShell tab asks the local login shell to run. host.luau's
-- spawn hook swaps it for native PowerShell; nothing else ever contains it.
-- Keep the value stable: tab titles of already open PowerShell tabs match it.
M.MARKER = "__TERN_WSL_HELPER_NATIVE_POWERSHELL_02__"

M.GROUP = "WSL Helper"

function M.isWindows(): boolean
	return tern.runtime.os == "windows"
end

-- The WSL user's home as Windows sees it (UNC path).
function M.wslHome(): string
	local c = M.CONFIG
	return "\\\\wsl.localhost\\" .. c.distro .. "\\home\\" .. c.user
end

-- Where PowerShell tabs start, from this context's environment.
function M.windowsHome(): string
	local c = M.CONFIG
	if c.windows_home then return c.windows_home end
	return tern.getenv("USERPROFILE") or ((tern.getenv("SystemDrive") or "C:") .. "\\")
end

-- Whether a spawn (program + args) is the PowerShell marker launch.
function M.isMarked(program: string?, args: { string }?): boolean
	if program and program:find(M.MARKER, 1, true) then return true end
	for _, arg in ipairs(args or {}) do
		if type(arg) == "string" and arg:find(M.MARKER, 1, true) then return true end
	end
	return false
end

-- Lines of a process stream, without blank ones or carriage returns.
function M.lines(text: string?, into: { string }?): { string }
	local out = into or {}
	for line in (text or ""):gmatch("[^\r\n]+") do
		table.insert(out, line)
	end
	return out
end

return M
