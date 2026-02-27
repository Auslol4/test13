--[[
	SpiderManPrototype.server.lua
	Place in ServerScriptService.

	A single ServerScript that initializes a "Spider-Man" style open-world
	prototype with:
		1. Procedural 10x10 city grid generation
		2. Client-side web-swing controller injection
		3. Wall-run mechanics
		4. /subway fast-travel chat command
]]

----------------------------------------------------------------------
-- CONFIGURATION
----------------------------------------------------------------------
local GRID_SIZE        = 10          -- 10x10 city blocks
local BLOCK_SPACING    = 400         -- studs between block centers
local MIN_BUILDINGS    = 1           -- min buildings per block
local MAX_BUILDINGS    = 4           -- max buildings per block
local MIN_HEIGHT       = 50          -- min building height (studs)
local MAX_HEIGHT       = 300         -- max building height (studs)
local MIN_WIDTH        = 30          -- min building footprint axis
local MAX_WIDTH        = 80          -- max building footprint axis
local GROUND_Y         = 0           -- ground plane Y
local SPAWN_Y          = 5           -- player spawn height

----------------------------------------------------------------------
-- SERVICES
----------------------------------------------------------------------
local Players            = game:GetService("Players")
local ReplicatedStorage  = game:GetService("ReplicatedStorage")

----------------------------------------------------------------------
-- HELPERS
----------------------------------------------------------------------
local rng = Random.new()

-- Muted color palette for buildings
local function randomMutedColor(): Color3
	local h = rng:NextNumber(0, 1)
	local s = rng:NextNumber(0.05, 0.25)
	local v = rng:NextNumber(0.3, 0.7)
	return Color3.fromHSV(h, s, v)
end

local function randomMaterial(): Enum.Material
	if rng:NextNumber() > 0.5 then
		return Enum.Material.Concrete
	else
		return Enum.Material.Glass
	end
end

----------------------------------------------------------------------
-- PART 1: PROCEDURAL CITY GENERATION
----------------------------------------------------------------------
local cityFolder = Instance.new("Folder")
cityFolder.Name = "CityBlocks"
cityFolder.Parent = workspace

-- Named areas for /subway fast travel (mapped to grid coords)
local areaMap: {[string]: Vector3} = {}

-- Pre-build all parts in a table then parent them in bulk
local partsToPlace: {Part} = {}
local cframesToPlace: {CFrame} = {}

for gx = 1, GRID_SIZE do
	for gz = 1, GRID_SIZE do
		local blockCenterX = (gx - 1) * BLOCK_SPACING
		local blockCenterZ = (gz - 1) * BLOCK_SPACING

		-- Register area name (e.g. "A1" through "J10")
		local areaName = string.char(64 + gx) .. tostring(gz)
		areaMap[string.lower(areaName)] = Vector3.new(blockCenterX, SPAWN_Y, blockCenterZ)

		local numBuildings = rng:NextInteger(MIN_BUILDINGS, MAX_BUILDINGS)

		for _ = 1, numBuildings do
			local width  = rng:NextInteger(MIN_WIDTH, MAX_WIDTH)
			local depth  = rng:NextInteger(MIN_WIDTH, MAX_WIDTH)
			local height = rng:NextInteger(MIN_HEIGHT, MAX_HEIGHT)

			local offsetX = rng:NextNumber(-BLOCK_SPACING * 0.35, BLOCK_SPACING * 0.35)
			local offsetZ = rng:NextNumber(-BLOCK_SPACING * 0.35, BLOCK_SPACING * 0.35)

			local part = Instance.new("Part")
			part.Name     = "Building"
			part.Anchored = true
			part.Size     = Vector3.new(width, height, depth)
			part.Material = randomMaterial()
			part.Color    = randomMutedColor()
			part.TopSurface    = Enum.SurfaceType.Smooth
			part.BottomSurface = Enum.SurfaceType.Smooth

			local cf = CFrame.new(
				blockCenterX + offsetX,
				GROUND_Y + height / 2,
				blockCenterZ + offsetZ
			)

			table.insert(partsToPlace, part)
			table.insert(cframesToPlace, cf)
		end
	end
end

-- Use workspace:BulkMoveTo for performant placement
-- Parent all parts first, then bulk-move
for _, part in partsToPlace do
	part.Parent = cityFolder
end

workspace:BulkMoveTo(partsToPlace, cframesToPlace, Enum.BulkMoveMode.FireCFrameChanged)

print("[SpiderMan] City generated:", #partsToPlace, "buildings across", GRID_SIZE * GRID_SIZE, "blocks")

----------------------------------------------------------------------
-- GROUND PLANE
----------------------------------------------------------------------
do
	local totalSpan = GRID_SIZE * BLOCK_SPACING
	local ground = Instance.new("Part")
	ground.Name       = "GroundPlane"
	ground.Anchored   = true
	ground.Size       = Vector3.new(totalSpan + 200, 2, totalSpan + 200)
	ground.Position   = Vector3.new(totalSpan / 2 - BLOCK_SPACING / 2, GROUND_Y - 1, totalSpan / 2 - BLOCK_SPACING / 2)
	ground.Material   = Enum.Material.Asphalt
	ground.Color      = Color3.fromRGB(60, 60, 60)
	ground.TopSurface = Enum.SurfaceType.Smooth
	ground.Parent     = workspace
end

----------------------------------------------------------------------
-- PART 4 (SUBWAY) AREA MAP -> STORE FOR CLIENT ACCESS
----------------------------------------------------------------------
-- Serialize area map into a StringValue so the server chat command can use it
-- (kept server-side for the chat command handler)

----------------------------------------------------------------------
-- PART 2: CLIENT CONTROLLER INJECTION (LocalScript as long string)
----------------------------------------------------------------------
local CLIENT_SCRIPT_SOURCE = [==[
--[[
	SpiderMan Client Controller
	Injected into each player's PlayerGui by the server.
	Handles: Web-swing (E / Mouse1), Wall-run detection
]]

local Players              = game:GetService("Players")
local RunService           = game:GetService("RunService")
local ContextActionService = game:GetService("ContextActionService")
local UserInputService     = game:GetService("UserInputService")

local player    = Players.LocalPlayer
local camera    = workspace.CurrentCamera

----------------------------------------------------------------------
-- UTILITY
----------------------------------------------------------------------
local function getCharacter()
	return player.Character or player.CharacterAdded:Wait()
end

local function getHRP()
	local char = getCharacter()
	return char:FindFirstChild("HumanoidRootPart")
end

local function getHumanoid()
	local char = getCharacter()
	return char:FindFirstChildOfClass("Humanoid")
end

----------------------------------------------------------------------
-- SWING STATE
----------------------------------------------------------------------
local isSwinging   = false
local ropeInstance  = nil :: RopeConstraint?
local attachHit    = nil :: Attachment?
local attachHand   = nil :: Attachment?
local swingForce   = nil :: LinearVelocity?
local SWING_SPEED  = 120
local ROPE_LENGTH  = 150
local MAX_SWING_DIST = 500

local function cleanupSwing()
	if ropeInstance then ropeInstance:Destroy() end
	if attachHit   then attachHit:Destroy()   end
	if attachHand  then attachHand:Destroy()  end
	if swingForce  then swingForce:Destroy()  end
	ropeInstance = nil
	attachHit    = nil
	attachHand   = nil
	swingForce   = nil
	isSwinging   = false
end

local function startSwing()
	local hrp = getHRP()
	if not hrp then return end

	-- Raycast toward camera look direction, biased upward
	local origin    = hrp.Position
	local lookDir   = camera.CFrame.LookVector
	local swingDir  = (lookDir + Vector3.new(0, 0.6, 0)).Unit

	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Include
	local cityFolder = workspace:FindFirstChild("CityBlocks")
	if cityFolder then
		rayParams.FilterDescendantsInstances = {cityFolder}
	end

	local result = workspace:Raycast(origin, swingDir * MAX_SWING_DIST, rayParams)
	if not result then
		-- Try a broader sweep: straight up
		result = workspace:Raycast(origin, Vector3.new(lookDir.X * 0.3, 1, lookDir.Z * 0.3).Unit * MAX_SWING_DIST, rayParams)
	end
	if not result then return end

	-- Cleanup any previous swing
	cleanupSwing()
	isSwinging = true

	-- Attachment on the building at hit point
	attachHit = Instance.new("Attachment")
	attachHit.WorldPosition = result.Position
	attachHit.Parent = result.Instance

	-- Attachment on the player hand (offset from HRP)
	attachHand = Instance.new("Attachment")
	attachHand.Position = Vector3.new(1, 0.5, 0) -- right hand offset
	attachHand.Parent = hrp

	-- Rope constraint
	ropeInstance = Instance.new("RopeConstraint")
	ropeInstance.Attachment0 = attachHand
	ropeInstance.Attachment1 = attachHit
	ropeInstance.Length      = math.min((result.Position - origin).Magnitude, ROPE_LENGTH)
	ropeInstance.Restitution = 0.3
	ropeInstance.Visible     = true
	ropeInstance.Color       = BrickColor.new("White")
	ropeInstance.Thickness   = 0.15
	ropeInstance.Parent      = hrp

	-- Apply forward + upward momentum via LinearVelocity
	swingForce = Instance.new("LinearVelocity")
	swingForce.Attachment0        = attachHand
	swingForce.MaxForce           = 30000
	swingForce.RelativeTo         = Enum.ActuatorRelativeTo.World
	swingForce.VelocityConstraintMode = Enum.VelocityConstraintMode.Vector
	swingForce.VectorVelocity     = (hrp.CFrame.LookVector * SWING_SPEED) + Vector3.new(0, SWING_SPEED * 0.5, 0)
	swingForce.Parent             = hrp

	-- Auto-release after a short duration
	task.delay(1.8, function()
		if isSwinging then
			cleanupSwing()
			-- Give a small upward boost on release
			local currentHrp = getHRP()
			if currentHrp then
				currentHrp.AssemblyLinearVelocity = currentHrp.AssemblyLinearVelocity + Vector3.new(0, 40, 0)
			end
		end
	end)
end

local function onSwingAction(actionName, inputState, _inputObj)
	if inputState == Enum.UserInputState.Begin then
		if isSwinging then
			cleanupSwing()
			-- Momentum boost on manual release
			local hrp = getHRP()
			if hrp then
				hrp.AssemblyLinearVelocity = hrp.AssemblyLinearVelocity + Vector3.new(0, 30, 0)
			end
		else
			startSwing()
		end
	end
end

-- Bind E key and MouseButton1
ContextActionService:BindAction(
	"WebSwing",
	onSwingAction,
	true, -- create touch button
	Enum.KeyCode.E,
	Enum.UserInputType.MouseButton1
)

----------------------------------------------------------------------
-- WALL RUN
----------------------------------------------------------------------
local isWallRunning    = false
local wallRunConnection = nil :: RBXScriptConnection?
local originalGravity  = workspace.Gravity

local function checkWallRun()
	local hrp = getHRP()
	local humanoid = getHumanoid()
	if not hrp or not humanoid then return end

	-- Only check when the player is in the air or near a wall
	local rayParams = RaycastParams.new()
	rayParams.FilterType = Enum.RaycastFilterType.Exclude
	rayParams.FilterDescendantsInstances = {getCharacter()}

	-- Cast rays in the move direction and to the sides
	local directions = {
		hrp.CFrame.LookVector,
		hrp.CFrame.RightVector,
		-hrp.CFrame.RightVector,
	}

	local wallHit = false
	local wallNormal = Vector3.zero

	for _, dir in directions do
		local result = workspace:Raycast(hrp.Position, dir * 4, rayParams)
		if result then
			-- Check if surface is vertical (normal is roughly horizontal)
			local dot = math.abs(result.Normal:Dot(Vector3.new(0, 1, 0)))
			if dot < 0.3 then
				wallHit = true
				wallNormal = result.Normal
				break
			end
		end
	end

	if wallHit and not humanoid.FloorMaterial ~= Enum.Material.Air then
		-- Player is near a vertical surface while in the air
		if not isWallRunning then
			isWallRunning = true
			-- Reduce gravity effect for this player by setting velocity
		end
		-- Counteract gravity by applying upward velocity
		local moveDir = humanoid.MoveDirection
		if moveDir.Magnitude > 0 then
			hrp.AssemblyLinearVelocity = Vector3.new(
				hrp.AssemblyLinearVelocity.X,
				math.max(hrp.AssemblyLinearVelocity.Y, 30), -- climb upward
				hrp.AssemblyLinearVelocity.Z
			)
		else
			-- Slow descent / stick to wall
			hrp.AssemblyLinearVelocity = Vector3.new(
				hrp.AssemblyLinearVelocity.X,
				math.max(hrp.AssemblyLinearVelocity.Y, -5),
				hrp.AssemblyLinearVelocity.Z
			)
		end
	else
		if isWallRunning then
			isWallRunning = false
		end
	end
end

-- Run wall-check every frame
RunService.Heartbeat:Connect(checkWallRun)

----------------------------------------------------------------------
-- CLEANUP ON CHARACTER RESPAWN
----------------------------------------------------------------------
player.CharacterAdded:Connect(function()
	cleanupSwing()
	isWallRunning = false
end)

print("[SpiderMan] Client controller loaded for", player.Name)
]==]

----------------------------------------------------------------------
-- INJECT CLIENT SCRIPT ON PLAYER JOIN
----------------------------------------------------------------------
local function onPlayerAdded(player: Player)
	-- Wait for PlayerGui to be available
	local playerGui = player:WaitForChild("PlayerGui", 10)
	if not playerGui then
		warn("[SpiderMan] Could not find PlayerGui for", player.Name)
		return
	end

	local localScript = Instance.new("LocalScript")
	localScript.Name   = "SpiderManController"
	localScript.Source = CLIENT_SCRIPT_SOURCE
	localScript.Parent = playerGui

	print("[SpiderMan] Injected controller for", player.Name)
end

Players.PlayerAdded:Connect(onPlayerAdded)

-- Handle players that joined before the script ran
for _, player in Players:GetPlayers() do
	task.spawn(onPlayerAdded, player)
end

----------------------------------------------------------------------
-- PART 3: FAST TRAVEL (/subway command)
----------------------------------------------------------------------
local function onPlayerChatted(player: Player, message: string)
	local lower = string.lower(message)
	local command, areaName = string.match(lower, "^/subway%s+(.+)$")

	-- command captures the full argument; use it as area name
	if not command then return end

	local destination = areaMap[command]
	if not destination then
		-- Try to find a partial match
		for name, pos in areaMap do
			if string.find(name, command, 1, true) then
				destination = pos
				break
			end
		end
	end

	if not destination then
		-- Notify player of invalid area
		-- Use a simple hint since we are server-side
		local hint = Instance.new("Hint")
		hint.Text = "Unknown area. Available: A1-J10 (e.g. /subway a1, /subway e5)"
		hint.Parent = player:FindFirstChild("PlayerGui")
		task.delay(3, function()
			if hint and hint.Parent then hint:Destroy() end
		end)
		return
	end

	-- Teleport the player
	local character = player.Character
	if not character then return end
	local hrp = character:FindFirstChild("HumanoidRootPart")
	if not hrp then return end

	-- Add a small random offset so repeated teleports don't stack players
	local offset = Vector3.new(
		math.random(-20, 20),
		0,
		math.random(-20, 20)
	)

	hrp.CFrame = CFrame.new(destination + offset + Vector3.new(0, 5, 0))
	print("[SpiderMan]", player.Name, "fast-traveled to", command)
end

-- Listen to chat for all current and future players
local function bindChat(player: Player)
	player.Chatted:Connect(function(msg)
		onPlayerChatted(player, msg)
	end)
end

Players.PlayerAdded:Connect(bindChat)
for _, player in Players:GetPlayers() do
	task.spawn(bindChat, player)
end

----------------------------------------------------------------------
-- DONE
----------------------------------------------------------------------
print("[SpiderMan] Server prototype initialized successfully")
print("[SpiderMan] Area codes: A1 through J10 (use /subway <code> to travel)")
