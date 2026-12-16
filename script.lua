-- ZY suite: zombie ESP + FOV aimbot (smoothly turns the game's own camera) + a small panel with an unload button.
-- Everything stays client-side: no remote is hooked or rewritten.
local Players = game:GetService('Players')
local RunService = game:GetService('RunService')
local UserInputService = game:GetService('UserInputService')
local lp = Players.LocalPlayer

local function zombieFolder()
    return workspace:FindFirstChild('ZY_Zombies')
end

local state = {
    esp = true, espMode = 'zombie', aim = true, silent = false, remote = true, torso = false,
    noRecoil = true, noSpread = false, instaInteract = true, reviveTp = false, autoShoot = false, cframeSpeed = false,
    autoReload = true,
    dodge = false, overcharge = false, preset = 'Widia',
    dodgeBudget = 1, -- fraction of sprint speed the dodge may use
    fov = 120,     -- pixels from the crosshair
    smooth = 1,    -- 0..1, per-frame pull toward the target (1 = instant)
    range = 1000,  -- studs
    labelRange = 400, -- studs; ESP labels past this are hidden
    uiOpen = false,
    alive = true,
    autoRearm = 0, -- frames of released trigger to create a fresh press edge
    toggleButtons = {},
}

-- Custom preset: one priority list per weapon slot, chosen in the panel. Kept in
-- one table because this file sits close to Luau's 200-locals-per-function limit.
-- Categories: Skill (the ranged specials and spitters), Proximity (anything
-- inside the close ring), Big (big rigs and the fast ones), Small (the rest).
-- rank 1 is shot first. override forces the 2nd weapon's list while ticked.
local cp = {
    CATS = { 'Skill', 'Proximity', 'Big', 'Small' },
    lists = {
        main = { 'Skill', 'Proximity', 'Big', 'Small' },
        second = { 'Proximity', 'Skill', 'Big', 'Small' },
    },
    override = false,
    slotAt = -math.huge,
    slotVal = 'main',
    shown = '',
    refresh = function() end, -- replaced once the panel is built
}
state.custom = cp

-- Runs under two loaders: the MCP live-reload (which injects STATE and tears the
-- old copy down) and Dad's own executor (plain loadstring, no STATE at all).
-- Under the plain loader nothing tears a previous run down, so do it here first:
-- a stacked copy means two camera hooks and the game stops shooting.
if type(getgenv().ZY_SUITE_UNLOAD) == 'function' then
    pcall(getgenv().ZY_SUITE_UNLOAD)
end
do
    local holder = (gethui and gethui()) or game:GetService('CoreGui')
    for _, c in ipairs(holder:GetChildren()) do
        if c.Name == 'ZY_Suite' then pcall(function() c:Destroy() end) end
    end
end

-- live-reload injects STATE; a plain execute does not, so shim it so this one
-- file works under both loaders.
STATE = STATE or {
    onCleanup = function(fn) state.cleanupFn = fn end,
    alive = function() return state.alive end,
}

local ON = Color3.fromRGB(126, 214, 138)
local OFF = Color3.fromRGB(120, 120, 126)

-- the click handlers live further down, once everything they touch exists
local onToggleEsp, onToggleAim, onToggleSilent, onToggleRemote, onToggleRecoil, onToggleSpread, onToggleInteract, onToggleReviveTp, onToggleAutoShoot, onToggleCFSpeed, onToggleDodge, onToggleOvercharge, onToggleAutoReload
local refreshToggles

-- everything this run creates is registered here, so one unload takes it all down
local tracked = {}       -- model -> ESP entry
local connections = {}
local gui, fovCircle, panel, button

local function onConnect(signal, handler)
    local conn = signal:Connect(handler)
    connections[#connections + 1] = conn
    return conn
end

refreshToggles = function()
    for _, t in ipairs(state.toggleButtons) do
        local on = t.get()
        if t.dot then
            -- styled rows: the state is a small dot on the right, not a word
            t.button.Text = t.text
            t.button.TextColor3 = on and Color3.fromRGB(236, 236, 240) or Color3.fromRGB(150, 150, 158)
            t.dot.BackgroundColor3 = on and ON or Color3.fromRGB(64, 64, 72)
        else
            t.button.Text = t.text .. (on and '   ON' or '   OFF')
            t.button.TextColor3 = on and ON or OFF
        end
    end
end

-- ---------- panel ----------
local function buildGui()
    gui = Instance.new('ScreenGui')
    gui.Name = 'ZY_Suite'
    gui.ResetOnSpawn = false
    gui.IgnoreGuiInset = true
    gui.DisplayOrder = 60
    gui.Parent = (gethui and gethui()) or game:GetService('CoreGui')

    fovCircle = Instance.new('Frame')
    fovCircle.Name = 'FovCircle'
    fovCircle.AnchorPoint = Vector2.new(0.5, 0.5)
    fovCircle.Position = UDim2.fromScale(0.5, 0.5)
    fovCircle.BackgroundTransparency = 1
    fovCircle.BorderSizePixel = 0
    fovCircle.Size = UDim2.fromOffset(state.fov * 2, state.fov * 2)
    fovCircle.Parent = gui
    Instance.new('UICorner', fovCircle).CornerRadius = UDim.new(1, 0)
    local fovStroke = Instance.new('UIStroke', fovCircle)
    fovStroke.Color = Color3.fromRGB(255, 255, 255)
    fovStroke.Transparency = 0.82
    fovStroke.Thickness = 1

    panel = Instance.new('Frame')
    panel.Name = 'Panel'
    panel.AnchorPoint = Vector2.new(1, 1)
    panel.Position = UDim2.new(1, -16, 1, -16)
    panel.Size = UDim2.fromOffset(272, 356)
    -- rows: FOV 222, SMOOTH 244, RANGE 266, ESP RANGE 288, preset 310, unload 332
    panel.BackgroundColor3 = Color3.fromRGB(18, 18, 20)
    panel.BackgroundTransparency = 0.15
    panel.BorderSizePixel = 0
    panel.Visible = false
    panel.Parent = gui
    Instance.new('UICorner', panel).CornerRadius = UDim.new(0, 6)
    local stroke = Instance.new('UIStroke', panel)
    stroke.Color = Color3.fromRGB(60, 60, 64)
    stroke.Thickness = 1
    -- one accent line along the top edge, the only colour in the chrome
    local accent = Instance.new('Frame')
    accent.Name = 'Accent'
    accent.Size = UDim2.new(1, 0, 0, 2)
    accent.BackgroundColor3 = Color3.fromRGB(110, 150, 220)
    accent.BorderSizePixel = 0
    accent.Parent = panel
    Instance.new('UICorner', accent).CornerRadius = UDim.new(0, 2)

    local title = Instance.new('TextLabel')
    title.BackgroundTransparency = 1
    title.Position = UDim2.fromOffset(10, 7)
    title.Size = UDim2.fromOffset(128, 12)
    title.Font = Enum.Font.GothamBold
    title.TextSize = 10
    title.TextXAlignment = Enum.TextXAlignment.Left
    title.TextColor3 = Color3.fromRGB(140, 140, 145)
    title.Text = 'ZY'
    title.Parent = panel

    local partLabel = Instance.new('TextLabel')
    partLabel.BackgroundTransparency = 1
    partLabel.Position = UDim2.fromOffset(216, 7)
    partLabel.Size = UDim2.fromOffset(46, 12)
    partLabel.Font = Enum.Font.GothamBold
    partLabel.TextSize = 10
    partLabel.TextXAlignment = Enum.TextXAlignment.Right
    partLabel.TextColor3 = Color3.fromRGB(140, 140, 145)
    partLabel.Text = 'HEAD'
    partLabel.Parent = panel
    state.partLabel = partLabel

    local function addToggle(text, x, y, getter, onClick)
        local b = Instance.new('TextButton')
        b.Name = text
        b.Position = UDim2.fromOffset(x, y)
        b.Size = UDim2.fromOffset(122, 20)
        b.BackgroundColor3 = Color3.fromRGB(30, 30, 34)
        b.BorderSizePixel = 0
        b.AutoButtonColor = true
        b.Font = Enum.Font.GothamBold
        b.TextSize = 10
        b.TextXAlignment = Enum.TextXAlignment.Left
        b.TextColor3 = ON
        b.Text = text
        b.Parent = panel
        b.BackgroundColor3 = Color3.fromRGB(24, 24, 28)
        Instance.new('UICorner', b).CornerRadius = UDim.new(0, 4)
        local bStroke = Instance.new('UIStroke', b)
        bStroke.Color = Color3.fromRGB(44, 44, 50)
        bStroke.Thickness = 1
        local pad = Instance.new('UIPadding', b)
        pad.PaddingLeft = UDim.new(0, 8)
        local dot = Instance.new('Frame')
        dot.Name = 'StateDot'
        dot.AnchorPoint = Vector2.new(1, 0.5)
        dot.Position = UDim2.new(1, -8, 0.5, 0)
        dot.Size = UDim2.fromOffset(6, 6)
        dot.BorderSizePixel = 0
        dot.Parent = b
        Instance.new('UICorner', dot).CornerRadius = UDim.new(1, 0)
        state.toggleButtons[#state.toggleButtons + 1] = { button = b, text = text, get = getter, dot = dot }
        b.MouseButton1Click:Connect(onClick)
    end

    local function addHeader(text, x, y)
        local l = Instance.new('TextLabel')
        l.BackgroundTransparency = 1
        l.Position = UDim2.fromOffset(x, y)
        l.Size = UDim2.fromOffset(122, 12)
        l.Font = Enum.Font.GothamBold
        l.TextSize = 9
        l.TextXAlignment = Enum.TextXAlignment.Left
        l.TextColor3 = Color3.fromRGB(110, 150, 220)
        l.Text = text
        l.Parent = panel
    end

    -- left column: the aim group, kept together
    addHeader('AIM', 10, 24)
    addToggle('AIM', 10, 40, function() return state.aim end, function() onToggleAim() end)
    addToggle('SILENT', 10, 62, function() return state.silent end, function() onToggleSilent() end)
    addToggle('REMOTE', 10, 84, function() return state.remote end, function() onToggleRemote() end)
    addToggle('NO RECOIL', 10, 106, function() return state.noRecoil end, function() onToggleRecoil() end)
    addToggle('NO SPREAD', 10, 128, function() return state.noSpread end, function() onToggleSpread() end)

    -- right column: the ones that act on their own, then the rest
    addHeader('RISK', 140, 24)
    addToggle('AUTO SHOOT', 140, 40, function() return state.autoShoot end, function() onToggleAutoShoot() end)
    addToggle('AUTO REVIVE', 140, 62, function() return state.reviveTp end, function() onToggleReviveTp() end)
    addToggle('AUTO DODGE', 140, 84, function() return state.dodge end, function() onToggleDodge() end)

    addHeader('MISC', 140, 106)
    addToggle('ESP', 140, 122, function() return state.esp end, function() onToggleEsp() end)
    addToggle('AUTO RELOAD', 140, 144, function() return state.autoReload end, function() onToggleAutoReload() end)
    addToggle('INTERACT', 140, 166, function() return state.instaInteract end, function() onToggleInteract() end)
    addToggle('OVERCHARGE', 140, 188, function() return state.overcharge end, function() onToggleOvercharge() end)
    addToggle('CFRAME SPEED', 140, 210, function() return state.cframeSpeed end, function() onToggleCFSpeed() end)

    local presetBtn = Instance.new('TextButton')
    presetBtn.Name = 'Preset'
    presetBtn.Position = UDim2.fromOffset(10, 310)
    presetBtn.Size = UDim2.fromOffset(252, 20)
    presetBtn.BackgroundColor3 = Color3.fromRGB(30, 30, 34)
    presetBtn.BorderSizePixel = 0
    presetBtn.AutoButtonColor = true
    presetBtn.Font = Enum.Font.GothamBold
    presetBtn.TextSize = 10
    presetBtn.TextXAlignment = Enum.TextXAlignment.Left
    presetBtn.TextColor3 = Color3.fromRGB(220, 220, 224)
    presetBtn.Text = 'PRESET   ' .. string.upper(state.preset)
    presetBtn.Parent = panel
    Instance.new('UICorner', presetBtn).CornerRadius = UDim.new(0, 4)
    presetBtn.MouseButton1Click:Connect(function()
        local order = { 'Widia', 'Trung', 'Optimal', 'Custom' }
        local i = 1
        for idx, name in ipairs(order) do
            if name == state.preset then i = idx end
        end
        state.preset = order[i % #order + 1]
        presetBtn.Text = 'PRESET   ' .. string.upper(state.preset)
        cp.refresh()
    end)

    -- custom preset editor: two boxes (main weapon / 2nd weapon) left of the
    -- panel, one dropdown per priority rank, plus the override toggle
    local function panelStyle(f)
        f.BackgroundColor3 = Color3.fromRGB(18, 18, 20)
        f.BackgroundTransparency = 0.15
        f.BorderSizePixel = 0
        Instance.new('UICorner', f).CornerRadius = UDim.new(0, 6)
        local s = Instance.new('UIStroke', f)
        s.Color = Color3.fromRGB(60, 60, 64)
        s.Thickness = 1
    end
    local function cpText(parent, text, x, y, w, h, align, size)
        local l = Instance.new('TextLabel')
        l.BackgroundTransparency = 1
        l.Position = UDim2.fromOffset(x, y)
        l.Size = UDim2.fromOffset(w, h)
        l.Font = Enum.Font.GothamBold
        l.TextSize = size or 9
        l.TextXAlignment = align or Enum.TextXAlignment.Left
        l.TextColor3 = Color3.fromRGB(140, 140, 145)
        l.Text = text
        l.Parent = parent
        return l
    end
    local function cpButton(parent, x, y, w, z)
        local b = Instance.new('TextButton')
        b.Position = UDim2.fromOffset(x, y)
        b.Size = UDim2.fromOffset(w, 20)
        b.BackgroundColor3 = Color3.fromRGB(30, 30, 34)
        b.BorderSizePixel = 0
        b.AutoButtonColor = true
        b.Font = Enum.Font.GothamBold
        b.TextSize = 10
        b.TextXAlignment = Enum.TextXAlignment.Left
        b.TextColor3 = Color3.fromRGB(220, 220, 224)
        b.ZIndex = z or 1
        b.Parent = parent
        Instance.new('UICorner', b).CornerRadius = UDim.new(0, 4)
        return b
    end

    local cpFrame = Instance.new('Frame')
    cpFrame.Name = 'CustomPreset'
    cpFrame.AnchorPoint = Vector2.new(1, 1)
    cpFrame.Position = UDim2.new(1, -296, 1, -16)
    cpFrame.Size = UDim2.fromOffset(264, 164)
    cpFrame.Visible = false
    cpFrame.Parent = gui
    panelStyle(cpFrame)
    cpText(cpFrame, 'CUSTOM PRIORITY', 10, 7, 120, 12)
    cp.activeLabel = cpText(cpFrame, 'ACTIVE: MAIN', 134, 7, 120, 12, Enum.TextXAlignment.Right)
    cp.frame = cpFrame

    -- each rank is a label plus an up and a down arrow: one click moves it one
    -- place, so the order is set by hand without opening a menu
    local cpRows = {}

    local function cpRefreshRows()
        for key, rows in pairs(cpRows) do
            for i, b in ipairs(rows) do
                b.Text = i .. '   ' .. string.upper(cp.lists[key][i])
                b.TextColor3 = i == 1 and Color3.fromRGB(110, 150, 220) or Color3.fromRGB(220, 220, 224)
            end
        end
    end

    for _, col in ipairs({ { 'main', 10, 'MAIN WEAPON' }, { 'second', 134, '2ND WEAPON' } }) do
        local key, x = col[1], col[2]
        cpText(cpFrame, col[3], x, 24, 120, 12)
        cpRows[key] = {}
        for i = 1, 4 do
            local y = 40 + (i - 1) * 22
            local label = cpButton(cpFrame, x, y, 92)
            label.AutoButtonColor = false
            cpRows[key][i] = label

            local up = cpButton(cpFrame, x + 94, y, 13)
            local down = cpButton(cpFrame, x + 107, y, 13)
            up.Text = '^'
            down.Text = 'v'
            up.TextXAlignment = Enum.TextXAlignment.Center
            down.TextXAlignment = Enum.TextXAlignment.Center
            up.MouseButton1Click:Connect(function()
                local list = cp.lists[key]
                if i > 1 then list[i], list[i - 1] = list[i - 1], list[i] end
                cpRefreshRows()
            end)
            down.MouseButton1Click:Connect(function()
                local list = cp.lists[key]
                if i < #list then list[i], list[i + 1] = list[i + 1], list[i] end
                cpRefreshRows()
            end)
        end
    end
    cpRefreshRows()

    -- the editor shows only while the panel is open and the preset is Custom
    function cp.refresh()
        cpFrame.Visible = (state.uiOpen and state.preset == 'Custom') and true or false
    end

    local ov = cpButton(cpFrame, 10, 130, 244)
    state.toggleButtons[#state.toggleButtons + 1] = {
        button = ov, text = 'OVERRIDE: USE 2ND LIST', get = function() return cp.override end,
    }
    ov.MouseButton1Click:Connect(function()
        cp.override = not cp.override
        cp.slotAt = -math.huge
        refreshToggles()
    end)

    -- a value row: name and number on the left, - and + buttons on the right
    local function addSetting(text, y, min, max, step, fmt, get, set)
        local l = Instance.new('TextLabel')
        l.BackgroundTransparency = 1
        l.Position = UDim2.fromOffset(10, y)
        l.Size = UDim2.fromOffset(186, 20)
        l.Font = Enum.Font.GothamBold
        l.TextSize = 10
        l.TextXAlignment = Enum.TextXAlignment.Left
        l.TextColor3 = Color3.fromRGB(220, 220, 224)
        l.Text = text .. '  ' .. fmt(get())
        l.Parent = panel

        local function addButton(symbol, x, dir)
            local b = Instance.new('TextButton')
            b.Position = UDim2.fromOffset(x, y)
            b.Size = UDim2.fromOffset(26, 20)
            b.BackgroundColor3 = Color3.fromRGB(34, 34, 38)
            b.BorderSizePixel = 0
            b.AutoButtonColor = true
            b.Font = Enum.Font.GothamBold
            b.TextSize = 12
            b.TextColor3 = Color3.fromRGB(230, 230, 230)
            b.Text = symbol
            b.Parent = panel
            Instance.new('UICorner', b).CornerRadius = UDim.new(0, 4)
            b.MouseButton1Click:Connect(function()
                set(math.clamp(get() + dir * step, min, max))
                l.Text = text .. '  ' .. fmt(get())
            end)
        end

        addButton('-', 206, -1)
        addButton('+', 234, 1)
    end

    addSetting('FOV', 222, 40, 600, 20,
        function(v) return tostring(math.floor(v + 0.5)) end,
        function() return state.fov end,
        function(v) state.fov = v; if fovCircle then fovCircle.Size = UDim2.fromOffset(v * 2, v * 2) end end)
    addSetting('SMOOTH', 244, 0.02, 1, 0.03,
        function(v) return string.format('%.2f', v) end,
        function() return state.smooth end,
        function(v) state.smooth = v end)
    addSetting('RANGE', 266, 50, 1000, 50,
        function(v) return tostring(math.floor(v + 0.5)) end,
        function() return state.range end,
        function(v) state.range = v end)
    addSetting('ESP RANGE', 288, 50, 1000, 50,
        function(v) return tostring(math.floor(v + 0.5)) end,
        function() return state.labelRange end,
        function(v) state.labelRange = v end)

    button = Instance.new('TextButton')
    button.Name = 'Unload'
    button.Position = UDim2.fromOffset(10, 332)
    button.Size = UDim2.fromOffset(252, 18)
    button.BackgroundColor3 = Color3.fromRGB(36, 36, 40)
    button.BorderSizePixel = 0
    button.AutoButtonColor = true
    button.Font = Enum.Font.GothamBold
    button.TextSize = 10
    button.TextColor3 = Color3.fromRGB(230, 230, 230)
    button.Text = 'UNLOAD'
    button.Parent = panel
    Instance.new('UICorner', button).CornerRadius = UDim.new(0, 4)

    refreshToggles()
end

buildGui()

-- ---------- insta interact ----------
-- Ported from PenguinHub's insta interact (combine/src/59-insta-interact.lua and
-- the 1 Hz slow sync that re-applies it): while the toggle is on, every
-- ProximityPrompt in the map has its HoldDuration pinned to 0, so a prompt that
-- normally makes you stand there holding E completes on a single tap. The
-- original duration is kept per prompt and written back when the toggle goes off
-- or the suite unloads. The 1 Hz pass exists because the game re-arms prompts and
-- resets HoldDuration on some of them; DescendantAdded covers streamed-in maps.
local promptSeen = setmetatable({}, { __mode = 'k' }) -- prompt -> true
local promptHold = setmetatable({}, { __mode = 'k' }) -- prompt -> original duration

local function addPrompt(prompt)
    if not prompt:IsA('ProximityPrompt') then return end
    promptSeen[prompt] = true
    if promptHold[prompt] == nil then promptHold[prompt] = prompt.HoldDuration end
    if prompt.HoldDuration ~= 0 then
        pcall(function() prompt.HoldDuration = 0 end)
    end
end

local function scanPrompts()
    local n = 0
    for _, desc in ipairs(workspace:GetDescendants()) do
        if desc:IsA('ProximityPrompt') then addPrompt(desc) end
        n = n + 1
        if n % 2000 == 0 then task.wait() end
    end
end

local function restorePrompts()
    for prompt, hold in pairs(promptHold) do
        if prompt.Parent then
            pcall(function() prompt.HoldDuration = hold end)
        end
    end
    table.clear(promptHold)
    table.clear(promptSeen)
end

local function setInstaInteract(on)
    state.instaInteract = on
    if on then
        task.spawn(scanPrompts)
    else
        restorePrompts()
    end
    refreshToggles()
end

-- on by default: the map already exists at load, so the enable path has to run
-- once here or only prompts that stream in later would ever get grabbed
if state.instaInteract then task.spawn(scanPrompts) end

onToggleInteract = function()
    setInstaInteract(not state.instaInteract)
end

onConnect(workspace.DescendantAdded, function(desc)
    if state.instaInteract then addPrompt(desc) end
end)

task.spawn(function()
    while state.alive do
        task.wait(1)
        if not state.alive then break end
        if state.instaInteract then
            for prompt in pairs(promptSeen) do
                if not prompt.Parent then
                    -- weak keys drop these on their own only after a GC cycle;
                    -- clearing them keeps the 1 Hz pass from walking corpses
                    promptSeen[prompt] = nil
                    promptHold[prompt] = nil
                elseif prompt.HoldDuration ~= 0 then
                    if promptHold[prompt] == nil then promptHold[prompt] = prompt.HoldDuration end
                    pcall(function() prompt.HoldDuration = 0 end)
                end
            end
        end
    end
end)

-- ---------- auto revive ----------
-- Confirmed against the live game by watching a real knockdown:
--   * the downed player's character gains a ZY_Downed Highlight child
--   * a ProximityPrompt with ActionText "Revive" and HoldDuration 2.5 appears
--     under that character, and is recreated several times while downed
--   * nothing sets a "downed" attribute, so gating on one found nothing at all
-- Gate is therefore the prompt itself, which is also the thing we need to fire.
-- fireproximityprompt ignores the 2.5s hold, so the revive lands on a single
-- call. All of this is event driven: no per-frame scan, no polling.
local REVIVE_COOLDOWN = 1.5
local reviveNext = {}

local function revivePromptIn(ch)
    for _, d in ipairs(ch:GetDescendants()) do
        if d:IsA('ProximityPrompt') and d.Enabled
            and string.find(string.lower(d.ActionText or ''), 'revive', 1, true) then
            return d
        end
    end
    return nil
end

-- the body to stand under. The prompt usually hangs off a ZY_Revived marker
-- that floats ABOVE the downed body, so using the prompt's own part as the
-- anchor and stepping 4 studs down still leaves the player standing on top of
-- them. Anchor to the body itself instead.
local function reviveAnchor(prompt, ch)
    local hrp = ch:FindFirstChild('HumanoidRootPart')
    if hrp then return hrp end
    local p = prompt and prompt.Parent
    if p and p:IsA('BasePart') then return p end
    if p and p.Parent and p.Parent:IsA('BasePart') then return p.Parent end
    return nil
end

-- Move under the downed body, fire its prompt, then put the player back.
-- fireproximityprompt is one-shot and silently does nothing when the engine
-- thinks the prompt is out of range or has no line of sight, which is exactly
-- what "teleported but never fired" looks like. So the prompt is forced ready
-- (enabled, no line-of-sight requirement) and fired on a short retry loop while
-- the player stays in range, then everything is put back.
local REVIVE_TRIES = 8
local REVIVE_STEP = 0.05
local REVIVE_RECHECK = 1.0   -- if they are still down after this, go again
local reviveToken = {}       -- player -> counter, cancels stale retry chains

local function doRevive(p, ch, prompt)
    local myChar = lp.Character
    local myHrp = myChar and myChar:FindFirstChild('HumanoidRootPart')
    if not myHrp then return false, 'no self' end
    if not prompt or not prompt.Parent then return false, 'no prompt' end

    local anchor = reviveAnchor(prompt, ch)
    if not anchor then return false, 'no anchor' end

    local wasLos = prompt.RequiresLineOfSight
    local wasEnabled = prompt.Enabled

    local home = myHrp.CFrame
    -- exactly 4 studs below the downed body, along world down so it is under
    -- them rather than on top
    local target = anchor.Position - Vector3.new(0, 4, 0)

    pcall(function()
        prompt.RequiresLineOfSight = false
        prompt.Enabled = true
    end)
    myHrp.CFrame = CFrame.new(target) * (home - home.Position)

    local fired = 0
    task.spawn(function()
        for _ = 1, REVIVE_TRIES do
            if not state.alive then break end
            if prompt.Parent and prompt.Enabled then
                if type(fireproximityprompt) == 'function' then
                    pcall(fireproximityprompt, prompt)
                else
                    pcall(function() prompt:InputHoldBegin() end)
                    pcall(function() prompt:InputHoldEnd() end)
                end
                fired = fired + 1
            end
            task.wait(REVIVE_STEP)
        end

        pcall(function()
            if prompt.Parent then
                prompt.RequiresLineOfSight = wasLos
                prompt.Enabled = wasEnabled
            end
        end)

        local back = lp.Character and lp.Character:FindFirstChild('HumanoidRootPart')
        if back then back.CFrame = home end
    end)

    return true, 'fired'
end

-- A revive can fail: the prompt is rebuilt mid-air, the server rejects the
-- press, the body moves while we are under it. One attempt is not enough, so
-- after REVIVE_RECHECK the player is checked again and the whole cycle repeats
-- for as long as they stay downed. A token per player makes each new chain
-- cancel the previous one, so retries never stack.
local function stillDowned(p, ch)
    if not ch or not ch.Parent then return false end
    if revivePromptIn(ch) then return true end
    -- the highlight the game adds while downed; survives between prompt rebuilds
    for _, d in ipairs(ch:GetChildren()) do
        if d.Name == 'ZY_Downed' then return true end
    end
    return false
end

local function reviveLoop(p, ch, prompt, token)
    doRevive(p, ch, prompt)

    task.delay(REVIVE_RECHECK, function()
        if not state.alive or not state.reviveTp then return end
        if reviveToken[p] ~= token then return end
        if not stillDowned(p, ch) then return end
        local again = revivePromptIn(ch)
        if not again then
            -- still flagged but the prompt is mid-rebuild; wait for the next one
            return
        end
        reviveLoop(p, ch, again, token)
    end)
end

-- Find a downed player and revive them, respecting the per-player cooldown.
local function tryRevive(p)
    local ch = p.Character
    if not ch then return false, 'no character' end
    local prompt = revivePromptIn(ch)
    if not prompt then return false, 'no prompt' end
    local token = (reviveToken[p] or 0) + 1
    reviveToken[p] = token
    reviveLoop(p, ch, prompt, token)
    return true, 'started'
end

-- Cheap detection: the game creates the Revive prompt on the downed player's
-- character. Catching it there costs one connection per character and fires
-- only when something actually happens.
local function watchForDowned(p, ch)
    if not ch then return end
    ch.DescendantAdded:Connect(function(d)
        if not state.alive or not state.reviveTp then return end
        if not d:IsA('ProximityPrompt') then return end
        if not string.find(string.lower(d.ActionText or ''), 'revive', 1, true) then return end
        local now = os.clock()
        if now < (reviveNext[p] or 0) then return end
        reviveNext[p] = now + REVIVE_COOLDOWN
        -- the prompt is built before it is parented in some frames; give the
        -- tree one step so Enabled/parent are settled
        task.defer(function()
            if not state.alive or not state.reviveTp then return end
            if not d.Parent then return end
            local token = (reviveToken[p] or 0) + 1
            reviveToken[p] = token
            reviveLoop(p, ch, d, token)
        end)
    end)
end

local function trackPlayer(p)
    if p == lp then return end
    if p.Character then watchForDowned(p, p.Character) end
    p.CharacterAdded:Connect(function(ch) watchForDowned(p, ch) end)
end

for _, p in ipairs(Players:GetPlayers()) do trackPlayer(p) end
onConnect(Players.PlayerAdded, trackPlayer)

onToggleReviveTp = function()
    state.reviveTp = not state.reviveTp
    table.clear(reviveNext)
    -- bumping every token cancels any retry chain still waiting on its 1s timer
    for p in pairs(reviveToken) do reviveToken[p] = reviveToken[p] + 1 end
    if not state.reviveTp then table.clear(reviveToken) end
    -- turning it on while someone is already down has no new event to catch,
    -- so do one scan right here instead of watching every frame
    if state.reviveTp then
        task.spawn(function()
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= lp then tryRevive(p) end
            end
        end)
    end
    refreshToggles()
end

-- exposed so a single attempt can be run by hand
state.tryRevive = tryRevive
state.revivePromptIn = revivePromptIn

-- ---------- ESP ----------
-- zombie ESP colours live in state.ze.colorOf (cyan skill, red big, yellow fast, white normal)

-- Normal zombies are R15 with a Head/Humanoid; Brutes and Juggernauts are
-- Humanoid-less rigs with a Torso; bosses (Goliath, Dunemaw, ...) are custom
-- rigs made of many parts and have no part named exactly Head or Torso. These
-- helpers find the part aim and ESP should track for each kind.
local function torsoPart(model)
    local torso = model:FindFirstChild('Torso')
    if torso and torso:IsA('BasePart') then return torso end
    return nil
end

local function biggestVisiblePart(model, filter)
    local best, bestVol = nil, 0
    for _, p in ipairs(model:GetDescendants()) do
        if p:IsA('BasePart') and p.Name ~= 'Root' and p.Transparency < 0.85 then
            if not filter or filter(p) then
                local vol = p.Size.X * p.Size.Y * p.Size.Z
                if vol > bestVol then
                    best, bestVol = p, vol
                end
            end
        end
    end
    return best
end

-- The game decides what a bullet hit by looking the part up in
-- ZombieRenderer.identify, which returns the zombie record and a region name
-- ("Head", "Torso", "Limb"). That lookup, not the part's name, is what the
-- server is told, so it is also the only reliable way to find the head of a
-- rig that has no part called Head (bosses, Humanoid-less rigs).
local zrIdentify = nil
local function regionOf(part)
    if not zrIdentify then
        local ok, mod = pcall(function() return require(lp.PlayerScripts.Client.ZombieRenderer) end)
        if ok and type(mod) == 'table' and type(mod.identify) == 'function' then zrIdentify = mod.identify end
    end
    if not zrIdentify then return nil end
    local ok, rec, region = pcall(zrIdentify, part)
    if ok and rec then return region, rec end
    return nil
end

-- the largest part of the model the game files under the wanted region
local function regionPart(model, wanted)
    local best, bestVol = nil, -1
    for _, p in ipairs(model:GetDescendants()) do
        if p:IsA('BasePart') and regionOf(p) == wanted then
            local vol = p.Size.X * p.Size.Y * p.Size.Z
            if vol > bestVol then best, bestVol = p, vol end
        end
    end
    return best
end

-- one answer per rig, kept while its part is alive. A region-confirmed answer
-- stays; a name/size guess is re-checked after a second, because a fresh rig
-- may not be registered with the renderer yet. Also stops the dodge and aim
-- passes from walking every descendant of a boss each tick.
local headCache = setmetatable({}, { __mode = 'k' })
local function headPartFor(model)
    local head = model:FindFirstChild('Head')
    if head and head:IsA('BasePart') then return head end
    local c = headCache[model]
    if c and c.part.Parent and (c.confirmed or os.clock() - c.at < 1) then return c.part end
    local part = regionPart(model, 'Head')
    local confirmed = part ~= nil
    if not part then
        part = biggestVisiblePart(model, function(p)
            return string.find(string.lower(p.Name), 'head', 1, true) ~= nil
        end)
            or biggestVisiblePart(model)
            or model:FindFirstChild('HumanoidRootPart')
            or model:FindFirstChild('Root')
    end
    if part then headCache[model] = { part = part, confirmed = confirmed, at = os.clock() } end
    return part
end

local function bodyPartFor(model)
    local torso = torsoPart(model)
    if torso then return torso end
    local hrp = model:FindFirstChild('HumanoidRootPart')
    if hrp and hrp:IsA('BasePart') then return hrp end
    local body = biggestVisiblePart(model, function(p)
        local n = string.lower(p.Name)
        for _, word in ipairs({ 'head', 'shin', 'thigh', 'hoof', 'foot', 'knee', 'piston', 'arm' }) do
            if string.find(n, word, 1, true) then return false end
        end
        return true
    end)
    return body or biggestVisiblePart(model) or model:FindFirstChild('Root')
end

-- the game parents a turned zombie either into ZY_Thralls or into a
-- ZY_Thralls_<Skin> model next to it, so match on the ancestor name instead of
-- one exact folder. Walks at most Zombies folder -> workspace, and never calls
-- back into the folder lookup.
local function isThrall(model)
    local node = model
    while node and not node:IsA('Workspace') do
        if string.sub(node.Name, 1, 10) == 'ZY_Thralls' then return true end
        node = node.Parent
    end
    return false
end

-- same idea as the head filter: unwritten aim helpers the game leaves queryable
-- are not a body part that proves the rig is alive
local function isBodyPart(part)
    return part.Name ~= 'Glint1'
        and part.Name ~= 'Glint2'
        and not string.find(string.lower(part.Name), 'hitbox', 1, true)
        and part.Transparency < 1
end

-- hp/state stay stale on these puppets, and the death blow only flips parts into
-- the "Ragdoll" collision group for the length of the fall. What the renderer
-- does NOT put back is CanQuery: a live rig keeps body parts queryable so
-- gunfire can raycast it, and the moment one dies every part goes CanQuery
-- false. That steady flag, not the transient ragdoll group, is the death signal.
-- A missing Humanoid is NOT a death signal: Brutes, Juggernauts and bosses are
-- built Humanoid-less with a Torso (this broke their ESP and aim once already).
-- Thralls are exempt: the game also clears CanQuery on a live zombie it has
-- turned into a thrall, and marking those as dead would hide and un-aim a
-- friendly - so a query-less thrall is left alone.
-- No memo here. A cached "alive" keeps the trigger armed for up to the cache
-- window after the kill, which reads as the gun firing into a corpse. The old
-- file walked the children on every call for exactly this reason; the walk is a
-- handful of property reads and is only reached when the Humanoid test passes.
local function dead(model)
    local result
    local hum = model:FindFirstChildOfClass('Humanoid')
    if hum and (hum.Health <= 0 or hum:GetState() == Enum.HumanoidStateType.Dead) then
        result = true
    else
        local bodyParts, queryable, ragdolled = 0, 0, 0
        for _, child in ipairs(model:GetChildren()) do
            if child:IsA('BasePart') then
                bodyParts = bodyParts + 1
                if child.CollisionGroup == 'Ragdoll' then ragdolled = ragdolled + 1 end
                if child.CanQuery and isBodyPart(child) then queryable = queryable + 1 end
            end
        end
        result = bodyParts < 2 or ragdolled > 0 or (queryable == 0 and not isThrall(model))
    end
    return result
end

-- ESP keeps it to the two things worth reading from far away: the name on top
-- and the distance under it. Armour/helmet tells are dropped on purpose.
local function drop(model)
    local t = tracked[model]
    if not t then return end
    tracked[model] = nil
    if t.died then t.died:Disconnect() end
    if t.bb and t.bb.Parent then t.bb:Destroy() end
    if t.hl then pcall(function() t.hl:Destroy() end) end
end

-- Zombie ESP is drawn like the player ESP: a Highlight on the rig (fill fully
-- clear, outline in the zombie's colour) plus three lines: name, current/max
-- health, distance. Max health is the game's own fullHealth formula (config
-- health x difficulty toughness x tier x squad x health multiplier); current is
-- that times the record's health fraction. Kept on state.ze, not as locals: this
-- file sits close to Luau's local-variable limit.
state.ze = { transparency = 1, mods = nil }
function state.ze.maxHp(rec)
    local ze = state.ze
    if not ze.mods then
        local rs = game:GetService('ReplicatedStorage')
        local okD, D = pcall(function() return require(rs.Shared.Config.Difficulty) end)
        local okZ, Z = pcall(function() return require(rs.Shared.Config.Zombies) end)
        if not (okD and okZ and type(D) == 'table' and type(Z) == 'table') then return nil end
        ze.mods = { D = D, Z = Z }
    end
    local D, Z = ze.mods.D, ze.mods.Z
    local ok, mx = pcall(function()
        local diff = (not rec.level) and D.get(workspace:GetAttribute('ZY_Difficulty'), workspace:GetAttribute('ZY_Plus')) or D.get(rec.level)
        local tier = Z.Tiers[rec.tier] or Z.Tiers[1]
        local squad = rec.cfg.Squad and workspace:GetAttribute('ZY_BossSquad') or 1
        local mul = (not rec.level and not rec.cfg.Boss and workspace:GetAttribute('ZY_HealthMul')) or 1
        return rec.cfg.Health * D.toughness(diff, rec.cfg) * tier.Health * squad * mul
    end)
    if ok and type(mx) == 'number' and mx > 0 then return mx end
    return nil
end

-- Colour by kind, for both the highlight and the name: skill (ranged specials
-- and spitters) cyan, big and tanky red, fast yellow, everything else white.
-- Exact name first, then a contained match so an elite-decorated name still lands.
state.ze.kinds = {
    skill = { 'Bombardier', 'Howler', 'Lancer', 'Stormcaller', 'Spitter', 'Bloater' },
    big = { 'Brute', 'Juggernaut', 'MutantPod', 'Dreadnought', 'Dunemaw', 'Goliath', 'Haymaker',
        'HiveMind', 'Kahuna', 'Progenitor', 'Scarecrow', 'Warden' },
    fast = { 'Runner', 'Leaper', 'Charger', 'Ravager', 'Avalanche' },
}
state.ze.colors = {
    skill = Color3.fromRGB(0, 230, 230),
    big = Color3.fromRGB(255, 64, 64),
    fast = Color3.fromRGB(255, 220, 60),
    normal = Color3.fromRGB(255, 255, 255),
}
state.ze.kindCache = {}
function state.ze.colorOf(name)
    local ze = state.ze
    local kind = ze.kindCache[name]
    if not kind then
        kind = 'normal'
        for _, k in ipairs({ 'skill', 'big', 'fast' }) do
            for _, n in ipairs(ze.kinds[k]) do
                if name == n or string.find(name, n, 1, true) then
                    kind = k
                    break
                end
            end
            if kind ~= 'normal' then break end
        end
        ze.kindCache[name] = kind
    end
    return ze.colors[kind]
end

-- The game puts its own BillboardGui "HealthBar" on every zombie rig and flips its
-- Enabled as the zombie takes damage. While the script runs those are hidden,
-- since the ESP already shows health: Enabled is forced back to false the moment
-- the game sets it, and MaxDistance is cut to almost nothing as a second layer.
-- The original values are kept and put back on unload.
state.ze.hidden = setmetatable({}, { __mode = 'k' })
function state.ze.hideBar(bar)
    local ze = state.ze
    if ze.hidden[bar] then return end
    local rec = { maxDist = bar.MaxDistance, enabled = bar.Enabled }
    rec.conn = bar:GetPropertyChangedSignal('Enabled'):Connect(function()
        if state.alive and bar.Enabled then bar.Enabled = false end
    end)
    ze.hidden[bar] = rec
    bar.MaxDistance = 0.01
    bar.Enabled = false
end
function state.ze.showBars()
    for bar, rec in pairs(state.ze.hidden) do
        if rec.conn then rec.conn:Disconnect() end
        if bar.Parent then
            pcall(function()
                bar.MaxDistance = rec.maxDist
                bar.Enabled = rec.enabled
            end)
        end
    end
    table.clear(state.ze.hidden)
end
do
    local root = zombieFolder()
    if root then
        for _, d in ipairs(root:GetDescendants()) do
            if d.Name == 'HealthBar' and d:IsA('BillboardGui') then state.ze.hideBar(d) end
        end
    end
end
onConnect(workspace.DescendantAdded, function(inst)
    if inst.Name == 'HealthBar' and inst:IsA('BillboardGui') and state.alive then
        local root = zombieFolder()
        if root and inst:IsDescendantOf(root) then state.ze.hideBar(inst) end
    end
end)

local function make(model, part)
    local color = state.ze.colorOf(model.Name)
    local old = part:FindFirstChild('ZY_ESP_BB')
    if old then old:Destroy() end
    local oldHl = model:FindFirstChild('ZY_ESP_HL')
    if oldHl then oldHl:Destroy() end

    local hl = Instance.new('Highlight')
    hl.Name = 'ZY_ESP_HL'
    hl.Adornee = model
    hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    hl.FillColor = color
    hl.OutlineColor = color
    hl.FillTransparency = state.ze.transparency
    hl.Parent = model

    local bb = Instance.new('BillboardGui')
    bb.Name = 'ZY_ESP_BB'
    bb.Adornee = part
    bb.Size = UDim2.fromOffset(150, 44)
    bb.StudsOffset = Vector3.new(0, 3, 0)
    bb.AlwaysOnTop = true
    bb.MaxDistance = 1000
    bb.LightInfluence = 0
    local list = Instance.new('UIListLayout', bb)
    list.SortOrder = Enum.SortOrder.LayoutOrder
    list.HorizontalAlignment = Enum.HorizontalAlignment.Center
    list.Padding = UDim.new(0, 1)
    bb.Parent = part

    local function line(name, order, size, col)
        local l = Instance.new('TextLabel')
        l.Name = name
        l.BackgroundTransparency = 1
        l.Size = UDim2.new(1, 0, 0, size)
        l.Font = Enum.Font.GothamBold
        l.TextSize = size
        l.TextColor3 = col
        l.TextStrokeTransparency = 0.5
        l.LayoutOrder = order
        l.Parent = bb
        return l
    end
    local title = line('Title', 1, 14, color)
    title.Text = model.Name
    local hp = line('HP', 2, 11, Color3.fromRGB(0, 255, 0))
    local sub = line('Sub', 3, 11, Color3.fromRGB(0, 230, 230))
    sub.Text = '0m'

    local entry = { bb = bb, sub = sub, hp = hp, hl = hl, part = part }
    tracked[model] = entry

    local hum = model:FindFirstChildOfClass('Humanoid')
    if hum then
        entry.hum = hum
        entry.died = hum.Died:Connect(function() drop(model) end)
    else
        -- no Died without a Humanoid. Death destroys nothing (checked live: the
        -- rig is only ever unparented), so the death signal is CanQuery dropping
        -- to zero, which sweep and paint already read through dead() every pass.
        -- But every billboard is parented to the rig, so the corpse keeps
        -- carrying it forever unless the model going away also drops it here.
        entry.died = model.AncestryChanged:Connect(function(_, parent)
            if not parent then drop(model) end
        end)
    end
end

-- A label past 400 studs is unreadable anyway, so it is not drawn. Auto shoot
-- uses the same limit as its own attack range: past this the target has no
-- label on screen, so firing at it reads as "shooting at nothing". Verified
-- live - the gun was committed to rigs 378-383 studs away that carried no
-- label at all.
-- The distance cap for ESP labels and for auto shoot is the held weapon's own
-- Range from the game config (the Dominion is 1000, a pistol far less), so a
-- label is drawn exactly where the gun can still hit and auto shoot never fires
-- at something unlabeled. Nil when no weapon is equipped yet.
local weaponModule = nil
local function heldWeapon()
    if not weaponModule then
        local ok, mod = pcall(function() return require(lp.PlayerScripts.Client.WeaponController) end)
        if ok and type(mod) == 'table' then weaponModule = mod end
    end
    if not weaponModule or type(weaponModule.weapon) ~= 'function' then return nil end
    local ok, w = pcall(weaponModule.weapon)
    if ok and type(w) == 'table' then return w end
    return nil
end
local function weaponRange()
    local w = heldWeapon()
    local r = w and tonumber(w.Range) or nil
    if r and r > 0 then return r end
    return nil
end
-- how many zombies one bullet may pass through: the gun's Penetration plus the
-- player's Pierce attribute, the same sum the game's own bullet uses
local function weaponPierce()
    local w = heldWeapon()
    local base = w and tonumber(w.Penetration) or 0
    return math.max(0, math.floor(base + (tonumber(lp:GetAttribute('Pierce')) or 0)))
end
state.weaponRange = weaponRange
state.weaponPierce = weaponPierce
-- cached by the heartbeat pass so sweep, the picker and teardown share one list
local aimList = {}
-- one pass over the already-refreshed aim list. The old file created a label for
-- every living zombie on every pass; the per-pass cap below made a spawn wave
-- fill in over several passes, which is why big rigs seemed to go unmarked. The
-- only trimming kept is the 400-stud cutoff, which the old file already applied
-- when drawing. The label text is only rewritten when the metre value changes.
local function sweep()
    local cam = workspace.CurrentCamera
    local camPos = cam and cam.CFrame.Position or Vector3.zero
    local seen = {}
    for _, entry in ipairs(aimList) do
        local model = entry.model
        if not dead(model) then
            seen[model] = true
            local t = tracked[model]
            if not t then
                make(model, entry.head)
                t = tracked[model]
            end
            if t and t.part.Parent then
                local dist = math.floor((t.part.Position - camPos).Magnitude + 0.5)
                -- a label past the ESP RANGE slider is not drawn; toggling
                -- Enabled only on change keeps this cheap
                local show = dist <= state.labelRange
                if t.bb.Enabled ~= show then t.bb.Enabled = show end
                if t.hl and t.hl.Enabled ~= show then t.hl.Enabled = show end
                if t.dist ~= dist then
                    t.dist = dist
                    t.sub.Text = dist .. 'm'
                end
                -- health as current/max numbers, green to red by how full it is
                local _, rec = regionOf(t.part)
                if rec and type(rec.health) == 'number' then
                    local frac = math.clamp(rec.health, 0, 1)
                    t.max = t.max or state.ze.maxHp(rec)
                    local hpText = t.max and (math.floor(frac * t.max + 0.5) .. '/' .. math.floor(t.max + 0.5))
                        or (math.floor(frac * 100 + 0.5) .. '%')
                    if t.hp.Text ~= hpText then t.hp.Text = hpText end
                    local col = Color3.fromHSV(frac * 0.3, 1, 1)
                    if t.hp.TextColor3 ~= col then t.hp.TextColor3 = col end
                end
                local off = Vector3.new(0, 3 + math.clamp(dist / 50, 0, 5), 0)
                if (t.bb.StudsOffset - off).Magnitude > 0.05 then t.bb.StudsOffset = off end
            end
        end
    end
    for model in pairs(tracked) do
        if not seen[model] or not model.Parent then drop(model) end
    end
end

-- ---------- aim ----------
local rayParams = RaycastParams.new()
rayParams.FilterType = Enum.RaycastFilterType.Exclude
rayParams.IgnoreWater = true
-- the game's own bullet module and its aim checks all raycast in the "Bullets"
-- group, so visibility here has to use the same group or it sees a different
-- world than the bullet does (walls that stop a bullet, doorway trims that do not)
rayParams.CollisionGroup = 'Bullets'

-- No line-of-sight memo: every shot casts for real. A cached "clear" survives a
-- zombie stepping behind cover, and that reads in game as shots that never land.

-- How many of the best candidates get a line-of-sight ray per pick. The sweep
-- goes down the priority order and stops at the first clear one, so this is only
-- a ceiling for a dense crowd. The 360-degree pick uses the same ceiling: a
-- smaller one made auto shoot skip whole stretches of a horde whenever the top
-- few happened to stand behind cover, which showed up live as the gun stopping
-- for a moment and then resuming (3 of 24 picks came back empty with 72 live
-- rigs standing). Old file checked 24 on every path; keep that.
local MAX_TARGET_CHECKS = 24

-- Inside this radius a zombie outranks the tier list, nearest first: it is the
-- one actually about to hit the player. Beyond it the kill order decides.
local NEAR_TARGET_RANGE = 30

-- Kill order. The model names in ZY_Zombies are exactly the names in the game's
-- own Shared.Config.Zombies, so the tier is a name lookup, not a guess:
--   1 Bombardier       mortar: hits from outside the melee line
--   2 Howler           screams and buffs the wave
--   3 Lancer           pokes over the melee line
--   4 Stormcaller      the other caster
--   5 Spitter, Bloater spitters
--   6 fast             everything that closes at 12.75+ studs per second
--   7 everything else  Walker, Spiker, and any name not in this table
--   8 big              Brute, Juggernaut, pods and the boss bodies
-- Anything within NEAR_TARGET_RANGE is taken before this list, nearest first.
-- Tier only orders the list. The clearShot sweep still runs straight down it, so
-- a Bombardier behind a wall does not stop a visible Howler from being picked.
local TIER = {}
local function tiers(tier, names)
    for _, name in ipairs(names) do TIER[name] = tier end
end
tiers(1, { 'Bombardier' })
tiers(2, { 'Howler' })
tiers(3, { 'Lancer' })
tiers(4, { 'Stormcaller' })
tiers(5, { 'Spitter', 'Bloater' })
tiers(6, { 'Swarmer', 'Runner', 'Ravager', 'Avalanche', 'Leaper', 'Crawler', 'Charger' })
tiers(7, { 'Walker', 'Spiker' })
tiers(8, {
    'Brute', 'Juggernaut', 'MutantPod',
    'Dreadnought', 'Dunemaw', 'Goliath', 'Haymaker', 'HiveMind',
    'Kahuna', 'Progenitor', 'Scarecrow', 'Warden',
})
local NORMAL_TIER = 7

-- Optimal preset: special ranged units first, then smalls, then fast, then
-- big. Its own table because it is a different order, not a tweak of the one
-- above, and the 30-stud ring is deliberately not lifted above it.
local OPTIMAL_TIER = {}
local function optimalTiers(tier, names)
    for _, name in ipairs(names) do OPTIMAL_TIER[name] = tier end
end
optimalTiers(1, { 'Bombardier', 'Howler', 'Lancer', 'Stormcaller', 'Spitter', 'Bloater' })
optimalTiers(2, { 'Walker', 'Spiker', 'Swarmer', 'Crawler' })
optimalTiers(3, { 'Runner', 'Leaper', 'Charger', 'Ravager', 'Avalanche' })
optimalTiers(4, {
    'Brute', 'Juggernaut', 'MutantPod',
    'Dreadnought', 'Dunemaw', 'Goliath', 'Haymaker', 'HiveMind',
    'Kahuna', 'Progenitor', 'Scarecrow', 'Warden',
})
local OPTIMAL_NORMAL = 2

-- Names are stable but can carry an elite decoration, so cache the answer and
-- fall back to a contained match before calling a zombie unclassified.
local tierCache = {}
local optimalCache = {}
local function optimalTierOf(name)
    local hit = OPTIMAL_TIER[name] or optimalCache[name]
    if hit then return hit end
    for key, tier in pairs(OPTIMAL_TIER) do
        if string.find(name, key, 1, true) then
            optimalCache[name] = tier
            return tier
        end
    end
    optimalCache[name] = OPTIMAL_NORMAL
    return OPTIMAL_NORMAL
end
-- Custom preset helpers. Four categories: Skill is the ranged specials and
-- spitters, Small is the plain walkers and swarmers, Big is the big rigs plus
-- the fast ones (they are grouped, as asked). Proximity is not a unit type: it
-- is "inside the close ring", so a near zombie takes the Proximity rank when
-- that beats its own category rank.
function cp.catOf(name)
    local t = optimalTierOf(name)
    if t == 1 then return 'Skill' end
    if t == 2 then return 'Small' end
    return 'Big'
end

-- Which of the two weapons is in hand: the held gun's model is compared with
-- the 2nd name in the "Main/Second" loadout entry for the current class. Read
-- at most four times a second.
function cp.slot()
    local now = os.clock()
    if now - cp.slotAt < 0.25 then return cp.slotVal end
    cp.slotAt = now
    local val = 'main'
    local w = heldWeapon()
    local loadouts = lp:GetAttribute('Loadouts')
    local class = lp:GetAttribute('Class')
    if w and type(loadouts) == 'string' and class then
        local held = { string.lower(tostring(w.Model or '')), string.lower(tostring(w.DisplayName or '')) }
        for entry in string.gmatch(loadouts, '[^;]+') do
            local name, pair = string.match(entry, '^([^=]+)=(.+)$')
            if name == class then
                local second = string.match(pair, '/(.+)$')
                if second then
                    second = string.lower(second)
                    if held[1] == second or held[2] == second then val = 'second' end
                end
                break
            end
        end
    end
    cp.slotVal = val
    return val
end

-- the list in force right now: the override ticks the 2nd list on for whatever
-- is in hand
function cp.activeKey()
    local key = cp.override and 'second' or cp.slot()
    if cp.activeLabel and cp.shown ~= key then
        cp.shown = key
        cp.activeLabel.Text = 'ACTIVE: ' .. (key == 'second' and '2ND' or 'MAIN')
    end
    return key
end

function cp.rank(name, near)
    local list = cp.lists[cp.activeKey()]
    local r = table.find(list, cp.catOf(name)) or #list
    if near then
        local p = table.find(list, 'Proximity') or #list
        if p < r then r = p end
    end
    return r
end

local function tierOf(name)
    if state.preset == 'Optimal' then return optimalTierOf(name) end
    local hit = TIER[name] or tierCache[name]
    if hit then return hit end
    for key, tier in pairs(TIER) do
        if string.find(name, key, 1, true) then
            tierCache[name] = tier
            return tier
        end
    end
    tierCache[name] = NORMAL_TIER
    return NORMAL_TIER
end

-- cached by the heartbeat sweep so the render step never rescans the folder
local function refreshAimList()
    local root = zombieFolder()
    table.clear(aimList)
    -- drop cache entries for rigs that have left the world so they can be freed
    for m in pairs(headCache) do
        if not m.Parent then headCache[m] = nil end
    end
    if not root then return end
    for _, model in ipairs(root:GetChildren()) do
        if model:IsA('Model') then
            local part = headPartFor(model)
            if part then
                aimList[#aimList + 1] = { model = model, head = part }
            end
        end
    end
end

-- Best living zombie inside the FOV circle with a clear line of sight. FOV is
-- screen pixels, exactly like the circle that is drawn. Ordering is kill order
-- first (TIER) and distance second, and distance within a tier only decides
-- which clear target wins, never whether one wins: the whole in-FOV list is
-- swept in that order and the first one with a real line to it is taken, so a
-- visible Howler at 90 studs beats a nearer Runner standing behind a wall.
-- Z switches the target between head and body.
--
-- clearShot is the one place that decides whether a target is reachable, and
-- both the camera aim and the remote aim go through it, so nothing can aim at or
-- hit a zombie the shooter has no line to. It casts twice: from the head (can
-- the player actually see it) and from the muzzle the bullet will leave from
-- (can the bullet actually get there), ignoring only the effects folder, the
-- camera and the shooter's own character. Any BasePart that is not part of the
-- target ends the shot, walls and other zombies alike.
-- same idea for the aim ray: the filter is three static-ish instances, there is
-- no reason to allocate a table per clearShot call
local shotFilter, shotFilterAt = nil, -math.huge
local function shotExclude()
    local now = os.clock()
    if shotFilter and now - shotFilterAt < 0.5 then return shotFilter end
    shotFilter = {
        workspace:FindFirstChild('ZY_Effects'),
        workspace.CurrentCamera,
        lp.Character,
    }
    shotFilterAt = now
    return shotFilter
end

local function clearShot(from, part, model)
    if not from or not part or not part.Parent then return false end
    local delta = part.Position - from
    local distance = delta.Magnitude
    if distance < 0.01 then return false end
    rayParams.FilterDescendantsInstances = shotExclude()
    local ray = workspace:Raycast(from, delta.Unit * (distance - 0.25), rayParams)
    return ray == nil or ray.Instance:IsDescendantOf(model)
end

-- anything within NEAR_TARGET_RANGE outranks the tier list, and inside that
-- ring the nearest body wins: that is what is actually about to hit you.
-- Beyond it the kill order applies, tier first and distance inside it.
-- Preset Trung lifts the Bombardier above even the close ring; Widia (default)
-- keeps the close ring first; Optimal ignores the ring and runs its own order
-- (special ranged, smalls, fast, big). Named so the exact ordering can be
-- exercised.
local function targetLess(a, b)
    if state.preset == 'Trung' then
        local aBomb, bBomb = a.name == 'Bombardier', b.name == 'Bombardier'
        if aBomb ~= bBomb then return aBomb end
    end
    if state.preset == 'Custom' then
        -- the rank already folds the close ring in as the Proximity category
        if a.tier ~= b.tier then return a.tier < b.tier end
        return a.dist < b.dist
    end
    if state.preset == 'Optimal' then
        -- pure kill order: the 30-stud ring does not jump the queue
        if a.tier ~= b.tier then return a.tier < b.tier end
        return a.dist < b.dist
    end
    if a.near ~= b.near then return a.near end
    if a.near then return a.dist < b.dist end
    if a.tier ~= b.tier then return a.tier < b.tier end
    return a.dist < b.dist
end

-- Best target, optionally ignoring the FOV circle. Auto shoot passes true
-- because it is meant to cover what is surrounding the player, including
-- zombies behind the camera. Range, the wall check and the priority order are
-- identical either way. The 30-stud ring only decides ORDER among candidates;
-- it never adds a target outside the circle (confirmed targeting rule: silent
-- and remote stay strictly inside the FOV, auto shoot is 360 degrees).
local function bestTarget(anyAngle)
    local cam = workspace.CurrentCamera
    if not cam then return nil end
    local camPos = cam.CFrame.Position
    local center = cam.ViewportSize / 2
    local me = lp.Character and lp.Character:GetPivot().Position or camPos

    local candidates = {}
    -- Auto shoot has its own engagement radius, separate from the aim range. The
    -- gun was observed committed to rigs 378-383 studs away that carried no
    -- label the player could see, which reads as firing at an empty map.
    -- Silent and remote still use the full configured range.
    local maxDist = state.range
    if anyAngle then
        -- auto shoot stops at the held weapon's own range
        maxDist = math.min(state.range, weaponRange() or state.range)
    end
    for _, entry in ipairs(aimList) do
        local part = state.torso and bodyPartFor(entry.model) or entry.head
        local dist = part and (part.Position - me).Magnitude or math.huge
        -- thralls are live friendlies the game turned; never a target
        if part and not dead(entry.model) and not isThrall(entry.model) and dist <= maxDist then
            local inside = anyAngle
            if not inside then
                local screen, onScreen = cam:WorldToViewportPoint(part.Position)
                -- depth under 0 means behind the camera; onScreen alone lets a
                -- point behind the player pass the FOV test and steal the slot
                if onScreen and screen.Z > 0 then
                    local dx, dy = screen.X - center.X, screen.Y - center.Y
                    inside = math.sqrt(dx * dx + dy * dy) <= state.fov
                end
            end
            if inside then
                candidates[#candidates + 1] = {
                    part = part,
                    model = entry.model,
                    name = entry.model.Name,
                    dist = dist,
                    tier = state.preset == 'Custom'
                        and cp.rank(entry.model.Name, dist <= NEAR_TARGET_RANGE)
                        or tierOf(entry.model.Name),
                    near = dist <= NEAR_TARGET_RANGE,
                }
            end
        end
    end
    if #candidates == 0 then return nil end
    table.sort(candidates, targetLess)

    -- cast from the player's head, not the camera: cover between you and the
    -- zombie blocks the aim even when the third-person camera can see past it.
    -- The sweep keeps going down the priority order instead of stopping at the
    -- first few, and a capped count keeps a crowd from costing a ray per frame.
    local myHead = lp.Character and lp.Character:FindFirstChild('Head')
    local rayOrigin = myHead and myHead.Position or camPos
    for i = 1, math.min(#candidates, MAX_TARGET_CHECKS) do
        local c = candidates[i]
        if clearShot(rayOrigin, c.part, c.model) then
            return c.part, c.model
        end
    end
    return nil
end

-- Picks fresh on every call. The old file did the same; a timed cache here meant
-- the camera could keep tracking a zombie that had already moved behind cover.
local function pickTarget()
    return bestTarget(false)
end
local function pickTargetAny() return bestTarget(true) end

-- Auto shoot covers what surrounds the player, circle or not. Every other path
-- (camera aim, silent, remote) stays strictly inside the FOV circle: a zombie
-- behind the player must not steal a shot the player aimed somewhere else.
-- The 30-stud ring still decides the ORDER among candidates, nearest first,
-- but it no longer adds targets of its own.
--
-- Fired once per shot by forgeFire and once per aimCFrame read, and it picks
-- fresh every time: a shot aimed from a target chosen a moment ago can land on
-- a zombie that has already died or stepped behind cover. Every gate below
-- (dead, thrall, range, FOV, line ray) is re-evaluated for the actual shot.
local function aimTarget()
    return bestTarget(state.autoShoot)
end

-- exposed for live checks from the executor: who the aim would take right now,
-- and what tier any name gets
state.pickTarget = pickTarget
state.pickTargetAny = pickTargetAny
state.aimTarget = aimTarget
state.tierOf = tierOf
state.targetLess = targetLess

-- ---------- auto shoot ----------
-- Fires through the game's own trigger latch instead of a synthetic mouse
-- click. WeaponController.firing closes over one boolean - the same latch its
-- input handler sets while the fire button is held. Setting it true and calling
-- firing() once starts the weapon's own auto-fire loop at its real RPM; setting
-- it false stops it. Verified live: 8 shots in 0.6s while set, 0 in the 0.6s
-- after clearing it, with no mouse event sent at all. Because nothing clicks,
-- this can never press a UI button.
-- The shot still goes through whichever aim path is on: silent aim rewrites the
-- fire CFrame, remote aim rewrites the Fire payload. Targeting uses the
-- 360-degree pick, so zombies behind the player count as surrounding too.
-- Same retarget window the old file used. Any longer and a dropped target
-- leaves the gun silent for a visible beat before the next pick.
local SHOOT_RETARGET = 0.1
local shootNextPick = 0
local autoFiring = false
local autoWc = nil

local function autoWeapon()
    if not autoWc then
        local ok, mod = pcall(function() return require(lp.PlayerScripts.Client.WeaponController) end)
        if ok and type(mod) == 'table' then autoWc = mod end
    end
    return autoWc
end

-- Live-tested lever: WeaponController.autoFire is the flag its own update loop
-- reads to keep the weapon firing. Setting it true fires at the weapon's real
-- RPM whatever the mode (verified live: 6 shots in 1s on a semi, 5 in 2s with
-- reloads, using every weapon shape), false stopped dead. Calling firing() by
-- hand never produced a shot, so the flag is the whole trigger: hold it while
-- shooting, clear it on stop.
-- Arming only. Releasing goes through releaseAutoFire below, which always
-- writes regardless of our own bookkeeping.
local function writeAutoFire(on)
    local wc = autoWeapon()
    if not wc then return end
    if not on then return end
    autoFiring = true
    wc.autoFire = true
end

-- Hard release for the paths where our bookkeeping cannot know better: a reload
-- starts with autoFiring false while the module field may still read true from a
-- previous copy, and a target that vanishes mid-burst leaves the game's own
-- follow-up shot queued. Called on unload, on toggle-off and before every
-- retarget, this keys the flag to the physical button alone.
local function releaseAutoFire()
    local wc = autoWeapon()
    if not wc then return end
    wc.autoFire = UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton1)
    autoFiring = false
end

local function stopShooting()
    releaseAutoFire()
end

onToggleAutoShoot = function()
    state.autoShoot = not state.autoShoot
    if not state.autoShoot then
        stopShooting()
        releaseAutoFire()
    end
    refreshToggles()
end

-- exposed for live checks: true while we are the ones holding the trigger
state.isShooting = function() return autoFiring end

-- Only fire while the game is taking gameplay input. No click is sent any more,
-- but firing from a menu would still pour rounds out behind the UI, so the
-- cursor-lock check stays.
local function canAutoFire()
    if not state.autoShoot or not state.alive or state.uiOpen then return false end
    if UserInputService:GetFocusedTextBox() then return false end
    local mb = UserInputService.MouseBehavior
    if mb ~= Enum.MouseBehavior.LockCenter and mb ~= Enum.MouseBehavior.LockCurrentPosition then
        return false
    end
    local wc = autoWeapon()
    if wc and wc.blocked then return false end
    return true
end

-- the target is kept while it is alive and in range: the trigger only needs to
-- know that something is hittable, and re-picking every frame paid the ray
-- sweep for an answer that had not changed
-- defined after the loop below; the loop calls it once per frame
local triggerPass

-- Same shape as the older auto shoot that behaved well: a fresh 360-degree pick
-- on every retarget tick, no held target. Holding one target meant the gun
-- committed to whatever it picked and drilled it until it died - including rigs
-- far outside the label range. Re-picking makes it hop to whatever is closest by
-- kill order right now, which is what the old loop did.
local shootTargetPart, shootTargetModel = nil, nil
-- exposed for live checks: what auto shoot last picked
state.shootTarget = function() return shootTargetModel end

local shootTickAt = os.clock()
-- last error thrown by the retarget step, readable from the executor
state.shootError = nil

local function shootStep()
    if not canAutoFire() then
        stopShooting()
        shootTargetPart, shootTargetModel = nil, nil
        return
    end
    local now = os.clock()
    if now < shootNextPick then return end
    shootNextPick = now + SHOOT_RETARGET

    shootTargetPart, shootTargetModel = pickTargetAny()
    if not shootTargetPart then
        stopShooting()
        return
    end
    triggerPass()
end

-- The latch (wc.autoFire) stays true until something clears it, so any error in
-- the step above used to leave the gun firing with nothing to shoot at. A throw
-- now releases the latch and records why instead of failing silently.
onConnect(RunService.Heartbeat, function()
    shootTickAt = os.clock()
    local ok, err = pcall(shootStep)
    if not ok then
        state.shootError = tostring(err)
        pcall(releaseAutoFire)
        shootTargetPart, shootTargetModel = nil, nil
    end
end)

-- Independent watchdog on a different signal (Stepped), so it still works when
-- the Heartbeat step above is dead or stuck. While we hold the latch it must be
-- justified: auto shoot on, the retarget step ticking, and a target that is
-- still in the world. Anything else releases it. The next valid pick re-arms
-- within SHOOT_RETARGET, so a real fight loses at most one retarget window.
onConnect(RunService.Stepped, function()
    if not autoFiring then return end
    local why = nil
    if not state.alive or not state.autoShoot then
        why = 'off'
    elseif os.clock() - shootTickAt > 0.5 then
        why = 'stalled'
    elseif not shootTargetModel or not shootTargetModel:IsDescendantOf(workspace) then
        why = 'no target'
    elseif dead(shootTargetModel) or isThrall(shootTargetModel) then
        -- the picked rig died (or was turned into a thrall, or a thrall expired
        -- into a corpse) since the last retarget tick: stop now instead of
        -- letting the game's fire loop keep going until the next pick
        why = 'target dead'
    end
    if why then
        state.shootWatchdog = why
        releaseAutoFire()
    end
end)

-- Auto fire is left on while a target exists; writeAutoFire refills the flag
-- every frame in case the game's reload or equip resets it to false.
-- After the game's own reload finishes, a continuously-true autoFire flag does
-- not restart its fire loop: it wants a press edge again. state.autoRearm holds
-- a couple of frames of low to create that edge, set when the clip leaves 0.
triggerPass = function()
    if (state.autoRearm or 0) > 0 then
        state.autoRearm = state.autoRearm - 1
        releaseAutoFire()
        return
    end
    writeAutoFire(true)
end

-- ---------- cframe speed ----------
-- The engine caps movement at Humanoid.WalkSpeed. This adds the shortfall as
-- raw CFrame translation on the root part, so it keeps you at sprint pace while
-- the game is holding WalkSpeed down (heavy weapon, ADS) and adds nothing once
-- the game itself is at or above that pace, which is what makes sprinting feel
-- unchanged.
-- Target is 22 base times the player's SpeedMul attribute. The 22 is inferred,
-- not documented: no sprint constant exists in the game's config or bytecode,
-- but the highest WalkSpeed observed live this session was 24.2, exactly 22 x
-- the 1.1 SpeedMul on this account.
local SPRINT_BASE = 22
local cfRay = RaycastParams.new()
cfRay.FilterType = Enum.RaycastFilterType.Exclude
cfRay.IgnoreWater = true

-- Everything the speed boost needs lives in one table: this file sits close to
-- Luau's 200-locals-per-function limit, so every new local counts.
local cf = {
    safety = 0.97,         -- stay a hair under the game's own sprint pace
    lastPos = nil, lastT = 0,
    low = nil, lowAt = 0,
    dodgeAt = -math.huge,  -- last time the dodge moved the root (see moveCharacter)
    stats = { boosted = 0, capped = 0, yielded = 0, blocked = 0, idle = 0 },
}
state.cframeStats = cf.stats

-- The pace the boost may bring you to: sprint speed from SpeedMul. Frost chill is
-- deliberately ignored, so a chill never slows the boost down. Perks and buffs
-- (Momentum, Rampage) move SpeedMul up and down, and the server learns of a drop
-- at its own time, so after a drop the boost holds the lower number for 0.75 s
-- instead of running ahead of what the server allows.
function cf.target()
    local now = os.clock()
    local v = SPRINT_BASE * (tonumber(lp:GetAttribute('SpeedMul')) or 1) * cf.safety
    if cf.low == nil or v <= cf.low or now - cf.lowAt > 0.75 then
        cf.low, cf.lowAt = v, now
    end
    return cf.low
end

-- SpeedMul rarely changes and this is read from several places every frame, so
-- it is cached for a tenth of a second instead of crossing into the engine each
-- call.
local sprintAt, sprintValue = -math.huge, SPRINT_BASE
local function sprintTarget()
    local now = os.clock()
    if now - sprintAt > 0.1 then
        sprintAt = now
        sprintValue = SPRINT_BASE * (tonumber(lp:GetAttribute('SpeedMul')) or 1)
    end
    return sprintValue
end

onToggleCFSpeed = function()
    state.cframeSpeed = not state.cframeSpeed
    refreshToggles()
end

-- exposed for live checks: what it thinks sprint speed is and how much it would
-- add at this instant
state.sprintTarget = sprintTarget
state.cframeExtra = function()
    local hum = lp.Character and lp.Character:FindFirstChildOfClass('Humanoid')
    if not hum then return nil end
    return math.max(0, cf.target() - hum.WalkSpeed)
end
state.cframeTarget = cf.target

-- Each frame the boost measures how far the root really moved since its own last
-- write (walking, knockback, a dodge, a teleport, everything) and adds only what
-- is left under the target pace. That makes the total speed a ceiling instead of
-- a sum, so nothing can stack on top of it.
onConnect(RunService.Heartbeat, function()
    if not state.cframeSpeed or not state.alive then
        cf.lastPos = nil
        return
    end
    local char = lp.Character
    local hum = char and char:FindFirstChildOfClass('Humanoid')
    local hrp = char and char:FindFirstChild('HumanoidRootPart')
    if not hum or not hrp or hum.Health <= 0 or hum.SeatPart or hum.PlatformStand then
        cf.lastPos = nil
        return
    end
    local now = os.clock()
    local pos = hrp.Position
    local lastPos, lastT = cf.lastPos, cf.lastT
    cf.lastPos, cf.lastT = pos, now
    -- the first frame, or the first after a hitch, only takes a reading
    if not lastPos or now - lastT > 0.1 then return end

    local dir = hum.MoveDirection
    dir = Vector3.new(dir.X, 0, dir.Z)
    if dir.Magnitude < 0.05 then return end

    -- the dodge moved the root recently: it pays for its own travel, so the two
    -- never add up
    if now - cf.dodgeAt < 0.3 then
        cf.stats.yielded = cf.stats.yielded + 1
        return
    end

    local el = now - lastT
    local moved = Vector3.new(pos.X - lastPos.X, 0, pos.Z - lastPos.Z).Magnitude
    -- not really walking (rooted, stunned, pressed against something): no boost
    if moved < hum.WalkSpeed * el * 0.5 then
        cf.stats.idle = cf.stats.idle + 1
        return
    end

    local extra = cf.target() * el - moved
    if extra <= 0.005 then
        cf.stats.capped = cf.stats.capped + 1
        return
    end
    local step = dir.Unit * extra
    cfRay.FilterDescendantsInstances = { char, workspace:FindFirstChild('ZY_Effects') }
    if workspace:Raycast(pos, step + dir.Unit * 0.6, cfRay) then
        cf.stats.blocked = cf.stats.blocked + 1
        return
    end
    hrp.CFrame = hrp.CFrame + step
    cf.lastPos = hrp.Position
    cf.stats.boosted = cf.stats.boosted + 1
end)


-- ---------- auto dodge ----------
-- The game warns its ranged attacks with a marker part that carries ring
-- adornments: ZY_Specials.Warning for the special/mortar line, ZY_Acid.AcidMark
-- for acid, and so on. The capture showed the radius never changes - only the
-- part moves - so the part's position is the impact point and the adornment
-- radius is the drawn circle.
-- The drawn circle is smaller than the real blast (Bombardier radius is 11 in
-- the game's own attack config, boss stomps up to 12), so the danger radius is
-- never below DODGE_MIN_RADIUS.
-- When the player is inside one of those circles the suite picks a landing spot
-- and teleports the root there: the point being looked at first, otherwise the
-- best point on a ring just outside the circle. A spot is rejected if it is
-- still inside any circle, inside geometry, outside the map model, more than a
-- short step above or below the player, across a wall from the player, or
-- within DODGE_ZOMBIE_GAP of a living zombie, so it never dumps the player into
-- a horde, a wall or the void.
local DODGE_MARGIN = 3
local DODGE_MIN_RADIUS = 12
local DODGE_ZOMBIE_GAP = 12
local DODGE_MIN_GAP = 4
-- a zombie closer than this makes the suite move even with no circle on the map
local DODGE_FLEE_RANGE = 10
-- three radii so the scorer can take the shortest step that works instead of
-- always moving a fixed 22 studs
local DODGE_FLEE_RINGS = { 8, 16, 22 }
-- projectile parts (ZY_Effects.Shell was 0.3 studs at 20 studs/s) are fled from
-- like a zombie: close enough that the blast is about to land on you
local DODGE_PROJECTILE_RANGE = 15
local DODGE_PROJECTILE_SPEED = 15
-- a real projectile is small: a shell is 0.3 studs, a lance 1; rings, beams and
-- muzzle flashes that drift near the player are bigger or not aimed at them
local DODGE_PROJECTILE_SIZE = 4
local DODGE_LOOK_MAX = 120
-- a landing spot must stay near the player's level and inside the map model's
-- footprint; the old checks let it drop outside the arena or behind a wall
local DODGE_MAX_UP = 20
local DODGE_MAX_DOWN = 35
local DODGE_MAP_MARGIN = 25
local ringCache = { key = nil, at = 0, points = {} }
local dodgeNext = 0
local dodgeGoal = nil
local dodgeLogAt = 0
local dodgeSpotsNow = {}
local lastHealth, lastGood, recoverAt = nil, nil, 0
-- rolling distance budget: the server kicks on travel faster than sprinting, so
-- every teleport pays from a bucket that refills at exactly sprint speed
local moveTokens, moveAt = 0, 0
local function moveAllow(dist, now, reserve, minStep)
    local cap = sprintTarget() * (state.dodgeBudget or 1)
    if moveAt == 0 then moveTokens = cap end
    moveTokens = math.min(cap, moveTokens + math.max(0, now - moveAt) * cap)
    moveAt = now
    local avail = math.max(0, moveTokens - (reserve or 0))
    if minStep and avail < minStep then return 0 end
    local d = math.min(dist, avail)
    moveTokens = moveTokens - d
    return d
end
-- one frame's jump never covers more than this, so a burst cannot look like a
-- 1000 studs/s teleport even when the bucket has room
local DODGE_JUMP_MAX = 8
-- a projectile is a fraction of a second from landing, so its escape may spend
-- more of the budget in one frame; the rolling budget still caps the average
local DODGE_JUMP_PROJECTILE = 20
local DODGE_SCAN = 0.05
local dodgeRay = RaycastParams.new()
dodgeRay.FilterType = Enum.RaycastFilterType.Exclude
dodgeRay.IgnoreWater = true
local dodgeBox = OverlapParams.new()
dodgeBox.FilterType = Enum.RaycastFilterType.Exclude
dodgeBox.MaxParts = 40
local DODGE_BODY = Vector3.new(4, 6, 4)
local solidAt -- hand-built wall check, defined with the map bounds below

-- this table is rebuilt for every candidate ray of every scan; the set changes
-- only when a player respawns, so it is cached briefly instead
local excludeCache, excludeAt = nil, -math.huge
local function dodgeExclude()
    local now = os.clock()
    if excludeCache and now - excludeAt < 0.25 then return excludeCache end
    local f = { lp.Character, workspace:FindFirstChild('ZY_Effects'), zombieFolder() }
    for _, p in ipairs(Players:GetPlayers()) do
        if p.Character then f[#f+1] = p.Character end
    end
    excludeCache, excludeAt = f, now
    return f
end

-- per-model last position, so velocity is one subtraction instead of a
-- property fetch wrapped in pcall for every zombie every scan
local zombieTrack = setmetatable({}, { __mode = 'k' })
local function zombieSpots()
    local list = {}
    local root = zombieFolder()
    if not root then return list end
    local now = os.clock()
    for _, m in ipairs(root:GetChildren()) do
        if m:IsA('Model') and not m.Name:match('^ZY_') and not dead(m) then
            local part = headPartFor(m)
            if part then
                local p = part.Position
                local tr = zombieTrack[m]
                if not tr then
                    tr = { pos = p, t = now, vel = Vector3.zero }
                    zombieTrack[m] = tr
                end
                local dt = now - tr.t
                if dt > 0.01 then
                    local v = Vector3.new((p.X - tr.pos.X) / dt, 0, (p.Z - tr.pos.Z) / dt)
                    tr.vel = tr.vel * 0.5 + v * 0.5
                    tr.pos, tr.t = p, now
                end
                list[#list+1] = { pos = p, vel = tr.vel, name = m.Name }
            end
        end
    end
    return list
end

-- t > 0 asks where the zombies will be in t seconds instead of where they are:
-- a spot that is empty when the dodge starts can be crowded when it arrives.
local function nearestZombie(pos, spots, t)
    local best = math.huge
    for _, z in ipairs(spots) do
        local p = t and (z.pos + z.vel * t) or z.pos
        local d = (p - pos).Magnitude
        if d < best then best = d end
    end
    return best
end

local function dodgeSpotClear(pos)
    dodgeBox.FilterDescendantsInstances = dodgeExclude()
    local ok, parts = pcall(function() return workspace:GetPartBoundsInBox(CFrame.new(pos), DODGE_BODY, dodgeBox) end)
    if ok and parts then
        for _, part in ipairs(parts) do
            -- the map's boundary walls are CanCollide with Transparency 1, so a
            -- transparent part is not an empty one; solid is solid
            if part.CanCollide then return false end
        end
    end
    -- CanQuery=false walls are invisible to the box query above
    if solidAt and solidAt(pos, DODGE_BODY) then return false end
    return true
end

local function groundAtLook(x, z, fromY)
    dodgeRay.FilterDescendantsInstances = dodgeExclude()
    local hit = workspace:Raycast(Vector3.new(x, fromY + 4, z), Vector3.new(0, -140, 0), dodgeRay)
    return hit and hit.Position.Y or nil
end

-- straight line from the player to the spot, at chest height, ignoring the
-- same things the ground check ignores: a spot on the far side of a wall is
-- rejected even when the spot itself is empty
local function dodgePathClear(from, to)
    dodgeRay.FilterDescendantsInstances = dodgeExclude()
    local a = from + Vector3.new(0, 2, 0)
    local d = (to + Vector3.new(0, 2, 0)) - a
    if d.Magnitude < 0.5 then return true end
    if workspace:Raycast(a, d, dodgeRay) then return false end
    -- the ray cannot see CanQuery=false parts either, so the grid is sampled
    local n = math.clamp(math.ceil(d.Magnitude / 3), 1, 8)
    for i = 1, n do
        if solidAt and solidAt(a + d * (i / n), Vector3.new(2, 4, 2)) then return false end
    end
    return true
end

-- The map model is named after a key of Shared.Config.Maps (Stadium, Halvern,
-- ...), and the one containing the player is the current arena. Its bounding
-- box is the playable area, so a spot outside it is rejected without guessing
-- at walls or region parts.
local mapNames = {}
do
    local shared = game:GetService('ReplicatedStorage'):FindFirstChild('Shared')
    local config = shared and shared:FindFirstChild('Config')
    local maps = config and config:FindFirstChild('Maps')
    if maps then
        local ok, cfg = pcall(require, maps)
        if ok and type(cfg) == 'table' then
            for k in pairs(cfg) do mapNames[tostring(k)] = true end
        end
    end
end

local mapMin, mapMax, mapModel, mapMargin = nil, nil, nil, DODGE_MAP_MARGIN
local function mapBounds()
    local char = lp.Character
    local p = char and char:GetPivot().Position
    if not p then return mapMin, mapMax end
    -- walking the whole map and taking its bounding box every 5 seconds was a
    -- periodic hitch; the only reason to recompute is that the player is no
    -- longer inside what we measured
    if mapMin and p.X >= mapMin.X and p.X <= mapMax.X and p.Z >= mapMin.Z and p.Z <= mapMax.Z then
        return mapMin, mapMax
    end
    mapMin, mapMax, mapModel, mapMargin = nil, nil, nil, DODGE_MAP_MARGIN
    for _, c in ipairs(workspace:GetChildren()) do
        if c:IsA('Model') and mapNames[c.Name] then
            local ok, cf, size = pcall(function()
                local bcf, bsize = c:GetBoundingBox()
                return bcf, bsize
            end)
            if ok and cf then
                local rel = cf:PointToObjectSpace(p)
                if math.abs(rel.X) <= size.X / 2 and math.abs(rel.Z) <= size.Z / 2 then
                    local mn = Vector3.new(cf.Position.X - size.X / 2, 0, cf.Position.Z - size.Z / 2)
                    local mx = Vector3.new(cf.Position.X + size.X / 2, 0, cf.Position.Z + size.Z / 2)
                    -- named boundary walls are the real arena edge: the model
                    -- box can include decoration outside them
                    local ok2, wmn, wmx, walls = pcall(function()
                        local a = Vector3.new(math.huge, 0, math.huge)
                        local b = Vector3.new(-math.huge, 0, -math.huge)
                        local n = 0
                        for _, d in ipairs(c:GetDescendants()) do
                            if d:IsA('BasePart') and d.CanCollide then
                                local low = string.lower(d.Name)
                                if string.find(low, 'wall', 1, true) or string.find(low, 'barrier', 1, true) or string.find(low, 'bound', 1, true) then
                                    n = n + 1
                                    local dp, ds = d.Position, d.Size
                                    a = Vector3.new(math.min(a.X, dp.X - ds.X / 2), 0, math.min(a.Z, dp.Z - ds.Z / 2))
                                    b = Vector3.new(math.max(b.X, dp.X + ds.X / 2), 0, math.max(b.Z, dp.Z + ds.Z / 2))
                                end
                            end
                        end
                        return a, b, n
                    end)
                    if ok2 and walls and walls >= 4 then
                        mn, mx = wmn, wmx
                        mapMargin = 3
                    end
                    mapMin, mapMax = mn, mx
                    mapModel = c
                    break
                end
            end
        end
    end
    return mapMin, mapMax
end

local function insideMap(p)
    mapBounds()
    if not mapMin then return true end
    return p.X >= mapMin.X + mapMargin and p.X <= mapMax.X - mapMargin
       and p.Z >= mapMin.Z + mapMargin and p.Z <= mapMax.Z - mapMargin
end

-- CanQuery=false parts are invisible to GetPartBoundsInBox and to raycasts,
-- which is how the dodge could end up inside a wall, so they are collected once
-- per map into a coarse grid and tested by hand.
local SOLID_CELL = 16
local solidGrid, solidMap = {}, nil
local function buildSolidGrid(map)
    solidGrid = {}
    if not map then return end
    for _, d in ipairs(map:GetDescendants()) do
        if d:IsA('BasePart') and d.CanCollide and not d.CanQuery then
            local cf, sz = d.CFrame, d.Size
            local hx = (math.abs(cf.RightVector.X) * sz.X + math.abs(cf.UpVector.X) * sz.Y + math.abs(cf.LookVector.X) * sz.Z) / 2
            local hz = (math.abs(cf.RightVector.Z) * sz.X + math.abs(cf.UpVector.Z) * sz.Y + math.abs(cf.LookVector.Z) * sz.Z) / 2
            local p = cf.Position
            for gx = math.floor((p.X - hx) / SOLID_CELL), math.floor((p.X + hx) / SOLID_CELL) do
                for gz = math.floor((p.Z - hz) / SOLID_CELL), math.floor((p.Z + hz) / SOLID_CELL) do
                    local key = gx .. ':' .. gz
                    local cell = solidGrid[key]
                    if not cell then
                        cell = {}
                        solidGrid[key] = cell
                    end
                    cell[#cell+1] = d
                end
            end
        end
    end
end
solidAt = function(p, body)
    mapBounds()
    if solidMap ~= mapModel then
        solidMap = mapModel
        buildSolidGrid(mapModel)
    end
    local half = body / 2
    for gx = math.floor((p.X - half.X) / SOLID_CELL), math.floor((p.X + half.X) / SOLID_CELL) do
        for gz = math.floor((p.Z - half.Z) / SOLID_CELL), math.floor((p.Z + half.Z) / SOLID_CELL) do
            local cell = solidGrid[gx .. ':' .. gz]
            if cell then
                for _, part in ipairs(cell) do
                    local rel = part.CFrame:PointToObjectSpace(p)
                    local ps = part.Size / 2
                    if math.abs(rel.X) <= ps.X + half.X
                        and math.abs(rel.Y) <= ps.Y + half.Y
                        and math.abs(rel.Z) <= ps.Z + half.Z then
                        return true
                    end
                end
            end
        end
    end
    return false
end

-- Every marker with a circle on it, cached rather than found by walking the
-- tree every tick. A marker is any BasePart that carries ring adornments (or is
-- named Warning); the cache is fed once at load from the ZY_* effect folders and
-- then by DescendantAdded, so a marker parented anywhere - a zombie model, the
-- camera, an effects folder - is still caught. Any marker with a ring counts,
-- which covers every unit's ranged attacks; melee attacks have no circle.
local marks = setmetatable({}, { __mode = 'k' })
local dodgeLog = {}
state.dodgeLog = dodgeLog
-- counters so each improvement can be measured live instead of guessed:
-- scans taken, continuous steps moved, instant jumps, steps dropped by a check
local dodgeStats = { scans = 0, moves = 0, jumps = 0, blocks = 0 }
state.dodgeStats = dodgeStats

local function dlog(...)
    if #dodgeLog >= 60 then table.remove(dodgeLog, 1) end
    dodgeLog[#dodgeLog+1] = string.format('%.2f ', os.clock()) .. table.concat({ ... }, ' ')
end
state.dodgeNote = dlog

local function noteMark(inst)
    if inst:IsA('HandleAdornment') then
        local p = inst.Parent
        if p and p:IsA('BasePart') then marks[p] = true end
    elseif inst:IsA('BasePart') and inst.Name == 'Warning' then
        marks[inst] = true
    end
end

for _, root in ipairs(workspace:GetChildren()) do
    if string.find(root.Name, 'ZY_', 1, true) then
        for _, d in ipairs(root:GetDescendants()) do noteMark(d) end
    end
end

-- projectile parts: anything spawned into the ZY_* effect folders. The mortar
-- Shell lived in ZY_Effects, and character parts or held props are never inside
-- those folders, so this needs no size or assembly guesswork. Anchored
-- projectiles are moved by CFrame, so movement is measured from position deltas
-- instead of relying on AssemblyLinearVelocity alone.
local projectiles = setmetatable({}, { __mode = 'k' })
-- positions of the projectiles the last projectileNear call counted, reused by
-- the spot scorer so it never jumps into their path
local projectilePos = {}
local projectileVel = {}

local function inEffects(inst)
    local p = inst.Parent
    while p and p ~= workspace do
        if p:IsA('Folder') and string.find(p.Name, 'ZY_', 1, true) and p.Name ~= 'ZY_Zombies' then
            return true
        end
        p = p.Parent
    end
    return false
end

local function noteProjectile(inst)
    if inst:IsA('BasePart') and inEffects(inst) then
        projectiles[inst] = { pos = inst.Position, streak = 0, t = os.clock() }
    end
end

for _, root in ipairs(workspace:GetChildren()) do
    if string.find(root.Name, 'ZY_', 1, true) and root.Name ~= 'ZY_Zombies' then
        for _, d in ipairs(root:GetDescendants()) do
            if d:IsA('BasePart') then projectiles[d] = { pos = d.Position, streak = 0, t = os.clock() } end
        end
    end
end
onConnect(workspace.DescendantAdded, function(inst)
    -- one connection instead of two: every new instance in the map pays one
    -- call, not one per watcher
    noteMark(inst)
    noteProjectile(inst)
end)

local function projectileNear(pos)
    local n = 0
    table.clear(projectilePos)
    table.clear(projectileVel)
    local now = os.clock()
    for part, rec in pairs(projectiles) do
        if not part.Parent then
            projectiles[part] = nil
        else
            local p = part.Position
            local step = p - rec.pos
            -- speed from the position delta itself: an anchored part moved by
            -- CFrame and an unanchored one have the same answer, and it costs
            -- no property read per part per scan
            local dt = math.max(now - rec.t, 0.01)
            rec.pos, rec.t = p, now
            local speed = step.Magnitude / dt
            -- a part that sits still for seconds is scenery, not a projectile;
            -- dropping it keeps the 20 Hz cache walk from growing all session
            if step.Magnitude > 0.05 then
                rec.still = 0
            else
                rec.still = (rec.still or 0) + dt
                if rec.still > 3 then projectiles[part] = nil end
            end
            local closing = step.Magnitude > 0.01 and step.Unit:Dot((pos - p).Unit) or -1
            if closing > 0.5 then
                rec.streak = rec.streak + 1
            else
                rec.streak = 0
            end
            -- two closing samples in a row: a one-frame effect that snaps into
            -- place is not a projectile, a real one keeps closing
            if rec.streak >= 2 and (p - pos).Magnitude < DODGE_PROJECTILE_RANGE
                and math.max(part.Size.X, part.Size.Y, part.Size.Z) <= DODGE_PROJECTILE_SIZE
                and speed > DODGE_PROJECTILE_SPEED then
                n = n + 1
                projectilePos[#projectilePos+1] = p
                projectileVel[#projectileVel+1] = step.Unit * speed
            end
        end
    end
    return n
end

local function collectDanger()
    local list = {}
    for part, rec in pairs(marks) do
        if not part.Parent then
            marks[part] = nil
        else
            if type(rec) ~= 'table' then
                rec = {}
                marks[part] = rec
            end
            local outer, inner = 0, 0
            for _, a in ipairs(part:GetChildren()) do
                -- IsA('Adornment') is false for handle adornments in this
                -- executor; the concrete base class is what matches
                if a:IsA('HandleAdornment') then
                    local r = a.Radius or 0
                    -- InnerRadius only exists on cylinder adornments; reading it
                    -- on anything else would error, an IsA test is cheaper than
                    -- the pcall this used to be wrapped in
                    if a:IsA('CylinderHandleAdornment') and (a.InnerRadius or 0) > r then
                        r = a.InnerRadius
                    end
                    if r > outer then
                        inner = outer
                        outer = r
                    elseif r > inner then
                        inner = r
                    end
                end
            end
            if outer > 0 then
                -- the second ring fills toward the first over the fuse, and it
                -- fills at very different speeds per attack (measured ~3.5
                -- studs/s on an AcidMark, ~8 on the Bombardier Warning), so the
                -- rate is learned per marker and the time left is estimated
                -- from it instead of assuming one speed.
                local now = os.clock()
                local rate = rec.rate or 6
                if rec.inner and rec.t then
                    local dr = inner - rec.inner
                    local dt = now - rec.t
                    if dr > 0 and dt > 0.03 then
                        local measured = dr / dt
                        rec.rate = rec.rate and (rec.rate * 0.6 + measured * 0.4) or measured
                        rate = rec.rate
                    end
                end
                rec.inner = inner
                rec.t = now
                list[#list+1] = {
                    pos = part.Position,
                    radius = math.max(outer, DODGE_MIN_RADIUS) + DODGE_MARGIN,
                    remaining = outer > inner and (outer - inner) / math.max(rate, 0.5) or 0,
                    name = part.Name,
                }
            end
        end
    end
    -- acid left on the ground keeps hurting long after its warning circle is
    -- gone: the pool itself is the hazard, so it counts as a danger with no
    -- fuse instead of being invisible to the spot scorer
    local acid = workspace:FindFirstChild('ZY_Acid')
    if acid then
        for _, d in ipairs(acid:GetDescendants()) do
            if d:IsA('BasePart') and string.find(string.lower(d.Name), 'pool', 1, true) then
                local r = math.max(d.Size.X, d.Size.Z) / 2
                if r > 0.5 then
                    list[#list+1] = {
                        pos = d.Position,
                        radius = r + 1,
                        remaining = math.huge,
                        name = d.Name,
                    }
                end
            end
        end
    end
    return list
end

onToggleDodge = function()
    state.dodge = not state.dodge
    refreshToggles()
end

onToggleOvercharge = function()
    state.overcharge = not state.overcharge
    refreshToggles()
end

onToggleAutoReload = function()
    state.autoReload = not state.autoReload
    if state.autoReload and state.installAutoReloadHook then
        state.installAutoReloadHook()
    end
    refreshToggles()
end

state.dodgeDanger = collectDanger

-- Moving a ragdolled character by writing the root's CFrame does not stick: the
-- knockdown breaks the rig into BallSocket-connected parts and the solver puts
-- it back. In that state every part is shifted by the same delta and its
-- velocity cleared, which the solver preserves. Normally the root write is
-- enough and cheaper.
local function moveCharacter(char, hrp, target)
    local delta = target - hrp.Position
    if delta.Magnitude < 0.01 then return end
    cf.dodgeAt = os.clock() -- the speed boost stands down while the dodge moves us
    local hum = char and char:FindFirstChildOfClass('Humanoid')
    local st = hum and hum:GetState()
    local ragdolled = hum and (hum.PlatformStand
        or st == Enum.HumanoidStateType.Physics
        or st == Enum.HumanoidStateType.FallingDown
        or st == Enum.HumanoidStateType.Ragdoll)
    if ragdolled then
        for _, p in ipairs(char:GetDescendants()) do
            if p:IsA('BasePart') then
                p.CFrame = p.CFrame + delta
                p.AssemblyLinearVelocity = Vector3.zero
            end
        end
    else
        hrp.CFrame = CFrame.new(target) * (hrp.CFrame - hrp.Position)
    end
end

-- Every teleport pays the sprint budget, so a special step (Lancer, Charger,
-- Howler, last resort) can never add more speed on top of the normal dodge.
local function dodgeStep(char, hrp, target, now, reserve)
    local delta = target - hrp.Position
    local dist = delta.Magnitude
    if dist < 0.01 then return false end
    local d = moveAllow(dist, now, reserve, 0.5)
    if d < 0.5 then return false end
    moveCharacter(char, hrp, hrp.Position + delta.Unit * d)
    return true
end

-- Lancer laser dodge. The Lancer paints a Beam from its lance to a LaserEnd
-- attachment that tracks the player for the 2s windup, freezes for the 0.35s
-- lock, then fires a 480-speed shot at the locked point. While the laser is on
-- us we keep taking small steps perpendicular to it: the steps continue through
-- the lock, so by the time the shot flies it is aimed where we were, not where
-- we are. Steps are paced at sprint speed (travel / sprint speed), so they add
-- no more teleport than sprinting would, and they are checked against walls,
-- the map bounds and the ground like every other dodge.
local lanceAimed = false
local lanceSide = 1
local lanceDrift = 0
local function lanceStep(hrp, pos, now)
    local lf = workspace:FindFirstChild('ZY_Lance')
    local beam = lf and lf:FindFirstChild('Beam')
    local a0 = beam and beam.Attachment0
    local a1 = beam and beam.Attachment1
    local aimed, src, endp = false, nil, nil
    if a0 and a1 then
        local p0, p1 = a0.WorldPosition, a1.WorldPosition
        src, endp = p0, p1
        -- whichever end sits on the player is the tracking end
        if (p0 - pos).Magnitude > (p1 - pos).Magnitude then src, endp = p1, p0 end
        aimed = (endp - pos).Magnitude < 6
    end
    if aimed ~= lanceAimed then
        lanceAimed = aimed
        lanceDrift = 0
        dlog('LANCE ' .. (aimed and string.format('tracking dist=%.0f', (endp - pos).Magnitude) or 'off'))
    end
    if not aimed then return false end
    local dir = Vector3.new(endp.X - src.X, 0, endp.Z - src.Z)
    if dir.Magnitude < 0.5 then return false end
    dir = dir.Unit
    local perp = Vector3.new(-dir.Z, 0, dir.X)
    -- do not wander off in one direction forever: flip after a short drift
    if lanceDrift >= 9 then
        lanceSide = -lanceSide
        lanceDrift = 0
    end
    local step = 3
    for _, side in ipairs({ lanceSide, -lanceSide }) do
        local x, z = pos.X + perp.X * step * side, pos.Z + perp.Z * step * side
        local y = groundAtLook(x, z, pos.Y)
        if y then
            local stand = Vector3.new(x, y + 4, z)
            if insideMap(stand) and dodgeSpotClear(stand) and dodgePathClear(pos, stand) then
                if dodgeStep(hrp.Parent, hrp, stand, now) then
                    dodgeNext = now + step / math.max(sprintTarget(), 1)
                    lanceSide = side
                    lanceDrift = lanceDrift + step
                    return true
                end
            end
        end
    end
    return false
end

-- Charger ram dodge: the ram runs at 54 studs/s for 1.1s, far faster than
-- sprint, and a hit knocks the player into ragdoll. Sideways is the only escape,
-- so while a Charger is closing fast the dodge steps perpendicular to its path.
local function chargerStep(char, hrp, pos, now)
    local root = zombieFolder()
    if not root then return false end
    local heading = nil
    for _, m in ipairs(root:GetChildren()) do
        if m.Name == 'Charger' and not dead(m) then
            local part = headPartFor(m)
            if part then
                local ok, v = pcall(function() return part.AssemblyLinearVelocity end)
                local flat = ok and v and Vector3.new(v.X, 0, v.Z) or Vector3.zero
                local toMe = Vector3.new(pos.X - part.Position.X, 0, pos.Z - part.Position.Z)
                if flat.Magnitude > 28 and toMe.Magnitude > 0.1 and toMe.Magnitude < 40
                    and flat.Unit:Dot(toMe.Unit) > 0.5 then
                    heading = flat.Unit
                    break
                end
            end
        end
    end
    if not heading then return false end
    local perp = Vector3.new(-heading.Z, 0, heading.X)
    for _, side in ipairs({ 1, -1 }) do
        local x, z = pos.X + perp.X * 8 * side, pos.Z + perp.Z * 8 * side
        local y = groundAtLook(x, z, pos.Y)
        if y then
            local stand = Vector3.new(x, y + 4, z)
            if insideMap(stand) and dodgeSpotClear(stand) and dodgePathClear(pos, stand) then
                if dodgeStep(char, hrp, stand, now) then
                    dodgeNext = now + 8 / math.max(sprintTarget(), 1)
                    dlog(string.format('CHARGER step %d', side))
                    return true
                end
            end
        end
    end
    return false
end

-- Howler gale: a 30-degree breath cone, 30 studs long, 18 dps plus a Chill
-- slow. While a Howler is breathing at us - we are chilled, or it is close
-- enough that the cone surely covers us - the dodge steps sideways out of the
-- cone and stops as soon as the angle clears it, even if the chill lingers.
local frostModule
local function isChilled()
    if not frostModule then
        local ok, mod = pcall(require, lp.PlayerScripts.Client.Frost)
        if ok and type(mod) == 'table' and type(mod.speed) == 'function' then frostModule = mod end
    end
    if not frostModule then return false end
    local ok, sp = pcall(frostModule.speed)
    return ok and type(sp) == 'number' and sp < 0.99
end
local function howlerStep(char, hrp, pos, now)
    local root = zombieFolder()
    if not root then return false end
    local chilled = isChilled()
    for _, m in ipairs(root:GetChildren()) do
        if m.Name == 'Howler' and not dead(m) then
            local torso = m:FindFirstChild('Torso') or m:FindFirstChild('Head')
            local maw = m:FindFirstChild('Maw')
            if torso and maw then
                local look = torso.CFrame.LookVector
                local flat = Vector3.new(look.X, 0, look.Z)
                local toMe = Vector3.new(pos.X - maw.Position.X, 0, pos.Z - maw.Position.Z)
                local dist = toMe.Magnitude
                if flat.Magnitude > 0.1 and dist > 0.1 and dist <= 30 then
                    -- cos 0.9 is about 26 degrees off the facing line, inside
                    -- the 30 degree spread with margin
                    local inCone = flat.Unit:Dot(toMe.Unit) > 0.9
                    if inCone and (chilled or dist <= 12) then
                        local perp = Vector3.new(-toMe.Unit.Z, 0, toMe.Unit.X)
                        for _, side in ipairs({ 1, -1 }) do
                            local x, z = pos.X + perp.X * 6 * side, pos.Z + perp.Z * 6 * side
                            local y = groundAtLook(x, z, pos.Y)
                            if y then
                                local stand = Vector3.new(x, y + 4, z)
                                if insideMap(stand) and dodgeSpotClear(stand) and dodgePathClear(pos, stand) then
                                    if dodgeStep(char, hrp, stand, now) then
                                        dodgeNext = now + 6 / math.max(sprintTarget(), 1)
                                        dlog(string.format('HOWLER step %d dist=%.0f chill=%s', side, dist, tostring(chilled)))
                                        return true
                                    end
                                end
                            end
                        end
                    end
                end
            end
        end
    end
    return false
end

onConnect(RunService.Heartbeat, function(dt)
    if not state.dodge or not state.alive or state.uiOpen then return end
    local char = lp.Character
    local hrp = char and char:FindFirstChild('HumanoidRootPart')
    if not hrp then return end
    local cap = sprintTarget()
    local now = os.clock()

    -- travel toward the chosen spot every frame at sprint pace, instead of one
    -- big jump and then a still window: the server sees ordinary sprint movement
    -- and there is no pause a zombie can hit into
    if dodgeGoal then
        local pos = hrp.Position
        local delta = dodgeGoal - pos
        if delta.Magnitude < 0.5 then
            dodgeGoal = nil
        else
            -- his own sprinting already spends part of the allowed speed, so
            -- the teleport only adds what is left of it
            local hum = char:FindFirstChildOfClass('Humanoid')
            local pace = cap
            if hum and hum.MoveDirection.Magnitude > 0.05 then
                pace = math.max(0, cap - hum.WalkSpeed)
            end
            local step = math.min(delta.Magnitude, pace * math.min(dt or 0.016, 0.1))
            step = moveAllow(step, now)
            local target = pos + delta.Unit * step
            local y = step > 0.01 and groundAtLook(target.X, target.Z, pos.Y) or nil
            if y then
                local stand = Vector3.new(target.X, y + 4, target.Z)
                -- the goal was checked when it was picked, but the straight line
                -- to it can run into a wall as the player moves, so each step is
                -- checked too and the goal is dropped rather than crossed
                if step > 0.01 and (not insideMap(stand) or not dodgeSpotClear(stand) or not dodgePathClear(pos, stand) or nearestZombie(stand, dodgeSpotsNow) < DODGE_MIN_GAP) then
                    dodgeGoal = nil
                    dodgeStats.blocks = dodgeStats.blocks + 1
                else
                    moveCharacter(char, hrp, stand)
                    dodgeStats.moves = dodgeStats.moves + 1
                end
            elseif step > 0.01 then
                dodgeGoal = nil
            end
        end
    end

    if now < dodgeNext then return end
    dodgeNext = now + DODGE_SCAN
    dodgeStats.scans = dodgeStats.scans + 1

    local danger = collectDanger()

    local pos = hrp.Position
    local spots = zombieSpots()
    dodgeSpotsNow = spots

    -- post-mortem: a health drop is logged next to the decision before it
    local hum = char:FindFirstChildOfClass('Humanoid')
    if hum then
        if lastHealth and hum.Health < lastHealth - 0.5 then
            local nz, nzd = '?', math.huge
            for _, z in ipairs(spots) do
                local d = (z.pos - pos).Magnitude
                if d < nzd then nzd, nz = d, z.name or '?' end
            end
            local np = math.huge
            for _, pp in ipairs(projectilePos) do np = math.min(np, (pp - pos).Magnitude) end
            dlog(string.format('HIT -%.0f at %.0f,%.0f,%.0f near=%s/%.0f proj=%.0f', lastHealth - hum.Health, pos.X, pos.Y, pos.Z, nz, math.min(nzd, 99), math.min(np, 99)))
        end
        lastHealth = hum.Health
    end
    -- recovery: the dodge is the only thing that can put the player beyond the
    -- arena edge, so walk back to the last point that was inside it
    if insideMap(pos) then
        lastGood = pos
    elseif lastGood and now - recoverAt > 1 and (lastGood - pos).Magnitude < 80 and insideMap(lastGood) then
        recoverAt = now
        moveCharacter(char, hrp, lastGood)
        dlog(string.format('RECOVER to %.0f,%.0f,%.0f from %.0f,%.0f,%.0f', lastGood.X, lastGood.Y, lastGood.Z, pos.X, pos.Y, pos.Z))
        return
    end
    local nearest = nearestZombie(pos, spots)
    local nearProjectiles = projectileNear(pos)
    local fleeing = nearest < DODGE_FLEE_RANGE or nearProjectiles > 0

    local inside = false
    local remaining = math.huge
    for _, d in ipairs(danger) do
        if (pos - d.pos).Magnitude <= d.radius then
            inside = true
            remaining = math.min(remaining, d.remaining or math.huge)
        end
    end
    -- a charging Charger is faster than sprint and ragdolls on impact, so it is
    -- handled before the blast circles; the step is short and the next scan
    -- resumes the circle dodge
    if chargerStep(char, hrp, pos, now) then return end

    -- hold the current goal while it is still outside every circle: picking a
    -- new one every 0.1s makes the path zig-zag, which is more movement for the
    -- same result
    if (inside or fleeing) and dodgeGoal and nearProjectiles == 0 and remaining > 1.5
        and (dodgeGoal - pos).Magnitude <= cap * 1.5 then
        local stillSafe = true
        for _, d in ipairs(danger) do
            if (dodgeGoal - d.pos).Magnitude <= d.radius + 1 then
                stillSafe = false
                break
            end
        end
        if stillSafe and insideMap(dodgeGoal) and dodgeSpotClear(dodgeGoal) and dodgePathClear(pos, dodgeGoal)
            and nearestZombie(dodgeGoal, spots) >= DODGE_MIN_GAP then return end
    end

    if not inside and not fleeing then
        dodgeGoal = nil
        if not lanceStep(hrp, pos, now) then
            howlerStep(char, hrp, pos, now)
        end
        return
    end

    local cam = workspace.CurrentCamera
    local look = cam and cam.CFrame.LookVector or Vector3.zero
    local candidates = {}
    local noGround = 0

    -- 1) where the player is looking
    if cam then
        dodgeRay.FilterDescendantsInstances = dodgeExclude()
        local hit = workspace:Raycast(cam.CFrame.Position, look * DODGE_LOOK_MAX, dodgeRay)
        if hit then
            -- no ground under it means the spot hangs over the void; the old
            -- fallback to the hit's own Y happily teleported into empty air
            local y = groundAtLook(hit.Position.X, hit.Position.Z, hit.Position.Y)
            if y then
                candidates[#candidates+1] = Vector3.new(hit.Position.X, y, hit.Position.Z)
            else
                noGround = noGround + 1
            end
        end
    end

    -- 2) ring around the circle that threatens the player most. The marker does
    -- not move, so the ring is cached while the same circle stays urgent.
    if inside then
        local urgent = danger[1]
        for _, d in ipairs(danger) do
            if (pos - d.pos).Magnitude - d.radius < (pos - urgent.pos).Magnitude - urgent.radius then urgent = d end
        end
        local key = string.format('%.1f:%.1f:%.1f:%.1f', urgent.pos.X, urgent.pos.Y, urgent.pos.Z, urgent.radius)
        if ringCache.key ~= key or os.clock() - ringCache.at > 1 then
            ringCache.key = key
            ringCache.at = os.clock()
            local points = {}
            for i = 0, 11 do
                local ang = math.rad(i * 30)
                local x = urgent.pos.X + math.cos(ang) * (urgent.radius + 3)
                local z = urgent.pos.Z + math.sin(ang) * (urgent.radius + 3)
                local y = groundAtLook(x, z, urgent.pos.Y)
                if y then points[#points+1] = Vector3.new(x, y, z) end
            end
            ringCache.points = points
        end
        if #ringCache.points == 0 then noGround = noGround + 12 end
        for _, p in ipairs(ringCache.points) do candidates[#candidates+1] = p end
    end

    -- 3) a zombie is on top of the player: step off in every direction, at
    -- three radii, so the scorer can take the shortest move that works
    if fleeing then
        for _, ring in ipairs(DODGE_FLEE_RINGS) do
            for i = 0, 11 do
                local ang = math.rad(i * 30)
                local x = pos.X + math.cos(ang) * ring
                local z = pos.Z + math.sin(ang) * ring
                local y = groundAtLook(x, z, pos.Y)
                if y then
                    candidates[#candidates+1] = Vector3.new(x, y, z)
                else
                    noGround = noGround + 1
                end
            end
        end
    end

    local best, bestScore, bestRelaxed = nil, -math.huge, false
    local relaxedBest, relaxedScore = nil, -math.huge
    local farBest, farScore = nil, -math.huge
    local unsafe, blocked, crowded, tooFar, outside, pathBlocked = 0, 0, 0, 0, 0, 0
    -- the estimated fuse is short: take the shortest way out instead of the
    -- roomiest spot
    local rush = remaining < 1.5
    for _, c in ipairs(candidates) do
        -- the body box is centred 4 studs over the ground so its bottom sits
        -- above the floor; at 3 it touched the ground and every spot read as
        -- blocked
        local stand = c + Vector3.new(0, 4, 0)
        local safe = true
        -- when the fuse is nearly out the 3 stud safety margin costs more time
        -- than it buys: just outside the real blast is enough
        local pad = rush and -DODGE_MARGIN or 0
        for _, d in ipairs(danger) do
            if (stand - d.pos).Magnitude <= d.radius + pad + 1 then
                safe = false
                break
            end
        end
        local drop = stand.Y - pos.Y
        if not safe then
            unsafe = unsafe + 1
        elseif drop > DODGE_MAX_UP or drop < -DODGE_MAX_DOWN or not insideMap(stand) then
            -- a roof far above or the void beyond the arena edge: never a dodge
            outside = outside + 1
        elseif not dodgeSpotClear(stand) then
            blocked = blocked + 1
        elseif not dodgePathClear(pos, stand) then
            -- the spot itself is empty but a wall sits between it and the
            -- player; jumping there would cross the wall
            pathBlocked = pathBlocked + 1
        else
            local travel = (stand - pos).Magnitude
            local gap = nearestZombie(stand, spots, travel / math.max(cap, 1))
            local align = look.Magnitude > 0 and ((stand - pos).Unit:Dot(look)) or 0
            local clear = math.huge
            if nearProjectiles > 0 then
                -- keep away from where it is going, not just where it is: a spot
                -- on the flight line is hit a moment after the dodge
                for i, pp in ipairs(projectilePos) do
                    local pv = projectileVel[i] or Vector3.zero
                    for k = 0, 5 do
                        clear = math.min(clear, (stand - (pp + pv * (k * 0.1))).Magnitude)
                    end
                end
            end
            -- the worst remaining threat decides, not a sum a single good term
            -- can game
            local safety = math.min(gap, clear)
            local score = rush and -travel or (safety * 2 + align * 4 - travel * 0.6)
            if travel > cap then
                tooFar = tooFar + 1
                if gap >= DODGE_MIN_GAP and score > farScore then farBest, farScore = stand, score end
            elseif gap >= DODGE_ZOMBIE_GAP then
                if score > bestScore then best, bestScore = stand, score end
            elseif gap >= DODGE_MIN_GAP then
                crowded = crowded + 1
                if score > relaxedScore then relaxedBest, relaxedScore = stand, score end
            else
                crowded = crowded + 1
            end
        end
    end
    -- a horde can leave no roomy spot; being 6+ studs from a zombie is still
    -- better than eating the blast, so the best tight spot is used second
    if not best and relaxedBest then
        best = relaxedBest
        bestRelaxed = true
    end
    -- every good spot was farther than sprint speed allows: step toward the
    -- best one, but only as far as a sprint could have carried the player
    local bestCapped = false
    if not best and farBest then
        local dir = farBest - pos
        if dir.Magnitude > 0.5 then
            local step = pos + dir.Unit * cap
            local y = groundAtLook(step.X, step.Z, pos.Y) or pos.Y
            local stand = Vector3.new(step.X, y + 4, step.Z)
            if (stand - pos).Magnitude > cap then
                stand = pos + (stand - pos).Unit * cap
            end
            local drop = stand.Y - pos.Y
            if drop <= DODGE_MAX_UP and drop >= -DODGE_MAX_DOWN and insideMap(stand)
                and dodgeSpotClear(stand) and dodgePathClear(pos, stand) then
                best = stand
                bestCapped = true
            end
        end
    end
    if best then
        local travel = (best - pos).Magnitude
        -- a projectile crosses the gap in a fraction of a second, and a circle
        -- with a nearly finished fuse leaves no time to walk out either, so in
        -- both cases the whole sprint budget is spent as a single jump now;
        -- otherwise the movement stays continuous
        local jump = nearProjectiles > 0 or remaining < 0.9 or nearest < 6
        local jumpMax = nearProjectiles > 0 and DODGE_JUMP_PROJECTILE or DODGE_JUMP_MAX
        local reserve = nearProjectiles > 0 and cap * 0.1 or cap * 0.35
        local step = jump and moveAllow(math.min(travel, jumpMax), now, reserve) or 0
        if now - dodgeLogAt > 0.5 and (jump or not dodgeGoal) then
            dodgeLogAt = now
            dlog(string.format('DODGE%s%s %.0f,%.0f,%.0f travel=%.0f/%.0f step=%.0f tl=%.1f (danger=%d flee=%s proj=%d) from %.0f,%.0f,%.0f', jump and '-JUMP' or '', bestRelaxed and '-TIGHT' or bestCapped and '-CAP' or '', best.X, best.Y, best.Z, travel, cap, step, math.min(remaining, 99), #danger, tostring(fleeing), nearProjectiles, pos.X, pos.Y, pos.Z))
        end
        if jump then
            if step > 0.5 then
                local target = pos + (best - pos).Unit * step
                local y = groundAtLook(target.X, target.Z, pos.Y)
                if y then
                    moveCharacter(char, hrp, Vector3.new(target.X, y + 4, target.Z))
                    dodgeStats.jumps = dodgeStats.jumps + 1
                end
            end
            dodgeGoal = nil
        else
            dodgeGoal = best
        end
    else
        dodgeGoal = nil
        if now - dodgeLogAt > 0.5 then
            dodgeLogAt = now
            dlog(string.format('NO SPOT danger=%d flee=%s proj=%d candidates=%d unsafe=%d outside=%d blocked=%d path=%d crowded=%d tooFar=%d noGround=%d zombies=%d', #danger, tostring(fleeing), nearProjectiles, #candidates, unsafe, outside, blocked, pathBlocked, crowded, tooFar, noGround, #spots))
        end
        -- never stand still while something is closing: take the clearest short
        -- step away from the closest zombie, within the same sprint budget
        local closest, cd = nil, math.huge
        for _, z in ipairs(spots) do
            local d = (z.pos - pos).Magnitude
            if d < cd then cd, closest = d, z.pos end
        end
        if closest and cd < 30 then
            local away = Vector3.new(pos.X - closest.X, 0, pos.Z - closest.Z)
            if away.Magnitude > 0.1 then
                away = away.Unit
                -- of the clear directions take the one with the most room:
                -- squeezing past the horde at 4 studs beats standing in a
                -- wall, and the wall check already rejected every blocked one
                local bestStep, bestGap = nil, -math.huge
                for i = 0, 7 do
                    local ang = math.rad(i * 45)
                    local dir = away * math.cos(ang) + Vector3.new(-away.Z, 0, away.X) * math.sin(ang)
                    local x, z = pos.X + dir.X * 4, pos.Z + dir.Z * 4
                    local y = groundAtLook(x, z, pos.Y)
                    if y then
                        local stand = Vector3.new(x, y + 4, z)
                        if insideMap(stand) and dodgeSpotClear(stand) and dodgePathClear(pos, stand) then
                            local gap = nearestZombie(stand, spots)
                            if gap > bestGap then bestStep, bestGap = stand, gap end
                        end
                    end
                end
                if bestStep then dodgeStep(char, hrp, bestStep, now) end
            end
        end
    end
end)


-- ---------- auto overcharge ----------
-- The game publishes the Q slot's ability and its cooldown deadline as player
-- attributes (AbilityQ = 'Overcharge', AbilityQReady = server time when the
-- cooldown ends, 0 while ready). Casting goes through the game's own key
-- handler: a direct Remotes.Ability:FireServer('Overcharge') was ignored by the
-- server, while pressing Q applies the buff and moves the attribute at once.
local overchargeNext = 0
local overchargeLog = {}
state.overchargeLog = overchargeLog
local ABILITY_Q_KEY = 81 -- Windows virtual-key code for Q
onConnect(RunService.Heartbeat, function()
    if not state.overcharge or not state.alive or state.uiOpen then return end
    local now = os.clock()
    if now < overchargeNext then return end
    local char = lp.Character
    local hum = char and char:FindFirstChildOfClass('Humanoid')
    if not hum or hum.Health <= 0 then return end
    if lp:GetAttribute('AbilityQ') ~= 'Overcharge' then return end
    local readyAt = tonumber(lp:GetAttribute('AbilityQReady')) or 0
    if workspace:GetServerTimeNow() < readyAt then return end
    -- never type a Q into chat
    if UserInputService:GetFocusedTextBox() then return end
    if type(keypress) ~= 'function' or type(keyrelease) ~= 'function' then return end
    overchargeNext = now + 2
    if #overchargeLog >= 20 then table.remove(overchargeLog, 1) end
    overchargeLog[#overchargeLog+1] = string.format('%.1f fire delta=%.1f', now, workspace:GetServerTimeNow() - readyAt)
    pcall(keypress, ABILITY_Q_KEY)
    task.delay(0.12, function() pcall(keyrelease, ABILITY_Q_KEY) end)
end)


-- Holding right mouse button turns the visible camera onto the target.
-- The game keeps the camera Scriptable and rebuilds it from its own yaw/pitch
-- every frame after our render step, so writing Camera.CFrame here is stomped
-- (tested from RenderStepped and BindToRenderStep(Last): both overwritten). It
-- builds that yaw/pitch from UserInputService:GetMouseDelta(), the same input
-- PenguiHub's cursor aim feeds, so we hand that call the delta that turns the
-- view toward the target. The camera then visibly tracks it and the game's own
-- aim and fire code follow, instead of a hidden read-only hook.
-- Silent aim ignores the right mouse button: the camera is left alone and the
-- fire code is handed the target direction directly, so it is always on while
-- AIM and SILENT are both enabled.
local rmbHeld = false
onConnect(UserInputService.InputBegan, function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton2 then rmbHeld = true end
end)
onConnect(UserInputService.InputEnded, function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton2 then rmbHeld = false end
end)

local MOUSE_RAD_PER_PX = 0.005235987755982988 -- the game's own delta-to-radians factor
local aimDelta = nil
local silentCF = nil
local frameId, servedFrame = 0, -1

-- Only for the visible-camera aim: the game reads GetMouseDelta, so returning
-- the delta toward the target turns its own camera. Consumed once per frame.
-- Silent aim never touches this hook; it only changes what the fire code reads.
local inputHook = nil
if typeof(getrawmetatable) == 'function' then
    local mt = getrawmetatable(game)
    local original = mt.__namecall
    if original then
        local hooked = newcclosure(function(self, ...)
            -- self is compared first: this runs for every namecall in the game,
            -- and a pointer compare is far cheaper than the method lookup
            if self == UserInputService and aimDelta ~= nil and servedFrame ~= frameId
                and getnamecallmethod() == 'GetMouseDelta' then
                servedFrame = frameId
                return aimDelta
            end
            return original(self, ...)
        end)
        inputHook = { meta = mt, new = hooked, old = original }
        setreadonly(mt, false)
        mt.__namecall = hooked
        setreadonly(mt, true)
    end
end

onConnect(RunService.RenderStepped, function(dt)
    frameId = frameId + 1
    aimDelta = nil
    if not state.alive or not state.aim then return end
    -- both hidden modes take the shot somewhere the camera is not pointing, so
    -- the visible view must be left alone: silent aim through the aimCFrame
    -- metatable, remote aim through the forged Fire/BulletHit. Turning right
    -- click into a camera lock on top of either one is just noise on screen.
    if state.silent or state.remote then
        return
    end
    if not rmbHeld then return end
    if UserInputService:GetFocusedTextBox() then return end
    local targetPart = pickTarget()
    if not targetPart then return end
    local cam = workspace.CurrentCamera
    local pos = cam.CFrame.Position
    local dir = targetPart.Position - pos
    if dir.Magnitude < 0.05 then return end
    dir = dir.Unit
    local look = cam.CFrame.LookVector
    local yawNow = math.atan2(-look.X, -look.Z)
    local pitchNow = math.asin(math.clamp(look.Y, -1, 1))
    local yawWant = math.atan2(-dir.X, -dir.Z)
    local pitchWant = math.asin(math.clamp(dir.Y, -1, 1))
    -- shortest way round, then the same smoothing curve PenguiHub uses
    local dYaw = (yawWant - yawNow + math.pi) % (2 * math.pi) - math.pi
    local dPitch = (pitchWant - pitchNow + math.pi) % (2 * math.pi) - math.pi
    local alpha = 1 - math.pow(1 - state.smooth, dt * 60)
    aimDelta = Vector2.new(-dYaw / MOUSE_RAD_PER_PX * alpha, -dPitch / MOUSE_RAD_PER_PX * alpha)
end)

-- ---------- no recoil / no spread ----------
-- Both are client-side. CameraController kicks the view through recoil(), and
-- WeaponController shapes every shot with the gun's Spread table. require()
-- returns the same module tables those scripts hold, so editing them here is
-- what their firing code reads; nothing is sent anywhere from this part.
-- The bloom accumulator (u133) starts at 0 on equip, and PerShot = 0 keeps it
-- there, so no spread stays exactly 0 instead of creeping after each shot.
local assist = { cc = nil, recoil = nil, spreads = nil }

local function getCameraController()
    if assist.cc then return assist.cc end
    local ok, cc = pcall(function() return require(lp.PlayerScripts.Client.CameraController) end)
    if ok and type(cc) == 'table' then
        assist.cc = cc
        return cc
    end
    return nil
end

local function getWeapons()
    local rs = game:GetService('ReplicatedStorage')
    local ok, W = pcall(function() return require(rs.Shared.Config.Weapons) end)
    if ok and type(W) == 'table' then return W end
    return nil
end

local function getWeaponController()
    if assist.wc then return assist.wc end
    local ok, wc = pcall(function() return require(lp.PlayerScripts.Client.WeaponController) end)
    if ok and type(wc) == 'table' then
        assist.wc = wc
        return wc
    end
    return nil
end

-- ---------- auto reload ----------
-- Reload in the game is gated, not just triggered. Decompiled from
-- WeaponController.startReload, which refuses to begin when any of these hold:
--   * u153 is set (a reload is already playing; it is a timestamp, not a bool)
--   * os.clock() < u135 + BoltAction.Delay + BoltAction.Time  (bolt cycling)
--   * os.clock() < u134                                (pump/feed cooldown)
--   * the magazine is already full, or reserve is empty
-- u134/u135 are internal and unreadable from here, and the magazine itself lives
-- in a closure table (u39.mag) that is not reachable through the module. So the
-- only honest inputs are the Hud callbacks the game itself drives:
--   Hud.setAmmo(clip, reserve, ...)   called on every change
--   Hud.setReloading(bool)            called when a reload starts and ends
-- Everything below is built on those two plus the weapon's own published timing,
-- and it never presses R while the game says it is already reloading.
local autoReload = {
    clip = nil, reserve = nil,
    lastAt = 0, sent = 0, hook = nil, hook2 = nil,
    failAt = nil,
    reloading = false,      -- from Hud.setReloading
    hasReloadSignal = false,
    lastShotAt = 0,         -- os.clock of the most recent Fire we saw
    shotClass = nil,        -- weapon class of that Fire
}
-- How long auto shoot stays held off while a reload is being fixed. Past this
-- Retry gap for the fallback path. Short on purpose: a refused press only means
-- "not ready yet", and the next try is a fraction of a second later instead of a
-- whole reload duration.
local AUTO_RELOAD_RETRY = 0.12
-- How long the gun is left alone before the fallback presses R at all. The game
-- starts its own reload about 0.2s after dry-firing, so anything sooner would
-- race it and restart the animation.
local AUTO_RELOAD_FALLBACK = 2
-- How long after a shot a bolt/pump weapon is still busy cycling. This is the
-- gate from the decompiled startReload, using the weapon's own BoltAction/Pump
-- numbers rather than a guess.
local function actionBusyFor(w)
    if type(w) ~= 'table' then return 0 end
    local bolt = w.BoltAction
    if type(bolt) == 'table' then
        return (tonumber(bolt.Delay) or 0) + (tonumber(bolt.Time) or 0)
    end
    local pump = w.Pump
    if type(pump) == 'table' then
        return (tonumber(pump.Delay) or 0) + (tonumber(pump.Time) or 0)
    end
    return 0
end

-- The gun is still cycling its action, so startReload would refuse right now.
local function actionBusy()
    local wc = getWeaponController()
    local w = wc and type(wc.weapon) == 'function' and wc.weapon() or nil
    local busy = actionBusyFor(w)
    if busy <= 0 then return false end
    if autoReload.shotClass ~= nil and type(w) == 'table' and w.Class ~= autoReload.shotClass then
        return false -- different gun, the timer belongs to the old one
    end
    return (os.clock() - autoReload.lastShotAt) < busy
end

-- Called from the Fire hook on every shot, so the bolt/pump gate can be timed
-- from the real last shot rather than from whenever the clip changed.
local function onAutoReloadShot(className)
    autoReload.lastShotAt = os.clock()
    autoReload.shotClass = className
end
state.onAutoReloadShot = onAutoReloadShot

-- called with the clip size the Hud is about to display
local function onClipChanged(clip)
    local was = autoReload.clip
    autoReload.clip = clip
    -- reload finished (0 -> loaded): the game's fire loop will not restart off a
    -- flag that never changed, so ask the trigger pass for a fresh press edge
    if was == 0 and clip and clip > 0 then
        state.autoRearm = 2
    end
end

-- Auto reload presses the game's own R key instead of forging the remote. Read
-- out of WeaponController's bytecode: the live magazine lives in that module's
-- own per-weapon table (u39.mag) and only its startReload/finishReload ever
-- change it; a forged Reload:FireServer() from outside is ignored. The keypress
-- goes through the same handler the player uses, so the bolt/pump gates, the
-- reload animation and the shell-by-shell shotguns behave as the game intends.
-- No click is sent, so no UI button can be pressed by it.
local RELOAD_KEY = 82 -- R
local function pressReload()
    pcall(function()
        keypress(RELOAD_KEY)
        task.wait(0.05)
        keyrelease(RELOAD_KEY)
    end)
end

local function pumpReload()
    if not state.autoReload or not state.alive then
        autoReload.failAt = nil
        return
    end
    local clip = autoReload.clip
    if clip == nil or clip > 0 then
        autoReload.failAt = nil
        return
    end
    -- an empty reserve has nothing to load; the game's own dry-fire applies
    if autoReload.reserve ~= nil and autoReload.reserve <= 0 then
        autoReload.failAt = nil
        return
    end
    -- The game reloads itself here. Decompiled dryFire(): when the trigger hits
    -- an empty magazine it plays the dry click and calls
    -- task.delay(0.2, startReload) on its own. So the correct move is to keep
    -- the trigger down and let that path run - which is exactly why the older,
    -- simpler suite reloaded smoothly: it never touched the trigger. This pump
    -- is only a fallback for the case where the game does not get there (trigger
    -- released by the player, a menu, a weapon swap). It waits a couple of
    -- seconds before doing anything, so it can never race the game's own reload.
    local now = os.clock()
    autoReload.failAt = autoReload.failAt or now
    if now - autoReload.failAt < AUTO_RELOAD_FALLBACK then return end
    if autoReload.reloading then return end
    if actionBusy() then return end
    if now - autoReload.lastAt < AUTO_RELOAD_RETRY then return end
    autoReload.lastAt = now
    autoReload.sent = autoReload.sent + 1
    pressReload()
end

state.autoReloadState = autoReload
state.pumpReload = pumpReload
state.onClipChanged = onClipChanged

-- Wraps the two Hud calls the game makes about ammo: setAmmo carries the live
-- clip (clip, reserve, ...), setReloading carries whether a reload is playing.
-- Reading the game's own state means nothing has to be predicted, and the pump
-- can retry quickly while a bolt-action refuses instead of sleeping a whole
-- reload duration. Both originals are called through so the HUD is untouched,
-- and a later unload puts them back.
local function installAutoReloadHook()
    if autoReload.hook then return end
    local ok, hud = pcall(function() return require(lp.PlayerScripts.Client.Hud) end)
    if not ok or type(hud) ~= 'table' or type(hud.setAmmo) ~= 'function' then return end
    local originalAmmo = hud.setAmmo
    local wrappedAmmo = function(a, b, c, d)
        local clip = tonumber(a)
        if clip ~= nil and clip ~= autoReload.clip then
            pcall(onClipChanged, clip)
        end
        if b ~= nil then autoReload.reserve = tonumber(b) end
        return originalAmmo(a, b, c, d)
    end
    hud.setAmmo = wrappedAmmo
    autoReload.hook = { module = hud, key = 'setAmmo', original = originalAmmo, new = wrappedAmmo }

    if type(hud.setReloading) == 'function' then
        local originalReloading = hud.setReloading
        local wrappedReloading = function(on, ...)
            autoReload.reloading = on == true
            autoReload.hasReloadSignal = true
            return originalReloading(on, ...)
        end
        hud.setReloading = wrappedReloading
        autoReload.hook2 = { module = hud, key = 'setReloading', original = originalReloading, new = wrappedReloading }
    end
end

local function removeAutoReloadHook()
    local h = autoReload.hook
    if h then
        pcall(function()
            if h.module[h.key] == h.new then h.module[h.key] = h.original end
        end)
        autoReload.hook = nil
    end
    local h2 = autoReload.hook2
    if h2 then
        pcall(function()
            if h2.module[h2.key] == h2.new then h2.module[h2.key] = h2.original end
        end)
        autoReload.hook2 = nil
    end
end

installAutoReloadHook()
state.installAutoReloadHook = installAutoReloadHook
state.removeAutoReloadHook = removeAutoReloadHook

local function setNoRecoil(on)
    state.noRecoil = on
    local cc = getCameraController()
    if not cc then return end
    if on then
        if assist.recoil == nil and type(cc.recoil) == 'function' then
            assist.recoil = cc.recoil
            cc.recoil = function() end
        end
    elseif assist.recoil ~= nil then
        cc.recoil = assist.recoil
        assist.recoil = nil
    end
end

local function setNoSpread(on)
    state.noSpread = on
    local W = getWeapons()
    if not W then return end
    if on then
        if assist.spreads == nil then
            assist.spreads = {}
            for name, w in pairs(W) do
                if type(w) == 'table' and type(w.Spread) == 'table' then
                    local s = w.Spread
                    assist.spreads[name] = {
                        Hip = s.Hip, Move = s.Move, Air = s.Air,
                        PerShot = s.PerShot, Max = s.Max, Pellet = w.PelletSpread,
                    }
                    s.Hip, s.Move, s.Air, s.PerShot, s.Max = 0, 0, 0, 0, 0
                    if w.PelletSpread ~= nil then w.PelletSpread = 0 end
                end
            end
        end
    elseif assist.spreads ~= nil then
        for name, s in pairs(assist.spreads) do
            local w = W[name]
            if type(w) == 'table' and type(w.Spread) == 'table' then
                local t = w.Spread
                t.Hip, t.Move, t.Air, t.PerShot, t.Max = s.Hip, s.Move, s.Air, s.PerShot, s.Max
                if s.Pellet ~= nil then w.PelletSpread = s.Pellet end
            end
        end
        assist.spreads = nil
    end
end

-- Silent aim stays entirely client-side: no remote is hooked or rewritten. The
-- fire code reads CameraController.aimCFrame, so the module table gets a small
-- metatable that hands out a camera-to-target CFrame while silent aim is on and
-- falls back to the game's real aimCFrame otherwise. The rendered camera never
-- moves, and the game's own fire path sends what it computes as usual.
local silentAim = { cc = nil, installed = false, raw = nil }

local function buildSilentCF()
    local cc = getCameraController()
    if not cc then return nil end
    local targetPart = aimTarget()
    if not targetPart then return nil end
    local realAim = silentAim.raw
    local origin = (typeof(realAim) == 'CFrame' and realAim.Position)
        or (lp.Character and lp.Character:FindFirstChild('Head') and lp.Character.Head.Position)
        or workspace.CurrentCamera.CFrame.Position
    local dir = targetPart.Position - origin
    if dir.Magnitude < 0.05 then return nil end
    return CFrame.lookAt(origin, origin + dir.Unit)
end

-- Shotguns: the server takes the client's own pellet hits but rejects forged
-- ones whose positions do not match each pellet's spread ray, so for a
-- multi-pellet weapon the shot goes through aimCFrame (the silent-aim path)
-- instead of forging. The runtime weapon table does not always carry Pellets,
-- so the config is matched by RPM/Range/Fallback. Cached because this is asked
-- on every aimCFrame read.
local mpAt, mpVal = -math.huge, false
local function multiPellet()
    local now = os.clock()
    if now - mpAt < 0.2 then return mpVal end
    mpAt = now
    mpVal = false
    local wc = getWeaponController()
    local w = wc and type(wc.weapon) == 'function' and wc.weapon() or nil
    local W = getWeapons()
    if type(w) == 'table' and W then
        local n = tonumber(w.Pellets)
        if n == nil then
            for _, cfg in pairs(W) do
                if type(cfg) == 'table' and cfg.RPM == w.RPM and cfg.Range == w.Range and cfg.Fallback == w.Fallback then
                    n = tonumber(cfg.Pellets)
                    break
                end
            end
        end
        mpVal = n ~= nil and n > 1
    end
    return mpVal
end

local function installSilentAim()
    local cc = getCameraController()
    if not cc or silentAim.installed then return end
    if getmetatable(cc) ~= nil then return end
    silentAim.cc = cc
    silentAim.raw = cc.aimCFrame
    rawset(cc, 'aimCFrame', nil)
    local cachedFrame, cachedCF = -1, nil
    setmetatable(cc, {
        __index = function(_, key)
            if key == 'aimCFrame' then
                if state.alive and (state.aim or state.autoShoot) and (state.silent or (state.remote and multiPellet())) then
                    -- compute on read so a shot never depends on our render step
                    -- having run first; recompute at most once per frame
                    if cachedFrame ~= frameId then
                        cachedFrame = frameId
                        cachedCF = buildSilentCF()
                    end
                    if cachedCF then return cachedCF end
                end
                return silentAim.raw
            end
        end,
        __newindex = function(t, key, value)
            if key == 'aimCFrame' then
                silentAim.raw = value
                cachedFrame, cachedCF = -1, nil
            else
                rawset(t, key, value)
            end
        end,
    })
    silentAim.installed = true
end

-- ---------- remote aim ----------
-- Fire and BulletHit are plain RemoteEvents the server accepts as-is. The Fire
-- payload is {w=weaponClass, o=origin, d=direction, s=shotNumber} and the server
-- never rebuilds the shot: the client's own bullet raycast decides what was hit
-- and sends {shot, pellet, id, region, position} to BulletHit. So remote aim is
-- two moves: point this shot's Fire direction at the target, and send that
-- BulletHit ourselves with the id the game knows the zombie by.
--
-- Verified live with zy_spy: three forged shots each landed on the intended
-- zombie's Head (region=Head, id matched) while the camera never moved.
--
-- The id comes from ZombieRenderer.identify(part) -> rec.id. It is looked up per
-- shot, not cached, because the game recycles rigs and the id follows the rig,
-- not the client.
local remoteAim = {
    fire = nil,      -- RemoteEvent "Fire"
    hit = nil,       -- RemoteEvent "BulletHit"
    zr = nil,        -- ZombieRenderer module
    hook = nil,      -- {meta, new, old} or nil
    sent = 0,        -- forged hits this session
    lastPellets = 0,
    lastPelletWant = 0,
    log = {},        -- ring buffer of the last forged entries, for live checks
    lastError = nil,
}

local function getRemoteModules()
    if remoteAim.fire and remoteAim.hit and remoteAim.zr then return true end
    local rs = game:GetService('ReplicatedStorage')
    local okNet, Net = pcall(function() return require(rs.Shared.Net) end)
    if not okNet or type(Net) ~= 'table' or type(Net.get) ~= 'function' then
        remoteAim.lastError = 'no Net module'
        return false
    end
    local okFire, fire = pcall(function() return Net.get('Fire') end)
    local okHit, hit = pcall(function() return Net.get('BulletHit') end)
    if not okFire or not okHit or not fire or not hit then
        remoteAim.lastError = 'no Fire/BulletHit remote'
        return false
    end
    local okZr, zr = pcall(function() return require(lp.PlayerScripts.Client.ZombieRenderer) end)
    if not okZr or type(zr) ~= 'table' or type(zr.identify) ~= 'function' then
        remoteAim.lastError = 'no ZombieRenderer.identify'
        return false
    end
    remoteAim.fire, remoteAim.hit, remoteAim.zr = fire, hit, zr
    remoteAim.lastError = nil
    return true
end

-- The game fires BulletHit itself the frame after the bullet raycast lands. For a
-- forged shot we send the hit first, then swallow the game's copy so damage is
-- not double-counted. Keyed by shot number and cleared on the next shot, unlike
-- the old probe which kept every key forever and therefore dropped the client's
-- own hits from that point on.
local forgedShots = {}   -- shotNumber -> true, dropped from the game's list
local sendingForged = false
local forgedDepth = 0
local removeRemoteHook   -- forward: the toggle and the teardown both call it

-- Returns the shot number we hijacked, or nil. The Fire payload table is the
-- same one the game built, so only d (direction) is touched.
--
-- The geometry gate runs here against payload.o, which is the real muzzle the
-- game's bullet will travel from, not the head or the camera. pickTarget has
-- already checked the head line, but the muzzle can sit on the other side of a
-- doorway, so the shot itself gets its own check: if the bullet has no clear
-- line, the payload is left alone and the game fires where the player pointed.
-- Shotgun pellet count: the shared config names it per weapon family, so every
-- plausible field is checked and the first count above 1 wins. One pellet when
-- nothing says otherwise.
local function pelletCount(name)
    if not name then return 1 end
    local ok, W = pcall(function()
        return require(game:GetService('ReplicatedStorage').Shared.Config.Weapons)
    end)
    if not ok or type(W) ~= 'table' then return 1 end
    local cfg = W[name]
    if type(cfg) ~= 'table' then return 1 end
    for _, key in ipairs({ 'BulletsPerShot', 'Pellets', 'PelletCount', 'Bullets', 'Shots', 'ShotCount' }) do
        local v = tonumber(cfg[key])
        if v and v > 1 then return math.floor(v) end
    end
    return 1
end

local function forgeFire(payload)
    if type(payload) ~= 'table' then return nil end
    if typeof(payload.o) ~= 'Vector3' or typeof(payload.d) ~= 'Vector3' then return nil end
    if payload.s == nil then return nil end
    -- shotguns are left to the game's own pellet raycast (see multiPellet):
    -- return here so the client's real hit list is not dropped for a forged one
    local pellets = pelletCount(payload.w)
    if pellets > 1 then
        remoteAim.lastPellets = 0
        remoteAim.lastPelletWant = pellets
        local log = remoteAim.log
        if #log >= 60 then table.remove(log, 1) end
        log[#log+1] = string.format('%s shot=%s %d pellets -> aimCFrame', tostring(payload.w), tostring(payload.s), pellets)
        return nil
    end

    local part, model = aimTarget()
    if not part or not model then return nil end
    if not clearShot(payload.o, part, model) then return nil end

    local okId, rec, region = pcall(function() return remoteAim.zr.identify(part) end)
    if not okId or not rec or rec.id == nil then return nil end

    local dir = part.Position - payload.o
    if dir.Magnitude < 0.05 then return nil end
    payload.d = dir.Unit
    forgedShots[payload.s] = true

    -- Penetration. The game's own bullet keeps flying through up to
    -- Penetration + Pierce zombies and reports every one of them in the same
    -- BulletHit, same shot and pellet, in the order it crossed them. Forging one
    -- entry threw the rest of the line away. This walks the same ray from the
    -- muzzle, collecting each zombie until the allowance runs out or something
    -- that is not a zombie (a wall) ends the bullet. The aimed target keeps the
    -- head part and region it was picked for; the others use the part the ray
    -- actually crossed, so their region is true. Dead rigs and thralls are
    -- skipped without being sent.
    local allowed = weaponPierce() + 1
    local reach = weaponRange() or state.range
    local filter = {}
    if workspace.CurrentCamera then filter[#filter + 1] = workspace.CurrentCamera end
    if lp.Character then filter[#filter + 1] = lp.Character end
    local fx = workspace:FindFirstChild('ZY_Effects')
    if fx then filter[#filter + 1] = fx end

    local entries = {}
    local origin, left = payload.o, reach
    for _ = 1, allowed + 4 do
        if #entries >= allowed or left <= 0 then break end
        rayParams.FilterDescendantsInstances = filter
        local hit = workspace:Raycast(origin, payload.d * left, rayParams)
        if not hit then break end
        local hitRegion, hitRec = regionOf(hit.Instance)
        if not hitRec or hitRec.id == nil then break end -- not a zombie: the bullet stops here
        local hitModel = hitRec.model
        if hitModel == model then
            entries[#entries + 1] = { 1, rec.id, region, part.Position }
        elseif hitModel and not dead(hitModel) and not isThrall(hitModel) then
            entries[#entries + 1] = { 1, hitRec.id, hitRegion, hit.Position }
        end
        if not hitModel then break end
        filter[#filter + 1] = hitModel
        left = left - (hit.Position - origin).Magnitude
        origin = hit.Position
    end
    if #entries == 0 then
        entries[1] = { 1, rec.id, region, part.Position }
    end
    remoteAim.lastPellets = #entries
    remoteAim.lastPelletWant = allowed
    local log = remoteAim.log
    for _, e in ipairs(entries) do
        if #log >= 60 then table.remove(log, 1) end
        log[#log+1] = string.format('%s shot=%s p%d id=%s %s @%.0f,%.0f,%.0f',
            tostring(payload.w), tostring(payload.s), e[1], tostring(e[2]), tostring(e[3]), e[4].X, e[4].Y, e[4].Z)
    end

    return payload.s, entries
end

local function sendForgedHit(shot, entries)
    if not remoteAim.hit then return false end
    sendingForged = true
    forgedDepth = forgedDepth + 1
    local payload = {}
    for i, e in ipairs(entries) do
        payload[i] = { shot, e[1], e[2], e[3], e[4] }
    end
    local ok = pcall(function()
        remoteAim.hit:FireServer(payload)
    end)
    forgedDepth = forgedDepth - 1
    if forgedDepth <= 0 then
        forgedDepth = 0
        sendingForged = false
    end
    if ok then remoteAim.sent = remoteAim.sent + 1 end
    return ok
end

-- Drops the game's own hit for a shot we already forged. Called from inside the
-- game's FireServer; returns the list to send, or nil to send nothing.
local function filterGameHits(list)
    if sendingForged or type(list) ~= 'table' then return list end
    if next(forgedShots) == nil then return list end
    local keep = {}
    for _, h in ipairs(list) do
        if type(h) ~= 'table' or forgedShots[h[1]] == nil then
            keep[#keep + 1] = h
        end
    end
    -- the shot has been dealt with either way, so the key never leaks forward
    for shot in pairs(forgedShots) do forgedShots[shot] = nil end
    if #keep == 0 then return nil end
    if #keep ~= #list then return keep end
    return list
end

local function installRemoteHook()
    if remoteAim.hook then return end
    if not getRemoteModules() then return end
    if typeof(getrawmetatable) ~= 'function' or typeof(newcclosure) ~= 'function'
        or typeof(setreadonly) ~= 'function' or typeof(getnamecallmethod) ~= 'function' then
        remoteAim.lastError = 'executor missing metatable primitives'
        return
    end

    local mt = getrawmetatable(game)
    local original = mt.__namecall
    if type(original) ~= 'function' then
        remoteAim.lastError = 'no __namecall to hook'
        return
    end

    local hooked = newcclosure(function(self, ...)
        -- pointer compare first: this runs for every namecall in the game
        if self == remoteAim.fire then
            if getnamecallmethod() == 'FireServer' and state.alive and state.aim and state.remote then
                local shot, entries = forgeFire((...))
                local res = original(self, ...)
                if shot then
                    -- after the game's own Fire so the server sees Fire then Hit
                    task.defer(function()
                        if state.alive and state.remote then
                            sendForgedHit(shot, entries)
                        end
                    end)
                end
                return res
            end
        elseif self == remoteAim.hit then
            if getnamecallmethod() == 'FireServer' then
                local list = (...)
                local keep = filterGameHits(list)
                if keep == nil then return end
                if keep ~= list then return original(self, keep) end
            end
        end
        return original(self, ...)
    end)

    setreadonly(mt, false)
    mt.__namecall = hooked
    setreadonly(mt, true)
    remoteAim.hook = { meta = mt, new = hooked, old = original }
end

removeRemoteHook = function()
    local h = remoteAim.hook
    if not h then return end
    pcall(function()
        if h.meta.__namecall == h.new then
            setreadonly(h.meta, false)
            h.meta.__namecall = h.old
            setreadonly(h.meta, true)
        end
    end)
    remoteAim.hook = nil
    for shot in pairs(forgedShots) do forgedShots[shot] = nil end
end

-- ---------- player ESP ----------
-- Ported from PenguinHub's player ESP (combine/src/57-render-esp.lua): a
-- Highlight fill on the character plus a billboard over the root with display
-- name, @username, distance and user id, and an optional health bar. Same
-- defaults as PenguinHub (box on, name/user/id/distance on, health off, 15000
-- stud limit, fill transparency 0.5) and the same 0.5 s wait before rebuilding
-- after a respawn, so streaming does not thrash the Highlight. Friends are
-- green, everyone else white. Tracers and PenguinHub's player lists are not
-- ported. Everything lives in one table: this file sits close to Luau's
-- 200-locals limit.
local pe = {
    storage = {},   -- player -> { char, hl, gui, name, hp, dist }
    cooldown = {},  -- player -> when the respawn wait started
    friends = setmetatable({}, { __mode = 'k' }),
    maxDist = 15000,
    transparency = 1, -- fill transparency, 1 = fully clear (PenguinHub's slider at 100)
    showBox = true, showName = true, showHP = true, showDist = true,
}
state.playerEsp = pe

function pe.drop(p)
    local s = pe.storage[p]
    if not s then return end
    pe.storage[p] = nil
    if s.hl then pcall(function() s.hl:Destroy() end) end
    if s.gui then pcall(function() s.gui:Destroy() end) end
end

function pe.clear()
    if next(pe.storage) == nil then return end
    for p in pairs(pe.storage) do pe.drop(p) end
end

-- IsFriendsWith can yield, so it runs off to the side once per player and the
-- answer is picked up on a later pass
function pe.isFriend(p)
    local v = pe.friends[p]
    if v == nil then
        pe.friends[p] = false
        task.spawn(function()
            local ok, r = pcall(lp.IsFriendsWith, lp, p.UserId)
            if ok then pe.friends[p] = r == true end
        end)
        return false
    end
    return v
end

function pe.build(p, char, root)
    local hl = Instance.new('Highlight')
    hl.Name = 'ZY_PESP_HL'
    hl.Adornee = char
    hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    hl.Enabled = false
    hl.Parent = char

    local gui = Instance.new('BillboardGui')
    gui.Name = 'ZY_PESP_BB'
    gui.Size = UDim2.fromOffset(200, 80)
    gui.StudsOffset = Vector3.new(0, 4.5, 0)
    gui.AlwaysOnTop = true
    gui.LightInfluence = 0
    local list = Instance.new('UIListLayout', gui)
    list.SortOrder = Enum.SortOrder.LayoutOrder
    list.HorizontalAlignment = Enum.HorizontalAlignment.Center
    list.Padding = UDim.new(0, 1)

    local function text(name, order, size, color)
        local l = Instance.new('TextLabel')
        l.Name = name
        l.BackgroundTransparency = 1
        l.Size = UDim2.new(1, 0, 0, size)
        l.Font = Enum.Font.GothamBold
        l.TextSize = size
        l.TextStrokeTransparency = 0.5
        l.LayoutOrder = order
        if color then l.TextColor3 = color end
        l.Parent = gui
        return l
    end
    local s = { char = char, hl = hl, gui = gui }
    s.name = text('Name', 1, 14)
    s.hp = text('HP', 2, 11)
    s.dist = text('Dist', 3, 11, Color3.fromRGB(0, 230, 230))

    gui.Parent = root
    return s
end

function pe.step()
    local cam = workspace.CurrentCamera
    local myChar = lp.Character
    local myRoot = myChar and myChar:FindFirstChild('HumanoidRootPart')
    local myPos = myRoot and myRoot.Position or (cam and cam.CFrame.Position) or Vector3.zero
    local now = os.clock()
    local seen = {}

    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= lp then
            local char = p.Character
            local root = char and char:FindFirstChild('HumanoidRootPart')
            local hum = char and char:FindFirstChildOfClass('Humanoid')
            local dist = root and (myPos - root.Position).Magnitude or math.huge
            if root and hum and hum.Health > 0 and dist <= pe.maxDist then
                seen[p] = true
                local s = pe.storage[p]
                local invalid = not s or s.char ~= char or not s.hl.Parent or not s.gui.Parent
                if invalid then
                    -- a respawn streams in piece by piece: hold off before rebuilding
                    pe.cooldown[p] = pe.cooldown[p] or now
                    if not s or now - pe.cooldown[p] >= 0.5 then
                        pe.drop(p)
                        pe.cooldown[p] = nil
                        s = pe.build(p, char, root)
                        pe.storage[p] = s
                    else
                        s = nil
                    end
                else
                    pe.cooldown[p] = nil
                end

                if s then
                    local col = pe.isFriend(p) and Color3.fromRGB(0, 255, 0) or Color3.fromRGB(255, 255, 255)
                    local hl = s.hl
                    if hl.FillColor ~= col then hl.FillColor = col end
                    if hl.OutlineColor ~= col then hl.OutlineColor = col end
                    if hl.FillTransparency ~= pe.transparency then hl.FillTransparency = pe.transparency end
                    if hl.Enabled ~= pe.showBox then hl.Enabled = pe.showBox end

                    local nameText = p.DisplayName or p.Name
                    if s.name.Text ~= nameText then s.name.Text = nameText end
                    if s.name.TextColor3 ~= col then s.name.TextColor3 = col end
                    if s.name.Visible ~= pe.showName then s.name.Visible = pe.showName end

                    -- health as numbers, current/max, tinted green to red by how full it is
                    local maxHp = math.max(hum.MaxHealth, 1)
                    local hpText = math.floor(hum.Health + 0.5) .. '/' .. math.floor(maxHp + 0.5)
                    if s.hp.Text ~= hpText then s.hp.Text = hpText end
                    local hpCol = Color3.fromHSV(math.clamp(hum.Health / maxHp, 0, 1) * 0.3, 1, 1)
                    if s.hp.TextColor3 ~= hpCol then s.hp.TextColor3 = hpCol end
                    if s.hp.Visible ~= pe.showHP then s.hp.Visible = pe.showHP end

                    local distText = math.floor(dist) .. 'm'
                    if s.dist.Text ~= distText then s.dist.Text = distText end
                    if s.dist.Visible ~= pe.showDist then s.dist.Visible = pe.showDist end

                    -- the label rides higher the farther away the player is
                    local offset = Vector3.new(0, 3 + math.clamp(dist / 50, 0, 5), 0)
                    if (s.gui.StudsOffset - offset).Magnitude > 0.05 then s.gui.StudsOffset = offset end
                    if not s.gui.Enabled then s.gui.Enabled = true end
                end
            end
        end
    end

    -- anyone who left, died or moved out of range loses their ESP
    for p in pairs(pe.storage) do
        if not seen[p] then pe.drop(p) end
    end
    for p in pairs(pe.cooldown) do
        if not seen[p] then pe.cooldown[p] = nil end
    end
end

-- ] flips between zombie ESP and player ESP; it also switches ESP on if it was off
function pe.flip()
    state.esp = true
    state.espMode = state.espMode == 'player' and 'zombie' or 'player'
    if state.espMode == 'player' then
        for model in pairs(tracked) do drop(model) end
    else
        pe.clear()
    end
    for _, t in ipairs(state.toggleButtons) do
        if t.button.Name == 'ESP' then
            t.text = state.espMode == 'player' and 'PLAYER ESP' or 'ESP'
        end
    end
    refreshToggles()
end

onToggleEsp = function()
    state.esp = not state.esp
    if not state.esp then
        for model in pairs(tracked) do drop(model) end
        pe.clear()
    end
    refreshToggles()
end

onToggleAim = function()
    state.aim = not state.aim
    if not state.aim then
        aimDelta = nil
        silentCF = nil
    end
    if fovCircle then fovCircle.Visible = state.aim end
    refreshToggles()
end

onToggleSilent = function()
    state.silent = not state.silent
    -- silent aim rewrites the same shot through aimCFrame; two writers to one
    -- bullet just fight, so turning it on turns remote off
    if state.silent and state.remote then
        state.remote = false
        removeRemoteHook()
    end
    refreshToggles()
end

onToggleRemote = function()
    if not state.remote and not getRemoteModules() then
        -- no Net/ZombieRenderer in this place: stay off rather than pretending
        state.remote = false
        if remoteAim.lastError and state.partLabel then
            state.partLabel.Text = 'NO NET'
        end
        refreshToggles()
        return
    end
    state.remote = not state.remote
    if state.remote then
        if state.silent then state.silent = false end
        -- a right-click pull may already be queued for this frame; drop it so the
        -- camera does not take one last step as remote takes over
        aimDelta = nil
        installRemoteHook()
        if not remoteAim.hook then
            state.remote = false
            if state.partLabel and remoteAim.lastError then
                state.partLabel.Text = 'NO HOOK'
            end
        end
    else
        removeRemoteHook()
    end
    refreshToggles()
end

onToggleRecoil = function()
    setNoRecoil(not state.noRecoil)
    refreshToggles()
end

onToggleSpread = function()
    setNoSpread(not state.noSpread)
    refreshToggles()
end

-- RightShift opens/closes the panel. The game owns the cursor and keeps firing
-- input live, so while it is open we set the module's own menu flags: free the
-- cursor and block the weapon, exactly like the in-game menu does. Both are put
-- back on close (and re-asserted every tick in case the game resets them).
local function setUiOpen(open)
    state.uiOpen = open
    if panel then panel.Visible = open end
    if cp.refresh then cp.refresh() end

    local cc = getCameraController()
    if cc then cc.free = open end

    local wc = getWeaponController()
    if wc then
        if open then
            if assist.blockedWas == nil then assist.blockedWas = wc.blocked end
            wc.blocked = true
        elseif assist.blockedWas ~= nil then
            wc.blocked = assist.blockedWas
            assist.blockedWas = nil
        end
    end
end

onConnect(UserInputService.InputBegan, function(input)
    if UserInputService:GetFocusedTextBox() then return end
    local key = input.KeyCode
    if key == Enum.KeyCode.RightShift then
        setUiOpen(not state.uiOpen)
    elseif key == Enum.KeyCode.Quote then
        -- ' switches the aim target between head and torso
        state.torso = not state.torso
        if state.partLabel then state.partLabel.Text = state.torso and 'TORSO' or 'HEAD' end
    elseif key == Enum.KeyCode.RightBracket then
        pe.flip()
    elseif key == Enum.KeyCode.LeftBracket then
        onToggleAutoShoot()
    elseif key == Enum.KeyCode.Semicolon then
        -- switches the Custom preset between its two lists (main / 2nd weapon)
        cp.override = not cp.override
        cp.slotAt = -math.huge
        cp.activeKey()
        refreshToggles()
    end
end)

setNoRecoil(state.noRecoil)
setNoSpread(state.noSpread)
installSilentAim()
-- remote is on by default now, and only the toggle used to install the hook;
-- without this the panel would say ON while every shot went unfiltered
if state.remote then
    installRemoteHook()
    if not remoteAim.hook then state.remote = false end
end
setUiOpen(false)

local last = 0
onConnect(RunService.Heartbeat, function()
    local now = os.clock()
    if now - last < 0.15 then return end
    last = now
    if not state.alive then return end
    if state.uiOpen then
        local cc = getCameraController()
        if cc then cc.free = true end
        local wc = getWeaponController()
        if wc then wc.blocked = true end
    end
    if fovCircle then fovCircle.Visible = state.aim end
    -- keeps asking while the clip reads 0; the Hud callback alone goes quiet
    -- because an unchanged 0 is not a "change"
    if state.pumpReload then pcall(state.pumpReload) end
    refreshAimList()
    if not state.esp then return end
    if state.espMode == 'player' then
        pe.step()
    else
        sweep()
    end
end)



-- ---------- unload ----------
-- one pass, no guards on the flags: everything this run made is disconnected,
-- unbound, unparented and dropped, the GUI destroyed, the globals cleared. Kept
-- on the state table so the button, a connector cleanup and a reload all land on
-- the same function and a second call is harmless.
local function teardown()
    if not state.alive then return end
    state.alive = false
    state.esp = false
    state.aim = false

    for _, conn in ipairs(connections) do
        pcall(function() conn:Disconnect() end)
    end
    table.clear(connections)

    -- prompts are put back before anything else is torn down, so an unload never
    -- leaves the map with every hold bar missing
    state.instaInteract = false
    restorePrompts()

    -- the hook is the one thing a reload must not stack: put the original back
    state.autoShoot = false
    stopShooting()
    releaseAutoFire()
    if inputHook then
        pcall(function()
            if inputHook.meta.__namecall == inputHook.new then
                setreadonly(inputHook.meta, false)
                inputHook.meta.__namecall = inputHook.old
                setreadonly(inputHook.meta, true)
            end
        end)
        inputHook = nil
    end
    aimDelta = nil
    silentCF = nil

    state.remote = false
    removeRemoteHook()
    if removeAutoReloadHook then pcall(removeAutoReloadHook) end

    if silentAim.installed then
        pcall(function()
            setmetatable(silentAim.cc, nil)
            silentAim.cc.aimCFrame = silentAim.raw
        end)
        silentAim.installed = false
    end

    setUiOpen(false)

    for model in pairs(tracked) do drop(model) end
    pe.clear()
    state.ze.showBars()
    table.clear(aimList)

    state.noRecoil = false
    state.noSpread = false
    pcall(function() setNoRecoil(false) end)
    pcall(function() setNoSpread(false) end)
    refreshToggles()

    if button then
        button.Text = 'UNLOADED'
        button.Active = false
        button.AutoButtonColor = false
        button.BackgroundColor3 = Color3.fromRGB(26, 26, 28)
        button.TextColor3 = OFF
    end
    if fovCircle then fovCircle.Visible = false end

    if getgenv().ZY_SUITE == state then getgenv().ZY_SUITE = nil end
    if getgenv().ZY_SUITE_UNLOAD == teardown then getgenv().ZY_SUITE_UNLOAD = nil end

    -- hidden first so the last frame cannot show a half-dead panel
    if gui then
        gui.Enabled = false
        gui:Destroy()
        gui = nil
    end
end
state.teardown = teardown
-- the remote probe counters, for testing without a panel click
state.remoteAim = remoteAim
state.setInstaInteract = setInstaInteract
getgenv().ZY_SUITE = state
getgenv().ZY_SUITE_UNLOAD = teardown

button.MouseButton1Click:Connect(teardown)
STATE.onCleanup(function()
    state.teardown()
end)

sweep()
paint()

while STATE.alive() do
    task.wait(0.5)
end

-- STATE was retired: the cleanup above already ran. This only covers a cleanup
-- that somehow did not fire, so nothing is left on screen either way.
state.teardown()
