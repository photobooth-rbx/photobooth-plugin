local pluginRoot = script:FindFirstAncestor("PluginRoot")
local StudioMode = require(pluginRoot.Utilities.StudioMode)

local Composers = require(script.Parent.Composers)
local Screenshot = require(script.Parent.Screenshot)

local SERIALIZED_VERSION = 1

export type SlotId = number

export type ColorCorrectionProps = {
	Brightness: number,
	Contrast: number,
	Saturation: number,
	TintColor: Color3,
}

export type ReverseBlendInputs = {
	onWhite: SlotId,
	onBlack: SlotId,
	onWhiteSpatial: SlotId?,
	onBlackSpatial: SlotId?,
	subjectOnBlack: SlotId?,
	backgroundOnBlack: SlotId?,
}

type Source =
	{
		kind: "image",
		image: EditableImage,
	}
	| {
		kind: "deferred",
		capture: Screenshot.DeferredCapture,
		skipScaleValidation: boolean,
	}

type SerializedCompose =
	{
		kind: "slot",
		slot: SlotId,
	}
	| {
		kind: "reverseBlend",
		inputs: ReverseBlendInputs,
		colorCorrection: {
			brightness: number,
			contrast: number,
			saturation: number,
			tintColor: { number },
		},
	}

export type SerializedRecipe = {
	version: number,
	slots: {
		{
			uri: string,
			rect: { number }?,
			viewportSize: { number },
			scaleOS: { number },
			skipScaleValidation: boolean,
		}
	},
	compose: SerializedCompose,
	alphaBleed: boolean,
}

type Compose =
	{
		kind: "slot",
		slot: SlotId,
	}
	| {
		kind: "reverseBlend",
		inputs: ReverseBlendInputs,
		colorCorrection: ColorCorrectionProps,
	}

local Recipe = {}
Recipe.__index = Recipe
Recipe.ClassName = "Recipe"

export type Recipe = typeof(setmetatable(
	{} :: {
		slots: { [SlotId]: Source },
		nextSlot: SlotId,
		deferCaptures: boolean,
		canvasUri: string?,
		isScaleValidated: boolean,
		compose: Compose?,
		alphaBleed: boolean,
	},
	Recipe
))

-- Private

local function resolve(self: Recipe, slot: SlotId?): EditableImage?
	if slot == nil then
		return nil
	end

	local source = assert(self.slots[slot], `Recipe is missing slot {slot}.`)
	if source.kind == "image" then
		return source.image
	end

	local image = Screenshot.fromDeferredAsync(source.capture, source.skipScaleValidation)
	self.slots[slot] = { kind = "image", image = image }
	return image
end

local function getCanvasUriAsync(self: Recipe): string
	local canvasUri = self.canvasUri or Screenshot.captureUriAsync()
	self.canvasUri = canvasUri
	return canvasUri
end

local function destroyImages(self: Recipe, except: EditableImage?)
	for _, source in self.slots do
		if source.kind == "image" and source.image ~= except then
			source.image:Destroy()
		end
	end
	table.clear(self.slots)
end

local function fromVector2(vector: Vector2)
	return { vector.X, vector.Y }
end

local function toVector2(values: { number })
	return Vector2.new(values[1], values[2])
end

local function createColorCorrection(props: ColorCorrectionProps)
	local colorCorrection = Instance.new("ColorCorrectionEffect")
	colorCorrection.Brightness = props.Brightness
	colorCorrection.Contrast = props.Contrast
	colorCorrection.Saturation = props.Saturation
	colorCorrection.TintColor = props.TintColor
	return colorCorrection
end

local function compose(self: Recipe, composeStep: Compose): (EditableImage, boolean)
	if composeStep.kind == "slot" then
		return assert(resolve(self, composeStep.slot)), true
	end

	local inputs = composeStep.inputs
	local colorCorrection = createColorCorrection(composeStep.colorCorrection)
	local success, result = pcall(
		Composers.reverseBlend,
		assert(resolve(self, inputs.onWhite)),
		assert(resolve(self, inputs.onBlack)),
		resolve(self, inputs.onWhiteSpatial),
		resolve(self, inputs.onBlackSpatial),
		resolve(self, inputs.subjectOnBlack),
		resolve(self, inputs.backgroundOnBlack),
		colorCorrection
	)
	colorCorrection:Destroy()

	if not success then
		error(result, 0)
	end

	return result, false
end

-- Public

function Recipe.new()
	local self = setmetatable({}, Recipe) :: Recipe
	self.slots = {}
	self.nextSlot = 1
	self.deferCaptures = StudioMode.isPlaytestMode()
	self.canvasUri = nil
	self.isScaleValidated = false
	self.compose = nil
	self.alphaBleed = false
	return self
end

function Recipe.capture(self: Recipe, rect: Rect, isFullscreen: boolean?, skipScaleValidation: boolean?): SlotId
	local slot = self.nextSlot
	self.nextSlot += 1

	if self.deferCaptures then
		self.slots[slot] = {
			kind = "deferred",
			capture = Screenshot.deferredRect(rect, isFullscreen),
			skipScaleValidation = not not skipScaleValidation,
		}
	else
		if not (skipScaleValidation or self.isScaleValidated) then
			Screenshot.validateStudioCaptureScaleAsync()
			self.isScaleValidated = true
		end

		self.slots[slot] = {
			kind = "image",
			image = Screenshot.rect(rect, function()
				return getCanvasUriAsync(self)
			end, isFullscreen, skipScaleValidation),
		}
	end

	return slot
end

function Recipe.isDeferred(self: Recipe)
	return self.deferCaptures
end

function Recipe.output(self: Recipe, slot: SlotId)
	self.compose = { kind = "slot", slot = slot }
end

function Recipe.reverseBlend(self: Recipe, inputs: ReverseBlendInputs, colorCorrection: ColorCorrectionEffect)
	self.compose = {
		kind = "reverseBlend",
		inputs = table.clone(inputs),
		colorCorrection = {
			Brightness = colorCorrection.Brightness,
			Contrast = colorCorrection.Contrast,
			Saturation = colorCorrection.Saturation,
			TintColor = colorCorrection.TintColor,
		},
	}
end

function Recipe.setAlphaBleed(self: Recipe, enabled: boolean?)
	self.alphaBleed = not not enabled
end

function Recipe.execute(self: Recipe): EditableImage
	local composeStep = assert(self.compose, "Recipe has no output.")

	local output: EditableImage? = nil
	local outputIsSlot = false
	local success, err: string? = pcall(function()
		output, outputIsSlot = compose(self, composeStep)

		if self.alphaBleed then
			Composers.alphaBleed(output :: EditableImage)
		end
	end)

	if not success then
		if output and not outputIsSlot then
			output:Destroy()
		end
		error(err, 0)
	end

	destroyImages(self, output)

	return output :: EditableImage
end

function Recipe.serialize(self: Recipe): SerializedRecipe
	local composeStep = assert(self.compose, "Recipe has no output.")

	local slots = {}
	for slot = 1, self.nextSlot - 1 do
		local source = assert(self.slots[slot], `Recipe is missing slot {slot}.`)
		assert(source.kind == "deferred", "Only deferred recipes can be serialized.")

		local capture = source.capture
		local rect = capture.rect
		slots[slot] = {
			uri = capture.uri,
			rect = if rect then { rect.Min.X, rect.Min.Y, rect.Max.X, rect.Max.Y } else nil,
			viewportSize = fromVector2(capture.viewportSize),
			scaleOS = fromVector2(capture.scaleOS),
			skipScaleValidation = source.skipScaleValidation,
		}
	end

	local serializedCompose: SerializedCompose
	if composeStep.kind == "slot" then
		serializedCompose = { kind = "slot", slot = composeStep.slot }
	else
		local colorCorrection = composeStep.colorCorrection
		local tintColor = colorCorrection.TintColor
		serializedCompose = {
			kind = "reverseBlend",
			inputs = table.clone(composeStep.inputs),
			colorCorrection = {
				brightness = colorCorrection.Brightness,
				contrast = colorCorrection.Contrast,
				saturation = colorCorrection.Saturation,
				tintColor = { tintColor.R, tintColor.G, tintColor.B },
			},
		}
	end

	return {
		version = SERIALIZED_VERSION,
		slots = slots,
		compose = serializedCompose,
		alphaBleed = self.alphaBleed,
	}
end

function Recipe.deserialize(data: SerializedRecipe): Recipe
	assert(data.version == SERIALIZED_VERSION, `Unsupported recipe version {data.version}.`)

	local self = Recipe.new()
	self.deferCaptures = false

	for slot, serialized in data.slots do
		local rect = serialized.rect
		self.slots[slot] = {
			kind = "deferred",
			capture = {
				uri = serialized.uri,
				rect = if rect then Rect.new(rect[1], rect[2], rect[3], rect[4]) else nil,
				viewportSize = toVector2(serialized.viewportSize),
				scaleOS = toVector2(serialized.scaleOS),
			},
			skipScaleValidation = serialized.skipScaleValidation,
		}
	end
	self.nextSlot = #data.slots + 1

	local serializedCompose = data.compose
	if serializedCompose.kind == "slot" then
		self.compose = { kind = "slot", slot = serializedCompose.slot }
	else
		local colorCorrection = serializedCompose.colorCorrection
		local tint = colorCorrection.tintColor
		self.compose = {
			kind = "reverseBlend",
			inputs = table.clone(serializedCompose.inputs),
			colorCorrection = {
				Brightness = colorCorrection.brightness,
				Contrast = colorCorrection.contrast,
				Saturation = colorCorrection.saturation,
				TintColor = Color3.new(tint[1], tint[2], tint[3]),
			},
		}
	end

	self.alphaBleed = data.alphaBleed

	return self
end

function Recipe.Destroy(self: Recipe)
	destroyImages(self)
end

--

return Recipe
