-- Loader: resolves the newest commit of script.lua, then fetches that exact commit.
-- Lookup URLs carry a unique suffix each run. Without it, the executor's in-session
-- HttpGet cache (and GitHub's 5-minute raw cache) returns the previous run's response
-- for the same URL, so a re-pushed script only showed up after rejoining.
-- github.com does not rate-limit anonymous reads like api.github.com does (60/hour).
local REPO = "hirosisa/script-updater"

local function nonce()
	local n = 0
	local ok, env = pcall(getgenv)
	if ok and type(env) == "table" then
		env.__script_updater_n = (tonumber(env.__script_updater_n) or 0) + 1
		n = env.__script_updater_n
	end
	return tostring(os.time()) .. "-" .. tostring(n) .. "-" .. tostring(math.random(100000, 999999))
end

local function get(url)
	local ok, res = pcall(function()
		return game:HttpGet(url)
	end)
	if ok and type(res) == "string" then
		return res
	end
	return nil
end

local function shaFrom(text, pattern)
	local hex = text and text:match(pattern)
	if hex and #hex >= 40 then
		return hex:sub(-40)
	end
	return nil
end

local sha

-- 1. Commit feed on github.com: newest commit first, no CDN cache, accepts a query suffix.
do
	local atom = get("https://github.com/" .. REPO .. "/commits/main.atom?n=" .. nonce())
	sha = shaFrom(atom, "Grit::Commit/(%x+)")
end

-- 2. Git info/refs: no rate limit, but rejects any extra query parameter (404).
if not sha then
	local refs = get("https://github.com/" .. REPO .. ".git/info/refs?service=git-upload-pack")
	sha = shaFrom(refs, "(%x+)%s+refs/heads/main")
end

-- 3. Public API fallback; can return 403 when the anonymous hourly limit is spent.
if not sha then
	local api = get("https://api.github.com/repos/" .. REPO .. "/commits/main?n=" .. nonce())
	sha = shaFrom(api, '"sha"%s*:%s*"(%x+)"')
end

local url
if sha then
	url = "https://raw.githubusercontent.com/" .. REPO .. "/" .. sha .. "/script.lua"
else
	url = "https://raw.githubusercontent.com/" .. REPO .. "/main/script.lua?n=" .. nonce()
end

return loadstring(game:HttpGet(url))()
