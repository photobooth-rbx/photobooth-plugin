--[[
	Instructions:
		1. Copy this template to the StarterGui.
		2. Create a folder in the workspace named "StaticFrameTargets" and put all the models you want to capture in it.
		3. Hide everything that is not in the target folder so that it is not visible in the workspace.
		4. Resize the "CaptureFrame" to your desired dimensions.
		5. Adjust your camera and move any target models so that they're in the bounds of the capture frame.
		5. Run `require(game.ServerStorage.Photobooth.Bindings).execute(game.StarterGui.StaticFrame.Action)` in the command bar.
		6. After completion your captures will be in a timestamped folder under the StarterGui.

	CAPTURE_DELAY
		> This represents how much time to delay once the capture target is about to be captured. This can be useful
		> when your targets have particles that need time to emit before capturing.
--]]

local CAPTURE_DELAY = 0

local StarterGui = game:GetService("StarterGui")
local ServerStorage = game:GetService("ServerStorage")

local Photobooth = require(ServerStorage.Photobooth.Bindings)

local frame = script.Parent.CaptureFrame
local folder = workspace:FindFirstChild("StaticFrameTargets") :: Folder

-- Capture

local function validate()
	assert(not workspace.StreamingEnabled, "Cannot capture with streaming enabled turned on")
	assert(folder, "No target folder found!")

	assert(
		frame.AnchorPoint == Vector2.new(0.5, 0.5) and frame.Position == UDim2.fromScale(0.5, 0.5),
		"CaptureFrame must be in the center of the screen."
	)
end

local function capture()
	local camera = workspace.CurrentCamera :: Camera

	local prevCameraCFrame = camera.CFrame
	local prevCameraType = camera.CameraType
	camera.CameraType = Enum.CameraType.Scriptable
	folder.Parent = nil

	local rect = Photobooth.rect.fromGuiObject(frame)
	local outputFolder = Instance.new("Folder")
	for _, child in folder:GetChildren() do
		child.Parent = workspace

		-- let the camera render since we just changed our scene
		Photobooth.yieldUntilNextFrame()

		-- use photobooth to capture
		local result = assert(
			Photobooth.captureViewport({
				rect = rect,
				type = "NoSkybox",
				delay = CAPTURE_DELAY,
			}),
			"Capture failed!"
		)

		result.Name = child.Name
		result.Parent = outputFolder

		child.Parent = folder
	end

	camera.CFrame = prevCameraCFrame
	camera.CameraType = prevCameraType
	folder.Parent = workspace

	return outputFolder
end

validate()

local expect = Photobooth.reversible(function()
	local results = capture()
	results.Name = (DateTime.now():ToIsoDate():gsub(":", "-"))
	results.Archivable = false
	results.Parent = StarterGui
end)

local success, err = expect()
if not success then
	warn(err)
end
