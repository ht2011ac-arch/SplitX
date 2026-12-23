local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local UserInputService = game:GetService("UserInputService")
local TextService = game:GetService("TextService")
local CoreGui = game:GetService("CoreGui")
local Camera = workspace.CurrentCamera

local LocalPlayer = Players.LocalPlayer

-- ==========================================
-- STATE (from MYscript.txt)
-- ==========================================
local AimbotEnabled = false
local AimbotTeamCheck = true
local AimbotWallCheck = true
local FovRadius = 120
local TargetPart = "Head"
local Smoothness = 0.25

local TriggerbotEnabled = false
local TriggerbotDelayMs = 80
local LastTriggerFire = 0
local PendingEnemySince = nil

local EspEnabled = false
local EspTeamCheck = true
local EspMaxDistance = 1500
local EspBoxStyle = "Corner"
local EspBoxes = true
local EspBoxFill = false
local EspHeadDot = true
local EspHealthBar = true
local EspHealthText = true
local EspNames = true
local EspDistance = true
local EspTracers = false
local EspTracerOrigin = "Bottom"
local EspHighlight = true
local EspHighlightFillTransp = 0.72
local EspHighlightOutlineTransp = 0.15
local EspColor = Color3.fromRGB(255, 255, 255)
-- UI gradients and single-colour drawings share the same stops.
local stops = {0, 0.30, 0.60, 0.82, 1}
local values = {255, 145, 0, 145, 255}
local function monoColor(t, minimum)
	t = t % 1
	for i = 2, #stops do
		if t <= stops[i] then
			local mix = (t - stops[i-1]) / (stops[i] - stops[i-1])
			local luminosity = (values[i-1] + (values[i] - values[i-1]) * mix) / 255
			local floor = minimum or 0
			local shade = floor + (1 - floor) * luminosity
			return Color3.new(shade, shade, shade)
		end
	end
	return EspColor
end

local FovChangerEnabled = false
local CameraFovValue = 70

local Unloaded = false
local Connections = {}
local liveTweens = {}
local originalFov = {}
local savedCursor = nil
local mouseHeld = false
local function setCrosshairCursor(active)
	if active then
		if savedCursor == nil then savedCursor = UserInputService.MouseIconEnabled end
		if UserInputService.MouseIconEnabled then UserInputService.MouseIconEnabled = false end
	elseif savedCursor ~= nil then
		UserInputService.MouseIconEnabled = savedCursor
		savedCursor = nil
	end
end

local function trackConnection(conn)
	if conn then
		table.insert(Connections, conn)
	end
	return conn
end

-- ==========================================
-- AIMBOT & TRIGGERBOT HELPERS
-- ==========================================
local function getTargetPart(character, mode)
	if not character then return nil end
	if mode == "Head" then
		return character:FindFirstChild("Head")
	elseif mode == "Torso" then
		return character:FindFirstChild("Torso")
			or character:FindFirstChild("UpperTorso")
			or character:FindFirstChild("HumanoidRootPart")
	elseif mode == "HumanoidRootPart" then
		return character:FindFirstChild("HumanoidRootPart")
	end
	return character:FindFirstChild(mode)
end

local function isTeammate(player)
	if not LocalPlayer.Team or not player.Team then return false end
	return LocalPlayer.Team == player.Team
end

local function isTargetVisible(character, targetPart)
	if not character or not targetPart then return false end
	local origin = Camera.CFrame.Position
	local direction = targetPart.Position - origin
	if direction.Magnitude <= 0.001 then return true end

	local exclude = {}
	if LocalPlayer.Character then table.insert(exclude, LocalPlayer.Character) end
	for _, player in ipairs(Players:GetPlayers()) do
		if player ~= LocalPlayer and player.Character and player.Character ~= character then
			table.insert(exclude, player.Character)
		end
	end

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = exclude
	params.IgnoreWater = true

	local result = workspace:Raycast(origin, direction, params)
	if not result then return true end
	return result.Instance:IsDescendantOf(character)
end

local function getClosestTargetInFov()
	local center = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y / 2)
	local closestPart = nil
	local shortestDistance = FovRadius


	for _, player in ipairs(Players:GetPlayers()) do
		if player == LocalPlayer then continue end
		if AimbotTeamCheck and isTeammate(player) then continue end

		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local part = getTargetPart(character, TargetPart)

		if humanoid and humanoid.Health > 0 and part then
			local screenPos, onScreen = Camera:WorldToViewportPoint(part.Position)
			if onScreen and screenPos.Z > 0 then
				local screenVec = Vector2.new(screenPos.X, screenPos.Y)
				local dist = (screenVec - center).Magnitude
				if dist < shortestDistance then
					if not AimbotWallCheck or isTargetVisible(character, part) then
						shortestDistance = dist
						closestPart = part
					end
				end
			end
		end
	end
	return closestPart
end

local function isEnemyUnderCrosshair()
	local center = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y / 2)
	local unitRay = Camera:ViewportPointToRay(center.X, center.Y)

	local params = RaycastParams.new()
	params.FilterType = Enum.RaycastFilterType.Exclude
	params.FilterDescendantsInstances = { LocalPlayer.Character }

	local result = workspace:Raycast(unitRay.Origin, unitRay.Direction * 1000, params)
	if not result or not result.Instance then return false end

	for _, player in ipairs(Players:GetPlayers()) do
		if player == LocalPlayer then continue end
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		if character and humanoid and humanoid.Health > 0 and result.Instance:IsDescendantOf(character) then
			return true
		end
	end
	return false
end

local function firePrimaryMouse()
	if Unloaded then return end
	if typeof(mouse1click) == "function" then
		pcall(mouse1click)
		return
	end
	if typeof(mouse1press) == "function" and typeof(mouse1release) == "function" then
		pcall(function()
			mouse1press()
			mouseHeld = true
			task.wait(0.03)
			if mouseHeld then
				mouseHeld = false
				mouse1release()
			end
		end)
	end
end

-- ==========================================
-- ESP ENGINE
-- ==========================================
local EspObjects = {}

local function newDrawing(className, props)
	if not Drawing then return nil end
	local ok, obj = pcall(function()
		local d = Drawing.new(className)
		for k, v in pairs(props) do d[k] = v end
		return d
	end)
	return ok and obj or nil
end

local function getHighlightParent()
	local ok, parent = pcall(function()
		return gethui and gethui() or CoreGui
	end)
	return (ok and parent) or CoreGui
end

local function createCornerLines()
	local lines = {}
	for _ = 1, 8 do
		table.insert(lines, newDrawing("Line", { Visible = false, Thickness = 1.6, Color = EspColor }))
	end
	return lines
end

local function createEspEntry(player)
	local entry = {
		BoxOutline = newDrawing("Square", { Visible = false, Filled = false, Thickness = 3.2, Color = Color3.new(0, 0, 0) }),
		Box = newDrawing("Square", { Visible = false, Filled = false, Thickness = 1.4, Color = EspColor }),
		BoxFill = newDrawing("Square", { Visible = false, Filled = true, Thickness = 1, Transparency = 0.14, Color = EspColor }),
		Corners = createCornerLines(),
		CornerOutlines = createCornerLines(),
		HeadDotOutline = newDrawing("Circle", { Visible = false, Filled = true, Thickness = 1, Radius = 4.2, Color = Color3.new(0, 0, 0) }),
		HeadDot = newDrawing("Circle", { Visible = false, Filled = true, Thickness = 1, Radius = 2.8, Color = Color3.new(1, 1, 1) }),
		HealthBg = newDrawing("Line", { Visible = false, Thickness = 4.5, Color = Color3.fromRGB(15, 15, 15) }),
		HealthBar = newDrawing("Line", { Visible = false, Thickness = 2.4, Color = Color3.fromRGB(255, 255, 255) }),
		HealthText = newDrawing("Text", { Visible = false, Center = false, Outline = true, Size = 11, Color = Color3.new(1, 1, 1) }),
		NameTag = newDrawing("Text", { Visible = false, Center = true, Outline = true, Size = 13, Color = Color3.new(1, 1, 1) }),
		DistanceTag = newDrawing("Text", { Visible = false, Center = true, Outline = true, Size = 11, Color = Color3.fromRGB(212, 212, 212) }),
		TracerOutline = newDrawing("Line", { Visible = false, Thickness = 2.4, Color = Color3.new(0, 0, 0) }),
		Tracer = newDrawing("Line", { Visible = false, Thickness = 1.15, Color = EspColor }),
		Highlight = nil
	}

	local ok, hl = pcall(function()
		local h = Instance.new("Highlight")
		h.Name = "TopBar_ESP_" .. player.Name
		h.DepthMode = Enum.HighlightOcclusionType.AlwaysOnTop
		h.Enabled = false
		h.Parent = getHighlightParent()
		return h
	end)
	if ok then entry.Highlight = hl end
	EspObjects[player] = entry
end

local function setLinesVisible(lines, visible)
	if not lines then return end
	for _, l in ipairs(lines) do
		if l then pcall(function() l.Visible = visible end) end
	end
end

local function hideEspEntry(entry)
	if not entry then return end
	for key, obj in pairs(entry) do
		if key == "Highlight" then
			if obj then pcall(function() obj.Enabled = false; obj.Adornee = nil end) end
		elseif key == "Corners" or key == "CornerOutlines" then
			setLinesVisible(obj, false)
		elseif obj then
			pcall(function() obj.Visible = false end)
		end
	end
end

local function destroyEspEntry(player)
	local entry = EspObjects[player]
	if not entry then return end
	for key, obj in pairs(entry) do
		if key == "Highlight" then
			if obj then pcall(function() obj:Destroy() end) end
		elseif key == "Corners" or key == "CornerOutlines" then
			if obj then
				for _, l in ipairs(obj) do
					if l then pcall(function() l:Remove() end) end
				end
			end
		elseif obj then
			pcall(function() obj:Remove() end)
		end
	end
	EspObjects[player] = nil
end

local function getCharacterBounds(character)
	local hrp = character:FindFirstChild("HumanoidRootPart")
	local head = character:FindFirstChild("Head")
	if not hrp then return nil end

	local rootPos = hrp.Position
	local topWorld = head and (head.Position + Vector3.new(0, head.Size.Y * 0.65, 0)) or (rootPos + Vector3.new(0, 2.8, 0))
	local bottomWorld = rootPos - Vector3.new(0, 3.2, 0)

	local topScreen, topOn = Camera:WorldToViewportPoint(topWorld)
	local bottomScreen, bottomOn = Camera:WorldToViewportPoint(bottomWorld)
	local rootScreen, rootOn = Camera:WorldToViewportPoint(rootPos)

	if not (topOn or bottomOn or rootOn) or rootScreen.Z <= 0 then return nil end

	local height = math.clamp(math.abs(bottomScreen.Y - topScreen.Y), 10, Camera.ViewportSize.Y * 2)
	local width = height * 0.58
	local centerX = rootScreen.X
	local topY = math.min(topScreen.Y, bottomScreen.Y)

	local headScreen = nil
	if head then
		local hs, hOn = Camera:WorldToViewportPoint(head.Position)
		if hOn and hs.Z > 0 then headScreen = Vector2.new(hs.X, hs.Y) end
	end

	return {
		x = centerX - width / 2,
		y = topY,
		w = width,
		h = height,
		centerX = centerX,
		bottomY = topY + height,
		headScreen = headScreen
	}
end

local function drawCornerBox(entry, b, colors)
	local len = math.clamp(b.w * 0.26, 5, 22)
	local x, y, w, h = b.x, b.y, b.w, b.h
	local segments = {
		{ Vector2.new(x, y), Vector2.new(x + len, y) },
		{ Vector2.new(x, y), Vector2.new(x, y + len) },
		{ Vector2.new(x + w, y), Vector2.new(x + w - len, y) },
		{ Vector2.new(x + w, y), Vector2.new(x + w, y + len) },
		{ Vector2.new(x, y + h), Vector2.new(x + len, y + h) },
		{ Vector2.new(x, y + h), Vector2.new(x, y + h - len) },
		{ Vector2.new(x + w, y + h), Vector2.new(x + w - len, y + h) },
		{ Vector2.new(x + w, y + h), Vector2.new(x + w, y + h - len) }
	}
	for i = 1, 8 do
		local seg = segments[i]
		local outLine = entry.CornerOutlines[i]
		local inLine = entry.Corners[i]
		if outLine then pcall(function() outLine.From = seg[1]; outLine.To = seg[2]; outLine.Visible = true end) end
		if inLine then pcall(function() inLine.From = seg[1]; inLine.To = seg[2]; inLine.Color = colors[math.ceil(i/2)]; inLine.Visible = true end) end
	end
end

local function updateEsp(phase)
	if not EspEnabled or Unloaded then
		for _, entry in pairs(EspObjects) do hideEspEntry(entry) end
		return
	end

	-- Offset the four corners clockwise. Keep small text bright enough to read.
	local t = phase / 360
	local color = monoColor(t)
	local corners = {color, monoColor(t+0.25), monoColor(t+0.75), monoColor(t+0.5)}
	local nameColor = monoColor(t, 0.58)
	local distanceColor = monoColor(t+0.5, 0.58)
	local hpColor = monoColor(t+0.75, 0.58)
	local localRoot = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
	local originPos = localRoot and localRoot.Position or Camera.CFrame.Position

	local tracerStart
	if EspTracerOrigin == "Center" then
		tracerStart = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y / 2)
	elseif EspTracerOrigin == "Top" then
		tracerStart = Vector2.new(Camera.ViewportSize.X / 2, 0)
	else
		tracerStart = Vector2.new(Camera.ViewportSize.X / 2, Camera.ViewportSize.Y)
	end

	for player, entry in pairs(EspObjects) do
		local character = player.Character
		local humanoid = character and character:FindFirstChildOfClass("Humanoid")
		local hrp = character and character:FindFirstChild("HumanoidRootPart")

		if not character or not humanoid or humanoid.Health <= 0 or not hrp then
			hideEspEntry(entry); continue
		end

		local teammate = isTeammate(player)
		if EspTeamCheck and teammate then hideEspEntry(entry); continue end

		local distance = (hrp.Position - originPos).Magnitude
		if distance > EspMaxDistance then hideEspEntry(entry); continue end


		if entry.Highlight then
			pcall(function()
				entry.Highlight.Adornee = character
				entry.Highlight.FillColor = color
				entry.Highlight.OutlineColor = corners[4]
				entry.Highlight.FillTransparency = EspHighlightFillTransp
				entry.Highlight.OutlineTransparency = EspHighlightOutlineTransp
				entry.Highlight.Enabled = EspHighlight
			end)
		end

		local b = getCharacterBounds(character)
		if not b then
			for key, obj in pairs(entry) do
				if key == "Highlight" then continue
				elseif key == "Corners" or key == "CornerOutlines" then setLinesVisible(obj, false)
				elseif obj then pcall(function() obj.Visible = false end) end
			end
			continue
		end

		if entry.BoxFill then
			pcall(function()
				entry.BoxFill.Size = Vector2.new(b.w, b.h)
				entry.BoxFill.Position = Vector2.new(b.x, b.y)
				entry.BoxFill.Color = color
				entry.BoxFill.Visible = EspBoxes and EspBoxFill
			end)
		end

		if EspBoxes and EspBoxStyle == "Full" then
			setLinesVisible(entry.Corners, false)
			setLinesVisible(entry.CornerOutlines, false)
			if entry.Box and entry.BoxOutline then
				pcall(function()
					entry.BoxOutline.Size = Vector2.new(b.w, b.h)
					entry.BoxOutline.Position = Vector2.new(b.x, b.y)
					entry.BoxOutline.Visible = true
					entry.Box.Size = Vector2.new(b.w, b.h)
					entry.Box.Position = Vector2.new(b.x, b.y)
					entry.Box.Color = color
					entry.Box.Visible = true
				end)
			end
		elseif EspBoxes and EspBoxStyle == "Corner" then
			if entry.Box then pcall(function() entry.Box.Visible = false end) end
			if entry.BoxOutline then pcall(function() entry.BoxOutline.Visible = false end) end
			drawCornerBox(entry, b, corners)
		else
			if entry.Box then pcall(function() entry.Box.Visible = false end) end
			if entry.BoxOutline then pcall(function() entry.BoxOutline.Visible = false end) end
			setLinesVisible(entry.Corners, false)
			setLinesVisible(entry.CornerOutlines, false)
		end

		if entry.HeadDot and entry.HeadDotOutline then
			local showDot = EspHeadDot and b.headScreen ~= nil
			pcall(function()
				entry.HeadDotOutline.Visible = showDot
				entry.HeadDot.Visible = showDot
				if showDot then
					entry.HeadDotOutline.Position = b.headScreen
					entry.HeadDot.Position = b.headScreen
					entry.HeadDot.Color = corners[2]
				end
			end)
		end

		local hpRatio = math.clamp(humanoid.Health / math.max(humanoid.MaxHealth, 1), 0, 1)
		if entry.HealthBar and entry.HealthBg then
			local barX = b.x - 6
			local barTop = b.y + (b.h * (1 - hpRatio))
			pcall(function()
				entry.HealthBg.From = Vector2.new(barX, b.y)
				entry.HealthBg.To = Vector2.new(barX, b.bottomY)
				entry.HealthBg.Visible = EspHealthBar
				entry.HealthBar.From = Vector2.new(barX, barTop)
				entry.HealthBar.To = Vector2.new(barX, b.bottomY)
				entry.HealthBar.Color = hpColor
				entry.HealthBar.Visible = EspHealthBar
			end)
		end

		if entry.HealthText then
			pcall(function()
				entry.HealthText.Text = tostring(math.floor(humanoid.Health))
				entry.HealthText.Position = Vector2.new(b.x - 30, b.y - 2)
				entry.HealthText.Color = hpColor
				entry.HealthText.Visible = EspHealthBar and EspHealthText
			end)
		end

		if entry.NameTag then
			pcall(function()
				entry.NameTag.Text = player.DisplayName ~= "" and player.DisplayName or player.Name
				entry.NameTag.Position = Vector2.new(b.centerX, b.y - 17)
				entry.NameTag.Color = nameColor
				entry.NameTag.Visible = EspNames
			end)
		end

		if entry.DistanceTag then
			pcall(function()
				entry.DistanceTag.Text = string.format("%dm", math.floor(distance))
				entry.DistanceTag.Position = Vector2.new(b.centerX, b.bottomY + 3)
				entry.DistanceTag.Color = distanceColor
				entry.DistanceTag.Visible = EspDistance
			end)
		end

		if entry.Tracer and entry.TracerOutline then
			local targetVec = Vector2.new(b.centerX, b.bottomY)
			pcall(function()
				entry.TracerOutline.From = tracerStart
				entry.TracerOutline.To = targetVec
				entry.TracerOutline.Visible = EspTracers
				entry.Tracer.From = tracerStart
				entry.Tracer.To = targetVec
				entry.Tracer.Color = color
				entry.Tracer.Visible = EspTracers
			end)
		end
	end
end

for _, player in ipairs(Players:GetPlayers()) do
	if player ~= LocalPlayer then createEspEntry(player) end
end
trackConnection(Players.PlayerAdded:Connect(function(player)
	if Unloaded then return end
	if player ~= LocalPlayer then createEspEntry(player) end
end))
trackConnection(Players.PlayerRemoving:Connect(function(player)
	destroyEspEntry(player)
end))

-- ==========================================
-- TOP BAR GUI (70, 90, 120 + monochrome タイプ + chevron)
-- ==========================================
local function getGuiParent()
	local ok, parent = pcall(function() return gethui and gethui() or CoreGui end)
	return (ok and parent) or LocalPlayer:WaitForChild("PlayerGui")
end

local ScreenGui = Instance.new("ScreenGui")
ScreenGui.Name = "FovTypeBar"
ScreenGui.ResetOnSpawn = false
ScreenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
ScreenGui.Parent = getGuiParent()

local BarFrame = Instance.new("Frame")
BarFrame.Name = "TopBar"
BarFrame.AnchorPoint = Vector2.new(0.5, 0)
BarFrame.Position = UDim2.new(0.5, 0, 0, 10)
BarFrame.Size = UDim2.new(0, 0, 0, 40)
BarFrame.AutomaticSize = Enum.AutomaticSize.X
BarFrame.BackgroundTransparency = 1
BarFrame.Parent = ScreenGui

local Layout = Instance.new("UIListLayout")
Layout.FillDirection = Enum.FillDirection.Horizontal
Layout.HorizontalAlignment = Enum.HorizontalAlignment.Center
Layout.VerticalAlignment = Enum.VerticalAlignment.Center
Layout.SortOrder = Enum.SortOrder.LayoutOrder
Layout.Padding = UDim.new(0, 14)
Layout.Parent = BarFrame

local BarGradients = {}

local function makeWhiteGreyBlackGradient()
	local points = {}
	for i, stop in ipairs(stops) do
		local v = values[i]
		points[i] = ColorSequenceKeypoint.new(stop, Color3.fromRGB(v, v, v))
	end
	return ColorSequence.new(points)
end

local barPalette = makeWhiteGreyBlackGradient()
local function addBarGradient(parent)
	local gradient = Instance.new("UIGradient")
	gradient.Color = barPalette
	gradient.Parent = parent
	table.insert(BarGradients, gradient)
end

local function styleFovButton(parent)
	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 1.2
	stroke.Color = Color3.new(0, 0, 0)
	stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	stroke.Parent = parent

	addBarGradient(parent)
	return stroke
end

local FovStrokes = {}

local function applyFov(camera)
	if Unloaded or not camera then return end
	if originalFov[camera] == nil then originalFov[camera] = camera.FieldOfView end
	camera.FieldOfView = CameraFovValue
end

local function setCameraFovPreset(val)
	if Unloaded then return end
	CameraFovValue = val
	FovChangerEnabled = true
	applyFov(workspace.CurrentCamera)

	for preset, stroke in pairs(FovStrokes) do
		stroke.Thickness = (preset == val) and 2 or 1.2
	end
end

local fovPresets = { 70, 90, 120 }
for index, fovVal in ipairs(fovPresets) do
	local labelStr = tostring(fovVal)
	local bounds = TextService:GetTextSize(labelStr, 26, Enum.Font.GothamBlack, Vector2.new(200, 40))

	local btn = Instance.new("TextButton")
	btn.Name = "Fov_" .. fovVal
	btn.LayoutOrder = index
	btn.Size = UDim2.new(0, bounds.X + 6, 0, 36)
	btn.BackgroundTransparency = 1
	btn.BorderSizePixel = 0
	btn.Text = labelStr
	btn.Font = Enum.Font.GothamBlack
	btn.TextSize = 26
	btn.TextColor3 = Color3.new(1, 1, 1)
	btn.AutoButtonColor = false
	btn.Parent = BarFrame

	FovStrokes[fovVal] = styleFovButton(btn)

	btn.MouseButton1Click:Connect(function()
		setCameraFovPreset(fovVal)
	end)
end

local TypeBox = Instance.new("TextBox")
TypeBox.Name = "TypeBox"
TypeBox.LayoutOrder = #fovPresets + 1
TypeBox.Size = UDim2.new(0, 0, 0, 34)
TypeBox.AutomaticSize = Enum.AutomaticSize.X
TypeBox.BackgroundTransparency = 1
TypeBox.BorderSizePixel = 0
TypeBox.ClearTextOnFocus = false
TypeBox.Text = "タイプ"
TypeBox.PlaceholderColor3 = Color3.new(1, 1, 1)
TypeBox.PlaceholderText = "タイプ"
TypeBox.Font = Enum.Font.GothamBold
TypeBox.TextSize = 20
TypeBox.TextColor3 = Color3.fromRGB(255, 255, 255)
TypeBox.TextXAlignment = Enum.TextXAlignment.Left
TypeBox.Parent = BarFrame

local TypePad = Instance.new("UIPadding")
TypePad.PaddingLeft = UDim.new(0, 2)
TypePad.PaddingRight = UDim.new(0, 2)
TypePad.Parent = TypeBox

addBarGradient(TypeBox)

local TypeStroke = Instance.new("UIStroke")
TypeStroke.Thickness = 1.2
TypeStroke.Color = Color3.fromRGB(0, 0, 0)
TypeStroke.Parent = TypeBox

local ArrowButton = Instance.new("TextButton")
ArrowButton.Name = "CmdArrow"
ArrowButton.LayoutOrder = #fovPresets + 2
ArrowButton.Size = UDim2.new(0, 22, 0, 28)
ArrowButton.BackgroundTransparency = 1
ArrowButton.BorderSizePixel = 0
ArrowButton.Text = ""
ArrowButton.AutoButtonColor = false
ArrowButton.Parent = BarFrame

local chevLeft = Instance.new("Frame")
chevLeft.AnchorPoint = Vector2.new(0.5, 0.5)
chevLeft.Position = UDim2.new(0.36, 0, 0.5, 0)
chevLeft.Size = UDim2.new(0, 9, 0, 2)
chevLeft.Rotation = 42
chevLeft.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
chevLeft.BorderSizePixel = 0
chevLeft.Parent = ArrowButton
addBarGradient(chevLeft)

local chevRight = Instance.new("Frame")
chevRight.AnchorPoint = Vector2.new(0.5, 0.5)
chevRight.Position = UDim2.new(0.64, 0, 0.5, 0)
chevRight.Size = UDim2.new(0, 9, 0, 2)
chevRight.Rotation = -42
chevRight.BackgroundColor3 = Color3.fromRGB(255, 255, 255)
chevRight.BorderSizePixel = 0
chevRight.Parent = ArrowButton
addBarGradient(chevRight)

-- ==========================================
-- SPLIT X
-- ==========================================
local view = Instance.new("ScreenGui")
view.Name = "SplitXViewport"
view.ResetOnSpawn = false
view.IgnoreGuiInset = true
view.ScreenInsets = Enum.ScreenInsets.None
view.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
view.Parent = ScreenGui.Parent

local px, dim = UDim2.fromOffset, UDim2.new
local white, black = Color3.new(1, 1, 1), Color3.new(0, 0, 0)
local function makeUI(kind, parent, fields)
	local obj = Instance.new(kind)
	for key, value in pairs(fields) do obj[key] = value end
	obj.Parent = parent
	return obj
end

-- Optional Roblox audio ID for the custom mix, if uploaded to your experience.
local CREDIT_AUDIO_ID = ""
local CREDIT_VOLUME = 0.65
local function prepareCreditSound(root)
	local function sound(name, id, volume, pitch)
		return makeUI("Sound", root, {
			Name = name, SoundId = id, Looped = false,
			Volume = CREDIT_VOLUME * volume, PlaybackSpeed = pitch,
		})
	end
	local id = tostring(CREDIT_AUDIO_ID):match("^%d+$")
	local source = id and ("rbxassetid://" .. id)
	if not source and type(getcustomasset) == "function" and type(isfile) == "function" then
		local ok, uri = pcall(function()
			if isfile("Yrujn-Credit.wav") then return getcustomasset("Yrujn-Credit.wav") end
		end)
		if ok and type(uri) == "string" and uri ~= "" then source = uri end
	end
	local mix = source and sound("CreditMix", source, 1, 1)
	local whoosh = sound("CreditWhoosh", "rbxassetid://9120711836", 0.46, 1.22)
	local ping = sound("CreditChime", "rbxassetid://12221990", 0.32, 1.1)
	local waited, started, usingMix, playedAir, playedPing = 0, false, false, false, false
	return function(dt, time)
		if not started then
			waited = waited + dt
			local ready = (mix and mix.IsLoaded) or (not mix and whoosh.IsLoaded and ping.IsLoaded)
			if not ready and waited < 0.45 then return false end
			started = true
			if mix and mix.IsLoaded then usingMix = pcall(function() mix:Play() end) end
		end
		if not usingMix then
			if not playedAir and time < 0.65 and whoosh.IsLoaded then
				playedAir = true
				whoosh.TimePosition = time * whoosh.PlaybackSpeed
				whoosh:Play()
			end
			if not playedPing and time >= 0.85 and time < 1.1 and ping.IsLoaded then
				playedPing = true
				ping:Play()
			end
			ping.Volume = CREDIT_VOLUME * 0.32 * math.clamp((2.8 - time) / 0.5, 0, 1)
		end
		return true
	end
end

-- One-time credit, driven by the existing animation clock.
local function createCreditIntro()
	local credit = "Creds To @yrujn On TikTok"
	local root = makeUI("Frame", view, {
		Name = "CreditIntro", BackgroundTransparency = 1, ZIndex = 12,
		AnchorPoint = Vector2.new(0.5, 0.5), Position = dim(0.5, 0, 0.5, 0),
		Size = dim(0.90, 0, 0.22, 0),
	})
	makeUI("UISizeConstraint", root, {MaxSize = Vector2.new(620, 76)})
	local function layer(name, color, depth, offset)
		return makeUI("TextLabel", root, {
			Name = name, BackgroundTransparency = 1, ZIndex = depth,
			AnchorPoint = Vector2.new(0.5, 0.5), Position = dim(0.5, 0, 0.5, offset),
			Size = dim(0.22, 0, 0.22, 0), Text = credit, Font = Enum.Font.GothamBold,
			TextScaled = true, TextWrapped = false, TextColor3 = color, TextTransparency = 1,
		})
	end
	local shadow = layer("Shadow", black, 1, 2)
	local label = layer("Credit", white, 2, 0)
	local edge = makeUI("UIStroke", label, {
		ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual,
		Color = Color3.fromRGB(190, 190, 190), Thickness = 0.95, Transparency = 1,
	})
	local gradient = makeUI("UIGradient", label, {Color = barPalette})
	local syncAudio = prepareCreditSound(root)
	local elapsed = 0
	local function smooth(x)
		x = math.clamp(x, 0, 1)
		return x * x * (3 - 2 * x)
	end
	return function(dt, phase)
		if not syncAudio(dt, elapsed + dt) then return true end
		elapsed = elapsed + dt
		if elapsed >= 2.8 then
			root:Destroy()
			return false
		end
		local size = 0.22 + 0.78 * (1 - (1 - math.min(elapsed / 0.85, 1)) ^ 3)
		local opacity = smooth(elapsed / 0.18) * (1 - smooth((elapsed - 2.3) / 0.5))
		label.Size = dim(size, 0, size, 0)
		shadow.Size = label.Size
		label.TextTransparency = 1 - opacity
		shadow.TextTransparency = 1 - opacity * 0.72
		edge.Transparency = 1 - opacity * 0.74
		gradient.Rotation = phase
		return true
	end
end
local updateCredit = createCreditIntro()

-- Four independent arms. The open centre stays fixed when the viewport changes.
local cross = makeUI("Frame",view,{
	Name="SplitX", AnchorPoint=Vector2.new(0.5,0.5), Position=dim(0.5,0,0.5,0),
	Size=px(0,0), BackgroundTransparency=1, Visible=false, ZIndex=8,
})
local arms = {}
for i=1,4 do
	local angle = 45 + (i-1)*90
	local arm = makeUI("Frame",cross,{
		Name="Arm"..i, AnchorPoint=Vector2.new(0.5,0.5), Size=px(12,3),
		Rotation=angle, BorderSizePixel=0, BackgroundColor3=white,
	})
	makeUI("UICorner",arm,{CornerRadius=UDim.new(0,1.5)})
	makeUI("UIStroke",arm,{Thickness=1, Color=black, Transparency=0.1})
	local gradient = makeUI("UIGradient",arm,{Color=barPalette})
	arms[i] = {node=arm, gradient=gradient, baseAngle=angle}
end
local SPIN_SECONDS = 2.8
local pulse, tight, spin = 0, 0, 0
local function moveX(dt, holding, phase)
	cross.Visible = AimbotEnabled
	setCrosshairCursor(AimbotEnabled)
	if not AimbotEnabled then
		pulse, tight, spin = 0, 0, 0
		return
	end
	spin = (spin + dt * 360 / SPIN_SECONDS) % 360
	pulse = (pulse + dt*math.pi*2/1.4) % (2*math.pi)
	tight = tight + ((holding and 1 or 0)-tight)*(1-math.exp(-14*dt))
	local gap = 8 - 4*tight + (3 - 2*tight)*math.sin(pulse)
	local length = 12 + 2*tight
	local radius = gap + length/2
	for _, arm in ipairs(arms) do
		arm.node.Size = px(length,3)
		local angle = (arm.baseAngle + spin) % 360
		local radians = math.rad(angle)
		arm.node.Rotation = angle
		arm.node.Position = px(radius * math.cos(radians), radius * math.sin(radians))
		arm.gradient.Rotation = phase
	end
end

local menuVisible=false
local CommandCatalog = {
	{cmd="aimbot",desc="Split X  /  hold right-click"},
	{cmd="esp",desc="Player markers"},
	{cmd="triggerbot",desc="Auto-fire on crosshair"},
	{cmd="Unload",desc="Close and restore settings"},
}
local function buildCommandPanel(onPick)
	local TweenService = game:GetService("TweenService")
	local rgb, px, dim = Color3.fromRGB, UDim2.fromOffset, UDim2.new
	local function grey(v) return rgb(v,v,v) end
	local ink, muted, accent = grey(245), grey(188), grey(255)
	local bold, normal = Enum.Font.GothamBold, Enum.Font.Gotham

	local function make(kind, parent, props)
		local node = Instance.new(kind)
		for key, value in pairs(props) do node[key] = value end
		node.Parent = parent
		return node
	end
	local function round(node, size)
		make("UICorner", node, {CornerRadius = UDim.new(0, size)})
	end
	local function outline(node, color)
		return make("UIStroke", node, {Color = color, Thickness = 1, ApplyStrokeMode = Enum.ApplyStrokeMode.Border})
	end
	local function rect(parent, pos, size, color, radius)
		local node = make("Frame", parent, {Position=pos, Size=size, BackgroundColor3=color, BorderSizePixel=0})
		if radius then round(node, radius) end
		return node
	end
	local function label(parent, value, pos, size, font, height, color)
		return make("TextLabel", parent, {
			Position=pos, Size=size, BackgroundTransparency=1, Text=value, Font=font,
			TextSize=height, TextColor3=color, TextXAlignment=Enum.TextXAlignment.Left,
		})
	end
	local function button(parent, name, pos, size)
		return make("TextButton", parent, {
			Name=name, Position=pos, Size=size, Text="", AutoButtonColor=false,
			BackgroundTransparency=1, BorderSizePixel=0,
		})
	end
	local function animate(object, time, goal)
		local tween = TweenService:Create(object, TweenInfo.new(time, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), goal)
		liveTweens[tween] = true
		tween.Completed:Once(function() liveTweens[tween] = nil end)
		tween:Play()
		return tween
	end

	-- Use the full black-to-white range on details. Keep text bright on dark surfaces.
	local chrome = barPalette
	local function tones(light, mid, dark)
		return ColorSequence.new({
			ColorSequenceKeypoint.new(0, grey(light)),
			ColorSequenceKeypoint.new(0.30, grey(mid)),
			ColorSequenceKeypoint.new(0.60, grey(dark)),
			ColorSequenceKeypoint.new(0.82, grey(mid)),
			ColorSequenceKeypoint.new(1, grey(light)),
		})
	end
	local silver = tones(255,211,145)
	local lettering = tones(255,234,199)
	local hover = tones(255,173,105)
	local gradients = {}
	local function shine(node, palette)
		local g = make("UIGradient", node, {Color=palette})
		table.insert(gradients, g)
	end

	local panel = make("CanvasGroup", ScreenGui, {
		Name="CommandPanel", AnchorPoint=Vector2.new(0.5,0), Position=dim(0.5,0,0,48),
		Size=dim(1,-24,1,-72), BackgroundColor3=grey(0), BorderSizePixel=0,
		Visible=false, GroupTransparency=1, ZIndex=5,
	})
	make("UISizeConstraint", panel, {MaxSize=Vector2.new(388,262)})
	round(panel, 16)
	shine(outline(panel, grey(195)), chrome)
	local surface = rect(panel, px(0,0), dim(1,0,1,0), grey(25), 16)
	surface.Name = "Graphite"
	surface.ZIndex = 0
	shine(surface, tones(255,145,55))

	local title = label(panel, "コマンド", px(16,12), px(0,32), bold, 20, accent)
	title.Name = "Header"
	title.AutomaticSize = Enum.AutomaticSize.X
	shine(title, silver)
	local count = label(panel, "", px(110,12), dim(1,-162,0,32), normal, 12, muted)
	local function alignCount()
		local x = 30 + title.AbsoluteSize.X
		count.Position = px(x,12)
		count.Size = dim(1,-x-52,0,32)
	end
	title:GetPropertyChangedSignal("AbsoluteSize"):Connect(alignCount)
	alignCount()
	shine(count, lettering)
	local close = button(panel, "Close", dim(1,-45,0,11), px(34,34))
	round(close, 9)
	close.BackgroundColor3 = grey(50)
	for _, angle in ipairs({45,-45}) do
		local line = rect(close, dim(0.5,0,0.5,0), px(15,2), muted, 1)
		line.AnchorPoint = Vector2.new(0.5,0.5)
		line.Rotation = angle
		shine(line, silver)
	end
	close.MouseEnter:Connect(function() animate(close,0.12,{BackgroundTransparency=0}) end)
	close.MouseLeave:Connect(function() animate(close,0.12,{BackgroundTransparency=1}) end)

	local field = rect(panel, px(15,55), dim(1,-30,0,36), grey(32), 10)
	local edge = outline(field, grey(96))
	shine(edge, hover)
	local glass = rect(field, px(13,11), px(11,11), muted, 6)
	glass.BackgroundTransparency = 1
	outline(glass, muted).Thickness = 1.6
	rect(field, px(22,22), px(6,2), muted, 1).Rotation = 45
	local search = make("TextBox", field, {
		Name="Filter", Position=px(36,0), Size=dim(1,-46,1,0), BackgroundTransparency=1,
		Font=Enum.Font.GothamMedium, TextSize=13, Text="", TextColor3=ink,
		PlaceholderText="Search commands", PlaceholderColor3=grey(172),
		TextXAlignment=Enum.TextXAlignment.Left, ClearTextOnFocus=false, MultiLine=false,
	})
	shine(search, lettering)
	search.Focused:Connect(function() animate(edge,0.14,{Color=accent}) end)
	search.FocusLost:Connect(function() animate(edge,0.14,{Color=grey(96)}) end)

	local scroll = make("ScrollingFrame", panel, {
		Name="CommandList", Position=px(9,101), Size=dim(1,-15,1,-113), BackgroundTransparency=1,
		BorderSizePixel=0, ScrollBarThickness=3, ScrollBarImageColor3=grey(138),
		ScrollingDirection=Enum.ScrollingDirection.Y, CanvasSize=px(0,0), ClipsDescendants=true,
	})
	local layout = make("UIListLayout", scroll, {SortOrder=Enum.SortOrder.LayoutOrder})
	local function resizeCanvas()
		scroll.CanvasSize = px(0, layout.AbsoluteContentSize.Y + 3)
	end
	layout:GetPropertyChangedSignal("AbsoluteContentSize"):Connect(resizeCanvas)
	local empty = label(panel, "No matching commands", px(0,101), dim(1,0,1,-113), normal, 14, muted)
	empty.TextXAlignment = Enum.TextXAlignment.Center
	shine(empty, lettering)

	local open, transition = false, 0
	local rows = {}
	local function show(value)
		if Unloaded then return end
		open = value
		menuVisible=value
		transition = transition + 1
		local current = transition
		panel.Visible = true
		if open then
			search.Text = ""
			scroll.CanvasPosition = Vector2.new(0,0)
			for _, entry in ipairs(rows) do entry.highlight(false, true) end
		elseif search:IsFocused() then
			search:ReleaseFocus(false)
		end
		local duration = open and 0.18 or 0.12
		animate(ArrowButton, duration, {Rotation=open and 180 or 0})
		local motion = animate(panel, duration, {
			Position=dim(0.5,0,0,open and 56 or 48), GroupTransparency=open and 0 or 1,
		})
		if not open then
			motion.Completed:Once(function()
				if not Unloaded and transition == current then panel.Visible = false end
			end)
		end
	end

	for i, item in ipairs(CommandCatalog) do
		local name=item.cmd
		local row = button(scroll, "Cmd_"..i, px(0,0), dim(1,-9,0,36))
		row.LayoutOrder = i*2
		row.BackgroundColor3 = grey(53)
		round(row, 8)
		shine(row, hover)
		local command = label(row, name, px(10,0), dim(0,101,1,0), Enum.Font.GothamMedium, 14, ink)
		shine(command, lettering)
		local description = label(row, item.desc, px(115,0), dim(1,-128,1,0), normal, 12, muted)
		description.TextWrapped = true
		shine(description, lettering)
		local mark = rect(row, dim(1,-9,0.5,-6), px(3,12), accent, 2)
		mark.BackgroundTransparency = 1
		shine(mark, silver)
		local function highlight(active, instant)
			local alpha = active and 0 or 1
			local color = active and accent or ink
			if instant then
				row.BackgroundTransparency = alpha
				command.TextColor3 = color
				mark.BackgroundTransparency = alpha
			else
				animate(row,0.11,{BackgroundTransparency=alpha})
				animate(command,0.11,{TextColor3=color})
				animate(mark,0.11,{BackgroundTransparency=alpha})
			end
		end
		row.MouseEnter:Connect(function() highlight(true) end)
		row.MouseLeave:Connect(function() highlight(false) end)
		row.Activated:Connect(function()
			if not open then return end
			show(false)
			onPick(item.cmd)
		end)
		table.insert(rows, {row=row, highlight=highlight, key=(name.." "..item.desc):lower()})
	end
	local function filter()
		local query = search.Text:lower():match("^%s*(.-)%s*$")
		local matches = 0
		for _, entry in ipairs(rows) do
			local hit = entry.key:find(query,1,true) ~= nil
			entry.row.Visible = hit
			if hit then
				matches = matches + 1
			end
		end
		empty.Visible = matches == 0
		count.Text = tostring(matches)..(matches == 1 and " command" or " commands")
		scroll.CanvasPosition = Vector2.new(0,0)
		resizeCanvas()
	end
	search:GetPropertyChangedSignal("Text"):Connect(filter)
	filter()
	ArrowButton.Activated:Connect(function() show(not open) end)
	close.Activated:Connect(function() show(false) end)
	return function(phase)
		if not panel.Visible then return end
		for _, gradient in ipairs(gradients) do
			gradient.Rotation = phase
		end
	end
end

local japanese={aimbot="エイムボット", esp="透視", triggerbot="トリガーボット", unload="解除"}
local english={}
for en,jp in pairs(japanese) do english[jp]=en end
local rotateCommandPanel=buildCommandPanel(function(raw)
	if Unloaded then return end
	TypeBox:CaptureFocus()
	TypeBox.Text=raw
	TypeBox.CursorPosition=#raw+1
end)

local function makeToggleHint(name, key)
	local toggleHint = Instance.new("TextLabel")
	toggleHint.Name = name .. "ToggleHint"
	toggleHint.AnchorPoint = Vector2.new(0, 1)
	toggleHint.Position = UDim2.new(0, 16, 1, -16)
	toggleHint.Size = UDim2.fromOffset(0, 26)
	toggleHint.AutomaticSize = Enum.AutomaticSize.X
	toggleHint.BackgroundTransparency = 1
	toggleHint.Text = name .. " Toggle Key = " .. key
	toggleHint.TextColor3 = Color3.new(1, 1, 1)
	toggleHint.TextXAlignment = Enum.TextXAlignment.Left
	toggleHint.Font = Enum.Font.GothamBold
	toggleHint.TextSize = 17
	toggleHint.Visible = false
	toggleHint.Parent = ScreenGui
	addBarGradient(toggleHint)
	local hintOutline = Instance.new("UIStroke")
	hintOutline.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
	hintOutline.Thickness = 1.2
	hintOutline.Color = Color3.new(0, 0, 0)
	hintOutline.Parent = toggleHint
	return toggleHint
end

local toggleHints = {
	makeToggleHint("Aimbot", "N"),
	makeToggleHint("Esp", "M"),
	makeToggleHint("Triggerbot", "B"),
}

local function refreshToggleHints()
	local states = {AimbotEnabled, EspEnabled, TriggerbotEnabled}
	local offset = 16
	for i = #toggleHints, 1, -1 do
		local label = toggleHints[i]
		label.Visible = states[i]
		if states[i] then
			label.Position = UDim2.new(0, 16, 1, -offset)
			offset = offset + 27
		end
	end
end

local StatusLabel = Instance.new("TextLabel")
StatusLabel.AnchorPoint = Vector2.new(0.5, 0)
StatusLabel.Position = UDim2.new(0.5, 0, 0, 50)
StatusLabel.Size = UDim2.new(0, 420, 0, 20)
StatusLabel.BackgroundTransparency = 1
StatusLabel.Text = ""
StatusLabel.Font = Enum.Font.GothamBold
StatusLabel.TextSize = 13
StatusLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
StatusLabel.Parent = ScreenGui
addBarGradient(StatusLabel)

local StatusStroke = Instance.new("UIStroke")
StatusStroke.Thickness = 1.2
StatusStroke.Color = Color3.fromRGB(0, 0, 0)
StatusStroke.Parent = StatusLabel

local statusToken = 0
local statusTimer
local function notify(msg)
	if Unloaded then return end
	statusToken += 1
	local token = statusToken
	StatusLabel.Text = msg
	if statusTimer then pcall(task.cancel, statusTimer) end
	statusTimer = task.delay(2.2, function()
		statusTimer = nil
		if not Unloaded and statusToken == token then
			StatusLabel.Text = ""
		end
	end)
end

local function unloadScript(destroying)
	if Unloaded then return end
	Unloaded = true
	updateCredit = nil
	setCrosshairCursor(false)
	if mouseHeld then
		mouseHeld = false
		pcall(mouse1release)
	end
	PendingEnemySince = nil
	if statusTimer then pcall(task.cancel, statusTimer) statusTimer = nil end
	for tween in pairs(liveTweens) do
		pcall(function() tween:Cancel() end)
	end
	table.clear(liveTweens)

	for _, conn in ipairs(Connections) do
		pcall(function() conn:Disconnect() end)
	end
	table.clear(Connections)

	AimbotEnabled = false
	TriggerbotEnabled = false
	EspEnabled = false
	FovChangerEnabled = false
	for camera, value in pairs(originalFov) do
		pcall(function() camera.FieldOfView = value end)
	end
	table.clear(originalFov)

	for player in pairs(EspObjects) do
		destroyEspEntry(player)
	end
	table.clear(EspObjects)

	if destroying ~= view then view:Destroy() end
	if destroying ~= ScreenGui then ScreenGui:Destroy() end
	table.clear(arms)
	table.clear(BarGradients)
	table.clear(FovStrokes)
end

-- ==========================================
-- FEATURE COMMAND PARSER (MYscript.txt)
-- ==========================================
trackConnection(ScreenGui.Destroying:Connect(function() unloadScript(ScreenGui) end))
trackConnection(view.Destroying:Connect(function() unloadScript(view) end))

local function runFeatureCommand(raw)
	if Unloaded then return end
	local cmd = raw:match("^%s*(.-)%s*$"):lower()
	cmd = english[cmd] or cmd
	local state
	if cmd == "unload" then
		unloadScript()
		return
	elseif cmd == "aimbot" then
		AimbotEnabled = not AimbotEnabled
		state = AimbotEnabled
		moveX(0, false, 0)
	elseif cmd == "esp" then
		EspEnabled = not EspEnabled
		state = EspEnabled
		if not EspEnabled then
			for _, entry in pairs(EspObjects) do hideEspEntry(entry) end
		end
	elseif cmd == "triggerbot" then
		TriggerbotEnabled = not TriggerbotEnabled
		PendingEnemySince = nil
		state = TriggerbotEnabled
	else
		notify("Use aimbot, esp, triggerbot or Unload")
		return
	end
	refreshToggleHints()
	notify(cmd .. ": " .. (state and "ON" or "OFF"))
end

local toggleCommands = {
	[Enum.KeyCode.N] = "aimbot",
	[Enum.KeyCode.M] = "esp",
	[Enum.KeyCode.B] = "triggerbot",
}
trackConnection(UserInputService.InputBegan:Connect(function(input, processed)
	if Unloaded or processed then return end
	local cmd = toggleCommands[input.KeyCode]
	if not cmd or UserInputService:GetFocusedTextBox() then return end
	runFeatureCommand(cmd)
end))

TypeBox.Focused:Connect(function()
	if TypeBox.Text=="タイプ" or english[TypeBox.Text] then TypeBox.Text="" end
end)
TypeBox.FocusLost:Connect(function(enter)
	if Unloaded then return end
	local raw=TypeBox.Text:match("^%s*(.-)%s*$")
	if raw=="" or raw=="タイプ" then TypeBox.Text="タイプ" return end
	if enter then runFeatureCommand(raw) end
	if Unloaded then return end
	TypeBox.Text=japanese[raw:lower()] or raw
end)

-- ==========================================
-- MAIN LOOP
-- ==========================================
local rainbowPhase = 0

trackConnection(RunService.RenderStepped:Connect(function(dt)
	if Unloaded then return end
	Camera = workspace.CurrentCamera
	if not Camera then return end
	if FovChangerEnabled then applyFov(Camera) end
	local typing = menuVisible or UserInputService:GetFocusedTextBox() ~= nil
	local holding = not typing and UserInputService:IsMouseButtonPressed(Enum.UserInputType.MouseButton2)

	rainbowPhase = (rainbowPhase + dt * 65) % 360
	for _, grad in ipairs(BarGradients) do
		grad.Rotation = rainbowPhase
	end
	if updateCredit and not updateCredit(dt, rainbowPhase) then updateCredit = nil end
	rotateCommandPanel(rainbowPhase)

	moveX(dt, holding, rainbowPhase)
	updateEsp(rainbowPhase)
	if typing then
		PendingEnemySince = nil
		return
	end
	if AimbotEnabled and holding then
		local target = getClosestTargetInFov()
		if target then
			local desiredCFrame = CFrame.lookAt(Camera.CFrame.Position, target.Position)
			Camera.CFrame = Camera.CFrame:Lerp(desiredCFrame, math.clamp(Smoothness, 0.05, 1))
		end
	end

	if TriggerbotEnabled then
		local now = os.clock()
		if isEnemyUnderCrosshair() then
			if not PendingEnemySince then PendingEnemySince = now end
			local delaySec = TriggerbotDelayMs / 1000
			if (now - PendingEnemySince) >= delaySec and (now - LastTriggerFire) >= 0.08 then
				LastTriggerFire = now
				PendingEnemySince = nil
				task.spawn(firePrimaryMouse)
			end
		else
			PendingEnemySince = nil
		end
	end
end))
