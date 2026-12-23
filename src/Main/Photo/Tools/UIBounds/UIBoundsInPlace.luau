local CoreGui = game:GetService("CoreGui")
local StarterGui = game:GetService("StarterGui")

local pluginRoot = script:FindFirstAncestor("PluginRoot")
local Trove = require(pluginRoot.Packages.Trove)
local RenderRect = require(pluginRoot.Main.Bindings.Interface.Helpers.RenderRect)
local StateManager = require(pluginRoot.Main.StateManager)

local photoRoot = script:FindFirstAncestor("Photo")
local SceneControl = require(photoRoot.SceneControl)
local UIHider = require(photoRoot.Tools.UIHider)

local ALWAYS_CLIPPED = true
local ALWAYS_CLIP_TEXT = true

local MAX_DISPLAY_ORDER = 2 ^ 31 - 1
local PARTICLE_EMITTER_2D = "ParticleEmitter2D"

-- Class

local UIBoundsClass = {}
UIBoundsClass.__index = UIBoundsClass
UIBoundsClass.ClassName = "UIBounds"

export type UIBounds = typeof(setmetatable(
	{} :: {
		scale: Vector2,
		subject: GuiObject,

		trove: Trove.Trove,
		subjectGui: ScreenGui,
		screenGui: ScreenGui,

		backgroundFrame: Frame,
		boundsMin: Vector2,
		boundsMax: Vector2,
	},
	UIBoundsClass
))

-- Geometry

local function isClipped(frame: GuiObject, root: GuiObject): boolean
	local parent: Instance = frame
	while parent ~= root do
		parent = parent.Parent :: Instance

		if parent:IsA("GuiObject") and (ALWAYS_CLIPPED or parent.ClipsDescendants) then
			if parent:IsA("CanvasGroup") or parent.AbsoluteRotation == 0 then
				return true
			end
		end
	end

	return false
end

local function getQualified(root: GuiObject): { GuiObject }
	local qualified = {}
	local stack: { Instance } = { root }

	while #stack > 0 do
		local popped = table.remove(stack) :: Instance

		if popped:IsA("GuiObject") then
			if popped.Visible and not isClipped(popped, root) then
				table.insert(qualified, popped)
			else
				continue
			end
		elseif not popped:IsA("Folder") then
			continue
		end

		for _, child in popped:GetChildren() do
			table.insert(stack, child)
		end
	end

	return qualified
end

local function isTextFrame(frame: GuiObject): boolean
	return frame:IsA("TextLabel") or frame:IsA("TextButton") or frame:IsA("TextBox")
end

local function getCorners(frame: GuiObject): { Vector2 }
	local absSize = frame.AbsoluteSize
	local absPosition = frame.AbsolutePosition
	local absRotation = frame.AbsoluteRotation

	local center = absPosition + absSize / 2
	local rotator = CFrame.fromEulerAnglesXYZ(0, 0, math.rad(absRotation))

	local corners = {}
	for w = 0, 1 do
		for h = 0, 1 do
			local delta = (absPosition + absSize * Vector2.new(w, h)) - center
			local rDelta = rotator * Vector3.new(delta.X, delta.Y, 0)
			local newCorner = center + Vector2.new(rDelta.X, rDelta.Y)
			table.insert(corners, newCorner)
		end
	end

	return corners
end

local function getTextBoundsCorners(textFrame: TextLabel | TextButton | TextBox)
	local anchorX = 1
	if textFrame.TextXAlignment == Enum.TextXAlignment.Left then
		anchorX = 0
	elseif textFrame.TextXAlignment == Enum.TextXAlignment.Center then
		anchorX = 0.5
	end

	local anchorY = 1
	if textFrame.TextYAlignment == Enum.TextYAlignment.Top then
		anchorY = 0
	elseif textFrame.TextYAlignment == Enum.TextYAlignment.Center then
		anchorY = 0.5
	end

	local absSize = textFrame.AbsoluteSize
	local absPosition = textFrame.AbsolutePosition
	local absRotation = textFrame.AbsoluteRotation

	local center = absPosition + absSize / 2
	local rotator = CFrame.fromEulerAnglesXYZ(0, 0, math.rad(absRotation))

	local textBounds = textFrame.TextBounds
	local anchor = Vector2.new(anchorX, anchorY)
	local tlc = (absSize - textBounds) * anchor

	local corners = {}
	for w = 0, 1 do
		for h = 0, 1 do
			local delta = (absPosition + tlc + textBounds * Vector2.new(w, h)) - center
			local rDelta = rotator * Vector3.new(delta.X, delta.Y, 0)
			local newCorner = center + Vector2.new(rDelta.X, rDelta.Y)
			table.insert(corners, newCorner)
		end
	end

	return corners
end

local function getBounds(qualified: { GuiObject }): (Vector2, Vector2)
	local corners = {}
	for _, frame in qualified do
		for _, corner in getCorners(frame) do
			table.insert(corners, corner)
		end

		if not ALWAYS_CLIP_TEXT and not frame.ClipsDescendants and isTextFrame(frame) then
			for _, corner in getTextBoundsCorners(frame :: TextLabel) do
				table.insert(corners, corner)
			end
		end
	end

	local max = corners[1]
	local min = corners[1]
	for i = 2, #corners do
		max = max:Max(corners[i])
		min = min:Min(corners[i])
	end

	return min, max
end

-- Static

function UIBoundsClass.isSupported(subject: GuiObject): boolean
	local layerCollector = subject:FindFirstAncestorWhichIsA("LayerCollector")
	return layerCollector ~= nil
		and layerCollector:IsA("ScreenGui")
		and layerCollector.Enabled
		and (layerCollector:IsDescendantOf(StarterGui) or layerCollector:IsDescendantOf(CoreGui))
end

-- Constructors

function UIBoundsClass.new(subject: GuiObject, scale: Vector2): UIBounds
	local self = setmetatable({}, UIBoundsClass) :: UIBounds

	assert(
		UIBoundsClass.isSupported(subject),
		"UIBounds: in place capture requires the subject to be inside an enabled ScreenGui."
	)
	local subjectGui = subject:FindFirstAncestorWhichIsA("LayerCollector") :: ScreenGui

	self.scale = scale
	self.subject = subject
	self.subjectGui = subjectGui
	self.trove = Trove.new()

	local uniformScale = self:_resolveUniformScale()

	self.trove:Add(SceneControl.setProperties(StarterGui, { ShowDevelopmentGui = true }))
	self.trove:Add(SceneControl.setProperties(subjectGui, { DisplayOrder = MAX_DISPLAY_ORDER }))

	self:_isolateSubject()
	self:_scaleSubject(uniformScale)

	self.screenGui = self:_createSurface()
	self.boundsMin, self.boundsMax = getBounds(getQualified(subject))
	self.backgroundFrame = self:_createBackgroundFrame()
	self.backgroundFrame.Parent = self.screenGui
	self.trove:Add(UIHider.addExclusion(self.screenGui))

	self:SetColor(Color3.new(1, 1, 1))

	if not self:_isInsideViewport() then
		self:Destroy()
		error(
			`UIBounds: "{subject.Name}" does not fit inside the viewport when captured at scale {scale}.`
				.. " Lower the scale, enlarge the viewport, or move the UI away from the edge.",
			0
		)
	end

	return self
end

-- Private

local function isLayoutSensitive(parent: Instance): boolean
	if parent:FindFirstChildWhichIsA("UIGridStyleLayout") then
		return true
	end

	if parent:IsA("GuiObject") and parent.AutomaticSize ~= Enum.AutomaticSize.None then
		return true
	end

	if parent:IsA("ScrollingFrame") and parent.AutomaticCanvasSize ~= Enum.AutomaticSize.None then
		return true
	end

	return false
end

local function getLayoutParent(instance: Instance): Instance?
	local parent = instance.Parent
	while parent and parent:IsA("Folder") do
		parent = parent.Parent
	end
	return parent
end

local function getHiddenProperties(object: GuiObject): { [string]: any }
	local properties: { [string]: any } = { BackgroundTransparency = 1 }

	if object:IsA("TextLabel") or object:IsA("TextButton") or object:IsA("TextBox") then
		properties.TextTransparency = 1
		properties.TextStrokeTransparency = 1
	elseif object:IsA("ImageLabel") or object:IsA("ImageButton") or object:IsA("ViewportFrame") then
		properties.ImageTransparency = 1
	end

	if object:IsA("ScrollingFrame") then
		properties.ScrollBarImageTransparency = 1
	end

	return properties
end

function UIBoundsClass._hideSelf(self: UIBounds, object: GuiObject)
	self.trove:Add(SceneControl.setProperties(object, getHiddenProperties(object)))
end

function UIBoundsClass._hideBranch(self: UIBounds, instance: Instance, canToggleVisible: boolean)
	if instance:IsA("GuiObject") then
		if canToggleVisible then
			self.trove:Add(SceneControl.setProperties(instance, { Visible = false }))
		elseif instance:IsA("CanvasGroup") then
			self.trove:Add(SceneControl.setProperties(instance, { GroupTransparency = 1 }))
		else
			self:_hideSelf(instance)

			local canToggleChildren = not isLayoutSensitive(instance)
			for _, child in instance:GetChildren() do
				self:_hideBranch(child, canToggleChildren)
			end
		end
	elseif instance:IsA("Folder") then
		for _, child in instance:GetChildren() do
			self:_hideBranch(child, canToggleVisible)
		end
	elseif instance.ClassName == PARTICLE_EMITTER_2D then
		self.trove:Add(SceneControl.setProperties(instance, { Transparency = NumberSequence.new(1) }))
	elseif instance:IsA("UIStroke") then
		self.trove:Add(SceneControl.setProperties(instance, { Enabled = false }))
	elseif instance:IsA("Path2D") then
		self.trove:Add(SceneControl.setProperties(instance, { Visible = false }))
	end
end

function UIBoundsClass._isolateSubject(self: UIBounds)
	local node: Instance = self.subject

	while node ~= self.subjectGui do
		if node:IsA("GuiObject") then
			local properties: { [string]: any } = { Visible = true }

			if node ~= self.subject then
				for property, value in getHiddenProperties(node) do
					properties[property] = value
				end

				if node:IsA("CanvasGroup") then
					properties.GroupTransparency = 0
					properties.GroupColor3 = Color3.new(1, 1, 1)
				elseif not node:IsA("ScrollingFrame") then
					properties.ClipsDescendants = false
				end
			end

			self.trove:Add(SceneControl.setProperties(node, properties))
		end

		local parent = node.Parent :: Instance
		local layoutParent = getLayoutParent(node)
		local canToggleVisible = not (layoutParent and isLayoutSensitive(layoutParent))

		for _, sibling in parent:GetChildren() do
			if sibling ~= node then
				self:_hideBranch(sibling, canToggleVisible)
			end
		end

		node = parent
	end
end

function UIBoundsClass._resolveUniformScale(self: UIBounds): number
	local scaleOS = StateManager.temporary:get().scaleOS
	local uiScale = self.scale / scaleOS

	assert(
		uiScale.X == uiScale.Y,
		`UIBounds: ScreenGui capture only supports uniform scaling, but got scale {self.scale}`
			.. ` (effective {uiScale} after OS scale {scaleOS}). Non-uniform scaling requires a SurfaceGui canvas.`
	)

	return uiScale.X
end

function UIBoundsClass._scaleSubject(self: UIBounds, scale: number)
	if scale == 1 then
		return
	end

	local existing = self.subject:FindFirstChildWhichIsA("UIScale")
	if existing then
		self.trove:Add(SceneControl.setProperties(existing, { Scale = existing.Scale * scale }))
		return
	end

	local uiScale = Instance.new("UIScale")
	uiScale.Scale = scale
	uiScale.Parent = self.subject
	self.trove:Add(uiScale)
end

function UIBoundsClass._isInsideViewport(self: UIBounds): boolean
	local viewportSize = (workspace.CurrentCamera :: Camera).ViewportSize
	local rect = RenderRect.fromAbs(RenderRect.toScreenPosition(self.boundsMin), self.boundsMax - self.boundsMin)
	return rect.Min.X >= 0 and rect.Min.Y >= 0 and rect.Max.X <= viewportSize.X and rect.Max.Y <= viewportSize.Y
end

function UIBoundsClass._createSurface(self: UIBounds)
	local subjectGui = self.subjectGui

	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = "UIBounds"
	screenGui.IgnoreGuiInset = subjectGui.IgnoreGuiInset
	screenGui.ScreenInsets = subjectGui.ScreenInsets
	screenGui.ClipToDeviceSafeArea = subjectGui.ClipToDeviceSafeArea
	screenGui.SafeAreaCompatibility = subjectGui.SafeAreaCompatibility
	screenGui.DisplayOrder = MAX_DISPLAY_ORDER - 1
	screenGui.Parent = subjectGui.Parent

	self.trove:Add(screenGui)

	return screenGui
end

function UIBoundsClass._createBackgroundFrame(self: UIBounds)
	local min = self.boundsMin:Floor()
	local size = self.boundsMax:Ceil() - min

	local backgroundFrame = Instance.new("Frame")
	backgroundFrame.Position = UDim2.fromOffset(min.X, min.Y)
	backgroundFrame.Size = UDim2.fromOffset(size.X + 1, size.Y + 1)
	backgroundFrame.BorderSizePixel = 0

	return backgroundFrame
end

-- Public

function UIBoundsClass.GetRect(self: UIBounds)
	local scaleOS = StateManager.temporary:get().scaleOS
	local screenPosition = RenderRect.toScreenPosition(self.boundsMin)
	return RenderRect.fromAbs(screenPosition * scaleOS, (self.boundsMax - self.boundsMin) * scaleOS)
end

function UIBoundsClass.SetColor(self: UIBounds, color: Color3)
	self.backgroundFrame.BackgroundColor3 = color
end

function UIBoundsClass.GetLayerCollector(self: UIBounds)
	return self.subjectGui
end

function UIBoundsClass.Destroy(self: UIBounds)
	self.trove:Destroy()
end

--

return UIBoundsClass
