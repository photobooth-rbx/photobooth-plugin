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

export type DeferredCapture = {
	uri: string,
	rect: Rect?,
	viewportSize: Vector2,
	scaleOS: Vector2,
}

-- Private

local function getViewportSize()
	return workspace.CurrentCamera.ViewportSize :: Vector2
end

local function isStudioCaptureServiceEnabled()
	if not (ALLOW_STUDIO_CAPTURE_SERVICE and StudioMode.isEditMode()) then
		return false
	end

	local success, result = pcall(function()
		return not not settings():GetFFlag("ImageScreenCaptureEnabled4")
	end)
	return success and result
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

local function getCaptureUriFuture()
	local contentUriFuture = Future.new() :: Future.Future<string>
	CaptureService:CaptureScreenshot(function(contentUri: string)
		-- this is a significant bottleneck for speed
		-- it can take roughly 0.3 seconds to complete
		contentUriFuture:complete(contentUri)
	end)

	return contentUriFuture
end

local function editImageFromUriAsync(contentUri: string)
	return AssetService:CreateEditableImageAsync(Content.fromUri(contentUri)) :: EditableImage
end

local function takeCaptureServiceEditImageAsync()
	return editImageFromUriAsync(getCaptureUriFuture():expect())
end

local function createCanvasAsync(size: Vector2, getCanvasUriAsync: () -> string): EditableImage
	local createLimit = Constants.MaxEditModeCaptureRectSize
	if size.X <= createLimit.X and size.Y <= createLimit.Y then
		return AssetService:CreateEditableImage({ Size = size })
	end

	local canvas = editImageFromUriAsync(getCanvasUriAsync())
	local canvasSize = canvas.Size
	if canvasSize ~= size then
		canvas:Destroy()
		error(`Expected a {size.X} x {size.Y} canvas, but got {canvasSize.X} x {canvasSize.Y}.`, 0)
	end
	return canvas
end

local function validateScale(viewportCaptureSize: Vector2, viewportSize: Vector2, scaleOS: Vector2)
	if viewportCaptureSize / viewportSize ~= scaleOS then
		error("WARN: " .. OS_MISMATCH, 0)
	end
end

local function crop(editImage: EditableImage, rect: Rect)
	local rectSize = rect.Max - rect.Min
	local croppedBuffer = editImage:ReadPixelsBuffer(rect.Min, rectSize)
	local cropped = AssetService:CreateEditableImage({ Size = rectSize })
	cropped:WritePixelsBuffer(Vector2.zero, rectSize, croppedBuffer)
	editImage:Destroy()
	return cropped
end

local function fromCaptureServiceAsync(
	contentUri: string,
	rect: Rect?,
	viewportSize: Vector2,
	scaleOS: Vector2,
	skipScaleValidation: boolean?
): EditableImage
	local editImage = editImageFromUriAsync(contentUri)

	local success, result = pcall(function()
		if not skipScaleValidation then
			validateScale(editImage.Size, viewportSize, scaleOS)
		end

		return if rect then crop(editImage, rect) else editImage
	end)

	if not success then
		editImage:Destroy()
		error(result, 0)
	end

	return result
end

local function fromStudioCaptureServiceAsync(rect: Rect?, getCanvasUriAsync: () -> string): EditableImage
	local capture = getStudioCaptureAsync(rect)

	local success, result = pcall(function()
		local editImage = createCanvasAsync(capture.Resolution, getCanvasUriAsync)
		editImage:WritePixelsBuffer(Vector2.zero, capture.Resolution, capture:GetBuffer())
		return editImage
	end)
	capture:Destroy()

	if not success then
		error(result, 0)
	end

	return result
end

local function screenshot(rect: Rect?, getCanvasUriAsync: () -> string, skipScaleValidation: boolean?): EditableImage
	if isStudioCaptureServiceEnabled() then
		return fromStudioCaptureServiceAsync(rect, getCanvasUriAsync)
	end

	local viewportSize = getViewportSize()
	local scaleOS = StateManager.temporary:get().scaleOS
	return fromCaptureServiceAsync(getCaptureUriFuture():expect(), rect, viewportSize, scaleOS, skipScaleValidation)
end

local function assertRectSize(rect: Rect)
	assert(
		not (
				rect.Width > Constants.MaxEditModeCaptureRectSize.X
				or rect.Height > Constants.MaxEditModeCaptureRectSize.Y
			),
		`Capture target is larger than {Constants.MaxEditModeCaptureRectSize.X} x {Constants.MaxEditModeCaptureRectSize.Y}.`
	)
end

-- Public

function Screenshot.isCapturingEnabled()
	return StudioMode.isEditMode() or StudioMode.isPlaytestMode()
end

function Screenshot.isStudioCaptureServiceEnabled()
	return isStudioCaptureServiceEnabled()
end

function Screenshot.captureUriAsync(): string
	return getCaptureUriFuture():expect()
end

function Screenshot.calculateScaleOSAsync()
	if StudioMode.isPlaytestMode() then
		return StateManager.temporary:get().scaleOS
	end

	local scaleOS: Vector2
	local viewportSize = getViewportSize()

	if isStudioCaptureServiceEnabled() then
		local capture = getStudioCaptureAsync()
		scaleOS = capture.Resolution / viewportSize
		capture:Destroy()
	else
		local editImage = takeCaptureServiceEditImageAsync()
		scaleOS = editImage.Size / viewportSize
		editImage:Destroy()
	end

	return scaleOS
end

function Screenshot.validateStudioCaptureScaleAsync()
	if not isStudioCaptureServiceEnabled() then
		return
	end

	local viewportSize = getViewportSize()
	local capture = getStudioCaptureAsync()
	local captureSize = capture.Resolution
	capture:Destroy()

	validateScale(captureSize, viewportSize, StateManager.temporary:get().scaleOS)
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

function Screenshot.rect(
	rect: Rect,
	getCanvasUriAsync: () -> string,
	isFullscreen: boolean?,
	skipScaleValidation: boolean?
)
	if isFullscreen == nil then
		isFullscreen = Screenshot.isFullscreenRect(rect)
	end

	if isFullscreen then
		return screenshot(nil, getCanvasUriAsync, skipScaleValidation)
	else
		assertRectSize(rect)
		return screenshot(rect, getCanvasUriAsync, skipScaleValidation)
	end
end

function Screenshot.deferredRect(rect: Rect, isFullscreen: boolean?): DeferredCapture
	if isFullscreen == nil then
		isFullscreen = Screenshot.isFullscreenRect(rect)
	end

	if not isFullscreen then
		assertRectSize(rect)
	end

	return {
		uri = getCaptureUriFuture():expect(),
		rect = if isFullscreen then nil else rect,
		viewportSize = getViewportSize(),
		scaleOS = StateManager.temporary:get().scaleOS,
	}
end

function Screenshot.fromDeferredAsync(deferred: DeferredCapture, skipScaleValidation: boolean?)
	return fromCaptureServiceAsync(
		deferred.uri,
		deferred.rect,
		deferred.viewportSize,
		deferred.scaleOS,
		skipScaleValidation
	)
end

--

return Screenshot
