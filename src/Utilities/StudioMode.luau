local Players = game:GetService("Players") :: Players
local RunService = game:GetService("RunService") :: RunService

local IS_EDIT_MODE = RunService:IsStudio() and RunService:IsEdit()
local IS_PLAYTEST_MODE = RunService:IsStudio() and RunService:IsRunning() and RunService:IsClient()

local StudioMode = {}

function StudioMode.isEditMode()
	return IS_EDIT_MODE
end

function StudioMode.isPlaytestMode()
	return IS_PLAYTEST_MODE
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
