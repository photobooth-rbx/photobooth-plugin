local StudioDeviceSimulatorService = game:GetService("StudioDeviceSimulatorService")
local UserInputService = game:GetService("UserInputService")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")

local pluginRoot = script:FindFirstAncestor("PluginRoot")
local Trove = require(pluginRoot.Packages.Trove)

local photoRoot = script:FindFirstAncestor("Photo")
local UIHider = require(photoRoot.Tools.UIHider)

local SPATIAL_EFFECT_HIDDEN_PROPERTIES: { [string]: { [string]: any } } = {
	["BloomEffect"] = { Intensity = 0 },
}
local _unloadCleanups: { () -> () } = {}
local SceneControl = {}

-- Private

local function getSpatialEffects()
	local effects: { PostEffect } = {}
	for _, child in Lighting:GetChildren() do
		for className, _ in SPATIAL_EFFECT_HIDDEN_PROPERTIES do
			if child:IsA(className) then
				table.insert(effects, child :: PostEffect)
				break
			end
		end
	end
	return effects
end

local function getSpatialEffectHiddenProperties(effect: PostEffect)
	for className, properties in SPATIAL_EFFECT_HIDDEN_PROPERTIES do
		if effect:IsA(className) then
			return properties
		end
	end
	return {}
end

local function isSpatialEffectVisible(effect: PostEffect)
	if not effect.Enabled then
		return false
	end

	local effectAny = effect :: any
	for property, hiddenValue in getSpatialEffectHiddenProperties(effect) do
		if effectAny[property] ~= hiddenValue then
			return true
		end
	end
	return false
end

const function hideDetached(instance: Instance)
	--- Archivable goes first so that the removal isnt recorded
	instance.Archivable = false
	instance.Parent = nil
end

const function reattach(instance: Instance, parent: Instance, archivable: boolean)
	local success = pcall(function()
		--- Parent goes before Archivable so that the re-add isn't recorded
		instance.Parent = parent
		instance.Archivable = archivable
	end)

	if not success then
		warn(`Photobooth: this  {instance.Name} was not able to be put back into {parent:GetFullName()}`)
	end
end

const function detach(instance: Instance): () -> ()
	local wasArchivable = instance.Archivable
	local parent = instance.Parent :: Instance

	hideDetached(instance) --> sets parent to nil lol
	return function()
		reattach(instance, parent, wasArchivable)
	end
end


local function hideMouse()
	local trove = Trove.new()

	pcall(function()
		local studioSettings = settings().Studio
		local showHoverOver = studioSettings["Show Hover Over"]
		studioSettings["Show Hover Over"] = false

		trove:Add(function()
			studioSettings["Show Hover Over"] = showHoverOver
		end)
	end)

	local wasMouseIconEnabled = UserInputService.MouseIconEnabled
	UserInputService.MouseIconEnabled = true

	return SceneControl.once(function()
		trove:Destroy()
		UserInputService.MouseIconEnabled = wasMouseIconEnabled
	end)
end

local function freezeCamera()
	local camera = workspace.CurrentCamera

	local prevCameraType = camera.CameraType
	local prevCameraCFrame = camera.CFrame
	local prevCameraFocus = camera.Focus

	camera.CameraType = Enum.CameraType.Scriptable

	return SceneControl.once(function()
		camera.CameraType = prevCameraType
		camera.CFrame = prevCameraCFrame
		camera.Focus = prevCameraFocus
	end)
end

local function freezeEmitters()
	local propertiesMap: { [string]: { [string]: any } } = {
		["Beam"] = { TextureSpeed = 0 },

		["Fire"] = { TimeScale = 0 },
		["Smoke"] = { TimeScale = 0 },
		["Sparkles"] = { TimeScale = 0 },
		["ParticleEmitter"] = { TimeScale = 0 },
		["Explosion"] = { TimeScale = 0 },

		["Terrain"] = { WaterWaveSpeed = 0 },
	}

	local queries = {}
	for className, _ in propertiesMap do
		-- check the classname directly as opposed to IsA because we want specific instance type matching
		table.insert(queries, `[ClassName = "{className}"]`)
	end
	local selector = table.concat(queries, " ,")

	local undoCallbacks = {}
	for _, descendant in workspace:QueryDescendants(selector) do
		local properties = propertiesMap[descendant.ClassName]
		if properties then
			table.insert(undoCallbacks, SceneControl.setProperties(descendant, properties))
		end
	end

	return SceneControl.once(function()
		for _, undo in undoCallbacks do
			undo()
		end
	end)
end

local function pauseSimulation()
	if RunService.RunState ~= Enum.RunState.Running then
		return function() end
	end

	local success, err: string? = pcall(function()
		RunService:Pause()
	end)
	if not success then
		warn(`Photobooth: Failed to pause the playtest for capture. {err}`)
		return function() end
	end

	return SceneControl.once(function()
		if RunService.RunState == Enum.RunState.Paused then
			RunService:Run()
		end
	end)
end

-- Public

function SceneControl.once<T..., U...>(callback: (T...) -> U...)
	local hasRun = false
	return function(...: T...)
		if not hasRun then
			hasRun = true
			return callback(...)
		end
	end
end


--- Registers a cleanup that plugin unloading will run if nothing else has though I would perfer the plugin runs it. 
--- @return () -> () -> function that simply runs the cleanup and unregisters it
function SceneControl.addUnloadCleanup(cleanup: () -> ()): () -> ()
	local hasRun = false
	local function run()
		if hasRun then return end
		hasRun = true

		if table.find(_unloadCleanups, run) then
			table.remove(_unloadCleanups, table.find(_unloadCleanups, run))
		end
		cleanup()
	end

	table.insert(_unloadCleanups, run)
	return run
end

function SceneControl.runUnloadCleanups()
	while #_unloadCleanups > 0 do
		local run = _unloadCleanups[#_unloadCleanups]
		local s, err: unknown = pcall(run)
		if not s then
			warn(`Photobooth: something went horrid while unloading : {err}`)
		end
	end
end

function SceneControl.setProperties(instance: Instance, properties: { [string]: any })
	local instanceAny = instance :: any

	local prevProperties = {}
	for property, value in properties do
		prevProperties[property] = instanceAny[property]
		instanceAny[property] = value
	end

	return SceneControl.once(function()
		for property, value in prevProperties do
			instanceAny[property] = value
		end
	end)
end

function SceneControl.freeze(isViewport: boolean, callback: () -> ())
	local trove = Trove.new()
	local destroyTrove = SceneControl.addUnloadCleanup(function()
		trove:Destroy()
	end)

	trove:Add(hideMouse())
	trove:Add(freezeCamera())
	if isViewport then
		trove:Add(freezeEmitters())
	end
	trove:Add(pauseSimulation())

	local success, err: string? = pcall(callback)
	destroyTrove()
	return success, err
end

function SceneControl.emulatorEnforcement()
	local trove = Trove.new()
	local deviceId = StudioDeviceSimulatorService:GetDeviceAsync()
	local isEmulator = deviceId ~= "default"

	if isEmulator then
		local scalingMode = StudioDeviceSimulatorService:GetScalingModeAsync()
		local isActualResolution = scalingMode == Enum.DeviceSimulatorScalingMode.ActualResolution

		if not isActualResolution then
			StudioDeviceSimulatorService:SetScalingModeAsync(Enum.DeviceSimulatorScalingMode.ActualResolution)
		end

		trove:Add(function()
			if not isActualResolution then
				StudioDeviceSimulatorService:SetScalingModeAsync(scalingMode)
			end
		end)
	end

	local cleanup = SceneControl.once(function()
		trove:Destroy()
	end)

	return isEmulator, cleanup
end

function SceneControl.hideScreenUI()
	local uiHider = UIHider.new({ "ScreenGui" })
	return SceneControl.once(function()
		uiHider:Destroy()
	end)
end

function SceneControl.hideColorCorrections()
	local reattachCallbacks = {}
	for _, child in Lighting:GetChildren() do
		if child:IsA("ColorCorrectionEffect") then
			table.insert(reattachCallbacks, detach(child))
		end
	end

	return SceneControl.once(function()
		for _, reattachEffect in reattachCallbacks do
			reattachEffect()
		end
	end)
end

function SceneControl.hasSpatialEffects()
	for _, effect in getSpatialEffects() do
		if isSpatialEffectVisible(effect) then
			return true
		end
	end
	return false
end

function SceneControl.getSpatialEffectHider()
	local effects = getSpatialEffects()
	local cleanupTrove = Trove.new()

	return function(hidden: boolean)
		cleanupTrove:Clean()
		if hidden then
			for _, effect in effects do
				local properties = getSpatialEffectHiddenProperties(effect)
				cleanupTrove:Add(SceneControl.setProperties(effect, properties))
			end
		end
	end
end

function SceneControl.getAppliedColorCorrectionCopy()
	local effects = {}
	for _, child in Lighting:GetChildren() do
		if child:IsA("ColorCorrectionEffect") then
			table.insert(effects, child)
		end
	end

	for i = #effects, 1, -1 do
		if effects[i].Enabled then
			return effects[i]:Clone()
		end
	end

	return Instance.new("ColorCorrectionEffect")
end

function SceneControl.getAtmosphereHider()
	local atmospheres = {}
	for _, child in Lighting:GetChildren() do
		if child:IsA("Atmosphere") then
			table.insert(atmospheres, {
				instance = child,
				archivable = child.Archivable,
			})
		end
	end

	return function(hidden: boolean)
		for _, entry in atmospheres do
			if hidden then
				hideDetached(entry.instance)
			else
				reattach(entry.instance, Lighting, entry.archivable)
			end
		end
	end
end

function SceneControl.isGradedLightingRequired()
	local children = Lighting:GetChildren()
	for i = #children, 1, -1 do
		local child = children[i]
		if child:IsA("ColorGradingEffect") and child.Enabled then
			return child.TonemapperPreset ~= Enum.TonemapperPreset.Retro
		end
	end
	return true
end

function SceneControl.hideClouds()
	local reattachCallbacks = {}
	for _, child in workspace.Terrain:GetChildren() do
		if child:IsA("Clouds") then
			--child.Parent = nil
			table.insert(reattachCallbacks, detach(child))
		end
	end

	return SceneControl.once(function()
		for _, reattachClouds in reattachCallbacks do
			reattachClouds()
		end
	end)
end

function SceneControl.applyRetroLighting()
	local unhideClouds = SceneControl.hideClouds()
	local setAtmosphereHidden = SceneControl.getAtmosphereHider()

	setAtmosphereHidden(true)

	local exposureCompensation = Lighting.ExposureCompensation
	Lighting.ExposureCompensation = 0

	local reattachCallbacks = {}
	for _, child in Lighting:GetChildren() do
		if child:IsA("ColorGradingEffect") then
			--child.Parent = nil
			table.insert(reattachCallbacks, detach(child))
		end
	end

	local retroGrading = Instance.new("ColorGradingEffect")
	retroGrading.Name = "PhotoboothRetroGrading"
	retroGrading.TonemapperPreset = Enum.TonemapperPreset.Retro
	retroGrading.Archivable = false
	retroGrading.Parent = Lighting

	return SceneControl.once(function()
		retroGrading:Destroy()
		unhideClouds()
		setAtmosphereHidden(false)

		Lighting.ExposureCompensation = exposureCompensation

		for _, reattachEffect in reattachCallbacks do
			reattachEffect()
		end
		
	end)
end

function SceneControl.yieldUntilNextFrame()
	RunService.PreRender:Wait()
	RunService.Heartbeat:Wait()
end

return SceneControl
