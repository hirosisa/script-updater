# Script Updater

Public repo for the friend's loadstring link:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/hirosisa/script-updater/main/loader.lua"))()
```

`loader.lua` looks up the current commit sha of `main` through `https://github.com/hirosisa/script-updater.git/info/refs?service=git-upload-pack` (no cache, no rate limit) and fetches `script.lua` at that sha, so GitHub's CDN cache never serves an old version. If that fails it asks the GitHub API for the sha; if that also fails it falls back to the `main` raw URL with a timestamp (which can be up to 5 minutes stale).

The editor app runs locally on my PC (`start.bat` in the local `script-updater` folder). It writes `script.lua` and pushes with plain git, so no token is needed.
