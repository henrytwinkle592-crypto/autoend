local Players = game:GetService("Players")
local GuiService = game:GetService("GuiService")
local UserInputService = game:GetService("UserInputService")
local TweenService = game:GetService("TweenService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

-- Remove an older copy if the loadstring is run twice.
local existing = playerGui:FindFirstChild("AutoEndGui")
if existing then
	existing:Destroy()
end

local CONFIG = {
	-- End teleport
	EndPartName = "ringinner", -- from user: Scan candidate 10/50. Matched case-insensitively.
	-- DERIVED: ringinner matched the scan through its parent's name, so the parent must contain one of these.
	ParentKeywords = { "finish", "win", "goal", "school", "victory", "complete", "end" },
	HeightOffset = 3,           -- studs above the part's top surface when landing
	RetouchLift = 12,           -- studs above the landing spot to hop to first, so the touch is fresh
	RetouchPause = 0.2,         -- seconds to hover before dropping onto the part
	UseTouch = true,            -- also simulate touching the part (executor-only firetouchinterest)
	SpawnDelay = 1,             -- seconds after respawning before Auto teleports
	RepeatInterval = 3,         -- UNTUNED: seconds between Auto teleports while no skip screen is showing

	-- Auto skip
	SkipButtonName = nil,       -- UNKNOWN: exact Name of the skip button. nil = not set yet.
	SkipKeyword = "skip",       -- ASSUMPTION: matched against button Text, Name, and parent names
	UseCornerFallback = true,   -- press a newly appeared button in the bottom-right corner if nothing else matches
	CornerFraction = 0.25,      -- size of the bottom-right corner region, as a fraction of the screen
	PollInterval = 0.25,        -- seconds between UI scans
	RetryInterval = 1.0,        -- seconds before re-pressing if the button is still showing
	ReturnDelay = 0.5,          -- seconds after the skip screen closes before teleporting

	-- Debug
	Debug = true,
	DebugInterval = 5,
	DebugMaxLines = 30,

	-- Staff watch (leave the server when staff is detected)
	StaffGroupId = nil,         -- UNKNOWN: the game's staff group id. nil = use the game's creator group, if it has one.
	StaffMinRank = 100,         -- UNTUNED: group rank (0-255) at or above which a player counts as staff
	StaffUserIds = {},          -- fill in: user ids you know are staff, e.g. { 12345678 }
	StaffNames = {},            -- fill in: usernames you know are staff (case-insensitive)
}

local THEME = {
	Window = Color3.fromRGB(18, 18, 22),
	TitleBar = Color3.fromRGB(22, 22, 27),
	Sidebar = Color3.fromRGB(24, 24, 29),
	Row = Color3.fromRGB(32, 32, 38),
	Selected = Color3.fromRGB(44, 44, 52),
	Border = Color3.fromRGB(48, 48, 56),
	Accent = Color3.fromRGB(0, 170, 255),
	Text = Color3.fromRGB(235, 235, 240),
	SubText = Color3.fromRGB(150, 150, 160),
	ToggleOff = Color3.fromRGB(60, 60, 68),
	Font = Enum.Font.GothamMedium,
	FontBold = Enum.Font.GothamBold,
}

local function log(...)
	if CONFIG.Debug then
		print("[AutoEnd]", ...)
	end
end

local function getRoot()
	local character = player.Character
	return character and character:FindFirstChild("HumanoidRootPart")
end

local function containsAny(name, keywords)
	if type(name) ~= "string" then
		return false
	end
	local lower = string.lower(name)
	for _, keyword in ipairs(keywords) do
		if string.find(lower, keyword, 1, true) then
			return true
		end
	end
	return false
end

-- End teleport ---------------------------------------------------------

local cachedEndPart = nil

local function findEndPart()
	if cachedEndPart and cachedEndPart.Parent and cachedEndPart:IsDescendantOf(workspace) then
		return cachedEndPart
	end
	cachedEndPart = nil

	local root = getRoot()
	local origin = root and root.Position or Vector3.zero
	local target = string.lower(CONFIG.EndPartName)
	local best, bestDist = nil, -1
	local count = 0
	for _, obj in ipairs(workspace:GetDescendants()) do
		if obj:IsA("BasePart")
			and string.lower(obj.Name) == target
			and obj.Parent
			and containsAny(obj.Parent.Name, CONFIG.ParentKeywords) then
			count += 1
			local dist = (obj.Position - origin).Magnitude
			log(("end match: %s | dist %.0f"):format(obj:GetFullName(), dist))
			if dist > bestDist then
				best, bestDist = obj, dist
			end
		end
	end
	if count == 0 then
		warn("[AutoEnd] no " .. CONFIG.EndPartName .. " found under a finish-named parent")
	elseif count > 1 then
		log(("%d end matches, using the farthest: %s"):format(count, best:GetFullName()))
	end
	cachedEndPart = best
	return best
end

local function goTo(part)
	local root = getRoot()
	if not root then
		warn("[AutoEnd] no HumanoidRootPart")
		return false
	end
	if not part or not part.Parent then
		warn("[AutoEnd] end part missing")
		return false
	end

	local landing = part.Position + Vector3.new(0, part.Size.Y / 2 + CONFIG.HeightOffset, 0)

	-- Hop above first so landing is a new touch even if we were already standing on it.
	root.AssemblyLinearVelocity = Vector3.zero
	root.CFrame = CFrame.new(landing + Vector3.new(0, CONFIG.RetouchLift, 0))
	if CONFIG.UseTouch and firetouchinterest then
		pcall(firetouchinterest, root, part, false)
	end
	task.wait(CONFIG.RetouchPause)

	root = getRoot()
	if not root or not part.Parent then
		return false
	end
	root.AssemblyLinearVelocity = Vector3.zero
	root.CFrame = CFrame.new(landing)
	if CONFIG.UseTouch and firetouchinterest then
		pcall(firetouchinterest, root, part, true)
		task.wait()
		pcall(firetouchinterest, root, part, false)
	end
	log("teleported to", part:GetFullName())
	return true
end

local function goToEnd()
	return goTo(findEndPart())
end

-- Invisibility (client-side: only your own screen sees it) --------------

local invisibleEnabled = false
local savedTransparency = setmetatable({}, { __mode = "k" })
local invisConnection = nil

local function hideInstance(obj)
	if obj:IsA("BasePart") or obj:IsA("Decal") then
		if savedTransparency[obj] == nil then
			savedTransparency[obj] = obj.Transparency
		end
		obj.Transparency = 1
	end
end

local function applyInvisible(character)
	if invisConnection then
		invisConnection:Disconnect()
		invisConnection = nil
	end
	if invisibleEnabled then
		if not character then
			return
		end
		for _, obj in ipairs(character:GetDescendants()) do
			hideInstance(obj)
		end
		invisConnection = character.DescendantAdded:Connect(function(obj)
			if invisibleEnabled then
				hideInstance(obj)
			end
		end)
	else
		for obj, original in pairs(savedTransparency) do
			if obj.Parent then
				obj.Transparency = original
			end
		end
		table.clear(savedTransparency)
	end
end

-- Staff watch -----------------------------------------------------------

local staffWatchEnabled = true
local checkedPlayers = setmetatable({}, { __mode = "k" })
local leaving = false

local function leaveGame(reason)
	if leaving then
		return
	end
	leaving = true
	warn("[AutoEnd] staff detected (" .. reason .. "), leaving")
	pcall(function()
		player:Kick("Left the game.")
	end)
end

local function isStaff(other)
	if table.find(CONFIG.StaffUserIds, other.UserId) then
		return true, "listed user id"
	end
	local lowerName = string.lower(other.Name)
	for _, name in ipairs(CONFIG.StaffNames) do
		if string.lower(name) == lowerName then
			return true, "listed name"
		end
	end
	if game.CreatorType == Enum.CreatorType.User and game.CreatorId == other.UserId then
		return true, "game owner"
	end
	local groupId = CONFIG.StaffGroupId
	if not groupId and game.CreatorType == Enum.CreatorType.Group then
		groupId = game.CreatorId
	end
	if groupId and groupId ~= 0 then
		local ok, rank = pcall(other.GetRankInGroup, other, groupId)
		if ok and type(rank) == "number" and rank >= CONFIG.StaffMinRank then
			return true, ("group %d rank %d"):format(groupId, rank)
		end
	end
	return false
end

local function checkPlayer(other)
	if not staffWatchEnabled or other == player or checkedPlayers[other] then
		return
	end
	checkedPlayers[other] = true
	task.spawn(function()
		local staff, why = isStaff(other)
		if staff and staffWatchEnabled then
			leaveGame(other.Name .. ": " .. why)
		end
	end)
end

local function scanForStaff()
	table.clear(checkedPlayers)
	for _, other in ipairs(Players:GetPlayers()) do
		checkPlayer(other)
	end
end

-- Anti idle: stops Roblox's idle kick by sending a tiny input when the idle timer fires.
local antiIdleEnabled = true

player.Idled:Connect(function()
	if not antiIdleEnabled then
		return
	end
	local ok, virtualUser = pcall(function()
		return game:GetService("VirtualUser")
	end)
	if ok and virtualUser then
		pcall(function()
			virtualUser:CaptureController()
			virtualUser:ClickButton2(Vector2.new())
		end)
		log("anti idle: sent input")
	end
end)

Players.PlayerAdded:Connect(checkPlayer)
scanForStaff()

-- UI helpers -----------------------------------------------------------

local function addCorner(parent, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius)
	c.Parent = parent
	return c
end

local function addStroke(parent)
	local s = Instance.new("UIStroke")
	s.Color = THEME.Border
	s.Thickness = 1
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = parent
	return s
end

local function makeDraggable(handle, target)
	local dragging = false
	local dragStart, startPos

	handle.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1
			or input.UserInputType == Enum.UserInputType.Touch then
			dragging = true
			dragStart = input.Position
			startPos = target.Position
			input.Changed:Connect(function()
				if input.UserInputState == Enum.UserInputState.End then
					dragging = false
				end
			end)
		end
	end)

	UserInputService.InputChanged:Connect(function(input)
		if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement
			or input.UserInputType == Enum.UserInputType.Touch) then
			local delta = input.Position - dragStart
			target.Position = UDim2.new(
				startPos.X.Scale, startPos.X.Offset + delta.X,
				startPos.Y.Scale, startPos.Y.Offset + delta.Y
			)
		end
	end)
end

-- UI layout ------------------------------------------------------------

local gui = Instance.new("ScreenGui")
gui.Name = "AutoEndGui"
gui.ResetOnSpawn = false
gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
gui.Parent = playerGui

local openButton = Instance.new("TextButton")
openButton.Name = "OpenButton"
openButton.Size = UDim2.new(0, 40, 0, 40)
openButton.Position = UDim2.new(0, 10, 0, 10)
openButton.BackgroundColor3 = THEME.Window
openButton.AutoButtonColor = true
openButton.Text = "="
openButton.TextColor3 = THEME.Text
openButton.Font = THEME.FontBold
openButton.TextSize = 28
openButton.Parent = gui
addCorner(openButton, 8)
addStroke(openButton)

local window = Instance.new("Frame")
window.Name = "Window"
window.Size = UDim2.new(0, 480, 0, 320)
window.Position = UDim2.new(0.5, -240, 0.5, -160)
window.BackgroundColor3 = THEME.Window
window.Visible = false
window.Parent = gui
addCorner(window, 10)
addStroke(window)

local titleBar = Instance.new("Frame")
titleBar.Name = "TitleBar"
titleBar.Size = UDim2.new(1, 0, 0, 36)
titleBar.BackgroundColor3 = THEME.TitleBar
titleBar.Parent = window
addCorner(titleBar, 10)

local titleCover = Instance.new("Frame") -- squares off the title bar's bottom corners
titleCover.Size = UDim2.new(1, 0, 0, 10)
titleCover.Position = UDim2.new(0, 0, 1, -10)
titleCover.BackgroundColor3 = THEME.TitleBar
titleCover.BorderSizePixel = 0
titleCover.Parent = titleBar

local titleLabel = Instance.new("TextLabel")
titleLabel.Size = UDim2.new(1, -50, 1, 0)
titleLabel.Position = UDim2.new(0, 14, 0, 0)
titleLabel.BackgroundTransparency = 1
titleLabel.Text = "Sheldon Helper"
titleLabel.TextColor3 = THEME.Text
titleLabel.Font = THEME.FontBold
titleLabel.TextSize = 16
titleLabel.TextXAlignment = Enum.TextXAlignment.Left
titleLabel.Parent = titleBar

local closeButton = Instance.new("TextButton")
closeButton.Size = UDim2.new(0, 28, 0, 28)
closeButton.Position = UDim2.new(1, -34, 0.5, -14)
closeButton.BackgroundTransparency = 1
closeButton.Text = "×"
closeButton.TextColor3 = THEME.SubText
closeButton.Font = THEME.FontBold
closeButton.TextSize = 22
closeButton.Parent = titleBar

makeDraggable(titleBar, window)

local sidebar = Instance.new("Frame")
sidebar.Name = "Sidebar"
sidebar.Size = UDim2.new(0, 120, 1, -46)
sidebar.Position = UDim2.new(0, 8, 0, 40)
sidebar.BackgroundColor3 = THEME.Sidebar
sidebar.Parent = window
addCorner(sidebar, 8)

local sidebarPadding = Instance.new("UIPadding")
sidebarPadding.PaddingTop = UDim.new(0, 8)
sidebarPadding.PaddingLeft = UDim.new(0, 6)
sidebarPadding.PaddingRight = UDim.new(0, 6)
sidebarPadding.Parent = sidebar

local sidebarList = Instance.new("UIListLayout")
sidebarList.Padding = UDim.new(0, 4)
sidebarList.SortOrder = Enum.SortOrder.LayoutOrder
sidebarList.Parent = sidebar

local pages = {}
local categoryButtons = {}

local function selectCategory(name)
	for pageName, page in pairs(pages) do
		page.Visible = (pageName == name)
	end
	for buttonName, button in pairs(categoryButtons) do
		local selected = (buttonName == name)
		button.BackgroundTransparency = selected and 0 or 1
		button.TextColor3 = selected and THEME.Text or THEME.SubText
	end
end

local function makePage(name, order)
	local button = Instance.new("TextButton")
	button.Size = UDim2.new(1, 0, 0, 28)
	button.BackgroundColor3 = THEME.Selected
	button.BackgroundTransparency = 1
	button.AutoButtonColor = false
	button.Text = "  " .. name
	button.TextColor3 = THEME.SubText
	button.Font = THEME.Font
	button.TextSize = 14
	button.TextXAlignment = Enum.TextXAlignment.Left
	button.LayoutOrder = order
	button.Parent = sidebar
	addCorner(button, 6)
	categoryButtons[name] = button

	local page = Instance.new("ScrollingFrame")
	page.Name = name .. "Page"
	page.Size = UDim2.new(1, -144, 1, -50)
	page.Position = UDim2.new(0, 136, 0, 42)
	page.BackgroundTransparency = 1
	page.BorderSizePixel = 0
	page.ScrollBarThickness = 4
	page.ScrollBarImageColor3 = THEME.Border
	page.CanvasSize = UDim2.new(0, 0, 0, 0)
	page.AutomaticCanvasSize = Enum.AutomaticSize.Y
	page.Visible = false
	page.Parent = window

	local list = Instance.new("UIListLayout")
	list.Padding = UDim.new(0, 6)
	list.SortOrder = Enum.SortOrder.LayoutOrder
	list.Parent = page

	pages[name] = page
	button.Activated:Connect(function()
		selectCategory(name)
	end)
	return page
end

local rowOrder = 0

local function makeRow(page, text)
	rowOrder += 1
	local row = Instance.new("Frame")
	row.Size = UDim2.new(1, -8, 0, 40)
	row.BackgroundColor3 = THEME.Row
	row.LayoutOrder = rowOrder
	row.Parent = page
	addCorner(row, 6)

	local nameLabel = Instance.new("TextLabel")
	nameLabel.Size = UDim2.new(1, -100, 1, 0)
	nameLabel.Position = UDim2.new(0, 12, 0, 0)
	nameLabel.BackgroundTransparency = 1
	nameLabel.Text = text
	nameLabel.TextColor3 = THEME.Text
	nameLabel.Font = THEME.Font
	nameLabel.TextSize = 14
	nameLabel.TextXAlignment = Enum.TextXAlignment.Left
	nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
	nameLabel.Parent = row

	return row, nameLabel
end

local TOGGLE_TWEEN = TweenInfo.new(0.15, Enum.EasingStyle.Quad, Enum.EasingDirection.Out)

local function addToggle(page, text, initial, onChanged)
	local row = makeRow(page, text)

	local track = Instance.new("TextButton")
	track.Size = UDim2.new(0, 40, 0, 20)
	track.Position = UDim2.new(1, -52, 0.5, -10)
	track.AutoButtonColor = false
	track.Text = ""
	track.Parent = row
	addCorner(track, 10)

	local knob = Instance.new("Frame")
	knob.Size = UDim2.new(0, 16, 0, 16)
	knob.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
	knob.Parent = track
	addCorner(knob, 8)

	local state = initial

	local function render(animate)
		local knobPos = state and UDim2.new(1, -18, 0.5, -8) or UDim2.new(0, 2, 0.5, -8)
		local trackColor = state and THEME.Accent or THEME.ToggleOff
		if animate then
			TweenService:Create(knob, TOGGLE_TWEEN, { Position = knobPos }):Play()
			TweenService:Create(track, TOGGLE_TWEEN, { BackgroundColor3 = trackColor }):Play()
		else
			knob.Position = knobPos
			track.BackgroundColor3 = trackColor
		end
	end

	track.Activated:Connect(function()
		state = not state
		render(true)
		onChanged(state)
	end)

	render(false)
end

local function addAction(page, text, buttonText, onClick)
	local row = makeRow(page, text)

	local button = Instance.new("TextButton")
	button.Size = UDim2.new(0, 72, 0, 26)
	button.Position = UDim2.new(1, -84, 0.5, -13)
	button.BackgroundColor3 = THEME.Accent
	button.Text = buttonText
	button.TextColor3 = Color3.fromRGB(255, 255, 255)
	button.Font = THEME.FontBold
	button.TextSize = 13
	button.Parent = row
	addCorner(button, 6)

	button.Activated:Connect(onClick)
end

local function addStatus(page)
	local _, nameLabel = makeRow(page, "Ready")
	nameLabel.Size = UDim2.new(1, -24, 1, 0)
	nameLabel.TextColor3 = THEME.SubText
	return nameLabel
end

openButton.Activated:Connect(function()
	window.Visible = not window.Visible
end)

closeButton.Activated:Connect(function()
	window.Visible = false
end)

-- Auto skip ------------------------------------------------------------

local function isShown(obj)
	if obj.AbsoluteSize.X <= 0 or obj.AbsoluteSize.Y <= 0 then
		return false
	end
	local node = obj
	while node and node ~= playerGui do
		if node:IsA("GuiObject") and not node.Visible then
			return false
		end
		if node:IsA("LayerCollector") and not node.Enabled then
			return false
		end
		node = node.Parent
	end
	return node == playerGui
end

local function visibleButtons()
	local result = {}
	for _, obj in ipairs(playerGui:GetDescendants()) do
		if obj:IsA("GuiButton") and not obj:IsDescendantOf(gui) and isShown(obj) then
			table.insert(result, obj)
		end
	end
	return result
end

local function matchesSkipKeyword(obj)
	local keywords = { CONFIG.SkipKeyword }
	if containsAny(obj.Name, keywords) then
		return true
	end
	if obj:IsA("TextButton") and containsAny(obj.Text, keywords) then
		return true
	end
	local node = obj.Parent
	for _ = 1, 3 do
		if not node or node == playerGui then
			break
		end
		if containsAny(node.Name, keywords) then
			return true
		end
		node = node.Parent
	end
	return false
end

local function inCorner(obj)
	local camera = workspace.CurrentCamera
	if not camera then
		return false
	end
	local viewport = camera.ViewportSize
	local center = obj.AbsolutePosition + obj.AbsoluteSize / 2
	local edge = 1 - CONFIG.CornerFraction
	return center.X >= viewport.X * edge and center.Y >= viewport.Y * edge
end

local baseline = {}

local function findSkipButton()
	local buttons = visibleButtons()

	if CONFIG.SkipButtonName then
		for _, obj in ipairs(buttons) do
			if obj.Name == CONFIG.SkipButtonName then
				return obj, "name"
			end
		end
	end

	for _, obj in ipairs(buttons) do
		if matchesSkipKeyword(obj) then
			return obj, "keyword"
		end
	end

	if CONFIG.UseCornerFallback then
		for _, obj in ipairs(buttons) do
			if not baseline[obj] and inCorner(obj) then
				return obj, "corner"
			end
		end
	end

	return nil, nil
end

-- getconnections / firesignal / VirtualInputManager clicks are executor-only.
local SIGNALS = { "Activated", "MouseButton1Click", "MouseButton1Down", "MouseButton1Up" }

local function fireConnections(btn)
	if not getconnections then
		return false
	end
	for _, signalName in ipairs(SIGNALS) do
		local ok, conns = pcall(getconnections, btn[signalName])
		if ok and conns and #conns > 0 then
			local fired = false
			for _, conn in ipairs(conns) do
				local okFire = pcall(function()
					if conn.Fire then
						conn:Fire()
					elseif conn.Function then
						conn.Function()
					end
				end)
				fired = fired or okFire
			end
			if fired then
				return true, signalName
			end
		end
	end
	return false
end

local function fireSignal(btn)
	if not firesignal then
		return false
	end
	for _, signalName in ipairs(SIGNALS) do
		if pcall(firesignal, btn[signalName]) then
			return true, signalName
		end
	end
	return false
end

local function virtualClick(btn)
	local okService, vim = pcall(function()
		return game:GetService("VirtualInputManager")
	end)
	if not okService or not vim then
		return false
	end
	local inset = GuiService:GetGuiInset()
	local pos = btn.AbsolutePosition + btn.AbsoluteSize / 2 + inset
	local ok = pcall(function()
		vim:SendMouseButtonEvent(pos.X, pos.Y, 0, true, game, 0)
		task.wait(0.05)
		vim:SendMouseButtonEvent(pos.X, pos.Y, 0, false, game, 0)
	end)
	return ok, "virtual click"
end

local function pressButton(btn)
	local ok, how = fireConnections(btn)
	if ok then
		return true, "getconnections:" .. how
	end
	ok, how = fireSignal(btn)
	if ok then
		return true, "firesignal:" .. how
	end
	ok, how = virtualClick(btn)
	if ok then
		return true, how
	end
	return false, nil
end

local function dumpVisibleButtons()
	local buttons = visibleButtons()
	log(("no skip match; %d visible buttons:"):format(#buttons))
	for i, obj in ipairs(buttons) do
		if i > CONFIG.DebugMaxLines then
			log("... more not shown")
			break
		end
		local text = obj:IsA("TextButton") and obj.Text or "<no text>"
		log(obj.ClassName, obj:GetFullName(), "| Text:", text)
	end
end

-- Wiring ---------------------------------------------------------------

local autoEnabled = false
local busy = false
local currentSkip = nil
local lastPress = 0
local lastDebug = 0
local lastTeleport = 0
local runs = 0
local warnedNoClick = false

local mainPage = makePage("Main", 1)
local settingsPage = makePage("Settings", 2)

local statusLabel -- created below, used by runAndReport

local function setStatus(text)
	if statusLabel then
		statusLabel.Text = text
	end
end

local function runAndReport()
	if busy then
		return
	end
	busy = true
	lastTeleport = os.clock()
	local ok = goToEnd()
	lastTeleport = os.clock()
	busy = false
	if ok then
		runs += 1
		setStatus(("Teleported to end (%d)"):format(runs))
	else
		setStatus("Failed, check output")
	end
end

local function setAuto(on)
	autoEnabled = on
	currentSkip = nil
	if on then
		baseline = {}
		for _, obj in ipairs(visibleButtons()) do
			baseline[obj] = true
		end
		log("auto enabled; ignoring", #visibleButtons(), "buttons already on screen")
		task.spawn(runAndReport)
	else
		setStatus("Ready")
		log("auto disabled")
	end
end

addToggle(mainPage, "Auto Farm End", false, setAuto)
addAction(mainPage, "Go to End", "Go", function()
	task.spawn(runAndReport)
end)
addToggle(mainPage, "Invisible (your screen only)", false, function(on)
	invisibleEnabled = on
	applyInvisible(player.Character)
end)
addToggle(mainPage, "Leave if Staff Joins", staffWatchEnabled, function(on)
	staffWatchEnabled = on
	if on then
		scanForStaff()
	end
end)
addToggle(mainPage, "Anti Idle", antiIdleEnabled, function(on)
	antiIdleEnabled = on
end)
statusLabel = addStatus(mainPage)

addToggle(settingsPage, "Corner Skip Fallback", CONFIG.UseCornerFallback, function(on)
	CONFIG.UseCornerFallback = on
end)
addToggle(settingsPage, "Touch Simulation", CONFIG.UseTouch, function(on)
	CONFIG.UseTouch = on
end)
addToggle(settingsPage, "Debug Output", CONFIG.Debug, function(on)
	CONFIG.Debug = on
end)

selectCategory("Main")

player.CharacterAdded:Connect(function(character)
	if invisibleEnabled then
		applyInvisible(character)
	end
	if not autoEnabled then
		return
	end
	character:WaitForChild("HumanoidRootPart", 10)
	task.wait(CONFIG.SpawnDelay)
	if autoEnabled then
		runAndReport()
	end
end)

-- Main loop runs in its own thread so loadstring(...)() returns immediately.
task.spawn(function()
	while gui.Parent do
		task.wait(CONFIG.PollInterval)
		if autoEnabled then
			local skip, reason = findSkipButton()
			if skip then
				if skip ~= currentSkip then
					currentSkip = skip
					log("found skip button by", reason .. ":", skip:GetFullName())
					setStatus("Skipping...")
				end
				if os.clock() - lastPress >= CONFIG.RetryInterval then
					lastPress = os.clock()
					local pressed, how = pressButton(skip)
					if pressed then
						log("pressed via", how)
					elseif not warnedNoClick then
						warnedNoClick = true
						warn("[AutoEnd] found skip button but no way to press it (no getconnections, firesignal or VirtualInputManager)")
					end
				end
			elseif currentSkip then
				currentSkip = nil
				log("skip screen closed")
				task.wait(CONFIG.ReturnDelay)
				if autoEnabled then
					runAndReport()
				end
			else
				if os.clock() - lastTeleport >= CONFIG.RepeatInterval then
					runAndReport()
				end
				if CONFIG.Debug and os.clock() - lastDebug >= CONFIG.DebugInterval then
					lastDebug = os.clock()
					dumpVisibleButtons()
				end
			end
		end
	end
end)
