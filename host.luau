-- Host half: turns the PowerShell marker launch from window.luau into a native
-- Windows PowerShell process. Every other spawn passes through untouched.
local C = require("./common")

-- The first PowerShell executable that exists, or nil.
local function powershell(): string?
	local root = tern.getenv("SystemRoot") or "C:\\Windows"
	local candidates = {}
	if C.CONFIG.prefer_pwsh then
		local pf = tern.getenv("ProgramFiles") or "C:\\Program Files"
		table.insert(candidates, pf .. "\\PowerShell\\7\\pwsh.exe")
	end
	table.insert(candidates, root .. "\\System32\\WindowsPowerShell\\v1.0\\powershell.exe")
	for _, path in ipairs(candidates) do
		local ok, found = pcall(tern.fs.exists, path)
		if ok and found then return path end
	end
	return nil
end

-- Resolved once: the spawn hook has a 50 ms budget and runs for every new pane.
local program: string? = nil
local resolved = false

tern.on("spawn", function(spec: SpawnSpec): SpawnSpec?
	if not C.isWindows() or not C.isMarked(spec.program, spec.args) then return nil end
	if not resolved then
		program, resolved = powershell(), true
	end
	if not program then
		tern.log.warn("wsl-helper: no PowerShell executable found; leaving the spawn unchanged")
		return nil
	end
	-- Edit the given spec in place so Tern's own env variables survive.
	spec.program = program
	spec.args = { "-NoLogo" }
	spec.cwd = C.windowsHome()
	return spec
end)
