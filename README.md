# Script Updater

Web app: https://hirosisa.github.io/script-updater/

Paste a script, click Replace script. The app writes `script.lua` in this repo through the GitHub API.

Friend's loadstring link (never changes):

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/hirosisa/script-updater/main/loader.lua"))()
```

`loader.lua` looks up the current commit sha through the GitHub API and fetches `script.lua` at that sha, so GitHub's CDN cache never serves an old version. If the API call fails it falls back to the `main` raw URL with a timestamp.

## Token

The app asks once for a fine-grained GitHub token with **Contents: read & write** on this repo only. It is stored in the browser's localStorage.
