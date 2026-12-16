# Script Updater

Web app: https://hirosisa.github.io/script-updater/

Paste a script, click Replace script. The app writes `script.lua` in this repo through the GitHub API.

Friend's loadstring link (never changes):

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/hirosisa/script-updater/main/loader.lua"))()
```

`loader.lua` appends a timestamp when fetching `script.lua` so the latest version is always served.

## Token

The app asks once for a fine-grained GitHub token with **Contents: read & write** on this repo only. It is stored in the browser's localStorage.
