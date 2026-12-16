# Script Updater

Public repo for the friend's loadstring link:

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/hirosisa/script-updater/main/loader.lua"))()
```

`loader.lua` looks up the current commit sha through the GitHub API and fetches `script.lua` at that sha, so GitHub's CDN cache never serves an old version. If the API call fails it falls back to the `main` raw URL with a timestamp.

The editor app runs locally on my PC (`start.bat` in the local `script-updater` folder). It writes `script.lua` and pushes with plain git, so no token is needed.
