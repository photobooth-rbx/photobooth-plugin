local StudioDeviceSimulatorService = game:GetService("StudioDeviceSimulatorService")
local ChangeHistoryService = game:GetService("ChangeHistoryService")
local UserInputService = game:GetService("UserInputService")
local SelectionService = game:GetService("Selection")
local RunService = game:GetService("RunService")
local Lighting = game:GetService("Lighting")

local pluginRoot = script:FindFirstAncestor("PluginRoot")
local Trove = require(pluginRoot.Packages.Trove)

local photoRoot = script:FindFirstAncestor("Photo")
local UIHider = require(photoRoot.Tools.UIHider)

local SPATIAL_EFFECT_HIDDEN_PROPERTIES: { [string]: { [string]: any } } = {
	["BloomEffect"] = { Intensity = 0 },
}

local WORKSPACE_FREEZE: { [string]: { [string]: any } } = {
	["Beam"] = { TextureSpeed = 0 },

	["Fire"] = { TimeScale = 0 },
	["Smoke"] = { TimeScale = 0 },
	["Sparkles"] = { TimeScale = 0 },
	["ParticleEmitter"] = { TimeScale = 0 },
	["Explosion"] = { TimeScale = 0 },

	["Terrain"] = { WaterWaveSpeed = 0 },
}

local UI_FREEZE: { [string]: { [string]: any } } = {
	["ParticleEmitter2D"] = { TimeScale = 0 },
}

local HISTORY_INTERRUPTED_WARN =
	"WARN: Photobooth: The capture was discarded because an undo or redo changed the scene. Please try again."

local SceneControl = {}

type HistoryMethod = "Undo" | "Redo"

local historyGuardCount = 0
local historyInterruptions = 0
local historyGuardTrove = Trove.new()
local pendingHistoryReversals: { HistoryMethod } = {}
local ignoredHistoryEvents: { [HistoryMethod]: number } = { Undo = 0, Redo = 0 }

-- Private

local function flushHistoryReversals()
	while #pendingHistoryReversals > 0 do
		local method = table.remove(pendingHistoryReversals) :: HistoryMethod
		ignoredHistoryEvents[method] += 1

		local success, err: string? = pcall(function()
			if method == "Undo" then
				ChangeHistoryService:Undo()
			else
				ChangeHistoryService:Redo()
			end
		end)

		if not success then
			ignoredHistoryEvents[method] -= 1
			historyInterruptions += 1
			warn(`Photobooth: Failed to block an undo/redo during capture. {err}`)
		end
	end
end

local function onHistoryEvent(method: HistoryMethod, reversal: HistoryMethod)
	if ignoredHistoryEvents[method] > 0 then
		ignoredHistoryEvents[method] -= 1
		return
	end

	if method == "Redo" then
		historyInterruptions += 1
	end

	table.insert(pendingHistoryReversals, reversal)
	task.defer(flushHistoryReversals)
end

local function getDetacher(instances: { Instance }, parent: Instance)
	local archivables = {}
	for i, instance in instances do
		archivables[i] = instance.Archivable
	end

	return function(detached: boolean)
		for i, instance in instances do
			if detached then
				instance.Archivable = false
				instance.Parent = nil
			else
				instance.Parent = parent
				instance.Archivable = archivables[i]
			end
		end
	end
end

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

local function freezeEmitters(roots: { Instance }, propertiesMap: { [string]: { [string]: any } })
	local queries = {}
	for className, _ in propertiesMap do
		-- check the classname directly as opposed to IsA because we want specific instance type matching
		table.insert(queries, `[ClassName = "{className}"]`)
	end

	local undoCallbacks = {}
	local selector = table.concat(queries, " ,")
	for _, root in roots do
		for _, descendant in root:QueryDescendants(selector) do
			local properties = propertiesMap[descendant.ClassName]
			if properties then
				table.insert(undoCallbacks, SceneControl.setProperties(descendant, properties))
			end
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

function SceneControl.guardHistory()
	historyGuardCount += 1
	if historyGuardCount == 1 then
		ignoredHistoryEvents.Undo = 0
		ignoredHistoryEvents.Redo = 0

		historyGuardTrove:Add(ChangeHistoryService.OnUndo:Connect(function()
			onHistoryEvent("Undo", "Redo")
		end))
		historyGuardTrove:Add(ChangeHistoryService.OnRedo:Connect(function()
			onHistoryEvent("Redo", "Undo")
		end))
	end

	return SceneControl.once(function()
		flushHistoryReversals()
		historyGuardCount -= 1
		if historyGuardCount == 0 then
			historyGuardTrove:Clean()
		end
	end)
end

function SceneControl.freeze(isViewport: boolean, callback: () -> ())
	local releaseHistory = SceneControl.guardHistory()
	local prevInterruptions = historyInterruptions
	local trove = Trove.new()

	trove:Add(hideMouse())
	trove:Add(freezeCamera())
	if isViewport then
		trove:Add(freezeEmitters({ workspace }, WORKSPACE_FREEZE))
	else
		trove:Add(freezeEmitters(UIHider.getSources(), UI_FREEZE))
	end
	trove:Add(pauseSimulation())

	local success, err: string? = pcall(callback)
	releaseHistory()
	trove:Destroy()

	if success and historyInterruptions ~= prevInterruptions then
		return false, HISTORY_INTERRUPTED_WARN
	end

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

function SceneControl.clearSelection(revert: boolean)
	local selection = SelectionService:Get()
	SelectionService:Set({})

	return SceneControl.once(function()
		if revert then
			SelectionService:Set(selection)
		end
	end)
end

function SceneControl.hideScreenUI()
	local uiHider = UIHider.new({ "ScreenGui" })
	return SceneControl.once(function()
		uiHider:Destroy()
	end)
end

function SceneControl.hideColorCorrections()
	local effects = {}
	for _, child in Lighting:GetChildren() do
		if child:IsA("ColorCorrectionEffect") then
			table.insert(effects, child)
		end
	end

	local setDetached = getDetacher(effects, Lighting)
	setDetached(true)

	return SceneControl.once(function()
		setDetached(false)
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
			table.insert(atmospheres, child)
		end
	end

	return getDetacher(atmospheres, Lighting)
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
	local clouds = {}
	for _, child in workspace.Terrain:GetChildren() do
		if child:IsA("Clouds") then
			table.insert(clouds, child)
		end
	end

	local setDetached = getDetacher(clouds, workspace.Terrain)
	setDetached(true)

	return SceneControl.once(function()
		setDetached(false)
	end)
end

function SceneControl.applyRetroLighting()
	local unhideClouds = SceneControl.hideClouds()
	local setAtmosphereHidden = SceneControl.getAtmosphereHider()

	setAtmosphereHidden(true)

	local exposureCompensation = Lighting.ExposureCompensation
	Lighting.ExposureCompensation = 0

	local effects = {}
	for _, child in Lighting:GetChildren() do
		if child:IsA("ColorGradingEffect") then
			table.insert(effects, child)
		end
	end

	local setGradingDetached = getDetacher(effects, Lighting)
	setGradingDetached(true)

	local retroGrading = Instance.new("ColorGradingEffect")
	retroGrading.Archivable = false
	retroGrading.Name = "PhotoboothRetroGrading"
	retroGrading.TonemapperPreset = Enum.TonemapperPreset.Retro
	retroGrading.Parent = Lighting

	return SceneControl.once(function()
		unhideClouds()
		setAtmosphereHidden(false)

		Lighting.ExposureCompensation = exposureCompensation

		setGradingDetached(false)

		retroGrading:Destroy()
	end)
end

function SceneControl.yieldUntilNextFrame()
	RunService.PreRender:Wait()
	RunService.Heartbeat:Wait()
end

return SceneControl
