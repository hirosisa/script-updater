-- Loader: resolves the newest commit of script.lua, so nothing is ever cached.
local REPO = "hirosisa/script-updater"
local ok, res = pcall(function()
	return game:HttpGet("https://api.github.com/repos/" .. REPO .. "/commits/main?t=" .. os.time())
end)
local url
if ok and type(res) == "string" then
	local sha = res:match('"sha"%s*:%s*"(%x+)"')
	if sha then
		url = "https://raw.githubusercontent.com/" .. REPO .. "/" .. sha .. "/script.lua"
	end
end
if not url then
	url = "https://raw.githubusercontent.com/" .. REPO .. "/main/script.lua?t=" .. os.time()
end
return loadstring(game:HttpGet(url))()
