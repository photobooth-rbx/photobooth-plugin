local HttpService = game:GetService("HttpService")

local pluginRoot = script:FindFirstAncestor("PluginRoot")
local StateManager = require(pluginRoot.Main.StateManager)

local Recipe = require(script.Parent.Captures.Recipe)

local KEY_PREFIX = "egomoose_photobooth_deferred"
local REGISTRY_KEY = `{KEY_PREFIX}_sessions`
local INDEX_KEY = `{KEY_PREFIX}_keys`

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

type QueueEntry = {
	id: string,
	recipe: Recipe.SerializedRecipe,
	name: string?,
	path: { string }?,
	detached: boolean?,
}

type Queue = { QueueEntry }

type Placement = {
	name: string,
	path: { string }?,
}

export type PendingCapture = {
	deferredCaptureId: string,
}

export type CaptureResult = EditableImage | PendingCapture

export type FlushedCapture = {
	image: EditableImage,
	name: string?,
	parent: Instance?,
}

local DeferredCaptures = {}

local activePlugin: Plugin? = nil
local activeEditSessionId: string? = nil
local activeClientId: string? = nil
local sessionScaleOS: Vector2? = nil

local pendingClients: { [string]: true } = {}
local indexedKeys: { [string]: true } = {}

local placeholders: { [string]: Instance } = {}
local placements: { [string]: Placement } = {}
local isPlacementWriteScheduled = false
local hasAnnouncedDeferral = false

-- Private

local function getSetting(key: string): any
	return (activePlugin :: Plugin):GetSetting(key)
end

local function setSetting(key: string, value: any)
	(activePlugin :: Plugin):SetSetting(key, value)
end

local function readIndex(): { [string]: true }
	local index = getSetting(INDEX_KEY)
	return if type(index) == "table" then index else {}
end

local function storeValue(key: string, value: any)
	if value ~= nil and not indexedKeys[key] then
		local index = readIndex()
		index[key] = true
		setSetting(INDEX_KEY, index)
		indexedKeys[key] = true
	end

	setSetting(key, value)

	if value == nil then
		local index = readIndex()
		index[key] = nil
		setSetting(INDEX_KEY, if next(index) then index else nil)
		indexedKeys[key] = nil
	end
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
	storeValue(getPlayKey(editSessionId), nil)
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

local function resolveParent(path: { string }?): Instance?
	if not path or #path == 0 then
		return nil
	end

	local success, parent = pcall(function(): Instance?
		local current = game:FindService(path[1])
		if not current then
			return nil
		end

		for i = 2, #path do
			local child = current:FindFirstChild(path[i])
			if not child then
				local folder = Instance.new("Folder")
				folder.Name = path[i]
				folder.Parent = current
				child = folder
			end
			current = child :: Instance
		end

		return current
	end)

	return if success then parent else nil
end

local function flushClient(clientId: string, onFlush: ({ FlushedCapture }) -> ())
	local queueKey = getQueueKey(clientId)
	local queue = readQueue(clientId)
	local flushed: { FlushedCapture } = {}

	while #queue > 0 do
		local entry = table.remove(queue, 1) :: QueueEntry
		if not entry.detached then
			local success, result = pcall(processRecipe, entry.recipe)
			if success then
				table.insert(flushed, {
					image = result,
					name = entry.name,
					parent = resolveParent(entry.path),
				})
			else
				warn(`Photobooth: Failed to process a capture from the playtest. {formatError(result)}`)
			end
		end

		storeValue(queueKey, if #queue > 0 then queue else nil)
	end

	if #flushed > 0 then
		onFlush(flushed)
	end
end

local function getPlacement(instance: Instance): Placement
	local path = {}
	local current = instance.Parent

	while current and current.Parent ~= game do
		table.insert(path, 1, current.Name)
		current = current.Parent
	end

	if current then
		table.insert(path, 1, current.ClassName)
	end

	return {
		name = instance.Name,
		path = if current then path else nil,
	}
end

local function writePlacements(clientId: string)
	local queue = readQueue(clientId)
	for _, entry in queue do
		local placement = placements[entry.id]
		if placement then
			entry.name = placement.name
			entry.path = placement.path
			entry.detached = placement.path == nil
		end
	end
	storeValue(getQueueKey(clientId), queue)
end

local function refreshPlacement(id: string)
	local placeholder = placeholders[id]
	if not placeholder then
		return
	end

	local clientId = activeClientId
	if not clientId then
		return
	end

	placements[id] = getPlacement(placeholder)

	if not isPlacementWriteScheduled then
		isPlacementWriteScheduled = true
		task.defer(function()
			isPlacementWriteScheduled = false
			if activeClientId == clientId then
				writePlacements(clientId)
			end
		end)
	end
end

local function collectStorageKeys(): { [string]: true }
	local keys: { [string]: true } = {
		[REGISTRY_KEY] = true,
		[INDEX_KEY] = true,
	}

	for key in readIndex() do
		keys[key] = true
	end

	for sessionId in readRegistry() do
		local playKey = getPlayKey(sessionId)
		keys[playKey] = true

		local record = getSetting(playKey)
		if type(record) == "table" and type(record.clientId) == "string" then
			keys[getQueueKey(record.clientId)] = true
		end
	end

	return keys
end

local function writePlayRecord(editSessionId: string, clientId: string, ended: boolean)
	local record: PlayRecord = {
		clientId = clientId,
		heartbeat = os.time(),
		ended = ended,
	}

	storeValue(getPlayKey(editSessionId), record)
end

-- Public

function DeferredCaptures.startEdit(plugin: Plugin, onFlush: ({ FlushedCapture }) -> ())
	activePlugin = plugin

	local editSessionId = HttpService:GenerateGUID(false)
	activeEditSessionId = editSessionId

	plugin.Unloading:Connect(function()
		activeEditSessionId = nil
		removeEditSession(editSessionId)
	end)

	task.spawn(function()
		while activeEditSessionId == editSessionId do
			local success, err: string? = pcall(writeEditHeartbeat, editSessionId)
			if not success then
				warn(`Photobooth: Failed to update the playtest capture session. {err}`)
			end
			task.wait(HEARTBEAT_INTERVAL)
		end
	end)

	task.spawn(function()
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

						local success, err: string? = pcall(flushClient, clientId, onFlush)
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
		writePlacements(clientId)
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

function DeferredCaptures.enqueue(recipe: Recipe.Recipe): PendingCapture
	local clientId = assert(activeClientId, "Deferred captures are not active in this session.")
	local id = HttpService:GenerateGUID(false)

	local queue = readQueue(clientId)
	table.insert(queue, { id = id, recipe = recipe:serialize() })
	storeValue(getQueueKey(clientId), queue)

	if not hasAnnouncedDeferral then
		hasAnnouncedDeferral = true
		print("Photobooth: Captures taken during a playtest are processed in edit mode when the playtest stops.")
	end

	return { deferredCaptureId = id }
end

function DeferredCaptures.isPending(result: CaptureResult): boolean
	return typeof(result) == "table" and type((result :: any).deferredCaptureId) == "string"
end

function DeferredCaptures.trackPlaceholder(pending: PendingCapture, placeholder: Instance)
	local id = pending.deferredCaptureId
	placeholders[id] = placeholder

	placeholder:GetPropertyChangedSignal("Name"):Connect(function()
		refreshPlacement(id)
	end)
	placeholder.AncestryChanged:Connect(function()
		refreshPlacement(id)
	end)

	refreshPlacement(id)
end

function DeferredCaptures.getStorageSize(): number
	if not activePlugin then
		return 0
	end

	local total = 0
	for key in collectStorageKeys() do
		local value = getSetting(key)
		if value ~= nil then
			total += #key + #HttpService:JSONEncode(value)
		end
	end
	return total
end

function DeferredCaptures.clearStorage()
	if not activePlugin then
		return
	end

	local now = os.time()
	local liveRegistry: { [string]: SessionEntry } = {}
	local keep: { [string]: true } = {}

	for sessionId, entry in readRegistry() do
		if
			type(entry) == "table"
			and type(entry.heartbeat) == "number"
			and now - entry.heartbeat <= EDIT_STALE_TIME
		then
			liveRegistry[sessionId] = entry

			local playKey = getPlayKey(sessionId)
			keep[playKey] = true

			local record = getSetting(playKey)
			if type(record) == "table" and type(record.clientId) == "string" then
				keep[getQueueKey(record.clientId)] = true
			end
		end
	end

	if activeEditSessionId then
		keep[getPlayKey(activeEditSessionId)] = true
	end

	for clientId in pendingClients do
		keep[getQueueKey(clientId)] = true
	end

	for key in collectStorageKeys() do
		if not keep[key] then
			setSetting(key, nil)
		end
	end

	local index: { [string]: true } = {}
	for key in keep do
		if getSetting(key) ~= nil then
			index[key] = true
		end
	end

	table.clear(indexedKeys)
	setSetting(INDEX_KEY, if next(index) then index else nil)
	setSetting(REGISTRY_KEY, if next(liveRegistry) then liveRegistry else nil)
end

--

return DeferredCaptures
