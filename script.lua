-- Monster ESP for Chapter III - Umur Pinjaman (place 113173039633700, Red Lantern Studio)
-- Always-on-top red highlight on every monster rig in the place, plus a small panel
-- with a Monster ESP toggle and an Unload button.
-- Re-executing replaces the previous run. Unload also via getgenv().MonsterESP:Unload()

local CFG = {
	names = {
		Ch3Ghost = true,        -- the ghost that chases you
		Ch3Penampakan = true,   -- apparition container (holds A_Anak / A_Nenek)
		Ch3Anak = true,
		Ch3Nenek = true,
		Ch3Hantu = true,
		Ch3SinemaAYin = true,   -- cinematic-only rigs, harmless to include
		Ch3SinemaNenek = true,
	},
	fill = Color3.fromRGB(255, 40, 60),
	outline = Color3.fromRGB(255, 210, 220),
	fillTransparency = 0.65,
	outlineTransparency = 0,
	refresh = 0.2,
}

local container = (gethui and gethui()) or game:GetService("CoreGui")
local folder = Instance.new("Folder")
folder.Name = "MonsterESP_Highlights"

local gui, toggleBtn, statusLbl

local state = {
	tracks = {},   -- [model] = Highlight
	enabled = true,
	running = false,
	conns = {},
}

local function isMonster(inst)
	return inst:IsA("Model") and CFG.names[inst.Name] == true
end

-- a nested match (Ch3Anak inside Ch3Penampakan) is covered by the parent's highlight
local function hasMonsterAncestor(model)
	local p = model.Parent
	while p and p ~= workspace do
		if isMonster(p) then return true end
		p = p.Parent
	end
	return false
end

local attach

-- Every rig in this place is a direct child of Workspace, and the game's own
-- Ch3Sinema resolves them exactly this way. Walking the whole tree
-- (workspace:GetDescendants) every tick is what made this cost real frames.
local function scan()
	for name in pairs(CFG.names) do
		local m = workspace:FindFirstChild(name)
		if m and m:IsA("Model") and not state.tracks[m] and not hasMonsterAncestor(m) then
			attach(m)
		end
	end
end

function attach(model)
	if state.tracks[model] then return end
	local hl = Instance.new("Highlight")
	hl.Name = "MonsterESP_HL"
	hl.Adornee = model
	hl.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop
	hl.FillColor = CFG.fill
	hl.OutlineColor = CFG.outline
	hl.FillTransparency = CFG.fillTransparency
	hl.OutlineTransparency = CFG.outlineTransparency
	hl.Enabled = state.enabled
	hl.Parent = folder
	state.tracks[model] = hl
end

local function detach(model)
	local hl = state.tracks[model]
	if hl then
		hl:Destroy()
		state.tracks[model] = nil
	end
end

local function clearAll()
	for model in pairs(state.tracks) do detach(model) end
end

local function setEnabled(on)
	state.enabled = on
	for _, hl in pairs(state.tracks) do
		pcall(function() hl.Enabled = on end)
	end
	if toggleBtn then
		toggleBtn.Text = on and "MONSTER ESP  ON" or "MONSTER ESP  OFF"
		toggleBtn.BackgroundColor3 = on and Color3.fromRGB(190, 30, 50) or Color3.fromRGB(60, 60, 68)
	end
	if statusLbl then
		local n = 0
		for _ in pairs(state.tracks) do n = n + 1 end
		statusLbl.Text = on and (n .. " monster rig(s)") or "off"
	end
end

local function tick()
	if not state.enabled then return end
	scan()
	-- drop rigs that left the tree, plus highlights whose adornee was destroyed
	for model, hl in pairs(state.tracks) do
		if model.Parent == nil or hl.Parent == nil then detach(model) end
	end
	if statusLbl then
		local n = 0
		for _ in pairs(state.tracks) do n = n + 1 end
		local txt = n .. " monster rig(s)"
		if statusLbl.Text ~= txt and state.enabled then statusLbl.Text = txt end
	end
end

local function buildUI()
	gui = Instance.new("ScreenGui")
	gui.Name = "MonsterESP_UI"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 999
	gui.Parent = container

	local panel = Instance.new("Frame")
	panel.Name = "Panel"
	panel.Size = UDim2.fromOffset(196, 108)
	panel.Position = UDim2.new(1, -16, 0, 16)
	panel.AnchorPoint = Vector2.new(1, 0)
	panel.BackgroundColor3 = Color3.fromRGB(24, 24, 28)
	panel.BackgroundTransparency = 0.05
	panel.BorderSizePixel = 0
	panel.Active = true
	panel.Draggable = true
	panel.Parent = gui

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 8)
	corner.Parent = panel

	local stroke = Instance.new("UIStroke")
	stroke.Color = Color3.fromRGB(70, 70, 80)
	stroke.Thickness = 1
	stroke.Parent = panel

	local title = Instance.new("TextLabel")
	title.Size = UDim2.new(1, -20, 0, 22)
	title.Position = UDim2.fromOffset(12, 8)
	title.BackgroundTransparency = 1
	title.Font = Enum.Font.GothamBold
	title.TextSize = 13
	title.TextXAlignment = Enum.TextXAlignment.Left
	title.TextColor3 = Color3.fromRGB(235, 235, 240)
	title.Text = "Ch3 Monster ESP"
	title.Parent = panel

	toggleBtn = Instance.new("TextButton")
	toggleBtn.Size = UDim2.new(1, -24, 0, 30)
	toggleBtn.Position = UDim2.fromOffset(12, 34)
	toggleBtn.BackgroundColor3 = Color3.fromRGB(190, 30, 50)
	toggleBtn.BorderSizePixel = 0
	toggleBtn.AutoButtonColor = false
	toggleBtn.Font = Enum.Font.GothamBold
	toggleBtn.TextSize = 13
	toggleBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	toggleBtn.Text = "MONSTER ESP  ON"
	toggleBtn.Parent = panel
	local tc = Instance.new("UICorner")
	tc.CornerRadius = UDim.new(0, 6)
	tc.Parent = toggleBtn

	statusLbl = Instance.new("TextLabel")
	statusLbl.Size = UDim2.new(1, -24, 0, 14)
	statusLbl.Position = UDim2.fromOffset(12, 66)
	statusLbl.BackgroundTransparency = 1
	statusLbl.Font = Enum.Font.Gotham
	statusLbl.TextSize = 11
	statusLbl.TextXAlignment = Enum.TextXAlignment.Left
	statusLbl.TextColor3 = Color3.fromRGB(150, 150, 160)
	statusLbl.Text = "0 monster rig(s)"
	statusLbl.Parent = panel

	local unloadBtn = Instance.new("TextButton")
	unloadBtn.Size = UDim2.new(1, -24, 0, 24)
	unloadBtn.Position = UDim2.fromOffset(12, 78)
	unloadBtn.BackgroundColor3 = Color3.fromRGB(45, 45, 52)
	unloadBtn.BorderSizePixel = 0
	unloadBtn.AutoButtonColor = false
	unloadBtn.Font = Enum.Font.GothamMedium
	unloadBtn.TextSize = 12
	unloadBtn.TextColor3 = Color3.fromRGB(220, 220, 228)
	unloadBtn.Text = "Unload"
	unloadBtn.Parent = panel
	local uc = Instance.new("UICorner")
	uc.CornerRadius = UDim.new(0, 6)
	uc.Parent = unloadBtn

	toggleBtn.MouseButton1Click:Connect(function()
		setEnabled(not state.enabled)
	end)
	toggleBtn.MouseEnter:Connect(function() toggleBtn.BackgroundTransparency = 0.15 end)
	toggleBtn.MouseLeave:Connect(function() toggleBtn.BackgroundTransparency = 0 end)
	unloadBtn.MouseEnter:Connect(function() unloadBtn.BackgroundColor3 = Color3.fromRGB(62, 62, 72) end)
	unloadBtn.MouseLeave:Connect(function() unloadBtn.BackgroundColor3 = Color3.fromRGB(45, 45, 52) end)
	unloadBtn.MouseButton1Click:Connect(function()
		if getgenv().MonsterESP then getgenv().MonsterESP:Unload() end
	end)
end

local function cleanup()
	state.running = false
	for _, c in ipairs(state.conns) do pcall(function() c:Disconnect() end) end
	state.conns = {}
	clearAll()
	if gui then gui:Destroy(); gui = nil end
	folder:Destroy()
end

local api = {}
api.Unload = function()
	cleanup()
	pcall(function() folder:Destroy() end)
	if getgenv().MonsterESP == api then getgenv().MonsterESP = nil end
end
api.SetEnabled = setEnabled
api.Status = function()
	local n = 0
	for _ in pairs(state.tracks) do n = n + 1 end
	return n
end

-- replace a previous run
if getgenv().MonsterESP and getgenv().MonsterESP.Unload then
	pcall(function() getgenv().MonsterESP:Unload() end)
end
getgenv().MonsterESP = api

folder.Parent = container
buildUI()
tick()

state.running = true
task.spawn(function()
	while state.running do
		local ok, err = pcall(tick)
		if not ok then warn("MonsterESP tick: " .. tostring(err)) end
		task.wait(CFG.refresh)
	end
end)

print("Ch3 Monster ESP loaded | targets=" .. api.Status() .. " | unload: getgenv().MonsterESP:Unload() or the Unload button")
