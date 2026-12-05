-- Host half: turns the PowerShell marker launch from window.luau into a native
-- Windows PowerShell process. Every other spawn passes through untouched.
local C = require("./common")

local WINDOWS = C.isWindows()

local function exists(path: string): boolean
	local ok, found = pcall(tern.fs.exists, path)
	return ok and found == true
end

-- The PowerShell executable to start, or nil when none is installed. Looked up
-- for each PowerShell tab (a few exists calls), so installing or removing
-- PowerShell 7 takes effect at once.
local function powershell(preferPwsh: boolean): string?
	local candidates = {}
	if preferPwsh then
		local programFiles = tern.getenv("ProgramFiles") or "C:\\Program Files"
		table.insert(candidates, programFiles .. "\\PowerShell\\7\\pwsh.exe")
		local localAppData = tern.getenv("LOCALAPPDATA")
		if localAppData then
			-- The Microsoft Store and winget put PowerShell 7 here.
			table.insert(candidates, localAppData .. "\\Microsoft\\WindowsApps\\pwsh.exe")
		end
	end
	local root = tern.getenv("SystemRoot") or "C:\\Windows"
	table.insert(candidates, root .. "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
	for _, path in ipairs(candidates) do
		if exists(path) then return path end
	end
	return nil
end

local function rewrite(spec: SpawnSpec): SpawnSpec?
	local settings = C.settings()
	local program = powershell(settings.prefer_pwsh)
	if not program then
		tern.log.warn("wsl-helper: no PowerShell executable found; leaving the spawn unchanged")
		return nil
	end
	-- Edit the given spec in place so the variables Tern set in spec.env survive.
	spec.program = program
	spec.args = { "-NoLogo" }
	-- Keep a Windows directory the tab was asked to start in; anything else
	-- (none, or a path inside WSL) becomes the Windows home.
	local cwd = spec.cwd
	if type(cwd) ~= "string" or not cwd:match("^%a:[\\/]") then
		spec.cwd = C.windowsHome(settings)
	end
	return spec
end

-- The filter runs before every shell pane starts and the pane waits for it
-- (50 ms), so everything but the marker launch returns at once. A filter that
-- raises is toasted in every window: failures are logged instead, and the
-- spawn goes on unchanged.
tern.on("spawn", function(spec: SpawnSpec): SpawnSpec?
	if not WINDOWS or type(spec) ~= "table" or not C.isMarked(spec.program, spec.args) then
		return nil
	end
	local ok, result = pcall(rewrite, spec)
	if ok then return result end
	tern.log.warn("wsl-helper: could not prepare the PowerShell tab", C.firstLine(result))
	return nil
end)
