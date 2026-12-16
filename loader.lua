-- Loader: resolves the newest commit of script.lua, then fetches that exact commit.
-- github.com is used first because the anonymous api.github.com limit (60/hour per IP)
-- gets used up quickly and then returns 403. raw.githubusercontent.com main URL is
-- cached for 5 minutes, so it is only the last resort.
local REPO = "hirosisa/script-updater"

local function get(url)
	local ok, res = pcall(function()
		return game:HttpGet(url)
	end)
	if ok and type(res) == "string" then
		return res
	end
	return nil
end

local sha
local refs = get("https://github.com/" .. REPO .. ".git/info/refs?service=git-upload-pack")
if refs then
	-- git protocol prefixes the line with a 4-hex length, so keep only the 40-hex sha.
	local raw = refs:match("(%x+)%s+refs/heads/main")
	if raw and #raw >= 40 then
		sha = raw:sub(-40)
	end
end
if not sha then
	local api = get("https://api.github.com/repos/" .. REPO .. "/commits/main?t=" .. os.time())
	if api then
		sha = api:match('"sha"%s*:%s*"(%x+)"')
	end
end

local url
if sha then
	url = "https://raw.githubusercontent.com/" .. REPO .. "/" .. sha .. "/script.lua"
else
	url = "https://raw.githubusercontent.com/" .. REPO .. "/main/script.lua?t=" .. os.time()
end

return loadstring(game:HttpGet(url))()
