-- Shared by host.luau and window.luau: settings, the PowerShell launch marker
-- and small helpers.
--
-- Settings live in tern.kv (the plugin's data folder), never in this package:
-- an install replaces the package, and both halves share one kv store. Change
-- them with the palette's "WSL Helper: Settings…"; DEFAULTS is what applies
-- until then.

local M = {}

export type Settings = {
	distro: string,
	user: string,
	home: string,
	windows_home: string,
	prefer_pwsh: boolean,
	ssh_host: string,
	lan_address: string,
}

M.DEFAULTS = {
	-- The WSL distribution and Linux user that WSL tabs and diagnostics use.
	distro = "Ubuntu",
	user = "jtar-wsl",
	-- The Linux home directory; "" means /home/<user>.
	home = "",
	-- Where PowerShell tabs start; "" means %USERPROFILE%, then %SystemDrive%\.
	windows_home = "",
	-- Open PowerShell 7 (pwsh.exe) instead of Windows PowerShell 5.1 when it is installed.
	prefer_pwsh = false,
	-- The ssh alias (from ~/.ssh/config inside WSL) and the LAN address that the
	-- ssh command and diagnostics use.
	ssh_host = "omarchy",
	lan_address = "192.168.2.20",
} :: Settings

-- How often the status line re-reads Tern's cached state of a remote host
-- (no network traffic). Nothing ticks while the local host is shown.
M.STATUS_REFRESH_MS = 5000
-- Diagnostics are killed after this long.
M.DIAGNOSE_TIMEOUT_MS = 12000

-- The command a PowerShell tab asks the local login shell to run. host.luau's
-- spawn hook swaps it for native PowerShell; nothing else ever contains it.
-- Keep the value stable: tab titles of already open PowerShell tabs match it.
M.MARKER = "__TERN_WSL_HELPER_NATIVE_POWERSHELL_02__"

M.GROUP = "WSL Helper"

-- Where the settings are in tern.kv, and the format of that value.
local KV_KEY = "settings"
local KV_FORMAT = 1

-- Settings ---------------------------------------------------------------------
--
-- Every value is checked when it is read as well as when it is saved: kv.json
-- is a plain file, and these values end up in argument lists, a UNC path and
-- one shell command line (the ssh tab).

local function plain(s: string, max: number): boolean
	return #s <= max and not s:find("[%c]")
end

export type Field = {
	key: string,
	label: string,
	hint: string,
	kind: "text" | "flag",
	-- Whether a text value is acceptable; unused for flags.
	check: (value: string) -> boolean,
}

M.FIELDS = {
	{
		key = "distro", label = "WSL distribution", kind = "text",
		hint = "as wsl.exe --list names it, e.g. Ubuntu",
		check = function(v) return plain(v, 64) and v:match("^[%w][%w%._%-]*$") ~= nil end,
	},
	{
		key = "user", label = "Linux user", kind = "text",
		hint = "the user WSL tabs and diagnostics run as",
		check = function(v) return plain(v, 32) and v:match("^[%a_][%w%._%-]*%$?$") ~= nil end,
	},
	{
		key = "home", label = "Linux home directory", kind = "text",
		hint = "an absolute path such as /home/me; empty for /home/<user>",
		check = function(v) return v == "" or (plain(v, 255) and v:sub(1, 1) == "/" and not v:find("[\\\"]")) end,
	},
	{
		key = "windows_home", label = "PowerShell start directory", kind = "text",
		hint = "a path such as C:\\Users\\me; empty for %USERPROFILE%",
		check = function(v) return v == "" or (plain(v, 255) and v:match("^%a:[\\/]") ~= nil and not v:find("\"", 1, true)) end,
	},
	{
		key = "prefer_pwsh", label = "Prefer PowerShell 7", kind = "flag",
		hint = "open pwsh.exe when it is installed, else Windows PowerShell",
		check = function(_v) return true end,
	},
	{
		key = "ssh_host", label = "SSH host", kind = "text",
		hint = "an alias from ~/.ssh/config inside WSL, or user@host",
		check = function(v) return plain(v, 255) and v:match("^[%w_][%w%._@%-]*$") ~= nil end,
	},
	{
		key = "lan_address", label = "LAN address", kind = "text",
		hint = "the address diagnostics ping, e.g. 192.168.1.20",
		check = function(v) return plain(v, 255) and v:match("^[%w][%w%.:%-]*$") ~= nil end,
	},
} :: { Field }

local FIELD: { [string]: Field } = {}
for _, field in ipairs(M.FIELDS) do FIELD[field.key] = field end

local function valid(field: Field, value: any): boolean
	if field.kind == "flag" then return type(value) == "boolean" end
	return type(value) == "string" and field.check(value)
end

local warned = false

-- The saved overrides, as stored: unchecked, {} when there are none or the
-- store cannot be read.
local function overrides(): { [string]: any }
	local ok, stored = pcall(tern.kv.get, KV_KEY)
	if not ok then
		if not warned then
			warned = true
			tern.log.warn("wsl-helper: cannot read its settings; using the defaults", tostring(stored))
		end
		return {}
	end
	if type(stored) ~= "table" or stored.v ~= KV_FORMAT or type(stored.values) ~= "table" then return {} end
	return stored.values
end

-- The settings in effect: the defaults, with each valid saved value over them.
function M.settings(): Settings
	local saved = overrides()
	local out: { [string]: any } = {}
	for _, field in ipairs(M.FIELDS) do
		local value = saved[field.key]
		out[field.key] = if valid(field, value) then value else (M.DEFAULTS :: any)[field.key]
	end
	return (out :: any) :: Settings
end

-- Saves one setting; nil, or the default itself, goes back to the default.
-- Returns false and why when the value is not acceptable or cannot be saved.
function M.set(key: string, value: (string | boolean)?): (boolean, string?)
	local field = FIELD[key]
	if not field then return false, "no such setting" end
	local default = (M.DEFAULTS :: any)[key]
	if value ~= nil and value ~= default and not valid(field, value) then
		return false, if field.kind == "flag" then "expected on or off" else "expected " .. field.hint
	end
	-- Keep only what is still valid, so one bad hand edit doesn't stay forever.
	local keep: { [string]: any } = {}
	local count = 0
	for k, v in pairs(overrides()) do
		local f = FIELD[k]
		if f and k ~= key and valid(f, v) then
			keep[k] = v
			count += 1
		end
	end
	if value ~= nil and value ~= default then
		keep[key] = value
		count += 1
	end
	local ok, err = pcall(tern.kv.set, KV_KEY, if count > 0 then { v = KV_FORMAT, values = keep } else nil)
	if not ok then return false, M.firstLine(err) end
	return true, nil
end

-- Forgets every saved setting.
function M.reset(): (boolean, string?)
	local ok, err = pcall(tern.kv.set, KV_KEY, nil)
	if not ok then return false, M.firstLine(err) end
	return true, nil
end

-- Helpers ------------------------------------------------------------------------

function M.isWindows(): boolean
	return tern.runtime.os == "windows"
end

-- The first line of an error or other value, for a toast's second line.
function M.firstLine(value: any): string
	return (tostring(value):match("^[^\r\n]*") or "")
end

function M.trim(s: string): string
	return (s:match("^%s*(.-)%s*$") or "")
end

-- The Linux home of the configured user.
function M.linuxHome(s: Settings): string
	return if s.home ~= "" then s.home else "/home/" .. s.user
end

-- That home as Windows sees it (UNC path).
function M.wslHome(s: Settings): string
	return "\\\\wsl.localhost\\" .. s.distro .. (M.linuxHome(s):gsub("/+$", ""):gsub("/", "\\"))
end

-- Where PowerShell tabs start, from this context's environment.
function M.windowsHome(s: Settings): string
	if s.windows_home ~= "" then return s.windows_home end
	return tern.getenv("USERPROFILE") or ((tern.getenv("SystemDrive") or "C:") .. "\\")
end

-- The distribution a Windows path into WSL (\\wsl.localhost\<distro>\…, or the
-- older \\wsl$\<distro>\…) belongs to, else nil.
function M.distroOf(path: string): string?
	if path:sub(1, 2) ~= "\\\\" then return nil end
	local server, distro = path:match("^\\\\([^\\]+)\\([^\\]+)")
	if not server or not distro then return nil end
	server = server:lower()
	if server == "wsl.localhost" or server == "wsl$" then return distro end
	return nil
end

-- Whether a spawn (program + args) is the PowerShell marker launch.
function M.isMarked(program: any, args: any): boolean
	if type(program) == "string" and program:find(M.MARKER, 1, true) then return true end
	if type(args) ~= "table" then return false end
	for _, arg in ipairs(args) do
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
