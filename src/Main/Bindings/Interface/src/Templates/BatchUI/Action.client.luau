--[[
	Instructions:
		1. Copy this template to the StarterGui and make sure its Action script is enabled.
		2. Place all the UI elements you'd like to capture in the CaptureFolder.
		3. Start a playtest and press the CAPTURE_KEY.
		4. Stop the playtest. Your captures will be in a timestamped folder under the StarterGui.
		5. Remove this template from the StarterGui before publishing your game.

	CAPTURE_KEY
		> The key that starts the capture during a playtest.

	CAPTURE_DELAY
		> This represents how much time to delay once the capture target is about to be captured. This can be useful
		> when your targets have elements that may need a moment to fully render (i.e. viewport frames)
--]]

local CAPTURE_KEY = Enum.KeyCode.K
local CAPTURE_DELAY = 1

local StarterGui = game:GetService("StarterGui")
local ServerStorage = game:GetService("ServerStorage")
local UserInputService = game:GetService("UserInputService")

ServerStorage:WaitForChild("Photobooth"):WaitForChild("Bindings")
local Photobooth = require(ServerStorage.Photobooth.Bindings)

local screen = script.Parent
local folder = screen:WaitForChild("CaptureFolder")

local function capture()
	local outputFolder = Instance.new("Folder")
	for _, child in folder:GetChildren() do
		if child:IsA("GuiObject") and child.Visible then
			local result = assert(
				Photobooth.captureUI({
					subject = child,
					type = "NoBackground",
					delay = CAPTURE_DELAY,
				}),
				"Capture failed!"
			)

			result.Name = child.Name
			result.Parent = outputFolder
		end
	end
	return outputFolder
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
