local pluginRoot = script:FindFirstAncestor("PluginRoot")
local Trove = require(pluginRoot.Packages.Trove)

local Types = require(pluginRoot.Main.Bindings.Interface.Types)

local photoRoot = script:FindFirstAncestor("Photo")
local SceneControl = require(photoRoot.SceneControl)

local capturesRoot = script:FindFirstAncestor("Captures")
local Recipe = require(capturesRoot.Recipe)

local function operation(options: Types.CaptureViewportOptions, isFullscreen: boolean?, trove: Trove.Trove)
	local isEmulator, undoEmulator = SceneControl.emulatorEnforcement()
	trove:Add(undoEmulator)

	trove:Add(SceneControl.hideScreenUI())

	local recipe = Recipe.new()
	trove:Add(function()
		recipe:Destroy()
	end)

	SceneControl.yieldUntilNextFrame()
	recipe:output(recipe:capture(options.rect, isFullscreen, isEmulator))

	undoEmulator()

	return recipe
end

return operation
