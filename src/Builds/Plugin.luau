local RunService = game:GetService("RunService")
local SelectionService = game:GetService("Selection")
local StarterGui = game:GetService("StarterGui")

local pluginRoot = script:FindFirstAncestor("PluginRoot")
local Screenshot = require(pluginRoot.Main.Photo.Captures.Screenshot)
local StudioMode = require(pluginRoot.Utilities.StudioMode)
local Constants = require(pluginRoot.Constants)

local StateManager = require(pluginRoot.Main.StateManager)

local Plugin = {}

local DISPLAY_SCALE_WARNING = false

-- Private

local function waitForViewportSettled(minTime: number)
	local timestamp = os.clock()
	local viewportSize = workspace.CurrentCamera.ViewportSize

	while os.clock() - timestamp < minTime do
		local newViewportSize = workspace.CurrentCamera.ViewportSize
		if newViewportSize ~= viewportSize then
			viewportSize = newViewportSize
			timestamp = os.clock()
		end
		RunService.Heartbeat:Wait()
	end
end

local function updateScaleOS()
	local SceneControl = require(pluginRoot.Main.Photo.SceneControl)

	local _isEmulator, undoEmulator = SceneControl.emulatorEnforcement()
	local scale = Screenshot.calculateScaleOSAsync()
	undoEmulator()

	StateManager.temporary:update()(function(state)
		state.scaleOS = scale
		return state
	end)

	if DISPLAY_SCALE_WARNING and not (scale.X == 1 and scale.Y == 1) then
		warn(table.concat({
			"",
			"Photobooth - OS scaling detected!",
			`The plugin will attempt to adjust for the following scale factor: ({scale.X}, {scale.Y})`,
			"For optimal results please use a resolution that matches your display and restart studio.",
		}, "\n"))
	end
end

local function updateExperimentalMode()
	local experimentalModeEnabled = StateManager.settings:get().experimentalModeEnabled
	if not Constants.AllowExperimentalMode then
		experimentalModeEnabled = false
	end

	StateManager.settings:update()(function(state)
		state.experimentalModeEnabled = experimentalModeEnabled
		return state
	end)

	StateManager.temporary:update()(function(state)
		if Constants.AllowExperimentalMode then
			-- we set this one time at session start so that it remains constant for the entire session
			-- you can toggle this value in the settings, but then need to restart photobooth for changes to occur
			if StudioMode.isTeamCreate() then
				state.isExperimentalMode = false
			else
				state.isExperimentalMode = experimentalModeEnabled
			end
		else
			state.isExperimentalMode = false
		end
		return state
	end)
end

local function startDeferredCaptures(plugin: Plugin)
	local DeferredCaptures = require(pluginRoot.Main.Photo.DeferredCaptures)

	if StudioMode.isPlaytestMode() then
		local success, reason = DeferredCaptures.startClient(plugin)
		if not success then
			warn(`Photobooth: Capturing is unavailable in this playtest because {reason}.`)
			return false
		end

		StateManager.temporary:update()(function(state)
			state.scaleOS = DeferredCaptures.getSessionScaleOS() or state.scaleOS
			return state
		end)
	else
		DeferredCaptures.startEdit(plugin, function(flushed)
			local Photo = require(pluginRoot.Main.Photo)

			local exported: { Instance } = {}
			for _, capture in flushed do
				local meshPart = Photo.export({ capture.image }, capture.parent or StarterGui)[1]
				if capture.name then
					meshPart.Name = capture.name
				end
				table.insert(exported, meshPart)
			end

			SelectionService:Set(exported)
		end)
	end

	return true
end

-- Public

function Plugin.build(plugin: Plugin)
	if not Screenshot.isCapturingEnabled() then
		return
	end

	StateManager.initPluginSaving(plugin)
	updateExperimentalMode()

	if not startDeferredCaptures(plugin) then
		return
	end

	-- load the modules after the state has been setup
	local UserInterface = require(pluginRoot.Main.UserInterface)
	local Bindings = require(pluginRoot.Main.Bindings)
	local SceneControl = require(pluginRoot.Main.Photo.SceneControl)

	--- (hopefully) puts the place back the way it was if the plugin unloads in the middle of a capture
	plugin.Unloading:Connect(function()
		SceneControl.runUnloadCleanups()
	end)

	if not StudioMode.isPlaytestMode() then
		task.spawn(function()
			-- the viewport size must remain unchanged for X seconds
			waitForViewportSettled(1)
			updateScaleOS()
		end)
	end

	local toolbar = plugin:CreateToolbar("Photobooth")
	UserInterface.mountApps(plugin, toolbar)
	Bindings.setup(plugin)
end

return Plugin
