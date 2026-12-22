local pluginRoot = script:FindFirstAncestor("PluginRoot")
local StudioComponents = require(pluginRoot.Packages.StudioComponents)
local StudioProperties = require(pluginRoot.Packages.StudioProperties)
local LucideIcon = require(pluginRoot.Main.UserInterface.Helpers.LucideIcon)
local React = require(pluginRoot.Packages.React)

local Screenshot = require(pluginRoot.Main.Photo.Captures.Screenshot)
local DeferredCaptures = require(pluginRoot.Main.Photo.DeferredCaptures)
local Captures = require(pluginRoot.Main.Photo.Captures)

local StateManager = require(pluginRoot.Main.StateManager)

local uiRoot = script:FindFirstAncestor("UserInterface")
local Hooks = require(uiRoot.Hooks)

local FORCE_EXPANDED_GROUPS = true

local REFRESH_ICON = LucideIcon.get("refresh-cw", 16)
local CLEAR_ICON = LucideIcon.get("trash", 16)

local function useDropdown(arr: { string })
	local dropdownItems = Hooks.useConstant(function()
		local items = {}
		for i, captureType in arr do
			table.insert(items, {
				Id = tostring(i),
				Text = captureType,
			})
		end
		return items
	end)

	return dropdownItems
end

local function ScaleOSComponent(props: { Disabled: boolean?, LayoutOrder: number? })
	local theme = StudioComponents.useTheme()
	local temporaryState, updateTemporaryState = StateManager.temporary:use()

	local isRefreshing, setIsRefreshing = React.useState(false)
	local refreshHovered, setRefreshHovered = React.useState(false)

	if props.Disabled then
		refreshHovered = false
	end

	return React.createElement(StudioProperties.PropertyLine, {
		FieldName = "OS Scale",

		Interface = React.createElement("ImageButton", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,

			[React.Event.InputBegan] = function(_, input)
				if input.UserInputType == Enum.UserInputType.MouseMovement then
					setRefreshHovered(true)
				end
			end,
			[React.Event.InputEnded] = function(_, input)
				if input.UserInputType == Enum.UserInputType.MouseMovement then
					setRefreshHovered(false)
				end
			end,

			[React.Event.Activated] = function()
				if not props.Disabled and not isRefreshing then
					setIsRefreshing(true)
					updateTemporaryState(function(state)
						state.scaleOS = Screenshot.calculateScaleOSAsync()
						return state
					end)
					setIsRefreshing(false)
				end
			end,
		}, {
			Padding = React.createElement("UIPadding", {
				PaddingLeft = UDim.new(0, 4),
				PaddingRight = UDim.new(0, 4),
			}),

			Label = React.createElement(StudioComponents.Label, {
				Disabled = true,
				Size = UDim2.fromScale(1, 1),
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = if isRefreshing then "..." else `{temporaryState.scaleOS.X}, {temporaryState.scaleOS.Y}`,
			}),
			Refresh = React.createElement("ImageLabel", {
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, 0, 0.5, 0),
				Size = UDim2.fromOffset(REFRESH_ICON.Size.X, REFRESH_ICON.Size.Y),
				BackgroundTransparency = 1,
				ImageRectOffset = REFRESH_ICON.ImageRectOffset,
				ImageRectSize = REFRESH_ICON.ImageRectSize,
				Image = REFRESH_ICON.Url,
				ImageColor3 = theme:GetColor(
					Enum.StudioStyleGuideColor.MainText,
					if not refreshHovered
						then Enum.StudioStyleGuideModifier.Disabled
						else Enum.StudioStyleGuideModifier.Default
				),
			}),
		}) :: React.ReactNode,

		Disabled = props.Disabled,
		LayoutOrder = props.LayoutOrder,
	})
end

local function formatBytes(bytes: number)
	if bytes < 1024 then
		return `{bytes} B`
	elseif bytes < 1024 * 1024 then
		return string.format("%.1f KB", bytes / 1024)
	end
	return string.format("%.2f MB", bytes / (1024 * 1024))
end

local function PlaytestStorageComponent(props: {
	StorageVersion: number,
	OnClear: () -> (),
	Disabled: boolean?,
	LayoutOrder: number?,
})
	local theme = StudioComponents.useTheme()

	local storageSize, setStorageSize = React.useState(0)
	local clearHovered, setClearHovered = React.useState(false)

	React.useEffect(function()
		setStorageSize(DeferredCaptures.getStorageSize())
	end, { props.StorageVersion })

	if props.Disabled then
		clearHovered = false
	end

	return React.createElement(StudioProperties.PropertyLine, {
		FieldName = "Playtest Storage",

		Interface = React.createElement("ImageButton", {
			Size = UDim2.fromScale(1, 1),
			BackgroundTransparency = 1,

			[React.Event.InputBegan] = function(_, input)
				if input.UserInputType == Enum.UserInputType.MouseMovement then
					setClearHovered(true)
				end
			end,
			[React.Event.InputEnded] = function(_, input)
				if input.UserInputType == Enum.UserInputType.MouseMovement then
					setClearHovered(false)
				end
			end,

			[React.Event.Activated] = function()
				if not props.Disabled then
					props.OnClear()
				end
			end,
		}, {
			Padding = React.createElement("UIPadding", {
				PaddingLeft = UDim.new(0, 4),
				PaddingRight = UDim.new(0, 4),
			}),

			Label = React.createElement(StudioComponents.Label, {
				Disabled = true,
				Size = UDim2.fromScale(1, 1),
				TextXAlignment = Enum.TextXAlignment.Left,
				Text = formatBytes(storageSize),
			}),
			Clear = React.createElement("ImageLabel", {
				AnchorPoint = Vector2.new(1, 0.5),
				Position = UDim2.new(1, 0, 0.5, 0),
				Size = UDim2.fromOffset(CLEAR_ICON.Size.X, CLEAR_ICON.Size.Y),
				BackgroundTransparency = 1,
				ImageRectOffset = CLEAR_ICON.ImageRectOffset,
				ImageRectSize = CLEAR_ICON.ImageRectSize,
				Image = CLEAR_ICON.Url,
				ImageColor3 = theme:GetColor(
					Enum.StudioStyleGuideColor.MainText,
					if not clearHovered
						then Enum.StudioStyleGuideModifier.Disabled
						else Enum.StudioStyleGuideModifier.Default
				),
			}),
		}) :: React.ReactNode,

		Disabled = props.Disabled,
		LayoutOrder = props.LayoutOrder,
	})
end

export type Props = {
	PlaytestStorageVersion: number,
	OnClearPlaytestStorage: () -> (),

	Disabled: boolean?,
}

local function SettingsPanel(props: Props)
	local theme = StudioComponents.useTheme()
	local savedState, updateSavedState = StateManager.settings:use()
	local temporaryState, updateTemporaryState = StateManager.temporary:use()

	local viewportCaptureTypes = useDropdown(Captures.Viewport.Order)
	local uiCaptureTypes = useDropdown(Captures.UserInterface.Order)

	return React.createElement("Frame", {
		BackgroundTransparency = 1,
		BackgroundColor3 = theme:GetColor(Enum.StudioStyleGuideColor.MainBackground),
		BorderColor3 = theme:GetColor(Enum.StudioStyleGuideColor.Border),
		Size = UDim2.fromScale(1, 0),
		AutomaticSize = Enum.AutomaticSize.Y,
	}, {
		UILayout = React.createElement("UIListLayout", {
			FillDirection = Enum.FillDirection.Vertical,
			SortOrder = Enum.SortOrder.LayoutOrder,
			Padding = UDim.new(0, 0),
		}),

		General = React.createElement(StudioProperties.PropertyGroup, {
			GroupName = "General",
			ForceExpanded = FORCE_EXPANDED_GROUPS,

			Disabled = props.Disabled,
			LayoutOrder = 1,
		}, {
			UILayout = React.createElement("UIListLayout", {
				FillDirection = Enum.FillDirection.Vertical,
				SortOrder = Enum.SortOrder.LayoutOrder,
				Padding = UDim.new(0, 0),
			}),

			ScaleOS = React.createElement(ScaleOSComponent, {
				Disabled = props.Disabled,
				LayoutOrder = 1,
			}),

			AlphaBleed = React.createElement(StudioProperties.Boolean, {
				FieldName = "Alpha Bleed",

				Value = savedState.alphaBleedingEnabled,
				OnValueSubmitted = function(newValue)
					updateSavedState(function(state)
						state.alphaBleedingEnabled = newValue
						return state
					end)
				end,

				Disabled = props.Disabled,
				LayoutOrder = 2,
			}),
			Bindings = React.createElement(StudioProperties.Boolean, {
				FieldName = "Bindings",

				Value = savedState.bindingsEnabled,
				OnValueSubmitted = function(newValue)
					updateSavedState(function(state)
						state.bindingsEnabled = newValue
						return state
					end)
				end,

				Disabled = props.Disabled,
				LayoutOrder = 3,
			}),
		}),

		Viewport = React.createElement(StudioProperties.PropertyGroup, {
			GroupName = "Viewport",
			ForceExpanded = FORCE_EXPANDED_GROUPS,

			Disabled = props.Disabled,
			LayoutOrder = 2,
		}, {
			UILayout = React.createElement("UIListLayout", {
				FillDirection = Enum.FillDirection.Vertical,
				SortOrder = Enum.SortOrder.LayoutOrder,
				Padding = UDim.new(0, 0),
			}),

			BlackoutMode = React.createElement(StudioProperties.Boolean, {
				FieldName = "Blackout Mode",

				Value = temporaryState.isBlackoutMode,
				OnValueSubmitted = function(newValue)
					updateTemporaryState(function(state)
						state.isBlackoutMode = newValue
						return state
					end)
				end,

				Disabled = props.Disabled,
				LayoutOrder = 1,
			}),
			Fullscreen = React.createElement(StudioProperties.Boolean, {
				FieldName = "Fullscreen",

				Value = temporaryState.isFullscreen,
				OnValueSubmitted = function(newValue)
					updateTemporaryState(function(state)
						state.isFullscreen = newValue
						return state
					end)
				end,

				Disabled = props.Disabled,
				LayoutOrder = 2,
			}),
			CaptureType = React.createElement(StudioProperties.Dropdown, {
				FieldName = "Capture Type",

				List = viewportCaptureTypes :: any,
				Value = viewportCaptureTypes[temporaryState.viewportCaptureTypeIndex].Id,
				OnValueSubmitted = function(newValue)
					local index = tonumber(newValue)
					if index then
						updateTemporaryState(function(state)
							state.viewportCaptureTypeIndex = index
							return state
						end)
					end
				end,

				Disabled = props.Disabled,
				LayoutOrder = 3,
			}),
		}),

		UserInterface = React.createElement(StudioProperties.PropertyGroup, {
			GroupName = "User Interface",
			ForceExpanded = FORCE_EXPANDED_GROUPS,

			Disabled = props.Disabled,
			LayoutOrder = 3,
		}, {
			UILayout = React.createElement("UIListLayout", {
				FillDirection = Enum.FillDirection.Vertical,
				SortOrder = Enum.SortOrder.LayoutOrder,
				Padding = UDim.new(0, 0),
			}),

			CaptureType = React.createElement(StudioProperties.Dropdown, {
				FieldName = "Capture Type",

				List = uiCaptureTypes :: any,
				Value = uiCaptureTypes[temporaryState.uiCaptureTypeIndex].Id,
				OnValueSubmitted = function(newValue)
					local index = tonumber(newValue)
					if index then
						updateTemporaryState(function(state)
							state.uiCaptureTypeIndex = index
							return state
						end)
					end
				end,

				Disabled = props.Disabled,
				LayoutOrder = 1,
			}),
		}),

		Developer = React.createElement(StudioProperties.PropertyGroup, {
			GroupName = "Developer",
			ForceExpanded = FORCE_EXPANDED_GROUPS,

			Disabled = props.Disabled,
			LayoutOrder = 4,
		}, {
			UILayout = React.createElement("UIListLayout", {
				FillDirection = Enum.FillDirection.Vertical,
				SortOrder = Enum.SortOrder.LayoutOrder,
				Padding = UDim.new(0, 0),
			}),

			ExperimentalMode = React.createElement(StudioProperties.Boolean, {
				FieldName = if temporaryState.isExperimentalMode == savedState.experimentalModeEnabled
					then "Experimental"
					else "Experimental*",

				Value = savedState.experimentalModeEnabled,
				OnValueSubmitted = function(newValue)
					updateSavedState(function(state)
						state.experimentalModeEnabled = newValue
						return state
					end)
				end,

				Disabled = props.Disabled,
				LayoutOrder = 1,
			}),
			PlaytestStorage = React.createElement(PlaytestStorageComponent, {
				StorageVersion = props.PlaytestStorageVersion,
				OnClear = props.OnClearPlaytestStorage,

				Disabled = props.Disabled,
				LayoutOrder = 2,
			}),
		}),
	})
end

return SettingsPanel
