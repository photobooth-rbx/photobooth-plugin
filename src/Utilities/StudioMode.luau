local Players = game:GetService("Players") :: Players
local RunService = game:GetService("RunService") :: RunService

local StudioMode = {}

function StudioMode.isEditMode()
	return RunService:IsStudio() and RunService:IsEdit()
end

function StudioMode.isClientPlayMode()
	return RunService:IsStudio() and RunService:IsRunning() and RunService:IsClient()
end

function StudioMode.isTeamCreate()
	return not not (
		RunService:IsStudio()
		and RunService:IsEdit()
		and Players.LocalPlayer
		and not Players.LocalPlayer:FindFirstChildWhichIsA("PlayerGui")
	)
end

return StudioMode
