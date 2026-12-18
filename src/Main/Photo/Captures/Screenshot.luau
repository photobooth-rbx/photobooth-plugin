local RunService = game:GetService("RunService")
local AssetService = game:GetService("AssetService")
local CaptureService = game:GetService("CaptureService")
local StudioCaptureService = game:GetService("StudioCaptureService")

local pluginRoot = script:FindFirstAncestor("PluginRoot")
local Future = require(pluginRoot.Packages.Future)
local Constants = require(pluginRoot.Constants)
local StudioMode = require(pluginRoot.Utilities.StudioMode)
local StateManager = require(pluginRoot.Main.StateManager)

local ALLOW_STUDIO_CAPTURE_SERVICE = true
local OS_MISMATCH = "OS Scale mismatch. You may need to go into photobooth settings and refresh the OS scale value."

local Screenshot = {}

-- Private

local function getViewportSize()
	return workspace.CurrentCamera.ViewportSize :: Vector2
end

local function isStudioCaptureServiceEnabled()
	local success, result = pcall(function()
		return not not settings():GetFFlag("ImageScreenCaptureEnabled4")
	end)
	return ALLOW_STUDIO_CAPTURE_SERVICE and success and result
end

local function getStudioCaptureAsync(rect: Rect?)
	local capture = StudioCaptureService:CaptureScreenshot({
		Position = if rect then rect.Min else nil,
		CaptureSize = if rect then rect.Max - rect.Min else nil,
		Format = Enum.StudioCaptureScreenshotFormat.RGBA8,
		ResampleMode = Enum.ResamplerMode.Pixelated,
		UICaptureMode = Enum.UICaptureMode.All,
	})

	while capture.BufferStatus ~= Enum.StudioCaptureBufferStatus.Ready do
		capture:GetPropertyChangedSignal("BufferStatus"):Wait()
	end

	return capture
end

local function getEditImageFromStudioCapture(capture: StudioScreenshotCapture)
	local editImage = AssetService:CreateEditableImage({
		Size = capture.Resolution,
	})

	editImage:WritePixelsBuffer(Vector2.zero, capture.Resolution, capture:GetBuffer())
	capture:Destroy()
	return editImage
end

local function getCaptureUriFuture()
	local contentUriFuture = Future.new() :: Future.Future<string>
	CaptureService:CaptureScreenshot(function(contentUri: string)
		-- this is a significant bottleneck for speed
		-- it can take roughly 0.3 seconds to complete
		contentUriFuture:complete(contentUri)
	end)

	return contentUriFuture
end

local function takeCaptureServiceEditImageAsync()
	local contentUriFuture = getCaptureUriFuture()

	local contentUri = contentUriFuture:expect()
	local editImage = AssetService:CreateEditableImageAsync(Content.fromUri(contentUri)) :: EditableImage

	return editImage
end

local function screenshot(rect: Rect?, skipScaleValidation: boolean?)
	local useStudioCaptureService = isStudioCaptureServiceEnabled()

	local editImage, viewportCaptureSize
	local studioCaptureServiceSuccess = false
	if useStudioCaptureService then
		local captureSize = if rect then rect.Max - rect.Min else getViewportSize()
		local createLimit = if StudioMode.isClientPlayMode()
			then Constants.MaxClientCaptureRectSize
			else Constants.MaxEditModeCaptureRectSize

		if not (captureSize.X > createLimit.X or captureSize.Y > createLimit.Y) then
			local capture = getStudioCaptureAsync(rect)
			editImage = getEditImageFromStudioCapture(capture)
			viewportCaptureSize = capture.OriginalSize + capture.Position
			studioCaptureServiceSuccess = true
		end
	end

	if not studioCaptureServiceSuccess then
		useStudioCaptureService = false
		editImage = takeCaptureServiceEditImageAsync()
		viewportCaptureSize = editImage.Size
	end

	local result
	local success, err: string? = pcall(function()
		local viewportSize = getViewportSize()
		local scale = viewportCaptureSize / viewportSize

		if not skipScaleValidation and scale ~= StateManager.temporary:get().scaleOS then
			error("WARN: " .. OS_MISMATCH, 0)
		end

		if not useStudioCaptureService and rect then
			local rectSize = rect.Max - rect.Min
			local croppedBuffer = editImage:ReadPixelsBuffer(rect.Min, rectSize)
			local cropped = AssetService:CreateEditableImage({ Size = rectSize })
			cropped:WritePixelsBuffer(Vector2.zero, rectSize, croppedBuffer)
			editImage:Destroy()
			result = cropped
		else
			result = editImage
		end
	end)

	if not success and err then
		editImage:Destroy()
		error(err, 0)
	end

	return result
end

-- Public

function Screenshot.isCapturingEnabled()
	local isClientCapturingEnabled = StudioMode.isClientPlayMode() and isStudioCaptureServiceEnabled()
	return StudioMode.isEditMode() or isClientCapturingEnabled
end

function Screenshot.calculateScaleOSAsync()
	local scaleOS: Vector2
	local viewportSize = getViewportSize()

	if isStudioCaptureServiceEnabled() then
		local capture = getStudioCaptureAsync()
		scaleOS = capture.OriginalSize / viewportSize
		capture:Destroy()
	else
		local editImage = takeCaptureServiceEditImageAsync()
		scaleOS = editImage.Size / viewportSize
		editImage:Destroy()
	end

	return scaleOS
end

function Screenshot.isUnitScaleOS(scaleOS: Vector2)
	return scaleOS.X == 1 and scaleOS.Y == 1
end

function Screenshot.isFullscreenRect(rect: Rect)
	local scaleOS = StateManager.temporary:get().scaleOS
	local viewportSize = getViewportSize()

	-- stylua: ignore
	local scaledViewportSize = Vector2.new(
		math.round(viewportSize.X * scaleOS.X),
		math.round(viewportSize.Y * scaleOS.Y)
	)

	return rect.Min == Vector2.zero and rect.Max == scaledViewportSize
end

function Screenshot.rect(rect: Rect, isFullscreen: boolean?, skipScaleValidation: boolean?)
	if isFullscreen == nil then
		isFullscreen = Screenshot.isFullscreenRect(rect)
	end

	if isFullscreen then
		return screenshot(nil, skipScaleValidation)
	else
		assert(
			not (
					rect.Width > Constants.MaxEditModeCaptureRectSize.X
					or rect.Height > Constants.MaxEditModeCaptureRectSize.Y
				),
			`Capture target is larger than {Constants.MaxEditModeCaptureRectSize.X} x {Constants.MaxEditModeCaptureRectSize.Y}.`
		)

		return screenshot(rect, skipScaleValidation)
	end
end

--

return Screenshot
