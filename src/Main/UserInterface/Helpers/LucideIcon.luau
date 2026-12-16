local pluginRoot = script:FindFirstAncestor("PluginRoot")
local Lucide = require(pluginRoot.Packages.Lucide)

local SOURCE_SIZE = 48

export type Icon = {
	Url: string,
	ImageRectSize: Vector2,
	ImageRectOffset: Vector2,
	Size: Vector2,
}

local LucideIcon = {}

function LucideIcon.get(name: string, size: number): Icon
	local asset = assert(Lucide.GetAsset(name, SOURCE_SIZE), `Unknown Lucide icon "{name}"`)
	return {
		Url = asset.Url,
		ImageRectSize = asset.ImageRectSize,
		ImageRectOffset = asset.ImageRectOffset,
		Size = asset.ImageRectSize * (size / SOURCE_SIZE),
	}
end

return LucideIcon
