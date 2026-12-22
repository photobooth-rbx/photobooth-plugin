local Lighting = game:GetService("Lighting") :: Lighting

local pluginRoot = script:FindFirstAncestor("PluginRoot")
local Types = require(pluginRoot.Main.Bindings.Interface.Types)
local Trove = require(pluginRoot.Packages.Trove)

local photoRoot = script:FindFirstAncestor("Photo")
local Background = require(photoRoot.Tools.Background)
local FogOverride = require(photoRoot.Tools.FogOverride)
local SceneControl = require(photoRoot.SceneControl)

local capturesRoot = script:FindFirstAncestor("Captures")
local Recipe = require(capturesRoot.Recipe)

local ATMOSPHERE_WAIT = 0.5

local function operation(options: Types.CaptureViewportOptions, isFullscreen: boolean?, trove: Trove.Trove)
	local isEmulator, undoEmulator = SceneControl.emulatorEnforcement()
	trove:Add(undoEmulator)

	local recipe = Recipe.new()
	trove:Add(function()
		recipe:Destroy()
	end)

	trove:Add(SceneControl.hideScreenUI())
	--- WARN: Must happen before hideColorCorrections(): it makes the effects non-archivable, and Clone() returns nil for those.
	local colorCorrection = trove:Add(SceneControl.getAppliedColorCorrectionCopy())
	local undoColorCorrection = trove:Add(SceneControl.hideColorCorrections())

	local fogBackground = Background.new(workspace, FogOverride.Priority.CAPTURE)
	fogBackground:setColor(Color3.new(0, 0, 0))
	fogBackground:setEnabled(true)

	local unhideClouds = trove:Add(SceneControl.hideClouds())

	trove:Add(SceneControl.once(function()
		fogBackground:Destroy()
	end))

	local hasSpatialEffects = SceneControl.hasSpatialEffects()
	local setSpatialEffectsHidden = SceneControl.getSpatialEffectHider()
	trove:Add(function()
		setSpatialEffectsHidden(false)
	end)

	local gradedOnBlack
	local atmoOnBlackSubject
	local atmoOnBlackBackground
	local setAtmosphereHidden

	if Lighting:FindFirstChildWhichIsA("Atmosphere") then
		fogBackground:setMaterial(Enum.Material.Neon)

		setAtmosphereHidden = SceneControl.getAtmosphereHider()
		trove:Add(function()
			setAtmosphereHidden(false)
		end)

		SceneControl.yieldUntilNextFrame()
		atmoOnBlackSubject = recipe:capture(options.rect, isFullscreen, isEmulator)

		-- capture scene w/ atmosphere only skybox
		-- re-parenting the model is not good b/c it's expensive and it causes particles to restart
		-- I use this trick to override the camera's near plane z so we only render the skybox
		local camera = workspace.CurrentCamera
		local renderCF = camera.CFrame
		local nearZ = fogBackground:getNearZ()
		local nz = ((camera.NearPlaneZ + nearZ) / camera.NearPlaneZ)
		camera.CFrame = renderCF * CFrame.new(0, 0, 0, 1 / nz, 0, 0, 0, 1 / nz, 0, 0, 0, 1 / nz)
		trove:Add(function()
			camera.CFrame = renderCF
		end)

		SceneControl.yieldUntilNextFrame()
		atmoOnBlackBackground = recipe:capture(options.rect, isFullscreen, isEmulator)

		camera.CFrame = renderCF
		fogBackground:setMaterial(Enum.Material.SmoothPlastic)
	elseif SceneControl.isGradedLightingRequired() or Lighting.ExposureCompensation ~= 0 or hasSpatialEffects then
		SceneControl.yieldUntilNextFrame()
		gradedOnBlack = recipe:capture(options.rect, isFullscreen, isEmulator)
	end

	-- prepare for retro scene capturing
	trove:Add(SceneControl.applyRetroLighting())

	if setAtmosphereHidden then
		setAtmosphereHidden(true)
		task.wait(ATMOSPHERE_WAIT)
	end

	-- capture on retro black w/ the spatial effects still applied
	local onBlackRetroSpatial
	if hasSpatialEffects then
		SceneControl.yieldUntilNextFrame()
		onBlackRetroSpatial = recipe:capture(options.rect, isFullscreen, isEmulator)
	end

	setSpatialEffectsHidden(true)

	-- capture on retro black
	SceneControl.yieldUntilNextFrame()
	local onBlackRetro = recipe:capture(options.rect, isFullscreen, isEmulator)

	-- capture on retro white
	fogBackground:setColor(Color3.new(1, 1, 1))

	if setAtmosphereHidden then
		task.wait(ATMOSPHERE_WAIT)
	end

	SceneControl.yieldUntilNextFrame()
	local onWhiteRetro = recipe:capture(options.rect, isFullscreen, isEmulator)

	-- capture on retro white w/ the spatial effects re-applied
	local onWhiteRetroSpatial
	if hasSpatialEffects then
		setSpatialEffectsHidden(false)

		SceneControl.yieldUntilNextFrame()
		onWhiteRetroSpatial = recipe:capture(options.rect, isFullscreen, isEmulator)

		setSpatialEffectsHidden(true)
	end

	undoEmulator()
	unhideClouds()
	undoColorCorrection()

	if setAtmosphereHidden then
		setAtmosphereHidden(false)
		task.wait(ATMOSPHERE_WAIT)
	end

	recipe:reverseBlend({
		onWhite = onWhiteRetro,
		onBlack = onBlackRetro,
		onWhiteSpatial = onWhiteRetroSpatial,
		onBlackSpatial = onBlackRetroSpatial,
		subjectOnBlack = atmoOnBlackSubject or gradedOnBlack,
		backgroundOnBlack = atmoOnBlackBackground,
	}, colorCorrection)
	recipe:setAlphaBleed(options.alphaBleed)

	return recipe
end

return operation
