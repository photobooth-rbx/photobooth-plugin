local HttpService = game:GetService("HttpService")

local pluginRoot = script:FindFirstAncestor("PluginRoot")
local StateManager = require(pluginRoot.Main.StateManager)

local Recipe = require(script.Parent.Captures.Recipe)

local KEY_PREFIX = "egomoose_photobooth_deferred"
local REGISTRY_KEY = `{KEY_PREFIX}_sessions`

local HEARTBEAT_INTERVAL = 2
local POLL_INTERVAL = 1
local PLAY_STALE_TIME = 10
local EDIT_STALE_TIME = 30
local REGISTRY_PRUNE_TIME = 120
local PROCESS_EPOCH_TOLERANCE = 1

type SessionEntry = {
	processEpoch: number,
	heartbeat: number,
	scaleOS: { number },
}

type PlayRecord = {
	clientId: string,
	heartbeat: number,
	ended: boolean,
}

type Queue = { Recipe.SerializedRecipe }

local DeferredCaptures = {}

local activePlugin: Plugin? = nil
local activeEditSessionId: string? = nil
local activeClientId: string? = nil
local sessionScaleOS: Vector2? = nil

-- Private

local function getSetting(key: string): any
	return (activePlugin :: Plugin):GetSetting(key)
end

local function setSetting(key: string, value: any)
	(activePlugin :: Plugin):SetSetting(key, value)
end

local function getProcessEpoch()
	return DateTime.now().UnixTimestampMillis / 1000 - os.clock()
end

local function readRegistry(): { [string]: SessionEntry }
	local registry = getSetting(REGISTRY_KEY)
	return if type(registry) == "table" then registry else {}
end

local function getPlayKey(editSessionId: string)
	return `{KEY_PREFIX}_play_{editSessionId}`
end

local function getQueueKey(clientId: string)
	return `{KEY_PREFIX}_queue_{clientId}`
end

local function readQueue(clientId: string): Queue
	local queue = getSetting(getQueueKey(clientId))
	return if type(queue) == "table" then queue else {}
end

local function formatError(err: any)
	local message = tostring(err)
	return if message:sub(1, 6) == "WARN: " then message:sub(7) else message
end

local function writeEditHeartbeat(editSessionId: string)
	local now = os.time()
	local registry = readRegistry()

	for sessionId, entry in registry do
		if
			type(entry) ~= "table"
			or type(entry.heartbeat) ~= "number"
			or now - entry.heartbeat > REGISTRY_PRUNE_TIME
		then
			registry[sessionId] = nil
		end
	end

	local scaleOS = StateManager.temporary:get().scaleOS
	registry[editSessionId] = {
		processEpoch = getProcessEpoch(),
		heartbeat = now,
		scaleOS = { scaleOS.X, scaleOS.Y },
	}

	setSetting(REGISTRY_KEY, registry)
end

local function removeEditSession(editSessionId: string)
	local registry = readRegistry()
	registry[editSessionId] = nil
	setSetting(REGISTRY_KEY, if next(registry) then registry else nil)
	setSetting(getPlayKey(editSessionId), nil)
end

local function findEditSession(): (string?, SessionEntry?, string?)
	local processEpoch = getProcessEpoch()
	local now = os.time()

	local matchId, matchEntry = nil, nil
	for sessionId, entry in readRegistry() do
		if type(entry) ~= "table" or type(entry.processEpoch) ~= "number" or type(entry.heartbeat) ~= "number" then
			continue
		end

		local isSameProcess = math.abs(entry.processEpoch - processEpoch) <= PROCESS_EPOCH_TOLERANCE
		if isSameProcess and now - entry.heartbeat <= EDIT_STALE_TIME then
			if matchId then
				return nil, nil, "more than one edit session is running in this Studio window"
			end
			matchId, matchEntry = sessionId, entry
		end
	end

	if not matchId then
		return nil, nil, "the Studio edit session that started it could not be found"
	end

	return matchId, matchEntry, nil
end

local function processRecipe(serialized: Recipe.SerializedRecipe)
	local recipe = Recipe.deserialize(serialized)
	local success, result = pcall(Recipe.execute, recipe)
	recipe:Destroy()

	if not success then
		error(result, 0)
	end

	return result
end

local function flushClient(clientId: string, onFlush: ({ EditableImage }) -> ())
	local queueKey = getQueueKey(clientId)
	local queue = readQueue(clientId)
	local images = {}

	while #queue > 0 do
		local serialized = table.remove(queue, 1) :: Recipe.SerializedRecipe
		local success, result = pcall(processRecipe, serialized)

		if success then
			table.insert(images, result)
		else
			warn(`Photobooth: Failed to process a capture from the playtest. {formatError(result)}`)
		end

		setSetting(queueKey, if #queue > 0 then queue else nil)
	end

	if #images > 0 then
		onFlush(images)
	end
end

local function writePlayRecord(editSessionId: string, clientId: string, ended: boolean)
	local record: PlayRecord = {
		clientId = clientId,
		heartbeat = os.time(),
		ended = ended,
	}

	setSetting(getPlayKey(editSessionId), record)
end

-- Public

function DeferredCaptures.startEdit(plugin: Plugin, onFlush: ({ EditableImage }) -> ())
	activePlugin = plugin

	local editSessionId = HttpService:GenerateGUID(false)
	activeEditSessionId = editSessionId

	plugin.Unloading:Connect(function()
		activeEditSessionId = nil
		removeEditSession(editSessionId)
	end)

	task.spawn(function()
		while activeEditSessionId == editSessionId do
			local success, err = pcall(writeEditHeartbeat, editSessionId)
			if not success then
				warn(`Photobooth: Failed to update the playtest capture session. {err}`)
			end
			task.wait(HEARTBEAT_INTERVAL)
		end
	end)

	task.spawn(function()
		local pendingClients: { [string]: true } = {}
		local flushedClients: { [string]: true } = {}

		while activeEditSessionId == editSessionId do
			local record = getSetting(getPlayKey(editSessionId)) :: PlayRecord?
			local liveClientId = nil

			if type(record) == "table" and type(record.clientId) == "string" then
				if not flushedClients[record.clientId] then
					pendingClients[record.clientId] = true
				end

				if not record.ended and os.time() - record.heartbeat <= PLAY_STALE_TIME then
					liveClientId = record.clientId
				end
			end

			if not StateManager.temporary:get().isCapturing then
				for clientId in pendingClients do
					if clientId ~= liveClientId then
						pendingClients[clientId] = nil
						flushedClients[clientId] = true

						local success, err = pcall(flushClient, clientId, onFlush)
						if not success then
							warn(`Photobooth: Failed to process playtest captures. {formatError(err)}`)
						end
					end
				end
			end

			task.wait(POLL_INTERVAL)
		end
	end)
end

function DeferredCaptures.startClient(plugin: Plugin): (boolean, string?)
	activePlugin = plugin

	local editSessionId, entry, reason = findEditSession()
	if not editSessionId or not entry then
		return false, reason
	end

	local clientId = HttpService:GenerateGUID(false)

	activeClientId = clientId
	sessionScaleOS = Vector2.new(entry.scaleOS[1], entry.scaleOS[2])

	writePlayRecord(editSessionId, clientId, false)

	plugin.Unloading:Connect(function()
		activeClientId = nil
		writePlayRecord(editSessionId, clientId, true)
	end)

	task.spawn(function()
		while activeClientId == clientId do
			task.wait(HEARTBEAT_INTERVAL)
			if activeClientId == clientId then
				writePlayRecord(editSessionId, clientId, false)
			end
		end
	end)

	return true, nil
end

function DeferredCaptures.getSessionScaleOS(): Vector2?
	return sessionScaleOS
end

function DeferredCaptures.enqueue(recipe: Recipe.Recipe): number
	local clientId = assert(activeClientId, "Deferred captures are not active in this session.")

	local queue = readQueue(clientId)
	table.insert(queue, recipe:serialize())
	setSetting(getQueueKey(clientId), queue)

	return #queue
end

--

return DeferredCaptures
