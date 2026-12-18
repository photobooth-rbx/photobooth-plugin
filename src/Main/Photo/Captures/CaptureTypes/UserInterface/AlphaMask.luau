local pluginRoot = script:FindFirstAncestor("PluginRoot")
local Types = require(pluginRoot.Main.Bindings.Interface.Types)
local Trove = require(pluginRoot.Packages.Trove)

local photoRoot = script:FindFirstAncestor("Photo")
local Screenshot = require(photoRoot.Captures.Screenshot)
local SceneControl = require(photoRoot.SceneControl)
local UIBounds = require(photoRoot.Tools.UIBounds)
local UIHider = require(photoRoot.Tools.UIHider)

local capturesRoot = script:FindFirstAncestor("Captures")
local Recipe = require(capturesRoot.Recipe)

local function operation(options: Types.CaptureUIOptions, trove: Trove.Trove)
	local uiBounds = UIBounds.new(options.subject, (options.scale or Vector2.new(1, 1)))
	local undoExclude = UIHider.addExclusion(uiBounds:GetLayerCollector())
	local uiHider = UIHider.new({ "LayerCollector" })

	trove:Add(function()
		uiBounds:Destroy()
		uiHider:Destroy()
		undoExclude()
	end)

	local targetRect = uiBounds:GetRect()
	local isFullscreen = Screenshot.isFullscreenRect(targetRect)

	local isEmulator, undoEmulator = SceneControl.emulatorEnforcement()
	trove:Add(undoEmulator)

	local recipe = Recipe.new()
	trove:Add(function()
		recipe:Destroy()
	end)

	uiBounds:SetColor(Color3.new(1, 1, 1))
	SceneControl.yieldUntilNextFrame()
	local onWhite = recipe:capture(targetRect, isFullscreen, isEmulator)

	uiBounds:SetColor(Color3.new(0, 0, 0))
	SceneControl.yieldUntilNextFrame()
	local onBlack = recipe:capture(targetRect, isFullscreen, isEmulator)

	undoEmulator()

	local colorCorrection = Instance.new("ColorCorrectionEffect")
	colorCorrection.Brightness = 1
	trove:Add(colorCorrection)

	recipe:reverseBlend({ onWhite = onWhite, onBlack = onBlack }, colorCorrection)
	recipe:setAlphaBleed(options.alphaBleed)

	return recipe
end

return operation
