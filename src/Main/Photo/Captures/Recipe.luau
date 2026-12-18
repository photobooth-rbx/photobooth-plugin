local Composers = require(script.Parent.Composers)
local Screenshot = require(script.Parent.Screenshot)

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

type Source = {
	kind: "image",
	image: EditableImage,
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
	return source.image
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
	self.compose = nil
	self.alphaBleed = false
	return self
end

function Recipe.capture(self: Recipe, rect: Rect, isFullscreen: boolean?, skipScaleValidation: boolean?): SlotId
	local image = Screenshot.rect(rect, isFullscreen, skipScaleValidation)

	local slot = self.nextSlot
	self.nextSlot += 1
	self.slots[slot] = { kind = "image", image = image }

	return slot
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

	for _, source in self.slots do
		if source.image ~= output then
			source.image:Destroy()
		end
	end
	table.clear(self.slots)

	return output :: EditableImage
end

function Recipe.Destroy(self: Recipe)
	for _, source in self.slots do
		source.image:Destroy()
	end
	table.clear(self.slots)
end

--

return Recipe
