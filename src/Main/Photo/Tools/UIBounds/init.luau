local pluginRoot = script:FindFirstAncestor("PluginRoot")
local StateManager = require(pluginRoot.Main.StateManager)

local photoRoot = script:FindFirstAncestor("Photo")
local Screenshot = require(photoRoot.Captures.Screenshot)

local UIBoundsInPlace = require(script.UIBoundsInPlace)
local UIBoundsScreen = require(script.UIBoundsScreen)
-- local UIBoundsSurface = require(script.UIBoundsSurface)

export type UIBounds = {
	GetRect: (self: any) -> Rect,
	GetLayerCollector: (self: any) -> LayerCollector,
	SetColor: (self: any, color: Color3) -> (),
	Destroy: (self: any) -> (),
}

local UIBounds = {}

-- Roblox loves to turn this flag on and off for some reason which is super annoying
-- https://devforum.roblox.com/t/4726398

local function canCaptureInPlace(subject: GuiObject): boolean
	return Screenshot.isStudioCaptureServiceEnabled()
		and Screenshot.isUnitScaleOS(StateManager.temporary:get().scaleOS)
		and UIBoundsInPlace.isSupported(subject)
end

function UIBounds.new(subject: GuiObject, scale: Vector2): UIBounds
	if canCaptureInPlace(subject) then
		local inPlace = UIBoundsInPlace.new(subject, scale)
		if inPlace:IsInsideViewport() then
			return inPlace :: any
		end
		inPlace:Destroy()
	end

	return UIBoundsScreen.new(subject, scale) :: any
end

return UIBounds
