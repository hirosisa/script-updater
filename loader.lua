-- Loader: always fetches the latest script, bypassing GitHub's CDN cache.
local url = "https://raw.githubusercontent.com/hirosisa/script-updater/main/script.lua?t=" .. os.time()
return loadstring(game:HttpGet(url))()
