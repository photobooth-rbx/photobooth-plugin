--[[
	Instructions:
		1. Copy this template to the StarterGui and make sure its Action script is enabled.
		2. Create a folder in the workspace named "FitToFrameTargets" and put all the models you want to capture in it.
		   Anchor the models so that they don't move during the playtest.
		3. Hide everything that is not in the target folder so that it is not visible in the workspace. Your character
		   still needs something to stand on, so make the floor transparent instead of removing it.
		4. Resize the "CaptureFrame" to your desired dimensions.
		5. Make any rotational adjustments to the targets as the camera will have identity rotation when taking the captures.
		6. Start a playtest and press the CAPTURE_KEY.
		7. Stop the playtest. Your captures will be in a timestamped folder under the StarterGui.
		8. Remove this template from the StarterGui before publishing your game.

	CAPTURE_KEY
		> The key that starts the capture during a playtest.

	UNIFORM_SCALE
		> If you have some capture targets that are larger than others you may want to use a consistent camera distance so
		> that all targets are captured showing their relative size to each other.

	CAPTURE_DELAY
		> This represents how much time to delay once the capture target is about to be captured. This can be useful
		> when your targets have particles that need time to emit before capturing.
--]]

local CAPTURE_KEY = Enum.KeyCode.K
local UNIFORM_SCALE = false
local CAPTURE_DELAY = 1

local Players = game:GetService("Players")
local StarterGui = game:GetService("StarterGui")
local ServerStorage = game:GetService("ServerStorage")
local UserInputService = game:GetService("UserInputService")

ServerStorage:WaitForChild("Photobooth"):WaitForChild("Bindings")
local Photobooth = require(ServerStorage.Photobooth.Bindings)

local frame = script.Parent:WaitForChild("CaptureFrame") :: Frame

-- Helpers

local function getTargetFolder()
	-- we need streaming turned off so that we can move models in/out of the workspace very quickly.
	assert(not workspace.StreamingEnabled, "Cannot capture with streaming enabled turned on")

	assert(
		frame.AnchorPoint == Vector2.new(0.5, 0.5) and frame.Position == UDim2.fromScale(0.5, 0.5),
		"CaptureFrame must be in the center of the screen."
	)

	return assert(workspace:FindFirstChild("FitToFrameTargets") :: Folder?, "No target folder found!")
end

-- Capture

local function captureTargets(folder: Folder)
	local camera = workspace.CurrentCamera :: Camera
	local viewportSize = camera.ViewportSize

	-- figure out the rect we're capturing and some math values we'll need to fit inside it
	local rect = Photobooth.rect.fromGuiObject(frame)
	local aspect = rect.Width / rect.Height
	local scaleY = rect.Height / viewportSize.Y
	local scaledFov2 = math.atan(math.tan(math.rad(camera.FieldOfView / 2)) * scaleY)
	local sinFov2 = math.sin(scaledFov2 * math.min(1, aspect))

	local maxRadius = 0
	local radiusByChild = {}
	for _, child in folder:GetChildren() do
		local model = Instance.new("Model")
		model.Parent = folder --- same reason here and below
		child.Parent = model

		-- measure the radius as hypotenuse / 2 of the bounding box facing the camera
		local _, boundSize = model:GetBoundingBox()
		local radius = boundSize.Magnitude / 2

		maxRadius = math.max(maxRadius, radius)
		radiusByChild[child] = radius

		child.Parent = folder
		model:Destroy()
	end

	local outputFolder = Instance.new("Folder")
	for _, child in folder:GetChildren() do
		local model = Instance.new("Model")
		model.Parent = workspace
		child.Parent = model

		local centerCF = model:GetPivot()
		local rotationCF = centerCF.Rotation
		model:PivotTo(rotationCF)

		-- adjust the camera such that model is contained in the rect
		local radius = if UNIFORM_SCALE then maxRadius else radiusByChild[child]
		camera.CFrame = CFrame.fromEulerAnglesYXZ(0, math.pi, 0) * CFrame.new(0, 0, radius / sinFov2)

		-- let the camera render since we just changed our scene
		Photobooth.yieldUntilNextFrame()

		-- use photobooth to capture
		local result = Photobooth.captureViewport({
			rect = rect,
			type = "NoSkybox",
			delay = CAPTURE_DELAY,
		})

		model:PivotTo(centerCF)
		child.Parent = folder
		model:Destroy()

		assert(result, "Capture failed!")
		result.Name = child.Name
		result.Parent = outputFolder
	end

	return outputFolder
end

local function capture()
	local folder = getTargetFolder()
	local camera = workspace.CurrentCamera :: Camera
	local character = (Players.LocalPlayer :: Player).Character

	local prevCameraCFrame = camera.CFrame
	local prevCameraType = camera.CameraType
	local prevCharacterParent = character and character.Parent

	camera.CameraType = Enum.CameraType.Scriptable
	--- we can't really unparent to nill here because studo's undo history seems to mishandles an instance that is parented
	--- to nil and then put back, undoing would also delete the folder anyway.
	folder.Parent = ServerStorage
	if character then
		character.Parent = nil
	end

	local success, result = pcall(captureTargets, folder)

	if character then
		character.Parent = prevCharacterParent
	end
	folder.Parent = workspace
	camera.CFrame = prevCameraCFrame
	camera.CameraType = prevCameraType

	if not success then
		error(result, 0)
	end

	return result
end

local isCapturing = false
UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed or isCapturing or input.KeyCode ~= CAPTURE_KEY then
		return
	end

	isCapturing = true

	local success, err = pcall(function()
		local results = capture()
		results.Name = (DateTime.now():ToIsoDate():gsub(":", "-"))
		results.Archivable = false
		results.Parent = StarterGui
	end)

	isCapturing = false

	if success then
		print("Captures complete! Stop the playtest to process them.")
	else
		warn(err)
	end
end)

print(`Press {CAPTURE_KEY.Name} to capture.`)
