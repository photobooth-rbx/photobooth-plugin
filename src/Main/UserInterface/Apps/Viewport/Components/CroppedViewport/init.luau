local pluginRoot = script:FindFirstAncestor("PluginRoot")
local StudioComponents = require(pluginRoot.Packages.StudioComponents)
local React = require(pluginRoot.Packages.React)

local RenderRect = require(pluginRoot.Main.Bindings.Interface.Helpers.RenderRect)
local StudioMode = require(pluginRoot.Utilities.StudioMode)
local Constants = require(pluginRoot.Constants)

local uiRoot = script:FindFirstAncestor("UserInterface")
local Hooks = require(uiRoot.Hooks)

local Blinder = require(script.Blinder)
local Grabbers = require(script.Grabbers)
local ActionBar = require(script.ActionBar)
local AlignButtons = require(script.AlignButtons)
local IsKeyDownTracker = require(script.IsKeyDownTracker)

local CROP_MODE_KEYCODE_SET = {
	[Enum.KeyCode.LeftShift] = true,
	[Enum.KeyCode.RightShift] = true,
}

local MAINTAIN_ASPECT_KEYCODE_SET = {
	[Enum.KeyCode.LeftControl] = true,
	[Enum.KeyCode.RightControl] = true,
	[Enum.KeyCode.LeftMeta] = true,
	[Enum.KeyCode.RightMeta] = true,
}

local GRABBERS = {
	CornersEnabled = true,
	MiddlesEnabled = true,

	Length = 30,
	Padding = 8,
	Thickness = 4,
}

local GRABBER_MARGIN = GRABBERS.Padding + GRABBERS.Thickness

local ACTION_BAR = {
	Width = 148,
	Height = 28,
	Padding = 8,
}

local ACTION_BAR_PADDING = ACTION_BAR.Padding + GRABBER_MARGIN
local ACTION_BAR_MARGIN = ACTION_BAR.Height + ACTION_BAR_PADDING

local ALIGN_BUTTONS_HEIGHT = 112
local ALIGN_BUTTONS_WIDTH = 116

local MIN_CAPTURE_HEIGHT = math.max(GRABBERS.Length * 3, ALIGN_BUTTONS_HEIGHT)
local MIN_CAPTURE_WIDTH = math.max(MIN_CAPTURE_HEIGHT, ACTION_BAR.Width, ALIGN_BUTTONS_WIDTH)

export type DesiredCrop = {
	centerScale: Vector2,
	size: Vector2,
}

local function toDesiredCrop(rect: Rect, viewportRect: Rect, scaleOS: Vector2)
	local viewportSize = Vector2.new(viewportRect.Width, viewportRect.Height)
	local center = (rect.Min + rect.Max) / 2
	return {
		centerScale = (center - viewportRect.Min) / viewportSize,
		size = Vector2.new(rect.Width, rect.Height) / scaleOS,
	} :: DesiredCrop
end

local function fromDesiredCrop(desired: DesiredCrop, viewportRect: Rect, scaleOS: Vector2)
	local viewportSize = Vector2.new(viewportRect.Width, viewportRect.Height)
	local center = viewportRect.Min + desired.centerScale * viewportSize
	local halfSize = desired.size * scaleOS / 2
	return Rect.new(center - halfSize, center + halfSize)
end

local function positionRect(rect: Rect, anchorPoint: Vector2, position: Vector2)
	local size = Vector2.new(rect.Width, rect.Height)
	local anchor = rect.Min + size * anchorPoint
	return Rect.new(position + (rect.Min - anchor), position + (rect.Max - anchor))
end

local function clampRect(
	captureRect: Rect,
	viewportRect: Rect,
	scaleOS: Vector2,
	direction: Vector2,
	delta: Vector2,
	mirror: boolean,
	clampMin: boolean
)
	local boundMinX = viewportRect.Min.X + GRABBER_MARGIN * scaleOS.X
	local boundMinY = viewportRect.Min.Y + GRABBER_MARGIN * scaleOS.Y
	local boundMaxX = viewportRect.Max.X - GRABBER_MARGIN * scaleOS.X
	local boundMaxY = viewportRect.Max.Y - ACTION_BAR_MARGIN * scaleOS.Y

	-- collapse any crossed axis to its midpoint so the crop degrades to a zero-size rect at the center
	if boundMaxX < boundMinX then
		boundMinX = (boundMinX + boundMaxX) / 2
		boundMaxX = boundMinX
	end

	if boundMaxY < boundMinY then
		boundMinY = (boundMinY + boundMaxY) / 2
		boundMaxY = boundMinY
	end

	local maxCaptureSize = if StudioMode.isClientPlayMode()
		then Constants.MaxClientCaptureRectSize
		else Constants.MaxEditModeCaptureRectSize

	local maxWidth = math.min(maxCaptureSize.X * scaleOS.X, boundMaxX - boundMinX)
	local maxHeight = math.min(maxCaptureSize.Y * scaleOS.Y, boundMaxY - boundMinY)

	local minWidth = 0
	local minHeight = 0
	if clampMin then
		minWidth = math.min(MIN_CAPTURE_WIDTH * scaleOS.X, boundMaxX - boundMinX)
		minHeight = math.min(MIN_CAPTURE_HEIGHT * scaleOS.Y, boundMaxY - boundMinY)
	end

	local dX, dY = direction.X, direction.Y
	if mirror then
		local center = (captureRect.Min + captureRect.Max) / 2

		local minX = math.clamp(captureRect.Min.X - delta.X * dX, center.X - maxWidth / 2, center.X - minWidth / 2)
		local minY = math.clamp(captureRect.Min.Y - delta.Y * dY, center.Y - maxHeight / 2, center.Y - minHeight / 2)
		local maxX = math.clamp(captureRect.Max.X + delta.X * dX, center.X + minWidth / 2, center.X + maxWidth / 2)
		local maxY = math.clamp(captureRect.Max.Y + delta.Y * dY, center.Y + minHeight / 2, center.Y + maxHeight / 2)

		return Rect.new(
			math.clamp(minX, boundMinX, boundMaxX),
			math.clamp(minY, boundMinY, boundMaxY),
			math.clamp(maxX, boundMinX, boundMaxX),
			math.clamp(maxY, boundMinY, boundMaxY)
		)
	elseif dX == 0 and dY == 0 then
		-- the rect is translating
		local minX = captureRect.Min.X + delta.X
		local minY = captureRect.Min.Y + delta.Y
		local maxX = captureRect.Max.X + delta.X
		local maxY = captureRect.Max.Y + delta.Y

		local width = math.clamp(maxX - minX, minWidth, maxWidth)
		local height = math.clamp(maxY - minY, minHeight, maxHeight)

		maxX = math.min(math.max(minX, boundMinX) + width, boundMaxX)
		minX = math.max(maxX - width, boundMinX)
		maxY = math.min(math.max(minY, boundMinY) + height, boundMaxY)
		minY = math.max(maxY - height, boundMinY)

		return Rect.new(minX, minY, maxX, maxY)
	else
		local minX = captureRect.Min.X
		local minY = captureRect.Min.Y
		local maxX = captureRect.Max.X
		local maxY = captureRect.Max.Y

		if dX ~= 0 then
			local dMinX = math.abs(math.min(dX, 0))
			local dMaxX = math.abs(math.max(dX, 0))
			minX = captureRect.Min.X + delta.X * dMinX
			maxX = captureRect.Max.X + delta.X * dMaxX
			local width = math.clamp(maxX - minX, minWidth, maxWidth)
			minX = (minX * dMaxX + maxX * dMinX) - dMinX * width
			maxX = (minX * dMaxX + maxX * dMinX) + dMaxX * width
		end

		if dY ~= 0 then
			local dMinY = math.abs(math.min(dY, 0))
			local dMaxY = math.abs(math.max(dY, 0))
			minY = captureRect.Min.Y + delta.Y * dMinY
			maxY = captureRect.Max.Y + delta.Y * dMaxY
			local height = math.clamp(maxY - minY, minHeight, maxHeight)
			minY = (minY * dMaxY + maxY * dMinY) - dMinY * height
			maxY = (minY * dMaxY + maxY * dMinY) + dMaxY * height
		end

		return Rect.new(
			math.clamp(minX, boundMinX, boundMaxX),
			math.clamp(minY, boundMinY, boundMaxY),
			math.clamp(maxX, boundMinX, boundMaxX),
			math.clamp(maxY, boundMinY, boundMaxY)
		)
	end
end

local function useScaledViewportRect(viewportRect: Rect, scaleOS: Vector2)
	local getScaledViewportRect = React.useCallback(function()
		local viewportSize = Vector2.new(viewportRect.Width, viewportRect.Height)
		return RenderRect.fromAbs(viewportRect.Min * scaleOS, viewportSize * scaleOS)
	end, { viewportRect, scaleOS } :: { any })

	local scaledViewportRect, setScaledViewportRect = React.useState(getScaledViewportRect())

	React.useEffect(function()
		setScaledViewportRect(getScaledViewportRect())
	end, { getScaledViewportRect })

	return scaledViewportRect
end

local function useCaptureRect(
	captureRef: { current: Rect },
	desiredCropRef: { current: DesiredCrop? },
	updateCaptureRef: (Rect) -> (),
	scaledViewportRect: Rect,
	scaleOS: Vector2
)
	local getClampedCaptureRect = React.useCallback(
		function(rect: Rect, direction: Vector2, delta: Vector2, mirror: boolean, clampMin: boolean)
			return clampRect(rect, scaledViewportRect, scaleOS, direction, delta * scaleOS, mirror, clampMin)
		end,
		{ scaledViewportRect, scaleOS } :: { any }
	)

	local getDesiredCaptureRect = React.useCallback(function()
		local desiredCrop = desiredCropRef.current
		if desiredCrop then
			return fromDesiredCrop(desiredCrop, scaledViewportRect, scaleOS)
		end
		return captureRef.current
	end, { scaledViewportRect, scaleOS } :: { any })

	local captureRect, setCaptureRect = React.useState(function()
		local clampedCaptureRect =
			getClampedCaptureRect(getDesiredCaptureRect(), Vector2.zero, Vector2.zero, true, true)
		return RenderRect.fromRect(clampedCaptureRect)
	end)

	local setCaptureRectClamped = React.useCallback(
		function(rect: Rect, direction: Vector2, delta: Vector2, mirror: boolean, clampMin: boolean)
			local clampedCaptureRect = getClampedCaptureRect(rect, direction, delta, mirror, clampMin)
			local renderedCaptureRect = RenderRect.fromRect(clampedCaptureRect)
			captureRef.current = renderedCaptureRect

			-- store the desired crop from the unrounded clamped rect. RenderRect rounds each edge
			-- independently, so re-deriving a later edit from an already-rounded rect biases the crop
			-- ~0.5px in one direction every time and drifts it off center.
			desiredCropRef.current = toDesiredCrop(clampedCaptureRect, scaledViewportRect, scaleOS)
			setCaptureRect(renderedCaptureRect)
		end,
		{ getClampedCaptureRect } :: { any }
	)

	local setCaptureSize = React.useCallback(function(dimensions: Vector2)
		local desiredRect = getDesiredCaptureRect()
		local center = (desiredRect.Min + desiredRect.Max) / 2
		local rect = Rect.new(center - dimensions / 2, center + dimensions / 2)
		setCaptureRectClamped(rect, Vector2.zero, Vector2.zero, true, false)
	end, { getDesiredCaptureRect, setCaptureRectClamped } :: { any })

	React.useEffect(function()
		local isOverride = desiredCropRef.current == nil
		local clampedCaptureRect =
			getClampedCaptureRect(getDesiredCaptureRect(), Vector2.zero, Vector2.zero, true, true)
		local renderedCaptureRect = RenderRect.fromRect(clampedCaptureRect)

		captureRef.current = renderedCaptureRect
		if isOverride then
			desiredCropRef.current = toDesiredCrop(clampedCaptureRect, scaledViewportRect, scaleOS)
		end
		setCaptureRect(renderedCaptureRect)
	end, { getClampedCaptureRect, getDesiredCaptureRect, updateCaptureRef } :: { any })

	return captureRect, setCaptureRectClamped, setCaptureSize
end

export type Props = {
	ScaleOS: Vector2,
	IsRectRequest: boolean,
	CaptureRectRef: { current: Rect },
	DesiredCropRef: { current: DesiredCrop? },
	UpdateCaptureRectRef: (Rect) -> (),
	OnCapture: (Rect) -> (boolean, string?),
	OnMaximize: () -> (),
	OnReady: (GuiObject) -> ()?,
	Visible: boolean,
	Disabled: boolean?,
}

local function CroppedViewport(props: Props & { ViewportRect: Rect })
	local theme = StudioComponents.useTheme()

	local isCropMode, setIsCropMode = React.useState(false)
	local isCropDragging, setIsCropDragging = React.useState(false)
	local isCropDraggingRef = React.useRef(false)
	local maintainAspectRef = React.useRef(nil :: Vector2?)

	local dragStartRef = React.useRef(Vector2.zero)
	local dragPositionRef = React.useRef(Vector2.zero)
	local dragRectRef = React.useRef(Rect.new(0, 0, 0, 0))

	local scaledViewportRect = useScaledViewportRect(props.ViewportRect, props.ScaleOS)
	local captureRect, setCaptureRect, setCaptureSize = useCaptureRect(
		props.CaptureRectRef,
		props.DesiredCropRef,
		props.UpdateCaptureRectRef,
		scaledViewportRect,
		props.ScaleOS
	)

	local renderedCaptureRect = RenderRect.fromRect(
		Rect.new(
			captureRect.Min.X / props.ScaleOS.X,
			captureRect.Min.Y / props.ScaleOS.Y,
			captureRect.Max.X / props.ScaleOS.X,
			captureRect.Max.Y / props.ScaleOS.Y
		)
	)

	local isUndersized = renderedCaptureRect.Width < MIN_CAPTURE_WIDTH
		or renderedCaptureRect.Height < MIN_CAPTURE_HEIGHT

	return React.createElement("Frame", {
		BackgroundTransparency = 1,
		Size = UDim2.fromScale(1, 1),
		Visible = props.Visible,
	}, {
		Lense = React.createElement("Frame", {
			BackgroundTransparency = 1,
			Position = UDim2.fromOffset(
				renderedCaptureRect.Min.X - scaledViewportRect.Min.X,
				renderedCaptureRect.Min.Y - scaledViewportRect.Min.Y
			),
			Size = UDim2.fromOffset(renderedCaptureRect.Width, renderedCaptureRect.Height),
		}, {
			Outline = React.createElement("Frame", {
				Size = UDim2.fromScale(1, 1),
				BackgroundTransparency = 1,
			}, {
				UIStroke = React.createElement("UIStroke", {
					Thickness = 2,
					Transparency = 0,
					Color = theme:GetColor(
						Enum.StudioStyleGuideColor.InputFieldBorder,
						Enum.StudioStyleGuideModifier.Selected
					),
				}),
			}),

			Grabbers = React.createElement(Grabbers, {
				Transparency = 0.4,
				Thickness = UDim.new(0, GRABBERS.Thickness),
				Padding = UDim.new(0, GRABBERS.Padding),
				Length = UDim.new(0, GRABBERS.Length),

				TranslateEnabled = isCropMode or isCropDragging,
				CornersEnabled = GRABBERS.CornersEnabled,
				MiddlesEnabled = GRABBERS.MiddlesEnabled,

				OnDragStart = function(position)
					dragStartRef.current = position
					dragPositionRef.current = position
					dragRectRef.current = captureRect
					isCropDraggingRef.current = isCropMode
					setIsCropDragging(isCropMode)
				end,

				OnDrag = function(position, direction)
					dragPositionRef.current = position

					local isMirrored = not (isCropMode or isCropDraggingRef.current)
					local isTranslating = direction == Vector2.zero

					local delta = position - dragStartRef.current
					local dragRect = dragRectRef.current
					local aspectSize = maintainAspectRef.current

					if aspectSize then
						local directionAbsSum = math.abs(direction.X) + math.abs(direction.Y)
						local isDiagonal = directionAbsSum >= 2

						if isDiagonal then
							local projectionAxis = (aspectSize * direction).Unit
							delta = delta:Dot(projectionAxis) * projectionAxis
						end
					end

					setCaptureRect(dragRect, direction, delta, isMirrored, not isTranslating)
				end,

				OnDragFinish = function()
					isCropDraggingRef.current = false
					setIsCropDragging(false)
				end,

				Disabled = props.Disabled,
			}),

			ActionBar = React.createElement(ActionBar, {
				AnchorPoint = Vector2.new(0.5, 0),
				Position = UDim2.new(0.5, 0, 1, ACTION_BAR_PADDING),
				Size = UDim2.fromOffset(ACTION_BAR.Width, ACTION_BAR.Height),

				ViewportRect = props.ViewportRect,
				DisplayRect = captureRect,

				OnDimensionInput = setCaptureSize,

				UseRectText = isCropMode or isCropDragging,
				OnRectInput = function(rect)
					setCaptureRect(rect, Vector2.zero, Vector2.zero, false, false)
				end,

				IsRectRequest = props.IsRectRequest,
				OnMaximize = props.OnMaximize,
				OnCapture = function()
					return props.OnCapture(captureRect)
				end,

				Disabled = props.Disabled,
			}),

			AlignButtons = not props.Disabled and React.createElement(AlignButtons, {
				Visible = not isUndersized and (isCropMode or isCropDragging),

				OnJustify = function(jx, jy)
					local justifiedRect = captureRect

					if jx then
						local positionX = scaledViewportRect.Min.X + scaledViewportRect.Width * jx
						justifiedRect =
							positionRect(justifiedRect, Vector2.new(jx, 0), Vector2.new(positionX, justifiedRect.Min.Y))
					end

					if jy then
						local positionY = scaledViewportRect.Min.Y + scaledViewportRect.Height * jy
						justifiedRect =
							positionRect(justifiedRect, Vector2.new(0, jy), Vector2.new(justifiedRect.Min.X, positionY))
					end

					setCaptureRect(justifiedRect, Vector2.zero, Vector2.zero, false, false)
				end,

				ZIndex = 2,
				Disabled = not not props.Disabled,
			}),
		}),

		Blinder = React.createElement(Blinder, {
			Position = UDim2.fromOffset(
				renderedCaptureRect.Min.X - scaledViewportRect.Min.X,
				renderedCaptureRect.Min.Y - scaledViewportRect.Min.Y
			),
			Size = UDim2.fromOffset(renderedCaptureRect.Width, renderedCaptureRect.Height),

			-- this should be hidden by the UI stroke
			-- it acts as a margin of error against half-pixel scaling
			MarginBump = -1,
			OverlapBump = 10,

			Color = Color3.new(0, 0, 0),
			Transparency = 0.7,
			ZIndex = -1,

			Disabled = props.Disabled,
		}),

		CropModeTracker = React.createElement(IsKeyDownTracker, {
			Size = UDim2.fromScale(1, 1),
			ZIndex = 2,

			KeyCodeSet = CROP_MODE_KEYCODE_SET,
			OnKeyDownChanged = React.useCallback(function(isKeyDown)
				dragStartRef.current = dragPositionRef.current
				dragRectRef.current = props.CaptureRectRef.current
				setIsCropMode(isKeyDown)
			end, { setIsCropMode }),
		}),

		MaintainAspectTracker = React.createElement(IsKeyDownTracker, {
			Size = UDim2.fromScale(1, 1),
			ZIndex = 2,

			KeyCodeSet = MAINTAIN_ASPECT_KEYCODE_SET,
			OnKeyDownChanged = React.useCallback(function(isKeyDown)
				local rect = props.CaptureRectRef.current
				dragStartRef.current = dragPositionRef.current
				dragRectRef.current = rect

				if isKeyDown then
					maintainAspectRef.current = Vector2.new(rect.Width, rect.Height)
				else
					maintainAspectRef.current = nil
				end
			end, {}),
		}),
	})
end

return function(props: Props)
	local viewportRef = React.useRef(nil :: GuiObject?)
	local viewportAbsSize = Hooks.useRefProperty(viewportRef, "AbsoluteSize", Vector2.new(math.huge, math.huge))
	local viewportAbsPosition = Hooks.useRefProperty(viewportRef, "AbsolutePosition", Vector2.zero)

	local viewportRect = Rect.new(
		viewportAbsPosition.X,
		viewportAbsPosition.Y,
		viewportAbsPosition.X + viewportAbsSize.X,
		viewportAbsPosition.Y + viewportAbsSize.Y
	)

	local isReady, setIsReady = React.useState(false)
	React.useEffect(function()
		if props.OnReady and viewportRef.current then
			props.OnReady(viewportRef.current)
		end
		setIsReady(true)
	end, {})

	return React.createElement("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundTransparency = 1,
		Active = false,
		ref = viewportRef,
	}, {
		Core = isReady and React.createElement(CroppedViewport, {
			ScaleOS = props.ScaleOS,
			IsRectRequest = props.IsRectRequest,
			ViewportRect = viewportRect,
			CaptureRectRef = props.CaptureRectRef,
			DesiredCropRef = props.DesiredCropRef,
			UpdateCaptureRectRef = props.UpdateCaptureRectRef,
			OnMaximize = props.OnMaximize,
			OnCapture = props.OnCapture,
			Visible = props.Visible :: boolean,
			Disabled = props.Disabled,
		}),
	})
end
