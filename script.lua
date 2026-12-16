local getgenv = getgenv or function() return _G end
local cloneref = cloneref or function(r) return r end
local rconsoleprint = rconsoleprint or function(...) print(...) end

local okEnv, env = pcall(getfenv)
if not okEnv or type(env) ~= "table" then env = _G end
local queue_on_teleport = env.queue_on_teleport
    or (env.syn and env.syn.queue_on_teleport)
    or (env.fluxus and env.fluxus.queue_on_teleport)
    or env.queue_to_teleport
local writefile = writefile
local readfile = readfile
local isfile = isfile
local makefolder = makefolder
local Drawing = Drawing

if getgenv().PenguinHub_Active then
    return
end
getgenv().PenguinHub_Active = true
getgenv().PenguinHubRunning = true

local PH = {}

PH.env = (getgenv and getgenv()) or _G

PH.Caps = {
 mousemove = type(mousemoverel) == "function",
 drawing = type(Drawing) == "table" and type(Drawing.new) == "function",
 writefile = type(writefile) == "function",
 readfile = type(readfile) == "function",
 makefolder = type(makefolder) == "function",
 cloneref = type(cloneref) == "function",
 queue_on_teleport = type(queue_on_teleport) == "function",
}

_G.PenguinHub_Debug = false

do
    local MAX_ENTRIES = 120
    local entries = {}
    local nextIndex = 1
    local totalErrors = 0
    local lastKeyIndex = {}

    local function record(scope, err)
        scope = tostring(scope or "?")
        local msg = tostring(err or "unknown error")
        totalErrors = totalErrors + 1

        local key = scope .. "|" .. msg
        local slot = lastKeyIndex[key]
        if slot and entries[slot] and entries[slot].Key == key then
            entries[slot].Count = entries[slot].Count + 1
            entries[slot].Time = os.clock()
            return
        end

        local e = entries[nextIndex]
        if e then

            if e.Key and lastKeyIndex[e.Key] == nextIndex then
                lastKeyIndex[e.Key] = nil
            end
        else
            e = {}
            entries[nextIndex] = e
        end
        e.Key = key
        e.Scope = scope
        e.Err = msg
        e.Time = os.clock()
        e.Count = 1
        lastKeyIndex[key] = nextIndex

        nextIndex = nextIndex + 1
        if nextIndex > MAX_ENTRIES then nextIndex = 1 end

    end

    PH.Debug = {
        Record = record,

        Try = function(scope, fn, ...)
            local ok, res = pcall(fn, ...)
            if not ok then record(scope, res) end
            return ok, res
        end,

        TotalErrors = function()
            return totalErrors
        end,

        Last = function()
            local best, bestTime = nil, -1
            for _, e in pairs(entries) do
                if e.Time and e.Time > bestTime then
                    bestTime = e.Time
                    best = e
                end
            end
            return best
        end,

        Dump = function()
            local out = {}
            for _, e in pairs(entries) do
                if e.Scope then
                    table.insert(out, {
                        Scope = e.Scope,
                        Err = e.Err,
                        Time = e.Time,
                        Count = e.Count,
                    })
                end
            end
            table.sort(out, function(a, b) return (a.Time or 0) > (b.Time or 0) end)
            return out
        end,
    }
end

getgenv().PenguinHub_Debug_Dump = PH.Debug.Dump
getgenv().PenguinHub_Debug_Last = PH.Debug.Last

local Players = cloneref(game:GetService("Players"))
local RunService = cloneref(game:GetService("RunService"))
local UserInputService = cloneref(game:GetService("UserInputService"))
local Workspace = cloneref(game:GetService("Workspace"))
local Lighting = cloneref(game:GetService("Lighting"))
local CoreGui = cloneref(game:GetService("CoreGui"))
local CollectionService = cloneref(game:GetService("CollectionService"))
local TweenService = cloneref(game:GetService("TweenService"))
local TeleportService = cloneref(game:GetService("TeleportService"))
local HttpService = cloneref(game:GetService("HttpService"))
local LogService = cloneref(game:GetService("LogService"))
local Stats = cloneref(game:GetService("Stats"))

local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
    repeat
        task.wait()
        LocalPlayer = Players.LocalPlayer
    until LocalPlayer
end

if not getgenv().PenguinHub_Connections then getgenv().PenguinHub_Connections = {} end
local Connections = getgenv().PenguinHub_Connections

local _connIndex = setmetatable({}, { __mode = "k" })

local function Track(connection)
    local n = #Connections + 1
    Connections[n] = connection
    _connIndex[connection] = n
    return connection
end

local function _Untrack(connection)
    if not connection then return end
    local idx = _connIndex[connection]

    if idx and Connections[idx] == connection then
        local n = #Connections
        local last = Connections[n]
        Connections[idx] = last
        _connIndex[last] = idx
        Connections[n] = nil
        _connIndex[connection] = nil
    end
    if connection.Disconnect then
        pcall(function() connection:Disconnect() end)
    end
end

local SaveConfig
local AudioState = {
    OriginalVolume = 0.5,
    WiretappedPlayers = {},
    ActiveWiretapWires = {},
    WiretappedHeadsCache = {},
    isSettingVolume = false,
    UpdateGameVolume = nil,
    OriginalSoundVolumes = setmetatable({}, { __mode = "k" }),
    SoundConnections = setmetatable({}, { __mode = "k" })
}
local ClearWaypointBeacons = nil
local _isUnloading = nil
local StartFreecam = nil
local StopFreecam = nil
local UpdateWaypointList = nil
local PopulatePlayerCards = nil
local _tracerFrameIdx = nil

local controls = nil
PH.GetControls = function()
    if controls then return controls end
    pcall(function()
        local pm = LocalPlayer:FindFirstChildOfClass('PlayerScripts') and
            LocalPlayer.PlayerScripts:FindFirstChild('PlayerModule')
        if pm and pm.GetControls then controls = pm:GetControls() end
    end)
    return controls
end
local StatsLbl = nil
local subsystemDurations = nil
local lagSpikeTimer = 0
local lastSpikeSource = ""
local fpsVal = 0
local pingVal = 0

local _saveDebounce = nil
local _saveGen = 0
local function DeferredSave()
    if _saveDebounce then pcall(task.cancel, _saveDebounce) end
    _saveGen = _saveGen + 1
    local myGen = _saveGen
    _saveDebounce = task.delay(1.5, function()
        if myGen ~= _saveGen then return end
        pcall(function() SaveConfig() end)
        if myGen == _saveGen then _saveDebounce = nil end
    end)
end

local Camera = Workspace.CurrentCamera
if not Camera then
    repeat
        task.wait()
        Camera = Workspace.CurrentCamera
    until Camera
end
Track(Workspace:GetPropertyChangedSignal("CurrentCamera"):Connect(function()
    local cam = Workspace.CurrentCamera
    if cam then
        Camera = cam
    end
end))

local Theme = {

    MainBg     = Color3.fromRGB(13, 14, 16),
    Sidebar    = Color3.fromRGB(18, 19, 22),
    PanelBg    = Color3.fromRGB(23, 25, 28),
    Card       = Color3.fromRGB(21, 23, 26),
    CardHover  = Color3.fromRGB(30, 33, 38),
    RowHover   = Color3.fromRGB(26, 28, 32),
    Inset      = Color3.fromRGB(10, 11, 12),

    Accent     = Color3.fromRGB(4, 53, 106),
    AccentLit  = Color3.fromRGB(76, 134, 200),
    AccentDark = Color3.fromRGB(3, 34, 68),
    AccentSoft = Color3.fromRGB(10, 30, 52),

    TextTitle  = Color3.fromRGB(231, 232, 234),
    TextDesc   = Color3.fromRGB(157, 161, 168),
    TextMuted  = Color3.fromRGB(110, 114, 120),

    ToggleOff  = Color3.fromRGB(36, 38, 42),
    TrackOn    = Color3.fromRGB(43, 46, 51),
    KnobOn     = Color3.fromRGB(76, 134, 200),
    KnobOff    = Color3.fromRGB(110, 114, 120),

    Border     = Color3.fromRGB(36, 39, 43),
    BorderHi   = Color3.fromRGB(52, 56, 62),
    Divider    = Color3.fromRGB(30, 33, 38),

    Success    = Color3.fromRGB(87, 192, 138),
    Danger     = Color3.fromRGB(224, 101, 92),
    DangerBg   = Color3.fromRGB(42, 21, 23),

    SizeTitle  = 15,
    SizeMaster = 13,
    SizeBody   = 12,
    SizeLabel  = 11,
    SizeMeta   = 10,

    Pad        = 16,
    PadPage    = 20,
    RowH       = 36,
    SliderH    = 46,
    NavRow     = 28,

    RadiusWin  = 12,
    RadiusCard = 10,
    RadiusCtl  = 6,
}

do
    local mono = Enum.Font.Code
    pcall(function()
        local candidate = Enum.Font.RobotoMono
        if candidate then mono = candidate end
    end)
    Theme.Font = {
        Ui     = Enum.Font.Gotham,
        Medium = Enum.Font.GothamMedium,
        Bold   = Enum.Font.GothamBold,
        Mono   = mono,
    }
end

Theme.Motion = {
    Fast   = 0.12,
    Base   = 0.18,
    Style  = Enum.EasingStyle.Quad,
    Dir    = Enum.EasingDirection.Out,
}

UI_TEXT_COLOR = Theme.TextTitle
UI_BG_COLOR = Theme.MainBg
UI_ACCENT = Theme.Accent
UI_ACCENT_2 = Theme.Inset
UI_ACCENT_3 = Theme.PanelBg
PH.Vector3_new = Vector3.new
PH.Vector2_new = Vector2.new
PH.CFrame_new = CFrame.new
PH.Color3_fromRGB = Color3.fromRGB
PH.Color3_fromHSV = Color3.fromHSV
PH.math_floor = math.floor
PH.math_clamp = math.clamp
PH.math_min = math.min
PH.math_max = math.max
PH.math_huge = math.huge
PH.table_insert = table.insert
PH.string_format = string.format
local CFrame_lookAt = CFrame.lookAt or function(pos, lookAt)
    local dir = (lookAt - pos)
    return CFrame.new(pos, pos + dir)
end

local function destroyInstance(inst)
    if inst and inst.Destroy then
        inst:Destroy()
    end
end

local function disconnectConnection(conn)
    if conn and conn.Disconnect then
        conn:Disconnect()
    end
end

if makefolder then
    makefolder("PenguinHub")
    makefolder("PenguinHub/Configs")
    makefolder("PenguinHub/Lists")
end

PH.PinkListFile = "PenguinHub/Lists/PinkList.json"
PH.FemaleListFile = PH.PinkListFile
PH.MaleListFile = "PenguinHub/Lists/MaleList.json"
PH.AdminListFile = "PenguinHub/Lists/AdminList.json"
PH.RedListFile = "PenguinHub/Lists/RedList.json"
PH.HackerListFile = "PenguinHub/Lists/HackerList.json"
PH.FriendListFile = "PenguinHub/Lists/FriendList.json"
PH.DeletedListFile = "PenguinHub/Lists/DeletedFriends.json"
PH.ConfigFile = "PenguinHub/Configs/Default.json"
PH.WaypointFile = "PenguinHub/Lists/Waypoints.json"
PH.AutoExecFile = "PenguinHub/Lists/AutoExec.txt"

PH.Waypoints = {}

PH.FriendCache = {}

local function LoadList(file)
    if isfile and isfile(file) then
        local content = readfile(file)
        if content and #content:gsub("%s", "") > 0 then
            local ok, data = pcall(function() return HttpService:JSONDecode(content) end)
            if ok and data then return data end

            pcall(function()
                writefile(file .. ".bak", content)
            end)
        end
    end
    return {}
end

local function SaveList(file, data)
    if writefile then
        pcall(function() writefile(file, HttpService:JSONEncode(data)) end)
    end
end

PH.HackerPlayers = LoadList(PH.HackerListFile)
PH.AdminPlayers = LoadList(PH.AdminListFile)
PH.FemalePlayers = LoadList(PH.FemaleListFile)
PH.MalePlayers = LoadList(PH.MaleListFile)
PH.CustomFriends = LoadList(PH.FriendListFile)
PH.DeletedFriends = LoadList(PH.DeletedListFile)
PH.TempFriends = {}
PH.RedList = LoadList(PH.RedListFile)

local function SaveAdminList() task.spawn(function() SaveList(PH.AdminListFile, PH.AdminPlayers) end) end
local function SaveHackerList() task.spawn(function() SaveList(PH.HackerListFile, PH.HackerPlayers) end) end
local function SaveFemaleList()
    task.spawn(function()
        SaveList(PH.FemaleListFile, PH.FemalePlayers)

        pcall(function()
            local buffer = {}
            for id, info in pairs(PH.FemalePlayers) do
                PH.table_insert(buffer,
                    PH.string_format("[%s] @%s (%s)\n", tostring(id), tostring(info.Name), tostring(info.DisplayName)))
            end
            local txt = "--- PENGUIN HUB FEMALE LIST ---\n" .. table.concat(buffer)
            writefile("PenguinHub_FemaleList_Readable.txt", txt)
        end)
    end)
end
local function SaveMaleList()
    task.spawn(function()
        SaveList(PH.MaleListFile, PH.MalePlayers)
        pcall(function()
            local buffer = {}
            for id, info in pairs(PH.MalePlayers) do
                PH.table_insert(buffer,
                    PH.string_format("[%s] @%s (%s)\n", tostring(id), tostring(info.Name), tostring(info.DisplayName)))
            end
            local txt = "--- PENGUIN HUB MALE LIST ---\n" .. table.concat(buffer)
            writefile("PenguinHub_MaleList_Readable.txt", txt)
        end)
    end)
end
local function SaveFriendList() task.spawn(function() SaveList(PH.FriendListFile, PH.CustomFriends) end) end
local function SaveDeletedList() task.spawn(function() SaveList(PH.DeletedListFile, PH.DeletedFriends) end) end

PH.NPCs = {}
PH.Sticking_Target = nil
PH.Sticking_Distance = 0
PH.Follow_Target = nil
PH.Spectating_Target = nil
PH.PlayerCardUpdates = setmetatable({}, { __mode = "k" })
local function RefreshAllPlayerCards()
    for p, updateFunc in pairs(PH.PlayerCardUpdates) do
        pcall(updateFunc)
    end
end
PH.ESP_Storage = {}
PH._allPrompts = setmetatable({}, { __mode = "k" })
PH.NPC_Storage = {}
PH.Item_Storage = {}
PH.ClickItem_Storage = {}
PH.Soiled_Storage = {}
PH.Trigger_Storage = {}
PH._espPlayerCache = {}
PH._espRespawnCooldown = {}
PH._itemPromptCache = setmetatable({}, { __mode = "k" })
PH._clickDetCache = setmetatable({}, { __mode = "k" })
PH._triggerCache = setmetatable({}, { __mode = "k" })

PH._distTextCache = setmetatable({}, { __mode = "k" })
PH.StreamerMode_OriginalHumanoidDisplay = setmetatable({}, { __mode = "k" })
PH.NonHumanoidMotion = setmetatable({}, { __mode = "k" })
PH.MovementDefaults = { WalkSpeed = 16, JumpPower = 50, JumpHeight = 7.2, UseJumpPower = true }
PH.ReachOriginalSizes = setmetatable({}, { __mode = "k" })
PH.ReachVisualPart = nil
PH.OriginalPromptHoldDurations = setmetatable({}, { __mode = "k" })

PH.FlyVel = Vector3.zero

PH.UI_Refs = {}
PH.UI_SliderRefs = {}
PH.PlayerConnections = {}

local randomCharset = {}
local randomChars = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"
for i = 1, #randomChars do
    randomCharset[i] = string.sub(randomChars, i, i)
end

local function generateRandomString(length)
    local buf = {}
    for i = 1, length do
        buf[i] = randomCharset[math.random(1, #randomCharset)]
    end
    return table.concat(buf)
end

if getgenv().PenguinHub_SharedTag then
    local prevTag = getgenv().PenguinHub_SharedTag
    if CollectionService then
        for _, obj in ipairs(CollectionService:GetTagged(prevTag)) do
            pcall(function()
                if typeof(obj) == "Instance" then
                    obj:Destroy()
                elseif obj.Remove then
                    obj:Remove()
                end
            end)
        end
    end
end

PH.SHARED_TAG = generateRandomString(16)
getgenv().PenguinHub_SharedTag = PH.SHARED_TAG

PH.ObfName = setmetatable({}, {
    __index = function(t, role)
        local generated = generateRandomString(12)
        t[role] = generated
        return generated
    end,
})

PH.ClearFlyObjects = function(hrp)
    if not hrp then return end
    for _, obj in ipairs(hrp:GetChildren()) do
        if obj:IsA("BodyVelocity") or obj:IsA("BodyGyro") or obj:IsA("Attachment") then
            if CollectionService:HasTag(obj, PH.SHARED_TAG) then
                obj:Destroy()
            end
        end
    end
end

PH.FlyRelease = function(char)
    char = char or LocalPlayer.Character
    if not char then return end
    local hrp = char:FindFirstChild("HumanoidRootPart")
    if hrp then
        if hrp.Anchored then hrp.Anchored = false end
        PH.ClearFlyObjects(hrp)
    end
    local hum = char:FindFirstChildOfClass("Humanoid")
    if hum and hum.PlatformStand then hum.PlatformStand = false end
    PH.FlyVel = Vector3.zero
end
PH.Running = true
PH.AutoClicker_Enabled = false
PH.Fling_Stop = nil
PH._antiFlingLastSafePos = nil
PH._antiFlingLastSafeTime = 0
PH._antiFlingImmune = false

PH.ScreenGui = nil
PH.FOVRing = nil
PH.MinimapFrame = nil
PH.RadarContainer = nil
PH.BlipCache = {}
PH.BlipStrokes = {}
PH.ConcentricRings = {}
PH.CenterIndicator = nil
PH.MinimapCorners = {}

PH.MinimapPinned = false
PH.MinimapDragging = false
PH.MinimapOffset = Vector3.new(0, 0, 0)

PH.MinimapYaw = 0
PH.MinimapPitch = 90
PH.flatLook = Vector3.new(0, 0, -1)
PH.flatRight = Vector3.new(1, 0, 0)
PH.MinimapInputChangedConn = nil
PH.updatePinUI = nil

local function cleanStorageObject(obj)
    if typeof(obj) == "Instance" then
        obj:Destroy()
    else
        if obj.Visible ~= nil then obj.Visible = false end
        if obj.Remove then obj:Remove() end
        if obj.Destroy then obj:Destroy() end
    end
end

local function updateBeaconLabel(data, pos)
    if data.Model and data.Model.Parent then
        local dist = (pos - data.CFrame.Position).Magnitude
        data.DistLabel.Text = PH.string_format("[%d Studs]", PH.math_floor(dist))
    end
end

local function restoreCameraSubject()
    if Camera and LocalPlayer and LocalPlayer.Character then
        local hum = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
        if hum then
            Camera.CameraSubject = hum
        end
    end
end

local function disconnectMinimap()
    if PH.MinimapInputChangedConn then
        PH.MinimapInputChangedConn:Disconnect()
    end
end

local function cleanMinimap()
    PH.MinimapPinned = false
    PH.MinimapDragging = false
    PH.MinimapOffset = Vector3.new(0, 0, 0)
    PH.MinimapYaw = 0
    PH.MinimapPitch = 90
    if PH.MinimapInputChangedConn then
        pcall(disconnectMinimap)
        PH.MinimapInputChangedConn = nil
    end
    PH.updatePinUI = nil

    if PH.MinimapFrame then PH.MinimapFrame:Destroy() end
    PH.MinimapFrame = nil
    PH.RadarContainer = nil
    table.clear(PH.BlipCache)
    table.clear(PH.BlipStrokes)
    table.clear(PH.ConcentricRings)
    PH.CenterIndicator = nil
    table.clear(PH.MinimapCorners)
end

local function Cleanup()

    getgenv().PenguinHubRunning = false
    PH.Running = false

    local names = { "PenguinHub", "UltimateHub" }
    local containers = {
        CoreGui,
        (LogService and LogService.Parent or LocalPlayer:FindFirstChild("PlayerGui")),
        (gethui and gethui())
    }

    for _, container in pairs(containers) do
        if container then
            for _, name in pairs(names) do
                local old = container:FindFirstChild(name)
                if old then pcall(destroyInstance, old) end
            end
        end
    end

    for _, container in pairs(containers) do
        if container then
            pcall(function()
                for _, child in ipairs(container:GetChildren()) do
                    local nm = child.Name
                    if (child:IsA("ScreenGui") and child:FindFirstChild("PenguinHub_UI"))
                        or nm == "PenguinHub_Trigger_Billboard"
                        or nm == "PenguinHub_Trigger_Box" then
                        child:Destroy()
                    end
                end
            end)
        end
    end

    if PH.ScreenGui then pcall(destroyInstance, PH.ScreenGui) end
    if PH.FOVRing then pcall(destroyInstance, PH.FOVRing) end

    pcall(function() RunService:UnbindFromRenderStep("Freecam") end)
    pcall(function()
        local CAS = cloneref(game:GetService("ContextActionService"))
        for _, action in ipairs({
            "FreecamToggle", "FreecamKeyboard", "FreecamMousePan", "FreecamMouseWheel",
            "FreecamGamepadButton", "FreecamGamepadTrigger", "FreecamGamepadThumbstick",
        }) do
            CAS:UnbindAction(action)
        end
    end)

    for _, obj in pairs(CollectionService:GetTagged(PH.SHARED_TAG)) do pcall(destroyInstance, obj) end
    for _, obj in pairs(CollectionService:GetTagged("UltimateHub_Instance")) do pcall(destroyInstance, obj) end

    pcall(function()
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        if hrp then
            for _, obj in ipairs(hrp:GetChildren()) do
                if obj:IsA("AlignPosition") or obj:IsA("AlignOrientation") then
                    obj:Destroy()
                end
            end
        end
    end)

    if getgenv().PenguinHub_Connections then
        for _, conn in ipairs(getgenv().PenguinHub_Connections) do
            if conn and conn.Disconnect then pcall(disconnectConnection, conn) end
        end
        table.clear(getgenv().PenguinHub_Connections)
    end
    if getgenv().PenguinHub_PlayerConnections then
        for _, pConns in pairs(getgenv().PenguinHub_PlayerConnections) do
            for _, conn in pairs(pConns) do
                if conn and conn.Disconnect then pcall(disconnectConnection, conn) end
            end
        end
        table.clear(getgenv().PenguinHub_PlayerConnections)
    end

    local storages = { PH.ESP_Storage, PH.NPC_Storage, PH.Item_Storage, PH.ClickItem_Storage, PH.Soiled_Storage, PH.Trigger_Storage }
    for _, storage in pairs(storages) do
        for _, entry in pairs(storage) do
            if type(entry) == "table" then
                for key, obj in pairs(entry) do

                    if key ~= "Char" and key ~= "Adornee" and key ~= "Part" then
                        pcall(cleanStorageObject, obj)
                    end
                end
            end
        end
    end
    table.clear(PH.ESP_Storage)
    table.clear(PH.NPC_Storage)
    table.clear(PH.Item_Storage)
    table.clear(PH.ClickItem_Storage)
    table.clear(PH.Soiled_Storage)
    table.clear(PH.Trigger_Storage)
    table.clear(PH._espPlayerCache)
    table.clear(PH._itemPromptCache)
    table.clear(PH._clickDetCache)
    table.clear(PH._triggerCache)
    table.clear(PH.NPCs)

    if PH.FOVRing then pcall(destroyInstance, PH.FOVRing) end

    pcall(function()
        if ClearWaypointBeacons then ClearWaypointBeacons() end
    end)

    pcall(cleanMinimap)

    PH.Spectating_Target = nil
    pcall(restoreCameraSubject)

    for sound, originalVol in pairs(AudioState.OriginalSoundVolumes) do
        pcall(function()
            if sound and sound.Parent then
                sound.Volume = originalVol
            end
        end)
    end
    for sound, conn in pairs(AudioState.SoundConnections) do
        pcall(function() conn:Disconnect() end)
    end
    table.clear(AudioState.OriginalSoundVolumes)
    table.clear(AudioState.SoundConnections)

    if AudioState.ActiveWiretapWires then
        for _, wire in pairs(AudioState.ActiveWiretapWires) do
            pcall(function() wire:Destroy() end)
        end
        table.clear(AudioState.ActiveWiretapWires)
    end
    if AudioState.WiretappedHeadsCache then
        for player, cache in pairs(AudioState.WiretappedHeadsCache) do
            pcall(function()
                if cache.neck and cache.neck.Parent then
                    cache.neck.Enabled = true
                end
                if cache.originalTransparencies then
                    for inst, originalVal in pairs(cache.originalTransparencies) do
                        pcall(function()
                            if inst and inst.Parent then
                                inst.Transparency = originalVal
                            end
                        end)
                    end
                end
            end)
        end
        table.clear(AudioState.WiretappedHeadsCache)
    end
    if AudioState.WiretappedPlayers then
        table.clear(AudioState.WiretappedPlayers)
    end
end
Cleanup()
PH.Running = true
getgenv().PenguinHubRunning = true

;(function()

local RunService_S = cloneref(game:GetService("RunService"))
local UserInputService_S = cloneref(game:GetService("UserInputService"))
local ContextActionService_S = cloneref(game:GetService("ContextActionService"))
local Workspace_S = cloneref(game:GetService("Workspace"))

local CONFIG = {
    Speed = 64,
    MinSpeed = 8,
    MaxSpeed = 300,
    SprintMultiplier = 3,
    Sensitivity = 0.004,
}

local ACTION_INPUT = "PenguinHub_FreecamInput"
local ACTION_TOGGLE = "PenguinHub_FreecamToggle"
local RENDER_STEP = "PenguinHub_FreecamCamera"

local Freecam = { Active = false, Position = Vector3.zero, Yaw = 0, Pitch = 0, Keys = {} }
local camera, previousType, previousSubject
local previousMouseIcon, lastMouse
local lastCFrame, lastFocus
local portConnections = {}

local function watch(signal, callback)
    portConnections[#portConnections + 1] = signal:Connect(callback)
end

local function disconnectAll()
    for _, connection in ipairs(portConnections) do connection:Disconnect() end
    table.clear(portConnections)
end

local function freshCamera()
    local current = Workspace_S.CurrentCamera
    if not current then return nil end
    if camera ~= current then
        previousType = current.CameraType
        previousSubject = current.CameraSubject
        camera = current
    end
    return current
end

local function speedMultiplier()
    local raw = getgenv and getgenv().PenguinHub_FreecamSpeed
    if raw == nil then raw = _G.PenguinHub_FreecamSpeed end
    raw = tonumber(raw) or 1

    if raw < 0.1 then raw = 0.1 end
    if raw > 5 then raw = 5 end
    return raw
end

local FREECAM_SPEED_MIN, FREECAM_SPEED_MAX = 0.1, 5

local function setFreecamSpeed(value)
    value = tonumber(value) or FREECAM_SPEED_MIN
    value = math.clamp(value, FREECAM_SPEED_MIN, FREECAM_SPEED_MAX)

    value = math.floor(value * 10 + 0.5) / 10
    local g = (getgenv and getgenv()) or _G
    if g then g.PenguinHub_FreecamSpeed = value end
    _G.PenguinHub_FreecamSpeed = value

    pcall(function()
        local genv = getgenv and getgenv()
        local refs = genv and genv.PenguinHub_SliderRefs

        if refs and refs.Freecam_Speed then refs.Freecam_Speed(math.floor(value * 10 + 0.5), false) end
    end)
    pcall(function()
        local genv = getgenv and getgenv()
        if genv and genv.PenguinHub_UpdateStatusList then genv.PenguinHub_UpdateStatusList() end
    end)
    return value
end

local function updatePose(dt)
    local keys = Freecam.Keys
    local x = (keys.D and 1 or 0) - (keys.A and 1 or 0)
    local y = (keys.E and 1 or 0) - (keys.Q and 1 or 0)
    local z = (keys.S and 1 or 0) - (keys.W and 1 or 0)
    local movement = Vector3.new(x, y, z)
    if movement.Magnitude > 1 then movement = movement.Unit end

    local rotation = CFrame.fromOrientation(Freecam.Pitch, Freecam.Yaw, 0)
    local sprint = keys.LeftShift and CONFIG.SprintMultiplier or 1
    Freecam.Position += rotation:VectorToWorldSpace(movement) * CONFIG.Speed * speedMultiplier() * sprint * dt
    lastCFrame = CFrame.new(Freecam.Position) * rotation
    lastFocus = lastCFrame * CFrame.new(0, 0, -12)
end

local function updateCamera(dt)
    if not Freecam.Active then return end
    local current = freshCamera()
    if not current then return end
    if current.CameraType ~= Enum.CameraType.Scriptable then
        current.CameraType = Enum.CameraType.Scriptable
    end
    updatePose(dt)
    current.CFrame = lastCFrame
    current.Focus = lastFocus
end
local markerFolder, markerConnection

local function startMarker()
    local folder = Instance.new("Folder")
    folder.Name = "PenguinHub_FreecamMarker"
    local tint = Color3.fromRGB(123, 245, 161)

    local highlight = Instance.new("Highlight")
    highlight.FillColor = tint
    highlight.OutlineColor = tint
    highlight.FillTransparency = 0.75
    highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
    highlight.Parent = folder

    local billboard = Instance.new("BillboardGui")
    billboard.Size = UDim2.fromOffset(56, 24)
    billboard.StudsOffsetWorldSpace = Vector3.new(0, 2.5, 0)
    billboard.AlwaysOnTop = true
    billboard.LightInfluence = 0
    billboard.Parent = folder

    local text = Instance.new("TextLabel")
    text.Size = UDim2.fromScale(1, 1)
    text.BackgroundTransparency = 1
    text.Text = "YOU"
    text.TextColor3 = tint
    text.TextStrokeTransparency = 0.25
    text.TextSize = 14
    text.Font = Enum.Font.GothamBold
    text.Parent = billboard

    local function attach(character)
        local head = character and character:FindFirstChild("Head")
        local root = character and character:FindFirstChild("HumanoidRootPart")
        local target = head or root
        highlight.Adornee = target and character or nil
        highlight.Enabled = target ~= nil
        billboard.Adornee = target
        billboard.Enabled = target ~= nil
    end
    attach(LocalPlayer.Character)

    markerConnection = LocalPlayer.CharacterAdded:Connect(function(character)
        task.wait(0.2)
        if folder.Parent then attach(character) end
    end)
    folder.Parent = Workspace_S
    markerFolder = folder
end

local function stopMarker()
    if markerConnection then markerConnection:Disconnect(); markerConnection = nil end
    if markerFolder then markerFolder:Destroy() end
    markerFolder = nil
end

local function endDrag()
    if previousMouseIcon ~= nil then
        UserInputService_S.MouseIconEnabled = previousMouseIcon
        previousMouseIcon = nil
    end

    if UserInputService_S.MouseBehavior == Enum.MouseBehavior.LockCenter then
        UserInputService_S.MouseBehavior = Enum.MouseBehavior.Default
    end
end

local function sinkInput(_, inputState, input)
    if not Freecam.Active then return Enum.ContextActionResult.Pass end
    if UserInputService_S:GetFocusedTextBox() then return Enum.ContextActionResult.Pass end
    if input then
        local key = input.KeyCode
        if inputState == Enum.UserInputState.Begin then
            if key == Enum.KeyCode.Space then
                Freecam.Exit()
            else
                Freecam.Keys[key.Name] = true
            end
        elseif inputState == Enum.UserInputState.End or inputState == Enum.UserInputState.Cancel then
            Freecam.Keys[key.Name] = nil
        end
    end
    return Enum.ContextActionResult.Sink
end

local function syncFlags()
    pcall(function()
        local g = (getgenv and getgenv()) or _G
        if g then g.PenguinHub_FreecamEnabled = Freecam.Active end
        _G.PenguinHub_FreecamEnabled = Freecam.Active
    end)
    pcall(function()
        local g = getgenv and getgenv()
        if g and g.PenguinHub_SetFreecamEnabled then g.PenguinHub_SetFreecamEnabled(Freecam.Active) end
    end)

    pcall(function()
        local g = getgenv and getgenv()
        if g and g.PenguinHub_UpdateStatusList then g.PenguinHub_UpdateStatusList() end
    end)
end

function Freecam.Exit()
    if not Freecam.Active then return end
    Freecam.Active = false
    table.clear(Freecam.Keys)
    endDrag()
    pcall(ContextActionService_S.UnbindAction, ContextActionService_S, ACTION_INPUT)
    pcall(RunService_S.UnbindFromRenderStep, RunService_S, RENDER_STEP)
    stopMarker()

    local current = Workspace_S.CurrentCamera
    if current then
        if previousType and current.CameraType == Enum.CameraType.Scriptable then
            current.CameraType = previousType
        end
        local character = LocalPlayer.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        current.CameraSubject = humanoid or previousSubject
    end
    previousType, previousSubject = nil, nil
    camera, lastCFrame, lastFocus = nil, nil, nil
    syncFlags()
end

function Freecam.Start()
    if Freecam.Active then return end
    local current = Workspace_S.CurrentCamera
    if not current then return end
    camera, previousType, previousSubject = current, current.CameraType, current.CameraSubject
    lastCFrame, lastFocus = current.CFrame, current.Focus

    Freecam.Pitch, Freecam.Yaw = lastCFrame:ToOrientation()
    Freecam.Position = lastCFrame.Position
    Freecam.Active = true

    pcall(function() RunService_S:UnbindFromRenderStep(RENDER_STEP) end)
    RunService_S:BindToRenderStep(RENDER_STEP, Enum.RenderPriority.Last.Value, updateCamera)

    ContextActionService_S:BindActionAtPriority(ACTION_INPUT, sinkInput, false, 3000,
        Enum.KeyCode.W, Enum.KeyCode.A, Enum.KeyCode.S, Enum.KeyCode.D,
        Enum.KeyCode.E, Enum.KeyCode.Q, Enum.KeyCode.LeftShift, Enum.KeyCode.Space)

    startMarker()
    updateCamera(0)
    syncFlags()
end

function Freecam.Toggle()
    if Freecam.Active then Freecam.Exit() else Freecam.Start() end
end

PH.FreecamStart = function()
    Freecam.Start()
    local g = getgenv and getgenv()
    if g and g.PenguinHub_UpdateStatusList then pcall(g.PenguinHub_UpdateStatusList) end
end

PH.FreecamStop = function()
    Freecam.Exit()
    local g = getgenv and getgenv()
    if g and g.PenguinHub_UpdateStatusList then pcall(g.PenguinHub_UpdateStatusList) end
end

watch(UserInputService_S.InputBegan, function(input, processed)
    if not Freecam.Active then return end
    if processed or UserInputService_S:GetFocusedTextBox() then return end
    if input.UserInputType == Enum.UserInputType.MouseButton2 and previousMouseIcon == nil then
        lastMouse = input.Position
        previousMouseIcon = UserInputService_S.MouseIconEnabled
        UserInputService_S.MouseIconEnabled = false

        UserInputService_S.MouseBehavior = Enum.MouseBehavior.LockCenter
    end
end)

watch(UserInputService_S.InputEnded, function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton2 then endDrag() end
end)

watch(UserInputService_S.WindowFocusReleased, function()
    endDrag()
    table.clear(Freecam.Keys)
end)

watch(UserInputService_S.InputChanged, function(input)
    if not Freecam.Active or UserInputService_S:GetFocusedTextBox() then return end
    if previousMouseIcon ~= nil and input.UserInputType == Enum.UserInputType.MouseMovement then

        local delta
        if UserInputService_S.MouseBehavior == Enum.MouseBehavior.LockCenter then
            delta = input.Delta
        else
            delta = input.Position - lastMouse
            lastMouse = input.Position
        end
        Freecam.Yaw -= delta.X * CONFIG.Sensitivity
        Freecam.Pitch = math.clamp(Freecam.Pitch - delta.Y * CONFIG.Sensitivity, math.rad(-89), math.rad(89))
    elseif input.UserInputType == Enum.UserInputType.MouseWheel then

        setFreecamSpeed(speedMultiplier() + input.Position.Z * 0.1)
    end
end)

ContextActionService_S:BindActionAtPriority(ACTION_TOGGLE, function(_, state)
    if state ~= Enum.UserInputState.Begin then return Enum.ContextActionResult.Pass end
    if UserInputService_S:GetFocusedTextBox() then return Enum.ContextActionResult.Pass end
    Freecam.Toggle()
    return Enum.ContextActionResult.Sink
end, false, Enum.ContextActionPriority.High.Value, Enum.KeyCode.P)

PH.FreecamShutdown = function()

    if Freecam.Active then Freecam.Exit() end
    endDrag()
    table.clear(Freecam.Keys)
    pcall(ContextActionService_S.UnbindAction, ContextActionService_S, ACTION_INPUT)
    pcall(ContextActionService_S.UnbindAction, ContextActionService_S, ACTION_TOGGLE)
    pcall(RunService_S.UnbindFromRenderStep, RunService_S, RENDER_STEP)
    stopMarker()
    disconnectAll()
    previousType, previousSubject = nil, nil
    camera, lastCFrame, lastFocus = nil, nil, nil
end
end)()

PH.OriginalLighting = {}

local Config = {
    Audio = {
        GameVolume = 100,
    },
    Keybinds = {
        Menu = Enum.KeyCode.Comma,
        ESP = Enum.KeyCode.RightBracket,
        Fly = Enum.KeyCode.PageUp,
        Noclip = Enum.KeyCode.PageDown,

        PlayerAim = Enum.KeyCode.Z,
        NPCAim = Enum.KeyCode.RightShift,

        NPCESP = Enum.KeyCode.LeftBracket,
        ClickESP = Enum.KeyCode.Semicolon,
        ItemESP = Enum.KeyCode.Quote,
        EventTriggerESP = Enum.KeyCode.T,
        FlySpeedUp = Enum.KeyCode.Home,
        FlySpeedDown = Enum.KeyCode.End,
    },
    AimBot = {
        Enabled = false,
        CursorAim = false,
        TargetPart = "Head",
        FOV = 100,
        ShowFOV = false,
        TeamCheck = true,
        Smoothing = 0.15,
        VisibilityCheck = true
    },
    ESP = {
        Enabled = true,
        Transparency = 0.5,
        PlayerVisibility = {},
        ShowBox = true,
        ShowName = true,
        ShowUser = true,
        ShowID = true,
        ShowDist = true,
        TeamCheck = false,
        UseTeamColor = false,
        NoClipCamera = false,
        ShowTracers = false,
        ShowHealth = false,
        MaxDistance = 15000,
        ShowWaypointBeacons = false,
        Colors = {

            Box = Color3.fromRGB(255, 255, 255),
            Tracer = Color3.fromRGB(255, 255, 255),
            Friend = Color3.fromRGB(0, 255, 0),
            Female = Color3.fromRGB(255, 105, 180),
            Male = Color3.fromRGB(80, 170, 255),
            Admin = Color3.fromRGB(255, 0, 0),
            Hacker = Color3.fromRGB(255, 255, 0)
        }
    },
    Movement = {
        Fly_Enabled = false,
        Fly_Speed = 200,
        Noclip_Enabled = false,
        WalkSpeed = nil,
        JumpPower = nil,
        InfJump = false,
        AntiFling = false,
        ClickTP = false,
        TrollBackwalk = false,
        Invisible = false,
        TrollUpsideDown = false,
        Freecam_Enabled = false,
        Freecam_Speed = 1,
        FreecamTeleport_Enabled = false,
        StickFrontStuds = -3,
        Fly_CameraAlign = true,

        CFrameSpeed_Enabled = false,
        CFrameSpeed_Multiplier = 1.3
    },
    World = {
        Brightness = false,
        ClearLighting = false,
        InstaInteract = false,
        InfiniteZoom = false,
        AntiAFK = false,
        StreamerMode = false,
        UnlockCamera = false,
    },
    Sword = {
        Reach = false,
        ReachSize = 50,
        ReachTransparency = 0.6,
        AutoSwing = false
    },
    NPC_ESP = {
        Enabled = false,
        ShowBox = true,
        ShowHealth = true,
        ShowName = true,
        ShowDist = true,
        Transparency = 0.5,
        MaxDistance = 15000,
        DetectNonHumanoidMovement = false,
        DetectNonHumanoidAnimator = false,
        Color = Color3.fromRGB(255, 165, 0),
        Blacklist = {}
    },
    NPC_Aim = {
        Enabled = false,
        CursorAim = false,
        TargetPart = "Head",
        FOV = 100,
        Smoothing = 0.15,
        ShowFOV = false,
        VisibilityCheck = false
    },
    Item_ESP = {
        Enabled = false,
        ShowName = true,
        ShowDist = true,
        Transparency = 0.5,
        MaxDistance = 500,
        Color = Color3.fromRGB(0, 200, 255),
        Blacklist = {}
    },
    ClickItem_ESP = {
        Enabled = false,
        ShowName = true,
        ShowDist = true,
        Transparency = 0.5,
        MaxDistance = 500,
        Color = Color3.fromRGB(255, 255, 0),
        Blacklist = {}
    },
    Soiled_ESP = {
        Enabled = false,
        ShowName = true,
        ShowDist = true,
        Transparency = 0.5,
        MaxDistance = 500,
        MinTransparency = 0.7,
        Color = Color3.fromRGB(255, 0, 255)
    },
    EventTrigger_ESP = {
        Enabled = false,
        ShowName = true,
        ShowDist = true,
        Transparency = 0.5,
        MaxDistance = 500,
        Color = Color3.fromRGB(255, 100, 0),
        Blacklist = {}
    },
    UI = {
        Transparency = 0,
        FpsCap = 60,
        ShowStatusList = true,

        HideTopbarIcons = false
    },
    Chat = {
        Trans_Incoming = false,

        TranslateLang = "English",
        TypePrompt = "",
        TypeLang = "Chinese"
    },
    Server = {

        ProxyHost = ""
    },
    AutoExec = {
        File = PH.AutoExecFile,
        Enabled = {}
    },
    Minimap = {
        Enabled = false,
        RadarStyle = "Circular",
        RotationMode = "Camera",
        Range = 150,
        Size = 150,
        ShowPlayers = true,
        ShowNPCs = true,
        ShowWaypoints = true,
        ShowPlayerAvatars = true,
        ShowPlayerDots = true
    }
}

local function _PH_GetCurrentGameName()
    local name = "Unknown Game"
    for _ = 1, 5 do
        pcall(function()
            name = game:GetService("MarketplaceService"):GetProductInfo(game.PlaceId).Name
        end)
        if name and name ~= "" and name ~= "Unknown Game" then
            break
        end
        task.wait(0.2)
    end
    return name
end

local function _PH_ParseAutoExecText(text)
    local entries = {}
    if type(text) ~= "string" or text == "" then return entries end
    for line in text:gmatch("[^\r\n]+") do
        local trimmed = line:gsub("^%s+", ""):gsub("%s+$", "")
        if trimmed ~= "" and not trimmed:match("^%-%-") then
            local gameName, scriptBody = trimmed:match("^(.-)%s*:%s*\"(.*)\"%s*$")
            if gameName and scriptBody then
                gameName = gameName:gsub("^%s+", ""):gsub("%s+$", "")
                scriptBody = scriptBody:gsub("\\n", "\n")
                PH.table_insert(entries, { Name = gameName, Script = scriptBody })
            end
        end
    end
    return entries
end

local function _PH_LoadAutoExecEntries()
    local fileName = (Config.AutoExec and Config.AutoExec.File) or PH.AutoExecFile
    if not readfile or not isfile or not isfile(fileName) then
        return {}
    end
    local ok, txt = pcall(function() return readfile(fileName) end)
    if not ok then return {} end
    return _PH_ParseAutoExecText(txt)
end

local function _PH_ExecuteAutoExecEntry(entry)
    if type(entry) ~= "table" then return false end
    if type(entry.Script) ~= "string" or entry.Script == "" then return false end
    if not loadstring then
        return false
    end
    local ok, fnOrErr, compileErr = pcall(function() return loadstring(entry.Script) end)
    if not ok or type(fnOrErr) ~= "function" then
        return false
    end
    local ok2, err2 = pcall(fnOrErr)
    if not ok2 then
        return false
    end
    return true
end

local function _PH_RunAutoExecForThisGame()
    if not PH.Running then return end
    if not Config or not Config.AutoExec then return end
    local entries = _PH_LoadAutoExecEntries()
    local currentGame = _PH_GetCurrentGameName()
    local currentNorm = tostring(currentGame):lower():gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
    for _, entry in ipairs(entries) do
        if entry and entry.Name and entry.Script then
            local entryNorm = tostring(entry.Name):lower():gsub("%s+", " "):gsub("^%s+", ""):gsub("%s+$", "")
            if (entryNorm == currentNorm) and (Config.AutoExec.Enabled and Config.AutoExec.Enabled[entry.Name]) then
                _PH_ExecuteAutoExecEntry(entry)
            end
        end
    end
end

do

    local saved = tonumber(Config.Movement.Freecam_Speed) or 1
    if saved < 0.1 then saved = 0.1 end
    if saved > 5 then saved = 5 end
    Config.Movement.Freecam_Speed = saved
    local g = (getgenv and getgenv()) or _G
    g.PenguinHub_FreecamSpeed = saved
    _G.PenguinHub_FreecamSpeed = saved
end

do

    local mult = tonumber(Config.Movement.CFrameSpeed_Multiplier) or 1.3
    if mult < 1 then mult = 1 end
    if mult > 5 then mult = 5 end
    Config.Movement.CFrameSpeed_Multiplier = mult

    local fly = tonumber(Config.Movement.Fly_Speed) or 200
    if fly < 50 then fly = 50 end
    if fly > 5000 then fly = 5000 end
    Config.Movement.Fly_Speed = fly
end

PH.Features = {

    Aim = {
        get = function() return Config.AimBot.Enabled end,
        set = function(v) Config.AimBot.Enabled = v end,
        status = "Aimbot",
    },
    NPCAim = {
        get = function() return Config.NPC_Aim.Enabled end,
        set = function(v) Config.NPC_Aim.Enabled = v end,
        status = "NPC Aimbot",
    },
    Aim_CursorAim = {
        get = function() return Config.AimBot.CursorAim end,
        set = function(v) Config.AimBot.CursorAim = v end,
    },
    NPCAim_CursorAim = {
        get = function() return Config.NPC_Aim.CursorAim end,
        set = function(v) Config.NPC_Aim.CursorAim = v end,
    },

    ESP = {
        get = function() return Config.ESP.Enabled end,
        set = function(v) Config.ESP.Enabled = v end,
        status = "Player ESP",
    },
    NPC_ESP = {
        get = function() return Config.NPC_ESP.Enabled end,
        set = function(v) Config.NPC_ESP.Enabled = v end,
        status = "NPC ESP",
    },
    ItemESP = {
        get = function() return Config.Item_ESP.Enabled end,
        set = function(v) Config.Item_ESP.Enabled = v end,
        status = "Item ESP",
    },
    ClickESP = {
        get = function() return Config.ClickItem_ESP.Enabled end,
        set = function(v) Config.ClickItem_ESP.Enabled = v end,
        status = "Click ESP",
    },
    SoiledESP = {
        get = function() return Config.Soiled_ESP.Enabled end,
        set = function(v) Config.Soiled_ESP.Enabled = v end,
        status = "Soiled ESP",
    },
    EventTriggerESP = {
        get = function() return Config.EventTrigger_ESP.Enabled end,
        set = function(v) Config.EventTrigger_ESP.Enabled = v end,
        status = "Event Trigger ESP",
    },
    ESP_UseTeamColor = {
        get = function() return Config.ESP.UseTeamColor end,
        set = function(v) Config.ESP.UseTeamColor = v end,
    },
    NoClipCamera = {
        get = function() return Config.ESP.NoClipCamera end,
        set = function(v) Config.ESP.NoClipCamera = v end,
    },

    Fly = {
        get = function() return Config.Movement.Fly_Enabled end,
        set = function(v) Config.Movement.Fly_Enabled = v end,
        status = "Fly",
        statusSuffix = function()
            return " [" .. tostring(Config.Movement.Fly_Speed or 50) .. "]"
        end,
    },
    Fly_CameraAlign = {
        get = function() return Config.Movement.Fly_CameraAlign end,
        set = function(v) Config.Movement.Fly_CameraAlign = v end,
    },
    Noclip = {
        get = function() return Config.Movement.Noclip_Enabled end,
        set = function(v) Config.Movement.Noclip_Enabled = v end,
        status = "Noclip",
    },
    Invisible = {
        get = function() return Config.Movement.Invisible end,
        set = function(v) Config.Movement.Invisible = v end,

        statusGet = function()
            return PH.InvisIsOn and PH.InvisIsOn()
        end,
        status = "Invisible",
        selfManaged = true,
    },
    InfJump = {
        get = function() return Config.Movement.InfJump end,
        set = function(v) Config.Movement.InfJump = v end,
        status = "Infinite Jump",
    },
    Freecam = {
        get = function() return Config.Movement.Freecam_Enabled end,
        set = function(v) Config.Movement.Freecam_Enabled = v end,
        status = "Freecam",

        statusGet = function()
            local g = (getgenv and getgenv()) or _G
            if g and g.PenguinHub_FreecamEnabled ~= nil then
                return g.PenguinHub_FreecamEnabled == true
            end
            return Config.Movement.Freecam_Enabled == true
        end,
        statusSuffix = function()

            local g = getgenv and getgenv()
            local eff = tonumber(g and g.PenguinHub_FreecamSpeed)
                or tonumber(Config.Movement.Freecam_Speed)
                or 1
            return " [" .. tostring(math.floor(eff * 10 + 0.5)) .. "]"
        end,
    },

    Brightness = {
        get = function() return Config.World.Brightness end,
        set = function(v) Config.World.Brightness = v end,
        status = "Fullbright",
        selfManaged = true,
    },
    StreamerMode = {
        get = function() return Config.World.StreamerMode end,
        set = function(v) Config.World.StreamerMode = v end,
        status = "Streamer Mode",
    },
    ClearLighting = {
        get = function() return Config.World.ClearLighting end,
        set = function(v) Config.World.ClearLighting = v end,

        statusGet = function()
            return PH.LightingCleared and PH.LightingCleared()
        end,
        status = "Lighting Cleared",
    },
    Interact = {
        get = function() return Config.World.InstaInteract end,
        set = function(v) Config.World.InstaInteract = v end,
        status = "Insta-Interact",
    },
    AntiAFK = {
        get = function() return Config.World.AntiAFK end,
        set = function(v) Config.World.AntiAFK = v end,
        status = "Anti-AFK",
    },
    UnlockCamera = {
        get = function() return Config.World.UnlockCamera end,
        set = function(v) Config.World.UnlockCamera = v end,
    },
    InfiniteZoom = {
        get = function() return Config.World.InfiniteZoom end,
        set = function(v) Config.World.InfiniteZoom = v end,
    },

    Reach = {
        get = function() return Config.Sword.Reach end,
        set = function(v) Config.Sword.Reach = v end,
        status = "Reach",
    },
    AutoSwing = {
        get = function() return Config.Sword.AutoSwing end,
        set = function(v) Config.Sword.AutoSwing = v end,
        status = "Auto Swing",
    },
}

function PH.GetFeatureState(featureName)
    local feature = PH.Features[featureName]
    if feature and feature.get then
        local ok, value = pcall(feature.get)
        if ok then return value and true or false end
        PH.Debug.Record("GetFeatureState:" .. tostring(featureName), value)
    end
    return false
end

local IsPlayerAiming = false
local IsNPCAiming = false
local UpdateStatusList = nil
local UpdatePlayerList = nil
local StatusLabels = {}

local _npcEspAcc = 0
local _soiledEspAcc = 0
local _soiledScanRunning = false

AudioState.GetGameVolumeMultiplier = function()
    local pct = math.clamp(Config.Audio.GameVolume or 100, 0, 100)
    Config.Audio.GameVolume = pct
    return pct / 100
end

local function UpdateSoundVolume(sound)
    if not sound:IsA("Sound") then return end

    if not AudioState.OriginalSoundVolumes[sound] then
        AudioState.OriginalSoundVolumes[sound] = sound.Volume

        local conn = sound:GetPropertyChangedSignal("Volume"):Connect(function()
            if AudioState.isSettingVolume then return end
            local multiplier = AudioState.GetGameVolumeMultiplier()

            if multiplier > 0 then
                AudioState.OriginalSoundVolumes[sound] = sound.Volume / multiplier
            end

            AudioState.isSettingVolume = true
            pcall(function()
                sound.Volume = AudioState.OriginalSoundVolumes[sound] * multiplier
            end)
            AudioState.isSettingVolume = false
        end)

        AudioState.SoundConnections[sound] = conn
    end

    AudioState.isSettingVolume = true
    pcall(function()
        sound.Volume = AudioState.OriginalSoundVolumes[sound] * AudioState.GetGameVolumeMultiplier()
    end)
    AudioState.isSettingVolume = false
end

AudioState.UpdateGameVolume = function()

    local multiplier = AudioState.GetGameVolumeMultiplier()
    for sound, originalVol in pairs(AudioState.OriginalSoundVolumes) do
        if sound and sound.Parent then
            AudioState.isSettingVolume = true
            pcall(function()
                sound.Volume = originalVol * multiplier
            end)
            AudioState.isSettingVolume = false
        else
            AudioState.OriginalSoundVolumes[sound] = nil
            if AudioState.SoundConnections[sound] then
                pcall(function() AudioState.SoundConnections[sound]:Disconnect() end)
                AudioState.SoundConnections[sound] = nil
            end
        end
    end
end

AudioState.SetHeadAndAccessoriesInvisible = function(player, character, head, invisible)
    local cache = AudioState.WiretappedHeadsCache[player]
    if not cache then return end

    if invisible and character and head then
        if not cache.originalTransparencies then
            cache.originalTransparencies = {}
        end

        local targets = { head }
        for _, d in ipairs(head:GetDescendants()) do
            if d:IsA("BasePart") or d:IsA("Decal") then
                table.insert(targets, d)
            end
        end

        for _, child in ipairs(character:GetChildren()) do
            if child:IsA("Accessory") then
                local handle = child:FindFirstChild("Handle")
                if handle and handle:IsA("BasePart") then
                    local isHeadAccessory = false
                    local isLayeredClothing = handle:FindFirstChildOfClass("WrapLayer") ~= nil
                    local att = handle:FindFirstChildOfClass("Attachment")
                    if att then
                        local name = att.Name
                        if name:find("Hat") or name:find("Hair") or name:find("Face") or name:find("Ear") or name:find("Eye") then
                            isHeadAccessory = true
                        end
                    end
                    if not isHeadAccessory and not isLayeredClothing then
                        for _, joint in ipairs(character:GetDescendants()) do
                            if joint:IsA("Weld") or joint:IsA("WeldConstraint") or joint:IsA("Motor6D") then
                                if (joint.Part0 == head and joint.Part1 == handle) or (joint.Part0 == handle and joint.Part1 == head) then
                                    isHeadAccessory = true
                                    break
                                end
                            end
                        end
                    end

                    if isHeadAccessory or isLayeredClothing then
                        table.insert(targets, handle)
                        for _, d in ipairs(handle:GetDescendants()) do
                            if d:IsA("BasePart") or d:IsA("Decal") then
                                table.insert(targets, d)
                            end
                        end
                    end
                end
            end
        end

        for _, inst in ipairs(targets) do
            if not cache.originalTransparencies[inst] then
                cache.originalTransparencies[inst] = inst.Transparency
            end
            inst.Transparency = 1
        end
    else
        if cache.originalTransparencies then
            for inst, originalVal in pairs(cache.originalTransparencies) do
                pcall(function()
                    if inst and inst.Parent then
                        inst.Transparency = originalVal
                    end
                end)
            end
            cache.originalTransparencies = nil
        end
    end
end

AudioState.ProcessWiretapState = function()
    local soundService = game:GetService("SoundService")
    local output = soundService:FindFirstChildOfClass("AudioDeviceOutput")
    if not output then
        for _, d in ipairs(soundService:GetDescendants()) do
            if d:IsA("AudioDeviceOutput") then
                output = d
                break
            end
        end
    end
    if not output and workspace.CurrentCamera then
        output = workspace.CurrentCamera:FindFirstChildOfClass("AudioDeviceOutput")
    end

    local Players = game:GetService("Players")

    if output then
        for _, player in ipairs(Players:GetPlayers()) do
            if player == LocalPlayer then continue end

            if AudioState.WiretappedPlayers[player] then
                local input = player:FindFirstChildOfClass("AudioDeviceInput")
                if input then
                    local activeWire = AudioState.ActiveWiretapWires[player]
                    if not activeWire or not activeWire.Parent or activeWire.SourceInstance ~= input or activeWire.TargetInstance ~= output then
                        if activeWire then
                            pcall(function() activeWire:Destroy() end)
                        end
                        pcall(function()
                            local w = Instance.new("Wire")
                            w.Name = "PenguinEarsWire_" .. player.Name
                            w.SourceInstance = input
                            w.TargetInstance = output
                            w.Parent = output
                            AudioState.ActiveWiretapWires[player] = w
                        end)
                    end
                else
                    if AudioState.ActiveWiretapWires[player] then
                        pcall(function() AudioState.ActiveWiretapWires[player]:Destroy() end)
                        AudioState.ActiveWiretapWires[player] = nil
                    end
                end
            else
                if AudioState.ActiveWiretapWires[player] then
                    pcall(function() AudioState.ActiveWiretapWires[player]:Destroy() end)
                    AudioState.ActiveWiretapWires[player] = nil
                end
            end
        end
    else
        for _, player in ipairs(Players:GetPlayers()) do
            if player == LocalPlayer then continue end

            local isTapped = AudioState.WiretappedPlayers[player]
            local cache = AudioState.WiretappedHeadsCache[player]

            if isTapped and player.Character then
                local head = player.Character:FindFirstChild("Head")
                if head then

                    local neck = nil
                    if cache and cache.head == head and cache.neck and cache.neck.Parent then
                        neck = cache.neck
                    else
                        local torso = player.Character:FindFirstChild("Torso") or
                        player.Character:FindFirstChild("UpperTorso")
                        neck = head:FindFirstChild("Neck") or (torso and torso:FindFirstChild("Neck"))
                        if not neck then
                            for _, d in ipairs(player.Character:GetDescendants()) do
                                if d:IsA("Motor6D") and d.Name == "Neck" then
                                    neck = d
                                    break
                                end
                            end
                        end
                    end

                    if not cache or cache.head ~= head then
                        if cache then
                            pcall(AudioState.SetHeadAndAccessoriesInvisible, player, nil, nil, false)
                        end
                        AudioState.WiretappedHeadsCache[player] = { head = head, neck = neck }
                        cache = AudioState.WiretappedHeadsCache[player]
                    end

                    if neck and neck.Enabled then
                        neck.Enabled = false
                    end
                    pcall(AudioState.SetHeadAndAccessoriesInvisible, player, player.Character, head, true)
                end
            else
                if cache then
                    pcall(function()
                        if cache.neck and cache.neck.Parent then
                            cache.neck.Enabled = true
                        end
                        pcall(AudioState.SetHeadAndAccessoriesInvisible, player, nil, nil, false)
                    end)
                    AudioState.WiretappedHeadsCache[player] = nil
                end
            end
        end
    end

    for player, _ in pairs(AudioState.WiretappedPlayers) do
        if not player or not player.Parent then
            AudioState.WiretappedPlayers[player] = nil
            if AudioState.ActiveWiretapWires[player] then
                pcall(function() AudioState.ActiveWiretapWires[player]:Destroy() end)
                AudioState.ActiveWiretapWires[player] = nil
            end
            local cache = AudioState.WiretappedHeadsCache[player]
            if cache then
                pcall(function()
                    if cache.neck and cache.neck.Parent then
                        cache.neck.Enabled = true
                    end
                    pcall(AudioState.SetHeadAndAccessoriesInvisible, player, nil, nil, false)
                end)
                AudioState.WiretappedHeadsCache[player] = nil
            end
        end
    end
end

AudioState.UpdateWiretaps = AudioState.ProcessWiretapState

PH._espPlayerCache = {}
local function RebuildESPPlayerCache()
    local newCache = {}
    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LocalPlayer then
            local uid = tostring(p.UserId)
            local ia = PH.AdminPlayers[uid]
            local ife = PH.FemalePlayers[uid]
            local ima = PH.MalePlayers[uid]
            local ih = PH.HackerPlayers[uid]
            local icf = PH.CustomFriends[uid]
            local idf = PH.DeletedFriends[uid]
            local itf = PH.TempFriends[uid]
            local isFriend = icf or PH.FriendCache[p] or itf

            local espCol = Config.ESP.Colors.Box
            if ia then
                espCol = Config.ESP.Colors.Admin
            elseif ih then
                espCol = Config.ESP.Colors.Hacker
            elseif idf then
                espCol = Color3.fromRGB(255, 140, 0)
            elseif isFriend then
                espCol = Config.ESP.Colors.Friend
            elseif ife then
                espCol = Config.ESP.Colors.Female
            elseif ima then
                espCol = Config.ESP.Colors.Male
            end

            local namePrefix = (ia and "[RED LIST] " or "") .. (ih and "[HACKER] " or "")
                .. (idf and "[DELETED FRIEND] " or "") .. (itf and "[TEMP FRIEND] " or "")
            local nameText = namePrefix .. (p.DisplayName or p.Name)
            local userText = "@" .. p.Name
            local idText = "ID: " .. uid
            PH.table_insert(newCache, {
                Player = p,
                UID = uid,
                IsAdmin = ia,
                IsFemale = ife,
                IsMale = ima,
                IsHacker = ih,
                IsFriend = isFriend,
                IsDeletedFriend = idf,
                IsTempFriend = itf,
                EspCol = espCol,
                NameText = nameText,
                UserText = userText,
                IDText = idText,
                ForceShow = (ia or ih or idf or isFriend or ife or ima) and true or false
            })
        end
    end
    PH._espPlayerCache = newCache
end

PH._itemPromptCache = setmetatable({}, { __mode = "k" })
PH._clickDetCache = setmetatable({}, { __mode = "k" })
PH._triggerCache = setmetatable({}, { __mode = "k" })

PH._itemPartCache = setmetatable({}, { __mode = "k" })
PH._clickPartCache = setmetatable({}, { __mode = "k" })
PH._cacheScanRunning = false
PH._npcScanRunning = false

PH._cacheScanAgain = false
PH._npcScanAgain = false

local function AddItemPrompt(prompt)
    if not prompt or not prompt:IsA("ProximityPrompt") then return end
    PH._itemPromptCache[prompt] = true
end

local function AddClickDetector(cd)
    if not cd or not cd:IsA("ClickDetector") then return end
    PH._clickDetCache[cd] = true
end

local function AddEventTrigger(tt)
    if not tt or not tt:IsA("TouchTransmitter") then return end
    PH._triggerCache[tt] = true
end

Track(Workspace.DescendantRemoving:Connect(function(desc)
    if not PH.Running then return end
    if PH._itemPromptCache[desc] then
        PH._itemPromptCache[desc] = nil
        PH._itemPartCache[desc] = nil
        local s = PH.Item_Storage[desc]
        if s then
            for k, obj in pairs(s) do
                if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                    pcall(function() obj:Destroy() end)
                end
            end
            PH.Item_Storage[desc] = nil
        end
    elseif PH._clickDetCache[desc] then
        PH._clickDetCache[desc] = nil
        PH._clickPartCache[desc] = nil
        local s = PH.ClickItem_Storage[desc]
        if s then
            for k, obj in pairs(s) do
                if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                    pcall(function() obj:Destroy() end)
                end
            end
            PH.ClickItem_Storage[desc] = nil
        end
    elseif PH._triggerCache[desc] then
        PH._triggerCache[desc] = nil
        local s = PH.Trigger_Storage[desc]
        if s then
            for k, obj in pairs(s) do
                if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                    pcall(function() obj:Destroy() end)
                end
            end
            PH.Trigger_Storage[desc] = nil
        end
    end
end))

local function IsInputMatch(input, bind)
    if not bind then return false end
    if input.KeyCode ~= Enum.KeyCode.Unknown and input.KeyCode == bind then
        return true
    end
    if input.UserInputType == bind then
        return true
    end
    return false
end

local SKIP_KEYS = {
    PlayerVisibility = true,
    Brightness = true,
    Noclip_Enabled = true,
    NoClipCamera = true,
    Blacklist = true,
    WalkSpeed = true,
    JumpPower = true,
    UseJumpPower = true,
    Fly_Enabled = true,
    Freecam_Enabled = true,
    FreecamTeleport_Enabled = true
}
local function SerializeValue(val)
    if typeof(val) == "Color3" then
        return { _type = "Color3", R = math.floor(val.R * 255), G = math.floor(val.G * 255), B = math.floor(val.B * 255) }
    elseif typeof(val) == "EnumItem" then
        local enumType = tostring(val.EnumType)
        return { _type = "Enum", EnumType = enumType, Name = val.Name }
    elseif type(val) == "table" then
        local out = {}
        for k, v in pairs(val) do
            if (type(k) == "string" or type(k) == "number") and not SKIP_KEYS[k] then
                local sVal = SerializeValue(v)
                if sVal ~= nil then
                    out[k] = sVal
                end
            end
        end
        return out
    elseif type(val) == "number" or type(val) == "string" or type(val) == "boolean" then
        return val
    else
        return nil
    end
end

local function DeserializeValue(saved, current)
    if type(saved) == "table" and saved._type == "Color3" then
        return PH.Color3_fromRGB(saved.R or 255, saved.G or 255, saved.B or 255)
    elseif type(saved) == "table" and saved._type == "Enum" then
        local ok, result = pcall(function()
            if saved.EnumType == "KeyCode" or saved.EnumType == "Enum.KeyCode" then
                return Enum.KeyCode[saved.Name]
            elseif saved.EnumType == "UserInputType" or saved.EnumType == "Enum.UserInputType" then
                return Enum.UserInputType[saved.Name]
            end
            return nil
        end)
        if ok and result then return result end
        return current
    elseif type(saved) == "table" and type(current) == "table" then
        local out = {}
        for k, v in pairs(current) do
            if saved[k] ~= nil then
                out[k] = DeserializeValue(saved[k], v)
            else
                out[k] = v
            end
        end
        for k, v in pairs(saved) do
            if out[k] == nil then
                out[k] = DeserializeValue(v, nil)
            end
        end
        return out
    end

    if type(saved) ~= type(current) and current ~= nil then
        return current
    end

    if saved ~= nil then return saved end
    return current
end

function SaveConfig()
    if not writefile then
        return false
    end
    local ok, err = pcall(function()
        local serialized = SerializeValue(Config)
        local json = HttpService:JSONEncode(serialized)
        writefile(PH.ConfigFile, json)
    end)
    return ok
end

function PH.LoadConfig()
    if not readfile or not isfile or not isfile(PH.ConfigFile) then
        return false
    end
    local ok, err = pcall(function()
        local json = readfile(PH.ConfigFile)
        local saved = HttpService:JSONDecode(json)
        if not saved then error("Decoded config is nil") end

        for section, sectionData in pairs(saved) do
            if Config[section] ~= nil and type(sectionData) == "table" then
                Config[section] = DeserializeValue(sectionData, Config[section])
            end
        end
    end)
 if not ok then
        pcall(function()
            local badContent = readfile(PH.ConfigFile)
            writefile(PH.ConfigFile .. ".bak", badContent)
        end)
 end
    return ok
end

local function SaveWaypoints()
    if not writefile then return end
    pcall(function()
        local out = {}
        for placeId, placePoints in pairs(PH.Waypoints) do
            local gameData = {}
            for name, cf in pairs(placePoints) do
                local x, y, z, R00, R01, R02, R10, R11, R12, R20, R21, R22 = cf:GetComponents()
                gameData[name] = { x, y, z, R00, R01, R02, R10, R11, R12, R20, R21, R22 }
            end
            out[tostring(placeId)] = gameData
        end
        writefile(PH.WaypointFile, HttpService:JSONEncode(out))
    end)
end

local function LoadWaypoints()
    if not readfile or not isfile or not isfile(PH.WaypointFile) then return end
    local ok, err = pcall(function()
        local content = readfile(PH.WaypointFile)
        local data = HttpService:JSONDecode(content)
        if data then
            for placeIdStr, gameData in pairs(data) do
                local placeId = tonumber(placeIdStr) or placeIdStr
                PH.Waypoints[placeId] = {}
                for name, comps in pairs(gameData) do
                    PH.Waypoints[placeId][name] = CFrame.new(unpack(comps))
                end
            end
        else
            error("Decoded waypoints is nil")
        end
    end)
    if not ok then
        pcall(function()
            local content = readfile(PH.WaypointFile)
            writefile(PH.WaypointFile .. ".bak", content)
        end)
    end
end
LoadWaypoints()

PH.WaypointBeacons = {}

ClearWaypointBeacons = function()
    for name, data in pairs(PH.WaypointBeacons) do
        pcall(function() data.Model:Destroy() end)
    end
    table.clear(PH.WaypointBeacons)
end

local function UpdateWaypointBeacons()
    ClearWaypointBeacons()
    if not Config.ESP or not Config.ESP.ShowWaypointBeacons then return end
    local currentPlaceWaypoints = PH.Waypoints[game.PlaceId] or {}
    for name, cf in pairs(currentPlaceWaypoints) do
        pcall(function()
            local beaconModel = Instance.new("Model")
            beaconModel.Name = PH.ObfName.Beacon
            CollectionService:AddTag(beaconModel, PH.SHARED_TAG)

            local base = Instance.new("Part")
            base.Name = "Base"
            base.Size = Vector3.new(3, 0.2, 3)
            base.CFrame = cf * CFrame.new(0, -3, 0)
            base.Anchored = true
            base.CanCollide = false
            base.Color = Color3.fromRGB(140, 0, 255)
            base.Material = Enum.Material.Neon
            base.Transparency = 0.3
            base.Parent = beaconModel

            local core = Instance.new("Part")
            core.Name = "Core"
            core.Size = Vector3.new(1.0, 2048, 1.0)
            core.CFrame = cf * CFrame.new(0, 1024 - 3, 0)
            core.Anchored = true
            core.CanCollide = false
            core.Transparency = 0.3
            core.Color = Color3.fromRGB(220, 150, 255)
            core.Material = Enum.Material.Neon
            core.Parent = beaconModel

            local core2 = Instance.new("Part")
            core2.Name = "Core2"
            core2.Size = Vector3.new(1.0, 2048, 1.0)
            core2.CFrame = cf * CFrame.new(0, 1024 - 3 + 2048, 0)
            core2.Anchored = true
            core2.CanCollide = false
            core2.Transparency = 0.3
            core2.Color = Color3.fromRGB(220, 150, 255)
            core2.Material = Enum.Material.Neon
            core2.Parent = beaconModel

            local shroud = Instance.new("Part")
            shroud.Name = "Shroud"
            shroud.Size = Vector3.new(3.0, 2048, 3.0)
            shroud.CFrame = core.CFrame
            shroud.Anchored = true
            shroud.CanCollide = false
            shroud.Transparency = 0.85
            shroud.Color = Color3.fromRGB(140, 0, 255)
            shroud.Material = Enum.Material.Neon
            shroud.Parent = beaconModel

            local shroud2 = Instance.new("Part")
            shroud2.Name = "Shroud2"
            shroud2.Size = Vector3.new(3.0, 2048, 3.0)
            shroud2.CFrame = core2.CFrame
            shroud2.Anchored = true
            shroud2.CanCollide = false
            shroud2.Transparency = 0.85
            shroud2.Color = Color3.fromRGB(140, 0, 255)
            shroud2.Material = Enum.Material.Neon
            shroud2.Parent = beaconModel

            local billboard = Instance.new("BillboardGui")
            billboard.Size = UDim2.new(0, 160, 0, 45)
            billboard.AlwaysOnTop = true
            billboard.StudsOffset = Vector3.new(0, 5, 0)
            billboard.Adornee = base
            billboard.Parent = beaconModel

            local nameLabel = Instance.new("TextLabel")
            nameLabel.Size = UDim2.new(1, 0, 0.5, 0)
            nameLabel.BackgroundTransparency = 1
            nameLabel.Text = name
            nameLabel.TextColor3 = Color3.fromRGB(140, 0, 255)
            nameLabel.Font = Enum.Font.GothamBold
            nameLabel.TextSize = 13
            nameLabel.TextStrokeTransparency = 0.5
            nameLabel.Parent = billboard

            local distLabel = Instance.new("TextLabel")
            distLabel.Size = UDim2.new(1, 0, 0.5, 0)
            distLabel.Position = UDim2.new(0, 0, 0.5, 0)
            distLabel.BackgroundTransparency = 1
            distLabel.TextColor3 = Color3.fromRGB(240, 240, 240)
            distLabel.Font = Enum.Font.Gotham
            distLabel.TextSize = 11
            distLabel.TextStrokeTransparency = 0.5
            distLabel.Text = "[0 Studs]"
            distLabel.Parent = billboard

            beaconModel.Parent = Workspace
            PH.WaypointBeacons[name] = {
                Model = beaconModel,
                DistLabel = distLabel,
                CFrame = cf
            }
        end)
    end
end

do
    if readfile and isfile and isfile(PH.ConfigFile) then
        pcall(function()
            PH.LoadConfig()

            Config.Keybinds.Menu = Enum.KeyCode.Comma
            Config.Keybinds.PlayerAim = Enum.KeyCode.Z
            Config.Keybinds.Fly = Enum.KeyCode.PageUp
            Config.Keybinds.Noclip = Enum.KeyCode.PageDown
            pcall(SaveConfig)

            pcall(function() UpdateWaypointBeacons() end)
        end)
    else

        pcall(SaveConfig)
    end
end

task.spawn(function()
    task.wait(2)
    pcall(function()
        _PH_RunAutoExecForThisGame()
    end)
end)

local CLEAR_LIGHTING_PROPS = {
    "Ambient", "OutdoorAmbient", "Brightness", "ClockTime",
    "GlobalShadows", "FogEnd", "FogStart", "FogColor",
    "EnvironmentDiffuseScale", "EnvironmentSpecularScale",
    "ExposureCompensation", "ColorShift_Top", "ColorShift_Bottom",
    "GeographicLatitude",
}

local savedEffects = setmetatable({}, { __mode = "k" })
local lightingProps = nil
local lightingCleared = false
local lightingSweepOn = false

function PH.LightingCleared()
    return lightingCleared
end

local function Neutralise(inst)
    if savedEffects[inst] then return end
    local props = {}
    local ok = pcall(function()
        if inst:IsA("BlurEffect") then
            props.Size = inst.Size
            inst.Size = 0
        elseif inst:IsA("Atmosphere") then
            props.Density = inst.Density
            inst.Density = 0
        elseif inst:IsA("Sky") then
            return
        else
            local readOk, wasEnabled = pcall(function() return inst.Enabled end)
            if readOk and wasEnabled ~= nil then
                props.Enabled = wasEnabled
                inst.Enabled = false
            end
        end
    end)
    if ok and next(props) ~= nil then
        savedEffects[inst] = props
    end
end

function PH.ClearLighting(state)
    if state then
        if lightingCleared then return end

        local props = {}
        for _, key in ipairs(CLEAR_LIGHTING_PROPS) do
            local ok, v = pcall(function() return Lighting[key] end)
            if ok then props[key] = v end
        end

        for _, child in ipairs(Lighting:GetChildren()) do
            Neutralise(child)
        end

        lightingProps = props
        lightingCleared = true

        if not lightingSweepOn then
            lightingSweepOn = true
            task.spawn(function()
                while PH.Running and lightingCleared do
                    task.wait(1)
                    if lightingCleared then
                        for _, child in ipairs(Lighting:GetChildren()) do
                            Neutralise(child)
                        end
                    end
                end
                lightingSweepOn = false
            end)
        end
    else
        if not lightingCleared then return end

        lightingCleared = false

        for inst, props in pairs(savedEffects) do
            if inst and inst.Parent then
                for key, v in pairs(props) do
                    pcall(function() inst[key] = v end)
                end
            end
            savedEffects[inst] = nil
        end
        if lightingProps then
            for key, v in pairs(lightingProps) do
                pcall(function() Lighting[key] = v end)
            end
        end
        lightingProps = nil
    end
end

local _aimRayParams = RaycastParams.new()
_aimRayParams.FilterType = Enum.RaycastFilterType.Exclude

local FindBestAimTarget
do
    local AIM_MAX_VISIBILITY_RAYS = 4
    local slots = {}

    local rayFilter = {}

    FindBestAimTarget = function(candidates, aimConfig, camRef)
        local center
        if aimConfig.CursorAim then
            center = UserInputService:GetMouseLocation()
        else
            center = PH.Vector2_new(camRef.ViewportSize.X / 2, camRef.ViewportSize.Y / 2)
        end

        local fov = aimConfig.FOV
        local cx, cy = center.X, center.Y
        local count = 0
        for _, entry in ipairs(candidates) do
            local targetPart = entry.Part
            if targetPart then
                local screenPos, onScreen = camRef:WorldToViewportPoint(targetPart.Position)
                if onScreen then

                    local dx, dy = screenPos.X - cx, screenPos.Y - cy
                    local mouseDist = math.sqrt(dx * dx + dy * dy)
                    if mouseDist <= fov then
                        count = count + 1
                        local slot = slots[count]
                        if not slot then
                            slot = {}
                            slots[count] = slot
                        end
                        slot.Dist = mouseDist
                        slot.Part = targetPart
                        slot.Character = entry.Character
                        slot.Tried = false
                    end
                end
            end
        end

        if count == 0 then return nil end

        if not aimConfig.VisibilityCheck then
            local best, bestDist = nil, PH.math_huge
            for i = 1, count do
                local slot = slots[i]
                if slot.Dist < bestDist then
                    bestDist = slot.Dist
                    best = slot.Part
                end
            end
            return best
        end

        local camCF = camRef.CFrame
        if not camCF then return nil end
        local camPos = camCF.Position

        rayFilter[1] = LocalPlayer.Character or workspace
        _aimRayParams.FilterDescendantsInstances = rayFilter
        for _ = 1, PH.math_min(AIM_MAX_VISIBILITY_RAYS, count) do
            local bestIdx, bestDist = nil, PH.math_huge
            for i = 1, count do
                local slot = slots[i]
                if not slot.Tried and slot.Dist < bestDist then
                    bestDist = slot.Dist
                    bestIdx = i
                end
            end
            if not bestIdx then break end

            local slot = slots[bestIdx]
            slot.Tried = true

            local dir = slot.Part.Position - camPos
            local len = dir.Magnitude
            if len > 0.01 then

                local ray = workspace:Raycast(camPos, dir.Unit * len, _aimRayParams)
                if (not ray) or (slot.Character and ray.Instance:IsDescendantOf(slot.Character)) then
                    return slot.Part
                end
            end
        end

        return nil
    end
end

local noClipCameraSession = 0

local function GameOwnsCollision(part)
    local ok, massless = pcall(function() return part.Massless end)
    if ok and massless then return true end
    local node = part.Parent
    while node do
        if node:IsA("Model") then
            local okDowned, downed = pcall(function() return node:GetAttribute("Downed") end)
            local okDeed, deed = pcall(function() return node:GetAttribute("IsDoingTheDeed") end)
            if (okDowned and downed) or (okDeed and deed) then return true end
        end
        node = node.Parent
    end
    return false
end
PH.GameOwnsCollision = GameOwnsCollision

local function SetFeatureState(featureName, state)

    local wasOn = PH.GetFeatureState(featureName)

    if not _isUnloading then
        local feature = PH.Features[featureName]
        if feature and feature.set and not feature.selfManaged then
            PH.Debug.Try("SetFeatureState:" .. tostring(featureName), feature.set, state)
        end
    end

    if featureName == "Fly" then
        if not state then
            PH.Debug.Try("FlyRelease", PH.FlyRelease)
        end
    elseif featureName == "Noclip" then
        Config.Movement.Noclip_Enabled = state
        if not state then

            pcall(function()
                local parts = getgenv()._noclipParts
                if parts then
                    for _, entry in ipairs(parts) do
                        local part = entry.Part
                        if part and part.Parent and not GameOwnsCollision(part) then
                            part.CanCollide = entry.CanCollide
                        end
                    end
                end
            end)

            local g = getgenv()
            g._noclipChar = nil
            g._noclipParts = nil
            if g._noclipToolConn then pcall(_Untrack, g._noclipToolConn) end
            g._noclipTool = nil
            g._noclipToolParts = nil
            g._noclipToolConn = nil
        end
    elseif featureName == "Brightness" then
        if state == Config.World.Brightness then return end

        if state and PH.LightingCleared and PH.LightingCleared() then
            SetFeatureState("ClearLighting", false)
        end
        Config.World.Brightness = state
        if state then

            PH.OriginalLighting.Brightness = Lighting.Brightness
            PH.OriginalLighting.ClockTime = Lighting.ClockTime
            PH.OriginalLighting.Ambient = Lighting.Ambient
            PH.OriginalLighting.OutdoorAmbient = Lighting.OutdoorAmbient
            PH.OriginalLighting.FogEnd = Lighting.FogEnd
            PH.OriginalLighting.GlobalShadows = Lighting.GlobalShadows
            pcall(function()
                PH.OriginalLighting.EnvironmentDiffuseScale = Lighting.EnvironmentDiffuseScale
                PH.OriginalLighting.EnvironmentSpecularScale = Lighting.EnvironmentSpecularScale
                PH.OriginalLighting.Technology = Lighting.Technology
            end)

            Lighting.Brightness = 2
            Lighting.ClockTime = 14
            Lighting.FogEnd = 1000000
            Lighting.GlobalShadows = false
            Lighting.Ambient = Color3.fromRGB(178, 178, 178)
            Lighting.OutdoorAmbient = Color3.fromRGB(178, 178, 178)
            pcall(function()
                Lighting.EnvironmentDiffuseScale = 1
                Lighting.EnvironmentSpecularScale = 1
            end)
        else

            if PH.OriginalLighting.Brightness then
                Lighting.Brightness = PH.OriginalLighting.Brightness
                Lighting.ClockTime = PH.OriginalLighting.ClockTime
                Lighting.Ambient = PH.OriginalLighting.Ambient
                Lighting.OutdoorAmbient = PH.OriginalLighting.OutdoorAmbient
                Lighting.FogEnd = PH.OriginalLighting.FogEnd
                Lighting.GlobalShadows = PH.OriginalLighting.GlobalShadows
                pcall(function()
                    Lighting.EnvironmentDiffuseScale = PH.OriginalLighting.EnvironmentDiffuseScale
                    Lighting.EnvironmentSpecularScale = PH.OriginalLighting.EnvironmentSpecularScale
                    Lighting.Technology = PH.OriginalLighting.Technology
                end)
            end
        end
    elseif featureName == "StreamerMode" then
        Config.World.StreamerMode = state
        pcall(function()
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LocalPlayer then
                    local char = p.Character
                    local hum = char and char:FindFirstChildOfClass("Humanoid")
                    if hum then
                        if state then
                            if PH.StreamerMode_OriginalHumanoidDisplay[hum] == nil then
                                PH.StreamerMode_OriginalHumanoidDisplay[hum] = {
                                    DisplayDistanceType = hum.DisplayDistanceType,
                                    NameDisplayDistance = hum.NameDisplayDistance,
                                    HealthDisplayDistance = hum.HealthDisplayDistance,
                                }
                            end
                            hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
                            hum.NameDisplayDistance = 0
                            hum.HealthDisplayDistance = 0
                        else
                            local orig = PH.StreamerMode_OriginalHumanoidDisplay[hum]
                            if orig then
                                hum.DisplayDistanceType = orig.DisplayDistanceType
                                hum.NameDisplayDistance = orig.NameDisplayDistance
                                hum.HealthDisplayDistance = orig.HealthDisplayDistance
                                PH.StreamerMode_OriginalHumanoidDisplay[hum] = nil
                            end
                        end
                    end
                end
            end
        end)
    elseif featureName == "Interact" then
        if not state then
            pcall(function()
                for prompt, original in pairs(PH.OriginalPromptHoldDurations) do
                    if prompt and prompt.Parent and prompt:IsA("ProximityPrompt") then
                        prompt.HoldDuration = original
                    end
                end
            end)
        end
    elseif featureName == "Reach" then
        if not state then
            pcall(function()
                for part, orig in pairs(PH.ReachOriginalSizes) do
                    if part and part.Parent then
                        part.Size = orig.Size
                        part.Transparency = orig.Transparency
                        if not GameOwnsCollision(part) then
                            part.CanCollide = orig.CanCollide
                            part.Massless = orig.Massless
                        end
                    end
                end
                table.clear(PH.ReachOriginalSizes)
                if PH.ReachVisualPart then
                    pcall(function() PH.ReachVisualPart:Destroy() end)
                    PH.ReachVisualPart = nil
                end
            end)
        end
    elseif featureName == "Freecam" then

        if state then
            if PH.FreecamStart then PH.FreecamStart() else StartFreecam() end
        else
            if PH.FreecamStop then PH.FreecamStop() else StopFreecam() end
        end
        pcall(function()
            local g = (getgenv and getgenv()) or _G
            if g then g.PenguinHub_FreecamEnabled = state end
            _G.PenguinHub_FreecamEnabled = state
        end)
    elseif featureName == "NoClipCamera" then
        pcall(function()
            LocalPlayer.DevCameraOcclusionMode = state and Enum.DevCameraOcclusionMode.Invisicam or
                Enum.DevCameraOcclusionMode.Zoom
        end)
        if not state then
            noClipCameraSession = noClipCameraSession + 1
            local mySession = noClipCameraSession
            task.spawn(function()
                pcall(function()
                    for _, p in ipairs(Players:GetPlayers()) do
                        if noClipCameraSession ~= mySession then return end
                        local char = p.Character
                        if char then
                            for _, part in ipairs(char:GetDescendants()) do
                                if part:IsA("BasePart") then
                                    part.LocalTransparencyModifier = 0
                                end
                            end
                        end
                    end

                    local cam = workspace.CurrentCamera
                    local camPos = cam and cam.CFrame and cam.CFrame.Position
                    if camPos then
                        local parts = workspace:GetPartBoundsInRadius(camPos, 250)
                        for i, part in ipairs(parts) do
                            if i % 800 == 0 then
                                task.wait()
                                if noClipCameraSession ~= mySession then return end
                            end
                            pcall(function() part.LocalTransparencyModifier = 0 end)
                        end
                    end
                end)
            end)
        end
    elseif featureName == "InfiniteZoom" then
        pcall(function()
            LocalPlayer.CameraMaxZoomDistance = state and 100000 or 400
        end)
    elseif featureName == "ItemESP" or featureName == "ClickESP" or featureName == "EventTriggerESP" then

        if state and not wasOn and PH.RefreshInteractCaches then
            PH.RefreshInteractCaches()
        end
    elseif featureName == "NPC_ESP" or featureName == "NPCAim" then

        if state and not wasOn and PH.RefreshNPCCache then
            PH.RefreshNPCCache()
        end
    elseif featureName == "SoiledESP" then

        if state and not wasOn then
            _soiledEspAcc = 2.0
        end
    elseif featureName == "ClearLighting" then

        if state then
            if Config.World.Brightness then SetFeatureState("Brightness", false) end
            if PH.ClearLighting then PH.Debug.Try("ClearLighting", PH.ClearLighting, true) end
        else
            if PH.ClearLighting then PH.Debug.Try("RestoreLighting", PH.ClearLighting, false) end
            if Config.World.Brightness then SetFeatureState("Brightness", true) end
        end
    end

    if PH.UI_Refs[featureName] and PH.SetToggleVisual then
        PH.SetToggleVisual(PH.UI_Refs[featureName], state)
    end

    if UpdateStatusList then UpdateStatusList() end
end

local function ToggleFeature(featureName)
    SetFeatureState(featureName, not PH.GetFeatureState(featureName))
end

_isUnloading = false
local function Unload()
    if _isUnloading then return end
    _isUnloading = true
    PH.Running = false

    getgenv().PenguinHubRunning = false
    getgenv().PenguinHub_Active = false
    pcall(Cleanup)

    task.wait()

    if PH.Fling_Stop then pcall(PH.Fling_Stop) end
    PH.AutoClicker_Enabled = false

    PH.Follow_Target = nil
    if PH.FollowTeardown then pcall(PH.FollowTeardown) end

    local features = {
        "ESP", "NPC_ESP", "ItemESP", "ClickESP", "SoiledESP", "EventTriggerESP",
        "Fly", "Noclip", "Brightness", "Interact",
        "Aim", "NPCAim", "StreamerMode", "NoClipCamera",
        "Reach", "AutoSwing", "InfJump", "AntiAFK",
        "Freecam", "ESP_UseTeamColor", "ClearLighting",
        "InfiniteZoom",
    }
    for _, f in ipairs(features) do
        pcall(function() SetFeatureState(f, false) end)
    end

    if PH.FreecamShutdown then
        pcall(PH.FreecamShutdown)
    end

    if PH.ClickTPMarkerCleanup then
        pcall(PH.ClickTPMarkerCleanup)
    end

    if PH.TrollRestore then
        pcall(PH.TrollRestore)
    end

    if PH.InvisShutdown then
        pcall(PH.InvisShutdown)
    end
    pcall(function() if PH.InvisSet then PH.InvisSet(false) end end)

    if PH.AntiAFKRestore then
        pcall(PH.AntiAFKRestore)
    end

    if PH.RosterShutdown then
        pcall(PH.RosterShutdown)
    end

    if PH.ChatLogShutdown then
        pcall(PH.ChatLogShutdown)
    end

    pcall(function() SaveConfig() end)

    if PH.PlayerConnections then
        for p, conns in pairs(PH.PlayerConnections) do
            if type(conns) == "table" then
                for _, conn in pairs(conns) do
                    if conn and conn.Disconnect then pcall(function() conn:Disconnect() end) end
                end
            end
        end
        table.clear(PH.PlayerConnections)
    end

    for _, conn in ipairs(Connections) do
        if conn and conn.Disconnect then pcall(function() conn:Disconnect() end) end
    end
    table.clear(Connections)

    pcall(PH.FlyRelease)

    pcall(function()
        local char = LocalPlayer.Character
        local hum = char and char:FindFirstChildOfClass("Humanoid")
        if hum and hum.PlatformStand then hum.PlatformStand = false end
    end)

    pcall(function()
        noClipCameraSession = noClipCameraSession + 1

        LocalPlayer.DevCameraOcclusionMode = Enum.DevCameraOcclusionMode.Zoom

        for _, p in ipairs(Players:GetPlayers()) do
            local char = p.Character
            if char then
                for _, part in ipairs(char:GetDescendants()) do
                    if part:IsA("BasePart") then
                        pcall(function() part.LocalTransparencyModifier = 0 end)
                    end
                end
            end
        end

        local cam = workspace.CurrentCamera
        local camPos = cam and cam.CFrame and cam.CFrame.Position
        if camPos then
            local parts = workspace:GetPartBoundsInRadius(camPos, 250)
            for _, part in ipairs(parts) do
                pcall(function() part.LocalTransparencyModifier = 0 end)
            end
        end
    end)

    pcall(function()
        local g = getgenv()

        for _, key in ipairs({
            "PenguinHubUnload",
            "PenguinHub_Connections",
            "PenguinHub_PlayerConnections",
            "PenguinHub_FreecamEnabled",
            "PenguinHub_FreecamSpeed",
            "PenguinHub_SetFreecamEnabled",
            "PenguinHub_UpdateStatusList",
            "PenguinHub_Debug_Dump",
            "PenguinHub_Debug_Last",
            "PenguinHub_Perf_Snapshot",
            "PenguinHub_Perf_Reset",
        }) do
            g[key] = nil
        end
        g.PenguinHub_Active = false
        g.PenguinHubRunning = false
        _G.PenguinHub_FreecamSpeed = nil
        _G.PenguinHub_FreecamEnabled = nil
    end)

end

local LogList = nil

local function AddLog(p, status)
    if not LogList then return end
    status = status or "LEFT"
    local isJoin = (status == "JOINED")
    local uIdStr = tostring(p.UserId)
    local pName = p.Name
    local pDisplay = p.DisplayName

    local f = Instance.new("Frame", LogList)
    f.Name = "LogEntry"
    f:SetAttribute("UserId", uIdStr)
    f:SetAttribute("NameText", (pDisplay .. " " .. pName):lower())
    f.Size = UDim2.new(1, -5, 0, 55)
    f.BackgroundColor3 = isJoin and UI_ACCENT_3 or Color3.fromRGB(45, 25, 25)
    Instance.new("UICorner", f).CornerRadius = UDim.new(0, 6)

    local icon = Instance.new("ImageLabel", f)
    icon.Size = UDim2.new(0, 45, 0, 45)
    icon.Position = UDim2.new(0, 5, 0.5, -22)
    icon.BackgroundColor3 = isJoin and UI_ACCENT_2 or Color3.fromRGB(35, 20, 20)
    Instance.new("UICorner", icon).CornerRadius = UDim.new(1, 0)
    task.spawn(function()
        pcall(function()
            icon.Image = Players:GetUserThumbnailAsync(p.UserId, Enum.ThumbnailType.AvatarBust,
                Enum.ThumbnailSize.Size100x100)
        end)
    end)

    local adminTag = ""
    if PH.AdminPlayers[uIdStr] then adminTag = " <font color='rgb(255,0,0)'>[ADMIN]</font>" end
    local femaleTag = ""
    if PH.FemalePlayers[uIdStr] then femaleTag = " <font color='rgb(255,105,180)'>[FEMALE]</font>" end
    local maleTag = ""
    if PH.MalePlayers[uIdStr] then maleTag = " <font color='rgb(80,170,255)'>[MALE]</font>" end
    local hackerTag = ""
    if PH.HackerPlayers[uIdStr] then hackerTag = " <font color='rgb(255,255,0)'>[HACKER]</font>" end
    local deletedTag = ""
    if PH.DeletedFriends[uIdStr] then deletedTag = " <font color='rgb(255,140,0)'>[DELETED FRIEND]</font>" end
    local tempTag = ""
    if PH.TempFriends[uIdStr] then tempTag = " <font color='rgb(0,200,100)'>[TEMP FRIEND]</font>" end

    local txt = Instance.new("TextLabel", f)
    txt.Size = UDim2.new(1, -220, 1, -10)
    txt.Position = UDim2.new(0, 55, 0, 5)
    txt.BackgroundTransparency = 1
    txt.RichText = true

    txt.Text = string.format("<b>%s</b> %s%s%s%s%s%s%s\n@%s | ID: %s",
        pDisplay, status, adminTag, femaleTag, maleTag, hackerTag, deletedTag, tempTag, pName, uIdStr)
    txt.TextColor3 = UI_TEXT_COLOR
    txt.TextXAlignment = Enum.TextXAlignment.Left
    txt.Font = Enum.Font.Gotham
    txt.TextSize = 10

    local btnBox = Instance.new("Frame", f)
    btnBox.Size = UDim2.new(0, 160, 0, 26)
    btnBox.Position = UDim2.new(1, -165, 0.5, -13)
    btnBox.BackgroundTransparency = 1
    local bl = Instance.new("UIListLayout", btnBox)
    bl.FillDirection = Enum.FillDirection.Horizontal
    bl.HorizontalAlignment = Enum.HorizontalAlignment.Right
    bl.Padding = UDim.new(0, 3)

    local function MkBtn(txt, c, cb)
        local b = Instance.new("TextButton", btnBox)
        b.Size = UDim2.new(0, 28, 0, 26)
        b.BackgroundColor3 = c
        b.Text = txt
        b.TextColor3 = UI_TEXT_COLOR
        b.Font = Enum.Font.GothamBold
        b.TextSize = 9
        b.AutoButtonColor = false
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 4)
        b.MouseButton1Click:Connect(cb)
        return b
    end

    MkBtn("N", UI_ACCENT_3, function() if setclipboard then setclipboard(pName) end end)
    MkBtn("ID", UI_ACCENT_3,
        function() if setclipboard then setclipboard("https://www.roblox.com/users/" .. uIdStr .. "/profile") end end)

    local aBtn = MkBtn("A", PH.AdminPlayers[uIdStr] and Color3.fromRGB(255, 0, 0) or UI_ACCENT_3, function() end)
    aBtn.MouseButton1Click:Connect(function()
        if PH.AdminPlayers[uIdStr] then
            PH.AdminPlayers[uIdStr] = nil
            aBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.AdminPlayers[uIdStr] = { Name = pName, DisplayName = pDisplay }
            aBtn.BackgroundColor3 = Color3.fromRGB(255, 0, 0)
        end
        SaveAdminList()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local fBtn = MkBtn("GIRL", PH.FemalePlayers[uIdStr] and Color3.fromRGB(255, 105, 180) or UI_ACCENT_3, function() end)
    fBtn.MouseButton1Click:Connect(function()
        if PH.FemalePlayers[uIdStr] then
            PH.FemalePlayers[uIdStr] = nil
            fBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.FemalePlayers[uIdStr] = { Name = pName, DisplayName = pDisplay }
            fBtn.BackgroundColor3 = Color3.fromRGB(255, 105, 180)
        end
        SaveFemaleList()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local mBtn = MkBtn("BOY", PH.MalePlayers[uIdStr] and Color3.fromRGB(80, 170, 255) or UI_ACCENT_3, function() end)
    mBtn.MouseButton1Click:Connect(function()
        if PH.MalePlayers[uIdStr] then
            PH.MalePlayers[uIdStr] = nil
            mBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.MalePlayers[uIdStr] = { Name = pName, DisplayName = pDisplay }
            mBtn.BackgroundColor3 = Color3.fromRGB(80, 170, 255)
        end
        SaveMaleList()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local hBtn = MkBtn("H", PH.HackerPlayers[uIdStr] and Color3.fromRGB(255, 255, 0) or UI_ACCENT_3, function() end)
    hBtn.MouseButton1Click:Connect(function()
        if PH.HackerPlayers[uIdStr] then
            PH.HackerPlayers[uIdStr] = nil
            hBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.HackerPlayers[uIdStr] = { Name = pName, DisplayName = pDisplay }
            hBtn.BackgroundColor3 = Color3.fromRGB(255, 255, 0)
        end
        SaveHackerList()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local cfBtn = MkBtn("F", PH.CustomFriends[uIdStr] and Color3.fromRGB(0, 200, 100) or UI_ACCENT_3, function() end)
    cfBtn.MouseButton1Click:Connect(function()
        if PH.CustomFriends[uIdStr] then
            PH.CustomFriends[uIdStr] = nil
            cfBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.CustomFriends[uIdStr] = { Name = pName, DisplayName = pDisplay }
            cfBtn.BackgroundColor3 = Color3.fromRGB(0, 200, 100)
        end
        SaveFriendList()
        if UpdatePlayerList then UpdatePlayerList() end
    end)
end

local ChatlogList = nil
local ChatSearchBar = nil
local FilterChatlog = nil

local function AddChatLog(p, text)
    if not ChatlogList then return end

    local uId = 0
    local pName = "Unknown"
    local pDisplay = "Unknown"
    local hasPlayer = typeof(p) == "Instance" and p:IsA("Player")

    if hasPlayer then
        uId = p.UserId
        pName = p.Name
        pDisplay = p.DisplayName
    else
        pName = tostring(p)
        pDisplay = tostring(p)
    end

    local f = Instance.new("Frame", ChatlogList)
    f.Name = "ChatlogEntry"
    f.Size = UDim2.new(1, -5, 0, 0)
    f.AutomaticSize = Enum.AutomaticSize.Y
    f.BackgroundColor3 = Color3.fromRGB(32, 32, 38)
    Instance.new("UICorner", f).CornerRadius = UDim.new(0, 6)
    Instance.new("UIStroke", f).Color = Color3.fromRGB(45, 45, 55)

    local pad = Instance.new("UIPadding", f)
    pad.PaddingTop, pad.PaddingBottom, pad.PaddingLeft, pad.PaddingRight = UDim.new(0, 8), UDim.new(0, 8), UDim.new(0, 8),
        UDim.new(0, 8)

    f:SetAttribute("SenderName", pName:lower())
    f:SetAttribute("SenderDisplay", pDisplay:lower())
    f:SetAttribute("MessageText", text:lower())

    local icon = Instance.new("ImageLabel", f)
    icon.Size = UDim2.new(0, 36, 0, 36)
    icon.Position = UDim2.new(0, 0, 0, 0)
    icon.BackgroundColor3 = UI_ACCENT_2
    Instance.new("UICorner", icon).CornerRadius = UDim.new(1, 0)

    if uId > 0 then
        task.spawn(function()
            pcall(function()
                icon.Image = Players:GetUserThumbnailAsync(uId, Enum.ThumbnailType.AvatarBust,
                    Enum.ThumbnailSize.Size100x100)
            end)
        end)
    end

    local timeStr = os.date("%H:%M:%S")
    local txt = Instance.new("TextLabel", f)
    txt.Size = UDim2.new(1, -46, 0, 36)
    txt.Position = UDim2.new(0, 46, 0, 0)
    txt.AutomaticSize = Enum.AutomaticSize.Y
    txt.BackgroundTransparency = 1
    txt.RichText = true
    txt.Text = string.format("<font color='#888888'>[%s]</font> <b>%s</b> <font color='#aaaaaa'>@%s</font>\n%s", timeStr,
        pDisplay, pName, text)
    txt.TextColor3 = Color3.fromRGB(255, 255, 255)
    txt.TextXAlignment = Enum.TextXAlignment.Left
    txt.Font = Enum.Font.Gotham
    txt.TextSize = 13
    txt.TextWrapped = true

    if FilterChatlog then
        FilterChatlog()
    end
end

local SyncAllLists
do
    local lastRaw = {}

    local targets = {
        { PH.PinkListFile,   function(d) PH.FemalePlayers = d end },
        { PH.MaleListFile,   function(d) PH.MalePlayers = d end },
        { PH.AdminListFile,  function(d) PH.AdminPlayers = d end },
        { PH.HackerListFile, function(d) PH.HackerPlayers = d end },
        { PH.FriendListFile, function(d) PH.CustomFriends = d end },
        { PH.RedListFile,    function(d) PH.RedList = d end },
        { PH.DeletedListFile, function(d) PH.DeletedFriends = d end },
    }

    SyncAllLists = function()
        if not readfile or not isfile then return end
        local t0 = os.clock()
        local changed = false

        for i = 1, #targets do
            local path, apply = targets[i][1], targets[i][2]
            pcall(function()
                if not isfile(path) then return end
                local raw = readfile(path)
                if raw == lastRaw[path] then return end
                local data = HttpService:JSONDecode(raw)
                if data then
                    apply(data)
                    lastRaw[path] = raw
                    changed = true
                end
            end)
        end

        if changed then
            if UpdatePlayerList then UpdatePlayerList() end
            RebuildESPPlayerCache()
        end

        if PH.PerfRecord then PH.PerfRecord("List_Sync", (os.clock() - t0) * 1000) end
    end
end

task.spawn(function()
    while true do
        task.wait(10)
        if not PH.Running then break end
        SyncAllLists()
    end
end)

local function GetBlip(index)
    local blip = PH.BlipCache[index]
    if not blip then
        blip = Instance.new("ImageLabel", PH.RadarContainer)
        blip.Name = "Blip_" .. tostring(index)
        blip.Size = UDim2.new(0, 6, 0, 6)
        blip.BorderSizePixel = 0
        blip.BackgroundTransparency = 0
        blip.ZIndex = 4
        blip.AnchorPoint = Vector2.new(0.5, 0.5)

        local corner = Instance.new("UICorner", blip)
        corner.CornerRadius = UDim.new(0.5, 0)

        local stroke = Instance.new("UIStroke", blip)
        stroke.Color = Color3.fromRGB(0, 0, 0)
        stroke.Thickness = 1
        stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border

        PH.BlipCache[index] = blip
        PH.BlipStrokes[blip] = stroke
    end
    return blip
end

local function UpdateMinimapSettings()
    if not PH.MinimapFrame then return end

    local enabled = Config.Minimap.Enabled
    PH.MinimapFrame.Visible = enabled
    if not enabled then return end

    local size = Config.Minimap.Size or 150
    PH.MinimapFrame.Size = UDim2.new(0, size, 0, size)

    local isCircular = (Config.Minimap.RadarStyle == "Circular")
    local cornerRadius = isCircular and UDim.new(0.5, 0) or UDim.new(0, 8)

    for _, corner in ipairs(PH.MinimapCorners) do
        corner.CornerRadius = cornerRadius
    end

    for _, ringData in ipairs(PH.ConcentricRings) do
        local rc = ringData.Frame:FindFirstChildOfClass("UICorner")
        if rc then
            rc.CornerRadius = isCircular and UDim.new(0.5, 0) or UDim.new(0, 4)
        end
    end
end

local function CreateMinimap()
    if PH.MinimapInputChangedConn then
        pcall(function() PH.MinimapInputChangedConn:Disconnect() end)
        PH.MinimapInputChangedConn = nil
    end
    PH.updatePinUI = nil
    if PH.MinimapFrame then
        pcall(function() PH.MinimapFrame:Destroy() end)
    end
    table.clear(PH.BlipCache)
    table.clear(PH.BlipStrokes)
    table.clear(PH.ConcentricRings)
    table.clear(PH.MinimapCorners)

    PH.MinimapFrame = Instance.new("Frame", PH.ScreenGui)
    PH.MinimapFrame.Name = "PH_Minimap"
    PH.MinimapFrame.Size = UDim2.new(0, Config.Minimap.Size or 150, 0, Config.Minimap.Size or 150)
    PH.MinimapFrame.Position = UDim2.new(1, -(Config.Minimap.Size or 150) - 20, 0, 80)
    PH.MinimapFrame.BackgroundColor3 = Theme.MainBg
    PH.MinimapFrame.BackgroundTransparency = 0.3
    PH.MinimapFrame.BorderSizePixel = 0
    PH.MinimapFrame.Active = true
    PH.MinimapFrame.ZIndex = 8

    local mainCorner = Instance.new("UICorner", PH.MinimapFrame)
    table.insert(PH.MinimapCorners, mainCorner)

    local stroke = Instance.new("UIStroke", PH.MinimapFrame)
    stroke.Color = Theme.AccentDark
    stroke.Thickness = 1.5
    stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border

    PH.RadarContainer = Instance.new("Frame", PH.MinimapFrame)
    PH.RadarContainer.Name = "RadarContainer"
    PH.RadarContainer.Size = UDim2.new(1, 0, 1, 0)
    PH.RadarContainer.BackgroundTransparency = 1
    PH.RadarContainer.ClipsDescendants = true
    PH.RadarContainer.ZIndex = 8

    local containerCorner = Instance.new("UICorner", PH.RadarContainer)
    table.insert(PH.MinimapCorners, containerCorner)

    local ring1 = Instance.new("Frame", PH.RadarContainer)
    ring1.Name = "Ring1"
    ring1.AnchorPoint = Vector2.new(0.5, 0.5)
    ring1.Position = UDim2.new(0.5, 0, 0.5, 0)
    ring1.Size = UDim2.new(0.33, 0, 0.33, 0)
    ring1.BackgroundTransparency = 1
    ring1.ZIndex = 8
    Instance.new("UICorner", ring1)
    local stroke1 = Instance.new("UIStroke", ring1)
    stroke1.Color = Theme.AccentDark
    stroke1.Thickness = 1
    stroke1.Transparency = 0.6
    table.insert(PH.ConcentricRings, { Frame = ring1, Stroke = stroke1 })

    local ring2 = Instance.new("Frame", PH.RadarContainer)
    ring2.Name = "Ring2"
    ring2.AnchorPoint = Vector2.new(0.5, 0.5)
    ring2.Position = UDim2.new(0.5, 0, 0.5, 0)
    ring2.Size = UDim2.new(0.66, 0, 0.66, 0)
    ring2.BackgroundTransparency = 1
    ring2.ZIndex = 8
    Instance.new("UICorner", ring2)
    local stroke2 = Instance.new("UIStroke", ring2)
    stroke2.Color = Theme.AccentDark
    stroke2.Thickness = 1
    stroke2.Transparency = 0.6
    table.insert(PH.ConcentricRings, { Frame = ring2, Stroke = stroke2 })

    local vLine = Instance.new("Frame", PH.RadarContainer)
    vLine.Name = "VerticalLine"
    vLine.AnchorPoint = Vector2.new(0.5, 0.5)
    vLine.Position = UDim2.new(0.5, 0, 0.5, 0)
    vLine.Size = UDim2.new(0, 1, 1, 0)
    vLine.BackgroundColor3 = Theme.AccentDark
    vLine.BackgroundTransparency = 0.6
    vLine.BorderSizePixel = 0
    vLine.ZIndex = 8

    local hLine = Instance.new("Frame", PH.RadarContainer)
    hLine.Name = "HorizontalLine"
    hLine.AnchorPoint = Vector2.new(0.5, 0.5)
    hLine.Position = UDim2.new(0.5, 0, 0.5, 0)
    hLine.Size = UDim2.new(1, 0, 0, 1)
    hLine.BackgroundColor3 = Theme.AccentDark
    hLine.BackgroundTransparency = 0.6
    hLine.BorderSizePixel = 0
    hLine.ZIndex = 8

    PH.CenterIndicator = Instance.new("ImageLabel", PH.RadarContainer)
    PH.CenterIndicator.Name = "CenterIndicator"
    PH.CenterIndicator.AnchorPoint = Vector2.new(0.5, 0.5)
    PH.CenterIndicator.Position = UDim2.new(0.5, 0, 0.5, 0)
    PH.CenterIndicator.Size = UDim2.new(0, 14, 0, 14)
    PH.CenterIndicator.BackgroundTransparency = 1
    PH.CenterIndicator.Image = "rbxassetid://6031097229"
    PH.CenterIndicator.ImageColor3 = Theme.AccentLit
    PH.CenterIndicator.ZIndex = 9

    local PinButton = Instance.new("TextButton", PH.MinimapFrame)
    PinButton.Name = "PinButton"
    PinButton.Size = UDim2.new(0, 22, 0, 22)
    PinButton.Position = UDim2.new(1, -26, 0, 4)
    PinButton.BackgroundColor3 = Theme.ToggleOff
    PinButton.BackgroundTransparency = 0.2
    PinButton.BorderSizePixel = 0
    PinButton.Text = "Pin"
    PinButton.TextSize = 12
    PinButton.ZIndex = 10

    local pinCorner = Instance.new("UICorner", PinButton)
    pinCorner.CornerRadius = UDim.new(0, 4)

    local pinStroke = Instance.new("UIStroke", PinButton)
    pinStroke.Color = Theme.AccentDark
    pinStroke.Thickness = 1

    PH.updatePinUI = function()
        if not PinButton then return end
        if PH.MinimapPinned then
            PinButton.BackgroundColor3 = Theme.Accent
            pinStroke.Color = Theme.AccentLit
        else
            PinButton.BackgroundColor3 = Theme.ToggleOff
            pinStroke.Color = Theme.AccentDark
        end
    end
    PH.updatePinUI()

    PinButton.MouseButton1Click:Connect(function()
        PH.MinimapPinned = not PH.MinimapPinned
        if not PH.MinimapPinned then
            PH.MinimapOffset = Vector3.new(0, 0, 0)
        end
        PH.updatePinUI()
    end)

    PinButton.MouseButton2Click:Connect(function()
        PH.MinimapOffset = Vector3.new(0, 0, 0)
        PH.MinimapYaw = 0
        PH.MinimapPitch = 90
    end)

    local hovering = false
    PH.MinimapFrame.MouseEnter:Connect(function()
        hovering = true
    end)
    PH.MinimapFrame.MouseLeave:Connect(function()
        hovering = false
    end)

    local UserInputService = game:GetService("UserInputService")
    local dragStart, startPos
    local dragStartOffset = Vector3.new(0, 0, 0)

    local draggingRight = false
    local dragStartRight = nil
    local startYaw = 0
    local startPitch = 90

    PH.MinimapFrame.InputBegan:Connect(function(input)
        if (input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch) then
            PH.MinimapDragging = true
            dragStart = input.Position
            startPos = PH.MinimapFrame.Position
            dragStartOffset = PH.MinimapOffset

            local conn
            conn = input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    PH.MinimapDragging = false
                    if conn then conn:Disconnect() end
                end
            end)
        elseif input.UserInputType == Enum.UserInputType.MouseButton2 then
            draggingRight = true
            dragStartRight = input.Position
            startYaw = PH.MinimapYaw
            startPitch = PH.MinimapPitch

            local conn
            conn = input.Changed:Connect(function()
                if input.UserInputState == Enum.UserInputState.End then
                    draggingRight = false
                    if conn then conn:Disconnect() end
                end
            end)
        end
    end)

    PH.MinimapInputChangedConn = UserInputService.InputChanged:Connect(function(input)
        if PH.MinimapDragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
            local delta = input.Position - dragStart
            local isMovingWindow = UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or
                UserInputService:IsKeyDown(Enum.KeyCode.RightShift) or
                UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
            if not isMovingWindow then
                local size = Config.Minimap.Size or 150
                local radarRadius = size / 2
                local maxRange = Config.Minimap.Range or 150
                local pixelsPerStud = radarRadius / maxRange
                if PH.flatRight and PH.flatLook and pixelsPerStud > 0 then
                    PH.MinimapOffset = dragStartOffset + (PH.flatRight * -delta.X + PH.flatLook * delta.Y) / pixelsPerStud
                end
            else
                PH.MinimapFrame.Position = UDim2.new(
                    startPos.X.Scale,
                    startPos.X.Offset + delta.X,
                    startPos.Y.Scale,
                    startPos.Y.Offset + delta.Y
                )
            end
        elseif draggingRight and input.UserInputType == Enum.UserInputType.MouseMovement then
            local delta = input.Position - dragStartRight
            local sensitivity = 0.5
            PH.MinimapYaw = (startYaw - delta.X * sensitivity) % 360
            PH.MinimapPitch = math.clamp(startPitch - delta.Y * sensitivity, 15, 90)
        elseif input.UserInputType == Enum.UserInputType.MouseWheel and hovering then
            local scrollDirection = input.Position.Z
            local currentRange = Config.Minimap.Range or 150
            if scrollDirection > 0 then
                Config.Minimap.Range = math.max(5, currentRange * 0.8)
            else
                Config.Minimap.Range = math.min(3000, currentRange * 1.25)
            end
        end
    end)

    UpdateMinimapSettings()
end

local function UpdateMinimap()
    if not PH.MinimapFrame then return end
    if not Config.Minimap.Enabled then
        if PH.MinimapFrame.Visible then
            PH.MinimapFrame.Visible = false
        end
        return
    end

    if not PH.MinimapFrame.Visible then
        PH.MinimapFrame.Visible = true
    end

    local localChar = LocalPlayer.Character
    local localHrp = localChar and localChar:FindFirstChild("HumanoidRootPart")
    if not localHrp then
        for _, blip in ipairs(PH.BlipCache) do
            blip.Visible = false
        end
        return
    end

    if not PH.MinimapPinned and not PH.MinimapDragging and PH.MinimapOffset.Magnitude > 0 then
        local hum = localChar:FindFirstChildOfClass("Humanoid")
        local vel = localHrp.AssemblyLinearVelocity or localHrp.Velocity
        local speed = vel and vel.Magnitude or 0
        local isMoving = (hum and hum.MoveDirection.Magnitude > 0) or (speed > 5)
        if isMoving then
            PH.MinimapOffset = Vector3.new(0, 0, 0)
        end
    end

    local localPos = localHrp.Position
    local centerPos = localPos + PH.MinimapOffset
    local camera = workspace.CurrentCamera

    local upVector = Vector3.new(0, 0, -1)
    if Config.Minimap.RotationMode == "Camera" and camera then
        local look = camera.CFrame.LookVector
        local flat = Vector3.new(look.X, 0, look.Z)
        if flat.Magnitude > 0 then
            upVector = flat.Unit
        end
    elseif Config.Minimap.RotationMode == "Character" then
        local look = localHrp.CFrame.LookVector
        local flat = Vector3.new(look.X, 0, look.Z)
        if flat.Magnitude > 0 then
            upVector = flat.Unit
        end
    end

    if PH.MinimapYaw ~= 0 then
        local radYaw = math.rad(PH.MinimapYaw)
        local cosY = math.cos(radYaw)
        local sinY = math.sin(radYaw)
        local baseUp = upVector
        upVector = Vector3.new(baseUp.X * cosY - baseUp.Z * sinY, 0, baseUp.X * sinY + baseUp.Z * cosY).Unit
    end

    PH.flatLook = upVector
    PH.flatRight = Vector3.new(-PH.flatLook.Z, 0, PH.flatLook.X)

    local size = Config.Minimap.Size or 150
    local radarRadius = size / 2
    local maxRange = Config.Minimap.Range or 150
    local pixelsPerStud = radarRadius / maxRange
    local isCircular = (Config.Minimap.RadarStyle == "Circular")
    local limit = radarRadius - 4

    local limitSq = limit * limit

    pcall(function()
        local targetRotation = 0
        if Config.Minimap.RotationMode == "Character" then
            targetRotation = 0
        else
            local charLook = localHrp.CFrame.LookVector
            local charFlatLook = Vector3.new(charLook.X, 0, charLook.Z)
            if charFlatLook.Magnitude > 0 then
                charFlatLook = charFlatLook.Unit
                local dotForward = charFlatLook:Dot(PH.flatLook)
                local dotRight = charFlatLook:Dot(PH.flatRight)
                targetRotation = math.deg(math.atan2(dotRight, dotForward))
            end
        end
        if PH.CenterIndicator.Rotation ~= targetRotation then
            PH.CenterIndicator.Rotation = targetRotation
        end

        local ux, uy
        local centerInside = false

        do
            local offset = localPos - centerPos
            local rx = offset:Dot(PH.flatRight)
            local ry = -offset:Dot(PH.flatLook)
            ux = rx * pixelsPerStud
            uy = ry * pixelsPerStud
            if (ux * ux + uy * uy) <= limitSq then
                centerInside = true
            end
        end

        if not centerInside then
            local offset = localPos - centerPos
            local rx = offset:Dot(PH.flatRight)
            local ry = -offset:Dot(PH.flatLook)
            local a = math.atan2(ry, rx)
            if isCircular then
                ux = math.cos(a) * limit
                uy = math.sin(a) * limit
            else
                local maxVal = math.max(math.abs(math.cos(a)), math.abs(math.sin(a)))
                if maxVal > 0 then
                    ux = (math.cos(a) / maxVal) * limit
                    uy = (math.sin(a) / maxVal) * limit
                else
                    ux = 0
                    uy = 0
                end
            end
        end
        local targetPos = UDim2.new(0.5, ux, 0.5, uy)
        if PH.CenterIndicator.Position ~= targetPos then
            PH.CenterIndicator.Position = targetPos
        end
        if not PH.CenterIndicator.Visible then
            PH.CenterIndicator.Visible = true
        end
    end)

    local blipIndex = 0

    local function addBlip(targetPos, color, isPlayer, userId)
        local ux, uy
        local inside = false

        local offset = targetPos - centerPos
        local rx = offset:Dot(PH.flatRight)
        local ry = -offset:Dot(PH.flatLook)

        do
            ux = rx * pixelsPerStud
            uy = ry * pixelsPerStud
            if (ux * ux + uy * uy) <= limitSq then
                inside = true
            end
        end

        if not inside then
            local a = math.atan2(ry, rx)
            if isCircular then
                ux = math.cos(a) * limit
                uy = math.sin(a) * limit
            else
                local maxVal = math.max(math.abs(math.cos(a)), math.abs(math.sin(a)))
                if maxVal > 0 then
                    ux = (math.cos(a) / maxVal) * limit
                    uy = (math.sin(a) / maxVal) * limit
                else
                    ux = 0
                    uy = 0
                end
            end
        end

        blipIndex = blipIndex + 1
        local blip = GetBlip(blipIndex)

        if not blip.Visible then
            blip.Visible = true
        end

        local targetSize
        local targetImage
        local targetColor
        local targetTrans = 0
        local strokeColor
        local strokeThickness

        if isPlayer and userId and Config.Minimap.ShowPlayerAvatars then
            targetSize = UDim2.new(0, 20, 0, 20)
            targetImage = "rbxthumb://type=AvatarHeadShot&id=" .. tostring(userId) .. "&w=100&h=100"
            targetColor = Color3.fromRGB(255, 255, 255)
            strokeColor = color
            strokeThickness = 1.5
        else
            local dotSize = isPlayer and 8 or 6
            targetSize = UDim2.new(0, dotSize, 0, dotSize)
            targetImage = ""
            targetColor = color
            strokeColor = isPlayer and color or Color3.fromRGB(0, 0, 0)
            strokeThickness = 1
        end

        if blip.Size ~= targetSize then blip.Size = targetSize end
        if blip.Image ~= targetImage then blip.Image = targetImage end
        if blip.BackgroundColor3 ~= targetColor then blip.BackgroundColor3 = targetColor end
        if blip.BackgroundTransparency ~= targetTrans then blip.BackgroundTransparency = targetTrans end

        local pos = UDim2.new(0.5, ux, 0.5, uy)
        if blip.Position ~= pos then blip.Position = pos end

        local stroke = PH.BlipStrokes[blip]
        if stroke then
            if stroke.Color ~= strokeColor then stroke.Color = strokeColor end
            if stroke.Thickness ~= strokeThickness then stroke.Thickness = strokeThickness end
        end
    end

    if Config.Minimap.ShowPlayers then
        for _, p in ipairs(Players:GetPlayers()) do
            if p ~= LocalPlayer and p.Character then
                local hrp = p.Character:FindFirstChild("HumanoidRootPart")
                if hrp then
                    local color = (Config.ESP and Config.ESP.Colors and Config.ESP.Colors.Box) or
                        Color3.fromRGB(255, 255, 255)
                    if PH.FriendCache[p] then
                        color = (Config.ESP and Config.ESP.Colors and Config.ESP.Colors.Friend) or
                            Color3.fromRGB(0, 255, 0)
                    elseif Config.ESP.UseTeamColor and p.TeamColor then
                        color = p.TeamColor.Color
                    else
                        color = Color3.fromRGB(255, 50, 50)
                    end
                    if Config.Minimap.ShowPlayerDots then
                        addBlip(hrp.Position, color, true, p.UserId)
                    end
                end
            end
        end
    end

    if Config.Minimap.ShowNPCs and PH.NPCs then
        for _, npc in ipairs(PH.NPCs) do
            if npc.Root and npc.Char and npc.Char.Parent then
                local npcPos = npc.Root.Position
                local dist = (npcPos - centerPos).Magnitude
                if dist <= maxRange then
                    addBlip(npcPos, Config.NPC_ESP.Color or Color3.fromRGB(255, 165, 0))
                end
            end
        end
    end

    if Config.Minimap.ShowWaypoints and PH.Waypoints[game.PlaceId] then
        for name, cf in pairs(PH.Waypoints[game.PlaceId]) do
            addBlip(cf.Position, Color3.fromRGB(160, 32, 240))
        end
    end

    for i = blipIndex + 1, #PH.BlipCache do
        local b = PH.BlipCache[i]
        if b.Visible then
            b.Visible = false
        end
    end
end

local function Tween(obj, info, props)
    if not TweenService then return end
    local duration = 0.15
    if type(info) == "table" and type(info.Duration) == "number" then
        duration = info.Duration
    end
    pcall(function()
        TweenService:Create(obj, TweenInfo.new(duration, Theme.Motion.Style, Theme.Motion.Dir), props):Play()
    end)
end

PH.ScreenGui = Instance.new("ScreenGui")
PH.ScreenGui.Name = PH.SHARED_TAG
PH.ScreenGui.ResetOnSpawn = false
PH.ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
PH.ScreenGui.IgnoreGuiInset = true

if gethui then
    PH.ScreenGui.Parent = gethui()
elseif syn and syn.protect_gui then
    pcall(function() syn.protect_gui(PH.ScreenGui) end)
    PH.ScreenGui.Parent = CoreGui
else
    PH.ScreenGui.Parent = CoreGui
end

pcall(function() CreateMinimap() end)

local MainFrame = Instance.new("Frame", PH.ScreenGui)

MainFrame.Name = "PenguinHub_UI"

MainFrame.Size = UDim2.new(0, 780, 0, 600)
MainFrame.Position = UDim2.new(0.5, -390, 0.5, -300)
MainFrame.BackgroundColor3 = Theme.MainBg
MainFrame.BorderSizePixel = 0
MainFrame.ZIndex = 10
Instance.new("UICorner", MainFrame).CornerRadius = UDim.new(0, Theme.RadiusWin)

local MainStroke = Instance.new("UIStroke", MainFrame)
MainStroke.Color = Theme.Border
MainStroke.Thickness = 1
local Sidebar = Instance.new("Frame", MainFrame)
Sidebar.Name = "Sidebar"
Sidebar.Size = UDim2.new(0, 216, 1, 0)
Sidebar.BackgroundColor3 = Theme.Sidebar
Sidebar.BorderSizePixel = 0
Instance.new("UICorner", Sidebar).CornerRadius = UDim.new(0, Theme.RadiusWin)

local SidebarFix = Instance.new("Frame", Sidebar)
SidebarFix.Size = UDim2.new(0, 20, 1, 0)
SidebarFix.Position = UDim2.new(1, -20, 0, 0)
SidebarFix.BackgroundColor3 = Theme.Sidebar
SidebarFix.BorderSizePixel = 0

local PfpBg = Instance.new("Frame", Sidebar)
PfpBg.Size = UDim2.new(0, 36, 0, 36)
PfpBg.Position = UDim2.new(0, 16, 0, 16)
PfpBg.BackgroundColor3 = Theme.Inset
PfpBg.BorderSizePixel = 0
Instance.new("UICorner", PfpBg).CornerRadius = UDim.new(0, 10)
local pfpRing = Instance.new("UIStroke", PfpBg)
pfpRing.Color = Theme.Border
pfpRing.Thickness = 1

local Pfp = Instance.new("ImageLabel", PfpBg)
Pfp.Size = UDim2.new(1, 0, 1, 0)
Pfp.BackgroundTransparency = 1
Instance.new("UICorner", Pfp).CornerRadius = UDim.new(0, 10)
pcall(function()
    Pfp.Image = Players:GetUserThumbnailAsync(LocalPlayer.UserId, Enum.ThumbnailType.HeadShot,
        Enum.ThumbnailSize.Size420x420)
end)

local PfpDot = Instance.new("Frame", PfpBg)
PfpDot.Size = UDim2.new(0, 8, 0, 8)
PfpDot.Position = UDim2.new(1, -7, 1, -7)
PfpDot.BackgroundColor3 = Theme.Success
PfpDot.BorderSizePixel = 0
Instance.new("UICorner", PfpDot).CornerRadius = UDim.new(1, 0)
local PfpDotRing = Instance.new("UIStroke", PfpDot)
PfpDotRing.Color = Theme.Sidebar
PfpDotRing.Thickness = 2

local NameLbl = Instance.new("TextLabel", Sidebar)
NameLbl.Size = UDim2.new(1, -80, 0, 18)
NameLbl.Position = UDim2.new(0, 62, 0, 16)
NameLbl.BackgroundTransparency = 1
NameLbl.Text = "PenguinHub"
NameLbl.TextColor3 = Theme.TextTitle
NameLbl.Font = Theme.Font.Medium
NameLbl.TextSize = 13
NameLbl.TextXAlignment = Enum.TextXAlignment.Left
NameLbl.TextTruncate = Enum.TextTruncate.AtEnd

PH.ArmedTotal = Instance.new("TextLabel", Sidebar)
PH.ArmedTotal.Size = UDim2.new(1, -80, 0, 14)
PH.ArmedTotal.Position = UDim2.new(0, 62, 0, 35)
PH.ArmedTotal.BackgroundTransparency = 1
PH.ArmedTotal.Text = "0 armed"
PH.ArmedTotal.TextColor3 = Theme.TextMuted
PH.ArmedTotal.Font = Theme.Font.Mono
PH.ArmedTotal.TextSize = Theme.SizeMeta
PH.ArmedTotal.TextXAlignment = Enum.TextXAlignment.Left
PH.ArmedTotal.RichText = true

local SideDiv1 = Instance.new("Frame", Sidebar)
SideDiv1.Size = UDim2.new(1, -32, 0, 1)
SideDiv1.Position = UDim2.new(0, 16, 0, 64)
SideDiv1.BackgroundColor3 = Theme.Divider
SideDiv1.BorderSizePixel = 0

local NavScroll = Instance.new("ScrollingFrame", Sidebar)
NavScroll.Name = "NavScroll"
NavScroll.Size = UDim2.new(1, -24, 1, -134)
NavScroll.Position = UDim2.new(0, 12, 0, 72)
NavScroll.BackgroundTransparency = 1
NavScroll.ScrollBarThickness = 4
NavScroll.ScrollBarImageColor3 = Theme.BorderHi
NavScroll.ScrollBarImageTransparency = 0
NavScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
NavScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
local NavList = Instance.new("UIListLayout", NavScroll)
NavList.Padding = UDim.new(0, 2)

NavList.SortOrder = Enum.SortOrder.LayoutOrder

local SideDiv2 = Instance.new("Frame", Sidebar)
SideDiv2.Size = UDim2.new(1, -32, 0, 1)
SideDiv2.Position = UDim2.new(0, 16, 1, -62)
SideDiv2.BackgroundColor3 = Theme.Divider
SideDiv2.BorderSizePixel = 0

StatsLbl = Instance.new("TextLabel", Sidebar)
StatsLbl.Size = UDim2.new(1, -32, 0, 14)
StatsLbl.Position = UDim2.new(0, 16, 1, -54)
StatsLbl.BackgroundTransparency = 1
StatsLbl.Text = "-- fps   -- ms   -- players"
StatsLbl.TextColor3 = Theme.TextMuted
StatsLbl.Font = Theme.Font.Mono
StatsLbl.TextSize = Theme.SizeMeta
StatsLbl.TextXAlignment = Enum.TextXAlignment.Left
StatsLbl.TextTruncate = Enum.TextTruncate.AtEnd
StatsLbl.RichText = true

local UnloadBtn = Instance.new("TextButton", Sidebar)
UnloadBtn.Size = UDim2.new(1, -32, 0, 22)
UnloadBtn.Position = UDim2.new(0, 16, 1, -36)
UnloadBtn.BackgroundColor3 = Theme.DangerBg
UnloadBtn.BackgroundTransparency = 1
UnloadBtn.Text = "Unload"
UnloadBtn.TextColor3 = Theme.TextMuted
UnloadBtn.Font = Theme.Font.Ui
UnloadBtn.TextSize = Theme.SizeLabel
UnloadBtn.TextXAlignment = Enum.TextXAlignment.Left
UnloadBtn.AutoButtonColor = false
Instance.new("UICorner", UnloadBtn).CornerRadius = UDim.new(0, Theme.RadiusCtl)
local unloadPad = Instance.new("UIPadding", UnloadBtn)
unloadPad.PaddingLeft = UDim.new(0, 8)
UnloadBtn.MouseEnter:Connect(function()
    Tween(UnloadBtn, { Duration = Theme.Motion.Fast }, {
        BackgroundTransparency = 0, TextColor3 = Theme.Danger })
end)
UnloadBtn.MouseLeave:Connect(function()
    Tween(UnloadBtn, { Duration = Theme.Motion.Fast }, {
        BackgroundTransparency = 1, TextColor3 = Theme.TextMuted })
end)
UnloadBtn.MouseButton1Click:Connect(function() pcall(Unload) end)

subsystemDurations = {

    Spectate = 0,
    Beacons = 0,
    Minimap = 0,
    Movement = 0,
    Sticking = 0,
    Aimbot = 0,
    ESP = 0,
    Combat = 0,

    NPC_Scan = 0,
    Item_Scan = 0,
    Soiled_Scan = 0,
    Background = 0,

    Popup_Lists = 0,
    List_Sync = 0,
    Wiretap = 0,
    Startup_Scan = 0,
}

do

    local RENDER_COUNTERS = {
        "Spectate", "Beacons", "Minimap", "Movement",
        "Sticking", "Aimbot", "ESP", "Combat",
    }

    local lastFrame = {}
    local stats = {}
    for name in pairs(subsystemDurations) do
        lastFrame[name] = 0
    end

    PH.PerfLastFrame = lastFrame

    PH.PerfRenderCounters = {}
    for i = 1, #RENDER_COUNTERS do
        PH.PerfRenderCounters[RENDER_COUNTERS[i]] = true
    end

    local function sample(name, ms)
        local s = stats[name]
        if not s then
            s = { Peak = 0, Sum = 0, Count = 0 }
            stats[name] = s
        end
        if ms > s.Peak then s.Peak = ms end
        s.Sum = s.Sum + ms
        s.Count = s.Count + 1
    end

    PH.PerfBeginFrame = function()
        for i = 1, #RENDER_COUNTERS do
            local name = RENDER_COUNTERS[i]
            local v = subsystemDurations[name] or 0
            lastFrame[name] = v
            sample(name, v)
            subsystemDurations[name] = 0
        end
    end

    PH.PerfRecord = function(name, ms)
        subsystemDurations[name] = ms
        lastFrame[name] = ms
        sample(name, ms)
    end

    PH.PerfResetStats = function()
        table.clear(stats)
    end

    PH.PerfSnapshot = function()
        local out = {}
        for name, v in pairs(lastFrame) do
            local s = stats[name]
            out[name] = {
                Last = v,
                Peak = s and s.Peak or 0,
                Avg = (s and s.Count > 0) and (s.Sum / s.Count) or 0,
            }
        end
        return out
    end
end

getgenv().PenguinHub_Perf_Snapshot = PH.PerfSnapshot
getgenv().PenguinHub_Perf_Reset = PH.PerfResetStats

local UpdatePerformanceStats
do
    local fpsHistory = table.create(60, 0)
    local fpsHistoryIndex = 1
    local fpsHistoryCount = 0
    local lastFpsUpdate = 0
    local avgPing = 0
    local avgDt = 0

    UpdatePerformanceStats = function(dt)
        fpsHistory[fpsHistoryIndex] = dt
        fpsHistoryIndex = fpsHistoryIndex % 60 + 1
        if fpsHistoryCount < 60 then
            fpsHistoryCount = fpsHistoryCount + 1
        end

        local now = os.clock()

        if avgDt == 0 then
            avgDt = dt
        else
            avgDt = avgDt * 0.95 + dt * 0.05
        end

        if dt > PH.math_max(0.033, avgDt * 3) then
            lagSpikeTimer = now + 2.0

            local highestName = "Roblox/Engine"
            local highestVal = 2.0

            for name, duration in pairs(PH.PerfLastFrame) do
                if PH.PerfRenderCounters[name] and duration > highestVal then
                    highestVal = duration
                    highestName = name
                end
            end
            lastSpikeSource = highestName
        end

        if now - lastFpsUpdate > 0.25 then
            lastFpsUpdate = now

            local sum = 0
            for i = 1, fpsHistoryCount do
                sum = sum + fpsHistory[i]
            end
            fpsVal = fpsHistoryCount > 0 and math.round(fpsHistoryCount / sum) or 0

            local currentPing = 0
            local success = pcall(function()
                currentPing = Stats.Network.ServerStatsItem["Data Ping"]:GetValue()
            end)
            pingVal = success and math.round(currentPing) or 0

            if avgPing > 0 and pingVal > avgPing + 80 and pingVal > 120 then
                lagSpikeTimer = now + 2.0
                lastSpikeSource = "Network"
            end

            if avgPing == 0 then
                avgPing = pingVal
            else
                avgPing = avgPing * 0.9 + pingVal * 0.1
            end

            local connStatus = "Stable"
            local connColor = Theme.Success

            if pingVal == 0 then
                connStatus = "Offline"
                connColor = Theme.Danger
            elseif now < lagSpikeTimer then
                connStatus = string.format("SPIKE! (%s)", lastSpikeSource ~= "" and lastSpikeSource or "Unknown")
                connColor = Theme.Danger
            elseif pingVal > 250 then
                connStatus = "Unstable"
                connColor = Theme.Danger
            elseif pingVal > 120 then
                connStatus = "Delayed"
                connColor = Theme.AccentLit
            end

            pcall(function()
                StatsLbl.Text = string.format("%d fps   %d ms   <font color=\"rgb(%d,%d,%d)\">%s</font>",
                    fpsVal,
                    pingVal,
                    math.floor(connColor.R * 255),
                    math.floor(connColor.G * 255),
                    math.floor(connColor.B * 255),
                    connStatus
                )
            end)
        end
    end
end

local ContentRoot = Instance.new("Frame", MainFrame)
ContentRoot.Name = "ContentRoot"
ContentRoot.Size = UDim2.new(1, -216, 1, 0)
ContentRoot.Position = UDim2.new(0, 216, 0, 0)
ContentRoot.BackgroundTransparency = 1

local ContentHeader = Instance.new("Frame", ContentRoot)
ContentHeader.Size = UDim2.new(1, 0, 0, 44)
ContentHeader.BackgroundTransparency = 1

local TabTitle = Instance.new("TextLabel", ContentHeader)
TabTitle.Size = UDim2.new(1, -20, 1, 0)
TabTitle.BackgroundTransparency = 1
TabTitle.Text = ""
TabTitle.TextColor3 = Theme.TextTitle
TabTitle.Font = Enum.Font.GothamBold
TabTitle.TextSize = Theme.SizeTitle
TabTitle.TextXAlignment = Enum.TextXAlignment.Left
local _titlePad = Instance.new("UIPadding", TabTitle)
_titlePad.PaddingLeft = UDim.new(0, 20)

local HeaderDiv = Instance.new("Frame", ContentRoot)
HeaderDiv.Size = UDim2.new(1, -40, 0, 1)
HeaderDiv.Position = UDim2.new(0, 20, 0, 44)
HeaderDiv.BackgroundColor3 = Theme.Divider
HeaderDiv.BorderSizePixel = 0

local Content = Instance.new("Frame", ContentRoot)
Content.Size = UDim2.new(1, -40, 1, -56)
Content.Position = UDim2.new(0, 20, 0, 52)
Content.BackgroundTransparency = 1

local dragging, dragStart, startPos
MainFrame.InputBegan:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then
        dragging = true; dragStart = input.Position; startPos = MainFrame.Position
    end
end)
Track(UserInputService.InputChanged:Connect(function(input)
    if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
        local delta = input.Position - dragStart
        MainFrame.Position = UDim2.new(startPos.X.Scale, startPos.X.Offset + delta.X, startPos.Y.Scale,
            startPos.Y.Offset + delta.Y)
    end
end))
Track(UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 then dragging = false end
end))

local Library = {
    Tabs = {},
    ActiveDropdown = nil,
    _navGroup = nil,
}

PH.TabsList = Library.Tabs

PH._activeSliderDrag = nil
Track(UserInputService.InputEnded:Connect(function(input)
    if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
        PH._activeSliderDrag = nil
        local stroke = PH._activeSliderStroke
        if stroke then
            Tween(stroke, nil, { Color = Theme.AccentDark })
            PH._activeSliderStroke = nil
        end
    end
end))
Track(UserInputService.InputChanged:Connect(function(input)
    local drag = PH._activeSliderDrag
    if drag and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
        drag(input)
    end
end))

function PH.SetToggleVisual(btn, state)
    if not btn then return end

    btn:SetAttribute("Armed", state and true or false)
    local track = btn:FindFirstChild("Track")
    local knob = track and track:FindFirstChild("Knob")
    if track and knob then
        Tween(track, { Duration = Theme.Motion.Fast }, {
            BackgroundColor3 = state and Theme.TrackOn or Theme.ToggleOff,
        })
        local stroke = track:FindFirstChildOfClass("UIStroke")
        if stroke then
            Tween(stroke, { Duration = Theme.Motion.Fast }, {
                Color = state and Theme.BorderHi or Theme.Border,
            })
        end
        Tween(knob, { Duration = Theme.Motion.Fast }, {
            BackgroundColor3 = state and Theme.KnobOn or Theme.KnobOff,
            Position = state and UDim2.new(1, -15, 0.5, -6) or UDim2.new(0, 3, 0.5, -6),
        })
        if Library and Library.RefreshArmed and not Library._armedPending then

            Library._armedPending = true
            task.delay(Theme.Motion.Fast + 0.04, function()
                Library._armedPending = false
                Library:RefreshArmed()
            end)
        end
        return
    end

    local indicator = btn:FindFirstChildOfClass("Frame")
    if indicator then
        btn.Text = ""
        btn.BackgroundColor3 = state and Theme.TrackOn or Theme.ToggleOff
        indicator.Position = state and UDim2.new(1, -14, 0.5, -6) or UDim2.new(0, 2, 0.5, -6)
    else
        btn.BackgroundColor3 = state and Theme.TrackOn or Theme.ToggleOff
        btn.Text = state and "on" or "off"
        btn.TextColor3 = state and Theme.KnobOn or Theme.KnobOff
    end
end

function Library:RefreshArmed()
    local total = 0
    for _, t in ipairs(self.Tabs or {}) do
        local armed = 0
        for _, item in ipairs(t.Switches or {}) do
            if item:GetAttribute("Armed") then armed = armed + 1 end
        end
        t.Armed = armed
        total = total + armed
        if t.Count then
            t.Count.Text = armed > 0 and tostring(armed) or ""

            t.Count.TextColor3 = (t.Page and t.Page.Visible) and Theme.AccentLit or Theme.TextMuted
        end
    end
    if PH.ArmedTotal then

        local hex = string.format("#%02X%02X%02X",
            math.floor(Theme.Accent.R * 255 + 0.5),
            math.floor(Theme.Accent.G * 255 + 0.5),
            math.floor(Theme.Accent.B * 255 + 0.5))
        PH.ArmedTotal.Text = string.format('<font color="%s">%d</font> armed', hex, total)
    end
end

function Library:SelectTab(target)
    if Library.ActiveDropdown then Library.ActiveDropdown.Close() end
    for _, t in ipairs(Library.Tabs) do
        local active = (t == target)
        t.Page.Visible = active
        if t.Indicator then t.Indicator.Visible = active end
        Tween(t.Btn, { Duration = Theme.Motion.Fast }, {
            BackgroundColor3 = active and Theme.RowHover or Theme.Sidebar,
            TextColor3 = active and Theme.TextTitle or Theme.TextDesc,
        })
    end
    if Library.RefreshArmed then Library:RefreshArmed() end
    TabTitle.Text = target.Name
    task.spawn(function()
        task.wait(0.01)
        pcall(function() target.Page.CanvasPosition = Vector2.new(0, 1) end)
        task.wait(0.01)
        pcall(function() target.Page.CanvasPosition = Vector2.new(0, 0) end)
    end)
end

function Library:CreateTab(name)
    Library._navOrder = (Library._navOrder or 0) + 1

    local TabBtn = Instance.new("TextButton", NavScroll)
    TabBtn.Size = UDim2.new(1, 0, 0, Theme.NavRow)
    TabBtn.LayoutOrder = Library._navOrder
    TabBtn.BackgroundColor3 = Theme.Sidebar
    TabBtn.Text = name
    TabBtn.TextColor3 = Theme.TextDesc
    TabBtn.Font = Theme.Font.Ui
    TabBtn.TextSize = Theme.SizeBody
    TabBtn.TextXAlignment = Enum.TextXAlignment.Left
    TabBtn.TextTruncate = Enum.TextTruncate.AtEnd
    TabBtn.AutoButtonColor = false
    Instance.new("UICorner", TabBtn).CornerRadius = UDim.new(0, Theme.RadiusCtl)
    local TabPad = Instance.new("UIPadding", TabBtn)
    TabPad.PaddingLeft = UDim.new(0, 12)

    TabPad.PaddingRight = UDim.new(0, 40)

    local TabCount = Instance.new("TextLabel", TabBtn)
    TabCount.Name = "ArmedCount"
    TabCount.Size = UDim2.new(0, 26, 1, 0)
    TabCount.Position = UDim2.new(1, 6, 0, 0)
    TabCount.BackgroundTransparency = 1
    TabCount.Text = ""
    TabCount.TextColor3 = Theme.AccentLit
    TabCount.Font = Theme.Font.Mono
    TabCount.TextSize = Theme.SizeMeta
    TabCount.TextXAlignment = Enum.TextXAlignment.Right
    TabCount.ZIndex = 2

    local TabMark = Instance.new("Frame", TabBtn)
    TabMark.Name = "ActiveMark"
    TabMark.Size = UDim2.new(0, 3, 0, 14)
    TabMark.Position = UDim2.new(0, -12, 0.5, -7)
    TabMark.BackgroundColor3 = Theme.AccentLit
    TabMark.BorderSizePixel = 0
    TabMark.Visible = false
    Instance.new("UICorner", TabMark).CornerRadius = UDim.new(1, 0)

    local Page = Instance.new("ScrollingFrame", Content)
    Page.Size = UDim2.new(1, 0, 1, 0)
    Page.BackgroundTransparency = 1
    Page.ScrollBarThickness = 4
    Page.ScrollBarImageColor3 = Theme.Border
    Page.ScrollingDirection = Enum.ScrollingDirection.Y
    Page.CanvasSize = UDim2.new(0, 0, 0, 0)
    Page.AutomaticCanvasSize = Enum.AutomaticSize.Y
    Page.Visible = false

    local Column = Instance.new("Frame", Page)
    Column.Name = "Column"
    Column.Size = UDim2.new(1, -8, 0, 0)
    Column.Position = UDim2.new(0, 4, 0, 0)
    Column.AutomaticSize = Enum.AutomaticSize.Y
    Column.BackgroundTransparency = 1
    local ColumnList = Instance.new("UIListLayout", Column)
    ColumnList.Padding = UDim.new(0, 8)
    ColumnList.SortOrder = Enum.SortOrder.LayoutOrder
    local ColumnPad = Instance.new("UIPadding", Column)
    ColumnPad.PaddingTop = UDim.new(0, 2)
    ColumnPad.PaddingBottom = UDim.new(0, 8)

    local tabData = { Btn = TabBtn, Page = Page, Name = name, Indicator = TabMark,
                      Count = TabCount, Switches = {}, Armed = 0 }
    table.insert(Library.Tabs, tabData)
    Library._TabByPage = Library._TabByPage or {}
    Library._TabByPage[Page] = tabData

    TabBtn.MouseEnter:Connect(function()
        if not tabData.Page.Visible then
            Tween(TabBtn, { Duration = Theme.Motion.Fast }, { BackgroundColor3 = Theme.RowHover })
        end
    end)
    TabBtn.MouseLeave:Connect(function()
        if not tabData.Page.Visible then
            Tween(TabBtn, { Duration = Theme.Motion.Fast }, { BackgroundColor3 = Theme.Sidebar })
        end
    end)
    TabBtn.MouseButton1Click:Connect(function()
        Library:SelectTab(tabData)
    end)

    if #Library.Tabs == 1 then
        task.spawn(function() Library:SelectTab(tabData) end)
    end

    return self:CreateHelpers(Page, Column, Column, ColumnList, ColumnList)
end

function Library:CreateHelpers(Page, Left, Right, LeftList, RightList)
    local PageHelpers = {}
    PageHelpers.Container = Page

    PageHelpers.Column = Left

    local currentSec = nil

    function PageHelpers.CreateSection(title, forceSide)
        local targetCol = Left or Page

        local Sec = Instance.new("Frame")
        Sec.Size = UDim2.new(1, 0, 0, 1)
        Sec.BackgroundColor3 = Theme.Card
        Sec.BackgroundTransparency = 0
        Instance.new("UICorner", Sec).CornerRadius = UDim.new(0, Theme.RadiusCard)

        local SecStroke = Instance.new("UIStroke", Sec)
        SecStroke.Color = Theme.Border
        SecStroke.Thickness = 1

        local SecList = Instance.new("UIListLayout", Sec)
        SecList.Padding = UDim.new(0, 2)
        SecList.SortOrder = Enum.SortOrder.LayoutOrder

        local SecPadding = Instance.new("UIPadding", Sec)
        SecPadding.PaddingTop = UDim.new(0, Theme.Pad)
        SecPadding.PaddingBottom = UDim.new(0, Theme.Pad)
        SecPadding.PaddingLeft = UDim.new(0, Theme.Pad)
        SecPadding.PaddingRight = UDim.new(0, Theme.Pad)

        local TitleLbl = Instance.new("TextLabel", Sec)
        TitleLbl.Size = UDim2.new(1, 0, 0, 18)
        TitleLbl.BackgroundTransparency = 1
        TitleLbl.Text = title
        TitleLbl.TextColor3 = Theme.TextDesc
        TitleLbl.Font = Theme.Font.Medium
        TitleLbl.TextSize = Theme.SizeLabel
        TitleLbl.TextXAlignment = Enum.TextXAlignment.Left

        Sec.AutomaticSize = Enum.AutomaticSize.Y
        Sec.Parent = targetCol

        currentSec = Sec
        return Sec
    end

    function PageHelpers.CreateLabel(labelText)
        local Item = Instance.new("Frame", currentSec or Page)
        Item.Size = UDim2.new(1, 0, 0, 18)
        Item.BackgroundTransparency = 1
        local Lbl = Instance.new("TextLabel", Item)
        Lbl.Size = UDim2.new(1, 0, 1, 0)
        Lbl.BackgroundTransparency = 1
        Lbl.Text = labelText
        Lbl.TextColor3 = Theme.TextTitle
        Lbl.Font = Enum.Font.Gotham
        Lbl.TextSize = 11
        Lbl.TextXAlignment = Enum.TextXAlignment.Left

        local helper = {}
        function helper.SetText(newTxt) Lbl.Text = newTxt end

        return helper
    end

    function PageHelpers.CreateToggle(name, default, syncID, callback)

        local Item = Instance.new("TextButton", currentSec or Page)
        Item.Size = UDim2.new(1, 0, 0, Theme.RowH)
        Item.BackgroundColor3 = Theme.RowHover
        Item.BackgroundTransparency = 1
        Item.Text = ""
        Item.AutoButtonColor = false
        Instance.new("UICorner", Item).CornerRadius = UDim.new(0, 6)
        local rowPad = Instance.new("UIPadding", Item)
        rowPad.PaddingLeft = UDim.new(0, 2)
        rowPad.PaddingRight = UDim.new(0, 2)

        local Lbl = Instance.new("TextLabel", Item)
        Lbl.Size = UDim2.new(1, -44, 1, 0)
        Lbl.BackgroundTransparency = 1
        Lbl.Text = name
        Lbl.TextColor3 = Theme.TextTitle
        Lbl.Font = Enum.Font.Gotham
        Lbl.TextSize = 12
        Lbl.TextXAlignment = Enum.TextXAlignment.Left
        Lbl.TextTruncate = Enum.TextTruncate.AtEnd

        local Track = Instance.new("Frame", Item)
        Track.Name = "Track"
        Track.Size = UDim2.new(0, 30, 0, 18)
        Track.Position = UDim2.new(1, -34, 0.5, -9)
        Track.BackgroundColor3 = Theme.ToggleOff
        Track.BorderSizePixel = 0
        Instance.new("UICorner", Track).CornerRadius = UDim.new(1, 0)
        local trackStroke = Instance.new("UIStroke", Track)
        trackStroke.Color = Theme.Border
        trackStroke.Thickness = 1

        local Knob = Instance.new("Frame", Track)
        Knob.Name = "Knob"
        Knob.Size = UDim2.new(0, 12, 0, 12)
        Knob.Position = UDim2.new(0, 3, 0.5, -6)
        Knob.BackgroundColor3 = Theme.KnobOff
        Knob.BorderSizePixel = 0
        Instance.new("UICorner", Knob).CornerRadius = UDim.new(1, 0)

        local state = default
        Item:SetAttribute("Armed", state and true or false)
        if state then
            Track.BackgroundColor3 = Theme.TrackOn
            Knob.BackgroundColor3 = Theme.KnobOn
            Knob.Position = UDim2.new(1, -15, 0.5, -6)
        end

        Item.MouseEnter:Connect(function()
            Tween(Item, nil, { BackgroundTransparency = 0.7 })
        end)
        Item.MouseLeave:Connect(function()
            Tween(Item, nil, { BackgroundTransparency = 1 })
        end)

        Item.MouseButton1Click:Connect(function()
            if syncID and not callback then
                ToggleFeature(syncID)
            else
                state = not state
                PH.SetToggleVisual(Item, state)
                if callback then pcall(callback, state) end
            end
            if DeferredSave then DeferredSave() end
        end)
        if syncID then PH.UI_Refs[syncID] = Item end

        local owningTab = Library._TabByPage and Library._TabByPage[Page]
        if owningTab then table.insert(owningTab.Switches, Item) end
        return Item
    end

    function PageHelpers.CreateSlider(name, min, max, default, callback, syncID, opts)
        local decimals = (type(opts) == "table" and opts.decimals) or 0
        local step = 10 ^ -decimals

        local Item = Instance.new("Frame", currentSec or Page)
        Item.Size = UDim2.new(1, 0, 0, Theme.SliderH)
        Item.BackgroundTransparency = 1

        local Lbl = Instance.new("TextLabel", Item)
        Lbl.Size = UDim2.new(1, -64, 0, 18)
        Lbl.Position = UDim2.new(0, 4, 0, 2)
        Lbl.BackgroundTransparency = 1
        Lbl.Text = name
        Lbl.TextColor3 = Theme.TextTitle
        Lbl.Font = Enum.Font.Gotham
        Lbl.TextSize = 12
        Lbl.TextXAlignment = Enum.TextXAlignment.Left
        Lbl.TextTruncate = Enum.TextTruncate.AtEnd

        local ValLbl = Instance.new("TextBox", Item)
        ValLbl.Size = UDim2.new(0, 56, 0, 18)
        ValLbl.Position = UDim2.new(1, -60, 0, 2)
        ValLbl.BackgroundColor3 = Theme.Inset
        ValLbl.BorderSizePixel = 0

        ValLbl.TextColor3 = Theme.TextTitle
        ValLbl.Font = Theme.Font.Mono
        ValLbl.TextSize = Theme.SizeMeta
        ValLbl.TextXAlignment = Enum.TextXAlignment.Center
        ValLbl.ClearTextOnFocus = true
        ValLbl.PlaceholderColor3 = Theme.TextMuted
        Instance.new("UICorner", ValLbl).CornerRadius = UDim.new(0, 4)
        local valStroke = Instance.new("UIStroke", ValLbl)
        valStroke.Color = Theme.Border
        valStroke.Thickness = 1

        local Bar = Instance.new("Frame", Item)
        Bar.Size = UDim2.new(1, -8, 0, 3)
        Bar.Position = UDim2.new(0, 4, 0, 32)
        Bar.BackgroundColor3 = Theme.ToggleOff
        Bar.BorderSizePixel = 0
        Instance.new("UICorner", Bar).CornerRadius = UDim.new(1, 0)

        local Fill = Instance.new("Frame", Bar)
        Fill.Size = UDim2.new(0, 0, 1, 0)
        Fill.BackgroundColor3 = Theme.BorderHi
        Fill.BorderSizePixel = 0
        Instance.new("UICorner", Fill).CornerRadius = UDim.new(1, 0)

        local Thumb = Instance.new("Frame", Fill)
        Thumb.Size = UDim2.new(0, 12, 0, 12)
        Thumb.Position = UDim2.new(1, -6, 0.5, -6)
        Thumb.BackgroundColor3 = Theme.TextTitle
        Thumb.BorderSizePixel = 0
        Instance.new("UICorner", Thumb).CornerRadius = UDim.new(1, 0)
        local thumbStroke = Instance.new("UIStroke", Thumb)
        thumbStroke.Color = Theme.Border
        thumbStroke.Thickness = 1

        local Btn = Instance.new("TextButton", Bar)
        Btn.Size = UDim2.new(1, 0, 0, 18)
        Btn.Position = UDim2.new(0, 0, 0.5, -9)
        Btn.BackgroundTransparency = 1
        Btn.Text = ""

        local lastGood = math.clamp(default, min, max)

        local function Format(v)
            return string.format("%." .. decimals .. "f", v)
        end

        local function Normalise(v)
            v = math.clamp(v, min, max)
            if decimals > 0 then
                v = math.floor(v / step + 0.5) * step

                v = tonumber(string.format("%." .. decimals .. "f", v))
            else
                v = math.floor(v + 0.5)
            end
            return v
        end

        local function SetVal(v, fromInput)
            v = Normalise(v)
            local pct = (max == min) and 0 or (v - min) / (max - min)
            Tween(Fill, nil, { Size = UDim2.new(pct, 0, 1, 0) })
            ValLbl.Text = Format(v)
            if fromInput then lastGood = v end
        end
        SetVal(default, true)

        local function CommitTyped()

            local raw = (ValLbl.Text or ""):gsub("%s", ""):gsub("[%%a-zA-Z]+$", "")
            local n = tonumber(raw)
            if n and n == n and n ~= math.huge and n ~= -math.huge then
                SetVal(n, true)
                if callback then pcall(callback, lastGood) end
                if DeferredSave then DeferredSave() end
            else

                ValLbl.Text = Format(lastGood)
            end
        end

        ValLbl.Focused:Connect(function()
            Tween(valStroke, nil, { Color = Theme.AccentLit })
        end)
        ValLbl.FocusLost:Connect(function(enterPressed)
            Tween(valStroke, nil, { Color = Theme.Border })
            CommitTyped()
        end)

        local function UpdateSlider(input)
            local pct = math.clamp((input.Position.X - Bar.AbsolutePosition.X) / Bar.AbsoluteSize.X, 0, 1)
            local v = min + (max - min) * pct
            SetVal(v, true)
            if callback then pcall(callback, lastGood) end
            if DeferredSave then DeferredSave() end
        end

        Btn.InputBegan:Connect(function(input)
            if UserInputService:GetFocusedTextBox() then return end
            if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
                PH._activeSliderDrag = UpdateSlider
                PH._activeSliderStroke = thumbStroke
                Tween(thumbStroke, nil, { Color = Theme.AccentLit })
                UpdateSlider(input)
            end
        end)

        if syncID then
            PH.UI_SliderRefs[syncID] = function(v)
                SetVal(v, true)
            end
        end
        return Btn
    end

    function PageHelpers.CreateButton(name, callback, color)
        local Item = Instance.new("Frame", currentSec or Page)
        Item.Size = UDim2.new(1, 0, 0, 32)
        Item.BackgroundTransparency = 1

        local Btn = Instance.new("TextButton", Item)
        Btn.Size = UDim2.new(1, 0, 1, 0)
        Btn.BackgroundColor3 = Theme.RowHover
        Btn.Text = name
        Btn.TextColor3 = Theme.TextTitle
        Btn.Font = Enum.Font.GothamSemibold
        Btn.TextSize = 11
        Btn.AutoButtonColor = false
        Instance.new("UICorner", Btn).CornerRadius = UDim.new(0, 8)

        local BtnStroke = Instance.new("UIStroke", Btn)
        BtnStroke.Color = color or Theme.AccentDark
        BtnStroke.Thickness = 1
        BtnStroke.Transparency = color and 0.15 or 0.55

        Btn.MouseEnter:Connect(function()
            Tween(Btn, nil, { BackgroundColor3 = Theme.CardHover })
            Tween(BtnStroke, nil, { Transparency = 0 })
        end)
        Btn.MouseLeave:Connect(function()
            Tween(Btn, nil, { BackgroundColor3 = Theme.RowHover })
            Tween(BtnStroke, nil, { Transparency = color and 0.15 or 0.55 })
        end)
        Btn.MouseButton1Click:Connect(function()
            if callback then pcall(callback) end
        end)
        return Btn
    end

    function PageHelpers.CreateTextbox(name, placeholder, default, callback)
        local Item = Instance.new("Frame", currentSec or Page)
        Item.Size = UDim2.new(1, 0, 0, 48)
        Item.BackgroundTransparency = 1

        local Lbl = Instance.new("TextLabel", Item)
        Lbl.Size = UDim2.new(1, 0, 0, 18)
        Lbl.Position = UDim2.new(0, 4, 0, 0)
        Lbl.BackgroundTransparency = 1
        Lbl.Text = name
        Lbl.TextColor3 = Theme.TextTitle
        Lbl.Font = Enum.Font.Gotham
        Lbl.TextSize = 12
        Lbl.TextXAlignment = Enum.TextXAlignment.Left

        local Box = Instance.new("TextBox", Item)
        Box.Size = UDim2.new(1, -8, 0, 26)
        Box.Position = UDim2.new(0, 4, 0, 20)
        Box.BackgroundColor3 = Theme.Inset
        Box.BorderSizePixel = 0
        Box.PlaceholderText = placeholder
        Box.Text = default or ""
        Box.PlaceholderColor3 = Theme.TextMuted
        Box.TextColor3 = Theme.TextTitle
        Box.Font = Enum.Font.Gotham
        Box.TextSize = 12
        Box.ClearTextOnFocus = false
        Instance.new("UICorner", Box).CornerRadius = UDim.new(0, 6)
        local boxPad = Instance.new("UIPadding", Box)
        boxPad.PaddingLeft = UDim.new(0, 8)
        local boxStroke = Instance.new("UIStroke", Box)
        boxStroke.Color = Theme.Border
        boxStroke.Thickness = 1

        Box.Focused:Connect(function()
            Tween(boxStroke, nil, { Color = Theme.AccentLit })
        end)
        Box.FocusLost:Connect(function()
            Tween(boxStroke, nil, { Color = Theme.Border })
            if callback then pcall(callback, Box.Text, Box) end
            if DeferredSave then DeferredSave() end
        end)
        return Box
    end

    function PageHelpers.CreateSelector(name, options, default, callback)
        local Item = Instance.new("Frame", currentSec or Page)
        Item.Size = UDim2.new(1, 0, 0, 26)
        Item.BackgroundTransparency = 1
        Item.ClipsDescendants = true

        local Lbl = Instance.new("TextLabel", Item)
        Lbl.Size = UDim2.new(1, -104, 0, 26)
        Lbl.Position = UDim2.new(0, 4, 0, 0)
        Lbl.BackgroundTransparency = 1
        Lbl.Text = name
        Lbl.TextColor3 = Theme.TextTitle
        Lbl.Font = Enum.Font.Gotham
        Lbl.TextSize = 12
        Lbl.TextXAlignment = Enum.TextXAlignment.Left
        Lbl.TextTruncate = Enum.TextTruncate.AtEnd

        local Btn = Instance.new("TextButton", Item)
        Btn.Size = UDim2.new(0, 92, 0, 22)
        Btn.Position = UDim2.new(1, -96, 0, 2)
        Btn.BackgroundColor3 = Theme.Inset
        Btn.AutoButtonColor = false
        Btn.Text = default .. " v"
        Btn.TextColor3 = Theme.TextTitle
        Btn.Font = Enum.Font.GothamSemibold
        Btn.TextSize = 11
        Btn.TextXAlignment = Enum.TextXAlignment.Center
        Btn.TextTruncate = Enum.TextTruncate.AtEnd
        Instance.new("UICorner", Btn).CornerRadius = UDim.new(0, 6)
        local btnStroke = Instance.new("UIStroke", Btn)
        btnStroke.Color = Theme.Border
        btnStroke.Thickness = 1

        local currentVal = default
        local isOpen = false
        local dropdownContainer = nil

        local currentSelector = {}

        local function close()
            if not isOpen then return end
            isOpen = false
            if Library.ActiveDropdown == currentSelector then
                Library.ActiveDropdown = nil
            end
            Tween(Item, nil, { Size = UDim2.new(1, 0, 0, 26) })
            if dropdownContainer then
                Tween(dropdownContainer, nil, { Size = UDim2.new(1, 0, 0, 0) })
                task.delay(0.15, function()
                    if not isOpen and dropdownContainer then
                        dropdownContainer:Destroy()
                        dropdownContainer = nil
                    end
                end)
            end
            Btn.Text = currentVal .. " v"
            Tween(btnStroke, nil, { Color = Theme.Border })
        end

        local function open()
            if isOpen then return end
            if Library.ActiveDropdown then
                Library.ActiveDropdown.Close()
            end
            isOpen = true
            Library.ActiveDropdown = currentSelector

            local containerHeight = #options * 24 + 8
            dropdownContainer = Instance.new("Frame", Item)
            dropdownContainer.Name = "Dropdown"
            dropdownContainer.Position = UDim2.new(0, 4, 0, 26)
            dropdownContainer.Size = UDim2.new(1, -8, 0, 0)
            dropdownContainer.BackgroundColor3 = Theme.PanelBg
            dropdownContainer.BorderSizePixel = 0
            dropdownContainer.ClipsDescendants = true
            Instance.new("UICorner", dropdownContainer).CornerRadius = UDim.new(0, 8)
            local dropStroke = Instance.new("UIStroke", dropdownContainer)
            dropStroke.Color = Theme.Border
            dropStroke.Thickness = 1

            local list = Instance.new("UIListLayout", dropdownContainer)
            list.Padding = UDim.new(0, 0)
            list.SortOrder = Enum.SortOrder.LayoutOrder

            local pad = Instance.new("UIPadding", dropdownContainer)
            pad.PaddingTop = UDim.new(0, 4)
            pad.PaddingBottom = UDim.new(0, 4)
            pad.PaddingLeft = UDim.new(0, 4)
            pad.PaddingRight = UDim.new(0, 4)

            for i, opt in ipairs(options) do
                local optBtn = Instance.new("TextButton", dropdownContainer)
                optBtn.Size = UDim2.new(1, 0, 0, 24)
                optBtn.BackgroundColor3 = opt == currentVal and Theme.CardHover or Theme.PanelBg
                optBtn.Text = opt
                optBtn.TextColor3 = opt == currentVal and Theme.AccentLit or Theme.TextDesc
                optBtn.Font = opt == currentVal and Enum.Font.GothamSemibold or Enum.Font.Gotham
                optBtn.TextSize = 11
                optBtn.BorderSizePixel = 0
                optBtn.AutoButtonColor = false
                Instance.new("UICorner", optBtn).CornerRadius = UDim.new(0, 6)

                optBtn.MouseEnter:Connect(function()
                    Tween(optBtn, nil, { BackgroundColor3 = Theme.CardHover, TextColor3 = Theme.TextTitle })
                end)
                optBtn.MouseLeave:Connect(function()
                    Tween(optBtn, nil, {
                        BackgroundColor3 = opt == currentVal and Theme.CardHover or Theme.PanelBg,
                        TextColor3 = opt == currentVal and Theme.AccentLit or Theme.TextDesc
                    })
                end)

                optBtn.MouseButton1Click:Connect(function()
                    currentVal = opt
                    Btn.Text = opt .. " v"
                    if callback then pcall(callback, opt) end
                    if DeferredSave then DeferredSave() end
                    close()
                end)
            end

            Tween(Item, nil, { Size = UDim2.new(1, 0, 0, 26 + containerHeight) })
            Tween(dropdownContainer, nil, { Size = UDim2.new(1, -8, 0, containerHeight) })
            Btn.Text = currentVal .. " ^"
            Tween(btnStroke, nil, { Color = Theme.AccentLit })
        end

        currentSelector.Close = close

        Btn.MouseButton1Click:Connect(function()
            if isOpen then
                close()
            else
                open()
            end
        end)
    end

    return PageHelpers
end

getgenv().PenguinHubUnload = Unload

local StatusFrame = Instance.new("Frame", PH.ScreenGui)
StatusFrame.Name = "StatusList"
StatusFrame.Size = UDim2.new(0, 180, 0, 20)
StatusFrame.Position = UDim2.new(1, -190, 0, 50)
StatusFrame.BackgroundTransparency = 1
StatusFrame.Visible = Config.UI.ShowStatusList

local StatusLayout = Instance.new("UIListLayout", StatusFrame)
StatusLayout.Padding = UDim.new(0, 2)
StatusLayout.HorizontalAlignment = Enum.HorizontalAlignment.Right

UpdateStatusList = function()
    if not Config.UI.ShowStatusList then
        StatusFrame.Visible = false
        return
    end
    StatusFrame.Visible = true

    local activeList = {}
    for _, feature in pairs(PH.Features) do
        if feature.status then
            local isActive = false
            local getter = feature.statusGet or feature.get
            if getter then
                local ok, value = pcall(getter)
                if ok then
                    isActive = value and true or false
                else
                    PH.Debug.Record("UpdateStatusList:" .. tostring(feature.status), value)
                end
            end

            if isActive then
                local label = feature.status
                if feature.statusSuffix then
                    local ok, suffix = pcall(feature.statusSuffix)
                    if ok and suffix then label = label .. suffix end
                end
                table.insert(activeList, label)
            end
        end
    end

    table.sort(activeList)

    for i = #StatusLabels, #activeList + 1, -1 do
        StatusLabels[i]:Destroy()
        StatusLabels[i] = nil
    end
    for i, name in ipairs(activeList) do
        if StatusLabels[i] then
            StatusLabels[i].Text = "  " .. name .. "  "
        else
            local lbl = Instance.new("TextLabel", StatusFrame)
            lbl.Size = UDim2.new(1, 0, 0, 18)
            lbl.BackgroundTransparency = 0.3
            lbl.BackgroundColor3 = UI_ACCENT_3
            lbl.BorderSizePixel = 0
            lbl.Text = "  " .. name .. "  "
            lbl.TextColor3 = Theme.AccentLit
            lbl.Font = Enum.Font.GothamBold
            lbl.TextSize = 11
            lbl.TextXAlignment = Enum.TextXAlignment.Right
            lbl.TextTruncate = Enum.TextTruncate.AtEnd
            Instance.new("UICorner", lbl).CornerRadius = UDim.new(0, 6)
            local lblStroke = Instance.new("UIStroke", lbl)
            lblStroke.Color = Theme.Border
            lblStroke.Thickness = 1
            lblStroke.Transparency = 0.4
            StatusLabels[i] = lbl
        end
    end

    StatusFrame.Size = UDim2.new(0, 180, 0, #activeList * 20)
end

do
    local g = (getgenv and getgenv()) or _G
    g.PenguinHub_UpdateStatusList = UpdateStatusList
    g.PenguinHub_SetFreecamEnabled = function(state)
        Config.Movement.Freecam_Enabled = state
        if UpdateStatusList then UpdateStatusList() end
    end
end

UpdateStatusList()

task.spawn(function()
    while true do
        task.wait(2)
        if not PH.Running then break end
        if Config.World.Brightness then
            pcall(function()
                Lighting.Brightness = 2
                Lighting.ClockTime = 14
                Lighting.FogEnd = 1000000
                Lighting.GlobalShadows = false
                Lighting.Ambient = Color3.fromRGB(178, 178, 178)
                Lighting.OutdoorAmbient = Color3.fromRGB(178, 178, 178)
                Lighting.EnvironmentDiffuseScale = 1
                Lighting.EnvironmentSpecularScale = 1
            end)
        end
    end
end)

UpdatePlayerList = function()
    if RebuildESPPlayerCache then RebuildESPPlayerCache() end
    if PH.RefreshChatColors then pcall(PH.RefreshChatColors) end
end

PH.NPCs = {}
PH._npcSet = {}
PH.AllNPCs = {}
PH.AllNonHumanoidModels = {}

function PH.GetModelRootPart(model)
    if not model or not model:IsA("Model") then return nil end
    return model.PrimaryPart
        or model:FindFirstChild("HumanoidRootPart")
        or model:FindFirstChildWhichIsA("BasePart", true)
end

function PH.ResolveStickRoot(target)
    if not target or typeof(target) ~= "Instance" then return nil end
    if target:IsA("Player") then
        local char = target.Character
        return char and char:FindFirstChild("HumanoidRootPart")
    end
    if target:IsA("Model") then
        return PH.GetModelRootPart(target)
    end
    if target:IsA("BasePart") then
        return target.Parent and target or nil
    end
    return nil
end

function PH.HasAnyAnimator(model)
    if not model then return false end
    if model:FindFirstChildOfClass("Animator") then return true end
    local ac = model:FindFirstChildOfClass("AnimationController")
    if ac and ac:FindFirstChildOfClass("Animator") then return true end
    return false
end

function PH.ScanNPCs()
    local found = {}

    if not Config.NPC_ESP.Enabled and not Config.NPC_Aim.Enabled and not Config.Minimap.ShowNPCs then
        table.clear(PH._npcSet)
        PH.NPCs = found
        return
    end

    local maxDist = Config.NPC_ESP.MaxDistance
    local character = LocalPlayer.Character
    local origin = (character and character:FindFirstChild("HumanoidRootPart") and character.HumanoidRootPart.Position) or
        Camera.CFrame.Position

    for model, npc in pairs(PH.AllNPCs) do
        local root = npc.Root
        local hum = npc.Hum
        if root and root.Parent and hum and hum.Parent and hum.Health > 0 then
            local dist = (origin - root.Position).Magnitude
            if dist <= maxDist then
                table.insert(found, npc)
            end
        else

            PH.AllNPCs[model] = nil
        end
    end

    if Config.NPC_ESP.DetectNonHumanoidMovement or Config.NPC_ESP.DetectNonHumanoidAnimator then
        for model, npc in pairs(PH.AllNonHumanoidModels) do
            local root = npc.Root
            if root and root.Parent then
                local dist = (origin - root.Position).Magnitude
                if dist <= maxDist then
                    local ok = false
                    if Config.NPC_ESP.DetectNonHumanoidAnimator and npc.HasAnimator then
                        ok = true
                    end
                    if not ok and Config.NPC_ESP.DetectNonHumanoidMovement then
                        local now = os.clock()
                        local last = PH.NonHumanoidMotion[model]
                        if last and last.pos and last.t then
                            local dt = now - last.t
                            if dt > 0 then
                                local speed = (root.Position - last.pos).Magnitude / dt
                                if speed >= 4.0 then
                                    local streak = (last.streak or 0) + 1
                                    PH.NonHumanoidMotion[model] = { pos = root.Position, t = now, streak = streak }
                                    if streak >= 2 then
                                        ok = true
                                    end
                                else
                                    PH.NonHumanoidMotion[model] = { pos = root.Position, t = now, streak = 0 }
                                end
                            end
                        else
                            PH.NonHumanoidMotion[model] = { pos = root.Position, t = now, streak = 0 }
                        end
                    end
                    if ok then
                        table.insert(found, npc)
                    end
                end
            else
                PH.AllNonHumanoidModels[model] = nil
            end
        end
    end

    table.clear(PH._npcSet)
    for _, n in ipairs(found) do PH._npcSet[n.Char] = true end
    PH.NPCs = found
end

function PH.RefreshNPCCache()
    if not PH.Running then return end
    if PH._npcScanRunning then

        PH._npcScanAgain = true
        return
    end
    PH._npcScanRunning = true
    task.spawn(function()
        repeat
            PH._npcScanAgain = false
            local scanned = 0

            local seenModels = {}
            pcall(function()
                for _, desc in ipairs(Workspace:GetDescendants()) do
                    if not PH.Running then break end
                    if desc:IsA("Humanoid") and desc.Parent then
                        PH.AddNPC(desc.Parent)
                    elseif desc:IsA("BasePart") and not desc.Anchored then
                        local model = desc.Parent
                        if model and model:IsA("Model") and not seenModels[model] then
                            seenModels[model] = true
                            PH.AddNonHumanoidModel(model)
                        end
                    end
                    scanned = scanned + 1
                    if scanned % 2000 == 0 then task.wait() end
                end
            end)
            table.clear(seenModels)
        until not PH._npcScanAgain or not PH.Running
        PH._npcScanRunning = false
    end)
end

task.spawn(function()
    while PH.Running do
        local t_start = os.clock()
        PH.ScanNPCs()

        for char, data in pairs(PH.NPC_Storage) do
            pcall(function()
                local hum = char and char:FindFirstChildOfClass("Humanoid")
                local root = char and PH.GetModelRootPart(char)
                if (not char) or (not char.Parent) or (hum and hum.Health <= 0) or (not hum and not root) or not PH._npcSet[char] then
                    for key, obj in pairs(data) do
                        if key ~= "Char" then
                            pcall(function()
                                if typeof(obj) == "Instance" then
                                    obj:Destroy()
                                else
                                    if obj and obj.Visible ~= nil then obj.Visible = false end
                                    if obj and obj.Remove then obj:Remove() end
                                    if obj and obj.Destroy then obj:Destroy() end
                                end
                            end)
                        end
                    end
                    PH.NPC_Storage[char] = nil
                end
            end)
        end

        PH.PerfRecord("NPC_Scan", (os.clock() - t_start) * 1000)

 local rescanAt = os.clock() + 0.8
 while PH.Running and os.clock() < rescanAt do
 RunService.Heartbeat:Wait()
 end
    end
end)

PH.FOVRing = Instance.new("Frame", PH.ScreenGui)
PH.FOVRing.Name = "FOVRing"; PH.FOVRing.AnchorPoint = Vector2.new(0.5, 0.5); PH.FOVRing.Position = UDim2.new(0.5, 0, 0.5, 0); PH.FOVRing.BackgroundTransparency = 1; PH.FOVRing.Visible = false; PH.FOVRing.ZIndex = 0
Instance.new("UICorner", PH.FOVRing).CornerRadius = UDim.new(1, 0)
local FOVStroke = Instance.new("UIStroke", PH.FOVRing)
FOVStroke.Color = Theme.AccentLit; FOVStroke.Thickness = 1.5; FOVStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border

PH.Tab_Aim       = Library:CreateTab("Aimbot")
PH.Tab_ESP       = Library:CreateTab("ESP")
PH.Tab_Sword     = Library:CreateTab("Sword")
PH.Tab_Move      = Library:CreateTab("Movement")
PH.Tab_Waypoints = Library:CreateTab("Waypoints")
PH.Tab_Minimap   = Library:CreateTab("Minimap")
PH.Tab_World     = Library:CreateTab("World")
PH.Tab_Players   = Library:CreateTab("Players")
PH.Tab_Fling     = Library:CreateTab("Fling")
PH.Tab_Logs      = Library:CreateTab("Logs")
PH.Tab_Server    = Library:CreateTab("Server")
PH.Tab_Cfg       = Library:CreateTab("Settings")
PH.Tab_Scripts   = Library:CreateTab("Scripts")
PH.Tab_Diag      = Library:CreateTab("Diagnostics")

local function CreateSection(parent, text, forceSide) return parent.CreateSection(text, forceSide) end
local function CreateToggle(parent, text, default, syncID, callback)
    return parent.CreateToggle(text, default, syncID, callback)
end
local function CreateSlider(parent, text, min, max, default, callback, syncID)
    return parent.CreateSlider(text, min, max, default, callback, syncID)
end
local function CreateButton(parent, text, color, callback)
    return parent.CreateButton(text, callback, color)
end
local function CreateTextbox(parent, text, default, callback)
    return parent.CreateTextbox(text, "Enter value...", default, callback)
end
local function CreateSelector(parent, text, options, default, callback)
    return parent.CreateSelector(text, options, default, callback)
end

local ESPPopups = {
    Rows = {
        NPC = {},
        Item = {},
        Click = {},
        Trigger = {}
    }
}

function ESPPopups:CreatePopup(title, position, closedKey)
    local popup = Instance.new("Frame", PH.ScreenGui)
    popup.Name = "Popup_" .. title:gsub("%s+", "_")
    popup.Size = UDim2.new(0, 260, 0, 600)
    popup.Position = position
    popup.BackgroundColor3 = UI_BG_COLOR
    popup.BorderSizePixel = 0
    popup.Active = true
    popup.Draggable = true
    popup.Visible = false
    Instance.new("UICorner", popup).CornerRadius = UDim.new(0, 12)

    local popStroke = Instance.new("UIStroke", popup)
    popStroke.Color = Theme.Border
    popStroke.Thickness = 1

    local top = Instance.new("Frame", popup)
    top.Size = UDim2.new(1, 0, 0, 30)
    top.BackgroundColor3 = Theme.Card
    top.BorderSizePixel = 0
    Instance.new("UICorner", top).CornerRadius = UDim.new(0, 10)

    local titleLbl = Instance.new("TextLabel", top)
    titleLbl.Size = UDim2.new(1, -34, 1, 0)
    titleLbl.Position = UDim2.new(0, 22, 0, 0)
    titleLbl.BackgroundTransparency = 1
    titleLbl.Text = title
    titleLbl.TextColor3 = Theme.TextTitle
    titleLbl.Font = Enum.Font.GothamBold
    titleLbl.TextSize = 11
    titleLbl.TextXAlignment = Enum.TextXAlignment.Left

    local titleDot = Instance.new("Frame", top)
    titleDot.Size = UDim2.new(0, 4, 0, 4)
    titleDot.Position = UDim2.new(0, 12, 0.5, -2)
    titleDot.BackgroundColor3 = Theme.AccentLit
    titleDot.BorderSizePixel = 0
    Instance.new("UICorner", titleDot).CornerRadius = UDim.new(1, 0)

    local settingsFrame = Instance.new("ScrollingFrame", popup)
    settingsFrame.Name = "Settings"
    settingsFrame.Size = UDim2.new(1, -10, 0, 214)
    settingsFrame.Position = UDim2.new(0, 5, 0, 34)
    settingsFrame.BackgroundTransparency = 1
    settingsFrame.ScrollBarThickness = 3
    settingsFrame.ScrollBarImageColor3 = Theme.Border
    settingsFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
    settingsFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
    Instance.new("UIListLayout", settingsFrame).Padding = UDim.new(0, 4)
    Instance.new("UIPadding", settingsFrame).PaddingRight = UDim.new(0, 4)

    local listLabel = Instance.new("TextLabel", popup)
    listLabel.Size = UDim2.new(1, -10, 0, 14)
    listLabel.Position = UDim2.new(0, 5, 0, 254)
    listLabel.BackgroundTransparency = 1
    listLabel.Text = "Scanned items"
    listLabel.TextColor3 = Theme.TextMuted
    listLabel.Font = Enum.Font.GothamBold
    listLabel.TextSize = 9
    listLabel.TextXAlignment = Enum.TextXAlignment.Left

    local searchBox = Instance.new("TextBox", popup)
    searchBox.Name = "SearchBox"
    searchBox.Size = UDim2.new(1, -10, 0, 26)
    searchBox.Position = UDim2.new(0, 5, 0, 272)
    searchBox.BackgroundColor3 = Theme.Inset
    searchBox.BorderSizePixel = 0
    searchBox.PlaceholderText = "Search..."
    searchBox.Text = ""
    searchBox.TextColor3 = Theme.TextTitle
    searchBox.PlaceholderColor3 = Theme.TextMuted
    searchBox.Font = Enum.Font.Gotham
    searchBox.TextSize = 11
    searchBox.ClearTextOnFocus = false
    Instance.new("UICorner", searchBox).CornerRadius = UDim.new(0, 6)
    local searchStroke = Instance.new("UIStroke", searchBox)
    searchStroke.Color = Theme.Border
    searchStroke.Thickness = 1
    Instance.new("UIPadding", searchBox).PaddingLeft = UDim.new(0, 8)

    local bulkRow = Instance.new("Frame", popup)
    bulkRow.Size = UDim2.new(1, -10, 0, 24)
    bulkRow.Position = UDim2.new(0, 5, 0, 304)
    bulkRow.BackgroundTransparency = 1

    local showAllBtn = Instance.new("TextButton", bulkRow)
    showAllBtn.Size = UDim2.new(0.48, 0, 1, 0)
    showAllBtn.BackgroundColor3 = Theme.RowHover
    showAllBtn.Text = "Show all"
    showAllBtn.TextColor3 = Theme.AccentLit
    showAllBtn.Font = Enum.Font.GothamBold
    showAllBtn.TextSize = 9
    showAllBtn.AutoButtonColor = false
    Instance.new("UICorner", showAllBtn).CornerRadius = UDim.new(0, 6)
    local showAllStroke = Instance.new("UIStroke", showAllBtn)
    showAllStroke.Color = Theme.AccentLit
    showAllStroke.Thickness = 1
    showAllStroke.Transparency = 0.55

    local hideAllBtn = Instance.new("TextButton", bulkRow)
    hideAllBtn.Size = UDim2.new(0.48, 0, 1, 0)
    hideAllBtn.Position = UDim2.new(0.52, 0, 0, 0)
    hideAllBtn.BackgroundColor3 = Theme.RowHover
    hideAllBtn.Text = "Hide all"
    hideAllBtn.TextColor3 = Theme.Danger
    hideAllBtn.Font = Enum.Font.GothamBold
    hideAllBtn.TextSize = 9
    hideAllBtn.AutoButtonColor = false
    Instance.new("UICorner", hideAllBtn).CornerRadius = UDim.new(0, 6)
    local hideAllStroke = Instance.new("UIStroke", hideAllBtn)
    hideAllStroke.Color = Theme.Danger
    hideAllStroke.Thickness = 1
    hideAllStroke.Transparency = 0.55

    showAllBtn.MouseEnter:Connect(function()
        Tween(showAllBtn, nil, { BackgroundColor3 = Theme.CardHover })
    end)
    showAllBtn.MouseLeave:Connect(function()
        Tween(showAllBtn, nil, { BackgroundColor3 = Theme.RowHover })
    end)

    hideAllBtn.MouseEnter:Connect(function()
        Tween(hideAllBtn, nil, { BackgroundColor3 = Theme.CardHover })
    end)
    hideAllBtn.MouseLeave:Connect(function()
        Tween(hideAllBtn, nil, { BackgroundColor3 = Theme.RowHover })
    end)

    local listFrame = Instance.new("ScrollingFrame", popup)
    listFrame.Name = "List"
    listFrame.Size = UDim2.new(1, -10, 1, -340)
    listFrame.Position = UDim2.new(0, 5, 0, 336)
    listFrame.BackgroundTransparency = 1
    listFrame.ScrollBarThickness = 3
    listFrame.ScrollBarImageColor3 = Theme.Border
    listFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
    listFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
    Instance.new("UIListLayout", listFrame).Padding = UDim.new(0, 2)
    Instance.new("UIPadding", listFrame).PaddingRight = UDim.new(0, 4)

    if closedKey then
        searchBox:GetPropertyChangedSignal("Text"):Connect(function()
            local txt = searchBox.Text:lower()
            for _, child in ipairs(listFrame:GetChildren()) do
                if child:IsA("Frame") then
                    local lbl = child:FindFirstChildOfClass("TextLabel")
                    if lbl then
                        child.Visible = txt == "" or lbl.Text:lower():find(txt, 1, true) ~= nil
                    end
                end
            end
        end)

        showAllBtn.MouseButton1Click:Connect(function()
            local rows = ESPPopups.Rows[closedKey]
            local bl = (closedKey == "NPC" and Config.NPC_ESP.Blacklist)
                or (closedKey == "Item" and Config.Item_ESP.Blacklist)
                or (closedKey == "Click" and Config.ClickItem_ESP.Blacklist)
                or (closedKey == "Trigger" and Config.EventTrigger_ESP.Blacklist)
            if rows and bl then
                for inst, row in pairs(rows) do
                    if row.Frame and row.Frame.Visible then
                        bl[inst] = nil
                        if row.Toggle then
                            row.Toggle.Text = "ON"
                            row.Toggle.TextColor3 = Theme.AccentLit
                            row.Toggle.BackgroundColor3 = Theme.ToggleOff
                            local s = row.Toggle:FindFirstChildOfClass("UIStroke")
                            if s then
                                s.Color = Theme.AccentLit
                            end
                        end
                    end
                end
            end
        end)

        hideAllBtn.MouseButton1Click:Connect(function()
            local rows = ESPPopups.Rows[closedKey]
            local bl = (closedKey == "NPC" and Config.NPC_ESP.Blacklist)
                or (closedKey == "Item" and Config.Item_ESP.Blacklist)
                or (closedKey == "Click" and Config.ClickItem_ESP.Blacklist)
                or (closedKey == "Trigger" and Config.EventTrigger_ESP.Blacklist)
            if rows and bl then
                for inst, row in pairs(rows) do
                    if row.Frame and row.Frame.Visible then
                        bl[inst] = true
                        if row.Toggle then
                            row.Toggle.Text = "OFF"
                            row.Toggle.TextColor3 = Theme.TextDesc
                            row.Toggle.BackgroundColor3 = Theme.ToggleOff
                            local s = row.Toggle:FindFirstChildOfClass("UIStroke")
                            if s then
                                s.Color = Theme.Danger
                            end
                        end
                    end
                end
            end
        end)
    end

    local popHelpers = Library:CreateHelpers(settingsFrame)
    return popup, popHelpers, listFrame
end

ESPPopups.NPC = {}
ESPPopups.Item = {}
ESPPopups.Click = {}
ESPPopups.Trigger = {}

ESPPopups.NPC.Frame, ESPPopups.NPC.Settings, ESPPopups.NPC.List = ESPPopups:CreatePopup("NPC ESP",
    UDim2.new(0.5, -660, 0.5, -300), "NPC")
ESPPopups.Item.Frame, ESPPopups.Item.Settings, ESPPopups.Item.List = ESPPopups:CreatePopup("Item ESP",
    UDim2.new(0.5, 400, 0.5, -300), "Item")
ESPPopups.Click.Frame, ESPPopups.Click.Settings, ESPPopups.Click.List = ESPPopups:CreatePopup("Click ESP",
    UDim2.new(0.5, 670, 0.5, -300), "Click")
ESPPopups.Trigger.Frame, ESPPopups.Trigger.Settings, ESPPopups.Trigger.List = ESPPopups:CreatePopup("Trigger ESP",
    UDim2.new(0.5, -930, 0.5, -300), "Trigger")

PH._popupsShown = nil
local function ApplyPopupVisibility()
    local espActive = false
    pcall(function() espActive = (PH.Tab_ESP.Container.Visible and MainFrame.Visible) or false end)
    if PH._popupsShown == espActive then return end
    PH._popupsShown = espActive
    pcall(function()
        ESPPopups.NPC.Frame.Visible = espActive
        ESPPopups.Item.Frame.Visible = espActive
        ESPPopups.Click.Frame.Visible = espActive
        ESPPopups.Trigger.Frame.Visible = espActive
    end)
end

task.spawn(function()
    while PH.Running do
        task.wait(0.1)
        if not PH.Running then break end
        ApplyPopupVisibility()
    end
end)

function PH.UpdatePopupList(listFrame, rowsTable, itemsList, blacklistTable)

    local currentInstances = {}
    for index, item in ipairs(itemsList) do
        if item.Instance then
            currentInstances[item.Instance] = true

            local distStr = ""
            pcall(function()
                local char = LocalPlayer.Character
                local hrp = char and char:FindFirstChild("HumanoidRootPart")
                if hrp and item.Position then
                    local dist = math.floor((hrp.Position - item.Position).Magnitude)
                    distStr = " [" .. dist .. "m]"
                end
            end)

            if not rowsTable[item.Instance] then
                local frame = Instance.new("Frame", listFrame)
                frame.Size = UDim2.new(1, -4, 0, 30)
                frame.BackgroundColor3 = Theme.Card
                Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 6)

                local lbl = Instance.new("TextLabel", frame)
                lbl.Size = UDim2.new(1, -146, 1, 0)
                lbl.Position = UDim2.new(0, 8, 0, 0)
                lbl.BackgroundTransparency = 1
                lbl.Text = (item.DisplayName or item.Name) .. distStr
                lbl.TextColor3 = Theme.TextTitle
                lbl.Font = Enum.Font.Gotham
                lbl.TextSize = 10
                lbl.TextXAlignment = Enum.TextXAlignment.Left
                lbl.TextTruncate = Enum.TextTruncate.AtEnd

                local tgl = Instance.new("TextButton", frame)
                tgl.Size = UDim2.new(0, 30, 0, 22)
                tgl.Position = UDim2.new(1, -134, 0, 4)
                local isOff = blacklistTable[item.Instance] == true
                tgl.BackgroundColor3 = Theme.ToggleOff
                tgl.Text = isOff and "OFF" or "ON"
                tgl.TextColor3 = isOff and Theme.TextDesc or Theme.AccentLit
                tgl.Font = Enum.Font.GothamBold
                tgl.TextSize = 9
                tgl.AutoButtonColor = false
                Instance.new("UICorner", tgl).CornerRadius = UDim.new(0, 5)
                local tglStroke = Instance.new("UIStroke", tgl)
                tglStroke.Thickness = 1
                tglStroke.Color = isOff and Theme.Danger or Theme.AccentLit

                tgl.MouseEnter:Connect(function()
                    Tween(tgl, nil, { BackgroundColor3 = Theme.CardHover })
                end)
                tgl.MouseLeave:Connect(function()
                    Tween(tgl, nil, { BackgroundColor3 = Theme.ToggleOff })
                end)

                tgl.MouseButton1Click:Connect(function()
                    local nowOff = not (blacklistTable[item.Instance] == true)
                    blacklistTable[item.Instance] = nowOff or nil
                    tgl.Text = nowOff and "OFF" or "ON"
                    tgl.TextColor3 = nowOff and Theme.TextDesc or Theme.AccentLit
                    tglStroke.Color = nowOff and Theme.Danger or Theme.AccentLit
                end)

                if item.Instance and item.Instance:IsA("ProximityPrompt") then
                    local getBtn = Instance.new("TextButton", frame)
                    getBtn.Size = UDim2.new(0, 30, 0, 22)
                    getBtn.Position = UDim2.new(1, -100, 0, 4)
                    getBtn.BackgroundColor3 = Theme.ToggleOff
                    getBtn.Text = "GET"
                    getBtn.TextColor3 = Theme.AccentLit
                    getBtn.Font = Enum.Font.GothamBold
                    getBtn.TextSize = 9
                    getBtn.AutoButtonColor = false
                    Instance.new("UICorner", getBtn).CornerRadius = UDim.new(0, 5)
                    local getStroke = Instance.new("UIStroke", getBtn)
                    getStroke.Thickness = 1
                    getStroke.Color = Theme.AccentDark

                    getBtn.MouseEnter:Connect(function()
                        Tween(getBtn, nil, { BackgroundColor3 = Theme.CardHover })
                    end)
                    getBtn.MouseLeave:Connect(function()
                        Tween(getBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
                    end)

                    getBtn.MouseButton1Click:Connect(function()
                        task.spawn(function()
                            pcall(function()
                                local char = LocalPlayer.Character
                                local hrp = char and char:FindFirstChild("HumanoidRootPart")
                                local targetPos = item.Position
                                if hrp and targetPos then
                                    local originalCFrame = hrp.CFrame
                                    hrp.CFrame = CFrame.new(targetPos)
                                    task.wait(0.2)
                                    if fireproximityprompt then
                                        fireproximityprompt(item.Instance)
                                    else
                                        item.Instance:InputHoldBegin()
                                        task.wait(item.Instance.HoldDuration + 0.1)
                                        item.Instance:InputHoldEnd()
                                    end
                                    task.wait(0.1)
                                    hrp.CFrame = originalCFrame
                                end
                            end)
                        end)
                    end)

                    local farBtn = Instance.new("TextButton", frame)
                    farBtn.Size = UDim2.new(0, 30, 0, 22)
                    farBtn.Position = UDim2.new(1, -66, 0, 4)
                    farBtn.BackgroundColor3 = Theme.ToggleOff
                    farBtn.Text = "FAR"
                    farBtn.TextColor3 = Theme.Success
                    farBtn.Font = Enum.Font.GothamBold
                    farBtn.TextSize = 9
                    farBtn.AutoButtonColor = false
                    Instance.new("UICorner", farBtn).CornerRadius = UDim.new(0, 5)
                    local farStroke = Instance.new("UIStroke", farBtn)
                    farStroke.Thickness = 1
                    farStroke.Color = Theme.Success

                    farBtn.MouseEnter:Connect(function()
                        Tween(farBtn, nil, { BackgroundColor3 = Theme.CardHover })
                    end)
                    farBtn.MouseLeave:Connect(function()
                        Tween(farBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
                    end)

                    farBtn.MouseButton1Click:Connect(function()
                        task.spawn(function()
                            pcall(function()
                                local prompt = item.Instance
                                if not prompt or not prompt.Parent then return end
                                local oldDist = prompt.MaxActivationDistance
                                local oldLoS = prompt.RequiresLineOfSight
                                pcall(function() prompt.MaxActivationDistance = math.huge end)
                                pcall(function() prompt.RequiresLineOfSight = false end)
                                if fireproximityprompt then
                                    fireproximityprompt(prompt)
                                else
                                    prompt:InputHoldBegin()
                                    task.wait(prompt.HoldDuration + 0.1)
                                    prompt:InputHoldEnd()
                                end
                                task.wait(0.05)
                                pcall(function() prompt.MaxActivationDistance = oldDist end)
                                pcall(function() prompt.RequiresLineOfSight = oldLoS end)
                            end)
                        end)
                    end)
                end

                if item.Instance and item.Instance:IsA("TouchTransmitter") then
                    local part = item.Instance.Parent
                    if part and part:IsA("BasePart") then
                        local bringBtn = Instance.new("TextButton", frame)
                        bringBtn.Size = UDim2.new(0, 30, 0, 22)
                        bringBtn.Position = UDim2.new(1, -66, 0, 4)
                        bringBtn.BackgroundColor3 = Theme.ToggleOff
                        bringBtn.Text = "B"
                        bringBtn.TextColor3 = Theme.TextTitle
                        bringBtn.Font = Enum.Font.GothamBold
                        bringBtn.TextSize = 9
                        bringBtn.AutoButtonColor = false
                        Instance.new("UICorner", bringBtn).CornerRadius = UDim.new(0, 5)
                        local bringStroke = Instance.new("UIStroke", bringBtn)
                        bringStroke.Thickness = 1
                        bringStroke.Color = Theme.AccentLit

                        bringBtn.MouseEnter:Connect(function()
                            Tween(bringBtn, nil, { BackgroundColor3 = Theme.CardHover })
                        end)
                        bringBtn.MouseLeave:Connect(function()
                            Tween(bringBtn, nil,
                                {
                                    BackgroundColor3 = bringBtn:GetAttribute("Pinned") and Theme.Accent or
                                        Theme.ToggleOff
                                })
                        end)

                        bringBtn.MouseButton1Click:Connect(function()

                            local pinned = not bringBtn:GetAttribute("Pinned")
                            bringBtn:SetAttribute("Pinned", pinned)
                            bringBtn.BackgroundColor3 = pinned and Theme.Accent or Theme.ToggleOff
                            if pinned then
                                task.spawn(function()
                                    while bringBtn:GetAttribute("Pinned") and PH.Running and part and part.Parent do
                                        local char = LocalPlayer.Character
                                        local hrp = char and char:FindFirstChild("HumanoidRootPart")
                                        if hrp then
                                            part.CFrame = hrp.CFrame
                                            part.AssemblyLinearVelocity = Vector3.zero
                                        end
                                        task.wait()
                                    end
                                end)
                            end
                        end)
                    end
                end

                local stickBtn, stick0Btn
                if item.Instance:IsA("Model") then
                    local function MkStickBtn(text, xOffset, dist)
                        local btn = Instance.new("TextButton", frame)
                        btn.Size = UDim2.new(0, 30, 0, 22)
                        btn.Position = UDim2.new(1, xOffset, 0, 4)
                        btn.BackgroundColor3 = Theme.ToggleOff
                        btn.Text = text
                        btn.TextColor3 = Theme.TextTitle
                        btn.Font = Enum.Font.GothamBold
                        btn.TextSize = 9
                        btn.AutoButtonColor = false
                        Instance.new("UICorner", btn).CornerRadius = UDim.new(0, 5)
                        local stroke = Instance.new("UIStroke", btn)
                        stroke.Thickness = 1
                        stroke.Color = Theme.AccentLit

                        local function activeColor()
                            return (PH.Sticking_Target == item.Instance and PH.Sticking_Distance == dist)
                                and Theme.Accent or Theme.ToggleOff
                        end

                        btn.MouseEnter:Connect(function()
                            Tween(btn, nil, { BackgroundColor3 = Theme.CardHover })
                        end)
                        btn.MouseLeave:Connect(function()
                            Tween(btn, nil, { BackgroundColor3 = activeColor() })
                        end)

                        btn.MouseButton1Click:Connect(function()
                            if PH.Sticking_Target == item.Instance and PH.Sticking_Distance == dist then
                                PH.Sticking_Target = nil
                            else
                                PH.Sticking_Target = item.Instance
                                PH.Sticking_Distance = dist
                            end

                            pcall(RefreshAllPlayerCards)
                            if UpdatePlayerList then pcall(UpdatePlayerList) end
                        end)

                        btn.BackgroundColor3 = activeColor()
                        return btn
                    end

                    stickBtn = MkStickBtn("S", -98, -1)
                    stick0Btn = MkStickBtn("S0", -66, 0)
                end

                local tpBtn = Instance.new("TextButton", frame)
                tpBtn.Size = UDim2.new(0, 30, 0, 22)
                tpBtn.Position = UDim2.new(1, -34, 0, 4)
                tpBtn.BackgroundColor3 = Theme.ToggleOff
                tpBtn.Text = "TP"
                tpBtn.TextColor3 = Theme.Success
                tpBtn.Font = Enum.Font.GothamBold
                tpBtn.TextSize = 9
                tpBtn.AutoButtonColor = false
                Instance.new("UICorner", tpBtn).CornerRadius = UDim.new(0, 5)
                local tpStroke = Instance.new("UIStroke", tpBtn)
                tpStroke.Thickness = 1
                tpStroke.Color = Theme.Success

                tpBtn.MouseEnter:Connect(function()
                    Tween(tpBtn, nil, { BackgroundColor3 = Theme.CardHover })
                end)
                tpBtn.MouseLeave:Connect(function()
                    Tween(tpBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
                end)

                tpBtn.MouseButton1Click:Connect(function()
                    pcall(function()
                        local char = LocalPlayer.Character
                        local hrp = char and char:FindFirstChild("HumanoidRootPart")
                        local targetPos = item.Position
                        if hrp and targetPos then
                            hrp.CFrame = CFrame.new(targetPos + Vector3.new(0, 3, 0))
                        end
                    end)
                end)

                rowsTable[item.Instance] = {
                    Frame = frame,
                    Toggle = tgl,
                    Label = lbl,
                    StickBtn = stickBtn,
                    Stick0Btn = stick0Btn,
                }
            end

            local row = rowsTable[item.Instance]
            row.Frame.LayoutOrder = index
            local isOff = blacklistTable[item.Instance] == true
            row.Toggle.Text = isOff and "OFF" or "ON"
            local s = row.Toggle:FindFirstChildOfClass("UIStroke")
            if s then
                s.Color = isOff and Theme.Danger or Theme.AccentLit
            end
            row.Toggle.TextColor3 = isOff and Theme.TextDesc or Theme.AccentLit
            if row.Label then
                row.Label.Text = (item.DisplayName or item.Name) .. distStr
            end

            if row.StickBtn then
                row.StickBtn.BackgroundColor3 =
                    (PH.Sticking_Target == item.Instance and PH.Sticking_Distance == -1)
                    and Theme.Accent or Theme.ToggleOff
            end
            if row.Stick0Btn then
                row.Stick0Btn.BackgroundColor3 =
                    (PH.Sticking_Target == item.Instance and PH.Sticking_Distance == 0)
                    and Theme.Accent or Theme.ToggleOff
            end
        end
    end

    for inst, row in pairs(rowsTable) do
        if not currentInstances[inst] then
            pcall(function() row.Frame:Destroy() end)
            rowsTable[inst] = nil
        end
    end
end

task.spawn(function()
    while PH.Running do
        task.wait(2)
        if not PH.Running then break end

        local popupsVisible = false
        pcall(function()
            popupsVisible = (ESPPopups.NPC.Frame and ESPPopups.NPC.Frame.Visible)
                or (ESPPopups.Item.Frame and ESPPopups.Item.Frame.Visible)
                or (ESPPopups.Click.Frame and ESPPopups.Click.Frame.Visible)
                or (ESPPopups.Trigger.Frame and ESPPopups.Trigger.Frame.Visible)
                or false
        end)
        if not popupsVisible then continue end

        local tPopup = os.clock()
        local myChar = LocalPlayer.Character
        local myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
        local myPos = myHrp and myHrp.Position or
            (Workspace.CurrentCamera and Workspace.CurrentCamera.CFrame and Workspace.CurrentCamera.CFrame.Position)

        local function sortClosest(a, b)
            if not myPos then return false end
            local distA = a.Position and (a.Position - myPos).Magnitude or 999999
            local distB = b.Position and (b.Position - myPos).Magnitude or 999999
            return distA < distB
        end

        pcall(function()
            local items = {}
            for _, npc in ipairs(PH.NPCs) do
                if npc.Char and npc.Char.Name then
                    local root = npc.Root
                    local display = npc.Char.Name

                    if npc.Char.Parent and npc.Char.Parent.Name then
                        display = npc.Char.Name .. " (" .. npc.Char.Parent.Name .. ")"
                    end
                    table.insert(items, {
                        Name = npc.Char.Name,
                        Instance = npc.Char,
                        DisplayName = display,
                        Position = root and root.Position or npc.Char:GetPivot().Position
                    })
                end
            end
            if myPos then table.sort(items, sortClosest) end
            PH.UpdatePopupList(ESPPopups.NPC.List, ESPPopups.Rows.NPC, items, Config.NPC_ESP.Blacklist)
        end)

        pcall(function()
            local items = {}
            for prompt in pairs(PH._itemPromptCache) do
                if prompt.Parent then
                    local parent = prompt.Parent
                    if parent and parent:IsA("Attachment") then parent = parent.Parent end
                    local part = nil
                    if parent and parent:IsA("BasePart") then
                        part = parent
                    elseif parent then
                        part = (parent:IsA("Model") and parent.PrimaryPart) or parent:FindFirstChildWhichIsA("BasePart", true)
                    end

                    local nameText = prompt.ObjectText
                    if not nameText or nameText == "" then nameText = prompt.ActionText end
                    if not nameText or nameText == "" then nameText = parent.Name end

                    local display = nameText
                    if parent and parent ~= prompt.Parent then
                        local modelName = parent.Name
                        if modelName ~= nameText then
                            display = nameText .. " (" .. modelName .. ")"
                        end
                    elseif parent and parent.Parent then
                        display = nameText .. " (" .. parent.Parent.Name .. ")"
                    end

                    table.insert(items, {
                        Name = nameText,
                        Instance = prompt,
                        DisplayName = display,
                        Position = part and part.Position or
                            (parent and parent:GetPivot() and parent:GetPivot().Position)
                    })
                end
            end
            if myPos then table.sort(items, sortClosest) end
            PH.UpdatePopupList(ESPPopups.Item.List, ESPPopups.Rows.Item, items, Config.Item_ESP.Blacklist)
        end)

        pcall(function()
            local items = {}
            for cd in pairs(PH._clickDetCache) do
                if cd.Parent then
                    local parent = cd.Parent
                    if parent and parent:IsA("Attachment") then parent = parent.Parent end
                    local part = nil
                    if parent and parent:IsA("BasePart") then
                        part = parent
                    elseif parent then
                        part = (parent:IsA("Model") and parent.PrimaryPart) or parent:FindFirstChildWhichIsA("BasePart", true)
                    end

                    local nameText = parent.Name

                    local display = nameText
                    if parent and parent.Parent and parent.Parent.Name ~= nameText then
                        display = nameText .. " (" .. parent.Parent.Name .. ")"
                    end

                    table.insert(items, {
                        Name = nameText,
                        Instance = cd,
                        DisplayName = display,
                        Position = part and part.Position or
                            (parent and parent:GetPivot() and parent:GetPivot().Position)
                    })
                end
            end
            if myPos then table.sort(items, sortClosest) end
            PH.UpdatePopupList(ESPPopups.Click.List, ESPPopups.Rows.Click, items, Config.ClickItem_ESP.Blacklist)
        end)

        pcall(function()
            local items = {}
            for tt in pairs(PH._triggerCache) do
                if tt.Parent then
                    local part = tt.Parent
                    local nameText = part.Name

                    local display = nameText
                    if part.Parent and part.Parent ~= workspace then
                        display = nameText .. " (" .. part.Parent.Name .. ")"
                    end

                    table.insert(items, {
                        Name = nameText,
                        Instance = tt,
                        DisplayName = display,
                        Position = part.Position
                    })
                end
            end
            if myPos then table.sort(items, sortClosest) end
            PH.UpdatePopupList(ESPPopups.Trigger.List, ESPPopups.Rows.Trigger, items, Config.EventTrigger_ESP.Blacklist)
        end)

        if PH.PerfRecord then PH.PerfRecord("Popup_Lists", (os.clock() - tPopup) * 1000) end
    end
end)

local function GetToastHost()
    local gui = PH.ScreenGui

    local vp = workspace.CurrentCamera and workspace.CurrentCamera.ViewportSize or Vector2.new(1920, 1080)
    local target = UDim2.new(0, vp.X - 16 - 272, 0, vp.Y - 72 - 240)
    if PH._toastHost and PH._toastHost.Parent then
        PH._toastHost.Position = target
        return PH._toastHost
    end
    local host = Instance.new("Frame", gui)
    host.Name = "PH_Toasts"

    host.Size = UDim2.new(0, 272, 0, 240)
    host.Position = target
    host.BackgroundTransparency = 1
    host.ZIndex = 60

    local layout = Instance.new("UIListLayout", host)
    layout.Padding = UDim.new(0, 8)
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
    layout.VerticalAlignment = Enum.VerticalAlignment.Bottom

    PH._toastHost = host
    PH._toastOrder = 0
    PH._toastList = PH._toastList or {}
    PH._toastByTitle = PH._toastByTitle or {}
    return host
end

local function DismissToast(toast)
    if not toast or not toast.Parent then return end
    pcall(function()
        local scale = toast:FindFirstChildOfClass("UIScale")
        if scale then Tween(scale, nil, { Scale = 0.94 }) end
        Tween(toast, nil, { BackgroundTransparency = 1 })
    end)
    task.delay(0.16, function()
        if toast and toast.Parent then toast:Destroy() end
    end)
end

local function Notify(title, text, duration, color)
    pcall(function()
        local host = GetToastHost()
        local key = tostring(title or "")
        local accent = color or Theme.Accent

        local existing = PH._toastByTitle[key]
        if existing and existing.Parent then existing:Destroy() end

        PH._toastOrder = (PH._toastOrder or 0) + 1
        local toast = Instance.new("TextButton", host)
        toast.Name = "Toast"
        toast.Size = UDim2.new(1, 0, 0, 64)
        toast.BackgroundColor3 = Theme.PanelBg
        toast.BackgroundTransparency = 0
        toast.BorderSizePixel = 0
        toast.Text = ""
        toast.AutoButtonColor = false
        toast.ZIndex = 61
        toast.LayoutOrder = PH._toastOrder
        toast.ClipsDescendants = true
        Instance.new("UICorner", toast).CornerRadius = UDim.new(0, 10)

        local stroke = Instance.new("UIStroke", toast)
        stroke.Color = Theme.Border
        stroke.Thickness = 1

        local bar = Instance.new("Frame", toast)
        bar.Size = UDim2.new(0, 3, 1, -16)
        bar.Position = UDim2.new(0, 10, 0, 8)
        bar.BackgroundColor3 = accent
        bar.BorderSizePixel = 0
        Instance.new("UICorner", bar).CornerRadius = UDim.new(1, 0)

        local head = Instance.new("TextLabel", toast)
        head.Size = UDim2.new(1, -30, 0, 18)
        head.Position = UDim2.new(0, 20, 0, 8)
        head.BackgroundTransparency = 1
        head.Text = key
        head.TextColor3 = Theme.TextTitle
        head.Font = Enum.Font.GothamBold
        head.TextSize = 12
        head.TextXAlignment = Enum.TextXAlignment.Left
        head.TextTruncate = Enum.TextTruncate.AtEnd
        head.ZIndex = 62

        local body = Instance.new("TextLabel", toast)
        body.Size = UDim2.new(1, -30, 0, 30)
        body.Position = UDim2.new(0, 20, 0, 28)
        body.BackgroundTransparency = 1
        body.Text = tostring(text or "")
        body.TextColor3 = Theme.TextDesc
        body.Font = Enum.Font.Gotham
        body.TextSize = 11
        body.TextWrapped = true
        body.TextXAlignment = Enum.TextXAlignment.Left
        body.TextYAlignment = Enum.TextYAlignment.Top
        body.ZIndex = 62

        local scale = Instance.new("UIScale", toast)
        scale.Scale = 0.94
        task.defer(function()
            if toast.Parent then Tween(scale, nil, { Scale = 1 }) end
        end)

        PH._toastByTitle[key] = toast
        PH._toastList = PH._toastList or {}
        table.insert(PH._toastList, toast)

        while #PH._toastList > 4 do
            local oldest = table.remove(PH._toastList, 1)
            if oldest and oldest.Parent then oldest:Destroy() end
        end

        toast.MouseButton1Click:Connect(function() DismissToast(toast) end)
        task.delay(math.max(duration or 3, 1), function() DismissToast(toast) end)
    end)
end

getgenv().PenguinHub_Notify = Notify

PH.TargetPartLabel = nil
CreateSection(PH.Tab_Aim, "Player Aimbot")
CreateToggle(PH.Tab_Aim, "Enable Aimbot", Config.AimBot.Enabled, "Aim", nil)
CreateToggle(PH.Tab_Aim, "Cursor Aimbot", Config.AimBot.CursorAim, "Aim_CursorAim",
    function(v) Config.AimBot.CursorAim = v end)
CreateToggle(PH.Tab_Aim, "Show FOV Circle", Config.AimBot.ShowFOV, "Aim_ShowFOV", function(v) Config.AimBot.ShowFOV = v end)
CreateSlider(PH.Tab_Aim, "FOV Radius", 10, 800, Config.AimBot.FOV, function(v) Config.AimBot.FOV = v end, "Aim_FOV")
CreateSlider(PH.Tab_Aim, "Smoothing", 1, 100, (Config.AimBot.Smoothing or 0.15) * 100,
    function(v) Config.AimBot.Smoothing = v / 100 end, "Aim_Smooth")
CreateToggle(PH.Tab_Aim, "Visibility Check", Config.AimBot.VisibilityCheck, "Aim_VisibilityCheck",
    function(v) Config.AimBot.VisibilityCheck = v end)
CreateToggle(PH.Tab_Aim, "Team Check", Config.AimBot.TeamCheck, "Aim_TeamCheck", function(v) Config.AimBot.TeamCheck = v end)

CreateSection(PH.Tab_Aim, "NPC Aimbot")
CreateToggle(PH.Tab_Aim, "Enable NPC Aimbot", Config.NPC_Aim.Enabled, "NPCAim", nil)
CreateToggle(PH.Tab_Aim, "NPC Cursor Aimbot", Config.NPC_Aim.CursorAim, "NPCAim_CursorAim",
    function(v) Config.NPC_Aim.CursorAim = v end)
CreateToggle(PH.Tab_Aim, "Show NPC FOV circle", Config.NPC_Aim.ShowFOV, "NPCAim_ShowFOV",
    function(v) Config.NPC_Aim.ShowFOV = v end)
CreateToggle(PH.Tab_Aim, "NPC Visibility Check", Config.NPC_Aim.VisibilityCheck, "NPCAim_VisibilityCheck",
    function(v) Config.NPC_Aim.VisibilityCheck = v end)
CreateSlider(PH.Tab_Aim, "NPC FOV Radius", 10, 800, Config.NPC_Aim.FOV, function(v) Config.NPC_Aim.FOV = v end, "NPCAim_FOV")
CreateSlider(PH.Tab_Aim, "NPC Smoothing", 0, 100, Config.NPC_Aim.Smoothing * 100,
    function(v) Config.NPC_Aim.Smoothing = v / 100 end, "NPCAim_Smooth")

local _uniSec = CreateSection(PH.Tab_Aim, "Universal Settings")
local targetFrame = Instance.new("Frame", _uniSec)
targetFrame.Size = UDim2.new(1, 0, 0, 32)
targetFrame.BackgroundTransparency = 1
local targetLbl = Instance.new("TextLabel", targetFrame)
targetLbl.Size = UDim2.new(0.6, 0, 1, 0); targetLbl.Position = UDim2.new(0, 10, 0, 0); targetLbl.BackgroundTransparency = 1; targetLbl.Text =
    "Target: " .. Config.AimBot.TargetPart; targetLbl.TextColor3 = UI_TEXT_COLOR; targetLbl.TextXAlignment = Enum
    .TextXAlignment.Left; targetLbl.Font = Enum.Font.Gotham; targetLbl.TextSize = 11
PH.TargetPartLabel = targetLbl
local targetInfo = Instance.new("TextLabel", targetFrame)
targetInfo.Size = UDim2.new(0.35, 0, 1, 0); targetInfo.Position = UDim2.new(0.6, 0, 0, 0); targetInfo.BackgroundTransparency = 1; targetInfo.Text =
"V key to Swap"; targetInfo.TextColor3 = Theme.TextDesc; targetInfo.TextXAlignment = Enum.TextXAlignment.Center; targetInfo.Font =
    Enum.Font.GothamBold; targetInfo.TextSize = 10

CreateSection(PH.Tab_ESP, "Player ESP")
CreateToggle(PH.Tab_ESP, "Enable Player ESP", Config.ESP.Enabled, "ESP", nil)
CreateToggle(PH.Tab_ESP, "Show Box", Config.ESP.ShowBox, "ESP_ShowBox", function(v) Config.ESP.ShowBox = v end)
CreateToggle(PH.Tab_ESP, "Show Name", Config.ESP.ShowName, "ESP_ShowName", function(v) Config.ESP.ShowName = v end)
CreateToggle(PH.Tab_ESP, "Show Username", Config.ESP.ShowUser, "ESP_ShowUser", function(v) Config.ESP.ShowUser = v end)
CreateToggle(PH.Tab_ESP, "Show User ID", Config.ESP.ShowID, "ESP_ShowID", function(v) Config.ESP.ShowID = v end)
CreateToggle(PH.Tab_ESP, "Show Distance", Config.ESP.ShowDist, "ESP_ShowDist", function(v) Config.ESP.ShowDist = v end)
CreateToggle(PH.Tab_ESP, "Show Tracers", Config.ESP.ShowTracers, "ESP_ShowTracers",
    function(v) Config.ESP.ShowTracers = v end)
CreateToggle(PH.Tab_ESP, "Show Health Bar", Config.ESP.ShowHealth, "ESP_ShowHealth",
    function(v) Config.ESP.ShowHealth = v end)
CreateToggle(PH.Tab_ESP, "Ignore Teammates", Config.ESP.TeamCheck, "ESP_TeamCheck", function(v) Config.ESP.TeamCheck = v end)
CreateToggle(PH.Tab_ESP, "Use Team Color", Config.ESP.UseTeamColor, "ESP_UseTeamColor",
    function(v) Config.ESP.UseTeamColor = v end)
CreateSlider(PH.Tab_ESP, "Max Dist", 50, 15000, Config.ESP.MaxDistance, function(v) Config.ESP.MaxDistance = v end,
    "ESP_MaxDist")
CreateSlider(PH.Tab_ESP, "Player Transparency", 0, 100, Config.ESP.Transparency * 100,
    function(v) Config.ESP.Transparency = v / 100 end, "ESP_Trans")

CreateSection(PH.Tab_ESP, "Soiled ESP")
CreateToggle(PH.Tab_ESP, "Enable Soiled ESP", Config.Soiled_ESP.Enabled, "SoiledESP", nil)
CreateToggle(PH.Tab_ESP, "Show Soiled Name", Config.Soiled_ESP.ShowName, "Soiled_ShowName",
    function(v) Config.Soiled_ESP.ShowName = v end)
CreateToggle(PH.Tab_ESP, "Show Soiled Distance", Config.Soiled_ESP.ShowDist, "Soiled_ShowDist",
    function(v) Config.Soiled_ESP.ShowDist = v end)
CreateSlider(PH.Tab_ESP, "Soiled Max Dist", 10, 2000, Config.Soiled_ESP.MaxDistance,
    function(v) Config.Soiled_ESP.MaxDistance = v end, "Soiled_MaxDist")
CreateSlider(PH.Tab_ESP, "Soiled Transparency", 0, 100, Config.Soiled_ESP.Transparency * 100,
    function(v) Config.Soiled_ESP.Transparency = v / 100 end, "Soiled_Trans")
CreateSlider(PH.Tab_ESP, "Min Transparency", 0, 100, (Config.Soiled_ESP.MinTransparency or 0.7) * 100,
    function(v) Config.Soiled_ESP.MinTransparency = v / 100 end, "Soiled_MinTrans")

CreateSection(ESPPopups.NPC.Settings, "NPC Settings")
CreateToggle(ESPPopups.NPC.Settings, "Enable NPC ESP", Config.NPC_ESP.Enabled, "NPC_ESP", nil)
CreateToggle(ESPPopups.NPC.Settings, "NPC Box", Config.NPC_ESP.ShowBox, "NPC_ShowBox",
    function(v) Config.NPC_ESP.ShowBox = v end)
CreateToggle(ESPPopups.NPC.Settings, "NPC Health Bar", Config.NPC_ESP.ShowHealth, "NPC_ShowHealth",
    function(v) Config.NPC_ESP.ShowHealth = v end)
CreateToggle(ESPPopups.NPC.Settings, "NPC Name", Config.NPC_ESP.ShowName, "NPC_ShowName",
    function(v) Config.NPC_ESP.ShowName = v end)
CreateToggle(ESPPopups.NPC.Settings, "NPC Distance", Config.NPC_ESP.ShowDist, "NPC_ShowDist",
    function(v) Config.NPC_ESP.ShowDist = v end)
CreateToggle(ESPPopups.NPC.Settings, "Detect Movement", Config.NPC_ESP.DetectNonHumanoidMovement, "NPC_DetectMovement",
    function(v) Config.NPC_ESP.DetectNonHumanoidMovement = v end)
CreateToggle(ESPPopups.NPC.Settings, "Detect Animator", Config.NPC_ESP.DetectNonHumanoidAnimator, "NPC_DetectAnimator",
    function(v) Config.NPC_ESP.DetectNonHumanoidAnimator = v end)
CreateSlider(ESPPopups.NPC.Settings, "NPC Max Dist", 50, 15000, Config.NPC_ESP.MaxDistance,
    function(v) Config.NPC_ESP.MaxDistance = v end, "NPC_MaxDist")
CreateSlider(ESPPopups.NPC.Settings, "NPC Transparency", 0, 100, Config.NPC_ESP.Transparency * 100,
    function(v) Config.NPC_ESP.Transparency = v / 100 end, "NPC_Trans")

CreateSection(ESPPopups.Item.Settings, "Item Settings")
CreateToggle(ESPPopups.Item.Settings, "Enable Item ESP", Config.Item_ESP.Enabled, "ItemESP", nil)
CreateToggle(ESPPopups.Item.Settings, "Show Item Name", Config.Item_ESP.ShowName, "Item_ShowName",
    function(v) Config.Item_ESP.ShowName = v end)
CreateToggle(ESPPopups.Item.Settings, "Show Item Distance", Config.Item_ESP.ShowDist, "Item_ShowDist",
    function(v) Config.Item_ESP.ShowDist = v end)
CreateSlider(ESPPopups.Item.Settings, "Item Max Dist", 10, 2000, Config.Item_ESP.MaxDistance,
    function(v) Config.Item_ESP.MaxDistance = v end, "Item_MaxDist")
CreateSlider(ESPPopups.Item.Settings, "Item Transparency", 0, 100, Config.Item_ESP.Transparency * 100,
    function(v) Config.Item_ESP.Transparency = v / 100 end, "Item_Trans")

CreateButton(ESPPopups.Item.Settings, "Auto Pickup All Items", nil, function()
    task.spawn(function()
        pcall(function()
            local lplr = game:GetService("Players").LocalPlayer
            local root = lplr.Character and lplr.Character:FindFirstChild("HumanoidRootPart")
            if not root then return end

            for prompt in pairs(PH._itemPromptCache) do
                if prompt.Parent and not Config.Item_ESP.Blacklist[prompt] then
                    local parent = prompt.Parent
                    if parent and parent:IsA("Attachment") then parent = parent.Parent end
                    local part = nil
                    if parent and parent:IsA("BasePart") then
                        part = parent
                    elseif parent then
                        part = (parent:IsA("Model") and parent.PrimaryPart) or parent:FindFirstChildWhichIsA("BasePart", true)
                    end

                    if part then
                        root.CFrame = part.CFrame
                        task.wait(0.2)
                        if fireproximityprompt then
                            fireproximityprompt(prompt)
                        else
                            prompt:InputHoldBegin()
                            task.wait(prompt.HoldDuration + 0.1)
                            prompt:InputHoldEnd()
                        end
                        task.wait(0.1)
                    end
                end
            end
        end)
    end)
end)

CreateSection(ESPPopups.Click.Settings, "Click Settings")
CreateToggle(ESPPopups.Click.Settings, "Enable Click ESP", Config.ClickItem_ESP.Enabled, "ClickESP", nil)
CreateToggle(ESPPopups.Click.Settings, "Show Click Name", Config.ClickItem_ESP.ShowName, "Click_ShowName",
    function(v) Config.ClickItem_ESP.ShowName = v end)
CreateToggle(ESPPopups.Click.Settings, "Show Click Distance", Config.ClickItem_ESP.ShowDist, "Click_ShowDist",
    function(v) Config.ClickItem_ESP.ShowDist = v end)
CreateSlider(ESPPopups.Click.Settings, "Click Max Dist", 10, 2000, Config.ClickItem_ESP.MaxDistance,
    function(v) Config.ClickItem_ESP.MaxDistance = v end, "Click_MaxDist")
CreateSlider(ESPPopups.Click.Settings, "Click Transparency", 0, 100, Config.ClickItem_ESP.Transparency * 100,
    function(v) Config.ClickItem_ESP.Transparency = v / 100 end, "Click_Trans")

CreateSection(ESPPopups.Trigger.Settings, "Trigger Settings")
CreateToggle(ESPPopups.Trigger.Settings, "Enable Trigger ESP", Config.EventTrigger_ESP.Enabled, "EventTriggerESP", nil)
CreateToggle(ESPPopups.Trigger.Settings, "Show Trigger Name", Config.EventTrigger_ESP.ShowName, "Trigger_ShowName",
    function(v) Config.EventTrigger_ESP.ShowName = v end)
CreateToggle(ESPPopups.Trigger.Settings, "Show Trigger Distance", Config.EventTrigger_ESP.ShowDist, "Trigger_ShowDist",
    function(v) Config.EventTrigger_ESP.ShowDist = v end)
CreateSlider(ESPPopups.Trigger.Settings, "Trigger Max Dist", 10, 2000, Config.EventTrigger_ESP.MaxDistance,
    function(v) Config.EventTrigger_ESP.MaxDistance = v end, "Trigger_MaxDist")
CreateSlider(ESPPopups.Trigger.Settings, "Trigger Transparency", 0, 100, Config.EventTrigger_ESP.Transparency * 100,
    function(v) Config.EventTrigger_ESP.Transparency = v / 100 end, "Trigger_Trans")

do
    local existing = PH.Tab_Players.Container:FindFirstChildOfClass("UIListLayout")
    if not existing then
        local cl = Instance.new("UIListLayout", PH.Tab_Players.Container)
        cl.Padding = UDim.new(0, 5)
        cl.SortOrder = Enum.SortOrder.LayoutOrder
        local cp = Instance.new("UIPadding", PH.Tab_Players.Container)
        cp.PaddingTop = UDim.new(0, 4)
        cp.PaddingLeft = UDim.new(0, 4)
        cp.PaddingRight = UDim.new(0, 4)
    end
end

PH.SearchBar = Instance.new("TextBox", PH.Tab_Players.Container)
PH.SearchBar.LayoutOrder = 1
PH.SearchBar.Size = UDim2.new(1, -8, 0, 28)
PH.SearchBar.BackgroundColor3 = UI_ACCENT_2
PH.SearchBar.Text = ""
PH.SearchBar.PlaceholderText = "Search player..."
PH.SearchBar.TextColor3 = UI_TEXT_COLOR
PH.SearchBar.PlaceholderColor3 = Theme.TextDesc
PH.SearchBar.Font = Enum.Font.Gotham
PH.SearchBar.TextSize = 11
Instance.new("UICorner", PH.SearchBar).CornerRadius = UDim.new(0, 4)

PH.BulkFrame = Instance.new("Frame", PH.Tab_Players.Container)
PH.BulkFrame.LayoutOrder = 2
PH.BulkFrame.Size = UDim2.new(1, -8, 0, 28)
PH.BulkFrame.BackgroundTransparency = 1
PH.EnAll = Instance.new("TextButton", PH.BulkFrame)
PH.EnAll.Size = UDim2.new(0.48, 0, 1, 0)
PH.EnAll.BackgroundColor3 = Theme.ToggleOff
PH.EnAll.Text = "Show all"
PH.EnAll.TextColor3 = UI_TEXT_COLOR
PH.EnAll.Font = Enum.Font.GothamBold
PH.EnAll.TextSize = 10
Instance.new("UICorner", PH.EnAll).CornerRadius = UDim.new(0, 4)
local enStroke = Instance.new("UIStroke", PH.EnAll)
enStroke.Color = Theme.Success
enStroke.Thickness = 1

PH.DisAll = Instance.new("TextButton", PH.BulkFrame)
PH.DisAll.Size = UDim2.new(0.48, 0, 1, 0)
PH.DisAll.Position = UDim2.new(0.52, 0, 0, 0)
PH.DisAll.BackgroundColor3 = Theme.ToggleOff
PH.DisAll.Text = "Hide all"
PH.DisAll.TextColor3 = UI_TEXT_COLOR
PH.DisAll.Font = Enum.Font.GothamBold
PH.DisAll.TextSize = 10
Instance.new("UICorner", PH.DisAll).CornerRadius = UDim.new(0, 4)
local disStroke = Instance.new("UIStroke", PH.DisAll)
disStroke.Color = Theme.Danger
disStroke.Thickness = 1

PH.EnAll.MouseEnter:Connect(function()
    Tween(PH.EnAll, nil, { BackgroundColor3 = Theme.ToggleOff })
end)
PH.EnAll.MouseLeave:Connect(function()
    Tween(PH.EnAll, nil, { BackgroundColor3 = Theme.ToggleOff })
end)

PH.DisAll.MouseEnter:Connect(function()
    Tween(PH.DisAll, nil, { BackgroundColor3 = Theme.ToggleOff })
end)
PH.DisAll.MouseLeave:Connect(function()
    Tween(PH.DisAll, nil, { BackgroundColor3 = Theme.ToggleOff })
end)

PH.PlayerScroll = Instance.new("Frame", PH.Tab_Players.Container)
PH.PlayerScroll.LayoutOrder = 3
PH.PlayerScroll.Size = UDim2.new(1, -8, 0, 0)
PH.PlayerScroll.BackgroundTransparency = 1
PH.PlayerScroll.AutomaticSize = Enum.AutomaticSize.Y
PH.PlayerLayout = Instance.new("UIListLayout", PH.PlayerScroll)
PH.PlayerLayout.Padding = UDim.new(0, 4)

function PH.AddPlayerCard(p)
    if p == LocalPlayer then return end
    if PH.PlayerScroll:FindFirstChild("Card_" .. p.UserId) then return end
    local uidStr = tostring(p.UserId)
    Config.ESP.PlayerVisibility[uidStr] = true

    local f = Instance.new("Frame", PH.PlayerScroll)
    f.Name = "Card_" .. p.UserId
    f.Size = UDim2.new(1, -5, 0, 70)
    f.BackgroundColor3 = UI_ACCENT_3
    Instance.new("UICorner", f).CornerRadius = UDim.new(0, 6)

    local icon = Instance.new("ImageLabel", f)
    icon.Size = UDim2.new(0, 50, 0, 50)
    icon.Position = UDim2.new(0, 8, 0.5, -25)
    icon.BackgroundColor3 = UI_ACCENT_2
    Instance.new("UICorner", icon).CornerRadius = UDim.new(1, 0)
    task.spawn(function()
        pcall(function()
            icon.Image = Players:GetUserThumbnailAsync(p.UserId, Enum.ThumbnailType.AvatarBust,
                Enum.ThumbnailSize.Size100x100)
        end)
    end)

    local info = Instance.new("TextLabel", f)
    info.Size = UDim2.new(0, 130, 1, 0)
    info.Position = UDim2.new(0, 64, 0, 0)
    info.BackgroundTransparency = 1
    info.Text = string.format("%s\n@%s\nID: %s", p.DisplayName, p.Name, p.UserId)
    info.TextColor3 = UI_TEXT_COLOR
    info.TextXAlignment = Enum.TextXAlignment.Left
    info.Font = Enum.Font.Gotham
    info.TextSize = 9

    local btnArea = Instance.new("Frame", f)
    btnArea.Size = UDim2.new(0, 270, 0, 56)
    btnArea.Position = UDim2.new(1, -275, 0.5, -28)
    btnArea.BackgroundTransparency = 1
    local btnList = Instance.new("UIListLayout", btnArea)
    btnList.FillDirection = Enum.FillDirection.Vertical
    btnList.VerticalAlignment = Enum.VerticalAlignment.Center
    btnList.Padding = UDim.new(0, 4)

    local btnRow1 = Instance.new("Frame", btnArea)
    btnRow1.Size = UDim2.new(1, 0, 0, 26)
    btnRow1.BackgroundTransparency = 1
    local row1Layout = Instance.new("UIListLayout", btnRow1)
    row1Layout.FillDirection = Enum.FillDirection.Horizontal
    row1Layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
    row1Layout.Padding = UDim.new(0, 3)

    local btnRow2 = Instance.new("Frame", btnArea)
    btnRow2.Size = UDim2.new(1, 0, 0, 26)
    btnRow2.BackgroundTransparency = 1
    local row2Layout = Instance.new("UIListLayout", btnRow2)
    row2Layout.FillDirection = Enum.FillDirection.Horizontal
    row2Layout.HorizontalAlignment = Enum.HorizontalAlignment.Right
    row2Layout.Padding = UDim.new(0, 3)

    local function MkBtn(t, c, cb, row)
        local b = Instance.new("TextButton", row)

        local w = 26
        local len = utf8.len(t) or #t
        if len > 3 then
            w = 40
        elseif len > 1 then
            w = 32
        end

        b.Size = UDim2.new(0, w, 0, 26)
        b.BackgroundColor3 = c
        b.Text = t
        b.TextColor3 = UI_TEXT_COLOR
        b.Font = Enum.Font.GothamBold
        b.TextSize = 9
        b.AutoButtonColor = false
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 4)
        b.MouseButton1Click:Connect(cb)
        return b
    end

    MkBtn("/w", UI_ACCENT_3, function() if setclipboard then setclipboard("/w " .. p.DisplayName .. " ") end end, btnRow1)
    MkBtn("N", UI_ACCENT_3, function() if setclipboard then setclipboard(p.Name) end end, btnRow1)
    MkBtn("ID", UI_ACCENT_3,
        function() if setclipboard then setclipboard("https://www.roblox.com/users/" .. tostring(p.UserId) .. "/profile") end end,
        btnRow1)
    MkBtn("TP", UI_ACCENT, function()
        pcall(function()
            if p.Character and p.Character:FindFirstChild("HumanoidRootPart") and LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart") then
                LocalPlayer.Character.HumanoidRootPart.CFrame = p.Character.HumanoidRootPart.CFrame * CFrame.new(0, 2, 3)
            end
        end)
    end)

    local sBtn = MkBtn("S", UI_ACCENT_3, function() end, btnRow1)
    local s0Btn = MkBtn("S0", UI_ACCENT_3, function() end, btnRow1)
    local fllwBtn = MkBtn("F", UI_ACCENT_3, function() end, btnRow1)
    local specBtn = MkBtn("SP", UI_ACCENT_3, function() end, btnRow1)
    local earBtn = MkBtn("EAR", UI_ACCENT_3, function() end, btnRow1)

    local tBtn = MkBtn("V", Color3.fromRGB(50, 50, 60), function() end, btnRow2)
    tBtn.Name = "Toggle"
    tBtn.MouseButton1Click:Connect(function()
        Config.ESP.PlayerVisibility[uidStr] = not Config.ESP.PlayerVisibility[uidStr]
        tBtn.BackgroundColor3 = Config.ESP.PlayerVisibility[uidStr] and UI_ACCENT or Color3.fromRGB(50, 50, 60)
    end)

    local function UpdateStickStatus()
        sBtn.BackgroundColor3 = (PH.Sticking_Target == p and PH.Sticking_Distance == -1) and UI_ACCENT or UI_ACCENT_3
        s0Btn.BackgroundColor3 = (PH.Sticking_Target == p and PH.Sticking_Distance == 0) and UI_ACCENT or UI_ACCENT_3
        fllwBtn.BackgroundColor3 = (PH.Follow_Target == p) and Color3.fromRGB(0, 200, 255) or UI_ACCENT_3
        specBtn.BackgroundColor3 = (PH.Spectating_Target == p) and Color3.fromRGB(0, 200, 255) or UI_ACCENT_3
        earBtn.BackgroundColor3 = AudioState.WiretappedPlayers[p] and Color3.fromRGB(0, 200, 255) or UI_ACCENT_3
    end
    PH.PlayerCardUpdates[p] = UpdateStickStatus

    earBtn.MouseButton1Click:Connect(function()
        AudioState.WiretappedPlayers[p] = not AudioState.WiretappedPlayers[p]
        pcall(AudioState.UpdateWiretaps)
        RefreshAllPlayerCards()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    sBtn.MouseButton1Click:Connect(function()
        if PH.Sticking_Target == p and PH.Sticking_Distance == -1 then
            PH.Sticking_Target = nil
        else
            PH.Sticking_Target = p
            PH.Sticking_Distance = -1
        end
        RefreshAllPlayerCards()
    end)

    s0Btn.MouseButton1Click:Connect(function()
        if PH.Sticking_Target == p and PH.Sticking_Distance == 0 then
            PH.Sticking_Target = nil
        else
            PH.Sticking_Target = p
            PH.Sticking_Distance = 0
        end
        RefreshAllPlayerCards()
    end)

    fllwBtn.MouseButton1Click:Connect(function()
        if PH.Follow_Target == p then
            PH.Follow_Target = nil
        else
            PH.Follow_Target = p
        end
        RefreshAllPlayerCards()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    specBtn.MouseButton1Click:Connect(function()
        if PH.Spectating_Target == p then
            PH.Spectating_Target = nil
            pcall(function()
                Camera.CameraSubject = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
            end)
        else
            PH.Spectating_Target = p
            pcall(function()
                if p.Character and p.Character:FindFirstChildOfClass("Humanoid") then
                    Camera.CameraSubject = p.Character:FindFirstChildOfClass("Humanoid")
                end
            end)
        end
        RefreshAllPlayerCards()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local aBtn = MkBtn("ADM", PH.AdminPlayers[tostring(p.UserId)] and Color3.fromRGB(255, 0, 0) or UI_ACCENT_3, function() end,
        btnRow2)
    aBtn.MouseButton1Click:Connect(function()
        local id = tostring(p.UserId)
        if PH.AdminPlayers[id] then
            PH.AdminPlayers[id] = nil
            aBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.AdminPlayers[id] = {
                Name = p.Name,
                DisplayName = p.DisplayName
            }
            aBtn.BackgroundColor3 = Color3.fromRGB(255, 0, 0)
        end
        SaveAdminList()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local fBtn = MkBtn("GIRL", PH.FemalePlayers[tostring(p.UserId)] and Color3.fromRGB(255, 105, 180) or UI_ACCENT_3,
        function() end, btnRow2)
    fBtn.MouseButton1Click:Connect(function()
        local id = tostring(p.UserId)
        if PH.FemalePlayers[id] then
            PH.FemalePlayers[id] = nil
            fBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.FemalePlayers[id] = {
                Name = p.Name,
                DisplayName = p.DisplayName
            }
            fBtn.BackgroundColor3 = Color3.fromRGB(255, 105, 180)
        end
        SaveFemaleList()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local mBtn = MkBtn("BOY", PH.MalePlayers[tostring(p.UserId)] and Color3.fromRGB(80, 170, 255) or UI_ACCENT_3,
        function() end, btnRow2)
    mBtn.MouseButton1Click:Connect(function()
        local id = tostring(p.UserId)
        if PH.MalePlayers[id] then
            PH.MalePlayers[id] = nil
            mBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.MalePlayers[id] = {
                Name = p.Name,
                DisplayName = p.DisplayName
            }
            mBtn.BackgroundColor3 = Color3.fromRGB(80, 170, 255)
        end
        SaveMaleList()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local hBtn = MkBtn("H", PH.HackerPlayers[tostring(p.UserId)] and Color3.fromRGB(255, 255, 0) or UI_ACCENT_3,
        function() end, btnRow2)
    hBtn.MouseButton1Click:Connect(function()
        local id = tostring(p.UserId)
        if PH.HackerPlayers[id] then
            PH.HackerPlayers[id] = nil
            hBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.HackerPlayers[id] = {
                Name = p.Name,
                DisplayName = p.DisplayName
            }
            hBtn.BackgroundColor3 = Color3.fromRGB(255, 255, 0)
        end
        SaveHackerList()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local cfBtn = MkBtn("F", PH.CustomFriends[tostring(p.UserId)] and Color3.fromRGB(0, 200, 100) or UI_ACCENT_3,
        function() end, btnRow2)
    cfBtn.MouseButton1Click:Connect(function()
        local id = tostring(p.UserId)
        if PH.CustomFriends[id] then
            PH.CustomFriends[id] = nil
            cfBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.CustomFriends[id] = {
                Name = p.Name,
                DisplayName = p.DisplayName
            }
            cfBtn.BackgroundColor3 = Color3.fromRGB(0, 200, 100)
        end
        SaveFriendList()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local dBtn = MkBtn("D", PH.DeletedFriends[tostring(p.UserId)] and Color3.fromRGB(255, 140, 0) or UI_ACCENT_3,
        function() end, btnRow2)
    dBtn.MouseButton1Click:Connect(function()
        local id = tostring(p.UserId)
        if PH.DeletedFriends[id] then
            PH.DeletedFriends[id] = nil
            dBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.DeletedFriends[id] = {
                Name = p.Name,
                DisplayName = p.DisplayName
            }
            dBtn.BackgroundColor3 = Color3.fromRGB(255, 140, 0)
        end
        SaveDeletedList()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local tmpBtn = MkBtn("TEMP", PH.TempFriends[tostring(p.UserId)] and Color3.fromRGB(120, 255, 120) or UI_ACCENT_3,
        function() end, btnRow2)
    tmpBtn.MouseButton1Click:Connect(function()
        local id = tostring(p.UserId)
        if PH.TempFriends[id] then
            PH.TempFriends[id] = nil
            tmpBtn.BackgroundColor3 = UI_ACCENT_3
        else
            PH.TempFriends[id] = {
                Name = p.Name,
                DisplayName = p.DisplayName
            }
            tmpBtn.BackgroundColor3 = Color3.fromRGB(120, 255, 120)
        end

        if UpdatePlayerList then UpdatePlayerList() end
    end)

    local txt = PH.SearchBar.Text:lower()
    if txt ~= "" then
        f.Visible = string.find(p.Name:lower(), txt) ~= nil or string.find(p.DisplayName:lower(), txt) ~= nil
    end
end

ChatSearchBar = Instance.new("TextBox", PH.Tab_Logs.Container)
ChatSearchBar.LayoutOrder = 0
ChatSearchBar.Size = UDim2.new(1, -8, 0, 28)
ChatSearchBar.BackgroundColor3 = Theme.Inset
ChatSearchBar.Text = ""
ChatSearchBar.PlaceholderText = "Search player or message..."
ChatSearchBar.TextColor3 = UI_TEXT_COLOR
ChatSearchBar.PlaceholderColor3 = Theme.TextMuted
ChatSearchBar.Font = Theme.Font.Ui
ChatSearchBar.TextSize = Theme.SizeBody
ChatSearchBar.ClearTextOnFocus = false
Instance.new("UICorner", ChatSearchBar).CornerRadius = UDim.new(0, 6)

LogList = Instance.new("Frame", PH.Tab_Logs.Container)
LogList.Size = UDim2.new(1, 0, 0, 0)
LogList.BackgroundTransparency = 1
LogList.AutomaticSize = Enum.AutomaticSize.Y
local LogLayout = Instance.new("UIListLayout", LogList)
LogLayout.Padding = UDim.new(0, 4)

ChatlogList = LogList

ChatlogList = LogList

FilterChatlog = function()
    local q = ChatSearchBar.Text:lower()
    for _, f in pairs(LogList:GetChildren()) do
        if not f:IsA("Frame") then continue end
        if f.Name == "ChatlogEntry" then
            local matches = q == ""
                or (f:GetAttribute("SenderName") or ""):find(q, 1, true) ~= nil
                or (f:GetAttribute("SenderDisplay") or ""):find(q, 1, true) ~= nil
                or (f:GetAttribute("MessageText") or ""):find(q, 1, true) ~= nil
            f.Visible = matches
        elseif f.Name == "LogEntry" then
            local matches = q == ""
                or (f:GetAttribute("NameText") or ""):find(q, 1, true) ~= nil
                or (f:GetAttribute("UserId") or ""):find(q, 1, true) ~= nil
            f.Visible = matches
        end
    end
end
ChatSearchBar:GetPropertyChangedSignal("Text"):Connect(function()
    FilterChatlog()
end)

local function PopulateLogs()
    local loggedIds = {}
    for _, child in pairs(LogList:GetChildren()) do
        if child:IsA("Frame") and child.Name == "LogEntry" then
            local uId = child:GetAttribute("UserId")
            if uId then loggedIds[tostring(uId)] = true end
        end
    end

    for _, p in ipairs(Players:GetPlayers()) do
        if p ~= LocalPlayer and not loggedIds[tostring(p.UserId)] then
            AddLog(p, "JOINED")
        end
    end
end
PopulateLogs()

task.delay(3, function()
    if PH.Running then PopulateLogs() end
end)

PH.ApiUrl = function(path)
    local host = tostring((Config.Server and Config.Server.ProxyHost) or "")
    host = host:gsub("^%s+", ""):gsub("%s+$", "")

    if host == "" then
        return "https://games.roblox.com" .. path, false
    end

    local token = host:match("[?&]token=([^&%s]+)")
    host = host:gsub("%?.*$", ""):gsub("/+$", "")
    if not host:match("^https?://") then
        host = "https://" .. host
    end

    local url = host .. path
    if token then
        url = url .. (url:find("?", 1, true) and "&" or "?") .. "token=" .. token
    end
    return url, true
end

PH.HttpJson = function(url)

    local requester = request or http_request or (syn and syn.request)
    if requester then
        local ok, res = pcall(requester, { Url = url, Method = "GET" })
        if ok and type(res) == "table" then
            local status = tonumber(res.StatusCode or res.Status) or 0
            local decoded
            pcall(function() decoded = HttpService:JSONDecode(tostring(res.Body or "")) end)

            if decoded and decoded.data then return decoded, status end

            if decoded and decoded.proxyError then
                return nil, -1, tostring(decoded.proxyError)
            end

            if status == 429 then return nil, 429 end

            if decoded and decoded.errors then
                local first = decoded.errors[1]
                local msg = first and tostring(first.message or "") or ""
                if msg == "" then msg = "blocked or rate limited" end
                return nil, status, msg
            end

            return nil, status
        end
    end

    if not url:find("games.roblox.com", 1, true) then
        local ok, res = pcall(function() return game:HttpGet(url) end)
        if ok and type(res) == "string" and #res > 0 then
            local decoded
            pcall(function() decoded = HttpService:JSONDecode(res) end)
            if decoded and decoded.data then return decoded, 200 end
            if decoded and decoded.proxyError then return nil, -1, tostring(decoded.proxyError) end
            return nil, -2
        end
    end

    return nil, 0
end

PH.GetJoinPlaceId = function()
    if PH.CachedJoinPlaceId then return PH.CachedJoinPlaceId end

    local proxied = tostring((Config.Server and Config.Server.ProxyHost) or ""):gsub("%s", "") ~= ""

    if proxied then
        local body = PH.HttpJson(PH.ApiUrl("/v1/games?universeIds=" .. tostring(game.GameId)))
        local entry = body and body.data and body.data[1]
        local root = entry and tonumber(entry.rootPlaceId)
        if root then
            PH.CachedJoinPlaceId = root
            return root
        end
    end

    return game.PlaceId
end

task.spawn(function()
    task.wait(4)
    if tostring((Config.Server and Config.Server.ProxyHost) or ""):gsub("%s", "") ~= "" then
        pcall(PH.GetJoinPlaceId)
    end
end)

PH.FetchServerPage = function(sortOrder, cursor)
    local path = "/v1/games/" .. tostring(PH.GetJoinPlaceId())
        .. "/servers/Public?sortOrder=" .. tostring(sortOrder) .. "&limit=100"
    if cursor and cursor ~= "" then
        path = path .. "&cursor=" .. HttpService:UrlEncode(cursor)
    end

    local url = PH.ApiUrl(path)
    local body, status, detail = PH.HttpJson(url)
    if not body then return nil, nil, status, detail end

    local out = {}
    for _, v in ipairs(body.data) do
        if type(v) == "table" and v.id then
            out[#out + 1] = v
        end
    end
    return out, body.nextPageCursor, status
end

function PH.ServerHop()
    local jobId = game.JobId
    local candidates = {}

    local servers, _, status = nil, nil, nil

    local sc = PH.ServerCache
    local scOk = sc and type(sc.Servers) == "table" and #sc.Servers > 0
        and sc.PlaceId == PH.GetJoinPlaceId()
        and (os.clock() - (sc.At or 0)) < 300
    if scOk then
        servers = sc.Servers
    else
        servers, _, status = PH.FetchServerPage("Asc", nil)
    end

    for _, v in ipairs(servers or {}) do
        if v.maxPlayers and v.playing and v.maxPlayers > v.playing and v.id ~= jobId then
            if not (PH.RedList and PH.RedList[v.id]) then
                candidates[#candidates + 1] = v.id
            end
        end
    end

    if #candidates > 0 then
        local ok, err = pcall(TeleportService.TeleportToPlaceInstance, TeleportService,
            PH.GetJoinPlaceId(), candidates[math.random(1, #candidates)], LocalPlayer)
        if not ok and Notify then Notify("Server Hop", "Teleport failed: " .. tostring(err), 3) end
    elseif status == 429 then
        if Notify then Notify("Server Hop", "Rate limited (429). Wait ~60s.", 3) end
    else
        if Notify then Notify("Server Hop", "No suitable servers (full, blacklisted, or API unreachable)", 3) end
    end
end

CreateSection(PH.Tab_Server, "Server Utilities")
CreateButton(PH.Tab_Server, "Server Hop (Join Different)", Theme.AccentLit, function()
    PH.ServerHop()
end)
CreateButton(PH.Tab_Server, "Rejoin Server", Color3.fromRGB(127, 75, 0), function()
    local ok, err = pcall(TeleportService.TeleportToPlaceInstance, TeleportService, game.PlaceId, game.JobId, LocalPlayer)
    if not ok and Notify then Notify("Rejoin", "Teleport failed: " .. tostring(err), 3) end
end)

do
    local section = CreateSection(PH.Tab_Server, "Server Browser")
    local MAX_ROWS = 60

    local cache = {}
    local rows = {}
    local sortMode = "Most Players"
    local hideFull = true
    local fetching = false
    local listFrame

    local statusLbl = PH.Tab_Server.CreateLabel("Starting up ...")

    local function render()
        if not listFrame then return end
        local myJob = game.JobId

        local list = {}
        for _, v in ipairs(cache) do
            local playing, maxPlayers = v.playing or 0, v.maxPlayers or 0
            local isFull = playing >= maxPlayers and maxPlayers > 0
            local blacklisted = PH.RedList and PH.RedList[v.id]
            if v.id ~= myJob and not blacklisted and not (hideFull and isFull) then
                list[#list + 1] = v
            end
        end

        table.sort(list, function(a, b)
            if sortMode == "Fewest Players" then
                return (a.playing or 0) < (b.playing or 0)
            elseif sortMode == "Lowest Ping" then
                return (a.ping or math.huge) < (b.ping or math.huge)
            end
            return (a.playing or 0) > (b.playing or 0)
        end)

        for i = 1, math.min(#list, MAX_ROWS) do
            local v = list[i]
            local row = rows[i]

            if not row then
                local frame = Instance.new("Frame", listFrame)
                frame.Size = UDim2.new(1, -4, 0, 26)
                frame.BackgroundColor3 = Theme.Card
                frame.BorderSizePixel = 0
                Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 4)

                local lbl = Instance.new("TextLabel", frame)
                lbl.Size = UDim2.new(1, -50, 1, 0)
                lbl.Position = UDim2.new(0, 6, 0, 0)
                lbl.BackgroundTransparency = 1
                lbl.TextColor3 = Theme.TextTitle
                lbl.Font = Enum.Font.Gotham
                lbl.TextSize = 10
                lbl.TextXAlignment = Enum.TextXAlignment.Left
                lbl.TextTruncate = Enum.TextTruncate.AtEnd

                local joinBtn = Instance.new("TextButton", frame)
                joinBtn.Size = UDim2.new(0, 40, 0, 20)
                joinBtn.Position = UDim2.new(1, -44, 0.5, -10)
                joinBtn.BackgroundColor3 = Theme.ToggleOff
                joinBtn.Text = "JOIN"
                joinBtn.TextColor3 = Theme.TextTitle
                joinBtn.Font = Enum.Font.GothamBold
                joinBtn.TextSize = 9
                joinBtn.AutoButtonColor = false
                Instance.new("UICorner", joinBtn).CornerRadius = UDim.new(0, 4)
                local joinStroke = Instance.new("UIStroke", joinBtn)
                joinStroke.Color = Theme.AccentLit
                joinStroke.Thickness = 1

                joinBtn.MouseEnter:Connect(function()
                    Tween(joinBtn, nil, { BackgroundColor3 = Theme.CardHover })
                end)
                joinBtn.MouseLeave:Connect(function()
                    Tween(joinBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
                end)

                row = { Frame = frame, Label = lbl, JoinBtn = joinBtn, JobId = nil }
                rows[i] = row

                joinBtn.MouseButton1Click:Connect(function()
                    if not row.JobId then return end
                    statusLbl.SetText("Joining server ...")
                    pcall(function()

                        TeleportService:TeleportToPlaceInstance(PH.GetJoinPlaceId(), row.JobId, LocalPlayer)
                    end)
                end)

            end

            row.JobId = v.id
            row.Frame.LayoutOrder = i
            local pingTxt = v.ping and (" | " .. tostring(math.floor(v.ping)) .. "ms") or ""

            row.Label.Text = string.format("%d/%d%s", v.playing or 0, v.maxPlayers or 0, pingTxt)
            if not row.Frame.Visible then row.Frame.Visible = true end
        end

        for i = math.min(#list, MAX_ROWS) + 1, #rows do
            rows[i].JobId = nil
            if rows[i].Frame.Visible then rows[i].Frame.Visible = false end
        end

        local shown = math.min(#list, MAX_ROWS)

        local scope = ""
        if PH.CachedJoinPlaceId and PH.CachedJoinPlaceId ~= game.PlaceId then
            scope = " | main-place servers"
        end
        statusLbl.SetText(string.format("%d shown / %d found%s%s",
            shown, #cache, (#list > MAX_ROWS) and (" capped " .. MAX_ROWS) or "", scope))
    end

    local function usingProxy()
        return tostring((Config.Server and Config.Server.ProxyHost) or ""):gsub("%s", "") ~= ""
    end

    local function cooldowns()
        if usingProxy() then
            return 5, 30
        end
        return 120, 300
    end
    local nextAllowed = 0
    local cooldownTransport = nil
    local nextCursor = nil

    local function fetchPage(cursor, append)
        if fetching then return end

        local transport = usingProxy() and "proxy" or "direct"
        if cooldownTransport and cooldownTransport ~= transport then
            nextAllowed = 0
            cooldownTransport = nil
        end

        local now = os.clock()
        if now < nextAllowed then
            local remaining = math.ceil(nextAllowed - now)
            if transport == "direct" then
                statusLbl.SetText(string.format("Cooling down %ds - set an API Proxy Host to skip this", remaining))
            else
                statusLbl.SetText(string.format("Cooling down - %ds left", remaining))
            end
            return
        end

        fetching = true
        statusLbl.SetText(append and "Loading more ..." or "Fetching server list ...")

        task.spawn(function()
            local normal, after429 = cooldowns()
            cooldownTransport = transport
            local ok, servers, cur, status, detail = pcall(PH.FetchServerPage, "Desc", cursor)
            fetching = false

            if not ok then
                nextAllowed = os.clock() + normal
                statusLbl.SetText("Fetch error")
                PH.Debug.Record("ServerBrowser", servers)
                return
            end

            if status == 429 then
                nextAllowed = os.clock() + after429
                if transport == "proxy" then

                    statusLbl.SetText(string.format("Roblox rate limited the proxy - retry in %ds", after429))
                else
                    statusLbl.SetText("Rate limited (429) - set an API Proxy Host below to avoid this")
                end
                return
            end

            if type(servers) ~= "table" or #servers == 0 then
                nextAllowed = os.clock() + normal
                if status == 200 and not detail then

                    statusLbl.SetText("No public servers listed for this place")
                elseif status == -1 then
                    statusLbl.SetText("Proxy refused: " .. tostring(detail))
                elseif status == -2 then
                    statusLbl.SetText("Proxy returned invalid JSON (wrong host?)")
                elseif status == 0 then
                    statusLbl.SetText("API unreachable (HTTP blocked / proxy down)")
                elseif detail then

                    statusLbl.SetText("Roblox: " .. tostring(detail))
                else
                    statusLbl.SetText("No servers returned (HTTP " .. tostring(status) .. ")")
                end
                return
            end

            nextAllowed = os.clock() + normal
            nextCursor = cur

            if append then
                local seen = {}
                for _, v in ipairs(cache) do seen[v.id] = true end
                for _, v in ipairs(servers) do
                    if not seen[v.id] then cache[#cache + 1] = v end
                end
            else
                cache = servers
            end

            PH.ServerCache = { PlaceId = PH.GetJoinPlaceId(), At = os.clock(), Servers = cache }
            render()
        end)
    end

    PH.RefreshServerList = function(renderOnly)
        if renderOnly then
            render()
            return
        end
        nextCursor = nil
        fetchPage(nil, false)
    end

    CreateSelector(PH.Tab_Server, "Sort By", { "Most Players", "Fewest Players", "Lowest Ping" }, sortMode,
        function(v)
            sortMode = v
            render()
        end)

    CreateToggle(PH.Tab_Server, "Hide Full Servers", hideFull, nil, function(v)
        hideFull = v
        render()
    end)

    CreateTextbox(PH.Tab_Server, "API Proxy Host (optional)",
        tostring((Config.Server and Config.Server.ProxyHost) or ""), function(val)
            Config.Server = Config.Server or {}
            Config.Server.ProxyHost = tostring(val or ""):gsub("^%s+", ""):gsub("%s+$", "")

            nextAllowed = 0
            cooldownTransport = nil
            PH.CachedJoinPlaceId = nil
            if Config.Server.ProxyHost == "" then
                statusLbl.SetText("Proxy cleared - using games.roblox.com directly")
            else
                statusLbl.SetText("Proxy set - press Refresh")
            end
        end)

    CreateButton(PH.Tab_Server, "Refresh Server List", Theme.AccentLit, function()
        PH.RefreshServerList()
    end)

    CreateButton(PH.Tab_Server, "Load More Servers", nil, function()
        if not nextCursor or nextCursor == "" then
            statusLbl.SetText("No more pages")
            return
        end
        fetchPage(nextCursor, true)
    end)

    listFrame = Instance.new("ScrollingFrame")
    listFrame.Name = "ServerList"
    listFrame.Size = UDim2.new(1, 0, 0, 230)
    listFrame.BackgroundTransparency = 1
    listFrame.BorderSizePixel = 0
    listFrame.ScrollBarThickness = 3
    listFrame.ScrollBarImageColor3 = Theme.AccentLit
    listFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
    listFrame.AutomaticCanvasSize = Enum.AutomaticSize.Y
    listFrame.Parent = section
    local listLayout = Instance.new("UIListLayout", listFrame)
    listLayout.Padding = UDim.new(0, 3)
    listLayout.SortOrder = Enum.SortOrder.LayoutOrder

    task.spawn(function()
        task.wait(8)
        if not PH.Running then return end
        if usingProxy() then
            fetchPage(nil, false)
        else
            statusLbl.SetText("Press Refresh (no proxy set - strict rate limit)")
        end
    end)
end

CreateSection(PH.Tab_Server, "Chat Translator")
local Trans_OutTarget = "id"

CreateToggle(PH.Tab_Server, "Auto-Translate Incoming to English", Config.Chat.Trans_Incoming, "Chat_TransIncoming",
    function(v)
        Config.Chat.Trans_Incoming = v
    end)

do

local translationCache = {}
local translationCacheOrder = {}
local TRANSLATION_CACHE_MAX = 500
local lastTranslateTime = 0
local translateCooldown = 0.5

local function CacheTranslation(key, value)
    if translationCache[key] == nil then
        PH.table_insert(translationCacheOrder, key)

        while #translationCacheOrder > TRANSLATION_CACHE_MAX do
            local oldest = table.remove(translationCacheOrder, 1)
            if oldest ~= nil then
                translationCache[oldest] = nil
            end
        end
    end
    translationCache[key] = value
end

function PH.TranslateChat(text, targetLang)
    if not text or #text == 0 then return text end
    local cacheKey = targetLang .. ":" .. text
    if translationCache[cacheKey] then
        return translationCache[cacheKey]
    end

    local now = os.clock()
    if now - lastTranslateTime < translateCooldown then
        return text
    end
    lastTranslateTime = now

    local url = "https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=" ..
        targetLang .. "&dt=t&q=" .. HttpService:UrlEncode(text)
    local s, r = pcall(function() return game:HttpGet(url) end)
    if s and r and #r > 0 then
        local ok, data = pcall(function() return HttpService:JSONDecode(r) end)
        if ok and data and data[1] and data[1][1] and data[1][1][1] then
            local result = data[1][1][1]
            CacheTranslation(cacheKey, result)
            return result
        end
    end
    return text
end

end

function PH.LocalSysMessage(msg)
    local tcs = game:GetService("TextChatService")
    if tcs.ChatVersion == Enum.ChatVersion.TextChatService then
        pcall(function()
            local c = tcs.TextChannels:FindFirstChild("RBXGeneral")
            if c then c:DisplaySystemMessage(msg) end
        end)
    else
        pcall(function()
            game.StarterGui:SetCore("ChatMakeSystemMessage", { Text = msg, Color = Color3.fromRGB(150, 255, 150) })
        end)
    end
end

local IncomingSlangMap = {
    ["gw"] = "saya",
    ["gua"] = "saya",
    ["gwa"] = "saya",
    ["sy"] = "saya",
    ["lu"] = "kamu",
    ["luw"] = "kamu",
    ["loe"] = "kamu",
    ["km"] = "kamu",
    ["gk"] = "tidak",
    ["gak"] = "tidak",
    ["ga"] = "tidak",
    ["ngga"] = "tidak",
    ["nggak"] = "tidak",
    ["yg"] = "yang",
    ["mna"] = "mana",
    ["mnh"] = "mana",
    ["udh"] = "sudah",
    ["uda"] = "sudah",
    ["udah"] = "sudah",
    ["blm"] = "belum",
    ["krn"] = "karena",
    ["karna"] = "karena",
    ["tau"] = "tahu",
    ["lg"] = "sedang",
    ["sm"] = "sama",
    ["bs"] = "bisa",
    ["dr"] = "dari",
    ["org"] = "orang",
    ["lbh"] = "lebih",
    ["msh"] = "masih",
    ["jg"] = "juga",
    ["dl"] = "dulu",
    ["pdhl"] = "padahal",
    ["sbnrnya"] = "sebenarnya",
    ["jgn"] = "jangan",
    ["tp"] = "tetapi",
    ["tapi"] = "tetapi",
    ["dgn"] = "dengan",
    ["utk"] = "untuk",
    ["kl"] = "kalau",
    ["cuma"] = "hanya",
    ["aja"] = "saja",
    ["gimana"] = "bagaimana",
    ["kenapa"] = "mengapa",
    ["kuy"] = "ayo",
    ["mabar"] = "main bareng",
    ["dpt"] = "dapat",
    ["bgt"] = "sekali",
    ["syg"] = "sayang",
    ["dikit"] = "sedikit",
    ["sdh"] = "sudah",
    ["skrg"] = "sekarang",
    ["bsk"] = "besok",
    ["mksd"] = "maksud",

    ["ko"] = "không",
    ["k"] = "không",
    ["khg"] = "không",
    ["đc"] = "được",
    ["dc"] = "được",
    ["j"] = "gì",
    ["bt"] = "biết",
    ["rùi"] = "rồi",
    ["r"] = "rồi",
    ["tks"] = "cảm ơn",
    ["ty"] = "cảm ơn",
    ["xl"] = "xin lỗi",
    ["ng"] = "người",
    ["đag"] = "đang",
    ["dag"] = "đang",
    ["vs"] = "với",
    ["nhma"] = "nhưng",
    ["cg"] = "cũng"
}

function PH.NormalizeIncomingSlang(text)
    local words = {}
    for word in text:lower():gmatch("%S+") do
        words[#words + 1] = IncomingSlangMap[word] or word
    end
    return table.concat(words, " ")
end

local handledMessages = {}
function PH.HandleIncoming(sender, text, msgId)
    local senderName = typeof(sender) == "Instance" and sender:IsA("Player") and sender.DisplayName or tostring(sender)

    AddChatLog(sender, text)

    if not Config.Chat.Trans_Incoming then return end
    local uniqueKey = msgId or (senderName .. "_" .. text)
    if handledMessages[uniqueKey] then return end
    handledMessages[uniqueKey] = true
    task.delay(5, function()
        handledMessages[uniqueKey] = nil
    end)
    task.spawn(function()
        local normalizedText = PH.NormalizeIncomingSlang(text)
        local tr = PH.TranslateChat(normalizedText, "en")
        if tr and tr:lower() ~= text:lower() then
            PH.LocalSysMessage("[TR] " .. senderName .. ": " .. tr)
        end
    end)
end

pcall(function()
    local tcs = game:GetService("TextChatService")
    local isNewChat = tcs and tcs.ChatVersion == Enum.ChatVersion.TextChatService

    if isNewChat then
        local connected = setmetatable({}, { __mode = "k" })
        local function ConnectChannel(ch)
            if not ch or connected[ch] then return end
            connected[ch] = true
            Track(ch.MessageReceived:Connect(function(msg)
                if msg and msg.TextSource and msg.TextSource.UserId ~= LocalPlayer.UserId then
                    local sender = Players:GetPlayerByUserId(msg.TextSource.UserId)
                    local name = sender and sender.DisplayName or
                        (msg.TextSource.DisplayName or (sender and sender.Name or (msg.TextSource.Name or "Unknown")))
                    PH.HandleIncoming(sender or name, msg.Text, msg.MessageId)
                end
            end))
        end

        for _, ch in ipairs(tcs.TextChannels:GetChildren()) do
            ConnectChannel(ch)
        end
        Track(tcs.TextChannels.ChildAdded:Connect(function(ch)
            task.defer(function() ConnectChannel(ch) end)
        end))
    else
        local function HookPlayer(p)
            if p ~= LocalPlayer then
                Track(p.Chatted:Connect(function(msg)
                    PH.HandleIncoming(p, msg, nil)
                end))
            end
        end

        for _, p in ipairs(Players:GetPlayers()) do
            HookPlayer(p)
        end
        Track(Players.PlayerAdded:Connect(HookPlayer))
    end
end)

function PH.ApplySlang(text, lang)
    lang = lang:lower()
    local slangs = {}

    if lang == "id" or lang == "in" then
        slangs = {
            ["bermain bersama"] = "mabar",
            ["main bersama"] = "mabar",
            ["bagus sekali"] = "mantul",
            ["hebat"] = "gg",
            ["keren"] = "kece",
            ["gila"] = "gokil",
            ["mari"] = "kuy",
            ["ayo"] = "kuy",
            ["santai"] = "santuy",
            ["tidak masalah"] = "gpp",
            ["tidak apa-apa"] = "gpp",
            ["tertawa"] = "wkwk",
            ["mati"] = "mampus",
            ["bodoh"] = "noob",
            ["lemah"] = "cupu",
            ["teman-teman"] = "guys",
            ["terima kasih"] = "thanks",
            ["saya"] = "gw",
            ["aku"] = "gw",
            ["kamu"] = "lu",
            ["anda"] = "lu",
            ["tidak"] = "gak",
            ["sangat"] = "bgt",
            ["sekali"] = "bgt",
            ["bagaimana"] = "gimana",
            ["mengapa"] = "kenapa",
            ["dengan"] = "dgn",
            ["untuk"] = "utk",
            ["tetapi"] = "tp",
            ["tapi"] = "tp",
            ["yang"] = "yg",
            ["karena"] = "krn",
            ["kalau"] = "kl",
            ["hanya"] = "cuma",
            ["saja"] = "aja",
            ["sudah"] = "udh",
            ["udahlah"] = "udh",
            ["belum"] = "blm",
            ["tahu"] = "tau",
            ["lagi"] = "lg",
            ["sedang"] = "lg",
            ["sekarang"] = "skrg",
            ["besok"] = "bsk",
            ["maksud"] = "mksd",
            ["jangan"] = "jgn",

            ["jadi"] = "jd",
            ["sama"] = "sm",
            ["bisa"] = "bs",
            ["dari"] = "dr",
            ["orang"] = "org",
            ["lebih"] = "lbh",
            ["masih"] = "msh",
            ["juga"] = "jg",
            ["dulu"] = "dl",
            ["dahulu"] = "dl",
            ["lain lain"] = "dll",
            ["dan lain lain"] = "dll",
            ["dan sebagainya"] = "dsb",
            ["sebagainya"] = "dsb",
            ["padahal"] = "pdhl",
            ["sebenarnya"] = "sbnrnya",

            ["beritahu"] = "kasih tau",
            ["bertemu"] = "ketemu",
            ["pergi"] = "cabut",
            ["pulang"] = "balik",
            ["seperti"] = "kayak",
            ["mengerti"] = "ngerti",
            ["paham"] = "ngerti",
            ["iya"] = "yoi",
            ["bermain"] = "main",
            ["apakah "] = ""
        }
    elseif lang == "vi" or lang == "vn" then
        slangs = {
            ["tôi"] = "mình",
            ["bạn"] = "mày",
            ["không"] = "ko",
            ["được"] = "đc",
            ["gì"] = "j",
            ["biết"] = "bt",
            ["rồi"] = "rùi",
            ["tại sao"] = "sao",
            ["cảm ơn"] = "tks",
            ["xin lỗi"] = "xl",
            ["người"] = "ng",
            ["chào"] = "hi",
            ["là"] = "là",
            ["đang"] = "đag",
            ["với"] = "vs",
            ["nhưng"] = "nhma",
            ["cũng"] = "cg"
        }
    end

    if not next(slangs) then return text end

    local keys = {}
    for k in pairs(slangs) do table.insert(keys, k) end
    table.sort(keys, function(a, b) return #a > #b end)

    local res = text
    for _, formal in ipairs(keys) do
        local slang = slangs[formal]
        res = res:gsub("%f[%a]" .. formal .. "%f[%A]", slang)
        local Formal = formal:gsub("^%l", string.upper)
        local Slang = slang:gsub("^%l", string.upper)
        if slang == "" then Slang = "" end
        res = res:gsub("%f[%a]" .. Formal .. "%f[%A]", Slang)
    end
    return res
end

local Trans_OutSlang = true
CreateToggle(PH.Tab_Server, "Apply Casual Slang (ID/VN)", true, nil, function(v) Trans_OutSlang = v end)

CreateTextbox(PH.Tab_Server, "Outgoing Target Language Code (id, vi, es, fr)", "id", function(val)
    Trans_OutTarget = val
end)

CreateTextbox(PH.Tab_Server, "Send Translated Chat (Press Enter)", "", function(val, box)
    if val and val ~= "" then
        task.spawn(function()
            local tr = PH.TranslateChat(val, Trans_OutTarget)
            if Trans_OutSlang then tr = PH.ApplySlang(tr, Trans_OutTarget) end
            local tcs = game:GetService("TextChatService")
            if tcs.ChatVersion == Enum.ChatVersion.TextChatService then
                pcall(function()
                    local c = tcs.TextChannels:FindFirstChild("RBXGeneral")
                    if c then c:SendAsync(tr) end
                end)
            else
                pcall(function()
                    game:GetService("ReplicatedStorage").DefaultChatSystemChatEvents.SayMessageRequest:FireServer(tr,
                        "All")
                end)
            end
            if box then box.Text = "" end
        end)
    end
end)

local function BuildFlingTab()

    do
        local existing = PH.Tab_Fling.Container:FindFirstChildOfClass("UIListLayout")
        if not existing then
            local cl = Instance.new("UIListLayout", PH.Tab_Fling.Container)
            cl.Padding = UDim.new(0, 6)
            cl.SortOrder = Enum.SortOrder.LayoutOrder
            local cp = Instance.new("UIPadding", PH.Tab_Fling.Container)
            cp.PaddingTop = UDim.new(0, 4)
            cp.PaddingLeft = UDim.new(0, 4)
            cp.PaddingRight = UDim.new(0, 4)
        end
    end

    local Fling_SelectedTargets = {}
    local Fling_PlayerCheckboxes = {}
    local FlingActive = false
    local FlingOldPos = nil
    local FlingOriginalFPDH = Workspace.FallenPartsDestroyHeight

    local FlingStatus = Instance.new("TextLabel", PH.Tab_Fling.Container)
    FlingStatus.LayoutOrder = 1
    FlingStatus.Size = UDim2.new(1, -8, 0, 22)
    FlingStatus.BackgroundTransparency = 1
    FlingStatus.Text = "Select targets to fling"
    FlingStatus.TextColor3 = UI_TEXT_COLOR
    FlingStatus.Font = Enum.Font.Gotham
    FlingStatus.TextSize = 12
    FlingStatus.TextXAlignment = Enum.TextXAlignment.Left

    local FlingSearch = Instance.new("TextBox", PH.Tab_Fling.Container)
    FlingSearch.LayoutOrder = 2
    FlingSearch.Size = UDim2.new(1, -8, 0, 28)
    FlingSearch.BackgroundColor3 = UI_ACCENT_3
    FlingSearch.PlaceholderText = "Search Player..."
    FlingSearch.Text = ""
    FlingSearch.TextColor3 = UI_TEXT_COLOR
    FlingSearch.Font = Enum.Font.Gotham
    FlingSearch.TextSize = 11
    FlingSearch.TextXAlignment = Enum.TextXAlignment.Left
    FlingSearch.ClearTextOnFocus = false
    Instance.new("UICorner", FlingSearch).CornerRadius = UDim.new(0, 4)
    Instance.new("UIPadding", FlingSearch).PaddingLeft = UDim.new(0, 6)

    local FlingScroll = Instance.new("Frame", PH.Tab_Fling.Container)
    FlingScroll.LayoutOrder = 3
    FlingScroll.Size = UDim2.new(1, -8, 0, 0)
    FlingScroll.BackgroundTransparency = 1
    FlingScroll.AutomaticSize = Enum.AutomaticSize.Y
    local FlingLayout = Instance.new("UIListLayout", FlingScroll)
    FlingLayout.Padding = UDim.new(0, 4)
    FlingLayout.SortOrder = Enum.SortOrder.LayoutOrder

    local FlingButtonsRow = Instance.new("Frame", PH.Tab_Fling.Container)
    FlingButtonsRow.LayoutOrder = 4
    FlingButtonsRow.Size = UDim2.new(1, -8, 0, 32)
    FlingButtonsRow.BackgroundTransparency = 1

    local FlingStartBtn = Instance.new("TextButton", FlingButtonsRow)
    FlingStartBtn.Size = UDim2.new(0.5, -3, 1, 0)
    FlingStartBtn.Position = UDim2.new(0, 0, 0, 0)
    FlingStartBtn.BackgroundColor3 = Theme.ToggleOff
    FlingStartBtn.Text = "Start fling"
    FlingStartBtn.TextColor3 = UI_TEXT_COLOR
    FlingStartBtn.Font = Enum.Font.GothamBold
    FlingStartBtn.TextSize = 11
    FlingStartBtn.AutoButtonColor = false
    Instance.new("UICorner", FlingStartBtn).CornerRadius = UDim.new(0, 4)
    local StartStroke = Instance.new("UIStroke", FlingStartBtn)
    StartStroke.Color = Theme.Success
    StartStroke.Thickness = 1

    local FlingStopBtn = Instance.new("TextButton", FlingButtonsRow)
    FlingStopBtn.Size = UDim2.new(0.5, -3, 1, 0)
    FlingStopBtn.Position = UDim2.new(0.5, 3, 0, 0)
    FlingStopBtn.BackgroundColor3 = Theme.ToggleOff
    FlingStopBtn.Text = "Stop fling"
    FlingStopBtn.TextColor3 = UI_TEXT_COLOR
    FlingStopBtn.Font = Enum.Font.GothamBold
    FlingStopBtn.TextSize = 11
    FlingStopBtn.AutoButtonColor = false
    Instance.new("UICorner", FlingStopBtn).CornerRadius = UDim.new(0, 4)
    local StopStroke = Instance.new("UIStroke", FlingStopBtn)
    StopStroke.Color = Theme.Danger
    StopStroke.Thickness = 1

    local FlingButtonsRow2 = Instance.new("Frame", PH.Tab_Fling.Container)
    FlingButtonsRow2.LayoutOrder = 5
    FlingButtonsRow2.Size = UDim2.new(1, -8, 0, 32)
    FlingButtonsRow2.BackgroundTransparency = 1

    local FlingSelectAllBtn = Instance.new("TextButton", FlingButtonsRow2)
    FlingSelectAllBtn.Size = UDim2.new(0.5, -3, 1, 0)
    FlingSelectAllBtn.Position = UDim2.new(0, 0, 0, 0)
    FlingSelectAllBtn.BackgroundColor3 = Theme.ToggleOff
    FlingSelectAllBtn.TextColor3 = UI_TEXT_COLOR
    FlingSelectAllBtn.Text = "Select all"
    FlingSelectAllBtn.Font = Enum.Font.GothamBold
    FlingSelectAllBtn.TextSize = 11
    FlingSelectAllBtn.AutoButtonColor = false
    Instance.new("UICorner", FlingSelectAllBtn).CornerRadius = UDim.new(0, 4)
    local SelectAllStroke = Instance.new("UIStroke", FlingSelectAllBtn)
    SelectAllStroke.Color = Theme.Success
    SelectAllStroke.Thickness = 1

    local FlingDeselectAllBtn = Instance.new("TextButton", FlingButtonsRow2)
    FlingDeselectAllBtn.Size = UDim2.new(0.5, -3, 1, 0)
    FlingDeselectAllBtn.Position = UDim2.new(0.5, 3, 0, 0)
    FlingDeselectAllBtn.BackgroundColor3 = Theme.ToggleOff
    FlingDeselectAllBtn.TextColor3 = UI_TEXT_COLOR
    FlingDeselectAllBtn.Text = "Deselect all"
    FlingDeselectAllBtn.Font = Enum.Font.GothamBold
    FlingDeselectAllBtn.TextSize = 11
    FlingDeselectAllBtn.AutoButtonColor = false
    Instance.new("UICorner", FlingDeselectAllBtn).CornerRadius = UDim.new(0, 4)
    local DeselectAllStroke = Instance.new("UIStroke", FlingDeselectAllBtn)
    DeselectAllStroke.Color = Theme.Danger
    DeselectAllStroke.Thickness = 1

    FlingStartBtn.MouseEnter:Connect(function()
        Tween(FlingStartBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
    end)
    FlingStartBtn.MouseLeave:Connect(function()
        Tween(FlingStartBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
    end)

    FlingStopBtn.MouseEnter:Connect(function()
        Tween(FlingStopBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
    end)
    FlingStopBtn.MouseLeave:Connect(function()
        Tween(FlingStopBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
    end)

    FlingSelectAllBtn.MouseEnter:Connect(function()
        Tween(FlingSelectAllBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
    end)
    FlingSelectAllBtn.MouseLeave:Connect(function()
        Tween(FlingSelectAllBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
    end)

    FlingDeselectAllBtn.MouseEnter:Connect(function()
        Tween(FlingDeselectAllBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
    end)
    FlingDeselectAllBtn.MouseLeave:Connect(function()
        Tween(FlingDeselectAllBtn, nil, { BackgroundColor3 = Theme.ToggleOff })
    end)

    local function Fling_CountSelectedTargets()
        local c = 0
        for _ in pairs(Fling_SelectedTargets) do
            c = c + 1
        end
        return c
    end

    local function Fling_UpdateStatus()
        local count = Fling_CountSelectedTargets()
        if FlingActive then
            FlingStatus.Text = "Flinging " .. tostring(count) .. " target(s)"
            FlingStatus.TextColor3 = Theme.Danger
        else
            FlingStatus.Text = tostring(count) .. " target(s) selected"
            FlingStatus.TextColor3 = UI_TEXT_COLOR
        end
    end

    local function Fling_RefreshPlayerList(filter)
        filter = (filter or ""):lower()

        for _, child in pairs(FlingScroll:GetChildren()) do
            if child:IsA("Frame") then
                child:Destroy()
            end
        end
        Fling_PlayerCheckboxes = {}

        local list = Players:GetPlayers()
        table.sort(list, function(a, b)
            return tostring(a.Name):lower() < tostring(b.Name):lower()
        end)

        for _, plr in ipairs(list) do
            if plr ~= LocalPlayer then
                local name = tostring(plr.Name)
                local display = tostring(plr.DisplayName or "")
                local match = (filter == "") or name:lower():find(filter, 1, true) or
                    display:lower():find(filter, 1, true)
                if match then
                    local row = Instance.new("Frame", FlingScroll)
                    row.Size = UDim2.new(1, -5, 0, 30)
                    row.BackgroundColor3 = UI_ACCENT_3
                    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 4)

                    local rowScale = Instance.new("UIScale", row)
                    rowScale.Scale = 1

                    local box = Instance.new("TextButton", row)
                    box.Size = UDim2.new(0, 24, 0, 24)
                    box.Position = UDim2.new(0, 4, 0.5, -12)
                    box.BackgroundColor3 = Theme.MainBg
                    box.Text = ""
                    box.AutoButtonColor = false
                    Instance.new("UICorner", box).CornerRadius = UDim.new(0, 4)

                    local boxStroke = Instance.new("UIStroke", box)
                    boxStroke.Color = Theme.AccentDark
                    boxStroke.Thickness = 1

                    local mark = Instance.new("TextLabel", box)
                    mark.Size = UDim2.new(1, 0, 1, 0)
                    mark.BackgroundTransparency = 1
                    mark.Text = "\226\156\147"
                    mark.TextColor3 = Theme.AccentLit
                    mark.TextSize = 16
                    mark.Font = Enum.Font.GothamBold
                    mark.Visible = Fling_SelectedTargets[name] ~= nil

                    local lbl = Instance.new("TextLabel", row)
                    lbl.Size = UDim2.new(1, -38, 1, 0)
                    lbl.Position = UDim2.new(0, 34, 0, 0)
                    lbl.BackgroundTransparency = 1
                    lbl.Text = display ~= "" and (display .. " @" .. name) or name
                    lbl.TextColor3 = UI_TEXT_COLOR
                    lbl.Font = Enum.Font.Gotham
                    lbl.TextSize = 12
                    lbl.TextXAlignment = Enum.TextXAlignment.Left

                    local click = Instance.new("TextButton", row)
                    click.Size = UDim2.new(1, 0, 1, 0)
                    click.BackgroundTransparency = 1
                    click.Text = ""
                    click.AutoButtonColor = false

                    row.MouseEnter:Connect(function()
                        if TweenService then
                            pcall(function()
                                TweenService:Create(row,
                                    TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                                    { BackgroundColor3 = Theme.Card }):Play()
                                TweenService:Create(rowScale,
                                    TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                                    { Scale = 1.01 })
                                    :Play()
                            end)
                        end
                    end)
                    row.MouseLeave:Connect(function()
                        if TweenService then
                            pcall(function()
                                TweenService:Create(row,
                                    TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                                    { BackgroundColor3 = UI_ACCENT_3 }):Play()
                                TweenService:Create(rowScale,
                                    TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1 })
                                    :Play()
                            end)
                        end
                    end)

                    click.MouseButton1Click:Connect(function()
                        if Fling_SelectedTargets[name] then
                            Fling_SelectedTargets[name] = nil
                            mark.Visible = false
                        else
                            Fling_SelectedTargets[name] = plr
                            mark.Visible = true
                        end
                        Fling_UpdateStatus()
                    end)

                    Fling_PlayerCheckboxes[name] = { Mark = mark, Player = plr }
                end
            end
        end
    end

    local function Fling_ToggleAllPlayers(selectAll)
        for _, plr in ipairs(Players:GetPlayers()) do
            if plr ~= LocalPlayer then
                local name = tostring(plr.Name)
                local data = Fling_PlayerCheckboxes[name]
                if selectAll then
                    Fling_SelectedTargets[name] = plr
                    if data and data.Mark then data.Mark.Visible = true end
                else
                    Fling_SelectedTargets[name] = nil
                    if data and data.Mark then data.Mark.Visible = false end
                end
            end
        end
        Fling_UpdateStatus()
    end

    local function Fling_SkidFling(targetPlayer)
        local character = LocalPlayer.Character
        local humanoid = character and character:FindFirstChildOfClass("Humanoid")
        local rootPart = humanoid and humanoid.RootPart
        local tCharacter = targetPlayer and targetPlayer.Character
        if not tCharacter then return end

        local tHumanoid = tCharacter:FindFirstChildOfClass("Humanoid")
        local tRoot = tHumanoid and tHumanoid.RootPart
        local tHead = tCharacter:FindFirstChild("Head")
        local accessory = tCharacter:FindFirstChildOfClass("Accessory")
        local handle = accessory and accessory:FindFirstChild("Handle")

        if not (character and humanoid and rootPart) then
            Notify("Error", "Your character is not ready", 2)
            return
        end

        if rootPart.Velocity.Magnitude < 50 then
            FlingOldPos = rootPart.CFrame
        end

        if tHumanoid and tHumanoid.Sit then
            Notify("Error", tostring(targetPlayer.Name) .. " is sitting", 2)
            return
        end

        local cam = Workspace.CurrentCamera
        if cam then
            if tHead then
                cam.CameraSubject = tHead
            elseif handle then
                cam.CameraSubject = handle
            elseif tHumanoid then
                cam.CameraSubject = tHumanoid
            end
        end

        if not tCharacter:FindFirstChildWhichIsA("BasePart") then return end

        local function FPos(basePart, pos, ang)
            local cf = CFrame.new(basePart.Position) * pos * ang
            rootPart.CFrame = cf
            if character.PrimaryPart then
                character:SetPrimaryPartCFrame(cf)
            else
                character:PivotTo(cf)
            end
            rootPart.Velocity = Vector3.new(9e7, 9e7 * 10, 9e7)
            rootPart.RotVelocity = Vector3.new(9e8, 9e8, 9e8)
        end

        local function SFBasePart(basePart)
            local timeToWait = 2
            local start = os.clock()
            local angle = 0
            repeat
                if rootPart and tHumanoid then
                    if basePart.Velocity.Magnitude < 50 then
                        angle = angle + 100
                        FPos(basePart,
                            CFrame.new(0, 1.5, 0) + tHumanoid.MoveDirection * basePart.Velocity.Magnitude / 1.25,
                            CFrame.Angles(math.rad(angle), 0, 0))
                        task.wait()
                        FPos(basePart,
                            CFrame.new(0, -1.5, 0) + tHumanoid.MoveDirection * basePart.Velocity.Magnitude / 1.25,
                            CFrame.Angles(math.rad(angle), 0, 0))
                        task.wait()
                        FPos(basePart,
                            CFrame.new(0, 1.5, 0) + tHumanoid.MoveDirection * basePart.Velocity.Magnitude / 1.25,
                            CFrame.Angles(math.rad(angle), 0, 0))
                        task.wait()
                        FPos(basePart,
                            CFrame.new(0, -1.5, 0) + tHumanoid.MoveDirection * basePart.Velocity.Magnitude / 1.25,
                            CFrame.Angles(math.rad(angle), 0, 0))
                        task.wait()
                        FPos(basePart, CFrame.new(0, 1.5, 0) + tHumanoid.MoveDirection,
                            CFrame.Angles(math.rad(angle), 0, 0))
                        task.wait()
                        FPos(basePart, CFrame.new(0, -1.5, 0) + tHumanoid.MoveDirection,
                            CFrame.Angles(math.rad(angle), 0, 0))
                        task.wait()
                    else
                        FPos(basePart, CFrame.new(0, 1.5, tHumanoid.WalkSpeed), CFrame.Angles(math.rad(90), 0, 0))
                        task.wait()
                        FPos(basePart, CFrame.new(0, -1.5, -tHumanoid.WalkSpeed), CFrame.Angles(0, 0, 0))
                        task.wait()
                        FPos(basePart, CFrame.new(0, 1.5, tHumanoid.WalkSpeed), CFrame.Angles(math.rad(90), 0, 0))
                        task.wait()
                        FPos(basePart, CFrame.new(0, -1.5, 0), CFrame.Angles(math.rad(90), 0, 0))
                        task.wait()
                        FPos(basePart, CFrame.new(0, -1.5, 0), CFrame.Angles(0, 0, 0))
                        task.wait()
                        FPos(basePart, CFrame.new(0, -1.5, 0), CFrame.Angles(math.rad(90), 0, 0))
                        task.wait()
                        FPos(basePart, CFrame.new(0, -1.5, 0), CFrame.Angles(0, 0, 0))
                        task.wait()
                    end
                end
            until (start + timeToWait < os.clock()) or (not FlingActive)
        end

        Workspace.FallenPartsDestroyHeight = 0 / 0

        local bv = Instance.new("BodyVelocity")
        bv.Parent = rootPart
        bv.Velocity = Vector3.new(0, 0, 0)
        bv.MaxForce = Vector3.new(9e9, 9e9, 9e9)

        humanoid:SetStateEnabled(Enum.HumanoidStateType.Seated, false)

        if tRoot then
            SFBasePart(tRoot)
        elseif tHead then
            SFBasePart(tHead)
        elseif handle then
            SFBasePart(handle)
        else
            Notify("Error", tostring(targetPlayer.Name) .. " has no valid parts", 2)
        end

        pcall(function() bv:Destroy() end)
        humanoid:SetStateEnabled(Enum.HumanoidStateType.Seated, true)
        if cam then
            cam.CameraSubject = humanoid
        end

        if FlingOldPos then

            local resetAttempts = 0
            local maxAttempts = 300
            repeat
                rootPart.CFrame = FlingOldPos * CFrame.new(0, 0.5, 0)
                local resetCf = FlingOldPos * CFrame.new(0, 0.5, 0)
                if character.PrimaryPart then
                    character:SetPrimaryPartCFrame(resetCf)
                else
                    character:PivotTo(resetCf)
                end
                humanoid:ChangeState("GettingUp")
                for _, part in pairs(character:GetChildren()) do
                    if part:IsA("BasePart") then
                        part.Velocity, part.RotVelocity = Vector3.new(), Vector3.new()
                    end
                end
                task.wait()
                resetAttempts = resetAttempts + 1
            until (rootPart.Position - FlingOldPos.Position).Magnitude < 25 or resetAttempts >= maxAttempts
        end

        Workspace.FallenPartsDestroyHeight = FlingOriginalFPDH
    end

    local function Fling_Start()
        if FlingActive then return end
        local count = Fling_CountSelectedTargets()
        if count == 0 then
            FlingStatus.Text = "No targets selected"
            task.wait(1)
            FlingStatus.Text = "Select targets to fling"
            return
        end

        FlingActive = true
        Fling_UpdateStatus()
        Notify("Started", "Flinging " .. tostring(count) .. " target(s)", 2)

        task.spawn(function()
            while FlingActive and PH.Running do
                local valid = {}
                for name, plr in pairs(Fling_SelectedTargets) do
                    if plr and plr.Parent then
                        valid[name] = plr
                    else
                        Fling_SelectedTargets[name] = nil
                        local data = Fling_PlayerCheckboxes[name]
                        if data and data.Mark then data.Mark.Visible = false end
                    end
                end

                for _, plr in pairs(valid) do
                    if not (FlingActive and PH.Running) then break end
                    pcall(function()
                        Fling_SkidFling(plr)
                    end)
                    task.wait(0.1)
                end

                Fling_UpdateStatus()
                task.wait(0.5)
            end
        end)
    end

    function PH.Fling_Stop()
        if not FlingActive then return end
        FlingActive = false

        Workspace.FallenPartsDestroyHeight = FlingOriginalFPDH

        pcall(function()
            local ch = LocalPlayer.Character
            local hum = ch and ch:FindFirstChildOfClass("Humanoid")
            if hum and Workspace.CurrentCamera then Workspace.CurrentCamera.CameraSubject = hum end
        end)
        Fling_UpdateStatus()
        Notify("Stopped", "Fling has been stopped", 2)
    end

    Track(FlingStartBtn.MouseButton1Click:Connect(Fling_Start))
    Track(FlingStopBtn.MouseButton1Click:Connect(PH.Fling_Stop))
    Track(FlingSelectAllBtn.MouseButton1Click:Connect(function() Fling_ToggleAllPlayers(true) end))
    Track(FlingDeselectAllBtn.MouseButton1Click:Connect(function() Fling_ToggleAllPlayers(false) end))
    Track(FlingSearch:GetPropertyChangedSignal("Text"):Connect(function()
        Fling_RefreshPlayerList(FlingSearch.Text)
        Fling_UpdateStatus()
    end))
    Track(Players.PlayerAdded:Connect(function()
        Fling_RefreshPlayerList(FlingSearch.Text)
        Fling_UpdateStatus()
    end))
    Track(Players.PlayerRemoving:Connect(function(plr)
        local name = tostring(plr.Name)
        if Fling_SelectedTargets[name] then
            Fling_SelectedTargets[name] = nil
        end
        Fling_RefreshPlayerList(FlingSearch.Text)
        Fling_UpdateStatus()
    end))

    Fling_RefreshPlayerList("")
    Fling_UpdateStatus()
end

BuildFlingTab()

CreateSection(PH.Tab_Move, "Flight")
CreateToggle(PH.Tab_Move, "Fly [PgUp]", Config.Movement.Fly_Enabled, "Fly", nil)
CreateSlider(PH.Tab_Move, "Fly Speed", 50, 5000, math.clamp(Config.Movement.Fly_Speed or 200, 50, 5000), function(v) Config.Movement.Fly_Speed = v end,
    "Fly_Speed")
CreateToggle(PH.Tab_Move, "Camera-Aligned Fly", Config.Movement.Fly_CameraAlign, "Fly_CameraAlign", nil)
local freecamBtn = CreateToggle(PH.Tab_Move, "Freecam [P]", Config.Movement.Freecam_Enabled, "Freecam", nil)

if freecamBtn then freecamBtn.Visible = false end

CreateSlider(PH.Tab_Move, "Freecam Speed", 1, 50, math.floor((Config.Movement.Freecam_Speed or 1) * 10 + 0.5), function(v)
    local speed = v / 10
    Config.Movement.Freecam_Speed = speed
    local g = (getgenv and getgenv()) or _G
    g.PenguinHub_FreecamSpeed = speed
    _G.PenguinHub_FreecamSpeed = speed
    if UpdateStatusList then UpdateStatusList() end
end, "Freecam_Speed")

pcall(function()
    local g = getgenv and getgenv()
    if g then g.PenguinHub_SliderRefs = PH.UI_SliderRefs end
end)
CreateSection(PH.Tab_Move, "Other")
CreateToggle(PH.Tab_Move, "Noclip [PgDn]", Config.Movement.Noclip_Enabled, "Noclip", nil)
CreateToggle(PH.Tab_Move, "Infinite Jump", Config.Movement.InfJump, "InfJump", nil)
CreateToggle(PH.Tab_Move, "Click TP [Ctrl + Click]", Config.Movement.ClickTP, "Move_ClickTP",
    function(v) Config.Movement.ClickTP = v end)
CreateToggle(PH.Tab_Move, "CFrame Speed", Config.Movement.CFrameSpeed_Enabled, nil,
    function(v) Config.Movement.CFrameSpeed_Enabled = v end)
CreateSlider(PH.Tab_Move, "Speed Multiplier", 10, 50, math.clamp(math.floor((Config.Movement.CFrameSpeed_Multiplier or 1.3) * 10 + 0.5), 10, 50),
    function(v) Config.Movement.CFrameSpeed_Multiplier = v / 10 end, "CFrameSpeed_Mult")
CreateToggle(PH.Tab_Move, "Anti-Fling", Config.Movement.AntiFling, "Move_AntiFling",
    function(v) Config.Movement.AntiFling = v end)
CreateToggle(PH.Tab_Move, "Anti-AFK", Config.World.AntiAFK, "AntiAFK", nil)

task.spawn(function()
    task.wait(1.5)
    if not Config.World.AntiAFK then
        pcall(ToggleFeature, "AntiAFK")
    end
end)

CreateSection(PH.Tab_Move, "Troll")
CreateToggle(PH.Tab_Move, "Walk Backward", Config.Movement.TrollBackwalk, "Move_TrollBack",
    function(v) PH.TrollSet("back", v) end)
CreateToggle(PH.Tab_Move, "Upside Down Walk", Config.Movement.TrollUpsideDown, "Move_TrollUpside",
    function(v) PH.TrollSet("upside", v) end)

CreateSection(PH.Tab_Move, "Invisibility")
CreateToggle(PH.Tab_Move, "Invisible", Config.Movement.Invisible, "Move_Invisible",
    function(v) PH.InvisSet(v) end)

CreateSection(PH.Tab_World, "Environment")
CreateToggle(PH.Tab_World, "Fullbright", Config.World.Brightness, "Brightness", nil)
CreateToggle(PH.Tab_World, "Hide Nametag", Config.World.StreamerMode, "StreamerMode", nil)
CreateToggle(PH.Tab_World, "Instant Interact [ ]", Config.World.InstaInteract, "Interact", nil)
CreateToggle(PH.Tab_World, "Infinite Zoom", Config.World.InfiniteZoom, "InfiniteZoom", nil)
CreateToggle(PH.Tab_World, "Unlock Camera Mode", Config.World.UnlockCamera, "UnlockCamera", nil)
CreateToggle(PH.Tab_World, "NoClip Camera", Config.ESP.NoClipCamera, "NoClipCamera", nil)
CreateToggle(PH.Tab_World, "Clear Lighting (restore on off)", Config.World.ClearLighting, "ClearLighting", nil)

CreateSection(PH.Tab_Sword, "Combat Enhancements")
CreateToggle(PH.Tab_Sword, "Tool Hitbox", Config.Sword.Reach, "Reach", nil)
CreateSlider(PH.Tab_Sword, "Tool Hitbox Size", 2, 55, Config.Sword.ReachSize, function(v) Config.Sword.ReachSize = v end,
    "Sword_ReachSize")
CreateSlider(PH.Tab_Sword, "Tool Hitbox Transparency", 0, 100, (Config.Sword.ReachTransparency or 0.6) * 100,
    function(v) Config.Sword.ReachTransparency = v / 100 end, "Sword_ReachTransparency")
CreateToggle(PH.Tab_Sword, "Auto Swing (Spam)", Config.Sword.AutoSwing, "AutoSwing", nil)

CreateSection(PH.Tab_Sword, "Hitbox Expander")
local HitboxConfig = {
    Hitbox_Enabled = false,
    Hitbox_Size = 5,
    Hitbox_Transparency = 0.8,
    Hitbox_Original = setmetatable({}, { __mode = "k" }),
    NPCHitbox_Enabled = false,
    NPCHitbox_Size = 5,
    NPCHitbox_Transparency = 0.8,
    NPCHitbox_Original = setmetatable({}, { __mode = "k" })
}

CreateToggle(PH.Tab_Sword, "Enable Hitbox Expander", false, nil, function(v) HitboxConfig.Hitbox_Enabled = v end)
CreateSlider(PH.Tab_Sword, "Hitbox Size", 2, 50, 5, function(v) HitboxConfig.Hitbox_Size = v end, "Sword_Hitbox")
CreateSlider(PH.Tab_Sword, "Hitbox Transparency", 0, 100, 80, function(v) HitboxConfig.Hitbox_Transparency = v / 100 end,
    "Sword_HitboxTrans")

CreateToggle(PH.Tab_Sword, "Enable NPC Hitbox Expander", false, nil, function(v) HitboxConfig.NPCHitbox_Enabled = v end)
CreateSlider(PH.Tab_Sword, "NPC Hitbox Size", 2, 50, 5, function(v) HitboxConfig.NPCHitbox_Size = v end, "Sword_NPCHitbox")
CreateSlider(PH.Tab_Sword, "NPC Hitbox Transparency", 0, 100, 80,
    function(v) HitboxConfig.NPCHitbox_Transparency = v / 100 end, "Sword_NPCHitboxTrans")

task.spawn(function()
    while PH.Running do
        task.wait(0.5)
        if not PH.Running then break end
        if HitboxConfig.Hitbox_Enabled then
            local localChar = LocalPlayer.Character
            for _, p in ipairs(Players:GetPlayers()) do
                if p ~= LocalPlayer and p.Character and p.Character ~= localChar then
                    local hrp = p.Character:FindFirstChild("HumanoidRootPart")
                    if hrp then
                        local hb = HitboxConfig.Hitbox_Original[p]
                        if not hb or hb.Parent ~= p.Character then
                            hb = Instance.new("Part")
                            hb.Name = PH.ObfName.Hitbox
                            hb.Transparency = HitboxConfig.Hitbox_Transparency
                            hb.CanCollide = false
                            hb.CanTouch = true
                            hb.Massless = true
                            hb.Color = Color3.fromRGB(255, 255, 255)
                            hb.Parent = p.Character
                            CollectionService:AddTag(hb, PH.SHARED_TAG)

                            local weld = Instance.new("Weld", hb)
                            weld.Part0 = hrp
                            weld.Part1 = hb
                            HitboxConfig.Hitbox_Original[p] = hb
                        end
                        local targetSize = Vector3.new(HitboxConfig.Hitbox_Size, HitboxConfig.Hitbox_Size,
                            HitboxConfig.Hitbox_Size)
                        if hb.Size ~= targetSize then
                            hb.Size = targetSize
                        end
                        if hb.Transparency ~= HitboxConfig.Hitbox_Transparency then
                            hb.Transparency = HitboxConfig.Hitbox_Transparency
                        end
                    end
                end
            end
        else
            for p, hb in pairs(HitboxConfig.Hitbox_Original) do
                pcall(function() hb:Destroy() end)
                HitboxConfig.Hitbox_Original[p] = nil
            end
        end
    end

    for p, hb in pairs(HitboxConfig.Hitbox_Original) do
        pcall(function() hb:Destroy() end)
    end
end)

task.spawn(function()
    while PH.Running do
        task.wait(0.5)
        if not PH.Running then break end
        if HitboxConfig.NPCHitbox_Enabled then
            for _, npc in ipairs(PH.NPCs or {}) do
                local char = npc and npc.Char
                local root = npc and npc.Root
                if char and root and root.Parent and root:IsA("BasePart") then
                    local hb = HitboxConfig.NPCHitbox_Original[npc]
                    if not hb or hb.Parent ~= char then
                        hb = Instance.new("Part")
                        hb.Name = PH.ObfName.NPCHitbox
                        hb.Transparency = HitboxConfig.NPCHitbox_Transparency
                        hb.CanCollide = false
                        hb.CanTouch = true
                        hb.Massless = true
                        hb.Color = Color3.fromRGB(255, 255, 255)
                        hb.Parent = char
                        CollectionService:AddTag(hb, PH.SHARED_TAG)

                        local weld = Instance.new("Weld", hb)
                        weld.Part0 = root
                        weld.Part1 = hb
                        HitboxConfig.NPCHitbox_Original[npc] = hb
                    end
                    local targetSize = Vector3.new(HitboxConfig.NPCHitbox_Size, HitboxConfig.NPCHitbox_Size,
                        HitboxConfig.NPCHitbox_Size)
                    if hb.Size ~= targetSize then
                        hb.Size = targetSize
                    end
                    if hb.Transparency ~= HitboxConfig.NPCHitbox_Transparency then
                        hb.Transparency = HitboxConfig.NPCHitbox_Transparency
                    end
                end
            end
        else
            for npc, hb in pairs(HitboxConfig.NPCHitbox_Original) do
                pcall(function() hb:Destroy() end)
                HitboxConfig.NPCHitbox_Original[npc] = nil
            end
        end
    end

    for npc, hb in pairs(HitboxConfig.NPCHitbox_Original) do
        pcall(function() hb:Destroy() end)
    end
end)

PH.waySec = CreateSection(PH.Tab_Waypoints, "Save Waypoint")

function PH.SnapWaypointCFrame(cf)
    if not cf then return cf end
    local char = LocalPlayer.Character
    local params = RaycastParams.new()
    params.FilterType = Enum.RaycastFilterType.Exclude
    params.FilterDescendantsInstances = { char }
    local hit = workspace:Raycast(cf.Position + Vector3.new(0, 3, 0), Vector3.new(0, -60, 0), params)
    if not hit then return cf end

    local hipHeight = 3
    if char then
        local hrp = char:FindFirstChild("HumanoidRootPart")
        if hrp then
            local under = workspace:Raycast(hrp.Position + Vector3.new(0, 3, 0), Vector3.new(0, -60, 0), params)
            if under and hrp.Position.Y - under.Position.Y > 0.5 then
                hipHeight = hrp.Position.Y - under.Position.Y
            end
        end
    end

    local grounded = CFrame.new(Vector3.new(cf.Position.X, hit.Position.Y + hipHeight, cf.Position.Z))
    return grounded * cf.Rotation
end

PH.WaypointListFrame = nil

(function()
    local WaypointInput = Instance.new("TextBox", PH.waySec)
    WaypointInput.Size = UDim2.new(1, -10, 0, 28)
    WaypointInput.Position = UDim2.new(0, 5, 0, 0)
    WaypointInput.BackgroundColor3 = Theme.ToggleOff
    WaypointInput.PlaceholderText = "Waypoint name..."
    WaypointInput.Text = ""
    WaypointInput.TextColor3 = UI_TEXT_COLOR
    WaypointInput.PlaceholderColor3 = Theme.TextDesc
    WaypointInput.Font = Enum.Font.Gotham
    WaypointInput.TextSize = 12
    WaypointInput.ClearTextOnFocus = false
    Instance.new("UICorner", WaypointInput).CornerRadius = UDim.new(0, 4)
    Instance.new("UIPadding", WaypointInput).PaddingLeft = UDim.new(0, 5)

    local CurrentCoords = Instance.new("TextLabel", PH.waySec)
    CurrentCoords.Size = UDim2.new(1, -10, 0, 18)
    CurrentCoords.Position = UDim2.new(0, 5, 0, 0)
    CurrentCoords.BackgroundTransparency = 1
    CurrentCoords.Text = "XYZ: 0, 0, 0"
    CurrentCoords.TextColor3 = UI_TEXT_COLOR
    CurrentCoords.Font = Enum.Font.Gotham
    CurrentCoords.TextSize = 11
    CurrentCoords.TextXAlignment = Enum.TextXAlignment.Left

    task.spawn(function()
        while PH.Running do
            task.wait(0.2)
            pcall(function()
                local char = LocalPlayer.Character
                local hrp = char and char:FindFirstChild("HumanoidRootPart")
                if hrp then
                    local p = hrp.Position
                    CurrentCoords.Text = string.format("XYZ: %d, %d, %d", math.floor(p.X), math.floor(p.Y),
                        math.floor(p.Z))
                end
            end)
        end
    end)

    CreateButton(PH.Tab_Waypoints, "Save Current Position", Theme.AccentLit, function()
        local name = WaypointInput.Text
        if not name or name == "" then name = "Waypoint" .. tostring(os.time()) end
        pcall(function()
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            if hrp then
                if not PH.Waypoints[game.PlaceId] then PH.Waypoints[game.PlaceId] = {} end

                PH.Waypoints[game.PlaceId][name] = PH.SnapWaypointCFrame(hrp.CFrame)
                SaveWaypoints()
                UpdateWaypointList()
                WaypointInput.Text = ""
            end
        end)
    end)

    CreateToggle(PH.Tab_Waypoints, "Show Waypoint Beacons", Config.ESP.ShowWaypointBeacons or false, "ShowWaypointBeacons",
        function(v)
            Config.ESP.ShowWaypointBeacons = v
            if UpdateWaypointBeacons then
                UpdateWaypointBeacons()
            end
        end)

    PH.TourRunning = false
    local TourRunning = false
    local tourBtn
    tourBtn = CreateButton(PH.Tab_Waypoints, "Fly Tour (1 -> end)", Theme.AccentLit, function()
        if TourRunning then
            TourRunning = false
            PH.TourRunning = false
            return
        end
        local wp = PH.Waypoints[game.PlaceId]
        if not wp or not next(wp) then
            if Notify then Notify("Waypoints", "No waypoints saved here", 3) end
            return
        end
        local names = {}
        for name in pairs(wp) do names[#names + 1] = name end
        table.sort(names, function(a, b)
            local na, nb = tonumber(a), tonumber(b)
            if na and nb then return na < nb end
            if na then return true end
            if nb then return false end
            return a < b
        end)

        TourRunning = true
        PH.TourRunning = true
        if tourBtn then tourBtn.Text = "Stop Tour" end
        task.spawn(function()
            while TourRunning and PH.Running do
                for _, name in ipairs(names) do
                    local cf = wp[name]
                    while TourRunning and PH.Running and cf do
                        local char = LocalPlayer.Character
                        local hrp = char and char:FindFirstChild("HumanoidRootPart")
                        if not hrp then break end

                        if not hrp.Anchored then hrp.Anchored = true end
                        local dist = (hrp.Position - cf.Position).Magnitude
                        if dist < 4 then break end
                        local dt = RunService.RenderStepped:Wait()
                        local SPEED = Config.Movement.Fly_Speed or 120
                        local step = math.min(SPEED * dt, dist)
                        local newPos = hrp.Position + (cf.Position - hrp.Position).Unit * step
                        hrp.CFrame = CFrame.new(newPos, cf.Position)
                        hrp.AssemblyLinearVelocity = Vector3.zero
                    end
                    if not TourRunning then break end
                end
                task.wait(0.1)
            end
            TourRunning = false
            PH.TourRunning = false

            pcall(function()
                if not Config.Movement.Fly_Enabled then
                    PH.FlyRelease()
                end
            end)
            if tourBtn then tourBtn.Text = "Fly Tour (1 -> end)" end
        end)
    end)

    local savedWaypointsSec = CreateSection(PH.Tab_Waypoints, "Saved Waypoints")

    PH.WaypointListFrame = Instance.new("ScrollingFrame")
    PH.WaypointListFrame.Name = "WaypointListFrame"
    PH.WaypointListFrame.Size = UDim2.new(1, -10, 0, 300)
    PH.WaypointListFrame.Position = UDim2.new(0, 5, 0, 0)
    PH.WaypointListFrame.BackgroundTransparency = 1
    PH.WaypointListFrame.ScrollBarThickness = 3
    PH.WaypointListFrame.ScrollBarImageColor3 = UI_ACCENT
    PH.WaypointListFrame.CanvasSize = UDim2.new(0, 0, 0, 0)
    Instance.new("UIListLayout", PH.WaypointListFrame).Padding = UDim.new(0, 4)
    PH.WaypointListFrame.Parent = savedWaypointsSec

    local manSec = CreateSection(PH.Tab_Waypoints, "Manual Teleport")

    local ManualNameBox = Instance.new("TextBox", manSec)
    ManualNameBox.Size = UDim2.new(1, -10, 0, 26)
    ManualNameBox.Position = UDim2.new(0, 5, 0, 0)
    ManualNameBox.BackgroundColor3 = Theme.ToggleOff
    ManualNameBox.PlaceholderText = "Name"
    ManualNameBox.Text = ""
    ManualNameBox.TextColor3 = UI_TEXT_COLOR
    ManualNameBox.PlaceholderColor3 = Theme.TextDesc
    ManualNameBox.Font = Enum.Font.Gotham
    ManualNameBox.TextSize = 12
    ManualNameBox.ClearTextOnFocus = false
    Instance.new("UICorner", ManualNameBox).CornerRadius = UDim.new(0, 4)
    Instance.new("UIPadding", ManualNameBox).PaddingLeft = UDim.new(0, 5)

    local ManualTPFrame = Instance.new("Frame", manSec)
    ManualTPFrame.Size = UDim2.new(1, -10, 0, 28)
    ManualTPFrame.Position = UDim2.new(0, 5, 0, 0)
    ManualTPFrame.BackgroundTransparency = 1

    local ManualLayout = Instance.new("UIListLayout", ManualTPFrame)
    ManualLayout.FillDirection = Enum.FillDirection.Horizontal
    ManualLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
    ManualLayout.VerticalAlignment = Enum.VerticalAlignment.Center
    ManualLayout.Padding = UDim.new(0, 4)

    local function MakeCoordBox(ph)
        local b = Instance.new("TextBox", ManualTPFrame)
        b.Size = UDim2.new(0.22, 0, 1, 0)
        b.BackgroundColor3 = Theme.ToggleOff
        b.PlaceholderText = ph
        b.Text = ""
        b.TextColor3 = UI_TEXT_COLOR
        b.PlaceholderColor3 = Theme.TextDesc
        b.Font = Enum.Font.Gotham
        b.TextSize = 12
        b.ClearTextOnFocus = false
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 4)
        Instance.new("UIPadding", b).PaddingLeft = UDim.new(0, 5)
        return b
    end

    local XBox = MakeCoordBox("X")
    local YBox = MakeCoordBox("Y")
    local ZBox = MakeCoordBox("Z")

    local ManualTPBtn = Instance.new("TextButton", ManualTPFrame)
    ManualTPBtn.Size = UDim2.new(0.15, 0, 1, 0)
    ManualTPBtn.BackgroundColor3 = Theme.ToggleOff
    ManualTPBtn.Text = "TP"
    ManualTPBtn.TextColor3 = UI_TEXT_COLOR
    ManualTPBtn.Font = Enum.Font.GothamBold
    ManualTPBtn.TextSize = 11
    ManualTPBtn.AutoButtonColor = false
    Instance.new("UICorner", ManualTPBtn).CornerRadius = UDim.new(0, 4)
    local ManualTPStroke = Instance.new("UIStroke", ManualTPBtn)
    ManualTPStroke.Color = Theme.AccentLit
    ManualTPStroke.Thickness = 1

    local function finiteCoord(v) return type(v) == "number" and v == v and v ~= math.huge and v ~= -math.huge end

    ManualTPBtn.MouseButton1Click:Connect(function()
        pcall(function()
            local x = tonumber(XBox.Text)
            local y = tonumber(YBox.Text)
            local z = tonumber(ZBox.Text)
            if not (finiteCoord(x) and finiteCoord(y) and finiteCoord(z)) then
                if Notify then Notify("Waypoints", "X, Y, Z must be finite numbers", 3) end
                return
            end
            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            if hrp then
                hrp.CFrame = CFrame.new(x, y + 3, z)
            end
        end)
    end)

    local ManualSaveBtn = Instance.new("TextButton", ManualTPFrame)
    ManualSaveBtn.Size = UDim2.new(0.15, 0, 1, 0)
    ManualSaveBtn.BackgroundColor3 = Theme.ToggleOff
    ManualSaveBtn.Text = "SAVE"
    ManualSaveBtn.TextColor3 = UI_TEXT_COLOR
    ManualSaveBtn.Font = Enum.Font.GothamBold
    ManualSaveBtn.TextSize = 10
    ManualSaveBtn.AutoButtonColor = false
    Instance.new("UICorner", ManualSaveBtn).CornerRadius = UDim.new(0, 4)
    local ManualSaveStroke = Instance.new("UIStroke", ManualSaveBtn)
    ManualSaveStroke.Color = Theme.AccentLit
    ManualSaveStroke.Thickness = 1

    ManualSaveBtn.MouseButton1Click:Connect(function()
        pcall(function()
            local x = tonumber(XBox.Text)
            local y = tonumber(YBox.Text)
            local z = tonumber(ZBox.Text)
            if not (finiteCoord(x) and finiteCoord(y) and finiteCoord(z)) then
                if Notify then Notify("Waypoints", "X, Y, Z must be finite numbers", 3) end
                return
            end
            if not PH.Waypoints[game.PlaceId] then PH.Waypoints[game.PlaceId] = {} end
            local name = ManualNameBox.Text
            if name then name = name:gsub("^%s+", ""):gsub("%s+$", "") end
            if not name or name == "" then
                local n = 1
                while PH.Waypoints[game.PlaceId][tostring(n)] do n = n + 1 end
                name = tostring(n)
            end
            PH.Waypoints[game.PlaceId][name] = CFrame.new(x, y, z)
            SaveWaypoints()
            UpdateWaypointList()
            ManualNameBox.Text = ""
            if Notify then Notify("Waypoints", "Saved waypoint '" .. name .. "'", 3) end
        end)
    end)
end)()

PH.WaypointRows = {}

PH.WaypointQuickFrame = Instance.new("Frame", PH.ScreenGui)
PH.WaypointQuickFrame.Name = "WaypointQuickAccess"
PH.WaypointQuickFrame.Size = UDim2.new(0, 200, 0, 20)
PH.WaypointQuickFrame.Position = UDim2.new(1, -410, 0, 50)
PH.WaypointQuickFrame.BackgroundTransparency = 1
PH.WaypointQuickFrame.Active = true
PH.WaypointQuickFrame.Draggable = true

PH.WaypointDragHandle = Instance.new("Frame", PH.WaypointQuickFrame)
PH.WaypointDragHandle.Name = "Handle"
PH.WaypointDragHandle.Size = UDim2.new(1, 0, 0, 4)
PH.WaypointDragHandle.BackgroundColor3 = Theme.BorderHi
PH.WaypointDragHandle.BackgroundTransparency = 0.7
PH.WaypointDragHandle.BorderSizePixel = 0
Instance.new("UICorner", PH.WaypointDragHandle).CornerRadius = UDim.new(0, 2)

PH.WaypointQuickList = Instance.new("Frame", PH.WaypointQuickFrame)
PH.WaypointQuickList.Name = "List"
PH.WaypointQuickList.Size = UDim2.new(1, 0, 0, 0)
PH.WaypointQuickList.Position = UDim2.new(0, 0, 0, 6)
PH.WaypointQuickList.BackgroundTransparency = 1

PH.WaypointQuickLayout = Instance.new("UIListLayout", PH.WaypointQuickList)
PH.WaypointQuickLayout.Padding = UDim.new(0, 2)
PH.WaypointQuickLayout.SortOrder = Enum.SortOrder.Name

PH.WaypointQuickRows = {}

function PH.UpdateQuickWaypointList()
    local currentWaypoints = PH.Waypoints[game.PlaceId] or {}
    local currentNames = {}
    for name, cf in pairs(currentWaypoints) do
        currentNames[name] = true
        if not PH.WaypointQuickRows[name] then
            local f = Instance.new("Frame", PH.WaypointQuickList)
            f.Name = "QL_" .. name
            f.Size = UDim2.new(1, 0, 0, 24)
            f.BackgroundTransparency = 0.4
            f.BackgroundColor3 = UI_ACCENT_3
            f.BorderSizePixel = 0
            Instance.new("UICorner", f).CornerRadius = UDim.new(0, 4)

            local lbl = Instance.new("TextLabel", f)
            lbl.Size = UDim2.new(1, -38, 1, 0)
            lbl.Position = UDim2.new(0, 6, 0, 0)
            lbl.BackgroundTransparency = 1
            lbl.Text = name
            lbl.TextColor3 = UI_TEXT_COLOR
            lbl.Font = Enum.Font.GothamBold
            lbl.TextSize = 11
            lbl.TextXAlignment = Enum.TextXAlignment.Left
            lbl.TextTruncate = Enum.TextTruncate.AtEnd

            local tpBtn = Instance.new("TextButton", f)
            tpBtn.Size = UDim2.new(0, 28, 0, 20)
            tpBtn.Position = UDim2.new(1, -30, 0.5, -10)
            tpBtn.BackgroundColor3 = Theme.Accent
            tpBtn.Text = "TP"
            tpBtn.TextColor3 = UI_TEXT_COLOR
            tpBtn.Font = Enum.Font.GothamBold
            tpBtn.TextSize = 9
            tpBtn.AutoButtonColor = false
            Instance.new("UICorner", tpBtn).CornerRadius = UDim.new(0, 4)

            tpBtn.MouseButton1Click:Connect(function()
                pcall(function()
                    local char = LocalPlayer.Character
                    local hrp = char and char:FindFirstChild("HumanoidRootPart")
                    if hrp and cf then
                        hrp.CFrame = PH.SnapWaypointCFrame(cf)
                    end
                end)
            end)
            PH.WaypointQuickRows[name] = f
        end
    end

    for name, f in pairs(PH.WaypointQuickRows) do
        if not currentNames[name] then
            pcall(function() f:Destroy() end)
            PH.WaypointQuickRows[name] = nil
        end
    end

    local count = 0
    for _ in pairs(currentWaypoints) do count = count + 1 end
    local listHeight = count * 26
    PH.WaypointQuickList.Size = UDim2.new(1, 0, 0, listHeight)
    PH.WaypointQuickFrame.Size = UDim2.new(0, 200, 0, listHeight + 8)
    local hasAny = count > 0
    PH.WaypointQuickFrame.Visible = hasAny
end

UpdateWaypointList = function()

    local function MkSmallBtn(txt, color, parent)
        local b = Instance.new("TextButton", parent)
        b.Size = UDim2.new(0, 32, 0, 20)
        b.BackgroundColor3 = Theme.ToggleOff
        b.Text = txt
        b.TextColor3 = UI_TEXT_COLOR
        b.Font = Enum.Font.GothamBold
        b.TextSize = 9
        b.AutoButtonColor = false
        b.ZIndex = 8
        Instance.new("UICorner", b).CornerRadius = UDim.new(0, 4)
        local stroke = Instance.new("UIStroke", b)
        stroke.Color = color
        stroke.Thickness = 1
        return b
    end

    local currentWaypoints = PH.Waypoints[game.PlaceId] or {}
    local currentNames = {}
    for name, cf in pairs(currentWaypoints) do
        currentNames[name] = true
        if not PH.WaypointRows[name] then
            local frame = Instance.new("Frame", PH.WaypointListFrame)
            frame.Size = UDim2.new(1, -8, 0, 28)
            frame.BackgroundColor3 = UI_ACCENT_3
            frame.ZIndex = 6
            Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 4)

            frame.MouseEnter:Connect(function()
                if TweenService then
                    pcall(function()
                        TweenService:Create(frame, TweenInfo.new(0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                            { BackgroundColor3 = Theme.Card }):Play()
                    end)
                end
            end)
            frame.MouseLeave:Connect(function()
                if TweenService then
                    pcall(function()
                        TweenService:Create(frame, TweenInfo.new(0.18, Enum.EasingStyle.Quad, Enum.EasingDirection.Out),
                            { BackgroundColor3 = UI_ACCENT_3 }):Play()
                    end)
                end
            end)

            local lbl = Instance.new("TextLabel", frame)
            lbl.Size = UDim2.new(1, -75, 1, 0)
            lbl.Position = UDim2.new(0, 8, 0, 0)
            lbl.BackgroundTransparency = 1
            lbl.Text = name
            lbl.TextColor3 = UI_TEXT_COLOR
            lbl.Font = Enum.Font.Gotham
            lbl.TextSize = 10
            lbl.TextXAlignment = Enum.TextXAlignment.Left
            lbl.TextTruncate = Enum.TextTruncate.AtEnd
            lbl.ZIndex = 7

            local btnFrame = Instance.new("Frame", frame)
            btnFrame.Size = UDim2.new(0, 70, 0, 20)
            btnFrame.Position = UDim2.new(1, -72, 0.5, -10)
            btnFrame.BackgroundTransparency = 1
            btnFrame.ZIndex = 7
            local bl = Instance.new("UIListLayout", btnFrame)
            bl.FillDirection = Enum.FillDirection.Horizontal
            bl.HorizontalAlignment = Enum.HorizontalAlignment.Right
            bl.Padding = UDim.new(0, 3)

            local tpBtn = MkSmallBtn("TP", Theme.AccentLit, btnFrame)
            tpBtn.MouseButton1Click:Connect(function()
                pcall(function()
                    local char = LocalPlayer.Character
                    local hrp = char and char:FindFirstChild("HumanoidRootPart")
                    if hrp and cf then
                        hrp.CFrame = PH.SnapWaypointCFrame(cf)
                    end
                end)
            end)

            local delBtn = MkSmallBtn("X", Theme.Danger, btnFrame)
            delBtn.MouseButton1Click:Connect(function()
                pcall(function()
                    if PH.Waypoints[game.PlaceId] then
                        PH.Waypoints[game.PlaceId][name] = nil
                        SaveWaypoints()
                        UpdateWaypointList()
                    end
                end)
            end)

            PH.WaypointRows[name] = { Frame = frame }
        end
    end

    local ySize = 0
    for name, row in pairs(PH.WaypointRows) do
        if not currentNames[name] then
            pcall(function() row.Frame:Destroy() end)
            PH.WaypointRows[name] = nil
        else
            ySize = ySize + 32
        end
    end

    pcall(function()
        local listLayout = PH.WaypointListFrame:FindFirstChildOfClass("UIListLayout")
        if listLayout then
            PH.WaypointListFrame.CanvasSize = UDim2.new(0, 0, 0, math.max(300, listLayout.AbsoluteContentSize.Y + 10))
        else
            PH.WaypointListFrame.CanvasSize = UDim2.new(0, 0, 0, math.max(300, ySize + 10))
        end
    end)

    if UpdateWaypointBeacons then
        UpdateWaypointBeacons()
    end
    PH.UpdateQuickWaypointList()
end

UpdateWaypointList()

CreateSection(PH.Tab_Minimap, "Minimap Configuration")

CreateToggle(PH.Tab_Minimap, "Enable Minimap", Config.Minimap.Enabled or false, "Minimap_Enabled", function(v)
    Config.Minimap.Enabled = v
    UpdateMinimapSettings()
end)

CreateToggle(PH.Tab_Minimap, "Pin Minimap (Pan View)", PH.MinimapPinned, "Minimap_Pinned", function(v)
    PH.MinimapPinned = v
    if not PH.MinimapPinned then
        PH.MinimapOffset = Vector3.new(0, 0, 0)
    end
    if PH.updatePinUI then PH.updatePinUI() end
end)

CreateSelector(PH.Tab_Minimap, "Minimap Style", { "Circular", "Square" }, Config.Minimap.RadarStyle or "Circular",
    function(val)
        Config.Minimap.RadarStyle = val
        UpdateMinimapSettings()
    end)

CreateSelector(PH.Tab_Minimap, "Rotation Mode", { "Camera", "Character", "North" }, Config.Minimap.RotationMode or "Camera",
    function(val)
        Config.Minimap.RotationMode = val
    end)

CreateSlider(PH.Tab_Minimap, "Range (Studs)", 5, 3000, Config.Minimap.Range or 150, function(v)
    Config.Minimap.Range = v
end, "Minimap_Range")

CreateSlider(PH.Tab_Minimap, "Size (Pixels)", 100, 500, Config.Minimap.Size or 150, function(v)
    Config.Minimap.Size = v
    UpdateMinimapSettings()
end, "Minimap_Size")

CreateSection(PH.Tab_Minimap, "Radar Blips")

CreateToggle(PH.Tab_Minimap, "Show Players", Config.Minimap.ShowPlayers ~= false, "Minimap_ShowPlayers", function(v)
    Config.Minimap.ShowPlayers = v
end)

CreateToggle(PH.Tab_Minimap, "Show Player Dots", Config.Minimap.ShowPlayerDots ~= false, "Minimap_ShowPlayerDots",
    function(v)
        Config.Minimap.ShowPlayerDots = v
    end)

CreateToggle(PH.Tab_Minimap, "Show Player Avatars", Config.Minimap.ShowPlayerAvatars ~= false, "Minimap_ShowPlayerAvatars",
    function(v)
        Config.Minimap.ShowPlayerAvatars = v
    end)

CreateToggle(PH.Tab_Minimap, "Show NPCs", Config.Minimap.ShowNPCs ~= false, "Minimap_ShowNPCs", function(v)
    Config.Minimap.ShowNPCs = v
end)

CreateToggle(PH.Tab_Minimap, "Show Waypoints", Config.Minimap.ShowWaypoints ~= false, "Minimap_ShowWaypoints", function(v)
    Config.Minimap.ShowWaypoints = v
end)

CreateSection(PH.Tab_Cfg, "UI Settings")
CreateSlider(PH.Tab_Cfg, "Stick Offset Studs (-front/+behind)", -20, 20, Config.Movement.StickFrontStuds or -3, function(v)
    Config.Movement.StickFrontStuds = v
end, "Move_StickOffset")
CreateToggle(PH.Tab_Cfg, "Show Status List", Config.UI.ShowStatusList, nil, function(v)
    Config.UI.ShowStatusList = v
    UpdateStatusList()
end)
CreateToggle(PH.Tab_Cfg, "Hide Roblox Topbar Icons", Config.UI.HideTopbarIcons, nil, function(v)
    Config.UI.HideTopbarIcons = v

    if v then
        if PH.HideTopbar then pcall(PH.HideTopbar) end
    elseif PH.RestoreTopbarIcons then
        pcall(PH.RestoreTopbarIcons)
    end
end)

do
    CreateSection(PH.Tab_Cfg, "Player Roster Window")

    local rosterToggle
    local function SyncRosterToggle(on)
        if rosterToggle then pcall(PH.SetToggleVisual, rosterToggle, on) end
        local g = getgenv and getgenv()
        if g then g.PenguinHub_RosterOn = on end
    end

    rosterToggle = CreateToggle(PH.Tab_Cfg, "Show Player Roster", true, nil, function(v)
        PH.RosterSet(v)
    end)

    PH.RosterRefreshToggle = function()
        local g = getgenv and getgenv()
        SyncRosterToggle((g and g.PenguinHub_RosterOn) == true)
    end
end

do
    CreateSection(PH.Tab_Cfg, "Chat Log Window")

    local chatLogToggle
    local function SyncChatLogToggle(on)
        if chatLogToggle then pcall(PH.SetToggleVisual, chatLogToggle, on) end
        local g = getgenv and getgenv()
        if g then g.PenguinHub_ChatLogOn = on end
    end

    chatLogToggle = CreateToggle(PH.Tab_Cfg, "Show Chat Log Window", true, nil, function(v)
        PH.ChatLogSet(v)
    end)

    PH.ChatLogRefreshToggle = function()
        local g = getgenv and getgenv()
        SyncChatLogToggle((g and g.PenguinHub_ChatLogOn) == true)
    end
end

CreateSection(PH.Tab_Cfg, "Volume Settings")

CreateSlider(PH.Tab_Cfg, "Game Volume (%)", 0, 100, math.clamp(Config.Audio.GameVolume or 100, 0, 100), function(v)
    Config.Audio.GameVolume = math.clamp(v, 0, 100)
    AudioState.UpdateGameVolume()
end, "Audio_GameVolume")

CreateSection(PH.Tab_Cfg, "Server Utilities")
CreateButton(PH.Tab_Cfg, "Copy Place ID", Theme.AccentLit, function()
    local placeId = tostring(game.PlaceId)
    local success = pcall(function()
        if setclipboard then
            setclipboard(placeId)
        elseif toclipboard then
            toclipboard(placeId)
        else
            error("Clipboard not supported")
        end
    end)
    if success then
        Notify("Copied", "Place ID copied to clipboard: " .. placeId, 3)
    else
        Notify("Error", "Your exploit does not support clipboard functions", 3)
    end
end)
CreateButton(PH.Tab_Cfg, "Copy Job ID", Theme.AccentLit, function()
    local jobId = tostring(game.JobId)
    local success = pcall(function()
        if setclipboard then
            setclipboard(jobId)
        elseif toclipboard then
            toclipboard(jobId)
        else
            error("Clipboard not supported")
        end
    end)
    if success then
        Notify("Copied", "Job ID copied to clipboard", 3)
    else
        Notify("Error", "Your exploit does not support clipboard functions", 3)
    end
end)

CreateSection(PH.Tab_Cfg, "Config Management")

if setfpscap then
    local savedFps = math.clamp(tonumber(Config.UI.FpsCap) or 60, 30, 360)
    CreateSlider(PH.Tab_Cfg, "FPS Cap", 30, 360, savedFps, function(v)
        Config.UI.FpsCap = v
        setfpscap(v)
    end, "FPS_Cap")
    pcall(setfpscap, savedFps)
end

CreateSection(PH.Tab_Cfg, "Script Management", "Right")
CreateButton(PH.Tab_Cfg, "UNLOAD SCRIPT", Color3.fromRGB(127, 25, 25), function()
    Unload()
end)

CreateSection(PH.Tab_Scripts, "External Scripts")
local ScriptStatus = PH.Tab_Scripts.CreateLabel("")

local ExternalScripts = {
    {
        Name = "Cobalt",
        Version = "2.2.5.18",
        URL = "https://gist.githubusercontent.com/hirosisa/a8209444e047574affc7dbc0a0c2734e/raw/051c55fd2c67bf3db056eb35dda05df415bc4519/cobalt.luau",
        IsRunning = function() return getgenv().CobaltInitialized == true end,
        RunningMsg = "already running. Close it with its own X button first.",
    },
    {
        Name = "Dex++",
        Version = "3.0",
        URL = "https://gist.githubusercontent.com/hirosisa/8658c18214c31f770c20dc996c59063d/raw/8015f99fde1fffde5a6693b0d0b3ffd91dde9e0a/dex.lua",
        IsRunning = function()
            return getgenv().DexPlusPlus ~= nil and getgenv().DexPlusPlusUnloaded ~= true
        end,
        RunningMsg = "already open. Close it with its X button first.",
    },
    {
        Name = "Infinite Yield",
        Version = "6.4.2",
        URL = "https://gist.githubusercontent.com/hirosisa/fca3afff8d4d45964982e008f2faef08/raw/ffdbc285381a9c03bc7f3e7245e2fb368db87c62/infiteyield.lua",
        IsRunning = function() return getgenv().IY_LOADED == true end,
        RunningMsg = "already running. Type unload in its box first.",
    },
}

local function FetchScript(url)
    if not game.HttpGet then return nil, "HttpGet unavailable" end

    local ok, body = pcall(function() return game:HttpGet(url) end)
    if ok and type(body) == "string" and #body > 0 then
        return body
    end

    local err = ok and "empty response" or tostring(body)
    local requester = request or http_request or (syn and syn.request)
    if requester then
        local ok2, res = pcall(requester, { Url = url, Method = "GET" })
        if ok2 and type(res) == "table" and type(res.Body) == "string" and #res.Body > 0 then
            return res.Body
        end
    end

    return nil, err
end

local function LaunchExternal(entry, btn)
    local okRun, isRunning = pcall(entry.IsRunning)
    if okRun and isRunning then
        ScriptStatus.SetText(entry.Name .. ": " .. entry.RunningMsg)
        return
    end

    local label = entry.Name .. "  v" .. entry.Version
    btn.Text = entry.Name .. " - loading ..."

    task.spawn(function()
        local source, err = FetchScript(entry.URL)

        if not source then
            btn.Text = label
            ScriptStatus.SetText(entry.Name .. ": download failed. " .. tostring(err))
            return
        end

        local fn, compileErr = loadstring(source)
        if not fn then
            btn.Text = label
            ScriptStatus.SetText(entry.Name .. ": compile failed. " .. tostring(compileErr))
            return
        end

        local ran, runErr = pcall(fn)
        btn.Text = label

        if ran then
            ScriptStatus.SetText(entry.Name .. " loaded.")
        else
            ScriptStatus.SetText(entry.Name .. ": error. " .. tostring(runErr))
        end
    end)
end

for _, entry in ipairs(ExternalScripts) do
    local btn
    btn = CreateButton(PH.Tab_Scripts, entry.Name .. "  v" .. entry.Version, Theme.AccentLit, function()
        LaunchExternal(entry, btn)
    end)
end

task.spawn(function()
    CreateSection(PH.Tab_Diag, "Performance Monitor")
    local Lbl_FPS = PH.Tab_Diag.CreateLabel("FPS: --")
    local Lbl_Ping = PH.Tab_Diag.CreateLabel("Ping: --ms")
    local Lbl_LagSource = PH.Tab_Diag.CreateLabel("Lag Source: None")

 local missingCaps = {}
 for _, capName in ipairs({"mousemove", "drawing", "writefile", "readfile", "makefolder", "cloneref", "queue_on_teleport"}) do
 if not PH.Caps[capName] then missingCaps[#missingCaps + 1] = capName end
 end
 local Lbl_Caps = PH.Tab_Diag.CreateLabel(#missingCaps == 0 and "caps: all present" or ("caps missing: " .. table.concat(missingCaps, ", ")))

local Lbl_Errors = PH.Tab_Diag.CreateLabel("errors: none")

    CreateSection(PH.Tab_Diag, "Subsystem Timings (ms)")

    local timingNames = {}
    for name in pairs(subsystemDurations) do
        timingNames[#timingNames + 1] = name
    end
    table.sort(timingNames)

    local SubsystemLabels = {}
    for _, name in ipairs(timingNames) do
        SubsystemLabels[name] = PH.Tab_Diag.CreateLabel(name .. ": --")
    end
    CreateButton(PH.Tab_Diag, "Reset Peak / Avg", nil, function()
        PH.PerfResetStats()
    end)

    CreateSection(PH.Tab_Diag, "Storage & Object Counts")

    local Lbl_PlayerCount = PH.Tab_Diag.CreateLabel("Tracked Players: 0")
    local Lbl_NPCCount = PH.Tab_Diag.CreateLabel("NPC ESPs: 0")
    local Lbl_ItemCount = PH.Tab_Diag.CreateLabel("Item ESPs: 0")
    local Lbl_TriggerCount = PH.Tab_Diag.CreateLabel("Trigger ESPs: 0")

    CreateSection(PH.Tab_Diag, "Errors")
    local Lbl_ErrCount = PH.Tab_Diag.CreateLabel("Caught Errors: 0")
    local Lbl_ErrLast = PH.Tab_Diag.CreateLabel("Last: none")

    local function countTable(t)
        local c = 0
        for _ in pairs(t) do c = c + 1 end
        return c
    end

    while PH.Running do
        task.wait(0.5)
        pcall(function()
            local now = os.clock()

            Lbl_FPS.SetText(string.format("FPS: %d", fpsVal or 0))
            Lbl_Ping.SetText(string.format("Ping: %dms", pingVal or 0))

            local lagSource = (now < lagSpikeTimer) and lastSpikeSource or "None"
            if lagSource == "" then lagSource = "None" end
            Lbl_LagSource.SetText("Lag Source: " .. tostring(lagSource))

 local totalErrs = PH.Debug.TotalErrors()
 if totalErrs == 0 then
 Lbl_Errors.SetText("errors: none")
 else
 local lastErr = PH.Debug.Last()
 Lbl_Errors.SetText(string.format("errors: %d (last: %s, x%d)",
 totalErrs, tostring(lastErr and lastErr.Scope or "?"), lastErr and lastErr.Count or 0))
 end

            local snap = PH.PerfSnapshot()
            for _, name in ipairs(timingNames) do
                local label = SubsystemLabels[name]
                local d = snap[name]
                if label then
                    if d then
                        label.SetText(string.format("%s: %.2f  pk %.2f  av %.2f", name, d.Last, d.Peak, d.Avg))
                    else
                        label.SetText(name .. ": --")
                    end
                end
            end

            Lbl_PlayerCount.SetText("Tracked Players: " .. countTable(PH.ESP_Storage))
            Lbl_NPCCount.SetText("NPC ESPs: " .. countTable(PH.NPC_Storage))
            Lbl_ItemCount.SetText("Item ESPs: " .. countTable(PH.Item_Storage))
            Lbl_TriggerCount.SetText("Trigger ESPs: " .. countTable(PH.Trigger_Storage))

            Lbl_ErrCount.SetText("Caught Errors: " .. tostring(PH.Debug.TotalErrors()))
            local lastErr = PH.Debug.Last()
            if lastErr then
                local msg = tostring(lastErr.Err)
                if #msg > 60 then msg = msg:sub(1, 57) .. "..." end
                local suffix = (lastErr.Count or 1) > 1 and (" x" .. tostring(lastErr.Count)) or ""
                Lbl_ErrLast.SetText("Last: [" .. tostring(lastErr.Scope) .. "] " .. msg .. suffix)
            else
                Lbl_ErrLast.SetText("Last: none")
            end
        end)
    end
end)

function PH.UpdateFriendStatus(p)
    task.spawn(function()
        local success, isFriend = pcall(function() return LocalPlayer:IsFriendsWith(p.UserId) end)
        if success then
            PH.FriendCache[p] = isFriend
            if UpdatePlayerList then UpdatePlayerList() end
        end
    end)
end

if not getgenv().PenguinHub_PlayerConnections then getgenv().PenguinHub_PlayerConnections = {} end
PH.PlayerConnections = getgenv().PenguinHub_PlayerConnections

function PH.MonitorPlayer(p)
    if not p or PH.PlayerConnections[p] then return end
    PH.PlayerConnections[p] = {}

    local function HookChar(char)
        if not char then return; end
        task.spawn(function()
            local hum = char:WaitForChild("Humanoid", 10)
            if hum then
                if Config.World.StreamerMode and p ~= LocalPlayer then
                    pcall(function()
                        if PH.StreamerMode_OriginalHumanoidDisplay[hum] == nil then
                            PH.StreamerMode_OriginalHumanoidDisplay[hum] = {
                                DisplayDistanceType = hum.DisplayDistanceType,
                                NameDisplayDistance = hum.NameDisplayDistance,
                                HealthDisplayDistance = hum.HealthDisplayDistance,
                            }
                        end
                        hum.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
                        hum.NameDisplayDistance = 0
                        hum.HealthDisplayDistance = 0
                    end)
                end
                if PH.PlayerConnections[p]["Died"] then
                    pcall(function() PH.PlayerConnections[p]["Died"]:Disconnect() end)
                end
                local conn = hum.Died:Connect(function()
                    if UpdatePlayerList then UpdatePlayerList() end
                end)
                PH.PlayerConnections[p]["Died"] = conn
            end
        end)
    end

    if p.Character then HookChar(p.Character) end

    local addedConn = p.CharacterAdded:Connect(function(c)
        HookChar(c)
        if UpdatePlayerList then UpdatePlayerList() end
    end)
    PH.PlayerConnections[p]["CharacterAdded"] = addedConn
end

PopulatePlayerCards = function()
    for _, p in ipairs(Players:GetPlayers()) do
        PH.AddPlayerCard(p)
        PH.UpdateFriendStatus(p)
        PH.MonitorPlayer(p)
    end
    UpdatePlayerList()
end

PopulatePlayerCards()
RebuildESPPlayerCache()

PH._npcSet = {}

function PH.AddNPC(model)
    if not model or not model.Parent then return end
    if not model:IsA("Model") then return end

    local hum = model:FindFirstChildOfClass("Humanoid")
    local root = model:FindFirstChild("HumanoidRootPart") or PH.GetModelRootPart(model)

    if hum and root then
        if not Players:GetPlayerFromCharacter(model) then
            if PH.AllNPCs[model] then return end

            PH.AllNonHumanoidModels[model] = nil

            local npcData = { Char = model, Root = root, Hum = hum, Head = model:FindFirstChild("Head") or root }
            PH.AllNPCs[model] = npcData

            if not PH._npcSet[model] then
                PH._npcSet[model] = true
                table.insert(PH.NPCs, npcData)
            end

            local conn
            conn = model.AncestryChanged:Connect(function(_, parent)
                if not parent then

                    if PH.Sticking_Target == model then PH.Sticking_Target = nil end
                    PH.AllNPCs[model] = nil
                    for i, n in ipairs(PH.NPCs) do
                        if n.Char == model then
                            table.remove(PH.NPCs, i)
                            break
                        end
                    end
                    PH._npcSet[model] = nil
                    if PH.NPC_Storage[model] then
                        for key, d in pairs(PH.NPC_Storage[model]) do
                            if key ~= "Char" then
                                pcall(function()
                                    if typeof(d) == "Instance" then
                                        d:Destroy()
                                    else
                                        if d and d.Visible ~= nil then d.Visible = false end
                                        if d and d.Remove then d:Remove() end
                                        if d and d.Destroy then d:Destroy() end
                                    end
                                end)
                            end
                        end
                        PH.NPC_Storage[model] = nil
                    end
                    _Untrack(conn)
                end
            end)
            Track(conn)
        end
    end
end

local function IsStaticModel(model)
    local hasUnanchored = false
    local hasAnimator = false
    for _, d in ipairs(model:GetDescendants()) do
        if d:IsA("BasePart") then
            if not d.Anchored then
                hasUnanchored = true
            end
        elseif d:IsA("Animator") or d:IsA("AnimationController") then
            hasAnimator = true
        end
        if hasUnanchored or hasAnimator then
            break
        end
    end
    return not (hasUnanchored or hasAnimator)
end

function PH.AddNonHumanoidModel(model, knownDynamic)
    if not model or not model.Parent then return end
    if not model:IsA("Model") then return end
    if Players:GetPlayerFromCharacter(model) then return end
    if PH.AllNPCs[model] then return end
    if PH.AllNonHumanoidModels[model] then return; end

    if not knownDynamic and IsStaticModel(model) then return end

    local root = PH.GetModelRootPart(model)
    if not root then return; end

    local npcData = {
        Char = model,
        Root = root,
        Head = model:FindFirstChild("Head") or root,
        NonHumanoid = true,
        HasAnimator = PH.HasAnyAnimator and PH.HasAnyAnimator(model) or false
    }
    PH.AllNonHumanoidModels[model] = npcData

    local conn
    conn = model.AncestryChanged:Connect(function(_, parent)
        if not parent then
            PH.AllNonHumanoidModels[model] = nil
            _Untrack(conn)
        end
    end)
    Track(conn)
end

task.delay(3, function()
    if PH.Running then
        PopulatePlayerCards(); RebuildESPPlayerCache()
    end
end)
Track(Players.PlayerAdded:Connect(function(p)
    if not PH.Running then return end
    PH.AddPlayerCard(p)
    PH.UpdateFriendStatus(p)
    PH.MonitorPlayer(p)
    AddLog(p, "JOINED")
    RebuildESPPlayerCache()
    task.delay(1, function() if UpdatePlayerList then UpdatePlayerList() end end)
end))
Track(Players.PlayerRemoving:Connect(function(p)
    if not PH.Running then return end
    pcall(function()
        if PH.ESP_Storage[p] then
            for key, obj in pairs(PH.ESP_Storage[p]) do
                if key ~= "Char" then
                    pcall(function()
                        if typeof(obj) == "Instance" then
                            obj:Destroy()
                        else
                            if obj.Visible ~= nil then obj.Visible = false end
                            if obj.Remove then obj:Remove() end
                            if obj.Destroy then obj:Destroy() end
                        end
                    end)
                end
            end
            PH.ESP_Storage[p] = nil
        end

        if PH.PlayerScroll:FindFirstChild("Card_" .. p.UserId) then
            PH.PlayerScroll["Card_" .. p.UserId]:Destroy()
        end
        Config.ESP.PlayerVisibility[tostring(p.UserId)] = nil
        if PH.Sticking_Target == p then PH.Sticking_Target = nil end
        if PH.Spectating_Target == p then
            PH.Spectating_Target = nil
            pcall(function()
                Camera.CameraSubject = LocalPlayer.Character:FindFirstChildOfClass("Humanoid")
            end)
        end
        PH.PlayerCardUpdates[p] = nil
        PH.FriendCache[p] = nil

        pcall(function()
            AudioState.WiretappedPlayers[p] = nil
            local wire = AudioState.ActiveWiretapWires[p]
            if wire then pcall(function() wire:Destroy() end) end
            AudioState.ActiveWiretapWires[p] = nil
            local cache = AudioState.WiretappedHeadsCache[p]
            if cache then
                pcall(function()
                    if cache.neck and cache.neck.Parent then cache.neck.Enabled = true end
                    if AudioState.SetHeadAndAccessoriesInvisible then
                        pcall(AudioState.SetHeadAndAccessoriesInvisible, p, nil, nil, false)
                    end
                end)
                AudioState.WiretappedHeadsCache[p] = nil
            end
        end)

 PH._espRespawnCooldown[p] = nil

        if PH.PlayerConnections[p] then
            for _, conn in pairs(PH.PlayerConnections[p]) do
                if conn and conn.Disconnect then conn:Disconnect() end
            end
            PH.PlayerConnections[p] = nil
        end

        AddLog(p, "LEFT")
        if UpdatePlayerList then UpdatePlayerList() end
        RebuildESPPlayerCache()
    end)
end))

Track(PH.EnAll.MouseButton1Click:Connect(function()
    if not PH.Running then return end
    for _, p in ipairs(Players:GetPlayers()) do Config.ESP.PlayerVisibility[tostring(p.UserId)] = true end
    for _, f in pairs(PH.PlayerScroll:GetChildren()) do
        if f:IsA("Frame") then
            local toggle = f:FindFirstChild("Toggle", true)
            if toggle then toggle.BackgroundColor3 = UI_ACCENT end
        end
    end
end))
Track(PH.DisAll.MouseButton1Click:Connect(function()
    if not PH.Running then return end
    for _, p in ipairs(Players:GetPlayers()) do Config.ESP.PlayerVisibility[tostring(p.UserId)] = false end
    for _, f in pairs(PH.PlayerScroll:GetChildren()) do
        if f:IsA("Frame") then
            local toggle = f:FindFirstChild("Toggle", true)
            if toggle then toggle.BackgroundColor3 = Color3.fromRGB(200, 200, 210) end
        end
    end
end))
Track(PH.SearchBar:GetPropertyChangedSignal("Text"):Connect(function()
    local txt = PH.SearchBar.Text:lower()
    for _, f in pairs(PH.PlayerScroll:GetChildren()) do
        if f:IsA("Frame") and f.Name:find("Card_") then
            local info = f:FindFirstChild("TextLabel", true)
            if info then
                f.Visible = txt == "" or info.Text:lower():find(txt, 1, true) ~= nil
            end
        end
    end
end))

do
    local FOLLOW_STOP = 6
    local FOLLOW_SPEED_CAP = 120
    local FOLLOW_STALL_TIME = 3
    local FOLLOW_STALL_MOVE = 4

    local mover, att = nil, nil
    local stamp, lastPos = 0, nil

    local function push(dir, speed)
        local char = LocalPlayer.Character
        local hrp = char and char:FindFirstChild("HumanoidRootPart")
        if not hrp then return end
        if not dir then
            if mover then mover.Enabled = false end
            return
        end
        if not mover or not mover.Parent or not att or att.Parent ~= hrp then
            if mover then mover:Destroy() end
            if att then att:Destroy() end
            att = Instance.new("Attachment")
            att.Name = PH.ObfName.FollowAtt
            att.Parent = hrp
            CollectionService:AddTag(att, PH.SHARED_TAG)
            mover = Instance.new("LinearVelocity")
            mover.Name = PH.ObfName.FollowVel
            mover.Attachment0 = att
            mover.RelativeTo = Enum.ActuatorRelativeTo.World
            mover.VelocityConstraintMode = Enum.VelocityConstraintMode.Plane
            mover.PrimaryTangentAxis = Vector3.xAxis
            mover.SecondaryTangentAxis = Vector3.zAxis
            mover.MaxForce = 1e6
            mover.Parent = hrp
            CollectionService:AddTag(mover, PH.SHARED_TAG)
        end

        mover.PlaneVelocity = PH.Vector2_new(dir.X * speed, dir.Z * speed)
        mover.Enabled = true
    end

    local function teardown()
        if mover then pcall(destroyInstance, mover) mover = nil end
        if att then pcall(destroyInstance, att) att = nil end
        stamp, lastPos = 0, nil
    end

    PH.FollowTeardown = teardown

    task.spawn(function()
        while PH.Running do
            task.wait(0.15)

            local target = PH.Follow_Target
            if not target or not target.Parent or not target.Character then
                if mover then push(nil) end
                stamp, lastPos = 0, nil
                continue
            end

            if PH.Sticking_Target or Config.Movement.Fly_Enabled then
                push(nil)
                continue
            end

            PH.Debug.Try("Follow", function()
                local myChar = LocalPlayer.Character
                local myHum = myChar and myChar:FindFirstChildOfClass("Humanoid")
                local myHrp = myChar and myChar:FindFirstChild("HumanoidRootPart")
                local targetHrp = target.Character:FindFirstChild("HumanoidRootPart")

                if not (myHum and myHrp and targetHrp) or myHum.Health <= 0 then
                    push(nil)
                    return
                end

                local myPos, targetPos = myHrp.Position, targetHrp.Position

                local dx, dz = targetPos.X - myPos.X, targetPos.Z - myPos.Z
                local flat = math.sqrt(dx * dx + dz * dz)

                if flat <= FOLLOW_STOP then
                    push(nil)
                    stamp, lastPos = os.clock(), myPos
                    return
                end

                local dir = PH.Vector3_new(dx, 0, dz).Unit
                local speed = PH.math_min(myHum.WalkSpeed > 0 and myHum.WalkSpeed or 16, FOLLOW_SPEED_CAP)

                if flat < 25 then speed = PH.math_min(speed, PH.math_max(flat, 8)) end
                push(dir, speed)

                if not (IsPlayerAiming or IsNPCAiming) then
                    myHrp.CFrame = CFrame_lookAt(myPos, myPos + dir)
                end

                local progress = lastPos
                    and math.sqrt((myPos.X - lastPos.X) ^ 2 + (myPos.Z - lastPos.Z) ^ 2)
                if stamp == 0 or (progress and progress > FOLLOW_STALL_MOVE) then
                    stamp, lastPos = os.clock(), myPos
                elseif os.clock() - stamp > FOLLOW_STALL_TIME then

                    myHum.Jump = true
                    stamp, lastPos = os.clock(), myPos
                end
            end)
        end
        teardown()
    end)
end

do
    local _aimCandidates = {}
    local _npcAimCandidates = {}
    local _aimSlots = {}
    local _npcAimSlots = {}
    local lastMinimapUpdate = 0

    local ESP_USER_COL = Color3.fromRGB(200, 200, 200)
    local ESP_DIST_COL = Color3.fromRGB(0, 255, 255)
    local ESP_ID_COL   = Color3.fromRGB(150, 150, 150)

    local function AnimationOwnsCharacter(ch)
        if not ch then return false end
        for _, key in ipairs({ "Downed", "IsDoingTheDeed", "PlayingAnimation" }) do
            local ok, v = pcall(function() return ch:GetAttribute(key) end)
            if ok and v then return true end
        end
        return false
    end

    local function RestoreUnequippedReach()
        local curChar = LocalPlayer.Character
        local equippedTool = curChar and curChar:FindFirstChildOfClass("Tool")
        for part, orig in pairs(PH.ReachOriginalSizes) do
            if not part or not part.Parent or not equippedTool or not part:IsDescendantOf(equippedTool) then
                if part and part.Parent then
                    part.Size         = orig.Size
                    part.Transparency = orig.Transparency

                    if not (PH.GameOwnsCollision and PH.GameOwnsCollision(part)) then
                        part.CanCollide = orig.CanCollide
                        part.Massless   = orig.Massless
                    end
                end
                PH.ReachOriginalSizes[part] = nil
            end
        end
    end

    local rsDt, rsChar, rsHrp, rsHum

    local function RenderFrame()
            local dt = rsDt
            local myChar, myHrp, myHum = rsChar, rsHrp, rsHum

            PH.PerfBeginFrame()

            if UpdatePerformanceStats then
                pcall(UpdatePerformanceStats, dt)
            end

            local t_start = os.clock()
            if PH.Spectating_Target then
                local targetChar = PH.Spectating_Target.Character
                local targetHum = targetChar and targetChar:FindFirstChildOfClass("Humanoid")
                if targetHum then
                    if Camera.CameraSubject ~= targetHum then
                        Camera.CameraSubject = targetHum
                    end
                else
                    if myHum and Camera.CameraSubject ~= myHum then
                        Camera.CameraSubject = myHum
                    end
                end
            end
            subsystemDurations.Spectate = (os.clock() - t_start) * 1000

            t_start = os.clock()
            if Config.ESP.ShowWaypointBeacons and PH.WaypointBeacons then
                if myHrp then
                    local pos = myHrp.Position
                    for name, data in pairs(PH.WaypointBeacons) do
                        pcall(updateBeaconLabel, data, pos)
                    end
                end
            end
            subsystemDurations.Beacons = (os.clock() - t_start) * 1000

            t_start = os.clock()
            local now = os.clock()
            if (now - lastMinimapUpdate) >= 0.033 then
                lastMinimapUpdate = now
                pcall(UpdateMinimap)
            end
            subsystemDurations.Minimap = (os.clock() - t_start) * 1000

            t_start = os.clock()
            if Config.Movement.AntiFling then
                if myHrp and myHum then
                    now                         = os.clock()
                    local vel                   = myHrp.AssemblyLinearVelocity
                    local angVel                = myHrp.AssemblyAngularVelocity
                    local speed                 = vel.Magnitude
                    local isFlying              = Config.Movement.Fly_Enabled
                    local isFreecam             = Config.Movement.Freecam_Enabled or
                        Config.Movement.FreecamTeleport_Enabled
                    local FLING_SPEED_THRESHOLD = 120
                    local SAFE_SPEED_THRESHOLD  = 60
                    local ANG_THRESHOLD         = 8
                    local IMMUNE_DURATION       = 1.5

                    if angVel.Magnitude > ANG_THRESHOLD then
                        myHrp.AssemblyAngularVelocity = Vector3.zero
                    end

                    if speed < SAFE_SPEED_THRESHOLD
                        and not isFlying and not isFreecam
                        and myHum.FloorMaterial ~= Enum.Material.Air
                    then
                        PH._antiFlingLastSafePos = myHrp.CFrame
                        PH._antiFlingLastSafeTime = now
                    end

                    if myHum.Jump then

                        if myHum.FloorMaterial == Enum.Material.Air
                            and speed < FLING_SPEED_THRESHOLD
                        then
                            PH._antiFlingImmune = true
                            PH._antiFlingLastSafeTime = now
                        end
                    end
                    if PH._antiFlingImmune and (now - PH._antiFlingLastSafeTime) > IMMUNE_DURATION then
                        PH._antiFlingImmune = false
                    end

                    if speed > FLING_SPEED_THRESHOLD and not isFlying and not isFreecam and not PH._antiFlingImmune then

                        myHrp.AssemblyLinearVelocity  = Vector3.zero
                        myHrp.AssemblyAngularVelocity = Vector3.zero

                        if PH._antiFlingLastSafePos
                            and (now - PH._antiFlingLastSafeTime) < 4
                        then
                            myHrp.CFrame = PH._antiFlingLastSafePos
                        end

                        if myHum.PlatformStand then
                            myHum.PlatformStand = false
                        end
                    end
                end
            end
            subsystemDurations.Movement = (os.clock() - t_start) * 1000

            local t_start_stick = os.clock()
            if PH.Sticking_Target then

                local targetHrp = PH.ResolveStickRoot(PH.Sticking_Target)
                if myHrp and targetHrp then
                    local stickZ = PH.Sticking_Distance
                    if stickZ == -1 then stickZ = (Config.Movement.StickFrontStuds or -3) end

                    myHrp.CFrame = targetHrp.CFrame * CFrame.new(0, 0, stickZ)
                    myHrp.AssemblyLinearVelocity = Vector3.zero
                end
            end
            subsystemDurations.Sticking = (os.clock() - t_start_stick) * 1000

            local t_start_aim = os.clock()

            if Config.AimBot.Enabled and IsPlayerAiming and not UserInputService:GetFocusedTextBox() then
                local myHRP = myHrp
                if myHRP then

                    table.clear(_aimCandidates)

                    local aimCount = 0
                    local aimPartName = Config.AimBot.TargetPart
                    for cacheIdx, entry in ipairs(PH._espPlayerCache) do
                        local player = entry.Player
                        local pChar = player.Character
                        if player ~= LocalPlayer and pChar and pChar.Parent then

                            if entry.AimChar ~= pChar or entry.AimPartName ~= aimPartName then
                                entry.AimChar = pChar
                                entry.AimPartName = aimPartName
                                entry.AimHum = pChar:FindFirstChildOfClass("Humanoid")
                                entry.AimPart = pChar:FindFirstChild(aimPartName) or pChar:FindFirstChild("Head")
                            end
                            local hum = entry.AimHum

                            local part = entry.AimPart
                            if part and not part.Parent then
                                part = pChar:FindFirstChild(aimPartName) or pChar:FindFirstChild("Head")
                                entry.AimPart = part
                            end
                            local isDead = false
                            if hum and hum.Health <= 0 then
                                isDead = true
                            else
                                local customHp = pChar:GetAttribute("Health") or (pChar:FindFirstChild("Health") and pChar.Health:IsA("ValueObject") and pChar.Health.Value)
                                if customHp and customHp <= 0 then
                                    isDead = true
                                end
                            end
                            if not isDead and (not Config.AimBot.TeamCheck or player.Team ~= LocalPlayer.Team) then
                                if part then
                                    aimCount = aimCount + 1
                                    local slot = _aimSlots[aimCount]
                                    if not slot then
                                        slot = {}
                                        _aimSlots[aimCount] = slot
                                    end
                                    slot.Part = part
                                    slot.Character = pChar
                                    _aimCandidates[aimCount] = slot
                                end
                            end
                        end
                    end
                    local best = FindBestAimTarget(_aimCandidates, Config.AimBot, Camera)
                    if best then
                        local alpha = 1 - math.pow(1 - (Config.AimBot.Smoothing or 0.15), dt * 60)
                        if Config.AimBot.CursorAim and PH.Caps.mousemove then
                            local screenPos, onScreen = Camera:WorldToViewportPoint(best.Position)
                            if onScreen then
                                local mouseLoc = UserInputService:GetMouseLocation()
                                local deltaX = screenPos.X - mouseLoc.X
                                local deltaY = screenPos.Y - mouseLoc.Y
                                mousemoverel(deltaX * alpha, deltaY * alpha)
                            end
                        else
                            local targetCF = CFrame_lookAt(Camera.CFrame.Position, best.Position)
                            Camera.CFrame = Camera.CFrame:Lerp(targetCF, alpha)
                        end
                    end
                end
            end

            if Config.NPC_Aim.Enabled and IsNPCAiming and not UserInputService:GetFocusedTextBox() then

                table.clear(_npcAimCandidates)
                local npcAimCount = 0
                local npcAimPartName = Config.NPC_Aim.TargetPart
                for _, npc in ipairs(PH.NPCs) do
                    local char = npc.Char
                    if char and char.Parent then
                        local hum = npc.Hum
                        local isDead = false
                        if hum and (not hum.Parent or hum.Health <= 0) then
                            isDead = true
                        else
                            local customHp = char:GetAttribute("Health") or (char:FindFirstChild("Health") and char.Health:IsA("ValueObject") and char.Health.Value)
                            if customHp and customHp <= 0 then
                                isDead = true
                            end
                        end
                        if not isDead then

                            local part = npc.AimPart
                            if npc.AimPartName ~= npcAimPartName or (part and not part.Parent) then
                                npc.AimPartName = npcAimPartName
                                part = char:FindFirstChild(npcAimPartName) or npc.Head
                                npc.AimPart = part
                            end
                            if part then
                                npcAimCount = npcAimCount + 1
                                local npcSlot = _npcAimSlots[npcAimCount]
                                if not npcSlot then
                                    npcSlot = {}
                                    _npcAimSlots[npcAimCount] = npcSlot
                                end
                                npcSlot.Part = part
                                npcSlot.Character = char
                                _npcAimCandidates[npcAimCount] = npcSlot
                            end
                        end
                    end
                end
                local best = FindBestAimTarget(_npcAimCandidates, Config.NPC_Aim, Camera)
                if best then
                    local npcAlpha = 1 - math.pow(1 - (Config.NPC_Aim.Smoothing or 0.15), dt * 60)
                    if Config.NPC_Aim.CursorAim and PH.Caps.mousemove then
                        local screenPos, onScreen = Camera:WorldToViewportPoint(best.Position)
                        if onScreen then
                            local mouseLoc = UserInputService:GetMouseLocation()
                            local deltaX = screenPos.X - mouseLoc.X
                            local deltaY = screenPos.Y - mouseLoc.Y
                            mousemoverel(deltaX * npcAlpha, deltaY * npcAlpha)
                        end
                    else
                        local targetCF = CFrame_lookAt(Camera.CFrame.Position, best.Position)
                        Camera.CFrame = Camera.CFrame:Lerp(targetCF, npcAlpha)
                    end
                end
            end

            if PH.FOVRing then
                if Config.AimBot.Enabled and Config.AimBot.ShowFOV then
                    local targetPos
                    if Config.AimBot.CursorAim then
                        local mouseLoc = UserInputService:GetMouseLocation()
                        targetPos = UDim2.new(0, mouseLoc.X, 0, mouseLoc.Y)
                    else
                        targetPos = UDim2.new(0.5, 0, 0.5, 0)
                    end
                    if PH.FOVRing.Position ~= targetPos then PH.FOVRing.Position = targetPos end
                    local targetSize = UDim2.new(0, Config.AimBot.FOV * 2, 0, Config.AimBot.FOV * 2)
                    if PH.FOVRing.Size ~= targetSize then PH.FOVRing.Size = targetSize end
                    if not PH.FOVRing.Visible then PH.FOVRing.Visible = true end
                elseif Config.NPC_Aim.Enabled and Config.NPC_Aim.ShowFOV then
                    local targetPos
                    if Config.NPC_Aim.CursorAim then
                        local mouseLoc = UserInputService:GetMouseLocation()
                        targetPos = UDim2.new(0, mouseLoc.X, 0, mouseLoc.Y)
                    else
                        targetPos = UDim2.new(0.5, 0, 0.5, 0)
                    end
                    if PH.FOVRing.Position ~= targetPos then PH.FOVRing.Position = targetPos end
                    local targetSize = UDim2.new(0, Config.NPC_Aim.FOV * 2, 0, Config.NPC_Aim.FOV * 2)
                    if PH.FOVRing.Size ~= targetSize then PH.FOVRing.Size = targetSize end
                    if not PH.FOVRing.Visible then PH.FOVRing.Visible = true end
                else
                    if PH.FOVRing.Visible then PH.FOVRing.Visible = false end
                end
            end
            subsystemDurations.Aimbot = (os.clock() - t_start_aim) * 1000

            local t_start_fly = os.clock()
            if Config.Movement.Fly_Enabled then
                local hum, hrp = myHum, myHrp
                if myChar and hum and hrp and hum.Health > 0 and not hum.Sit then
                    if not hrp.Anchored then hrp.Anchored = true end
                    if not hum.PlatformStand then hum.PlatformStand = true end

                    for _, obj in ipairs(hrp:GetChildren()) do
                        if obj:IsA("LinearVelocity") and obj.Name == "DashVelocity" then
                            obj:Destroy()
                        end
                    end

                    local cf = Camera.CFrame
                    local move = PH.Vector3_new(0, 0, 0)

                    local isTyping = UserInputService:GetFocusedTextBox() ~= nil
                    if not isTyping and PH.HasFocus ~= false then
                        local fk = PH.FlyKeys or {}
                        if fk[Enum.KeyCode.W] then move = move + cf.LookVector end
                        if fk[Enum.KeyCode.S] then move = move - cf.LookVector end
                        if fk[Enum.KeyCode.A] then move = move - cf.RightVector end
                        if fk[Enum.KeyCode.D] then move = move + cf.RightVector end
                        if fk[Enum.KeyCode.Space] then move = move + PH.Vector3_new(0, 1, 0) end
                        if fk[Enum.KeyCode.LeftControl] or fk[Enum.KeyCode.LeftShift] then
                            move = move - PH.Vector3_new(0, 1, 0)
                        end
                    end

                    local targetVel = PH.Vector3_new(0, 0, 0)
                    if move.Magnitude > 0 then
                        targetVel = move.Unit * Config.Movement.Fly_Speed
                    end
                    PH.FlyVel = PH.FlyVel:Lerp(targetVel, 0.2)

                    local dt = rsDt or (1 / 60)
                    if PH.FlyVel.Magnitude > 0.01 then
                        hrp.CFrame = hrp.CFrame + PH.FlyVel * dt
                    end
                    hrp.AssemblyLinearVelocity = PH.Vector3_new(0, 0, 0)
                    hrp.AssemblyAngularVelocity = PH.Vector3_new(0, 0, 0)

                    local pos = hrp.Position
                    if Config.Movement.Fly_CameraAlign then
                        local look = cf.LookVector
                        local flat = PH.Vector3_new(look.X, 0, look.Z)
                        if flat.Magnitude > 0.01 then
                            hrp.CFrame = PH.CFrame_lookAt(pos, pos + flat.Unit)
                        end
                    else
                        local _, yaw, _ = cf:ToOrientation()
                        hrp.CFrame = CFrame.fromOrientation(0, yaw, 0) + pos
                    end
                end
            end
            subsystemDurations.Movement = subsystemDurations.Movement + (os.clock() - t_start_fly) * 1000

            local t_start_esp = os.clock()
            local vpSize = Camera.ViewportSize
            local camPos = Camera.CFrame.Position
            local myPos = myHrp and myHrp.Position or camPos
            local espEnabled = Config.ESP.Enabled
            local espMaxDist = Config.ESP.MaxDistance
            local espTeamCheck = Config.ESP.TeamCheck
            local localTeam = LocalPlayer.Team
            local showBox = Config.ESP.ShowBox
            local showName = Config.ESP.ShowName
            local showUser = Config.ESP.ShowUser
            local showID = Config.ESP.ShowID
            local showDist = Config.ESP.ShowDist
            local showHealth = Config.ESP.ShowHealth
            local showTracers = Config.ESP.ShowTracers
            local espTrans = Config.ESP.Transparency or 0.5
            local vpHalfX = vpSize.X * 0.5
            local vpY = vpSize.Y

            _tracerFrameIdx = (_tracerFrameIdx or 0) + 1

            for playerIdx, entry in ipairs(PH._espPlayerCache) do
                local p = entry.Player
                local char = p.Character
                local root = entry.Root

                if entry.Char ~= char or not root or not root.Parent then
                entry.Char = char
                root = char and char:FindFirstChild("HumanoidRootPart") or nil
                entry.Root = root
                entry.Hum = root and char:FindFirstChildOfClass("Humanoid") or nil
                end

                if not char or not root then
                    if PH.ESP_Storage[p] then
                        for key, obj in pairs(PH.ESP_Storage[p]) do
                            if key ~= "Char" then
                                pcall(cleanStorageObject, obj)
                            end
                        end
                        PH.ESP_Storage[p] = nil
                    end
                else
                    local isVisible = false
                    if espEnabled or entry.IsAdmin or entry.IsHacker then
                        local dist = (myPos - root.Position).Magnitude
                        if dist <= espMaxDist then
                            if Config.ESP.PlayerVisibility[entry.UID] ~= false then
                                local hum = entry.Hum
                                if hum and hum.Health > 0 then
                                    isVisible = true
                                    local espCol = entry.EspCol

                                    if espTeamCheck and localTeam ~= nil then
                                        if p.Team == localTeam then
                                            espCol = Color3.fromRGB(0, 150, 255)
                                        else
                                            espCol = Color3.fromRGB(255, 0, 0)
                                        end
                                    elseif Config.ESP.UseTeamColor and p.Team then
                                        espCol = p.TeamColor.Color
                                    end

                                    local s = PH.ESP_Storage[p]
                                    local isInvalid = not s
                                        or s.Char ~= char
                                        or not s.Hl or not s.Hl.Parent or s.Hl.Adornee ~= char
                                        or not s.Gui or not s.Gui.Parent

                                    local _skipRebuild = false
                                    if isInvalid then
                                        local _now = os.clock()
                                        if not PH._espRespawnCooldown[p] then
                                            PH._espRespawnCooldown[p] = _now
                                        end
                                        if _now - PH._espRespawnCooldown[p] < 0.5 then
                                            _skipRebuild = true
                                        else
                                            PH._espRespawnCooldown[p] = nil
                                        end
                                    else
                                        PH._espRespawnCooldown[p] = nil
                                    end

                                    if isInvalid and not _skipRebuild then
                                        if s then

                                            for key, obj in pairs(s) do
                                                if key ~= "Char" then
                                                    pcall(cleanStorageObject, obj)
                                                end
                                            end
                                        end

                                        s = { Char = char }
                                        PH.ESP_Storage[p] = s

                                        local hl = Instance.new("Highlight")
                                        hl.Name = PH.SHARED_TAG
                                        hl.Adornee = char
                                        hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                                        hl.Enabled = false
                                        hl.Parent = char
                                        s.Hl = hl
                                        CollectionService:AddTag(hl, PH.SHARED_TAG)

                                        local parentPart = root or char:FindFirstChild("Head")
                                        local bgui = Instance.new("BillboardGui")
                                        bgui.Name = PH.SHARED_TAG
                                        bgui.Size = UDim2.new(0, 200, 0, 80)
                                        bgui.StudsOffset = (parentPart == root) and Vector3.new(0, 4.5, 0) or
                                        Vector3.new(0, 3, 0)
                                        bgui.AlwaysOnTop = true

                                        local list = Instance.new("UIListLayout", bgui)
                                        list.SortOrder = Enum.SortOrder.LayoutOrder
                                        list.HorizontalAlignment = Enum.HorizontalAlignment.Center
                                        list.Padding = UDim.new(0, 1)

                                        local function makeText(name, order, size)
                                            local l = Instance.new("TextLabel")
                                            l.Name = name
                                            l.BackgroundTransparency = 1
                                            l.Size = UDim2.new(1, 0, 0, size)
                                            l.Font = Enum.Font.GothamBold
                                            l.TextSize = size
                                            l.TextStrokeTransparency = 0.5
                                            l.LayoutOrder = order
                                            l.Parent = bgui
                                            return l
                                        end

                                        s.NameTxt = makeText("Name", 1, 14)
                                        s.UserTxt = makeText("User", 2, 11)
                                        s.DistTxt = makeText("Dist", 3, 11)
                                        s.IDTxt = makeText("ID", 4, 11)

                                        local hpFrame = Instance.new("Frame")
                                        hpFrame.Name = "HPFrame"
                                        hpFrame.BackgroundTransparency = 0.5
                                        hpFrame.BackgroundColor3 = Color3.new(0, 0, 0)
                                        hpFrame.LayoutOrder = 5
                                        hpFrame.Size = UDim2.new(0, 40, 0, 3)
                                        hpFrame.Parent = bgui

                                        local hpFill = Instance.new("Frame", hpFrame)
                                        hpFill.Name = "HPFill"
                                        hpFill.BorderSizePixel = 0
                                        hpFill.Size = UDim2.new(1, 0, 1, 0)
                                        s.HPBar = hpFill
                                        s.HPFrame = hpFrame

                                        if parentPart then
                                            bgui.Parent = parentPart
                                        end
                                        s.Gui = bgui
                                        CollectionService:AddTag(bgui, PH.SHARED_TAG)
                                    end

                                    if _skipRebuild then isVisible = false end

                                    if not _skipRebuild and s then

                                        if s.Hl then
                                            if s.Hl.FillColor ~= espCol then s.Hl.FillColor = espCol end
                                            if s.Hl.OutlineColor ~= espCol then s.Hl.OutlineColor = espCol end
                                            if s.Hl.FillTransparency ~= espTrans then s.Hl.FillTransparency = espTrans end
                                            if s.Hl.Enabled ~= showBox then s.Hl.Enabled = showBox end
                                        end

                                        if s.NameTxt.Text ~= entry.NameText then s.NameTxt.Text = entry.NameText end
                                        if s.NameTxt.TextColor3 ~= espCol then s.NameTxt.TextColor3 = espCol end
                                        if s.NameTxt.Visible ~= showName then s.NameTxt.Visible = showName end

                                        local userCol = ESP_USER_COL
                                        if s.UserTxt.Text ~= entry.UserText then s.UserTxt.Text = entry.UserText end
                                        if s.UserTxt.TextColor3 ~= userCol then s.UserTxt.TextColor3 = userCol end
                                        if s.UserTxt.Visible ~= showUser then s.UserTxt.Visible = showUser end

                                        local distCol = ESP_DIST_COL

                                        local distInt = PH.math_floor(dist)
                                        if PH._distTextCache[s.DistTxt] ~= distInt then
                                            PH._distTextCache[s.DistTxt] = distInt
                                            s.DistTxt.Text = distInt .. "m"
                                        end
                                        if s.DistTxt.TextColor3 ~= distCol then s.DistTxt.TextColor3 = distCol end
                                        if s.DistTxt.Visible ~= showDist then s.DistTxt.Visible = showDist end

                                        local idCol = ESP_ID_COL
                                        if s.IDTxt.Text ~= entry.IDText then s.IDTxt.Text = entry.IDText end
                                        if s.IDTxt.TextColor3 ~= idCol then s.IDTxt.TextColor3 = idCol end
                                        if s.IDTxt.Visible ~= showID then s.IDTxt.Visible = showID end

                                        if showHealth then
                                            local hpPct = PH.math_clamp(hum.Health / hum.MaxHealth, 0, 1)
                                            local targetSize = UDim2.new(hpPct, 0, 1, 0)
                                            if s.HPBar.Size ~= targetSize then s.HPBar.Size = targetSize end
                                            local targetColor = PH.Color3_fromHSV(hpPct * 0.3, 1, 1)
                                            if s.HPBar.BackgroundColor3 ~= targetColor then
                                                s.HPBar.BackgroundColor3 =
                                                    targetColor
                                            end
                                            if not s.HPFrame.Visible then s.HPFrame.Visible = true end
                                        else
                                            if s.HPFrame.Visible then s.HPFrame.Visible = false end
                                        end

                                        local targetOffset = Vector3.new(0, 3 + PH.math_clamp(dist / 50, 0, 5), 0)
                                        if (s.Gui.StudsOffset - targetOffset).Magnitude > 0.05 then
                                            s.Gui.StudsOffset = targetOffset
                                        end
                                        if not s.Gui.Enabled then s.Gui.Enabled = true end

                                        if showTracers then
                                            if Drawing and Drawing.new then
                                                if not s.Tracer then
                                                    local ln = Drawing.new("Line")
                                                    ln.Visible = false
                                                    ln.Thickness = 1
                                                    ln.Transparency = 1
                                                    s.Tracer = ln
                                                end

                                                if (playerIdx % 2 == _tracerFrameIdx % 2) then
                                                    local screenPos, onScreen = Camera:WorldToViewportPoint(root
                                                        .Position)
                                                    if onScreen then
                                                        local ln = s.Tracer
                                                        ln.From = PH.Vector2_new(vpHalfX, vpY)
                                                        ln.To = PH.Vector2_new(screenPos.X, screenPos.Y)
                                                        ln.Color = Config.ESP.Colors.Tracer or espCol
                                                        ln.Thickness = 1
                                                        ln.Transparency = 1
                                                        if not ln.Visible then ln.Visible = true end
                                                    else
                                                        if s.Tracer.Visible then s.Tracer.Visible = false end
                                                    end
                                                end
                                            end
                                        else
                                            if s.Tracer then
                                                if s.Tracer.Visible then s.Tracer.Visible = false end
                                            end
                                        end
                                    end
                                end
                            end
                        end
                    end

                    if not isVisible and PH.ESP_Storage[p] then

                        local st = PH.ESP_Storage[p]
                        if st.Hl and st.Hl.Enabled then st.Hl.Enabled = false end
                        if st.Gui and st.Gui.Enabled then st.Gui.Enabled = false end
                        if st.Tracer and st.Tracer.Visible then st.Tracer.Visible = false end
                    end
                end
            end

            if Config.NPC_ESP.Enabled then
                _npcEspAcc = _npcEspAcc + dt
                if _npcEspAcc >= 1 / 30 then
                    _npcEspAcc = 0

                    local npcBlacklist = Config.NPC_ESP.Blacklist
                    local npcMaxDist = Config.NPC_ESP.MaxDistance
                    local npcCol = Config.NPC_ESP.Color
                    local npcTrans = Config.NPC_ESP.Transparency or 0.5
                    local npcBoxVis = Config.NPC_ESP.ShowBox ~= false
                    local npcShowName = Config.NPC_ESP.ShowName
                    local npcShowDist = Config.NPC_ESP.ShowDist
                    local npcShowHealth = Config.NPC_ESP.ShowHealth
                    for _, npc in ipairs(PH.NPCs) do
                        local char = npc.Char
                        local root = npc.Root
                        local hum = npc.Hum

                        local isInvalid = not char or not root or (hum and hum.Health <= 0)
                        local isBlacklisted = not isInvalid and (npcBlacklist[char] == true)

                        if isInvalid or isBlacklisted then
                            if PH.NPC_Storage[char] then
                                for key, obj in pairs(PH.NPC_Storage[char]) do
                                    if key ~= "Char" and typeof(obj) == "Instance" then
                                        pcall(function() obj:Destroy() end)
                                    end
                                end
                                PH.NPC_Storage[char] = nil
                            end
                        else
                            local isVisible = false
                            local dist = (myPos - root.Position).Magnitude
                            if dist <= npcMaxDist then
                                isVisible = true

                                if not PH.NPC_Storage[char] or PH.NPC_Storage[char].Char ~= char then
                                    if PH.NPC_Storage[char] then
                                        for key, obj in pairs(PH.NPC_Storage[char]) do
                                            if key ~= "Char" and typeof(obj) == "Instance" then
                                                pcall(function() obj:Destroy() end)
                                            end
                                        end
                                    end

                                    local s = { Char = char }
                                    PH.NPC_Storage[char] = s

                                    local b = Instance.new("BoxHandleAdornment")
                                    b.Name = PH.ObfName.NPCBox
                                    b.Size = Vector3.new(4, 5.5, 2)
                                    b.Adornee = root
                                    b.AlwaysOnTop = true
                                    b.ZIndex = 5
                                    b.Transparency = Config.NPC_ESP.Transparency or 0.5
                                    b.Parent = root
                                    s.Box = b
                                    CollectionService:AddTag(b, PH.SHARED_TAG)

                                    local hl = Instance.new("Highlight")
                                    hl.Name = PH.ObfName.NPCHighlight
                                    hl.Adornee = char
                                    hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                                    hl.Enabled = false
                                    hl.Parent = char
                                    s.Hl = hl
                                    CollectionService:AddTag(hl, PH.SHARED_TAG)

                                    local head = char:FindFirstChild("Head") or root
                                    local bgui = Instance.new("BillboardGui")
                                    bgui.Name = PH.ObfName.NPCText
                                    bgui.Size = UDim2.new(0, 100, 0, 40)
                                    bgui.StudsOffset = Vector3.new(0, 3, 0)
                                    bgui.AlwaysOnTop = true

                                    local list = Instance.new("UIListLayout", bgui)
                                    list.SortOrder = Enum.SortOrder.LayoutOrder
                                    list.HorizontalAlignment = Enum.HorizontalAlignment.Center

                                    s.NameTxt = Instance.new("TextLabel")
                                    s.NameTxt.BackgroundTransparency = 1
                                    s.NameTxt.Size = UDim2.new(1, 0, 0, 14)
                                    s.NameTxt.Font = Enum.Font.GothamBold
                                    s.NameTxt.TextSize = 14
                                    s.NameTxt.TextStrokeTransparency = 0.5
                                    s.NameTxt.LayoutOrder = 1
                                    s.NameTxt.Parent = bgui

                                    s.DistTxt = Instance.new("TextLabel")
                                    s.DistTxt.BackgroundTransparency = 1
                                    s.DistTxt.Size = UDim2.new(1, 0, 0, 12)
                                    s.DistTxt.Font = Enum.Font.GothamBold
                                    s.DistTxt.TextSize = 12
                                    s.DistTxt.TextStrokeTransparency = 0.5
                                    s.DistTxt.LayoutOrder = 2
                                    s.DistTxt.Parent = bgui

                                    local hpFrame = Instance.new("Frame")
                                    hpFrame.Name = "HPFrame"
                                    hpFrame.BackgroundTransparency = 0.5
                                    hpFrame.BackgroundColor3 = Color3.new(0, 0, 0)
                                    hpFrame.LayoutOrder = 3
                                    hpFrame.Size = UDim2.new(0, 40, 0, 3)
                                    hpFrame.Parent = bgui

                                    local hpFill = Instance.new("Frame", hpFrame)
                                    hpFill.Name = "HPFill"
                                    hpFill.BorderSizePixel = 0
                                    hpFill.Size = UDim2.new(1, 0, 1, 0)
                                    s.HPBar = hpFill
                                    s.HPFrame = hpFrame

                                    bgui.Parent = head
                                    s.Gui = bgui
                                    CollectionService:AddTag(bgui, PH.SHARED_TAG)
                                end

                                local s = PH.NPC_Storage[char]

                                if s.Box.Color3 ~= npcCol then s.Box.Color3 = npcCol end
                                if s.Box.Transparency ~= npcTrans then s.Box.Transparency = npcTrans end
                                if s.Box.Visible ~= npcBoxVis then s.Box.Visible = npcBoxVis end

                                if s.Hl then
                                    if s.Hl.FillColor ~= npcCol then s.Hl.FillColor = npcCol end
                                    if s.Hl.OutlineColor ~= npcCol then s.Hl.OutlineColor = npcCol end
                                    if s.Hl.FillTransparency ~= npcTrans then s.Hl.FillTransparency = npcTrans end
                                    if s.Hl.Enabled ~= npcBoxVis then s.Hl.Enabled = npcBoxVis end
                                end

                                local npcName = char.Name or "NPC"
                                if s.NameTxt.Text ~= npcName then s.NameTxt.Text = npcName end
                                if s.NameTxt.TextColor3 ~= npcCol then s.NameTxt.TextColor3 = npcCol end
                                if s.NameTxt.Visible ~= npcShowName then s.NameTxt.Visible = npcShowName end

                                local npcDistCol = ESP_DIST_COL

                                local npcDistInt = PH.math_floor(dist)
                                if PH._distTextCache[s.DistTxt] ~= npcDistInt then
                                    PH._distTextCache[s.DistTxt] = npcDistInt
                                    s.DistTxt.Text = npcDistInt .. "m"
                                end
                                if s.DistTxt.TextColor3 ~= npcDistCol then s.DistTxt.TextColor3 = npcDistCol end
                                if s.DistTxt.Visible ~= npcShowDist then s.DistTxt.Visible = npcShowDist end

                                if npcShowHealth and hum then
                                    local hpPct = PH.math_clamp(hum.Health / hum.MaxHealth, 0, 1)
                                    local targetSize = UDim2.new(hpPct, 0, 1, 0)
                                    if s.HPBar.Size ~= targetSize then s.HPBar.Size = targetSize end
                                    local targetColor = PH.Color3_fromHSV(hpPct * 0.3, 1, 1)
                                    if s.HPBar.BackgroundColor3 ~= targetColor then
                                        s.HPBar.BackgroundColor3 =
                                            targetColor
                                    end
                                    if not s.HPFrame.Visible then s.HPFrame.Visible = true end
                                else
                                    if s.HPFrame.Visible then s.HPFrame.Visible = false end
                                end

                                local targetOffset = Vector3.new(0, 3 + PH.math_clamp(dist / 50, 0, 5), 0)
                                if (s.Gui.StudsOffset - targetOffset).Magnitude > 0.05 then
                                    s.Gui.StudsOffset = targetOffset
                                end
                                if not s.Gui.Enabled then s.Gui.Enabled = true end
                            end

                            if not isVisible and PH.NPC_Storage[char] then

                                local st = PH.NPC_Storage[char]
                                if st.Box and st.Box.Visible then st.Box.Visible = false end
                                if st.Hl and st.Hl.Enabled then st.Hl.Enabled = false end
                                if st.Gui and st.Gui.Enabled then st.Gui.Enabled = false end
                            end
                        end
                    end
                end
            else

                if next(PH.NPC_Storage) then
                    for _, s in pairs(PH.NPC_Storage) do
                        for key, obj in pairs(s) do
                            if key ~= "Char" and typeof(obj) == "Instance" then
                                pcall(function() obj:Destroy() end)
                            end
                        end
                    end
                    table.clear(PH.NPC_Storage)
                end
            end

            subsystemDurations.ESP = (os.clock() - t_start_esp) * 1000

            local t_start_mvt = os.clock()

            local char = myChar
            local hum = myHum
            if hum and not AnimationOwnsCharacter(char) then

                if Config.Movement.CFrameSpeed_Enabled and char then

                    local hrp = myHrp
                    local hum2 = hum
                    if hrp and hum2 and hum2.MoveDirection.Magnitude > 0 then
                        local mult = Config.Movement.CFrameSpeed_Multiplier or 1.3
                        if mult > 1 then
                            local extraDisplacement = hum2.MoveDirection * (16 * (mult - 1) * (dt or 1 / 60))
                            hrp.CFrame = hrp.CFrame + extraDisplacement
                        end
                    end
                end
            end
            if Config.Movement.Noclip_Enabled and char then
                local g = PH.env

                if char ~= g._noclipChar then
                    g._noclipChar = char
                    g._noclipParts = {}
                    for _, v in pairs(char:GetDescendants()) do
                        if v:IsA("BasePart") then
                            table.insert(g._noclipParts, { Part = v, CanCollide = v.CanCollide })
                        end
                    end
                end

                local nparts = g._noclipParts
                if nparts then
                    for i = 1, #nparts do
                        local part = nparts[i].Part
                        if part and part.Parent and part.CanCollide then part.CanCollide = false end
                    end
                end

                local equippedTool = char:FindFirstChildOfClass("Tool")
                if equippedTool ~= g._noclipTool then
                    if g._noclipToolConn then _Untrack(g._noclipToolConn) end
                    g._noclipTool = equippedTool
                    g._noclipToolParts = nil
                    g._noclipToolConn = nil
                    if equippedTool then
                        local tparts = {}
                        for _, v in ipairs(equippedTool:GetDescendants()) do
                            if v:IsA("BasePart") then tparts[#tparts + 1] = v end
                        end
                        g._noclipToolParts = tparts
                        g._noclipToolConn = Track(equippedTool.DescendantAdded:Connect(function(d)
                            if d:IsA("BasePart") and g._noclipToolParts then
                                table.insert(g._noclipToolParts, d)
                            end
                        end))
                    end
                end
                local tparts = g._noclipToolParts
                if tparts then
                    for i = 1, #tparts do
                        local v = tparts[i]
                        if v.Parent and v.CanCollide then v.CanCollide = false end
                    end
                end
            end
            subsystemDurations.Movement = subsystemDurations.Movement + (os.clock() - t_start_mvt) * 1000

            local t_start_combat = os.clock()

            local frameTool = (Config.Sword.AutoSwing or Config.Sword.Reach)
                and myChar and myChar:FindFirstChildOfClass("Tool")
            if Config.Sword.AutoSwing then
                if frameTool then
                    frameTool:Activate()
                end
            end

            if next(PH.ReachOriginalSizes) then
                pcall(RestoreUnequippedReach)
            end

            if Config.Sword.Reach then
                local tool = frameTool
                if tool then

                    local handle = tool:FindFirstChild("Handle") or tool:FindFirstChildWhichIsA("BasePart")
                    if handle then
                        local sizeVal = Config.Sword.ReachSize or 10

                        if not PH.ReachOriginalSizes[handle] then
                            PH.ReachOriginalSizes[handle] = {
                                Size         = handle.Size,
                                CanCollide   = handle.CanCollide,
                                Massless     = handle.Massless,
                                Transparency = handle.Transparency
                            }
                        end

                        local targetSize = PH.Vector3_new(sizeVal, sizeVal, sizeVal)
                        local handleTrans = Config.Sword.ReachTransparency or 0.6
                        if handle.Size ~= targetSize then handle.Size = targetSize end
                        if handle.CanCollide ~= false then handle.CanCollide = false end
                        if handle.Massless ~= true then handle.Massless = true end
                        if handle.Transparency ~= handleTrans then handle.Transparency = handleTrans end

                        if not PH.ReachVisualPart or not PH.ReachVisualPart.Parent then
                            pcall(function() if PH.ReachVisualPart then PH.ReachVisualPart:Destroy() end end)
                            local vp         = Instance.new("Part")
                            vp.Name          = PH.ObfName.HitboxVisual
                            vp.BrickColor    = BrickColor.new("Bright blue")
                            vp.Material      = Enum.Material.Neon
                            vp.Transparency  = handleTrans
                            vp.Anchored      = true
                            vp.CanCollide    = false
                            vp.BottomSurface = Enum.SurfaceType.Smooth
                            vp.TopSurface    = Enum.SurfaceType.Smooth
                            vp.Shape         = Enum.PartType.Ball
                            vp.Parent        = workspace
                            PH.ReachVisualPart  = vp
                        end

                        local vp = PH.ReachVisualPart
                        if vp.Size ~= targetSize then vp.Size = targetSize end
                        vp.CFrame = handle.CFrame
                        if vp.Transparency ~= handleTrans then
                            vp.Transparency = handleTrans
                        end
                    end
                else

                    if PH.ReachVisualPart then
                        pcall(function() PH.ReachVisualPart:Destroy() end)
                        PH.ReachVisualPart = nil
                    end
                end
            else

                if PH.ReachVisualPart then
                    pcall(function() PH.ReachVisualPart:Destroy() end)
                    PH.ReachVisualPart = nil
                end
            end
            subsystemDurations.Combat = (os.clock() - t_start_combat) * 1000

    end

    PH.FlyKeys = {}
    PH.HasFocus = true
    PH.FlyKeySet = {
        [Enum.KeyCode.W] = true, [Enum.KeyCode.A] = true,
        [Enum.KeyCode.S] = true, [Enum.KeyCode.D] = true,
        [Enum.KeyCode.Space] = true,
        [Enum.KeyCode.LeftControl] = true, [Enum.KeyCode.LeftShift] = true,
    }
    Track(UserInputService.InputBegan:Connect(function(input, gp)
        if gp then return end
        if PH.FlyKeySet[input.KeyCode] then PH.FlyKeys[input.KeyCode] = true end
    end))

    Track(UserInputService.InputEnded:Connect(function(input)
        if PH.FlyKeySet[input.KeyCode] then PH.FlyKeys[input.KeyCode] = nil end
    end))
    Track(UserInputService.WindowFocusReleased:Connect(function()
        PH.HasFocus = false
        table.clear(PH.FlyKeys)
    end))
    Track(UserInputService.WindowFocused:Connect(function()
        PH.HasFocus = true
    end))
 Track(RunService.RenderStepped:Connect(function(dt)
 if not PH.Running then return end
 rsDt = dt
 rsChar = LocalPlayer.Character
 rsHrp = rsChar and rsChar:FindFirstChild("HumanoidRootPart")
 rsHum = rsChar and rsChar:FindFirstChildOfClass("Humanoid")

 if MainFrame.Visible and not UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2) then
 UserInputService.MouseBehavior = Enum.MouseBehavior.Default
 UserInputService.MouseIconEnabled = true
 end

 local wireCache = AudioState.WiretappedHeadsCache
 if next(wireCache) ~= nil then
 local currentCamera = workspace.CurrentCamera
 if currentCamera then
 for player, cache in pairs(wireCache) do
 if cache and cache.head and cache.head.Parent then
 pcall(function()
 cache.head.CFrame = currentCamera.CFrame * CFrame.new(0, 0, -0.1)
 cache.head.Velocity = Vector3.new(0, 0, 0)
 cache.head.AssemblyLinearVelocity = Vector3.new(0, 0, 0)
 if AudioState.SetHeadAndAccessoriesInvisible then
 local char = player.Character or cache.head.Parent
 AudioState.SetHeadAndAccessoriesInvisible(player, char, cache.head, true)
 end
 end)
 end
 end
 end
 end

 PH.Debug.Try("RenderStepped", RenderFrame)
end))
end

task.spawn(function()
    local lastTickClock = os.clock()
    while PH.Running do
        task.wait(0.1)
        if not PH.Running then break end

        local tickNow = os.clock()
        local tickDt = tickNow - lastTickClock
        lastTickClock = tickNow

        local tBackground = os.clock()
        PH.Debug.Try("BackgroundESP", function()
            local cam = Workspace.CurrentCamera
            local camPos = cam and cam.CFrame and cam.CFrame.Position
            if not camPos then return end

            local char = LocalPlayer.Character
            local hrp = char and char:FindFirstChild("HumanoidRootPart")
            local myPos = hrp and hrp.Position or camPos

            if Config.Soiled_ESP.Enabled then
                local soiledCol = Config.Soiled_ESP.Color
                local soiledTrans = Config.Soiled_ESP.Transparency
                local soiledShowName = Config.Soiled_ESP.ShowName
                local soiledShowDist = Config.Soiled_ESP.ShowDist
                for obj, s in pairs(PH.Soiled_Storage) do
                    if not obj or not obj.Parent then
                        if s.Highlight then pcall(function() s.Highlight:Destroy() end) end
                        if s.Gui then pcall(function() s.Gui:Destroy() end) end
                        PH.Soiled_Storage[obj] = nil
                    else
                        local dist = (myPos - obj.Position).Magnitude
                        if s.Highlight then
                            if s.Highlight.FillColor ~= soiledCol then s.Highlight.FillColor = soiledCol end
                            if s.Highlight.OutlineColor ~= soiledCol then s.Highlight.OutlineColor = soiledCol end
                            if s.Highlight.FillTransparency ~= soiledTrans then
                                s.Highlight.FillTransparency =
                                    soiledTrans
                            end
                            if s.Highlight.OutlineTransparency ~= soiledTrans then
                                s.Highlight.OutlineTransparency =
                                    soiledTrans
                            end
                            if not s.Highlight.Enabled then s.Highlight.Enabled = true end
                        end
                        if s.Gui then
                            local targetGuiEnabled = not not (soiledShowName or soiledShowDist)
                            if s.Gui.Enabled ~= targetGuiEnabled then s.Gui.Enabled = targetGuiEnabled end

                            if targetGuiEnabled and s.Label then
                                local text = ""
                                if soiledShowName then text = obj.Name end
                                if soiledShowDist then
                                    if text ~= "" then
                                        text = text .. " [" .. PH.math_floor(dist) .. "m]"
                                    else
                                        text = "[" .. PH.math_floor(dist) .. "m]"
                                    end
                                end
                                if s.Label.Text ~= text then s.Label.Text = text end
                                if s.Label.TextColor3 ~= soiledCol then s.Label.TextColor3 = soiledCol end
                            end
                        end
                    end
                end
            else
                if next(PH.Soiled_Storage) then
                    for _, s in pairs(PH.Soiled_Storage) do
                        if s.Highlight then pcall(function() s.Highlight:Destroy() end) end
                        if s.Gui then pcall(function() s.Gui:Destroy() end) end
                    end
                    table.clear(PH.Soiled_Storage)
                end
            end

            if Config.Soiled_ESP.Enabled then
                if not _soiledScanRunning then
                    _soiledEspAcc = _soiledEspAcc + tickDt
                    if _soiledEspAcc >= 2.0 then
                        _soiledEspAcc = 0
                        task.spawn(function()
                            local _t_start = os.clock()
                            _soiledScanRunning = true

                            local _okSoiled, _errSoiled = pcall(function()
                            local bodyPartNames = {
                                ["Head"] = true,
                                ["Torso"] = true,
                                ["Left Arm"] = true,
                                ["Right Arm"] = true,
                                ["Left Leg"] = true,
                                ["Right Leg"] = true,
                                ["HumanoidRootPart"] = true,
                                ["UpperTorso"] = true,
                                ["LowerTorso"] = true,
                                ["LeftUpperArm"] = true,
                                ["LeftLowerArm"] = true,
                                ["LeftHand"] = true,
                                ["RightUpperArm"] = true,
                                ["RightLowerArm"] = true,
                                ["RightHand"] = true,
                                ["LeftUpperLeg"] = true,
                                ["LeftLowerLeg"] = true,
                                ["LeftFoot"] = true,
                                ["RightUpperLeg"] = true,
                                ["RightLowerLeg"] = true,
                                ["RightFoot"] = true
                            }

                            local soiledMaxDist = Config.Soiled_ESP.MaxDistance
                            local minTrans = Config.Soiled_ESP.MinTransparency or 0.7
                            local candidates = {}

                            local SOILED_TREE_REFRESH = 10

                            local overlap = OverlapParams.new()
                            overlap.FilterType = Enum.RaycastFilterType.Exclude
                            overlap.FilterDescendantsInstances = { LocalPlayer.Character }

                            local seen = {}
                            local scanCount = 0

                            local function consider(obj)
                                if seen[obj] then return end
                                seen[obj] = true
                                if not obj:IsA("BasePart") then return end

                                if bodyPartNames[obj.Name] then return end

                                local p = obj.Parent
                                for _ = 1, 3 do
                                    if not p or p == workspace then break end
                                    if p:FindFirstChildOfClass("Humanoid") then return end
                                    p = p.Parent
                                end

                                local sz = obj.Size
                                if sz.X > 80 or sz.Y > 80 or sz.Z > 80 then return end

                                local isCollideless = (obj.CanCollide == false)
                                local isInvisible = (obj.Transparency >= minTrans)
                                if not (isCollideless or isInvisible) then return end

                                local d = (myPos - obj.Position).Magnitude
                                if d > soiledMaxDist then return end

                                local reason = isCollideless and "FAKE" or "INVIS"
                                if isCollideless and isInvisible then reason = "FAKE/INVIS" end
                                table.insert(candidates, { Obj = obj, Dist = d, Reason = reason })
                            end

                            for _, obj in ipairs(workspace:GetPartBoundsInRadius(myPos, soiledMaxDist, overlap)) do
                                scanCount = scanCount + 1
                                if scanCount % 1000 == 0 then task.wait() end
                                consider(obj)
                            end

                            local tree = PH._soiledUnqueryable
                            local treeNow = os.clock()
                            if not tree or treeNow - tree.At >= SOILED_TREE_REFRESH then
                                local parts = {}
                                local n = 0
                                for _, obj in ipairs(workspace:GetDescendants()) do
                                    n = n + 1
                                    if n % 2000 == 0 then task.wait() end
                                    if obj:IsA("BasePart") and obj.CanQuery == false then
                                        parts[#parts + 1] = obj
                                    end
                                end
                                tree = { At = os.clock(), Parts = parts }
                                PH._soiledUnqueryable = tree
                            end
                            for _, obj in ipairs(tree.Parts) do
                                if not seen[obj] then consider(obj) end
                            end
                            table.sort(candidates, function(a, b) return a.Dist < b.Dist end)
                            local kept = {}
                            for i = 1, math.min(100, #candidates) do
                                local c = candidates[i]
                                local o = c.Obj
                                kept[o] = true
                                if not PH.Soiled_Storage[o] then

                                    local h = Instance.new("Highlight")
                                    h.Name = PH.ObfName.SoiledHighlight
                                    h.Adornee = o
                                    h.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                                    h.Enabled = false
                                    h.Parent = o
                                    CollectionService:AddTag(h, PH.SHARED_TAG)

                                    local bg = Instance.new("BillboardGui")
                                    bg.Name = PH.ObfName.SoiledGui
                                    bg.Adornee = o
                                    bg.AlwaysOnTop = true
                                    bg.Size = UDim2.new(0, 200, 0, 50)
                                    bg.StudsOffset = Vector3.new(0, 2, 0)
                                    bg.Parent = o
                                    CollectionService:AddTag(bg, PH.SHARED_TAG)

                                    local tl = Instance.new("TextLabel")
                                    tl.Parent = bg
                                    tl.BackgroundTransparency = 1
                                    tl.Size = UDim2.new(1, 0, 1, 0)
                                    tl.Font = Enum.Font.SourceSansBold
                                    tl.TextSize = 14
                                    tl.TextColor3 = Color3.new(1, 1, 1)
                                    tl.TextStrokeTransparency = 0

                                    PH.Soiled_Storage[o] = {
                                        Highlight = h,
                                        Gui = bg,
                                        Label = tl,
                                        Adornee = o,
                                        Reason = c
                                            .Reason
                                    }
                                else
                                    PH.Soiled_Storage[o].Reason = c.Reason
                                end
                            end
                            for obj, s in pairs(PH.Soiled_Storage) do
                                if not kept[obj] then
                                    if s.Highlight then pcall(function() s.Highlight:Destroy() end) end
                                    if s.Gui then pcall(function() s.Gui:Destroy() end) end
                                    PH.Soiled_Storage[obj] = nil
                                end
                            end

                            PH.PerfRecord("Soiled_Scan", (os.clock() - _t_start) * 1000)
                            end)
                            if not _okSoiled then
                                PH.Debug.Record("SoiledScan", _errSoiled)
                            end
                            _soiledScanRunning = false
                        end)
                    end
                end

            end

            local tItem = os.clock()

            if Config.Item_ESP.Enabled then
                local maxDist = Config.Item_ESP.MaxDistance
                local col = Config.Item_ESP.Color
                local trans = Config.Item_ESP.Transparency
                local showName = Config.Item_ESP.ShowName
                local showDist = Config.Item_ESP.ShowDist

                for prompt in pairs(PH._itemPromptCache) do
                    local parent = prompt.Parent
                    if parent and parent:IsA("Attachment") then parent = parent.Parent end

                    local memo = PH._itemPartCache[prompt]
                    local part = memo and memo.Part
                    if not (part and part.Parent and memo.Parent == parent) then
                        part = nil
                        if parent and parent:IsA("BasePart") then
                            part = parent
                        elseif parent then
                            part = (parent:IsA("Model") and parent.PrimaryPart) or parent:FindFirstChildWhichIsA("BasePart", true)
                        end
                        PH._itemPartCache[prompt] = { Part = part, Parent = parent }
                    end

                    if not prompt.Parent then
                        PH._itemPromptCache[prompt] = nil
                        PH._itemPartCache[prompt] = nil
                        if PH.Item_Storage[prompt] then
                            for k, obj in pairs(PH.Item_Storage[prompt]) do
                                if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                    pcall(function() obj:Destroy() end)
                                end
                            end
                            PH.Item_Storage[prompt] = nil
                        end
                    elseif not part or not part.Parent then

                        if PH.Item_Storage[prompt] then
                            local s = PH.Item_Storage[prompt]
                            if s.Highlight and s.Highlight.Enabled then s.Highlight.Enabled = false end
                            if s.Gui and s.Gui.Enabled then s.Gui.Enabled = false end
                        end
                    else
                        local nameText = prompt.ObjectText
                        if not nameText or nameText == "" then nameText = prompt.ActionText end
                        if not nameText or nameText == "" then nameText = parent.Name end
                        if Config.Item_ESP.Blacklist[prompt] == true or not prompt.Enabled then
                            if PH.Item_Storage[prompt] then
                                for k, obj in pairs(PH.Item_Storage[prompt]) do
                                    if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                        pcall(function() obj:Destroy() end)
                                    end
                                end
                                PH.Item_Storage[prompt] = nil
                            end
                        else
                            local dist = (myPos - part.Position).Magnitude
                            if dist <= maxDist then
                                local s = PH.Item_Storage[prompt]
                                if not s or s.Adornee ~= part then
                                    if s then
                                        for k, obj in pairs(s) do
                                            if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                                pcall(function() obj:Destroy() end)
                                            end
                                        end
                                    end

                                    s = { Adornee = part }
                                    PH.Item_Storage[prompt] = s

                                    local adornTarget = part
                                    if parent:IsA("Model") and not parent:IsA("Workspace") then
                                        adornTarget = parent
                                    elseif part and part.Parent and part.Parent:IsA("Model") and not part.Parent:IsA("Workspace") then
                                        adornTarget = part.Parent
                                    end

                                    local hl = Instance.new("Highlight")
                                    hl.Name = PH.ObfName.ItemHighlight
                                    hl.Adornee = adornTarget
                                    hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                                    hl.Enabled = false
                                    hl.Parent = adornTarget
                                    s.Highlight = hl
                                    CollectionService:AddTag(hl, PH.SHARED_TAG)

                                    local bgui = Instance.new("BillboardGui")
                                    bgui.Name = PH.ObfName.ItemText
                                    bgui.Size = UDim2.new(0, 220, 0, 50)
                                    bgui.StudsOffset = Vector3.new(0, 2.5, 0)
                                    bgui.AlwaysOnTop = true

                                    local list = Instance.new("UIListLayout", bgui)
                                    list.SortOrder = Enum.SortOrder.LayoutOrder
                                    list.HorizontalAlignment = Enum.HorizontalAlignment.Center
                                    list.Padding = UDim.new(0, 1)

                                    local nameLbl = Instance.new("TextLabel")
                                    nameLbl.Name = "Name"
                                    nameLbl.BackgroundTransparency = 1
                                    nameLbl.Size = UDim2.new(1, 0, 0, 14)
                                    nameLbl.Font = Enum.Font.GothamBold
                                    nameLbl.TextSize = 14
                                    nameLbl.TextStrokeTransparency = 0.5
                                    nameLbl.LayoutOrder = 1
                                    nameLbl.Parent = bgui
                                    s.NameTxt = nameLbl

                                    local distLbl = Instance.new("TextLabel")
                                    distLbl.Name = "Dist"
                                    distLbl.BackgroundTransparency = 1
                                    distLbl.Size = UDim2.new(1, 0, 0, 12)
                                    distLbl.Font = Enum.Font.GothamBold
                                    distLbl.TextSize = 12
                                    distLbl.TextStrokeTransparency = 0.5
                                    distLbl.LayoutOrder = 2
                                    distLbl.Parent = bgui
                                    s.DistTxt = distLbl

                                    bgui.Parent = part
                                    s.Gui = bgui
                                    CollectionService:AddTag(bgui, PH.SHARED_TAG)
                                end

                                if s.Highlight then
                                    if s.Highlight.FillColor ~= col then s.Highlight.FillColor = col end
                                    if s.Highlight.OutlineColor ~= col then s.Highlight.OutlineColor = col end
                                    if s.Highlight.FillTransparency ~= trans then s.Highlight.FillTransparency = trans end
                                    if s.Highlight.OutlineTransparency ~= trans then
                                        s.Highlight.OutlineTransparency =
                                            trans
                                    end
                                    if not s.Highlight.Enabled then s.Highlight.Enabled = true end
                                end

                                if s.NameTxt.Text ~= nameText then s.NameTxt.Text = nameText end
                                if s.NameTxt.TextColor3 ~= col then s.NameTxt.TextColor3 = col end
                                if s.NameTxt.Visible ~= showName then s.NameTxt.Visible = showName end

 local distInt = PH.math_floor(dist)
 if s.DistInt ~= distInt then
 s.DistInt = distInt
 s.DistTxt.Text = distInt .. "m"
 end
                                if s.DistTxt.TextColor3 ~= col then s.DistTxt.TextColor3 = col end
                                if s.DistTxt.Visible ~= showDist then s.DistTxt.Visible = showDist end

                                if not s.Gui.Enabled then s.Gui.Enabled = true end
                            else
                                local s = PH.Item_Storage[prompt]
                                if s then

                                    if s.Highlight and s.Highlight.Enabled then s.Highlight.Enabled = false end
                                    if s.Gui and s.Gui.Enabled then s.Gui.Enabled = false end
                                end
                            end
                        end
                    end
                end
            else
                if next(PH.Item_Storage) then
                    for _, s in pairs(PH.Item_Storage) do
                        for k, obj in pairs(s) do
                            if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                pcall(function() obj:Destroy() end)
                            end
                        end
                    end
                    table.clear(PH.Item_Storage)
                end
            end

            if Config.ClickItem_ESP.Enabled then
                local maxDist = Config.ClickItem_ESP.MaxDistance
                local col = Config.ClickItem_ESP.Color
                local trans = Config.ClickItem_ESP.Transparency
                local showName = Config.ClickItem_ESP.ShowName
                local showDist = Config.ClickItem_ESP.ShowDist

                for cd in pairs(PH._clickDetCache) do
                    local parent = cd.Parent
                    if parent and parent:IsA("Attachment") then parent = parent.Parent end

                    local memo = PH._clickPartCache[cd]
                    local part = memo and memo.Part
                    if not (part and part.Parent and memo.Parent == parent) then
                        part = nil
                        if parent and parent:IsA("BasePart") then
                            part = parent
                        elseif parent then
                            part = (parent:IsA("Model") and parent.PrimaryPart) or parent:FindFirstChildWhichIsA("BasePart", true)
                        end
                        PH._clickPartCache[cd] = { Part = part, Parent = parent }
                    end

                    if not cd.Parent then
                        PH._clickDetCache[cd] = nil
                        PH._clickPartCache[cd] = nil
                        if PH.ClickItem_Storage[cd] then
                            for k, obj in pairs(PH.ClickItem_Storage[cd]) do
                                if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                    pcall(function() obj:Destroy() end)
                                end
                            end
                            PH.ClickItem_Storage[cd] = nil
                        end
                    elseif not part or not part.Parent then
                        if PH.ClickItem_Storage[cd] then
                            local s = PH.ClickItem_Storage[cd]
                            if s.Highlight and s.Highlight.Enabled then s.Highlight.Enabled = false end
                            if s.Gui and s.Gui.Enabled then s.Gui.Enabled = false end
                        end
                    else
                        local nameText = parent and parent.Name or part.Name
                        if Config.ClickItem_ESP.Blacklist[cd] == true then
                            if PH.ClickItem_Storage[cd] then
                                for k, obj in pairs(PH.ClickItem_Storage[cd]) do
                                    if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                        pcall(function() obj:Destroy() end)
                                    end
                                end
                                PH.ClickItem_Storage[cd] = nil
                            end
                        else
                            local dist = (myPos - part.Position).Magnitude
                            if dist <= maxDist then
                                local s = PH.ClickItem_Storage[cd]
                                if not s or s.Adornee ~= part then
                                    if s then
                                        for k, obj in pairs(s) do
                                            if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                                pcall(function() obj:Destroy() end)
                                            end
                                        end
                                    end

                                    s = { Adornee = part }
                                    PH.ClickItem_Storage[cd] = s

                                    local adornTarget = part
                                    if parent:IsA("Model") and not parent:IsA("Workspace") then
                                        adornTarget = parent
                                    elseif part and part.Parent and part.Parent:IsA("Model") and not part.Parent:IsA("Workspace") then
                                        adornTarget = part.Parent
                                    end

                                    local hl = Instance.new("Highlight")
                                    hl.Name = PH.ObfName.ClickHighlight
                                    hl.Adornee = adornTarget
                                    hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
                                    hl.Enabled = false
                                    hl.Parent = adornTarget
                                    s.Highlight = hl
                                    CollectionService:AddTag(hl, PH.SHARED_TAG)

                                    local bgui = Instance.new("BillboardGui")
                                    bgui.Name = PH.ObfName.ClickText
                                    bgui.Size = UDim2.new(0, 220, 0, 50)
                                    bgui.StudsOffset = Vector3.new(0, 2.5, 0)
                                    bgui.AlwaysOnTop = true

                                    local list = Instance.new("UIListLayout", bgui)
                                    list.SortOrder = Enum.SortOrder.LayoutOrder
                                    list.HorizontalAlignment = Enum.HorizontalAlignment.Center
                                    list.Padding = UDim.new(0, 1)

                                    local nameLbl = Instance.new("TextLabel")
                                    nameLbl.Name = "Name"
                                    nameLbl.BackgroundTransparency = 1
                                    nameLbl.Size = UDim2.new(1, 0, 0, 14)
                                    nameLbl.Font = Enum.Font.GothamBold
                                    nameLbl.TextSize = 14
                                    nameLbl.TextStrokeTransparency = 0.5
                                    nameLbl.LayoutOrder = 1
                                    nameLbl.Parent = bgui
                                    s.NameTxt = nameLbl

                                    local distLbl = Instance.new("TextLabel")
                                    distLbl.Name = "Dist"
                                    distLbl.BackgroundTransparency = 1
                                    distLbl.Size = UDim2.new(1, 0, 0, 12)
                                    distLbl.Font = Enum.Font.GothamBold
                                    distLbl.TextSize = 12
                                    distLbl.TextStrokeTransparency = 0.5
                                    distLbl.LayoutOrder = 2
                                    distLbl.Parent = bgui
                                    s.DistTxt = distLbl

                                    bgui.Parent = part
                                    s.Gui = bgui
                                    CollectionService:AddTag(bgui, PH.SHARED_TAG)
                                end

                                if s.Highlight then
                                    if s.Highlight.FillColor ~= col then s.Highlight.FillColor = col end
                                    if s.Highlight.OutlineColor ~= col then s.Highlight.OutlineColor = col end
                                    if s.Highlight.FillTransparency ~= trans then s.Highlight.FillTransparency = trans end
                                    if s.Highlight.OutlineTransparency ~= trans then
                                        s.Highlight.OutlineTransparency =
                                            trans
                                    end
                                    if not s.Highlight.Enabled then s.Highlight.Enabled = true end
                                end

                                if s.NameTxt.Text ~= nameText then s.NameTxt.Text = nameText end
                                if s.NameTxt.TextColor3 ~= col then s.NameTxt.TextColor3 = col end
                                if s.NameTxt.Visible ~= showName then s.NameTxt.Visible = showName end

 local distInt = PH.math_floor(dist)
 if s.DistInt ~= distInt then
 s.DistInt = distInt
 s.DistTxt.Text = distInt .. "m"
 end
                                if s.DistTxt.TextColor3 ~= col then s.DistTxt.TextColor3 = col end
                                if s.DistTxt.Visible ~= showDist then s.DistTxt.Visible = showDist end

                                if not s.Gui.Enabled then s.Gui.Enabled = true end
                            else
                                local s = PH.ClickItem_Storage[cd]
                                if s then
                                    if s.Highlight and s.Highlight.Enabled then s.Highlight.Enabled = false end
                                    if s.Gui and s.Gui.Enabled then s.Gui.Enabled = false end
                                end
                            end
                        end
                    end
                end
            else
                if next(PH.ClickItem_Storage) then
                    for _, s in pairs(PH.ClickItem_Storage) do
                        for k, obj in pairs(s) do
                            if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                pcall(function() obj:Destroy() end)
                            end
                        end
                    end
                    table.clear(PH.ClickItem_Storage)
                end
            end

            if Config.EventTrigger_ESP.Enabled then
                local maxDist = Config.EventTrigger_ESP.MaxDistance
                local col = Config.EventTrigger_ESP.Color
                local trans = Config.EventTrigger_ESP.Transparency
                local showName = Config.EventTrigger_ESP.ShowName
                local showDist = Config.EventTrigger_ESP.ShowDist

                for tt in pairs(PH._triggerCache) do
                    local part = tt.Parent

                    if not tt.Parent then
                        PH._triggerCache[tt] = nil
                        if PH.Trigger_Storage[tt] then
                            for k, obj in pairs(PH.Trigger_Storage[tt]) do
                                if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                    pcall(function() obj:Destroy() end)
                                end
                            end
                            PH.Trigger_Storage[tt] = nil
                        end
                    elseif not part or not part:IsA("BasePart") then
                        if PH.Trigger_Storage[tt] then
                            local s = PH.Trigger_Storage[tt]
                            if s.Highlight then s.Highlight.Visible = false end
                            if s.Gui and s.Gui.Enabled then s.Gui.Enabled = false end
                        end
                    elseif Config.EventTrigger_ESP.Blacklist[tt] == true then
                        if PH.Trigger_Storage[tt] then
                            for k, obj in pairs(PH.Trigger_Storage[tt]) do
                                if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                    pcall(function() obj:Destroy() end)
                                end
                            end
                            PH.Trigger_Storage[tt] = nil
                        end
                    else
                        local nameText = part.Name
                        local dist = (myPos - part.Position).Magnitude
                        if dist <= maxDist then
                            local s = PH.Trigger_Storage[tt]
                            if not s or s.Adornee ~= part then
                                if s then
                                    for k, obj in pairs(s) do
                                        if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                            pcall(function() obj:Destroy() end)
                                        end
                                    end
                                end

                                s = { Adornee = part }
                                PH.Trigger_Storage[tt] = s

                                local h = Instance.new("BoxHandleAdornment")

                                h.Name = "PenguinHub_Trigger_Box"
                                h.Color3 = col
                                h.Transparency = trans
                                h.AlwaysOnTop = true
                                h.ZIndex = 5
                                h.Size = part.Size + Vector3.new(0.1, 0.1, 0.1)
                                h.Adornee = part
                                h.Parent = CoreGui
                                CollectionService:AddTag(h, PH.SHARED_TAG)
                                s.Highlight = h

                                local b = Instance.new("BillboardGui")
                                b.Name = "PenguinHub_Trigger_Billboard"
                                b.Size = UDim2.new(0, 200, 0, 50)
                                b.AlwaysOnTop = true
                                b.Parent = CoreGui
                                b.Adornee = part

                                CollectionService:AddTag(b, PH.SHARED_TAG)

                                local tl = Instance.new("TextLabel")
                                tl.Name = "Text"
                                tl.Size = UDim2.new(1, 0, 1, 0)
                                tl.BackgroundTransparency = 1
                                tl.Font = Enum.Font.GothamMedium
                                tl.TextSize = 14
                                tl.TextColor3 = col
                                tl.TextStrokeTransparency = 0
                                tl.Parent = b
                                s.Gui = b
                                s.TextLabel = tl
                            end

                            if s.Highlight then
                                if not s.Highlight.Visible then s.Highlight.Visible = true end
                                if s.Highlight.Color3 ~= col then s.Highlight.Color3 = col end
                                if s.Highlight.Transparency ~= trans then s.Highlight.Transparency = trans end

                                local boxSize = part.Size + Vector3.new(0.1, 0.1, 0.1)
                                if s.Highlight.Size ~= boxSize then s.Highlight.Size = boxSize end
                            end
                            if not s.Gui.Enabled then s.Gui.Enabled = true end

                            local txt = ""
                            if showName then txt = txt .. "[Trigger: " .. nameText .. "]\n" end
                            if showDist then txt = txt .. PH.math_floor(dist) .. "m" end
                            if s.TextLabel.Text ~= txt then s.TextLabel.Text = txt end
                            if s.TextLabel.TextColor3 ~= col then s.TextLabel.TextColor3 = col end
                        else
                            if PH.Trigger_Storage[tt] then
                                if PH.Trigger_Storage[tt].Highlight then PH.Trigger_Storage[tt].Highlight.Visible = false end
                                if PH.Trigger_Storage[tt].Gui.Enabled then PH.Trigger_Storage[tt].Gui.Enabled = false end
                            end
                        end
                    end
                end
            else
                if next(PH.Trigger_Storage) then
                    for _, s in pairs(PH.Trigger_Storage) do
                        for k, obj in pairs(s) do
                            if k ~= "Adornee" and k ~= "Part" and typeof(obj) == "Instance" then
                                pcall(function() obj:Destroy() end)
                            end
                        end
                    end
                    table.clear(PH.Trigger_Storage)
                end
            end

            PH.PerfRecord("Item_Scan", (os.clock() - tItem) * 1000)
        end)

        PH.PerfRecord("Background", (os.clock() - tBackground) * 1000)
    end
end)

function PH.ApplyInstaInteract(obj)
    if obj:IsA("ProximityPrompt") then
        PH._allPrompts[obj] = true
        if Config.World.InstaInteract then
            if PH.OriginalPromptHoldDurations[obj] == nil then
                PH.OriginalPromptHoldDurations[obj] = obj.HoldDuration
            end
            if obj.HoldDuration ~= 0 then
                obj.HoldDuration = 0
            end
        end
    end
end

function PH.RefreshInteractCaches()
    if not PH.Running then return end
    if PH._cacheScanRunning then
        PH._cacheScanAgain = true
        return
    end
    PH._cacheScanRunning = true
    task.spawn(function()
        repeat
            PH._cacheScanAgain = false
            local scanned = 0
            pcall(function()
                for _, desc in ipairs(Workspace:GetDescendants()) do
                    if not PH.Running then break end
                    if desc:IsA("ProximityPrompt") then
                        AddItemPrompt(desc)
                        PH.ApplyInstaInteract(desc)
                    elseif desc:IsA("ClickDetector") then
                        AddClickDetector(desc)
                    elseif desc:IsA("TouchTransmitter") then
                        AddEventTrigger(desc)
                    end
                    scanned = scanned + 1
                    if scanned % 2000 == 0 then task.wait() end
                end
            end)
        until not PH._cacheScanAgain or not PH.Running
        PH._cacheScanRunning = false
    end)
end

local NPC_REGISTER_DELAY = 0.2
PH._npcQueue = {}
PH._npcQueueKind = {}
PH._npcQueueAt = {}
PH._npcQueued = {}
local _npcQueueRunning = false

local function DrainNPCQueue()
 if _npcQueueRunning then return end
 _npcQueueRunning = true
 task.spawn(function()
 while PH.Running do
 local processed = 0
 local budget = os.clock() + 0.001
 local now = os.clock()
 for model in next, PH._npcQueue do
 if os.clock() > budget then break end
 local queuedAt = PH._npcQueueAt[model] or now
 if now - queuedAt >= NPC_REGISTER_DELAY then
 local kind = PH._npcQueueKind[model]
 PH._npcQueue[model] = nil
 PH._npcQueueKind[model] = nil
 PH._npcQueueAt[model] = nil
 PH._npcQueued[model] = nil
 processed = processed + 1
 if model.Parent then
 if kind == "npc" then
 PH.AddNPC(model)
 elseif PH.AddNonHumanoidModel then
 PH.AddNonHumanoidModel(model)
 end
 end
 end
 end

 if next(PH._npcQueue) == nil then
 _npcQueueRunning = false
 if next(PH._npcQueue) ~= nil then DrainNPCQueue() end
 return
 end

 task.wait(processed > 0 and 0.02 or 0.1)
 end
 end)
end

local function EnqueueRegistration(inst, kind)
 if not inst or PH._npcQueued[inst] then return end
 PH._npcQueued[inst] = true
 PH._npcQueue[inst] = true
 PH._npcQueueKind[inst] = kind
 PH._npcQueueAt[inst] = os.clock()
 DrainNPCQueue()
end

Track(Workspace.DescendantAdded:Connect(function(desc)
 if not PH.Running then return end
 if desc:IsA("ProximityPrompt") then
 AddItemPrompt(desc)
 PH.ApplyInstaInteract(desc)
 elseif desc:IsA("ClickDetector") then
 AddClickDetector(desc)
 elseif desc:IsA("TouchTransmitter") then
 AddEventTrigger(desc)
 elseif desc:IsA("Humanoid") then
 EnqueueRegistration(desc.Parent, "npc")
 elseif desc:IsA("Model") then
 EnqueueRegistration(desc, "model")
 end
end))

task.spawn(function()
    while PH.Running do
        task.wait(1)
        if not PH.Running then break end
        if Config.World.InstaInteract then
            for prompt in pairs(PH._allPrompts) do
                if prompt.Parent and prompt.HoldDuration ~= 0 then
                    pcall(function()
                        if PH.OriginalPromptHoldDurations[prompt] == nil then
                            PH.OriginalPromptHoldDurations[prompt] = prompt.HoldDuration
                        end
                        prompt.HoldDuration = 0
                    end)
                end
            end
        else

            for prompt, originalDuration in pairs(PH.OriginalPromptHoldDurations) do
                if prompt.Parent then
                    pcall(function()
                        if prompt.HoldDuration ~= originalDuration then
                            prompt.HoldDuration = originalDuration
                        end
                    end)
                end
            end
            table.clear(PH.OriginalPromptHoldDurations)
        end
    end
end)

task.spawn(function()
    task.wait(1.2)
    local tScan = os.clock()
    local queue = workspace:GetChildren()
    local index = 1
    local frameStart = os.clock()

    local models = {}
    local dynamicModels = {}

    local function markDynamic(inst)
        local p = inst.Parent
        while p and p ~= workspace do
            if p:IsA("Model") then

                if dynamicModels[p] then return end
                dynamicModels[p] = true
            end
            p = p.Parent
        end
    end

 local function ScanChild(child)
            if child:IsA("ProximityPrompt") then
                AddItemPrompt(child)
                PH.ApplyInstaInteract(child)
            elseif child:IsA("ClickDetector") then
                AddClickDetector(child)
            elseif child:IsA("TouchTransmitter") then
                AddEventTrigger(child)
            elseif child:IsA("Humanoid") and child.Parent then
                PH.AddNPC(child.Parent)
            elseif child:IsA("Model") and not Players:GetPlayerFromCharacter(child) then
                models[#models + 1] = child
            end

            if child:IsA("BasePart") then
                if not child.Anchored then markDynamic(child) end
            elseif child:IsA("Animator") or child:IsA("AnimationController") then
                markDynamic(child)
            end

            local children = child:GetChildren()
            local numChildren = #children
            if numChildren > 0 then
                table.move(children, 1, numChildren, #queue + 1, queue)
            end
 end

    while index <= #queue do
        if not PH.Running then break end

        local child = queue[index]
        index = index + 1

 pcall(ScanChild, child)

        if os.clock() - frameStart > 0.003 then
            task.wait()
            frameStart = os.clock()
        end
    end

    for i = 1, #models do
        if not PH.Running then break end
        local model = models[i]
        if dynamicModels[model] then
            pcall(PH.AddNonHumanoidModel, model, true)
        end
        if os.clock() - frameStart > 0.003 then
            task.wait()
            frameStart = os.clock()
        end
    end

    if PH.PerfRecord then PH.PerfRecord("Startup_Scan", (os.clock() - tScan) * 1000) end
end)

PH.AntiAFK_Disabled = PH.AntiAFK_Disabled or {}
task.spawn(function()
    while PH.Running do
        task.wait(30)
        if not PH.Running then break end
        if Config.World.AntiAFK and getconnections then
            pcall(function()
                for _, connection in pairs(getconnections(LocalPlayer.Idled)) do
                    connection:Disable()
                    PH.AntiAFK_Disabled[connection] = true
                end
            end)
        end
    end
end)
PH.AntiAFKRestore = function()
    for connection in pairs(PH.AntiAFK_Disabled) do
        pcall(function() connection:Enable() end)
    end
    table.clear(PH.AntiAFK_Disabled)
end

Track(UserInputService.InputBegan:Connect(function(input, processed)
    if not PH.Running then return end

    if processed then
        if not UserInputService:GetFocusedTextBox() then
            if IsInputMatch(input, Config.Keybinds.PlayerAim) then IsPlayerAiming = true end
            if IsInputMatch(input, Config.Keybinds.NPCAim) then IsNPCAiming = true end
        end
        return
    end

    if IsInputMatch(input, Config.Keybinds.Menu) then
        MainFrame.Visible = not MainFrame.Visible
        local isShowing = MainFrame.Visible

        if isShowing then
            ApplyPopupVisibility()
        else
            if ESPPopups.NPC.Frame then ESPPopups.NPC.Frame.Visible = false end
            if ESPPopups.Item.Frame then ESPPopups.Item.Frame.Visible = false end
            if ESPPopups.Click.Frame then ESPPopups.Click.Frame.Visible = false end
            if ESPPopups.Trigger.Frame then ESPPopups.Trigger.Frame.Visible = false end
        end
    end

    if input.KeyCode == Enum.KeyCode.Backspace and UserInputService:IsKeyDown(Enum.KeyCode.RightShift) then
        pcall(function()
            local ctl = PH.GetControls and PH.GetControls()
            if ctl and ctl.Enable then
                ctl:Enable()
            end
            local char = LocalPlayer.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")

            if hum then
                hum.PlatformStand = false
                hum.Sit = false
            end
            UserInputService.MouseBehavior = Enum.MouseBehavior.Default
            UserInputService.MouseIconEnabled = true
            pcall(function() UserInputService.MouseDeltaSensitivity = 1 end)
        end)
    end

    if IsInputMatch(input, Config.Keybinds.PlayerAim) then IsPlayerAiming = true end
    if IsInputMatch(input, Config.Keybinds.NPCAim) then IsNPCAiming = true end
    if IsInputMatch(input, Config.Keybinds.ESP) then ToggleFeature("ESP") end
    if IsInputMatch(input, Config.Keybinds.NPCESP) then ToggleFeature("NPC_ESP") end
    if IsInputMatch(input, Config.Keybinds.ClickESP) then ToggleFeature("ClickESP") end
    if IsInputMatch(input, Config.Keybinds.ItemESP) then ToggleFeature("ItemESP") end
    if IsInputMatch(input, Config.Keybinds.EventTriggerESP) then ToggleFeature("EventTriggerESP") end
    if IsInputMatch(input, Config.Keybinds.Fly) then ToggleFeature("Fly") end
    if IsInputMatch(input, Config.Keybinds.Noclip) then ToggleFeature("Noclip") end
    if IsInputMatch(input, Config.Keybinds.FlySpeedUp) then
        Config.Movement.Fly_Speed = Config.Movement.Fly_Speed + 50
        Config.Movement.Freecam_Speed = math.clamp((Config.Movement.Freecam_Speed or 1) + 0.5, 0.1, 20)
        local g = (getgenv and getgenv()) or _G
        g.PenguinHub_FreecamSpeed = Config.Movement.Freecam_Speed
        if PH.UI_SliderRefs.Fly_Speed then PH.UI_SliderRefs.Fly_Speed(Config.Movement.Fly_Speed, false) end
        if PH.UI_SliderRefs.Freecam_Speed then PH.UI_SliderRefs.Freecam_Speed(Config.Movement.Freecam_Speed, false) end
        if UpdateStatusList then UpdateStatusList() end
    end
    if IsInputMatch(input, Config.Keybinds.FlySpeedDown) then
        Config.Movement.Fly_Speed = math.max(0, Config.Movement.Fly_Speed - 50)
        Config.Movement.Freecam_Speed = math.clamp((Config.Movement.Freecam_Speed or 1) - 0.5, 0.1, 20)
        local g = (getgenv and getgenv()) or _G
        g.PenguinHub_FreecamSpeed = Config.Movement.Freecam_Speed
        if PH.UI_SliderRefs.Fly_Speed then PH.UI_SliderRefs.Fly_Speed(Config.Movement.Fly_Speed, false) end
        if PH.UI_SliderRefs.Freecam_Speed then PH.UI_SliderRefs.Freecam_Speed(Config.Movement.Freecam_Speed, false) end
        if UpdateStatusList then UpdateStatusList() end
    end

    if Config.Movement.InfJump and input.KeyCode == Enum.KeyCode.Space then
        local hum = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("Humanoid")
        if hum then hum:ChangeState(Enum.HumanoidStateType.Jumping) end
    end

    if Config.Movement.ClickTP and input.UserInputType == Enum.UserInputType.MouseButton1 then
        if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) or UserInputService:IsKeyDown(Enum.KeyCode.RightControl) then
            if PH.ClickTPRun then
                PH.Debug.Try("ClickTP", PH.ClickTPRun)
            end
        end
    end

    if input.KeyCode == Enum.KeyCode.V then
        local newPart = (Config.AimBot.TargetPart == "Head") and "HumanoidRootPart" or "Head"
        Config.AimBot.TargetPart = newPart
        Config.NPC_Aim.TargetPart = newPart
        if PH.TargetPartLabel then PH.TargetPartLabel.Text = "Target: " .. Config.AimBot.TargetPart end
    end

    if input.KeyCode == Enum.KeyCode.Insert then
        if PH.ServerHop then PH.ServerHop() end
    end

    if input.KeyCode == Enum.KeyCode.Delete then
        local ok, err = pcall(TeleportService.TeleportToPlaceInstance, TeleportService, game.PlaceId, game.JobId, LocalPlayer)
        if not ok and Notify then Notify("Rejoin", "Teleport failed: " .. tostring(err), 3) end
    end
end))

Track(UserInputService.InputEnded:Connect(function(input)
    if IsInputMatch(input, Config.Keybinds.PlayerAim) then IsPlayerAiming = false end
    if IsInputMatch(input, Config.Keybinds.NPCAim) then IsNPCAiming = false end
end))

task.spawn(function()
    local dateStr = os.date("%Y-%m-%d %H:%M:%S")
    local gameName = "Unknown Game"

    pcall(function()
        gameName = game:GetService("MarketplaceService"):GetProductInfo(game.PlaceId).Name
    end)

    local gameUrl = "https://www.roblox.com/games/" .. tostring(game.PlaceId)
    local jobId = tostring(game.JobId)
    local shortId = jobId:sub(1, 4) .. "-" .. jobId:sub(5, 8)
    local entry = string.format("[%s] Game: %s | Server ID: %s | Link: %s | PlaceId: %s | JobId: %s", dateStr, gameName,
        shortId, gameUrl, tostring(game.PlaceId), jobId)

    pcall(function()
        writefile("PenguinHub_LastServer.txt", entry)
    end)

    pcall(function()
        local existing = ""
        if isfile and isfile("PenguinHub_ServerLog.txt") then
            existing = readfile("PenguinHub_ServerLog.txt")
        end
        local lines = {}
        for line in (existing .. "\n"):gmatch("([^\r\n]*)\r?\n") do
            if line ~= "" then lines[#lines + 1] = line end
        end
        while #lines > 199 do table.remove(lines, 1) end
        lines[#lines + 1] = entry
        writefile("PenguinHub_ServerLog.txt", table.concat(lines, "\n") .. "\n")
    end)

end)

task.spawn(function()
    while PH.Running do
        task.wait(0.5)
        pcall(function()

            if not (Config and Config.Movement and Config.Movement.Fly_Enabled) and not PH.TourRunning then
                local char = LocalPlayer.Character
                local hrp = char and char:FindFirstChild("HumanoidRootPart")
                if hrp and hrp.Anchored then hrp.Anchored = false end
                local hum = char and char:FindFirstChildOfClass("Humanoid")
                if hum and hum.PlatformStand then
                    hum.PlatformStand = false
                end
            end
        end)
    end
end)

task.spawn(function()
    while PH.Running do
        pcall(function()
            local char = LocalPlayer.Character
            local hum = char and char:FindFirstChildOfClass("Humanoid")
            if not hum then return end

            if not Config.Movement.WalkSpeed and typeof(hum.WalkSpeed) == "number" and hum.WalkSpeed > 0 then
                PH.MovementDefaults.WalkSpeed = hum.WalkSpeed
            end
            if not Config.Movement.JumpPower and typeof(hum.JumpPower) == "number" and hum.JumpPower > 0 then
                PH.MovementDefaults.JumpPower = hum.JumpPower
            end
            if typeof(hum.JumpHeight) == "number" then
                PH.MovementDefaults.JumpHeight = hum.JumpHeight
            end
            if typeof(hum.UseJumpPower) == "boolean" then
                PH.MovementDefaults.UseJumpPower = hum.UseJumpPower
            end

            if PH.UI_SliderRefs then
                if PH.UI_SliderRefs.Move_WalkSpeed and not Config.Movement.WalkSpeed then
                    PH.UI_SliderRefs.Move_WalkSpeed(PH.MovementDefaults.WalkSpeed, false)
                end
                if PH.UI_SliderRefs.Move_JumpPower and not Config.Movement.JumpPower then
                    PH.UI_SliderRefs.Move_JumpPower(PH.MovementDefaults.JumpPower, false)
                end
            end
        end)
        task.wait(1.5)
    end
end)

task.spawn(function()

    for featureName in pairs(PH.UI_Refs) do
        if PH.GetFeatureState(featureName) then
            PH.Debug.Try("InitFeature:" .. tostring(featureName), SetFeatureState, featureName, true)
        end
    end
end)

task.spawn(function()
    while PH.Running do
        task.wait(0.2)
        if Config.World.UnlockCamera then
            pcall(function()
                if LocalPlayer.CameraMode == Enum.CameraMode.LockFirstPerson then
                    LocalPlayer.CameraMode = Enum.CameraMode.Classic
                end
                if LocalPlayer.CameraMaxZoomDistance < 10 then
                    LocalPlayer.CameraMaxZoomDistance = 400
                end
            end)
        end
    end
end)

if queue_on_teleport then
    local teleportConn
    teleportConn = LocalPlayer.OnTeleport:Connect(function(State)
        if State == Enum.TeleportState.Started or State == Enum.TeleportState.InProgress then
            local source = getgenv().PenguinHubSource
            if not source and isfile and readfile then
                if isfile("PENGUINHUB.lua") then
                    source = [[loadstring(readfile("PENGUINHUB.lua"))()]]
                elseif isfile("PENGUINHUB.txt") then
                    source = [[loadstring(readfile("PENGUINHUB.txt"))()]]
                elseif isfile("PENGUINHUB.luau") then
                    source = [[loadstring(readfile("PENGUINHUB.luau"))()]]
                end
            end
            if not source then

                if teleportConn then teleportConn:Disconnect() end
                return
            end
            pcall(function()
                queue_on_teleport(source)
            end)
            if teleportConn then teleportConn:Disconnect() end
        end
    end)
    Track(teleportConn)
end

pcall(function()
    local soundService = game:GetService("SoundService")
    for _, desc in ipairs(soundService:GetDescendants()) do
        pcall(UpdateSoundVolume, desc)
    end
end)
pcall(function()
    for _, desc in ipairs(workspace:GetDescendants()) do
        pcall(UpdateSoundVolume, desc)
    end
end)
pcall(function()
    local playerGui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
    if playerGui then
        for _, desc in ipairs(playerGui:GetDescendants()) do
            pcall(UpdateSoundVolume, desc)
        end
    end
end)
pcall(function()
    AudioState.UpdateGameVolume()
end)

Track(game.DescendantAdded:Connect(function(desc)
    pcall(function()
        if desc:IsA("Sound") then
            UpdateSoundVolume(desc)
        end
    end)
end))

task.spawn(function()
    while PH.Running do
        task.wait(2)
        if not PH.Running then break end
        if AudioState.UpdateWiretaps then
            local t1 = os.clock()
            pcall(AudioState.UpdateWiretaps)
            if PH.PerfRecord then PH.PerfRecord("Wiretap", (os.clock() - t1) * 1000) end
        end
    end
end)

local clickLast, clickLastPrev, clickLastErr = 0, 0, 0
local clickMouse = LocalPlayer:GetMouse()
local marker = nil
local markerShown = false

local function myParts()
    local ch = LocalPlayer.Character
    local hum = ch and ch:FindFirstChildOfClass("Humanoid")
    local root = ch and ch:FindFirstChild("HumanoidRootPart")
    return ch, hum, root
end

local function flyOn()
    return Config.Movement.Fly_Enabled == true
end

local function moveBlocked(ch, hum, root, allowAnchored)
    if not (ch and hum and root) or hum.Health <= 0 then return "character is not ready" end
    if hum.SeatPart or hum.Sit then return "character is seated" end
    if root.Anchored and not allowAnchored then return "root is anchored" end
    return nil
end

local function clickTarget()
    local ch, hum, root = myParts()
    if not (ch and hum and root) or hum.Health <= 0 then return nil, "Character is not ready." end

    local prev = clickMouse.TargetFilter
    clickMouse.TargetFilter = ch
    local hit = clickMouse.Hit
    clickMouse.TargetFilter = prev

    if typeof(hit) ~= "CFrame" then return nil, "No mouse position is available." end
    local pos = hit.Position
    local off = hum.HipHeight > 0 and (hum.HipHeight + 1) or 4
    return { ch = ch, hum = hum, root = root, dest = pos + Vector3.new(0, off, 0), surface = pos }
end

local function clickError(msg)
    local now = os.clock()
    if now - clickLastErr < 1 then return end
    clickLastErr = now
    Notify("Click TP", msg)
end

function PH.ClickTPRun()
    local now = os.clock()
    if now - clickLast < 0.1 then return end

    local t, err = clickTarget()
    if not t then clickError(err) return end
    local why = moveBlocked(t.ch, t.hum, t.root, flyOn())
    if why then clickError("Teleport suspended: " .. why .. ".") return end

    clickLast = now
    local ok = pcall(function()
        local rot = t.root.CFrame - t.root.Position
        t.root.CFrame = CFrame.new(t.dest) * rot
        t.root.AssemblyLinearVelocity = Vector3.zero
        t.root.AssemblyAngularVelocity = Vector3.zero
    end)
    if not ok then clickError("Teleport failed because the character changed.") end
end

local function modifierHeld()
    if UserInputService:GetFocusedTextBox() then return false end
    return UserInputService:IsKeyDown(Enum.KeyCode.LeftControl)
        or UserInputService:IsKeyDown(Enum.KeyCode.RightControl)
end

local function EnsureMarker()
    if marker and marker.Parent then return marker end
    marker = Instance.new("Part")
    marker.Name = PH.ObfName.ClickTPMarker
    marker.Shape = Enum.PartType.Ball
    marker.Size = Vector3.new(1.25, 1.25, 1.25)
    marker.Material = Enum.Material.Neon
    marker.Color = Color3.fromRGB(86, 156, 255)
    marker.Anchored = true
    marker.CanCollide = false
    marker.CanQuery = false
    marker.CanTouch = false
    marker.CastShadow = false
    marker.Transparency = 0.2
    marker.Parent = workspace
    CollectionService:AddTag(marker, PH.SHARED_TAG)
    return marker
end

local function ShowMarker(surface)
    local m = EnsureMarker()
    m.Position = surface
    if not markerShown then
        marker.Transparency = 0.2
        markerShown = true
    end
end

local function HideMarker()
    if not markerShown then return end
    markerShown = false
    if marker and marker.Parent then
        marker.Transparency = 1
    end
end

Track(RunService.RenderStepped:Connect(function()
    if not (Config.Movement.ClickTP and modifierHeld()) then
        HideMarker()
        return
    end
    local now = os.clock()
    if now - clickLastPrev < 0.05 then return end
    clickLastPrev = now
    local t = clickTarget()
    if t then ShowMarker(t.surface) else HideMarker() end
end))

PH.ClickTPMarkerCleanup = function()
    if marker then pcall(function() marker:Destroy() end) end
    marker = nil
    markerShown = false
end

(function()

local FALLING = Enum.HumanoidStateType.FallingDown
local ROLL = CFrame.Angles(0, 0, math.pi)
local heading = Vector3.new(0, 0, -1)
local ctrlHum, origAutoRotate
local fallHum, origFalling
local tiltedRoot

local function restoreTroll()
    if fallHum then
        local h = fallHum
        fallHum = nil
        if h.Parent then
            pcall(function() h:SetStateEnabled(FALLING, origFalling ~= false) end)
        end
    end
    if tiltedRoot then
        local r = tiltedRoot
        tiltedRoot = nil

        if r.Parent and not r.Anchored and r.CFrame.UpVector.Y < 0 then
            local look = r.CFrame.LookVector
            local flat = Vector3.new(look.X, 0, look.Z)
            if flat.Magnitude < 0.01 then flat = heading end
            pcall(function() r.CFrame = CFrame.lookAt(r.Position, r.Position + flat) end)
        end
    end
    if ctrlHum then
        local h = ctrlHum
        ctrlHum = nil
        if h.Parent then
            pcall(function() h.AutoRotate = origAutoRotate ~= false end)
        end
    end
end

local BAD_STATES = {
    [Enum.HumanoidStateType.Dead] = true,
    [Enum.HumanoidStateType.GettingUp] = true,
}

local netAt, netOwned = 0, true
local function ownsRoot(root)
    if type(isnetworkowner) ~= "function" then return true end
    local now = os.clock()
    if now - netAt >= 0.1 then
        netAt = now
        local ok, res = pcall(isnetworkowner, root)
        netOwned = not (ok and res == false)
    end
    return netOwned
end

local function trollBlocked(char, hum, root)
    if not (hum and root) or hum.Health <= 0 or hum.Sit or hum.SeatPart then return true end
    if root.Anchored then return true end
    if BAD_STATES[hum:GetState()] then return true end

    if Config.Movement.Fly_Enabled then return true end

    return false
end

local function trollBackOn()
    return Config.Movement.TrollBackwalk == true
end

local function trollUpOn()
    return Config.Movement.TrollUpsideDown == true
end

local function trollStep()
    if not PH.Running or not (trollBackOn() or trollUpOn()) then
        restoreTroll()
        return
    end
    local char = LocalPlayer.Character
    local hum = char and char:FindFirstChildOfClass("Humanoid")
    local root = char and char:FindFirstChild("HumanoidRootPart")
    if trollBlocked(char, hum, root) then
        restoreTroll()
        return
    end

    local move = hum.MoveDirection
    local dir = Vector3.new(move.X, 0, move.Z)
    if dir.Magnitude < 0.01 then

        if not trollUpOn() then restoreTroll() return end
        local look = root.CFrame.LookVector
        dir = Vector3.new(look.X, 0, look.Z)
        if dir.Magnitude < 0.01 then dir = heading end
    elseif trollBackOn() then
        dir = -dir
    end
    heading = dir.Unit
    if ctrlHum ~= hum then
        restoreTroll()
        ctrlHum, origAutoRotate = hum, hum.AutoRotate
    end
    if hum.AutoRotate then hum.AutoRotate = false end
    if trollUpOn() and fallHum ~= hum then
        fallHum = hum
        origFalling = hum:GetStateEnabled(FALLING)
        hum:SetStateEnabled(FALLING, false)
        if hum:GetState() == FALLING then hum:ChangeState(Enum.HumanoidStateType.Running) end
    end
    local pos = root.Position
    local upright = CFrame.lookAt(pos, pos + heading)
    root.CFrame = trollUpOn() and (upright * ROLL) or upright
    tiltedRoot = trollUpOn() and root or nil
end

Track(RunService.PreSimulation:Connect(function()
    if not (trollBackOn() or trollUpOn()) then return end
    PH.Debug.Try("TrollStep", trollStep)
end))

Track(LocalPlayer.CharacterRemoving:Connect(function()
    restoreTroll()
end))

function PH.TrollSet(which, on)
    on = on == true
    if which == "back" then
        Config.Movement.TrollBackwalk = on
    elseif which == "upside" then
        Config.Movement.TrollUpsideDown = on
    end
    if not (trollBackOn() or trollUpOn()) then
        pcall(restoreTroll)
    end
end

PH.TrollRestore = restoreTroll
end)()

;(function()

local function InvSetTransparency(inst, value)
inst.Transparency = value
end
local INVIS_ANIM = "rbxassetid://215384594"
local INVIS_WARN_YELLOW = Color3.fromRGB(255, 255, 0)

local LIE_HEIGHT = 0.8

local SINK_MARGIN = 0.15

local POSED_PARTS = {
    LeftUpperArm = true, RightUpperArm = true,
    LeftLowerArm = true, RightLowerArm = true,
    LeftHand = true, RightHand = true,
}

local invEnabled = false
local invTrack = nil
local invAnim = nil
local invConn = nil
local invWarnLabel = nil
local invResetAcc = 0
local invCharAddedConn = nil
local invCharRemovingConn = nil

local invCamAnchor = nil
local invEyeOffset = nil

local function InvCharacters()
    local ch = LocalPlayer.Character
    local hum = ch and ch:FindFirstChildOfClass("Humanoid")
    local root = ch and ch:FindFirstChild("HumanoidRootPart")
    return ch, hum, root
end

local function InvIsR6(hum)
    return hum and hum.RigType == Enum.HumanoidRigType.R6
end

local function InvGrounded(hum)
    return hum and hum:IsDescendantOf(workspace) and hum.FloorMaterial ~= Enum.Material.Air
end

local function InvEnsureWarn()
    if invWarnLabel and invWarnLabel.Parent then return invWarnLabel end
    local gui = Instance.new("ScreenGui")
    gui.Name = PH.ObfName.InvisWarn
    gui.ResetOnSpawn = false
    gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
    pcall(function() gui.Parent = (gethui and gethui()) or CoreGui end)

    local label = Instance.new("TextLabel", gui)
    label.Text = "You are visible"
    label.Visible = false
    label.Size = UDim2.new(0, 200, 0, 30)
    label.Position = UDim2.new(0.5, -100, 0.85, 0)
    label.BackgroundTransparency = 1
    label.Font = Enum.Font.GothamSemibold
    label.TextSize = 22
    label.TextColor3 = INVIS_WARN_YELLOW
    label.TextStrokeTransparency = 0.5
    label.ZIndex = 10
    invWarnLabel = label
    return label
end

local function InvLoadTrack(hum)
    if invTrack then
        pcall(function() invTrack:Stop() end)
        invTrack = nil
    end
    if not hum then return end
    invAnim = invAnim or Instance.new("Animation")
    invAnim.AnimationId = INVIS_ANIM

    local animator = hum:FindFirstChildOfClass("Animator")
    local ok, track = pcall(function()
        if animator then
            return animator:LoadAnimation(invAnim)
        end
        return hum:LoadAnimation(invAnim)
    end)
    if ok and track then
        invTrack = track
        pcall(function() track.Priority = Enum.AnimationPriority.Action4 end)
    end
end

local invCache = { char = nil, dirty = true, parts = {}, joints = {}, armJoints = {} }
local invCacheConns = {}

local function InvBindCache(ch)
    for _, c in ipairs(invCacheConns) do pcall(function() c:Disconnect() end) end
    invCacheConns = {}
    invCache.dirty = true
    if ch then
        invCacheConns[#invCacheConns + 1] = Track(ch.DescendantAdded:Connect(function()
            invCache.dirty = true
        end))
        invCacheConns[#invCacheConns + 1] = Track(ch.DescendantRemoving:Connect(function()
            invCache.dirty = true
        end))
    end
end

local function InvGetCache(ch)
    if invCache.char ~= ch then
        invCache.char = ch
        InvBindCache(ch)
    end
    if not invCache.dirty then return invCache end
    invCache.dirty = false
    local parts, joints, armJoints = {}, {}, {}
    for _, v in ipairs(ch:GetDescendants()) do
        if v:IsA("BasePart") then
            parts[#parts + 1] = v
        elseif v:IsA("AnimationConstraint") or v:IsA("Motor6D") then
            joints[#joints + 1] = v
            local n = v.Name
            if string.find(n, "Shoulder") or string.find(n, "Elbow")
                or string.find(n, "Wrist") or string.find(n, "Collar") then
                armJoints[#armJoints + 1] = v
            end
        elseif v:IsA("Weld") then
            local n = v.Name
            if string.find(n, "Shoulder") or string.find(n, "Elbow")
                or string.find(n, "Wrist") or string.find(n, "Collar") then
                armJoints[#armJoints + 1] = v
            end
        end
    end
    invCache.parts, invCache.joints, invCache.armJoints = parts, joints, armJoints
    return invCache
end

local function InvArmJoints(ch)
    return InvGetCache(ch).armJoints
end

local function InvClearStaleTransparency(ch)

    if not ch then return end
    for _, v in ipairs(InvGetCache(ch).parts) do
        if v.Parent and v.Transparency == 0.5 then
            pcall(InvSetTransparency, v, 0)
        end
    end
end

local function InvRestoreJoints(ch)
    if not ch then return end
    for _, j in ipairs(InvArmJoints(ch)) do
        pcall(function() j.Enabled = true end)
    end
end

local function InvClearCamAnchor()
    local anchor = invCamAnchor
    invCamAnchor = nil
    invEyeOffset = nil
    if anchor then pcall(function() anchor:Destroy() end) end
end

local function InvSetCamAnchor(hum, root)
    if not (hum and root and root.Parent) then return nil end
    if not invEyeOffset then
        local head = hum.Parent and hum.Parent:FindFirstChild("Head")
        invEyeOffset = (head and (head.Position.Y - root.Position.Y)) or 1.5
    end
    if invCamAnchor and invCamAnchor.Parent then return invCamAnchor end
    local anchor = Instance.new("Part")
    anchor.Name = PH.ObfName.InvisCamAnchor
    anchor.Size = Vector3.new(0.2, 0.2, 0.2)
    anchor.Transparency = 1
    anchor.CanCollide = false
    anchor.CanQuery = false
    anchor.CanTouch = false
    anchor.Massless = true
    anchor.Anchored = true
    anchor.Locked = true
    anchor.CFrame = CFrame.new(root.Position + Vector3.new(0, invEyeOffset, 0),
        root.Position + Vector3.new(hum.MoveDirection.X, invEyeOffset, hum.MoveDirection.Z))
    pcall(function() anchor.Parent = workspace end)
    invCamAnchor = anchor
    pcall(function() workspace.CurrentCamera.CameraSubject = anchor end)
    return anchor
end

local function InvSetEnabled(on)
    on = on == true
    if on == invEnabled then return end

    if not on then
        invEnabled = false
        if invTrack then pcall(function() invTrack:Stop() end) end
        if invWarnLabel then invWarnLabel.Visible = false end
        local ch, hum = InvCharacters()
        InvClearCamAnchor()
        if hum then
            pcall(function() workspace.CurrentCamera.CameraSubject = hum end)
            pcall(function() hum.CameraOffset = Vector3.zero end)
        end
        InvRestoreJoints(ch)
        InvClearStaleTransparency(ch)
        if UpdateStatusList then UpdateStatusList() end
        return
    end

    local ch, hum, root = InvCharacters()
    if not (ch and hum and root) then
        Notify("Invisibility", "Character is not ready.")
        return
    end

    invEnabled = true
    if InvIsR6(hum) then

        if not InvSetCamAnchor(hum, root) then
            pcall(function() workspace.CurrentCamera.CameraSubject = root end)
        end
        InvLoadTrack(hum)
    end
    InvEnsureWarn()
    if UpdateStatusList then UpdateStatusList() end
end

local function InvStepR6(ch, hum, root)
    local oldCFrame = root.CFrame
    local oldCamOffset = hum.CameraOffset
    local _, y = workspace.CurrentCamera.CFrame:ToOrientation()
    local tilted = CFrame.new(root.CFrame.Position) * CFrame.fromOrientation(0, y, 0)
    root.CFrame = tilted * CFrame.Angles(math.rad(90), 0, 0)
    hum.CameraOffset = Vector3.new(0, 1.44, 0)

    if invTrack then
        local okPlay = pcall(function()
            if not invTrack.IsPlaying then invTrack:Play() end
            invTrack:AdjustSpeed(0)
            invTrack.TimePosition = 0.3
        end)
        if not okPlay then InvLoadTrack(hum) end
    elseif hum and hum.Health > 0 then
        InvLoadTrack(hum)
    end

    RunService.RenderStepped:Wait()

    if hum and hum:IsDescendantOf(workspace) then
        hum.CameraOffset = oldCamOffset
    end
    if root and root:IsDescendantOf(workspace) then
        root.CFrame = oldCFrame
    end
    if invTrack then
        pcall(function() invTrack:Stop() end)
    end
    if root and root:IsDescendantOf(workspace) then
        local look = workspace.CurrentCamera.CFrame.LookVector
        local flat = Vector3.new(look.X, 0, look.Z)
        if flat.Magnitude > 0.1 then
            root.CFrame = CFrame.new(root.Position, root.Position + flat.Unit)
        end
    end
    for _, v in ipairs(InvGetCache(ch).parts) do
        if v.Parent and v.Transparency ~= 1 then
            pcall(InvSetTransparency, v, 0.5)
        end
    end
end

local function InvHangPart(ch, partName, torsoCF, sideX, dropY)
    local p = ch:FindFirstChild(partName)
    if not p then return end
    local pos = torsoCF.Position
        + torsoCF.RightVector * sideX
        + torsoCF.UpVector * dropY
    pcall(function()
        p.CFrame = CFrame.new(pos) * (torsoCF - torsoCF.Position)
    end)
end

local function InvPoseArms(ch, joints)
    local ut = ch:FindFirstChild("UpperTorso") or ch:FindFirstChild("Torso")
    if not ut then return end

    for _, j in ipairs(joints) do
        pcall(function() j.Enabled = false end)
    end

    local torsoCF = ut.CFrame
    local side = ut.Size.X * 0.5 + 0.45 + 0.02
    local shoulderY = ut.Size.Y * 0.5 - 0.15
    local upperH, lowerH = 1.43, 1.18

    InvHangPart(ch, "LeftUpperArm", torsoCF, -side, shoulderY - upperH * 0.5)
    InvHangPart(ch, "RightUpperArm", torsoCF, side, shoulderY - upperH * 0.5)
    InvHangPart(ch, "LeftLowerArm", torsoCF, -side, shoulderY - upperH - lowerH * 0.5)
    InvHangPart(ch, "RightLowerArm", torsoCF, side, shoulderY - upperH - lowerH * 0.5)
    InvHangPart(ch, "LeftHand", torsoCF, -side, shoulderY - upperH - lowerH - 0.5)
    InvHangPart(ch, "RightHand", torsoCF, side, shoulderY - upperH - lowerH - 0.5)
end

local function InvStepR15(ch, hum, root)
    local cache = InvGetCache(ch)
    local joints = cache.armJoints

    local saved = {}
    for _, v in ipairs(cache.parts) do
        saved[v] = { cf = v.CFrame }
    end
    for _, v in ipairs(cache.joints) do
        saved[v] = { en = v.Enabled }
    end
    local rootCF = root.CFrame
    local camOffset = hum.CameraOffset

    local okApply = pcall(function()
        local _, yaw = workspace.CurrentCamera.CFrame:ToOrientation()

        local params = RaycastParams.new()
        params.FilterType = Enum.RaycastFilterType.Exclude
        params.FilterDescendantsInstances = { ch }
        local hit = workspace:Raycast(root.Position, Vector3.new(0, -60, 0), params)
        local pos = root.Position
        if hit then
            pos = Vector3.new(pos.X, hit.Position.Y + LIE_HEIGHT, pos.Z)
        end

        root.CFrame = CFrame.new(pos)
            * CFrame.fromOrientation(0, yaw, 0)
            * CFrame.Angles(math.rad(-90), 0, 0)
        hum.CameraOffset = Vector3.new(0, 1.44, 0)

        if hit then
            local top = -math.huge
            for _, v in ipairs(cache.parts) do
                if v ~= root and not POSED_PARTS[v.Name] then
                    local cf, sz = v.CFrame, v.Size
                    local half = 0.5 * (math.abs(cf.RightVector.Y) * sz.X
                        + math.abs(cf.UpVector.Y) * sz.Y
                        + math.abs(cf.LookVector.Y) * sz.Z)
                    top = math.max(top, cf.Position.Y + half)
                end
            end
            if top > -math.huge then
                local drop = (hit.Position.Y - SINK_MARGIN) - top
                root.CFrame = root.CFrame + Vector3.new(0, drop, 0)
            end
        end

        InvPoseArms(ch, joints)
    end)

    RunService.RenderStepped:Wait()

    if hum and hum.Parent then
        pcall(function() hum.CameraOffset = camOffset end)
    end
    if root and root.Parent then
        pcall(function() root.CFrame = rootCF end)
    end
    for inst, data in pairs(saved) do
        if inst and inst.Parent then
            if data.cf then
                pcall(function() inst.CFrame = data.cf end)
            elseif data.en ~= nil then
                pcall(function() inst.Enabled = data.en end)
            end
        end
    end
    for _, v in ipairs(cache.parts) do
        if v.Parent and v.Transparency ~= 1 then
            pcall(InvSetTransparency, v, 0.5)
        end
    end
    if root and root.Parent then
        local look = workspace.CurrentCamera.CFrame.LookVector
        local flat = Vector3.new(look.X, 0, look.Z)
        if flat.Magnitude > 0.1 then
            pcall(function()
                root.CFrame = CFrame.new(root.Position, root.Position + flat.Unit)
            end)
        end
    end

    if not okApply then
        error("R15 invisibility step failed", 0)
    end
end

local function InvStep()
    local ch, hum, root = InvCharacters()
    if not invEnabled or not (ch and hum and root)
        or not hum:IsDescendantOf(workspace) or hum.Health <= 0 then
        if invWarnLabel then invWarnLabel.Visible = false end
        return
    end

    local warn = InvEnsureWarn()
    warn.Visible = not InvGrounded(hum)

    if InvIsR6(hum) then
        InvStepR6(ch, hum, root)

        if invCamAnchor and invCamAnchor.Parent then
            invCamAnchor.CFrame = CFrame.new(root.Position + Vector3.new(0, invEyeOffset or 1.5, 0))
        elseif not InvSetCamAnchor(hum, root) then
            pcall(function() workspace.CurrentCamera.CameraSubject = root end)
        end
    else
        InvClearCamAnchor()
        InvStepR15(ch, hum, root)
    end
end

local function InvIdleStep(dt)
    if invEnabled then
        PH.Debug.Try("Invisibility", InvStep)
        return
    end
    if invWarnLabel and invWarnLabel.Visible then invWarnLabel.Visible = false end
    invResetAcc = invResetAcc + (dt or 0)
    if invResetAcc >= 0.25 then
        invResetAcc = 0
        InvClearStaleTransparency(LocalPlayer.Character)
    end
end

function PH.InvisSet(on)
    InvSetEnabled(on)
    Config.Movement.Invisible = invEnabled
end

function PH.InvisIsOn()
    return invEnabled
end

invCharAddedConn = Track(LocalPlayer.CharacterAdded:Connect(function()
    if invTrack then
        pcall(function() invTrack:Stop() end)
        invTrack = nil
    end
    task.wait()
    local _, hum, root = InvCharacters()
    if not hum then
        task.wait(0.5)
        local _, hum2, root2 = InvCharacters()
        hum, root = hum2, root2
    end
    if not hum then
        if invEnabled then InvSetEnabled(false) end
        return
    end
    if invEnabled and InvIsR6(hum) then
        if root then pcall(function() workspace.CurrentCamera.CameraSubject = root end) end
        InvLoadTrack(hum)
    end
end))

invCharRemovingConn = Track(LocalPlayer.CharacterRemoving:Connect(function()
    if invTrack then
        pcall(function() invTrack:Stop() end)
        invTrack = nil
    end
    if invWarnLabel then invWarnLabel.Visible = false end
end))

invConn = Track(RunService.Heartbeat:Connect(InvIdleStep))

function PH.InvisShutdown()
    invEnabled = false
    Config.Movement.Invisible = false
    if invTrack then pcall(function() invTrack:Stop() end) end
    invTrack = nil
    local ch, hum = InvCharacters()

    InvClearCamAnchor()
    if hum then
        pcall(function() workspace.CurrentCamera.CameraSubject = hum end)
        pcall(function() hum.CameraOffset = Vector3.zero end)
    end
    InvRestoreJoints(ch)
    InvClearStaleTransparency(ch)
    if invWarnLabel then
        local gui = invWarnLabel.Parent
        pcall(function() invWarnLabel:Destroy() end)
        if gui then pcall(function() gui:Destroy() end) end
        invWarnLabel = nil
    end
end
end)()
;(function()

local PortUIS = cloneref(game:GetService("UserInputService"))
local PortCAS = cloneref(game:GetService("ContextActionService"))
local PortStarterGui = cloneref(game:GetService("StarterGui"))
local PortGuiService = cloneref(game:GetService("GuiService"))
local PortText = cloneref(game:GetService("TextService"))

local StarterGui = PortStarterGui
local GuiService = PortGuiService

local function Make(class, props, parent)
    local obj = Instance.new(class)
    for k, v in pairs(props) do obj[k] = v end
    if parent then obj.Parent = parent end
    return obj
end

local function CloseGui(gui)
    if gui then pcall(function() gui:Destroy() end) end
end

local function NewGui(name, order)
    local gui = Make("ScreenGui", {
        Name = name,
        ResetOnSpawn = false,
        DisplayOrder = order,
        ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
    })
    gui.Parent = (gethui and gethui()) or CoreGui
    return gui
end

local CHAT_HEIGHT_DEFAULT = 420

local ChatWindow = {
    Gui = nil, Window = nil, Scroll = nil, Search = nil, Empty = nil, Status = nil,
    Records = {}, Rows = {}, Hooks = {}, Query = "", Limit = 150,
    Dedup = {}, DedupOrder = {}, Hooked = false, Selected = {}, SelectedCount = 0, Sequence = 0,
    Guid = nil, Layout = nil, FitQueued = false, PreservedScrollY = 0,
    ExpectedScrollY = nil, KeepBottom = true, Count = 0, Sources = {},
    Diag = nil, DiagText = nil, CopyBadge = nil, Toast = nil, ToastToken = nil,
    NativeBefore = nil, InputBarBefore = nil,
    Latest = nil, CopyHint = nil,
    Compose = nil, SendButton = nil, OpenState = false,
    TranslateSelectedBtn = nil, TranslateIndicator = nil,

    PosX = 8, PosY = 0, Dragging = nil, DragConn = {},
    Height = CHAT_HEIGHT_DEFAULT, ResizeGrip = nil, ResizeMark = nil,
    ResizeDrag = nil, ResizeHovered = false, ResizeConn = {},
    ButtonConns = {},
    SettingsPanel = nil, TypePanel = nil, LastClearAt = nil,
}

local CHAT_THEME = {
    Background = Theme.MainBg,
    Panel = Theme.PanelBg,
    ElementBackground = Theme.Card,
    Text = Theme.TextTitle,
    Muted = Theme.TextMuted,
    Accent = Theme.AccentLit,
    Good = Theme.Success,
    Bad = Theme.Danger,
    Warn = Color3.fromRGB(255, 200, 0),
}

local CHAT_CONFIG = {
    FontSize = 14,
    Compact = true,
    EntryLimit = 150,
}

local function ChatRgb(color)
    return ("rgb(%d,%d,%d)"):format(
        math.floor(color.R * 255 + 0.5),
        math.floor(color.G * 255 + 0.5),
        math.floor(color.B * 255 + 0.5))
end

local function ChatEscape(value)
    return tostring(value or "")
        :gsub("&", "&amp;")
        :gsub("<", "&lt;")
        :gsub(">", "&gt;")
        :gsub('"', "&quot;")
end

local function ChatStripMarkup(value)
    local s = tostring(value or "")
    s = s:gsub("<br%s*/?%s*>", " ")
        :gsub("<[^>]+>", "")
        :gsub("&amp;", "&")
        :gsub("&lt;", "<")
        :gsub("&gt;", ">")
        :gsub("&quot;", '"')
        :gsub("&apos;", "'")
        :gsub("[ \t]+", " ")
        :gsub("^%s+", "")
        :gsub("%s+$", "")
    return s
end

local ChatAppendRow
local ChatScheduleFit

local function ChatPushRecord(record)
    ChatWindow.Sequence = ChatWindow.Sequence + 1
    record.sequence = ChatWindow.Sequence
    ChatWindow.Records[#ChatWindow.Records + 1] = record
    ChatWindow.Count = ChatWindow.Count + 1
    local evicted = false
    while #ChatWindow.Records > CHAT_CONFIG.EntryLimit do
        local removed = table.remove(ChatWindow.Records, 1)
        evicted = true
        if removed and ChatWindow.Selected[removed.sequence] then
            ChatWindow.Selected[removed.sequence] = nil
            ChatWindow.SelectedCount = math.max(0, ChatWindow.SelectedCount - 1)
        end
    end
    return evicted
end

local function ChatResolveUsername(value)
    local raw = ChatStripMarkup(value)
    pcall(function()
        local plr = game:GetService("Players"):FindFirstChild(raw)
        if not plr then
            for _, p in ipairs(game:GetService("Players"):GetPlayers()) do
                if p.Name == raw or p.DisplayName == raw then plr = p break end
            end
        end
        if plr then raw = plr.Name end
    end)
    return raw
end

local function ChatResolveName(value)
    local name = tostring(value or "")
    if name == "" then return "SYSTEM" end

    pcall(function()
        local plr = game:GetService("Players"):FindFirstChild(name)
        if not plr then
            for _, p in ipairs(game:GetService("Players"):GetPlayers()) do
                if p.Name == name then plr = p break end
            end
        end
        if plr and plr.DisplayName and plr.DisplayName ~= "" then
            name = plr.DisplayName
        end
    end)
    return name
end

local function ChatResolveUserId(name, username)
    local found = nil
    pcall(function()
        local plrs = game:GetService("Players")
        found = plrs:FindFirstChild(username or "")
        if not found then found = plrs:FindFirstChild(name or "") end
        if not found then
            for _, p in ipairs(plrs:GetPlayers()) do
                if p.Name == username or p.Name == name or p.DisplayName == name then
                    found = p
                    break
                end
            end
        end
    end)
    return found and tostring(found.UserId) or ""
end

local function ChatAuthorColor(record)
    local uid = record.userId
    if not uid or uid == "" then

        local who = record.username or record.name
        for _, list in ipairs({
            PH.AdminPlayers, PH.HackerPlayers, PH.DeletedFriends,
            PH.CustomFriends, PH.TempFriends, PH.FemalePlayers, PH.MalePlayers,
        }) do
            for key, info in pairs(list) do
                if type(info) == "table" and (
                    info.Name == who or info.DisplayName == who
                    or info.Name == record.name or info.DisplayName == record.name
                ) then
                    uid = tostring(key)
                    break
                end
            end
            if uid and uid ~= "" then break end
        end
    end
    if not uid or uid == "" then return nil end
    if PH.AdminPlayers[uid] then return Color3.fromRGB(255, 0, 0) end
    if PH.HackerPlayers[uid] then return Color3.fromRGB(255, 255, 0) end
    if PH.DeletedFriends[uid] then return Color3.fromRGB(255, 140, 0) end
    local plr = nil
    pcall(function()
        plr = game:GetService("Players"):GetPlayerByUserId(tonumber(uid))
    end)
    if PH.CustomFriends[uid] or PH.TempFriends[uid] or (plr and PH.FriendCache[plr]) then
        return Color3.fromRGB(0, 200, 100)
    end
    if PH.FemalePlayers[uid] then return Color3.fromRGB(255, 105, 180) end
    if PH.MalePlayers[uid] then return Color3.fromRGB(80, 170, 255) end
    return nil
end

local function ChatAdd(name, message, options)
    options = options or {}
    local username = ChatResolveUsername(name)
    name = ChatStripMarkup(ChatResolveName(name))
    message = ChatStripMarkup(message)
    if message == "" then return end

    local key = tostring(options.source or "?") .. "\0" .. tostring(name) .. "\0" .. message
    local now = os.clock()
    local last = ChatWindow.Dedup[key]
    if last and (now - last) < 2 then return end
    ChatWindow.Dedup[key] = now
    ChatWindow.DedupOrder[#ChatWindow.DedupOrder + 1] = key
    while #ChatWindow.DedupOrder > 300 do
        ChatWindow.Dedup[ChatWindow.DedupOrder[1]] = nil
        table.remove(ChatWindow.DedupOrder, 1)
    end

    local evicted = ChatPushRecord({
        name = tostring(name),
        username = tostring(username),
        userId = ChatResolveUserId(name, username),
        message = message,
        authorLabel = (username ~= "" and username ~= name)
            and (tostring(name) .. " (" .. tostring(username) .. ")")
            or tostring(name),
        color = options.color or nil,
        system = options.system == true,
        timestamp = os.date("%H:%M:%S"),
        source = options.source or "?",
    })

    if not ChatWindow.Scroll then return end
    if evicted or ChatWindow.Query ~= "" then
        ChatWindow.Rebuild()
    else
        ChatAppendRow(ChatWindow.Records[#ChatWindow.Records])
        if ChatWindow.Empty then ChatWindow.Empty.Visible = false end
        ChatScheduleFit()
    end
end

local function ChatStyleRow(row, record)
    local selected = ChatWindow.Selected[record.sequence] ~= nil
    row.BackgroundColor3 = selected and CHAT_THEME.Accent or CHAT_THEME.ElementBackground
    row.BackgroundTransparency = selected and 0.55 or (CHAT_CONFIG.Compact and 1 or 0.55)
end

local function ChatRichRecord(record, continued)
    local base
    if continued then
        base = ChatEscape(record.message)
    else
        local nameColor = (record.system and record.color)
            or ChatAuthorColor(record) or Color3.fromRGB(255, 255, 255)
        local separator = CHAT_CONFIG.Compact and "  " or "\n"
        local label = record.authorLabel or record.name
        if record.username ~= "" and record.username ~= record.name then
            label = ('<b>%s</b> <font size="10">(%s)</font>'):format(
                ChatEscape(record.name), ChatEscape(record.username))
        else
            label = '<b>' .. ChatEscape(record.name) .. '</b>'
        end
        base = ('<font color="%s">%s</font>  <font size="11" color="%s">%s</font>%s%s'):format(
            ChatRgb(nameColor), label, ChatRgb(CHAT_THEME.Muted),
            record.timestamp, separator, ChatEscape(record.message))
    end
    if record.translation then
        base = base .. '\n<font color="rgb(150,220,255)">' .. ChatEscape(record.translation) .. '</font>'
    end
    return base
end

local function ChatCanGroup(previous, record)
    return previous ~= nil and not previous.system and not record.system
        and previous.name == record.name and previous.sequence + 1 == record.sequence
end

local function ChatMatchesQuery(record)
    local query = ChatWindow.Query
    if query == "" then return true end
    if record.name and record.name:lower():find(query, 1, true) then return true end
    if record.username and record.username:lower():find(query, 1, true) then return true end
    if record.message:lower():find(query, 1, true) then return true end
    return false
end

local function ChatMeasuredHeight(record, continued)
    local vertical = CHAT_CONFIG.Compact and 4 or 12
    local minimum = CHAT_CONFIG.FontSize + vertical
    local width = math.max(50, (ChatWindow.Scroll and ChatWindow.Scroll.AbsoluteSize.X or 300) - 24)
    local height = minimum
    pcall(function()
        local text = continued and record.message
            or record.authorLabel .. "  " .. record.timestamp
                .. (CHAT_CONFIG.Compact and "  " or "\n") .. record.message
        local bounds = PortText:GetTextSize(text, CHAT_CONFIG.FontSize,
            Enum.Font.GothamMedium, Vector2.new(width, 100000))
        if bounds then height = math.max(minimum, bounds.Y + vertical) end
    end)
    return height, vertical
end

local function ChatFitScroll()
    local scroll = ChatWindow.Scroll
    if not scroll or not scroll.Parent then return end
    local content = ChatWindow.Layout.AbsoluteContentSize.Y
    local bottom = math.max(0, content - scroll.AbsoluteWindowSize.Y)
    local target = (ChatWindow.KeepBottom and bottom)
        or math.clamp(ChatWindow.PreservedScrollY, 0, bottom)
    ChatWindow.ExpectedScrollY = target
    scroll.CanvasSize = UDim2.new(0, 0, 0, content)
    if scroll.CanvasPosition.Y ~= target then
        scroll.CanvasPosition = Vector2.new(0, target)
    end
    ChatWindow.PreservedScrollY = target
    if ChatWindow.Status then
        ChatWindow.Status.Text = ("%d retained%s"):format(#ChatWindow.Records,
            ChatWindow.Query ~= "" and (" · filter: " .. ChatWindow.Query)
                or (ChatWindow.KeepBottom and " · live" or " · reading"))
    end
end

ChatScheduleFit = function()
    if ChatWindow.FitQueued then return end
    ChatWindow.FitQueued = true
    task.defer(function()
        ChatWindow.FitQueued = false
        ChatFitScroll()
    end)
end

ChatAppendRow = function(record)
    if not ChatWindow.Scroll or not ChatMatchesQuery(record) then return end
    local previous = ChatWindow.Rows[#ChatWindow.Rows]
        and ChatWindow.Rows[#ChatWindow.Rows].record or nil
    local continued = ChatCanGroup(previous, record)
    local height, vertical = ChatMeasuredHeight(record, continued)

    local row = Make("TextButton", {
        Size = UDim2.new(1, -6, 0, height),
        BackgroundColor3 = CHAT_THEME.ElementBackground,
        BackgroundTransparency = CHAT_CONFIG.Compact and 1 or 0.55,
        BorderSizePixel = 0,
        AutoButtonColor = false,
        RichText = true,
        Text = ChatRichRecord(record, continued),
        TextColor3 = CHAT_THEME.Text,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        TextWrapped = true,
        Font = Enum.Font.Gotham,
        TextSize = CHAT_CONFIG.FontSize,
        LayoutOrder = record.sequence,
    }, ChatWindow.Scroll)
    local pad = Instance.new("UIPadding", row)
    pad.PaddingLeft = UDim.new(0, 8)
    pad.PaddingRight = UDim.new(0, 8)
    pad.PaddingTop = UDim.new(0, vertical / 2)
    pad.PaddingBottom = UDim.new(0, vertical / 2)
    Instance.new("UICorner", row).CornerRadius = UDim.new(0, 7)

    row:GetPropertyChangedSignal("TextBounds"):Connect(function()
        if not row.Parent then return end
        local actual = row.TextBounds.Y
        if actual <= 0 then return end
        local wanted = math.max(CHAT_CONFIG.FontSize + vertical, math.ceil(actual) + vertical)
        if row.Size.Y.Offset ~= wanted then
            row.Size = UDim2.new(1, -6, 0, wanted)
            ChatScheduleFit()
        end
    end)

    ChatStyleRow(row, record)
    row.Activated:Connect(function()
        if ChatWindow.Selected[record.sequence] then
            ChatWindow.Selected[record.sequence] = nil
            ChatWindow.SelectedCount = math.max(0, ChatWindow.SelectedCount - 1)
        else
            ChatWindow.Selected[record.sequence] = record
            ChatWindow.SelectedCount = ChatWindow.SelectedCount + 1
        end
        ChatStyleRow(row, record)
        if ChatWindow.CopyBadge then
            ChatWindow.CopyBadge.Text = tostring(ChatWindow.SelectedCount)
            ChatWindow.CopyBadge.Visible = ChatWindow.SelectedCount > 0
        end
    end)
    ChatWindow.Rows[#ChatWindow.Rows + 1] = { row = row, record = record }
end

local ChatSelectedText

local function ChatSendMessage(text)
    text = tostring(text or "")
    if text == "" then return false end
    local tcs
    local ok = pcall(function() tcs = game:GetService("TextChatService") end)
    if not ok or not tcs then return false, "Chat service unavailable." end

    local channel
    pcall(function()
        channel = tcs:FindFirstChild("RBXGeneral")
            or (tcs.TextChannels and tcs.TextChannels:FindFirstChild("RBXGeneral"))
    end)
    if not channel then
        pcall(function()
            for _, c in ipairs(tcs:GetChildren()) do
                if c:IsA("TextChannel") then channel = c break end
            end
            if not channel and tcs.TextChannels then
                for _, c in ipairs(tcs.TextChannels:GetChildren()) do
                    if c:IsA("TextChannel") then channel = c break end
                end
            end
        end)
    end
    if not channel then return false, "No chat channel available." end

    local sent, err = pcall(function() channel:SendAsync(text) end)
    if not sent then
        local reason = tostring(err or "")
        if reason:find("not allowed", 1, true) or reason:find("permission", 1, true) then
            return false, "This game blocks scripted messages."
        end
        return false, "Send failed."
    end
    return true
end

local ChatNotify
local ChatCopy
local CHAT_TRANSLATE = {
    BaseUrl = "http://100.107.210.70:20200/v1",
    ApiKey = "rk-wC72SbSrpLi_bVloBty17jM0Z14SgKRr",
    Model = "Krouter",
    MaxChars = 800,
    DisableThinking = true,
}

local function ChatCut(s, n)
    s = tostring(s or "")
    if #s <= n then return s end
    local i = n
    while i > 0 do
        local b = s:byte(i + 1)
        if b and b >= 128 and b < 192 then i = i - 1 else break end
    end
    return s:sub(1, i)
end

local function ChatApiCall(systemPrompt, userContent)
    local requester = request or http_request or (syn and syn.request)
    if not requester then return nil, "no request()" end
    local ok, res = pcall(function()
        return requester({
            Url = CHAT_TRANSLATE.BaseUrl .. "/chat/completions",
            Method = "POST",
            Headers = {
                ["Content-Type"] = "application/json",
                ["Authorization"] = "Bearer " .. CHAT_TRANSLATE.ApiKey,
            },
            Body = HttpService:JSONEncode({
                model = CHAT_TRANSLATE.Model,
                stream = false,
                temperature = 0,
                chat_template_kwargs = CHAT_TRANSLATE.DisableThinking
                    and { enable_thinking = false } or nil,
                messages = {
                    { role = "system", content = systemPrompt },
                    { role = "user", content = userContent },
                },
            }),
        })
    end)
    if not ok then return nil, "request failed: " .. tostring(res):sub(1, 80) end
    if type(res) ~= "table" then
        local msg = tostring(res)
        if msg:lower():find("timed out", 1, true) then return nil, "timed out" end
        return nil, "request failed: " .. msg:sub(1, 80)
    end
    if res.StatusCode ~= 200 then
        if res.StatusCode == 401 or res.StatusCode == 403 then return nil, "bad API key" end
        if res.StatusCode == 429 then return nil, "rate limited" end
        if res.StatusCode and res.StatusCode >= 500 then return nil, "AI server error" end
        return nil, "HTTP " .. tostring(res.StatusCode)
    end
    local decoded
    local ok2 = pcall(function() decoded = HttpService:JSONDecode(res.Body) end)
    local out = ok2 and decoded and decoded.choices and decoded.choices[1]
        and decoded.choices[1].message and decoded.choices[1].message.content
    if type(out) ~= "string" or out == "" then return nil, "bad reply" end
    return out:gsub("^%s+", ""):gsub("%s+$", "")
end

local function ChatInPrompt(lang)
    return ("You translate Roblox chat messages into %s. Messages are short and informal and may contain "
        .. "slang, abbreviations, emoji and mixed languages. Keep the tone and emoji. If the message is "
        .. "already in %s, return it unchanged. Reply with the translation only, no notes or quotes."):format(lang, lang)
end

local function ChatOutPrompt(lang, context)
    local ctx = (context and context ~= "") and context
        or "a casual, friendly chat between peers"
    return ("Translate the user's message into %s, the way a native speaker would type it in a Roblox game: "
        .. "everyday phrasing and natural slang, not word-for-word. Keep tone and emoji. Context: %s. "
        .. "Reply with the translation only, no notes or quotes."):format(lang, ctx)
end

local ChatTranslateCache = {}

local function ChatTranslateOne(text, lang, context, outgoing)
    lang = tostring(lang or "")
    if lang == "" then return nil, "no language set" end
    text = ChatCut(text, CHAT_TRANSLATE.MaxChars)
    local key = (outgoing and "out" or "in") .. "\0" .. lang .. "\0" .. tostring(context or "") .. "\0" .. text
    if ChatTranslateCache[key] then return ChatTranslateCache[key] end
    local system = outgoing and ChatOutPrompt(lang, context) or ChatInPrompt(lang)
    local out, err = ChatApiCall(system, text)
    if out then ChatTranslateCache[key] = out end
    return out, err
end

local ChatTranslateBusy = false

local function ChatSetTranslateIndicator(on, text)
    ChatTranslateBusy = on == true
    local btn = ChatWindow.TranslateSelectedBtn
    if btn then
        local glyph = btn:FindFirstChild("GlyphText")
        if glyph then glyph.Text = on and "…" or "A" end
    end
    if ChatWindow.TranslateIndicator then
        ChatWindow.TranslateIndicator.Visible = on == true
        if on and text then ChatWindow.TranslateIndicator.Text = text end
    end
end

local function ChatTranslateSelected()
    if ChatTranslateBusy then return end
    local entries = {}
    for _, record in ipairs(ChatWindow.Records) do
        if ChatWindow.Selected[record.sequence] then
            entries[#entries + 1] = {
                sequence = record.sequence,
                name = record.authorLabel or record.name,
                text = ChatCut(record.message, CHAT_TRANSLATE.MaxChars),
            }
        end
    end
    if #entries == 0 then ChatNotify("Click messages to select them first."); return end
    local lang = tostring(Config.Chat.TranslateLang or "English")
    if lang == "" then ChatNotify("Set a language in Settings first."); return end

    local lines = {}
    for i, e in ipairs(entries) do
        lines[i] = e.name .. ": " .. e.text
    end
    local system = ("Below are %d Roblox chat messages, one per line as Name: message. Translate every message "
        .. "into %s. Reply with exactly %d lines in the same order, each as Name: translation, keeping every "
        .. "name exactly as written. Do not merge, skip or add lines. No notes."):format(#entries, lang, #entries)
    ChatSetTranslateIndicator(true, "Translating " .. #entries .. " messages…")
    local batchAt = os.clock()
    task.spawn(function()
        local out, err = ChatApiCall(system, table.concat(lines, "\n"))
        ChatSetTranslateIndicator(false)

        if ChatWindow.LastClearAt and batchAt < ChatWindow.LastClearAt then return end
        if not out then ChatNotify("translate failed: " .. tostring(err)); return end

        local replies, count = {}, 0
        for line in (out .. "\n"):gmatch("([^\r\n]*)[\r\n]+") do
            if line:match("%S") then count = count + 1; replies[count] = line end
        end
        if count ~= #entries then
            ChatNotify("reply had " .. count .. " lines, expected " .. #entries)
            return
        end
        for i, e in ipairs(entries) do
            for _, record in ipairs(ChatWindow.Records) do
                if record.sequence == e.sequence then
                    record.translation = replies[i]
                    break
                end
            end
        end

        table.clear(ChatWindow.Selected)
        ChatWindow.SelectedCount = 0
        ChatWindow.Rebuild()
        ChatNotify("Translated " .. #entries .. " messages.")
    end)
end

local function ChatField(parent, name, placeholder, value, y, height)
    local box = Make("TextBox", {
        Name = name,
        PlaceholderText = placeholder,
        Text = tostring(value or ""),
        ClearTextOnFocus = false,
        MultiLine = false,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(8, y),
        Size = UDim2.new(1, -16, 0, height),
        Font = Enum.Font.Gotham,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
        BackgroundColor3 = CHAT_THEME.ElementBackground,
        TextColor3 = CHAT_THEME.Text,
        PlaceholderColor3 = CHAT_THEME.Muted,
        ZIndex = 4,
    }, parent)
    Instance.new("UICorner", box).CornerRadius = UDim.new(0, 6)
    local pad = Instance.new("UIPadding", box)
    pad.PaddingLeft = UDim.new(0, 8)
    pad.PaddingRight = UDim.new(0, 8)
    return box
end

local function ChatPanelFrame(name, width, height)

    local frame = Make("Frame", {
        Name = name,
        Size = UDim2.fromOffset(width, height),
        BackgroundColor3 = CHAT_THEME.Background,
        BackgroundTransparency = 0.1,
        BorderSizePixel = 0,
        Active = true,
        Visible = false,
        ZIndex = 6,
    }, ChatWindow.Gui or CoreGui)
    Instance.new("UICorner", frame).CornerRadius = UDim.new(0, 8)
    local stroke = Instance.new("UIStroke", frame)
    stroke.Color = Theme.Border
    stroke.Thickness = 1
    return frame
end

local function ChatPositionPanels()
    local window = ChatWindow.Window
    if not window then return end
    local wx = window.Position.X.Offset
    local wy = window.Position.Y.Offset
    local ww = window.Size.X.Offset
    local wh = window.Size.Y.Offset
    local x = wx + ww + 8

    local settings = ChatWindow.SettingsPanel
    local typePanel = ChatWindow.TypePanel
    local gap = 8

    if typePanel then

        typePanel.Position = UDim2.fromOffset(x, wy + wh - typePanel.Size.Y.Offset)
    end
    if settings then
        local dx = (typePanel and typePanel.Visible) and (typePanel.Size.X.Offset + gap) or 0
        settings.Position = UDim2.fromOffset(x + dx, wy + wh - settings.Size.Y.Offset)
    end
end

local function ChatOpenSettingsPanel()

    if not ChatWindow.Gui then return end
    if not ChatWindow.SettingsPanel then
        local f = ChatPanelFrame("ChatTranslateSettings", 250, 264)
        local close = Make("TextButton", {
            Name = "Close", Text = "Close",
            Position = UDim2.fromOffset(8, 230), Size = UDim2.fromOffset(100, 26),
            BackgroundColor3 = Theme.Card, TextColor3 = CHAT_THEME.Text,
            Font = Enum.Font.GothamMedium, TextSize = 12, BorderSizePixel = 0,
            AutoButtonColor = true, ZIndex = 7,
        }, f)
        Instance.new("UICorner", close).CornerRadius = UDim.new(0, 6)
        close.Activated:Connect(function()
            f.Visible = false
            ChatPositionPanels()
        end)
        Make("TextLabel", {
            Text = "Translate message", Position = UDim2.fromOffset(10, 8),
            Size = UDim2.new(1, -20, 0, 18), BackgroundTransparency = 1,
            Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = CHAT_THEME.Text,
            TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 7,
        }, f)
        Make("TextLabel", {
            Text = "Language used by Translate selected",
            Position = UDim2.fromOffset(10, 26), Size = UDim2.new(1, -20, 0, 16),
            BackgroundTransparency = 1, Font = Enum.Font.Gotham, TextSize = 10,
            TextColor3 = CHAT_THEME.Muted, TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 7,
        }, f)
        local lang = ChatField(f, "TranslateLang", "English", Config.Chat.TranslateLang, 46, 26)
        lang.FocusLost:Connect(function()
            Config.Chat.TranslateLang = lang.Text
            if DeferredSave then DeferredSave() end
        end)

        Make("TextLabel", {
            Text = "Type to translate", Position = UDim2.fromOffset(10, 92),
            Size = UDim2.new(1, -20, 0, 18), BackgroundTransparency = 1,
            Font = Enum.Font.GothamBold, TextSize = 11, TextColor3 = CHAT_THEME.Text,
            TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 7,
        }, f)
        Make("TextLabel", {
            Text = "Prompt / context", Position = UDim2.fromOffset(10, 112),
            Size = UDim2.new(1, -20, 0, 16), BackgroundTransparency = 1,
            Font = Enum.Font.Gotham, TextSize = 10, TextColor3 = CHAT_THEME.Muted,
            TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 7,
        }, f)
        local prompt = ChatField(f, "TypePrompt", "casual chat between friends", Config.Chat.TypePrompt, 130, 34)
        prompt.FocusLost:Connect(function()
            Config.Chat.TypePrompt = prompt.Text
            if DeferredSave then DeferredSave() end
        end)
        Make("TextLabel", {
            Text = "Language", Position = UDim2.fromOffset(10, 174),
            Size = UDim2.new(1, -20, 0, 16), BackgroundTransparency = 1,
            Font = Enum.Font.Gotham, TextSize = 10, TextColor3 = CHAT_THEME.Muted,
            TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 7,
        }, f)
        local typeLang = ChatField(f, "TypeLang", "Chinese", Config.Chat.TypeLang, 192, 26)
        typeLang.FocusLost:Connect(function()
            Config.Chat.TypeLang = typeLang.Text
            if DeferredSave then DeferredSave() end
        end)
        ChatWindow.SettingsPanel = f
        ChatPositionPanels()
    end
    ChatWindow.SettingsPanel.Visible = not ChatWindow.SettingsPanel.Visible
    ChatPositionPanels()
end

local function ChatOpenTypePanel()
    if not ChatWindow.Gui then return end
    if not ChatWindow.TypePanel then
        local f = ChatPanelFrame("ChatTypeTranslate", 250, 264)
        local input = ChatField(f, "TypeInput", "Type a message to translate", "", 8, 34)
        local go = Make("TextButton", {
            Name = "Translate", Text = "Translate",
            Position = UDim2.fromOffset(8, 50), Size = UDim2.fromOffset(120, 26),
            BackgroundColor3 = Theme.Accent, TextColor3 = Theme.TextTitle,
            Font = Enum.Font.GothamMedium, TextSize = 12, BorderSizePixel = 0,
            AutoButtonColor = true, ZIndex = 7,
        }, f)
        Instance.new("UICorner", go).CornerRadius = UDim.new(0, 6)
        local out = Make("TextLabel", {
            Name = "Output", Text = "",
            Position = UDim2.fromOffset(8, 88), Size = UDim2.new(1, -16, 0, 90),
            BackgroundColor3 = CHAT_THEME.ElementBackground, BackgroundTransparency = 0.5,
            Font = Enum.Font.Gotham, TextSize = 13, TextColor3 = Theme.TextDesc,
            TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left,
            TextYAlignment = Enum.TextYAlignment.Top, ZIndex = 7,
        }, f)
        Instance.new("UICorner", out).CornerRadius = UDim.new(0, 6)
        local pad = Instance.new("UIPadding", out)
        pad.PaddingLeft = UDim.new(0, 8)
        pad.PaddingTop = UDim.new(0, 6)
        local copy = Make("TextButton", {
            Name = "Copy", Text = "Copy",
            Position = UDim2.fromOffset(10, 230), Size = UDim2.fromOffset(110, 26),
            BackgroundColor3 = Theme.Card, TextColor3 = CHAT_THEME.Text,
            Font = Enum.Font.GothamMedium, TextSize = 12, BorderSizePixel = 0,
            AutoButtonColor = true, Visible = false, ZIndex = 7,
        }, f)
        Instance.new("UICorner", copy).CornerRadius = UDim.new(0, 6)
        copy.Activated:Connect(function()
            if out.Text == "" then return end
            if ChatCopy(out.Text) then copy.Text = "Copied" end
        end)
        local close = Make("TextButton", {
            Name = "Close", Text = "Close",
            Position = UDim2.new(1, -120, 0, 230), Size = UDim2.fromOffset(110, 26),
            BackgroundColor3 = Theme.Card, TextColor3 = CHAT_THEME.Text,
            Font = Enum.Font.GothamMedium, TextSize = 12, BorderSizePixel = 0,
            AutoButtonColor = true, ZIndex = 7,
        }, f)
        Instance.new("UICorner", close).CornerRadius = UDim.new(0, 6)
        close.Activated:Connect(function()
            f.Visible = false
            ChatPositionPanels()
        end)

        go.Activated:Connect(function()
            local text = input.Text:gsub("^%s+", ""):gsub("%s+$", "")
            if text == "" then out.Text = "Type a message first."; return end
            local lang = tostring(Config.Chat.TypeLang or "Chinese")
            if lang == "" then out.Text = "Set a language in Settings first."; return end
            go.Text = "…"
            out.Text = "Translating…"
            copy.Visible = false
            task.spawn(function()
                local result, err = ChatTranslateOne(text, lang, Config.Chat.TypePrompt, true)
                if not ChatWindow.TypePanel then return end
                go.Text = "Translate"
                if result then
                    out.Text = result
                    copy.Visible = true
                    copy.Text = "Copy"
                else
                    out.Text = "translate failed: " .. tostring(err)
                end
            end)
        end)
        ChatWindow.TypePanel = f
        ChatPositionPanels()
    end
    ChatWindow.TypePanel.Visible = not ChatWindow.TypePanel.Visible
    ChatPositionPanels()
end

function ChatWindow.Rebuild()
    if not ChatWindow.Scroll or not ChatWindow.Gui then return end
    for _, entry in ipairs(ChatWindow.Rows) do
        pcall(function() entry.row:Destroy() end)
    end
    table.clear(ChatWindow.Rows)
    for _, record in ipairs(ChatWindow.Records) do ChatAppendRow(record) end
    local shown = #ChatWindow.Rows
    if ChatWindow.Empty then
        ChatWindow.Empty.Visible = shown == 0
        ChatWindow.Empty.Text = ChatWindow.Query ~= ""
            and "No matching messages.\nClear search to see the retained log."
            or "Messages will appear here.\nClick a message to select and copy it."
    end
    if ChatWindow.CopyBadge then
        ChatWindow.CopyBadge.Text = tostring(ChatWindow.SelectedCount)
        ChatWindow.CopyBadge.Visible = ChatWindow.SelectedCount > 0
    end

    ChatWindow.Scroll.Size = UDim2.new(1, -48, 1, -104)
    if ChatWindow.CopyHint then
        ChatWindow.CopyHint.Text = "Copy selection · " .. tostring(ChatWindow.SelectedCount)
    end
    ChatScheduleFit()
end

local chatRecolorQueued = false
PH.RefreshChatColors = function()
    if not (ChatWindow.Scroll and ChatWindow.Gui) then return end
    if chatRecolorQueued then return end
    chatRecolorQueued = true
    task.defer(function()
        chatRecolorQueued = false
        if ChatWindow.Scroll and ChatWindow.Gui then pcall(ChatWindow.Rebuild) end
    end)
end

function ChatWindow.SetFontSize(value)
    local size = math.clamp(math.round(tonumber(value) or 14), 12, 24)
    if CHAT_CONFIG.FontSize == size then return end
    CHAT_CONFIG.FontSize = size
    ChatWindow.Rebuild()
end

function ChatSelectedText()
    local lines = {}
    for _, record in ipairs(ChatWindow.Records) do
        if ChatWindow.Selected[record.sequence] then
            lines[#lines + 1] = ("[%s] %s: %s"):format(record.timestamp, record.authorLabel or record.name, record.message)
        end
    end
    return table.concat(lines, "\n")
end

ChatNotify = function(message)
    if not ChatWindow.Toast then return end
    ChatWindow.Toast.Text = message
    ChatWindow.Toast.Visible = true
    if ChatWindow.ToastToken then pcall(task.cancel, ChatWindow.ToastToken) end
    ChatWindow.ToastToken = task.delay(3, function()
        ChatWindow.ToastToken = nil
        if ChatWindow.Toast then ChatWindow.Toast.Visible = false end
    end)
end

ChatCopy = function(text)
    if text == "" then return false end
    local clipboard = setclipboard
    if type(clipboard) ~= "function" then ChatNotify("Clipboard unavailable."); return false end
    local ok = pcall(clipboard, text)
    if not ok then ChatNotify("Clipboard call failed.") end
    return ok
end

local function ChatDiagnosticLines()
    local version = "unavailable"
    pcall(function()
        version = tostring(game:GetService("TextChatService").ChatVersion)
    end)
    local writable = false
    pcall(function()
        local service = game:GetService("TextChatService")
        local current = service.OnIncomingMessage
        service.OnIncomingMessage = current
        writable = true
    end)
    return {
        ("chat system: %s"):format(version),
        ("getconnections: %s"):format(type(getconnections)),
        ("OnIncomingMessage writable: %s"):format(tostring(writable)),
        ("messages captured: %d"):format(ChatWindow.Count or 0),
        ("hook: %s"):format(#ChatWindow.Hooks > 0
            and table.concat(ChatWindow.Sources, " + ") or "not attached"),
    }
end

local CHAT_ICONS = {
    copy = "rbxassetid://78979572434545",
}

local function ChatRichFor(record, continued)
    if continued then return ChatEscape(record.message) end
    local nameColor = (record.system and record.color)
        or ChatAuthorColor(record) or Color3.fromRGB(255, 255, 255)
    local separator = CHAT_CONFIG.Compact and "  " or "\n"
    return ('<b><font color="%s">%s</font></b>  <font size="11" color="%s">%s</font>%s%s'):format(
        ChatRgb(nameColor), ChatEscape(record.name), ChatRgb(CHAT_THEME.Muted),
        record.timestamp, separator, ChatEscape(record.message))
end

local RWatch
local RClear

local function ChatPaintResize()
    if not ChatWindow.ResizeMark then return end
    ChatWindow.ResizeMark.BackgroundColor3 = CHAT_THEME.Accent
    ChatWindow.ResizeMark.BackgroundTransparency =
        (ChatWindow.ResizeDrag or ChatWindow.ResizeHovered) and 0 or 0.45
end

local function ChatCancelResize()
    ChatWindow.ResizeDrag, ChatWindow.ResizeHovered = nil, false
    RClear(ChatWindow.ResizeConn)
    ChatPaintResize()
end

local function ChatApplyHeight()
    local window = ChatWindow.Window
    if not window then return end
    local rect = ChatWindow.NativeRect
    window.Size = UDim2.fromOffset(rect and rect.w or 475, ChatWindow.Height)
    ChatPositionPanels()
    ChatScheduleFit()
end

local function ChatBeginResize(input)
    local touch = input.UserInputType == Enum.UserInputType.Touch
    if not touch and input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
    if ChatWindow.ResizeDrag then return end
    local drag = { Touch = touch, Y = input.Position.Y, Height = ChatWindow.Height }
    ChatWindow.ResizeDrag = drag
    ChatPaintResize()
    RWatch(ChatWindow.ResizeConn, UserInputService.InputChanged, function(changed)
        if (touch and changed == input)
            or (not touch and changed.UserInputType == Enum.UserInputType.MouseMovement) then
            local h = math.clamp(math.floor(drag.Height + changed.Position.Y - drag.Y), 240, 800)
            if h ~= ChatWindow.Height then
                ChatWindow.Height = h
                ChatApplyHeight()
            end
        end
    end)
    RWatch(ChatWindow.ResizeConn, UserInputService.InputEnded, function(ended)
        if (touch and ended == input)
            or (not touch and ended.UserInputType == Enum.UserInputType.MouseButton1) then
            ChatCancelResize()
        end
    end)
    RWatch(ChatWindow.ResizeConn, UserInputService.WindowFocusReleased, ChatCancelResize)
end

local ChatSyncToNative

local function ChatBuild()
    if ChatWindow.Gui then return end

    local gui = NewGui(PH.ObfName.ChatLog, 106)
    ChatWindow.Gui = gui
    gui.Enabled = false

    local window = Make("Frame", {
        Name = "Window",
        Position = UDim2.fromOffset(8, 52),
        Size = UDim2.fromOffset(475, ChatWindow.Height),
        BackgroundColor3 = Theme.Card,
        BackgroundTransparency = 0.3,
        BorderSizePixel = 0,
        Active = true,
        ClipsDescendants = true,
    }, gui)
    Instance.new("UICorner", window).CornerRadius = UDim.new(0, 8)
    ChatWindow.Window = window

    local header = Make("Frame", {
        Name = "Header",
        Size = UDim2.new(1, 0, 0, 30),
        BackgroundTransparency = 1,
    }, window)
    Make("Frame", {
        Name = "HeaderRule",
        Size = UDim2.new(1, -24, 0, 1),
        Position = UDim2.fromOffset(12, 29),
        BackgroundColor3 = Theme.Divider,
        BorderSizePixel = 0,
    }, header)

    Make("TextLabel", {
        Text = "Chat log",
        Position = UDim2.fromOffset(12, 0),
        Size = UDim2.new(1, -150, 0, 34),
        BackgroundTransparency = 1,
        Font = Theme.Font.Medium,
        TextSize = Theme.SizeMaster,
        TextColor3 = Theme.TextTitle,
        TextXAlignment = Enum.TextXAlignment.Left,
    }, header)

    local dragBar = Make("TextButton", {
        Name = "ChatDragBar",
        Text = "",
        AutoButtonColor = false,
        BackgroundTransparency = 1,
        Position = UDim2.fromOffset(0, 0),
        Size = UDim2.new(1, -40, 0, 6),
        ZIndex = 8,
    }, window)
    dragBar.InputBegan:Connect(function(input)
        if input.UserInputType ~= Enum.UserInputType.MouseButton1
            and input.UserInputType ~= Enum.UserInputType.Touch then return end
        local win = ChatWindow.Window
        if not win then return end
        ChatWindow.Dragging = {
            Input = input,
            StartX = input.Position.X,
            StartY = input.Position.Y,
            PosX = win.Position.X.Offset,
            PosY = win.Position.Y.Offset,
        }
        RWatch(ChatWindow.DragConn, UserInputService.InputChanged, function(changed)
            local drag = ChatWindow.Dragging
            if not drag then return end
            local touch = drag.Input.UserInputType == Enum.UserInputType.Touch
            if (touch and changed == drag.Input)
                or (not touch and changed.UserInputType == Enum.UserInputType.MouseMovement) then
                local w = ChatWindow.Window
                if not w then return end
                ChatWindow.PosX = math.floor(drag.PosX + changed.Position.X - drag.StartX)
                ChatWindow.PosY = math.floor(drag.PosY + changed.Position.Y - drag.StartY)
                w.Position = UDim2.fromOffset(ChatWindow.PosX, ChatWindow.PosY)
                ChatPositionPanels()
            end
        end)
        RWatch(ChatWindow.DragConn, UserInputService.InputEnded, function(ended)
            local drag = ChatWindow.Dragging
            if not drag then return end
            local touch = drag.Input.UserInputType == Enum.UserInputType.Touch
            if (touch and ended == drag.Input)
                or (not touch and ended.UserInputType == Enum.UserInputType.MouseButton1) then
                ChatWindow.Dragging = nil
                RClear(ChatWindow.DragConn)
            end
        end)
        RWatch(ChatWindow.DragConn, UserInputService.WindowFocusReleased, function()
            ChatWindow.Dragging = nil
            RClear(ChatWindow.DragConn)
        end)
    end)

    local search = Make("TextBox", {
        Name = "ChatSearch",
        PlaceholderText = "Search name / @username / message · Enter",
        Text = "",
        ClearTextOnFocus = false,
        MultiLine = false,
        BorderSizePixel = 0,
        Position = UDim2.fromOffset(6, 8),
        Size = UDim2.new(1, -12, 0, 26),
        Font = Enum.Font.Gotham,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
        BackgroundColor3 = Theme.Inset,
        TextColor3 = CHAT_THEME.Text,
        PlaceholderColor3 = Theme.TextMuted,
    }, window)
    Instance.new("UICorner", search).CornerRadius = UDim.new(0, 6)
    local spad = Instance.new("UIPadding", search)
    spad.PaddingLeft = UDim.new(0, 8)
    spad.PaddingRight = UDim.new(0, 8)
    ChatWindow.Search = search

    local scroll = Make("ScrollingFrame", {
        Name = "ChatScroll",
        Position = UDim2.fromOffset(6, 34),
        Size = UDim2.new(1, -48, 1, -82),
        BackgroundTransparency = 1,
        BorderSizePixel = 0,
        ScrollBarThickness = 3,
        ScrollBarImageTransparency = 0,
        ScrollBarImageColor3 = CHAT_THEME.Accent,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        CanvasSize = UDim2.new(),
    }, window)
    ChatWindow.Scroll = scroll
    local layout = Instance.new("UIListLayout", scroll)
    layout.Padding = UDim.new(0, CHAT_CONFIG.Compact and 1 or 4)
    layout.SortOrder = Enum.SortOrder.LayoutOrder
    ChatWindow.Layout = layout
    layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(ChatScheduleFit)

    local empty = Make("TextLabel", {
        Name = "ChatEmpty",
        Position = UDim2.fromOffset(12, 78),
        Size = UDim2.new(1, -48, 1, -112),
        BackgroundTransparency = 1,
        TextWrapped = true,
        Font = Enum.Font.Gotham,
        TextSize = 13,
        TextColor3 = CHAT_THEME.Muted,
        TextXAlignment = Enum.TextXAlignment.Left,
        TextYAlignment = Enum.TextYAlignment.Top,
        Text = "Messages will appear here.\nClick a message to select and copy it.",
    }, window)
    ChatWindow.Empty = empty

    local compose = Make("TextBox", {
        Name = "ChatCompose",
        PlaceholderText = "Message · Enter to send",
        Text = "",
        ClearTextOnFocus = false,
        MultiLine = false,
        BorderSizePixel = 0,
        Position = UDim2.new(0, 8, 1, -58),
        Size = UDim2.new(1, -52, 0, 28),
        Font = Enum.Font.Gotham,
        TextSize = 12,
        TextXAlignment = Enum.TextXAlignment.Left,
        BackgroundColor3 = Theme.Inset,
        TextColor3 = CHAT_THEME.Text,
        PlaceholderColor3 = CHAT_THEME.Muted,
        ZIndex = 2,
    }, window)
    Instance.new("UICorner", compose).CornerRadius = UDim.new(0, 6)
    local cpad = Instance.new("UIPadding", compose)
    cpad.PaddingLeft = UDim.new(0, 8)
    cpad.PaddingRight = UDim.new(0, 8)
    ChatWindow.Compose = compose

    local sendButton = Make("TextButton", {
        Name = "ChatSend",
        Text = "Send",
        Position = UDim2.new(1, -40, 1, -58),
        Size = UDim2.fromOffset(32, 28),
        BackgroundColor3 = Theme.Accent,
        TextColor3 = Theme.TextTitle,
        Font = Theme.Font.Medium,
        TextSize = Theme.SizeLabel,
        BorderSizePixel = 0,
        AutoButtonColor = false,
        ZIndex = 2,
    }, window)
    Instance.new("UICorner", sendButton).CornerRadius = UDim.new(0, 6)
    ChatWindow.SendButton = sendButton

    local sendBusy = false
    local function sendCompose()

        if sendBusy then return end
        local text = tostring(compose.Text or "")
        if text == "" then return end
        sendBusy = true
        local ok, reason = ChatSendMessage(text)
        sendBusy = false
        if ok then
            compose.Text = ""
        else
            ChatNotify(reason or "Could not send.")
        end
    end

    compose.FocusLost:Connect(function(enterPressed)
        if enterPressed then sendCompose() end
    end)
    sendButton.Activated:Connect(sendCompose)

    ChatWindow.ResizeGrip = Make("TextButton", {
        Name = "ResizeHeight", Text = "", AutoButtonColor = false, Active = true,
        BackgroundTransparency = 1,
        Position = UDim2.new(0, 8, 1, -16), Size = UDim2.new(1, -16, 0, 16),
        ZIndex = 5,
    }, window)
    ChatWindow.ResizeMark = Make("Frame", {
        Name = "Grip", BorderSizePixel = 0, AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(36, 3),
        BackgroundColor3 = CHAT_THEME.Accent,
        BackgroundTransparency = 0.45,
        ZIndex = 5,
    }, ChatWindow.ResizeGrip)
    Instance.new("UICorner", ChatWindow.ResizeMark).CornerRadius = UDim.new(0, 2)
    ChatWindow.ResizeGrip.InputBegan:Connect(ChatBeginResize)
    ChatWindow.ResizeGrip.MouseEnter:Connect(function()
        ChatWindow.ResizeHovered = true; ChatPaintResize()
    end)
    ChatWindow.ResizeGrip.MouseLeave:Connect(function()
        ChatWindow.ResizeHovered = false; ChatPaintResize()
    end)
    ChatPaintResize()

    ChatWindow.TranslateIndicator = Make("TextLabel", {
        Name = "TranslateIndicator",
        Text = "Translating…",
        Position = UDim2.new(0.5, -110, 0, 38),
        Size = UDim2.fromOffset(220, 24),
        BackgroundColor3 = Theme.AccentSoft,
        BackgroundTransparency = 0.2,
        Font = Enum.Font.GothamMedium,
        TextSize = 12,
        TextColor3 = CHAT_THEME.Text,
        ZIndex = 8,
        Visible = false,
    }, window)

    local latest = Make("TextButton", {
        Name = "ChatLatest",
        Position = UDim2.new(1, -84, 1, -26),
        Size = UDim2.new(0, 80, 0, 24),
        BackgroundTransparency = 1,
        Text = "Latest ↓",
        TextSize = 12,
        Font = Enum.Font.GothamMedium,
        TextColor3 = CHAT_THEME.Accent,
        AutoButtonColor = false,
        Visible = false,
    }, window)
    ChatWindow.Latest = latest
    latest.Activated:Connect(function()
        search.Text = ""
        ChatWindow.Query = ""
        ChatWindow.KeepBottom = true
        ChatWindow.PreservedScrollY = 0
        ChatWindow.Rebuild()
    end)

    local toolbar = Make("Frame", {
        Name = "ChatActions",
        Size = UDim2.fromOffset(30, 160),
        Position = UDim2.new(1, -34, 0, 38),
        BorderSizePixel = 0,
        BackgroundColor3 = CHAT_THEME.Background,
        BackgroundTransparency = 0.3,
        ZIndex = 2,
    }, window)
    Instance.new("UICorner", toolbar).CornerRadius = UDim.new(0, 6)

    local function toolbarAction(name, icon, y, callback)
        local button = Make("TextButton", {
            Name = name,
            Text = "",
            Size = UDim2.fromOffset(26, 26),
            Position = UDim2.fromOffset(2, y),
            BackgroundTransparency = 1,
            AutoButtonColor = false,
            ZIndex = 3,
        }, toolbar)

        if icon == "plus" or icon == "minus" then

            Make("Frame", {
                Name = "GlyphStroke",
                Size = UDim2.fromOffset(12, 2),
                Position = UDim2.fromOffset(7, 12),
                BorderSizePixel = 0,
                BackgroundColor3 = CHAT_THEME.Text,
                ZIndex = 3,
            }, button)
            if icon == "plus" then
                Make("Frame", {
                    Name = "GlyphStroke",
                    Size = UDim2.fromOffset(2, 12),
                    Position = UDim2.fromOffset(12, 7),
                    BorderSizePixel = 0,
                    BackgroundColor3 = CHAT_THEME.Text,
                    ZIndex = 3,
                }, button)
            end
        else
            Make("ImageLabel", {
                Name = "Glyph",
                BackgroundTransparency = 1,
                Size = UDim2.fromOffset(16, 16),
                Position = UDim2.fromOffset(5, 5),
                Image = CHAT_ICONS[icon] or "",
                ImageColor3 = CHAT_THEME.Text,
                ZIndex = 3,
            }, button)
        end

        local hint = Make("TextLabel", {
            Text = name,
            Visible = false,
            Position = UDim2.fromOffset(-158, y),
            Size = UDim2.fromOffset(152, 26),
            BorderSizePixel = 0,
            BackgroundColor3 = CHAT_THEME.Background,
            TextSize = 12,
            Font = Enum.Font.Gotham,
            TextColor3 = CHAT_THEME.Text,
            ZIndex = 5,
        }, toolbar)
        Instance.new("UICorner", hint).CornerRadius = UDim.new(0, 4)
        button.MouseEnter:Connect(function() hint.Visible = true end)
        button.MouseLeave:Connect(function() hint.Visible = false end)
        button.Activated:Connect(callback)
        return button, hint
    end

    local function toolbarText(name, glyph, y, callback)
        local button = toolbarAction(name, "", y, callback)
        local g = button:FindFirstChild("Glyph")
        if g then
            g:Destroy()
            local t = Make("TextLabel", {
                Name = "GlyphText", Text = glyph, BackgroundTransparency = 1,
                Size = UDim2.fromOffset(26, 26), Position = UDim2.fromOffset(0, 0),
                Font = Enum.Font.GothamBold, TextSize = 12,
                TextColor3 = CHAT_THEME.Text, ZIndex = 4,
            }, button)
            t.Active = false
        end
        return button
    end

    toolbarText("Translate selected", "A", 1, ChatTranslateSelected).Name = "TranslateSelected"
    ChatWindow.TranslateSelectedBtn = toolbar:FindFirstChild("TranslateSelected")
    toolbarText("Type to translate", "T", 27, function()
        ChatOpenTypePanel()
    end)
    toolbarText("Translate settings", "S", 53, function()
        ChatOpenSettingsPanel()
    end)

    local copyButton, copyHint = toolbarAction("Copy selection", "copy", 79, function()
        local text = ChatSelectedText()
        if text == "" then ChatNotify("Click messages to select them first."); return end
        if ChatCopy(text) then
            table.clear(ChatWindow.Selected)
            ChatWindow.SelectedCount = 0
            ChatWindow.Rebuild()
        end
    end)
    ChatWindow.CopyHint = copyHint
    toolbarAction("Larger text", "plus", 105, function()
        ChatWindow.SetFontSize((CHAT_CONFIG.FontSize or 14) + 1)
    end)
    toolbarAction("Smaller text", "minus", 131, function()
        ChatWindow.SetFontSize((CHAT_CONFIG.FontSize or 14) - 1)
    end)

    local badge = Make("TextLabel", {
        Name = "SelectionCount",
        Text = "0",
        Visible = false,
        BackgroundTransparency = 0,
        BackgroundColor3 = CHAT_THEME.Background,
        Position = UDim2.fromOffset(14, 0),
        Size = UDim2.fromOffset(16, 13),
        TextSize = 10,
        Font = Enum.Font.GothamBold,
        TextColor3 = CHAT_THEME.Text,
        ZIndex = 3,
    }, copyButton)
    Instance.new("UICorner", badge).CornerRadius = UDim.new(0, 4)
    ChatWindow.CopyBadge = badge

    ChatWindow.Toast = Make("TextLabel", {
        Name = "Toast", Visible = false, BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 1),
        Position = UDim2.new(0.5, 0, 1, -32),
        Size = UDim2.fromOffset(380, 22),
        Font = Enum.Font.Gotham, TextSize = 11,
        TextColor3 = CHAT_THEME.Text, TextStrokeTransparency = 0.7, ZIndex = 7,
    }, gui)

    search.FocusLost:Connect(function()
        ChatWindow.Query = search.Text:sub(1, 200):lower()
        ChatWindow.KeepBottom = ChatWindow.Query == ""
        ChatWindow.PreservedScrollY = 0
        ChatWindow.Rebuild()
    end)

    scroll:GetPropertyChangedSignal("CanvasPosition"):Connect(function()
        local y = scroll.CanvasPosition.Y
        if y == ChatWindow.ExpectedScrollY then return end
        ChatWindow.ExpectedScrollY = nil
        ChatWindow.PreservedScrollY = y
        local bottom = math.max(0, scroll.CanvasSize.Y.Offset - scroll.AbsoluteWindowSize.Y)
        ChatWindow.KeepBottom = bottom - y <= 4
        if latest then latest.Visible = not ChatWindow.KeepBottom end
        if ChatWindow.Status then
            ChatWindow.Status.Text = ("%d retained · %s"):format(#ChatWindow.Records,
                ChatWindow.KeepBottom and "live" or "reading")
        end
    end)

    ChatWindow.Rebuild()
    ChatWindow.Empty.Visible = #ChatWindow.Records == 0

    ChatSyncToNative()
end

local function ChatHookTextChat()
    local ok, TextChatService = pcall(function()
        return game:GetService("TextChatService")
    end)
    if not ok or not TextChatService then return false end
    local version = tostring(TextChatService.ChatVersion)
    if not version:lower():find("textchatservice") then return false end

    local function record(message, source)
        if not message then return end
        local text = message.Text or ""
        if text == "" then return end
        local author = message.TextSource and message.TextSource.Name or nil
        if author == nil then
            local prefix = tostring(message.PrefixText or "")
            author = prefix:gsub("<[^>]->", ""):gsub(":%s*$", ""):gsub("^%s+", "")
            if author == "" then author = nil end
        end
        ChatAdd(author or "SYSTEM", text, {
            source = source,
            system = author == nil,
            color = author and nil or CHAT_THEME.Warn,
        })
    end

    local function listen(signal, source)
        if not signal or typeof(signal) ~= "RBXScriptSignal" then return false end
        ChatWindow.Hooks[#ChatWindow.Hooks + 1] =
            signal:Connect(function(message) record(message, source) end)
        return true
    end

    local attached = listen(TextChatService.MessageReceived, "textchat")
    for _, channel in ipairs(TextChatService:GetChildren()) do
        if channel:IsA("TextChannel") then
            if listen(channel.MessageReceived, "textchannel") then attached = true end
        end
    end

    local previous = TextChatService.OnIncomingMessage
    local wrapped = function(message)
        pcall(record, message, "textchat-callback")
        if type(previous) == "function" then
            local called, result = pcall(previous, message)
            if called then return result end
        end
        return nil
    end
    local written = pcall(function() TextChatService.OnIncomingMessage = wrapped end)
    if written then
        attached = true
        ChatWindow.Hooks[#ChatWindow.Hooks + 1] = {
            Disconnect = function()
                pcall(function()
                    if TextChatService.OnIncomingMessage == wrapped then
                        TextChatService.OnIncomingMessage = previous
                    end
                end)
            end,
        }
    end

    if attached then ChatWindow.Sources[#ChatWindow.Sources + 1] = "TextChatService" end
    return attached
end

local function ChatHookPlayerChatted()
    local connection = LocalPlayer.Chatted:Connect(function(message)
        ChatAdd(LocalPlayer.DisplayName, message, { source = "chatted" })
    end)
    ChatWindow.Hooks[#ChatWindow.Hooks + 1] = connection
    ChatWindow.Sources[#ChatWindow.Sources + 1] = "Player.Chatted"
    return true
end

local function ChatAttachHooks()
    if ChatWindow.Hooked then return end
    ChatWindow.Hooked = true
    ChatBuild()
    local attached = false
    if ChatHookTextChat() then attached = true end
    if not attached then ChatHookPlayerChatted() end
    if ChatWindow.DiagText then
        ChatWindow.DiagText.Text = table.concat(ChatDiagnosticLines(), "\n")
    end
    if #ChatWindow.Hooks == 0 then
        ChatAdd("SYSTEM", "No chat source could be read on this executor.",
            { system = true, color = CHAT_THEME.Bad })
    end

    pcall(function()
        local cas = game:GetService("ContextActionService")
        local uis = game:GetService("UserInputService")

        local function toggleOurs()
            local g = getgenv and getgenv()
            local open = (g and g.PenguinHub_ChatLogOn) == true
            if g and g.PenguinHub_SetChatLog then
                pcall(g.PenguinHub_SetChatLog, not open)
                return true
            end
            return false
        end

        task.spawn(function()
            local cg = game:GetService("CoreGui")
            local hooked = {}
            local function findButtons()
                local list = {}
                pcall(function()
                    local cg = game:GetService("CoreGui")
                    local function walk(node, depth)
                        if not node or depth > 8 then return end
                        for _, d in ipairs(node:GetChildren()) do
                            if d:IsA("GuiButton") then
                                local n = d.Name:lower()
                                if n:find("chat") or n == "iconhitarea_chat" then
                                    list[#list + 1] = d
                                end
                            end
                            walk(d, depth + 1)
                        end
                    end
                    walk(cg, 0)
                end)
                return list
            end

            local function tryHook()
                for _, b in ipairs(findButtons()) do
                    if not hooked[b] then
                        hooked[b] = true
                        local ok, conn = pcall(function()
                            return b.Activated:Connect(function()
                                toggleOurs()
                            end)
                        end)
                        if ok and conn then
                            ChatWindow.ButtonConns[#ChatWindow.ButtonConns + 1] = conn
                        end
                        pcall(function()
                            local c = b.InputBegan:Connect(function(input)
                                if input.UserInputType == Enum.UserInputType.Touch
                                    and input.UserInputState == Enum.UserInputState.Begin then
                                    toggleOurs()
                                end
                            end)
                            ChatWindow.ButtonConns[#ChatWindow.ButtonConns + 1] = c
                        end)
                    end
                end
            end

            while PH.Running and ChatWindow.Hooked do
                tryHook()
                task.wait(2)
            end
        end)

        cas:BindActionAtPriority("PenguinHub_ChatLogIntercept", function(_, state)
            if state ~= Enum.UserInputState.Begin then
                return Enum.ContextActionResult.Pass
            end
            if uis:GetFocusedTextBox() then
                return Enum.ContextActionResult.Pass
            end
            if not toggleOurs() then return Enum.ContextActionResult.Pass end
            return Enum.ContextActionResult.Sink
        end, false, Enum.ContextActionPriority.High.Value,
            Enum.KeyCode.Slash, Enum.KeyCode.Return)
    end)

    task.spawn(function()
        local tcs
        pcall(function() tcs = game:GetService("TextChatService") end)
        if not tcs then return end
        local uis = game:GetService("UserInputService")
        local lastFocused = false
        local lastShown = nil
        while ChatWindow.Hooked do
            task.wait(0.08)
            if not ChatWindow.Hooked then break end

            local bar = tcs.ChatInputBarConfiguration
            local box = bar and bar.TextBox
            local focused = false
            if box and box.Parent then
                pcall(function() focused = uis:GetFocusedTextBox() == box end)
            end
            if focused ~= lastFocused then
                lastFocused = focused
                if focused and ChatWindow.Gui and not ChatWindow.Gui.Enabled then
                    local genv = getgenv and getgenv()
                    if genv and genv.PenguinHub_SetChatLog then
                        pcall(genv.PenguinHub_SetChatLog, true)
                    end
                end
            end

            local shown = false
            pcall(function() shown = tcs.ChatWindowConfiguration.Enabled end)
            if ChatWindow.SelfWriteUntil and os.clock() < ChatWindow.SelfWriteUntil then

                lastShown = shown
            elseif lastShown ~= nil and shown ~= lastShown then
                if shown then

                    ChatWindow.SelfWriteUntil = os.clock() + 0.35
                    pcall(function() tcs.ChatWindowConfiguration.Enabled = false end)
                    if ChatWindow.Gui and not ChatWindow.Gui.Enabled then
                        local genv = getgenv and getgenv()
                        if genv and genv.PenguinHub_SetChatLog then
                            pcall(genv.PenguinHub_SetChatLog, true)
                        end
                    end
                    shown = false
                else
                    if ChatWindow.Gui and ChatWindow.Gui.Enabled then
                        local genv = getgenv and getgenv()
                        if genv and genv.PenguinHub_SetChatLog then
                            pcall(genv.PenguinHub_SetChatLog, false)
                        end
                    end
                end
                lastShown = shown
            else
                lastShown = shown
            end
        end
    end)
end

ChatSyncToNative = function()
    local window = ChatWindow.Window
    if not window then return end
    local gui = ChatWindow.Gui
    if gui then

        pcall(function() gui.IgnoreGuiInset = false end)
    end

    local native
    pcall(function()
        local cg = game:GetService("CoreGui")
        local app = cg:FindFirstChild("ExperienceChat")
        if app then
            local layout = app:FindFirstChild("appLayout")
            if layout then
                native = layout:FindFirstChild("chatWindow")
            end
        end
    end)

    if native and native.AbsoluteSize.X > 1 and native.AbsoluteSize.Y > 1 then
        ChatWindow.NativeRect = {
            x = native.AbsolutePosition.X,
            y = native.AbsolutePosition.Y,
            w = native.AbsoluteSize.X,
            h = native.AbsoluteSize.Y,
        }
    end

    local rect = ChatWindow.NativeRect
    local width = (rect and rect.w) or 475

    window.Position = UDim2.fromOffset(ChatWindow.PosX, ChatWindow.PosY)
    window.Size = UDim2.fromOffset(width, ChatWindow.Height)
    ChatPositionPanels()

    window.BackgroundColor3 = CHAT_THEME.Panel
    window.BackgroundTransparency = 0.3
end

function PH.ChatLogSet(on)
    if on then
        ChatBuild()
        ChatAttachHooks()

        ChatSyncToNative()
        ChatWindow.Gui.Enabled = true

        pcall(function()
            local tcs = game:GetService("TextChatService")
            if tcs.ChatWindowConfiguration then

                ChatWindow.SelfWriteUntil = os.clock() + 0.35
                tcs.ChatWindowConfiguration.Enabled = false
            end

            if tcs.ChatInputBarConfiguration then
                ChatWindow.InputBarBefore = tcs.ChatInputBarConfiguration.Enabled
                tcs.ChatInputBarConfiguration.Enabled = false
            end
        end)

        pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.Chat, true)
    else
        if ChatWindow.Gui then ChatWindow.Gui.Enabled = false end

        pcall(function()
            local tcs = game:GetService("TextChatService")
            if tcs.ChatWindowConfiguration then
                tcs.ChatWindowConfiguration.Enabled = true
            end
            if tcs.ChatInputBarConfiguration then
                local before = ChatWindow.InputBarBefore
                tcs.ChatInputBarConfiguration.Enabled = (before == nil) and true or before
            end
        end)

        pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.Chat, true)
        ChatWindow.NativeBefore = nil
        ChatWindow.InputBarBefore = nil
    end

    ChatWindow.OpenState = on == true
    local g = getgenv and getgenv()
    if g then g.PenguinHub_ChatLogOn = on == true end
    if PH.ChatLogRefreshToggle then pcall(PH.ChatLogRefreshToggle) end
end

pcall(function()
    local g = getgenv and getgenv()
    if g then g.PenguinHub_SetChatLog = PH.ChatLogSet end
end)

function PH.ChatLogShutdown()
    ChatWindow.LastClearAt = os.clock()
    for _, h in ipairs(ChatWindow.Hooks) do pcall(function() h:Disconnect() end) end
    table.clear(ChatWindow.Hooks)
    table.clear(ChatWindow.Rows)
    table.clear(ChatWindow.Records)
    table.clear(ChatWindow.Selected)
    table.clear(ChatWindow.Sources)
    table.clear(ChatWindow.Dedup)
    table.clear(ChatWindow.DedupOrder)
    if ChatWindow.ToastToken then pcall(task.cancel, ChatWindow.ToastToken) end
    ChatCancelResize()
    for _, c in ipairs(ChatWindow.ButtonConns) do pcall(function() c:Disconnect() end) end
    table.clear(ChatWindow.ButtonConns)
    table.clear(ChatTranslateCache)
    pcall(function() if ChatWindow.SettingsPanel then ChatWindow.SettingsPanel:Destroy() end end)
    pcall(function() if ChatWindow.TypePanel then ChatWindow.TypePanel:Destroy() end end)
    ChatWindow.SettingsPanel = nil
    ChatWindow.TypePanel = nil

    pcall(function() if PH.RestoreTopbarIcons then PH.RestoreTopbarIcons() end end)
    ChatWindow.HideTopbarToken = (ChatWindow.HideTopbarToken or 0) + 1

    pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.Chat, true)
    pcall(function()
        local tcs = game:GetService("TextChatService")
        if tcs.ChatWindowConfiguration then
            tcs.ChatWindowConfiguration.Enabled = true
        end
        if tcs.ChatInputBarConfiguration then
            local before = ChatWindow.InputBarBefore
            tcs.ChatInputBarConfiguration.Enabled = (before == nil) and true or before
        end
    end)
    ChatWindow.NativeBefore = nil
    ChatWindow.InputBarBefore = nil

    pcall(function() PortCAS:UnbindAction("PenguinHub_ChatLogIntercept") end)
    pcall(function() PortCAS:UnbindAction("PenguinHub_ChatLogKey") end)
    CloseGui(ChatWindow.Gui)
    ChatWindow.Gui = nil
    ChatWindow.Scroll = nil
    ChatWindow.Diag = nil
    ChatWindow.Hooked = false
    local g = getgenv and getgenv()
    if g then g.PenguinHub_ChatLogOn = false end
end

do
    local saved = {}
    local SLOT_NAMES = { "chat", "toggle_mic_mute", "nine_dot", "TriggerPoint" }

    local function rememberAndHide(obj)
        if not (obj and obj:IsA("GuiObject")) then return false end
        if saved[obj] == nil then saved[obj] = obj.Visible end
        if obj.Visible then pcall(function() obj.Visible = false end) end
        return true
    end

    local function hideSlots()
        local cg = game:GetService("CoreGui")
        local app = cg:FindFirstChild("TopBarApp")
        if not app then return 0 end
        local count = 0
        for _, name in ipairs(SLOT_NAMES) do
            if rememberAndHide(app:FindFirstChild(name, true)) then
                count = count + 1
            end
        end

        local unibarMenu = app:FindFirstChild("UnibarMenu", true)
        if unibarMenu then
            if rememberAndHide(unibarMenu) then count = count + 1 end
            for _, child in ipairs(unibarMenu:GetDescendants()) do
                if child.Name == "2" and child:IsA("GuiObject")
                    and child.Parent and child.Parent.Name == "Unibar" then
                    if rememberAndHide(child) then count = count + 1 end
                    break
                end
            end
        end
        return count
    end

    PH.RestoreTopbarIcons = function()
        for obj, was in pairs(saved) do
            pcall(function()
                if obj and obj.Parent then obj.Visible = was end
            end)
        end
        table.clear(saved)

        pcall(function()
            local cg = game:GetService("CoreGui")
            local app = cg:FindFirstChild("TopBarApp")
            if not app then return end
            for _, name in ipairs(SLOT_NAMES) do
                local s = app:FindFirstChild(name, true)
                if s and s:IsA("GuiObject") then s.Visible = true end
            end
            local um = app:FindFirstChild("UnibarMenu", true)
            if um then
                um.Visible = true
                for _, c in ipairs(um:GetDescendants()) do
                    if c.Name == "2" and c:IsA("GuiObject")
                        and c.Parent and c.Parent.Name == "Unibar" then
                        c.Visible = true
                        break
                    end
                end
            end
        end)
    end

    PH.HideTopbarOn = function()
        return Config.UI and Config.UI.HideTopbarIcons == true
    end

    local token = ChatWindow.HideTopbarToken or 0
    task.spawn(function()

        local wasOn = nil
        while PH.Running and (ChatWindow.HideTopbarToken or 0) == token do
            local on = PH.HideTopbarOn()
            if on then
                pcall(hideSlots)
            elseif wasOn == true then

                pcall(PH.RestoreTopbarIcons)
            end
            wasOn = on
            task.wait(1.5)
        end
    end)

    PH.HideTopbar = function()
        return hideSlots()
    end
    pcall(function()
        local g = getgenv and getgenv()
        if g then g.PenguinHub_HideTopbar = PH.HideTopbar end
    end)
end

task.spawn(function()
    task.wait(1)
    if not PH.Running then return end
    pcall(function()
        ChatBuild()

        ChatSyncToNative()
        ChatAttachHooks()

        PH.ChatLogSet(true)
    end)
end)

do
    if #ChatWindow.Hooks == 0 then
        local originalHandle = PH.HandleIncoming
        if type(originalHandle) == "function" then
            PH.HandleIncoming = function(sender, text, msgId)
                pcall(function()
                    local name = typeof(sender) == "Instance" and sender:IsA("Player")
                        and sender.DisplayName or tostring(sender)
                    ChatAdd(name, text, { source = "hub" })
                end)
                return originalHandle(sender, text, msgId)
            end
        end
    end
end

local Roster = {
    Gui = nil, Shell = nil, Body = nil, Header = nil, HeaderHit = nil, Toggle = nil,
    Search = nil, Scroll = nil, Empty = nil, Details = nil,
    SelectedName = nil, SelectedUsername = nil,
    RobloxFriend = nil, RobloxBlock = nil, ViewButton = nil, AvatarButton = nil,
    ActionButtons = {}, Filters = {},
    ResizeGrip = nil, ResizeMark = nil, Toast = nil,
    Rows = {}, Conn = {}, ResizeConn = {}, Selected = nil, Query = "",
    Filter = "All", Count = 0, Shown = 0, Open = false, Started = false,
    CustomHeight = nil,
    DetailsHeight = 142, NativeBefore = nil, ClickSound = nil,
}

local ICONS = {
    ["chevron-down"] = "rbxassetid://134243273101015",
    ["users"]        = "rbxassetid://115398113982385",
    ["user"]         = "rbxassetid://81589895647169",
    ["user-x"]       = "rbxassetid://139748155894754",
    ["shield-alert"] = "rbxassetid://114995877719925",
    ["shield-check"] = "rbxassetid://87354736164608",
    ["view"]         = "rbxassetid://118717253976805",
    ["eye-off"]      = "rbxassetid://135928786788378",
    ["contact"]      = "rbxassetid://75868297719012",
    ["check"]        = "rbxassetid://93898873302694",
    ["copy"]         = "rbxassetid://78979572434545",
    ["x"]            = "rbxassetid://110786993356448",
}

local RosterFriends = { ById = {} }
do
    local HttpS = HttpService
    local folder = "PenguinHub/Lists"
    local path = folder .. "/RosterFriends.json"
    local function readFile(p)
        if type(isfile) ~= "function" or not isfile(p) then return nil end
        local ok, raw = pcall(readfile, p)
        return ok and type(raw) == "string" and raw or nil
    end
    if type(makefolder) == "function" then
        pcall(makefolder, "PenguinHub")
        pcall(makefolder, folder)
    end
    local raw = readFile(path)
    if raw then
        local ok, stored = pcall(HttpS.JSONDecode, HttpS, raw)
        if ok and type(stored) == "table" then
            for id, name in pairs(stored) do
                if type(id) == "number" and type(name) == "string" then
                    RosterFriends.ById[id] = name
                end
            end
        end
    end
    function RosterFriends.Save()
        if type(writefile) ~= "function" then return end
        local ok, encoded = pcall(HttpS.JSONEncode, HttpS, RosterFriends.ById)
        if ok and type(encoded) == "string" then pcall(writefile, path, encoded) end
    end
    function RosterFriends.Set(id, name)
        if type(id) ~= "number" or id <= 0 then return false end
        if name == nil then
            RosterFriends.ById[id] = nil
        else
            local count = 0
            for _ in pairs(RosterFriends.ById) do count += 1 end
            if count >= 100 and not RosterFriends.ById[id] then return false end
            RosterFriends.ById[id] = name
        end
        RosterFriends.Save()
        return true
    end
end

RWatch = function(bucket, signal, callback)
    bucket[#bucket + 1] = signal:Connect(callback)
end

RClear = function(bucket)
    for _, c in ipairs(bucket) do pcall(function() c:Disconnect() end) end
    table.clear(bucket)
end

local function RNotice(message)
    if not Roster.Started or not Roster.Toast then return end
    Roster.Toast.Text = message
    Roster.Toast.Visible = true
    if Roster.ToastToken then pcall(task.cancel, Roster.ToastToken) end
    Roster.ToastToken = task.delay(3.2, function()
        Roster.ToastToken = nil
        if Roster.Toast then Roster.Toast.Visible = false end
    end)
end

local CLICK_SOUND_ID = "rbxassetid://15051647685"

local function RosterClick()
    local ok = pcall(function()
        local ss = game:GetService("SoundService")
        local lobby = ss:FindFirstChild("LobbyUISounds")
        local click = lobby and lobby:FindFirstChild("Click")
        if click and click:IsA("Sound") then
            click:Play()
            return
        end
        error("no lobby click")
    end)
    if ok then return end
    pcall(function()
        local ss = game:GetService("SoundService")
        local holder = Roster.ClickSound
        if not (holder and holder.Parent) then
            holder = Instance.new("Sound")
            holder.Name = PH.ObfName.RosterClick
            holder.SoundId = CLICK_SOUND_ID
            holder.Volume = 0.5
            holder.Parent = ss
            Roster.ClickSound = holder
        end
        if holder.SoundId ~= CLICK_SOUND_ID then holder.SoundId = CLICK_SOUND_ID end
        holder:Play()
    end)
end

local function RLabel(parent, name, text, x, y, w, h, size)
    return Make("TextLabel", {
        Name = name, Text = text, BackgroundTransparency = 1,
        Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, h),
        Font = Enum.Font.Gotham, TextSize = size or 14, TextColor3 = Theme.TextTitle,
        TextXAlignment = Enum.TextXAlignment.Left, TextTruncate = Enum.TextTruncate.AtEnd,
    }, parent)
end

local function RButton(parent, name, text, x, y, w, callback)
    local obj = Make("TextButton", {
        Name = name, Text = text,
        Position = UDim2.fromOffset(x, y), Size = UDim2.fromOffset(w, 30),
        Font = Enum.Font.GothamMedium, TextSize = 13, BorderSizePixel = 0,
        BackgroundColor3 = Theme.Card, TextColor3 = Theme.TextTitle,
        AutoButtonColor = true,
    }, parent)
    Instance.new("UICorner", obj).CornerRadius = UDim.new(0, 7)
    RWatch(Roster.Conn, obj.Activated, function()
        RosterClick()
        callback()
    end)
    return obj
end

local function RSetIcon(control, name)
    local glyph = control and control:FindFirstChild("Glyph")
    local image = ICONS[name]
    if glyph and image then glyph.Image = image end
end

local function RIconButton(parent, name, text, icon, x, y, w, callback)
    local control = RButton(parent, name, text, x, y, w, callback)
    Make("ImageLabel", {
        Name = "Glyph", BackgroundTransparency = 1, Size = UDim2.fromOffset(16, 16),
        Position = UDim2.fromOffset(text == "" and math.floor((w - 16) / 2) or 10, 7),
        ImageColor3 = Theme.TextTitle,
    }, control)
    if text ~= "" then
        control.TextXAlignment = Enum.TextXAlignment.Left
        Make("UIPadding", { PaddingLeft = UDim.new(0, 34) }, control)
        local glyph = control:FindFirstChild("Glyph")
        if glyph then glyph.Position = UDim2.fromOffset(-24, 7) end
    end
    RSetIcon(control, icon)
    return control
end

function Roster.CancelRelationshipRead()
    local job = Roster.RelationshipRead
    Roster.RelationshipRead = nil
    if job and job.Thread then pcall(task.cancel, job.Thread) end
end

function Roster.ReadRelationships()
    Roster.CancelRelationshipRead()
    local target = Roster.Selected
    local row = target and Roster.Rows[target]
    if not Roster.Started or not Roster.Open or not row or target == LocalPlayer then return end
    local job = {}
    Roster.RelationshipRead = job
    Roster.RefreshSelection()
    job.Thread = task.defer(function()
        local failReason = nil
        local okRun, errRun = pcall(function()
            local friendVersion, blockVersion = row.FriendVersion, row.BlockVersion
            local friendOK, isFriend = true, row.Friend
            if friendVersion == nil then
                friendOK, isFriend = pcall(function() return LocalPlayer:IsFriendsWithAsync(target.UserId) end)
            end
            if Roster.RelationshipRead ~= job then failReason = "job superseded"; return end
            if not Roster.Started then failReason = "roster stopped"; return end
            local blockOK, blocked = pcall(StarterGui.GetCore, StarterGui, "GetBlockedUserIds")
            if Roster.RelationshipRead ~= job then failReason = "job superseded after block read"; return end
            if Roster.Rows[target] ~= row then failReason = "row replaced"; return end
            if target.Parent == nil then failReason = "target left"; return end
            if row.FriendVersion == friendVersion and friendOK and type(isFriend) == "boolean" then
                row.Friend = isFriend
            end
            if row.BlockVersion == blockVersion and blockOK and type(blocked) == "table" then
                row.Blocked = table.find(blocked, target.UserId) ~= nil
            end
            Roster.RelationshipRead = nil
            Roster.RefreshSelection()
        end)

        if Roster.RelationshipRead == job then
            Roster.RelationshipRead = nil
            Roster.RefreshSelection()
        end
        if not okRun then
            Roster.LastReadError = tostring(errRun)
            PH.Debug.Record("RosterRelationship", errRun)
        elseif failReason then
            Roster.LastReadError = failReason
        else
            Roster.LastReadError = nil
        end
    end)
end

function Roster.BindRelationshipEvents()
    for _, event in ipairs({
        { "PlayerFriendedEvent", "Friend", true }, { "PlayerUnfriendedEvent", "Friend", false },
        { "PlayerBlockedEvent", "Blocked", true }, { "PlayerUnblockedEvent", "Blocked", false },
    }) do
        local ok, bindable = pcall(StarterGui.GetCore, StarterGui, event[1])
        if ok and typeof(bindable) == "Instance" and bindable:IsA("BindableEvent") then
            RWatch(Roster.Conn, bindable.Event, function(target)
                local id = type(target) == "number" and target
                    or (typeof(target) == "Instance" and target:IsA("Player") and target.UserId)
                for other, row in pairs(Roster.Rows) do
                    if other.UserId == id then
                        row[event[2]] = event[3]
                        local version = event[2] == "Friend" and "FriendVersion" or "BlockVersion"
                        row[version] = (row[version] or 0) + 1
                        break
                    end
                end
                Roster.RefreshSelection()
            end)
        end
    end
end

function Roster.NativeAction(action)
    local target = Roster.Selected
    if not Roster.Started or not target or target.Parent == nil then return false end
    if target == LocalPlayer and action ~= "Inspect" then return false end
    local row = Roster.Rows[target]
    if action == "Friend" or action == "Block" then
        local value
        if action == "Friend" and row then value = row.Friend end
        if action == "Block" and row then value = row.Blocked end
        if value == nil then
            Roster.ReadRelationships()
            RNotice("Roblox status is not available yet. Try again in a moment.")
            return false
        end
        action = action == "Friend" and (value and "PromptUnfriend" or "PromptSendFriendRequest")
            or (value and "PromptUnblockPlayer" or "PromptBlockPlayer")
    end
    local ok = pcall(function()
        if action == "Inspect" then
            GuiService:InspectPlayerFromUserId(target.UserId)
        elseif action == "PromptSendFriendRequest" or action == "PromptUnfriend"
            or action == "PromptBlockPlayer" or action == "PromptUnblockPlayer" then
            StarterGui:SetCore(action, target)
        else
            error("Unsupported native action")
        end
    end)
    if not ok then RNotice("This Roblox action is unavailable in this session.") end
    return ok
end

local RosterSpectate = { Target = nil }

function RosterSpectate.Restore()
    local camera = Workspace.CurrentCamera
    RosterSpectate.Target = nil
    if not camera then return end
    camera.CameraType = Enum.CameraType.Custom
    local ch = LocalPlayer.Character
    camera.CameraSubject = ch and ch:FindFirstChildOfClass("Humanoid") or nil
end

function RosterSpectate.Toggle(target)
    if not target or target == LocalPlayer then return end
    if RosterSpectate.Target == target then
        RosterSpectate.Restore()
        return
    end
    local character = target.Character
    local humanoid = character and character:FindFirstChildOfClass("Humanoid")
    if not humanoid or humanoid.Health <= 0 then
        RNotice("That player is not ready to view.")
        return
    end
    local camera = Workspace.CurrentCamera
    if not camera then return end
    RosterSpectate.Target = target
    camera.CameraType = Enum.CameraType.Custom
    camera.CameraSubject = humanoid
end

function Roster.Select(target)
    if Roster.Selected ~= target and Roster.Details then
        Roster.Details.CanvasPosition = Vector2.new(0, 0)
    end
    Roster.Selected = target
    Roster.Refresh()
    Roster.ReadRelationships()
end

local function RosterHeightLimits()
    local guiSize = Roster.Gui and Roster.Gui.AbsoluteSize or Vector2.new(1000, 700)
    local maximum = math.max(0, math.floor(guiSize.Y - 58))
    return math.min(158, maximum), maximum
end

function Roster.LayoutActions()
    local visible = {}
    for _, control in ipairs(Roster.ActionButtons) do
        if control.Visible then visible[#visible + 1] = control end
    end
    for index, control in ipairs(visible) do
        local column = (index - 1) % 2
        local wide = index == #visible and column == 0
        control.Position = UDim2.fromOffset(12 + column * 130, 64 + math.floor((index - 1) / 2) * 36)
        control.Size = UDim2.fromOffset(wide and 252 or 122, 30)
    end
    Roster.DetailsHeight = 64 + math.ceil(#visible / 2) * 36 + 10
end

function Roster.Layout()
    if not (Roster.Gui and Roster.Shell and Roster.Body and Roster.Header and Roster.HeaderHit) then return end
    local size = Roster.Gui.AbsoluteSize
    local width = math.min(280, math.max(180, math.floor(size.X - 24)))

    local desired = Roster.CustomHeight
        or (122 + math.clamp(Roster.Count or 1, 1, 9) * 36)
    local minimum, maximum = RosterHeightLimits()
    local bodyHeight = math.clamp(desired, minimum, maximum)
    Roster.Body.Size = UDim2.fromOffset(width, bodyHeight)
    Roster.Shell.Size = UDim2.fromOffset(Roster.Open and width or 180, 32)
    Roster.Header.Size = UDim2.fromOffset(Roster.Open and width - 48 or 125, 32)
    Roster.HeaderHit.Size = UDim2.fromOffset(Roster.Open and width - 40 or 134, 30)
    if Roster.Toggle then
        Roster.Toggle.Position = UDim2.fromOffset(Roster.Open and width - 34 or 146, 1)
    end

    Roster.LayoutActions()
    local detailsHeight = Roster.DetailsHeight or 142

    local visibleDetailsHeight = math.max(100,
        math.min(detailsHeight, math.floor(size.Y - 70), math.floor(bodyHeight)))
    if Roster.Details then
        Roster.Details.Size = UDim2.fromOffset(276, visibleDetailsHeight)
        Roster.Details.CanvasSize = UDim2.fromOffset(0, detailsHeight)
    end

    local selectedRow = Roster.Selected and Roster.Rows[Roster.Selected]
    local rowTop = 34
    if selectedRow and selectedRow.Button then
        rowTop = selectedRow.Button.AbsolutePosition.Y - Roster.Shell.AbsolutePosition.Y
    end

    local rosterBottom = 34 + bodyHeight
    local lastTop = math.max(34, rosterBottom - visibleDetailsHeight)
    if Roster.Details then

        Roster.Details.Position = UDim2.fromOffset(
            size.X >= width + 308 and -284 or width - 276,
            math.clamp(math.floor(rowTop), 34, lastTop))
    end

    for index, name in ipairs(Roster.FilterOrder or { "All" }) do
        local filter = Roster.Filters[name]
        if filter then

            local filterWidth = math.floor((width - 19) / 3)
            local col = (index - 1) % 3
            local row = math.floor((index - 1) / 3)
            filter.Position = UDim2.fromOffset(8 + col * (filterWidth + 3), 42 + row * 33)
            filter.Size = UDim2.fromOffset(filterWidth, 30)
        end
    end
end

function Roster.Refresh()
    if not Roster.Started or not Roster.Open then return end
    local sorted = {}
    for target in pairs(Roster.Rows) do sorted[#sorted + 1] = target end
    table.sort(sorted, function(a, b)
        local an, bn = a.DisplayName:lower(), b.DisplayName:lower()
        if an == bn then return a.UserId < b.UserId end
        return an < bn
    end)
    local shown = 0
    for order, target in ipairs(sorted) do
        local row = Roster.Rows[target]
        if row and row.Button then
            local localFriend = RosterFriends.ById[target.UserId] ~= nil
            local uid = tostring(target.UserId)
            local markMatch = true
            if Roster.Filter ~= "All" then
                local test = Roster.FilterMarks and Roster.FilterMarks[Roster.Filter]

                markMatch = test and test(uid, row) or false
            end
            local haystack = (target.DisplayName .. " @" .. target.Name):lower()
            local matches = Roster.Query == "" or haystack:find(Roster.Query, 1, true)
            row.Button.Visible = matches ~= nil and matches ~= false and markMatch
            if row.Button.Visible then shown += 1 end
            row.Button.LayoutOrder = order
            if row.Name then
                row.Name.Text = target.DisplayName .. (target == LocalPlayer and " (you)" or "")
            end
            if row.Badge then

                local badge = ""
                if PH.CustomFriends[uid] then badge = "FRIEND"
                elseif PH.TempFriends[uid] then badge = "TEMP"
                elseif PH.AdminPlayers[uid] then badge = "OWNER"
                elseif PH.HackerPlayers[uid] then badge = "HACKER"
                elseif PH.FemalePlayers[uid] then badge = "GIRL"
                elseif PH.MalePlayers[uid] then badge = "BOY"
                elseif row.Friend == true or localFriend then badge = "FRIEND" end
                row.Badge.Text = badge
            end
            row.Button.BackgroundColor3 = target == Roster.Selected and Theme.CardHover or Theme.Card
        end
    end
    if Roster.Header then Roster.Header.Text = "PLAYERS  ·  " .. #sorted end
    if Roster.Empty then
        Roster.Empty.Visible = shown == 0
        Roster.Empty.Text = #sorted == 0 and "Waiting for players..." or "No players match your search."
    end
    for name, control in pairs(Roster.Filters) do
        control.BackgroundColor3 = name == Roster.Filter and Theme.CardHover or Theme.Card
    end
    Roster.RefreshSelection()
    Roster.Shown = shown
    Roster.Layout()
end

function Roster.Add(target)
    if Roster.Rows[target] then return end
    local row = { Connections = {} }
    row.Button = Make("TextButton", {
        Name = "Player_" .. target.UserId, Text = "", BorderSizePixel = 0,
        Size = UDim2.new(1, -5, 0, 34), BackgroundColor3 = Theme.Card,
    }, Roster.Scroll)
    Instance.new("UICorner", row.Button).CornerRadius = UDim.new(0, 4)
    row.Avatar = Make("ImageLabel", {
        BackgroundTransparency = 1, Position = UDim2.fromOffset(6, 4),
        Size = UDim2.fromOffset(26, 26),
        Image = "rbxthumb://type=AvatarHeadShot&id=" .. target.UserId .. "&w=420&h=420",
    }, row.Button)
    Instance.new("UICorner", row.Avatar).CornerRadius = UDim.new(1, 0)
    row.Name = RLabel(row.Button, "DisplayName", target.DisplayName, 40, 0, 140, 34, 14)
    row.Badge = Make("TextLabel", {
        Name = "Badge", Text = "", BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(1, 0), Position = UDim2.new(1, -8, 0, 0),
        Size = UDim2.fromOffset(70, 34), Font = Enum.Font.Gotham, TextSize = 10,
        TextColor3 = Theme.AccentLit, TextXAlignment = Enum.TextXAlignment.Right,
    }, row.Button)
    Roster.Rows[target] = row
    Roster.Count += 1
    if Roster.Header then Roster.Header.Text = "PLAYERS  ·  " .. Roster.Count end

    Roster.FriendQueue = Roster.FriendQueue or {}
    Roster.FriendQueue[#Roster.FriendQueue + 1] = { target = target, row = row }
    if not Roster.FriendDrain then
        Roster.FriendDrain = task.spawn(function()
            task.wait(0.5)
            local queue = Roster.FriendQueue or {}
            Roster.FriendQueue = {}
            Roster.FriendDrain = nil
            local touched = false
            for _, item in ipairs(queue) do
                local t, r = item.target, item.row
                if t.Parent ~= nil and Roster.Rows[t] == r and r.Friend == nil then
                    local version = r.FriendVersion
                    local ok, isFriend = pcall(function() return LocalPlayer:IsFriendsWithAsync(t.UserId) end)
                    if ok and type(isFriend) == "boolean"
                        and Roster.Rows[t] == r and r.FriendVersion == version and t.Parent ~= nil then
                        r.Friend = isFriend
                        touched = true
                    end
                    task.wait(0.12)
                end
            end
            if touched and Roster.Open then Roster.Refresh() end
        end)
    end
    RWatch(row.Connections, row.Button.Activated, function()
        RosterClick()
        Roster.Select(Roster.Selected ~= target and target or nil)
    end)
    RWatch(row.Connections, target:GetPropertyChangedSignal("DisplayName"), Roster.Refresh)
    RWatch(row.Connections, row.Button:GetPropertyChangedSignal("AbsolutePosition"), function()
        if Roster.Open and Roster.Selected == target then Roster.Layout() end
    end)
    Roster.Refresh()
end

function Roster.Remove(target)
    local row = Roster.Rows[target]
    if not row then return end
    RClear(row.Connections)
    if row.Button then pcall(function() row.Button:Destroy() end) end
    Roster.Rows[target] = nil
    Roster.Count -= 1
    if Roster.Header then Roster.Header.Text = "PLAYERS  ·  " .. Roster.Count end
    if Roster.Selected == target then
        Roster.Selected = nil
        Roster.CancelRelationshipRead()
    end
    Roster.Refresh()
end

function Roster.RefreshSelection()
    if not Roster.Started or not Roster.Open or not Roster.Details then return end
    local target = Roster.Selected
    if target and target.Parent == nil then target = nil; Roster.Selected = nil end
    Roster.Details.Visible = Roster.Open and target ~= nil
    if not target then return end
    if Roster.SelectedName then Roster.SelectedName.Text = target.DisplayName end
    if Roster.SelectedUsername then Roster.SelectedUsername.Text = "@" .. target.Name end

    local viewing = RosterSpectate.Target == target
    if Roster.ViewButton then
        Roster.ViewButton.Text = viewing and "Unview" or "View"
        RSetIcon(Roster.ViewButton, viewing and "eye-off" or "view")
        Roster.ViewButton.AutoButtonColor = target ~= LocalPlayer
        Roster.ViewButton.Visible = target ~= LocalPlayer
        Roster.ViewButton.BackgroundColor3 = viewing and Theme.CardHover or Theme.Card
    end

    local row = Roster.Rows[target]
    for _, item in ipairs({
        { Roster.RobloxFriend, row and row.Friend, "Add friend", "Unfriend", "users", "user-x" },
        { Roster.RobloxBlock, row and row.Blocked, "Block", "Unblock", "shield-alert", "shield-check" },
    }) do
        local control, value = item[1], item[2]
        if control then
            control.Visible = target ~= LocalPlayer
            control.Text = value == nil
                and (Roster.RelationshipRead and "Loading..." or "Retry status")
                or value and item[4] or item[3]
            control.AutoButtonColor = value ~= nil
            control.TextTransparency = value == nil and 0.4 or 0
            RSetIcon(control, value and item[6] or item[5])
            control.BackgroundColor3 = value and Theme.CardHover or Theme.Card
        end
    end

    if Roster.StickButton then
        local sticking = PH.Sticking_Target == target and PH.Sticking_Distance == -1
        Roster.StickButton.Text = sticking and "Unstick" or "Stick"
        Roster.StickButton.BackgroundColor3 = sticking and Theme.CardHover or Theme.Card
        Roster.StickButton.Visible = target ~= LocalPlayer
    end
    if Roster.FollowButton then
        local following = PH.Follow_Target == target
        Roster.FollowButton.Text = following and "Unfollow" or "Follow"
        Roster.FollowButton.BackgroundColor3 = following and Theme.CardHover or Theme.Card
        Roster.FollowButton.Visible = target ~= LocalPlayer
    end

    Roster.Layout()
end

function Roster.SetOpen(value)
    if not Roster.Started then return end
    Roster.Open = value == true
    if Roster.Body then Roster.Body.Visible = Roster.Open end
    if Roster.Details then Roster.Details.Visible = Roster.Open and Roster.Selected ~= nil end
    if Roster.Toggle then
        local glyph = Roster.Toggle:FindFirstChild("Glyph")
        if glyph then glyph.Rotation = Roster.Open and 180 or 0 end
    end
    if not Roster.Open then
        Roster.CancelResize()
        if Roster.Search then Roster.Search:ReleaseFocus() end
        Roster.CancelRelationshipRead()
    end
    Roster.Refresh()
    if Roster.Open then Roster.ReadRelationships() end
    Roster.Layout()
end

function Roster.PaintResize()
    if not Roster.ResizeMark then return end
    Roster.ResizeMark.BackgroundColor3 = Theme.AccentLit
    Roster.ResizeMark.BackgroundTransparency = (Roster.ResizeDrag or Roster.ResizeHovered) and 0 or 0.45
end

function Roster.CancelResize()
    Roster.ResizeDrag, Roster.ResizeHovered = nil, false
    RClear(Roster.ResizeConn)
    Roster.PaintResize()
end

function Roster.ResizeHeight(height)
    if not Roster.Started or not Roster.Open then return end
    local minimum, maximum = RosterHeightLimits()
    Roster.CustomHeight = math.clamp(math.floor(height), minimum, maximum)
    Roster.Layout()
end

function Roster.BeginResize(input)
    if not Roster.Started or not Roster.Open or Roster.ResizeDrag then return end
    local touch = input.UserInputType == Enum.UserInputType.Touch
    if not touch and input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
    local drag = { Input = input, Touch = touch, Y = input.Position.Y, Height = Roster.Body.Size.Y.Offset }
    Roster.ResizeDrag = drag
    Roster.PaintResize()
    RWatch(Roster.ResizeConn, UserInputService.InputChanged, function(changed)
        if (touch and changed == input)
            or (not touch and changed.UserInputType == Enum.UserInputType.MouseMovement) then
            Roster.ResizeHeight(drag.Height + changed.Position.Y - drag.Y)
        end
    end)
    RWatch(Roster.ResizeConn, UserInputService.InputEnded, function(ended)
        if (touch and ended == input)
            or (not touch and ended.UserInputType == Enum.UserInputType.MouseButton1) then
            Roster.CancelResize()
        end
    end)
    RWatch(Roster.ResizeConn, UserInputService.WindowFocusReleased, Roster.CancelResize)
end

function Roster.Start()
    if Roster.Started then return end
    Roster.Started, Roster.Open, Roster.Query, Roster.Filter = true, true, "", "All"
    Roster.Count = 0

    Roster.Gui = NewGui(PH.ObfName.Roster, 60)
    Roster.Gui.IgnoreGuiInset = false

    Roster.Shell = Make("Frame", {
        Name = "Players", AnchorPoint = Vector2.new(1, 0),
        Position = UDim2.new(1, -12, 0, 12), Size = UDim2.fromOffset(280, 32),
        BorderSizePixel = 0, BackgroundTransparency = 0.12,
        BackgroundColor3 = Theme.MainBg,
    }, Roster.Gui)
    Instance.new("UICorner", Roster.Shell).CornerRadius = UDim.new(0, 6)

    Roster.Header = RLabel(Roster.Shell, "Title", "PLAYERS", 10, 0, 230, 32, 14)
    Roster.HeaderHit = RButton(Roster.Shell, "OpenRoster", "", 0, 1, 240, function()
        Roster.SetOpen(not Roster.Open)
    end)
    Roster.HeaderHit.BackgroundTransparency = 1
    Roster.HeaderHit.AutoButtonColor = false

    Roster.Toggle = RIconButton(Roster.Shell, "Toggle", "", "chevron-down", 246, 1, 30, function()
        Roster.SetOpen(not Roster.Open)
    end)
    Roster.Toggle.BackgroundTransparency = 1

    Roster.Body = Make("Frame", {
        Name = "Body", Position = UDim2.fromOffset(0, 34), Size = UDim2.fromOffset(280, 428),
        BorderSizePixel = 0, BackgroundTransparency = 0.12,
        BackgroundColor3 = Theme.MainBg, ClipsDescendants = true,
    }, Roster.Shell)
    Instance.new("UICorner", Roster.Body).CornerRadius = UDim.new(0, 6)

    Roster.Search = Make("TextBox", {
        Name = "Search", PlaceholderText = "Search name or @username", Text = "",
        ClearTextOnFocus = false, MultiLine = false, BorderSizePixel = 0,
        Position = UDim2.fromOffset(8, 8), Size = UDim2.new(1, -16, 0, 28),
        Font = Enum.Font.Gotham, TextSize = 13, TextXAlignment = Enum.TextXAlignment.Left,
        BackgroundColor3 = Theme.Inset, TextColor3 = Theme.TextTitle,
        PlaceholderColor3 = Theme.TextMuted,
    }, Roster.Body)
    Instance.new("UICorner", Roster.Search).CornerRadius = UDim.new(0, 7)
    local spad = Instance.new("UIPadding", Roster.Search)
    spad.PaddingLeft = UDim.new(0, 10)
    spad.PaddingRight = UDim.new(0, 10)

    Roster.FilterMarks = {

        Friend = function(uid, row)
            if uid == tostring(LocalPlayer.UserId) then return false end
            if PH.CustomFriends[uid] or PH.TempFriends[uid] then return true end
            if row and row.Friend == true then return true end
            local plr = Players:GetPlayerByUserId(tonumber(uid) or 0)
            return plr ~= nil and PH.FriendCache[plr] == true
        end,
        Girl   = function(uid) return uid ~= tostring(LocalPlayer.UserId) and PH.FemalePlayers[uid] ~= nil end,
        Boy    = function(uid) return uid ~= tostring(LocalPlayer.UserId) and PH.MalePlayers[uid] ~= nil end,
        Hacker = function(uid) return uid ~= tostring(LocalPlayer.UserId) and PH.HackerPlayers[uid] ~= nil end,
        Owner  = function(uid) return uid ~= tostring(LocalPlayer.UserId) and PH.AdminPlayers[uid] ~= nil end,
    }
    Roster.FilterOrder = { "All", "Friend", "Girl", "Boy", "Hacker", "Owner" }

    for index, name in ipairs(Roster.FilterOrder) do
        local filterWidth = math.floor((280 - 19) / 3)
        local col = (index - 1) % 3
        local row = math.floor((index - 1) / 3)
        Roster.Filters[name] = RButton(Roster.Body, name, name,
            8 + col * (filterWidth + 3), 42 + row * 33, filterWidth, function()
                Roster.Filter = name
                Roster.Refresh()
            end)
        Roster.Filters[name].TextSize = 11
    end

    Roster.Scroll = Make("ScrollingFrame", {
        Name = "Rows", Position = UDim2.fromOffset(8, 111), Size = UDim2.new(1, -16, 1, -155),
        BackgroundTransparency = 1, BorderSizePixel = 0, ScrollBarThickness = 3,
        ScrollBarImageColor3 = Theme.AccentLit,
        ScrollingDirection = Enum.ScrollingDirection.Y,
        AutomaticCanvasSize = Enum.AutomaticSize.Y, CanvasSize = UDim2.new(),
    }, Roster.Body)
    local list = Instance.new("UIListLayout", Roster.Scroll)
    list.Padding = UDim.new(0, 2)
    list.SortOrder = Enum.SortOrder.LayoutOrder

    Roster.Empty = RLabel(Roster.Body, "Empty", "", 12, 138, 256, 26, 13)
    Roster.Empty.TextColor3 = Theme.TextMuted

    Roster.Details = Make("ScrollingFrame", {
        Name = "Actions", BackgroundTransparency = 0.04,
        BackgroundColor3 = Theme.MainBg,
        Position = UDim2.fromOffset(-284, 0), Size = UDim2.fromOffset(276, 142), Visible = false,
        BorderSizePixel = 0, ZIndex = 10, ScrollBarThickness = 3,
        ScrollBarImageColor3 = Theme.AccentLit,
        ScrollingDirection = Enum.ScrollingDirection.Y, CanvasSize = UDim2.fromOffset(0, 142),
    }, Roster.Shell)
    Instance.new("UICorner", Roster.Details).CornerRadius = UDim.new(0, 7)

    Roster.SelectedName = RLabel(Roster.Details, "Selected", "", 12, 8, 190, 22, 15)
    Roster.SelectedUsername = RLabel(Roster.Details, "Username", "", 12, 31, 190, 18, 13)
    Roster.SelectedUsername.TextColor3 = Theme.TextMuted
    RIconButton(Roster.Details, "CloseMenu", "", "x", 238, 4, 30, function() Roster.Select(nil) end)

    Roster.RobloxFriend = RIconButton(Roster.Details, "RobloxFriend", "Add friend", "users", 12, 64, 122, function()
        Roster.NativeAction("Friend")
    end)
    Roster.RobloxBlock = RIconButton(Roster.Details, "RobloxBlock", "Block", "shield-alert", 142, 64, 122, function()
        Roster.NativeAction("Block")
    end)
    Roster.ViewButton = RIconButton(Roster.Details, "View", "View", "view", 12, 100, 122, function()
        RosterSpectate.Toggle(Roster.Selected)
        Roster.RefreshSelection()
    end)
    Roster.AvatarButton = RIconButton(Roster.Details, "Inspect", "Avatar", "user", 142, 100, 122, function()
        Roster.NativeAction("Inspect")
    end)

    Roster.StickButton = RIconButton(Roster.Details, "Stick", "Stick", "check", 12, 136, 122, function()
        local target = Roster.Selected
        if not target then return end
        if PH.Sticking_Target == target and PH.Sticking_Distance == -1 then
            PH.Sticking_Target = nil
        else
            PH.Sticking_Target = target
            PH.Sticking_Distance = -1
        end
        Roster.RefreshSelection()
        if UpdatePlayerList then UpdatePlayerList() end
    end)
    Roster.FollowButton = RIconButton(Roster.Details, "Follow", "Follow", "contact", 142, 136, 122, function()
        local target = Roster.Selected
        if not target then return end
        if PH.Follow_Target == target then
            PH.Follow_Target = nil
        else
            PH.Follow_Target = target
        end
        Roster.RefreshSelection()
        if UpdatePlayerList then UpdatePlayerList() end
    end)

    Roster.ActionButtons = { Roster.RobloxFriend, Roster.RobloxBlock,
        Roster.ViewButton, Roster.AvatarButton, Roster.FollowButton, Roster.StickButton }

    local hint = RLabel(Roster.Body, "Hint", "TAB · player actions | resize below", 8, 0, 264, 22, 11)
    hint.TextColor3 = Theme.TextMuted
    hint.Position = UDim2.new(0, 8, 1, -40)

    Roster.ResizeGrip = Make("TextButton", {
        Name = "ResizeHeight", Text = "", AutoButtonColor = false, Active = true,
        BackgroundTransparency = 1, Position = UDim2.new(0, 8, 1, -18), Size = UDim2.new(1, -16, 0, 18),
    }, Roster.Body)
    Roster.ResizeMark = Make("Frame", {
        Name = "Grip", BorderSizePixel = 0, AnchorPoint = Vector2.new(0.5, 0.5),
        Position = UDim2.fromScale(0.5, 0.5), Size = UDim2.fromOffset(36, 3),
    }, Roster.ResizeGrip)
    Instance.new("UICorner", Roster.ResizeMark).CornerRadius = UDim.new(0, 2)
    RWatch(Roster.Conn, Roster.ResizeGrip.InputBegan, Roster.BeginResize)
    RWatch(Roster.Conn, Roster.ResizeGrip.MouseEnter, function()
        Roster.ResizeHovered = true; Roster.PaintResize()
    end)
    RWatch(Roster.Conn, Roster.ResizeGrip.MouseLeave, function()
        Roster.ResizeHovered = false; Roster.PaintResize()
    end)

    Roster.Toast = Make("TextLabel", {
        Name = "Toast", Text = "", Visible = false, BackgroundTransparency = 1,
        AnchorPoint = Vector2.new(0.5, 1), Position = UDim2.new(0.5, 0, 1, -24),
        Size = UDim2.fromOffset(420, 22), Font = Enum.Font.Gotham, TextSize = 12,
        TextColor3 = Theme.TextTitle, TextStrokeTransparency = 0.75,
    }, Roster.Gui)

    RWatch(Roster.Conn, Roster.Gui:GetPropertyChangedSignal("AbsoluteSize"), function()
        Roster.CancelResize(); Roster.Layout()
    end)
    RWatch(Roster.Conn, Roster.Search:GetPropertyChangedSignal("Text"), function()
        Roster.Query = Roster.Search.Text:lower(); Roster.Refresh()
    end)
    RWatch(Roster.Conn, Players.PlayerAdded, Roster.Add)
    RWatch(Roster.Conn, Players.PlayerRemoving, Roster.Remove)
    for _, target in ipairs(Players:GetPlayers()) do Roster.Add(target) end
    Roster.BindRelationshipEvents()
    Roster.Refresh()
    Roster.PaintResize()

    local read, before = pcall(StarterGui.GetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.PlayerList)
    if read and type(before) == "boolean" then Roster.NativeBefore = before end

    Roster.SetOpen(false)
end

function PH.RosterSet(on)
    if on then
        if not Roster.Started then Roster.Start() end
        if Roster.Gui then Roster.Gui.Enabled = true end
        Roster.SetOpen(true)

        pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.PlayerList, false)
    else
        if Roster.Gui then Roster.Gui.Enabled = false end

        local restore = Roster.NativeBefore
        if restore == nil then restore = true end
        pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.PlayerList, restore)
        Roster.NativeBefore = nil
    end
    local g = getgenv and getgenv()
    if g then g.PenguinHub_RosterOn = on == true end
    if PH.RosterRefreshToggle then pcall(PH.RosterRefreshToggle) end
end

function PH.RosterToggleOpen()
    if not Roster.Started then return end
    Roster.SetOpen(not Roster.Open)
end

task.spawn(function()
    task.wait(1.5)
    if not PH.Running then return end
    pcall(PH.RosterSet, true)
end)

function PH.RosterShutdown()
    Roster.Started = false
    Roster.CancelResize()
    Roster.CancelRelationshipRead()
    if Roster.ClickSound then
        pcall(function() Roster.ClickSound:Destroy() end)
        Roster.ClickSound = nil
    end
    if Roster.ToastToken then pcall(task.cancel, Roster.ToastToken); Roster.ToastToken = nil end
    RClear(Roster.Conn)
    local remaining = {}
    for target in pairs(Roster.Rows) do remaining[#remaining + 1] = target end
    for _, target in ipairs(remaining) do Roster.Remove(target) end
    table.clear(Roster.Rows)
    Roster.Count = 0
    if RosterSpectate.Target then RosterSpectate.Restore() end
    CloseGui(Roster.Gui)
    Roster.Gui = nil
    Roster.Selected = nil
    if Roster.NativeBefore ~= nil then
        pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.PlayerList, Roster.NativeBefore)
        Roster.NativeBefore = nil
    else

        pcall(StarterGui.SetCoreGuiEnabled, StarterGui, Enum.CoreGuiType.PlayerList, true)
    end
    local g = getgenv and getgenv()
    if g then g.PenguinHub_RosterOn = false end

    pcall(function() PortCAS:UnbindAction("PenguinHub_RosterKey") end)
end

local function BindToggle(action, key, fn)
    pcall(PortCAS.UnbindAction, PortCAS, action)
    PortCAS:BindActionAtPriority(action, function(_, state)
        if state ~= Enum.UserInputState.Begin then return Enum.ContextActionResult.Pass end
        if PortUIS:GetFocusedTextBox() then return Enum.ContextActionResult.Pass end
        fn()
        return Enum.ContextActionResult.Sink
    end, false, Enum.ContextActionPriority.High.Value, key)
end

local function FlipChatLog()
    local g = getgenv and getgenv()
    local now = not ((g and g.PenguinHub_ChatLogOn) == true)
    PH.ChatLogSet(now)
end

local function FlipRoster()

    PH.RosterToggleOpen()
end

BindToggle("PenguinHub_ChatLogKey", Enum.KeyCode.F2, FlipChatLog)

PortCAS:BindActionAtPriority("PenguinHub_RosterKey", function(_, state)
    if state ~= Enum.UserInputState.Begin then return Enum.ContextActionResult.Pass end
    if PortUIS:GetFocusedTextBox() then return Enum.ContextActionResult.Pass end
    local g = getgenv and getgenv()
    if not ((g and g.PenguinHub_RosterOn) == true) then
        return Enum.ContextActionResult.Pass
    end
    FlipRoster()
    return Enum.ContextActionResult.Sink
end, false, Enum.ContextActionPriority.High.Value + 1, Enum.KeyCode.Tab)

PH.ChatLogFlip = FlipChatLog
PH.RosterFlip = FlipRoster
end)()
