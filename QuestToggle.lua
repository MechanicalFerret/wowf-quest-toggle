-- Quest Toggle: track/untrack all quests (or one zone's) from the map's quest
-- log, and keep the tracked quests sorted in the game's own objective tracker
-- (by reordering the quest watch list, which the tracker follows), with a
-- sound when a tracked objective completes.
--
-- While no quest is tracked (or nothing needs watching) the noisy events are
-- unregistered and the timers stopped: nothing runs until a watch is added.
local ADDON, ns = ...

local C_QuestLog, C_Timer, C_SuperTrack = C_QuestLog, C_Timer, C_SuperTrack
local GetNumWatches = C_QuestLog.GetNumQuestWatches
local WatchIDAt = C_QuestLog.GetQuestIDForQuestWatchIndex
local tsort, strlower, concat = table.sort, string.lower, table.concat
local huge = math.huge

local MAX_WATCHES = (Constants and Constants.QuestWatchConsts and Constants.QuestWatchConsts.MAX_QUEST_WATCHES) or 25

local SORTS = {
	{ id = "none",          text = "Off (game order)" },
	{ id = "zone",          text = "by Zone" },
	{ id = "level",         text = "by Level" },
	{ id = "levelReversed", text = "by Level (reversed)" },
	{ id = "title",         text = "by Title" },
	{ id = "distance",      text = "by Distance" },
}
local COMPLETED = {
	{ id = "none",   text = "Keep in place" },
	{ id = "top",    text = "Completed at top" },
	{ id = "bottom", text = "Completed at bottom" },
}
ns.SORTS, ns.COMPLETED = SORTS, COMPLETED
local DEFAULTS = {
	sort = "zone",
	sortCompleted = "none",
	currentZoneFirst = true,
	zoneOnly = false,
	objectiveSound = true,
}

local db = { pinned = {} }   -- (the saved settings once logged in)

local function Print(msg)
	DEFAULT_CHAT_FRAME:AddMessage("|cff33ff99Quest Toggle:|r " .. msg)
end

---------------------------------------------------------------------------
-- Track / untrack
---------------------------------------------------------------------------

-- Quest IDs of the log: all of them, or only those under one zone header
-- (matched by log index, else header title)
local function QuestIDs(headerIndex, headerTitle, onlyHeader)
	local ids, inSection = {}, not onlyHeader
	local num = C_QuestLog.GetNumQuestLogEntries()
	if onlyHeader then
		local info = headerIndex and C_QuestLog.GetInfo(headerIndex)
		if not (info and info.isHeader) then
			headerIndex = nil
			for i = 1, num do
				info = C_QuestLog.GetInfo(i)
				if info and info.isHeader and info.title == headerTitle then headerIndex = i break end
			end
			if not headerIndex then return ids end
		end
	end
	for i = onlyHeader and headerIndex + 1 or 1, num do
		local info = C_QuestLog.GetInfo(i)
		if info then
			if info.isHeader then
				if onlyHeader then break end
			elseif not info.isHidden and info.questID then
				ids[#ids + 1] = info.questID
			end
		end
	end
	return ids
end

-- Any watched quest in the list turns them all off; none watched turns them all on
local function ToggleIDs(ids, label)
	if db.zoneOnly then Print("unavailable while Only Show Current Zone is on.") return end   -- (that option decides what is tracked)
	local watched = {}
	for _, id in ipairs(ids) do
		if C_QuestLog.GetQuestWatchType(id) ~= nil then watched[#watched + 1] = id end
	end
	if #watched > 0 then
		for _, id in ipairs(watched) do
			if not db.pinned[id] then C_QuestLog.RemoveQuestWatch(id) end   -- (pinned quests stay tracked)
		end
		Print(label .. " untracked.")
		return
	end
	local added = 0
	for _, id in ipairs(ids) do
		if GetNumWatches() >= MAX_WATCHES then break end
		C_QuestLog.AddQuestWatch(id)
		added = added + 1
	end
	if added < #ids then
		Print(("tracking %d of %d quests (limit %d)."):format(added, #ids, MAX_WATCHES))
	else
		Print(label .. " tracked.")
	end
end

function QuestToggle_Toggle()
	ToggleIDs(QuestIDs(), "all quests")
end

---------------------------------------------------------------------------
-- Sorting: keep the watch list in the chosen order
---------------------------------------------------------------------------

-- Zone headers collapse out of the quest log's list: remember each quest's
-- zone from when it was last seen so collapsing a header doesn't regroup it.
local zoneCache = {}

local function ScanLog()
	local log, current = {}, nil
	for i = 1, C_QuestLog.GetNumQuestLogEntries() do
		local entry = C_QuestLog.GetInfo(i)
		if entry then
			if entry.isHeader then
				current = entry.title
			elseif entry.questID then
				log[entry.questID] = entry
				if current then zoneCache[entry.questID] = current end
			end
		end
	end
	return log
end

local function Distance(questID)
	local sq, onContinent = C_QuestLog.GetDistanceSqToQuest(questID)
	return (sq and onContinent) and sq or huge
end

-- Order: the focused quest, then pinned quests, then the other tracked quests.
-- Within the pinned and the other group, completed quests and the chosen sort apply.
-- Comparators return a negative, zero or positive number.
local function Compare(a, b) return a < b and -1 or a > b and 1 or 0 end

local function ByTitle(a, b)
	local c = Compare(a.title, b.title)
	return c ~= 0 and c or Compare(a.questID, b.questID)
end

local COMPARATORS = {
	zone = function(a, b)
		if db.currentZoneFirst and a.inZone ~= b.inZone then return a.inZone and -1 or 1 end
		if a.zone ~= b.zone then
			-- (quests with no known zone last)
			if a.zone == "" then return 1 end
			if b.zone == "" then return -1 end
			return Compare(a.zone, b.zone)
		end
		local c = Compare(a.level, b.level)
		return c ~= 0 and c or ByTitle(a, b)
	end,
	level = function(a, b)
		local c = Compare(a.level, b.level)
		return c ~= 0 and c or ByTitle(a, b)
	end,
	levelReversed = function(a, b)
		local c = Compare(b.level, a.level)
		return c ~= 0 and c or ByTitle(a, b)
	end,
	title = ByTitle,
	distance = function(a, b)
		local c = Compare(a.distance, b.distance)
		return c ~= 0 and c or ByTitle(a, b)
	end,
}

-- Whether the quest is in the log at all (unlike the log index, true under a collapsed
-- header). Without the API nothing is treated as gone.
local function OnQuest(id)
	if C_QuestLog.IsOnQuest then return C_QuestLog.IsOnQuest(id) and true or false end
	return true
end

local function FocusedQuestID()
	local id = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID()
	return (id and id ~= 0) and id or nil
end

local function MapOpen()
	return WorldMapFrame and WorldMapFrame:IsShown() or false
end

local lowerCache = {}
local function Lower(text)
	local c = lowerCache[text]
	if not c then c = strlower(text) lowerCache[text] = c end
	return c
end

-- One snapshot of a watched quest: everything the comparators read
local function Describe(id, order, log, playerZone, byDistance)
	local entry = log[id]
	local zone = zoneCache[id] or ""
	local done = C_QuestLog.IsComplete(id) or (C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(id))
	return {
		questID = id,
		order = order,
		title = Lower((entry and entry.title) or C_QuestLog.GetTitleForQuestID(id) or ""),
		zone = Lower(zone),
		level = entry and (entry.level or entry.difficultyLevel) or 0,
		inZone = (zone ~= "" and zone == playerZone) or (entry and entry.isOnMap) and true or false,
		distance = byDistance and Distance(id) or huge,
		completed = done and true or false,
		pinned = db.pinned[id] and true or false,
	}
end

local syncing   -- (our own re-adds fire watch events: the zone filter ignores them)
local lastKey, lastTime = nil, 0   -- the last order applied: an order the game doesn't take isn't retried at once
local waitingForMap

local function Sync(now)
	if GetNumWatches() < 2 or InCombatLockdown() then return end   -- (PLAYER_REGEN_ENABLED retries)
	-- Each watch change fires QUEST_WATCH_LIST_CHANGED and an open map rebuilds its
	-- whole quest log on each: wait until it closes (unless a pin asks for it now).
	if MapOpen() and not now then
		waitingForMap = waitingForMap or C_Timer.NewTicker(0.25, function(t)
			if MapOpen() then return end
			t:Cancel()
			waitingForMap = nil
			Sync()
		end)
		return
	end

	-- Pins of quests that left the log go (not while the log is still empty after a loading screen)
	if C_QuestLog.GetNumQuestLogEntries() > 0 then
		for id in pairs(db.pinned) do
			if not OnQuest(id) then db.pinned[id] = nil end
		end
	end

	local log, playerZone = ScanLog(), GetRealZoneText() or ""
	local byDistance = db.sort == "distance"
	local current, described = {}, {}
	for i = 1, GetNumWatches() do
		local id = WatchIDAt(i)
		if id then
			current[#current + 1] = id
			described[#described + 1] = Describe(id, #current, log, playerZone, byDistance)
		end
	end

	local focused = FocusedQuestID()
	local cmp, completedMode = COMPARATORS[db.sort], db.sortCompleted
	for _, d in ipairs(described) do
		d.tier = (d.questID == focused) and 1 or d.pinned and 2 or 3
	end
	tsort(described, function(a, b)
		if a.tier ~= b.tier then return a.tier < b.tier end
		if completedMode ~= "none" and a.completed ~= b.completed then
			return a.completed == (completedMode == "top")
		end
		if cmp then
			local c = cmp(a, b)
			if c ~= 0 then return c < 0 end
		end
		return a.order < b.order   -- (stable)
	end)

	local target = {}
	for i, d in ipairs(described) do target[i] = d.questID end

	-- Re-add from the last quest out of place up (a new watch goes to the top of the list)
	local last
	for i = #target, 1, -1 do
		if current[i] ~= target[i] then last = i break end
	end
	if not last then return end
	local key, t = concat(target, ","), GetTime()
	if key == lastKey and t - lastTime < 2 then return end
	lastKey, lastTime = key, t

	syncing = true
	for i = last, 1, -1 do
		local id = target[i]
		local watchType = C_QuestLog.GetQuestWatchType and C_QuestLog.GetQuestWatchType(id)
		C_QuestLog.RemoveQuestWatch(id)
		C_QuestLog.AddQuestWatch(id, watchType)
	end
	syncing = false

	-- The game drops the focus of a quest whose watch is removed: restore it
	if focused then
		local function Refocus()
			if not FocusedQuestID() and OnQuest(focused) then
				C_SuperTrack.SetSuperTrackedQuestID(focused)
			end
		end
		Refocus()
		C_Timer.After(0, Refocus)
	end
end

local pending
local function RequestSync()
	if pending or GetNumWatches() < 2 then return end
	pending = true
	C_Timer.After(0.3, function()
		pending = false
		Sync()
	end)
end

---------------------------------------------------------------------------
-- Only show the current zone: quests of other zones are untracked and
-- remembered (db.zoneHidden), then tracked again when you enter their zone
-- or turn the option off.
---------------------------------------------------------------------------
local filtering
local UpdateToggleButtons

-- Names that count as "here": the zone texts plus the current map and its parents
-- (so an area inside a city, such as a hall, still belongs to the city's zone)
local function HereNames()
	local names = {}
	local function add(n) if n and n ~= "" then names[n] = true end end
	add(GetRealZoneText())
	add(GetZoneText())
	local mapID = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	for _ = 1, 6 do
		local info = mapID and mapID > 0 and C_Map.GetMapInfo(mapID)
		if not info then break end
		add(info.name)
		mapID = info.parentMapID
	end
	return names
end

-- Quests with a marker on the current zone's map (or the maps around it, up to the
-- continent): an Orgrimmar quest pointing into the Barrens counts in the Barrens too
local function HereMarkers()
	local ids = {}
	if not (C_QuestLog.GetQuestsOnMap and C_Map and C_Map.GetBestMapForUnit) then return ids end
	local mapID = C_Map.GetBestMapForUnit("player")
	for _ = 1, 6 do
		local info = mapID and mapID > 0 and C_Map.GetMapInfo(mapID)
		if not info or (info.mapType or 3) < 3 then break end   -- (not continent or world)
		local ok, list = pcall(C_QuestLog.GetQuestsOnMap, mapID)
		for _, q in ipairs(ok and list or {}) do
			if q.questID then ids[q.questID] = true end
		end
		mapID = info.parentMapID
	end
	return ids
end

local function ZoneFilter()
	if filtering or syncing or not db.sort then return end
	local hidden = db.zoneHidden
	if not db.zoneOnly and not (hidden and next(hidden)) then return end
	if InCombatLockdown() then return end   -- (PLAYER_REGEN_ENABLED retries)
	filtering = true
	hidden = hidden or {}
	db.zoneHidden = hidden

	ScanLog()
	local here, markers = HereNames()
	local focused = FocusedQuestID()
	-- true / false, or nil while the quest's zone is not known yet (the log is
	-- empty right after a loading screen): then the quest is left as it is
	local function InZone(id)
		if not db.zoneOnly or db.pinned[id] or id == focused then return true end   -- (pinned and focused quests are never hidden)
		local zone = zoneCache[id]
		if zone and here[zone] then return true end
		markers = markers or HereMarkers()   -- (only looked up when a quest isn't plainly here)
		if markers[id] then return true end
		if zone then return false end
		return nil   -- (zone not known yet)
	end

	local out = {}
	for i = 1, GetNumWatches() do
		local id = WatchIDAt(i)
		if id and InZone(id) == false then out[#out + 1] = id end
	end
	for _, id in ipairs(out) do
		hidden[id] = C_QuestLog.GetQuestWatchType(id) or true
		C_QuestLog.RemoveQuestWatch(id)
	end
	for id, watchType in pairs(hidden) do
		if not OnQuest(id) then
			hidden[id] = nil   -- (abandoned or turned in)
		elseif InZone(id) == true and GetNumWatches() < MAX_WATCHES then
			C_QuestLog.AddQuestWatch(id, watchType ~= true and watchType or nil)
			hidden[id] = nil
		end
	end
	filtering = false
end

local zoneEvents = CreateFrame("Frame")
zoneEvents:SetScript("OnEvent", ZoneFilter)

-- The zone events are only registered while the option is on
local function ApplyZoneOnly()
	if db.zoneOnly then
		zoneEvents:RegisterEvent("ZONE_CHANGED_NEW_AREA")
		zoneEvents:RegisterEvent("ZONE_CHANGED_INDOORS")
		zoneEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
		pcall(zoneEvents.RegisterEvent, zoneEvents, "SUPER_TRACKING_CHANGED")
		pcall(zoneEvents.RegisterEvent, zoneEvents, "SUPER_TRACKED_QUEST_CHANGED")
	else
		zoneEvents:UnregisterAllEvents()
	end
	ZoneFilter()
end

---------------------------------------------------------------------------
-- Objective complete sound
---------------------------------------------------------------------------

-- The game's own sound, played when an objective of a tracked quest goes
-- from unfinished to finished (seen between two quest log updates).
local CLICK_SOUND = (SOUNDKIT and SOUNDKIT.IG_MAINMENU_OPTION_CHECKBOX_ON) or 856
local function Click() PlaySound(CLICK_SOUND, "Master") end
local OBJECTIVE_SOUND = (SOUNDKIT and SOUNDKIT.UI_QUEST_ROLLING_FORWARD_01) or 43936
local objectives = {}   -- questID -> { [objectiveIndex] = finished }

local function ScanObjectives()
	local completed, current = false, {}
	for i = 1, GetNumWatches() do
		local questID = WatchIDAt(i)
		local logIndex = questID and C_QuestLog.GetLogIndexForQuestID(questID)
		if logIndex then
			local previous, states = objectives[questID], {}
			for o = 1, GetNumQuestLeaderBoards(logIndex) do
				local _, _, finished = GetQuestLogLeaderBoard(o, logIndex)
				states[o] = finished and true or false
				-- (a quest seen first is only recorded)
				if finished and previous and previous[o] == false then completed = true end
			end
			current[questID] = states
		end
	end
	objectives = current
	if completed then PlaySound(OBJECTIVE_SOUND, "Master") end
end

---------------------------------------------------------------------------
-- Events: only registered while there is something to do
---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
local WATCH_EVENTS = { "QUEST_LOG_UPDATE", "ZONE_CHANGED_NEW_AREA", "SUPER_TRACKING_CHANGED", "SUPER_TRACKED_QUEST_CHANGED", "PLAYER_REGEN_ENABLED" }
local watching, ticker

-- Called whenever the watch list or a setting changes
local function Evaluate()
	local n = GetNumWatches()
	local want = n > 0 and (db.objectiveSound or n > 1)
	if want and not watching then
		for _, e in ipairs(WATCH_EVENTS) do pcall(frame.RegisterEvent, frame, e) end
		watching = true
	elseif not want and watching then
		for _, e in ipairs(WATCH_EVENTS) do pcall(frame.UnregisterEvent, frame, e) end
		watching = false
		objectives, lastKey = {}, nil
		if waitingForMap then waitingForMap:Cancel() waitingForMap = nil end
	end
	-- Distance sorting follows you as you move: only ticks while it can matter
	local wantTicker = watching and n > 1 and db.sort == "distance" and C_QuestLog.GetDistanceSqToQuest
	if wantTicker and not ticker then
		ticker = C_Timer.NewTicker(5, RequestSync)
	elseif not wantTicker and ticker then
		ticker:Cancel()
		ticker = nil
	end
end

local function Changed()
	lastKey = nil
	Evaluate()
	RequestSync()
	if UpdateToggleButtons then UpdateToggleButtons() end
	if ns.RefreshOptions then ns.RefreshOptions() end   -- (keeps the options panel in step with the menu)
end

function ns.GetDB() return db end

local UpdatePinButtons

-- Pinned quests are always tracked, sit at the top (under the focused quest) and
-- are never hidden by Only Show Current Zone
local function SetPinned(id, pinned)
	if pinned then
		db.pinned[id] = true
		if C_QuestLog.GetQuestWatchType(id) == nil and GetNumWatches() < MAX_WATCHES then C_QuestLog.AddQuestWatch(id) end
	else
		db.pinned[id] = nil
	end
end

local function PinChanged()
	Changed()
	if db.zoneOnly then ZoneFilter() end
	Sync(true)   -- (a pin is applied at once, even with the map open)
	if UpdatePinButtons then UpdatePinButtons() end
end

-- Every setting changes through here, from the sort menu or the options panel
function ns.SetOption(key, value)
	db[key] = value
	if key == "zoneOnly" then ApplyZoneOnly() end
	Changed()
end

frame:SetScript("OnEvent", function(_, event)
	if event == "QUEST_LOG_UPDATE" and db.objectiveSound then ScanObjectives() end
	RequestSync()
end)

---------------------------------------------------------------------------
-- Sort menu and its button on the tracker's Quests header
---------------------------------------------------------------------------

local sortButton

local function ShowMenu(owner)
	if not (MenuUtil and MenuUtil.CreateContextMenu) then
		Print("menu unavailable; use /qt <zone|level|levelreversed|title|distance|off>")
		return
	end
	MenuUtil.CreateContextMenu(owner or UIParent, function(_, root)
		root:CreateTitle("Sort Quests")
		for _, s in ipairs(SORTS) do
			root:CreateRadio(s.text, function() return db.sort == s.id end, function() ns.SetOption("sort", s.id) end)
		end
		root:CreateDivider()
		root:CreateTitle("Completed quests")
		for _, c in ipairs(COMPLETED) do
			root:CreateRadio(c.text, function() return db.sortCompleted == c.id end,
				function() ns.SetOption("sortCompleted", c.id) end)
		end
		root:CreateDivider()
		root:CreateCheckbox("Current zone first", function() return db.currentZoneFirst end,
			function() ns.SetOption("currentZoneFirst", not db.currentZoneFirst) end)
		root:CreateDivider()
		root:CreateCheckbox("Only Show Current Zone", function() return db.zoneOnly end,
			function() ns.SetOption("zoneOnly", not db.zoneOnly) end)
		root:CreateButton("Unpin all quests", function()
			wipe(db.pinned)
			PinChanged()
		end)
		root:CreateDivider()
		root:CreateCheckbox("Objective complete sound", function() return db.objectiveSound end,
			function() ns.SetOption("objectiveSound", not db.objectiveSound) end)
	end)
end

local function MakeSortButton()
	local header = QuestObjectiveTracker and QuestObjectiveTracker.Header
	if sortButton or not header then return end
	local b = CreateFrame("Button", "QuestToggleSortButton", header, "UIPanelButtonTemplate")
	b:SetSize(18, 18)
	b:SetText("S")
	b:SetFrameLevel(header:GetFrameLevel() + 5)
	if header.MinimizeButton then
		b:SetPoint("RIGHT", header.MinimizeButton, "LEFT", -2, 0)
	else
		b:SetPoint("RIGHT", header, "RIGHT", -24, 0)
	end
	b:RegisterForClicks("LeftButtonUp")
	b:SetScript("OnClick", function(self)
		Click()
		GameTooltip:Hide()
		ShowMenu(self)
	end)
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		GameTooltip:SetText("Sort Quests")
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	sortButton = b
end

---------------------------------------------------------------------------
-- Map quest log buttons
---------------------------------------------------------------------------

local function ToggleTip(self, text)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText("Quest Toggle")
	GameTooltip:AddLine(db.zoneOnly and "Unavailable while Only Show Current Zone is on." or text, 1, 1, 1, true)
	GameTooltip:Show()
end

local function AttachHeaderButton(header)
	local b = header.QuestToggleT
	if not b then
		b = CreateFrame("Button", nil, header, "UIPanelButtonTemplate")
		b:SetSize(18, 18)
		b:SetText("T")
		b:SetPoint("RIGHT", header, "RIGHT", -28, 0)
		b:SetFrameLevel(header:GetFrameLevel() + 5)
		b:SetScript("OnClick", function(self)
			Click()
			local h = self:GetParent()
			local title = h.ButtonText and h.ButtonText:GetText() or h.Text and h.Text:GetText()
			ToggleIDs(QuestIDs(h.questLogIndex, title, true), title or "category")
		end)
		b:SetScript("OnEnter", function(self) ToggleTip(self, "Track or untrack quests in this category.") end)
		b:SetScript("OnLeave", GameTooltip_Hide)
		header.QuestToggleT = b
	end
	if not b:IsShown() then b:Show() end
	b:SetEnabled(not db.zoneOnly)
end

local mapButton

-- The track/untrack buttons are off while Only Show Current Zone is on
function UpdateToggleButtons()
	local enabled = not db.zoneOnly
	if mapButton then mapButton:SetEnabled(enabled) end
	local pool = QuestScrollFrame and QuestScrollFrame.headerFramePool
	if pool and pool.EnumerateActive then
		for header in pool:EnumerateActive() do
			if header.QuestToggleT then header.QuestToggleT:SetEnabled(enabled) end
		end
	end
end


local function MakePinButton(parent)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(18, 18)
	b.icon = b:CreateTexture(nil, "OVERLAY")
	b.icon:SetTexture("Interface\\AddOns\\QuestToggle\\Pin")
	b.icon:SetPoint("CENTER")
	b:SetFrameLevel(parent:GetFrameLevel() + 5)
	b:SetScript("OnLeave", GameTooltip_Hide)
	return b
end

-- Gold pin while pinned, grey otherwise
local function PaintPin(b, pinned)
	local w, h = b:GetSize()
	b.icon:SetSize(w - 6, h - 6)
	if pinned then b.icon:SetVertexColor(1, 0.82, 0) else b.icon:SetVertexColor(0.75, 0.75, 0.75) end
	b.pinned = pinned
end

local function PinTip(self, text)
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(self.pinned and "Unpin" or "Pin")
	GameTooltip:AddLine(text, 1, 1, 1, true)
	GameTooltip:Show()
end

local function RowQuestID(row)
	if row.questID then return row.questID end
	local info = row.questLogIndex and C_QuestLog.GetInfo(row.questLogIndex)
	return info and info.questID
end

-- Pin button on a quest row of the map's quest log
-- The row's tracking checkbox: found by its key name (the row's own layout isn't known here)
local function TrackingCheckbox(row)
	if row.QuestToggleCheck then return row.QuestToggleCheck end
	for key, child in pairs(row) do
		if type(key) == "string" and type(child) == "table" and child.GetObjectType and child.SetPoint
			and key:lower():find("check", 1, true) and child ~= row.QuestTogglePin then
			row.QuestToggleCheck = child
			return child
		end
	end
end

local function AttachRowPin(row)
	local b = row.QuestTogglePin
	if not b then
		b = MakePinButton(row)
		b:SetScript("OnClick", function(self)
			Click()
			local id = RowQuestID(self:GetParent())
			if id then
				SetPinned(id, not db.pinned[id])
				PinChanged()
			end
		end)
		b:SetScript("OnEnter", function(self)
			PinTip(self, "Pinned quests are always tracked, even when you change zone, and are shown at the top.")
		end)
		row.QuestTogglePin = b
	end
	-- Anchored to the tracking checkbox so it stays put whatever the quest text length
	local check = TrackingCheckbox(row)
	b:ClearAllPoints()
	if check then
		b:SetPoint("RIGHT", check, "LEFT", -2, 0)
	else
		b:SetPoint("LEFT", row, "LEFT", 0, 0)
	end
	local id = RowQuestID(row)
	b:SetShown(id ~= nil)
	PaintPin(b, id ~= nil and db.pinned[id] == true)
end

-- Objective tracker: every quest shows a pin left of its focus button (gold when pinned); click to pin or unpin
local function UpdateTrackerPins()
	local module = QuestObjectiveTracker
	if not (module and module.usedBlocks) then return end
	for _, blocks in pairs(module.usedBlocks) do
		for _, block in pairs(blocks) do
			local id = type(block) == "table" and (block.id or block.questID)
			local poi = id and block.poiButton
			local pin = block.QuestTogglePin
			if id and poi then
				if not pin then
					pin = MakePinButton(block)
					pin:SetSize(16, 16)
					pin:SetScript("OnClick", function(self)
						Click()
						local qid = self:GetParent().id or self:GetParent().questID
						if qid then
							SetPinned(qid, not db.pinned[qid])
							PinChanged()
						end
					end)
					pin:SetScript("OnEnter", function(self)
						PinTip(self, "Pinned quests are always tracked, even when you change zone, and are shown at the top.")
					end)
					block.QuestTogglePin = pin
				end
				if pin.anchor ~= poi then
					pin.anchor = poi
					pin:ClearAllPoints()
					pin:SetPoint("RIGHT", poi, "LEFT", -2, 0)
				end
				pin:SetShown(poi:IsShown())
				PaintPin(pin, db.pinned[id] == true)
			elseif pin then
				pin:Hide()
			end
		end
	end
end

local trackerHooked
local function HookTracker()
	if trackerHooked or not (QuestObjectiveTracker and QuestObjectiveTracker.Update) then return end
	trackerHooked = true
	hooksecurefunc(QuestObjectiveTracker, "Update", UpdateTrackerPins)
end

-- Pin button in the upper right corner of an open quest card (map details, quest popup)
local function MapDetails()
	local q = QuestMapFrame
	return q and ((q.QuestsFrame and q.QuestsFrame.DetailsFrame) or q.DetailsFrame)
end

local function CardQuestID(card)
	if card == MapDetails() then
		return QuestMapFrame_GetDetailQuestID and QuestMapFrame_GetDetailQuestID()
	end
	return card.questID
end

local function AttachCardPin(card)
	if not card then return end
	local b = card.QuestTogglePin
	if not b then
		b = MakePinButton(card)
		b:SetFrameLevel(card:GetFrameLevel() + 20)
		b:SetScript("OnClick", function(self)
			Click()
			local id = CardQuestID(self:GetParent())
			if id then
				SetPinned(id, not db.pinned[id])
				PinChanged()
			end
		end)
		b:SetScript("OnEnter", function(self)
			PinTip(self, "Pinned quests are always tracked, even when you change zone, and are shown at the top.")
		end)
		card.QuestTogglePin = b
	end
	-- Same size as the row P, vertically centred on the card's Back button, at the right edge
	local back = card.BackFrame and card.BackFrame.BackButton or card.BackButton
	b:ClearAllPoints()
	if back and back.GetWidth then
		b:SetSize(18, 18)
		b:SetPoint("RIGHT", card, "RIGHT", -6, 0)
		b:SetPoint("TOP", back, "TOP", 0, -(back:GetHeight() - 18) / 2)
		b:SetPoint("RIGHT", card, "RIGHT", -6, 0)
	else
		b:SetPoint("TOPRIGHT", card, "TOPRIGHT", -6, -6)
	end
	local id = card:IsShown() and CardQuestID(card)
	b:SetShown(id and id > 0 or false)
	PaintPin(b, id and db.pinned[id] == true or false)
end

local function UpdateCardPins()
	AttachCardPin(MapDetails())
	AttachCardPin(QuestLogPopupDetailFrame)
end

function UpdatePinButtons()
	UpdateTrackerPins()
	UpdateCardPins()
	local scroll = QuestScrollFrame
	if not scroll then return end
	if scroll.titleFramePool and scroll.titleFramePool.EnumerateActive then
		for row in scroll.titleFramePool:EnumerateActive() do AttachRowPin(row) end
	end
end

local function UpdateHeaderButtons()
	local pool = QuestScrollFrame and QuestScrollFrame.headerFramePool
	if pool and pool.EnumerateActive then
		for header in pool:EnumerateActive() do
			AttachHeaderButton(header)
		end
	end
	UpdatePinButtons()
end

local mapAttached
local function AttachMap()
	local parent = QuestMapFrame
	if mapAttached or not parent then return end
	mapAttached = true
	if QuestLogQuests_Update then hooksecurefunc("QuestLogQuests_Update", UpdateHeaderButtons) end
	for _, fn in ipairs({ "QuestMapFrame_ShowQuestDetails", "QuestMapFrame_CloseQuestDetails" }) do
		if _G[fn] then hooksecurefunc(fn, UpdateCardPins) end
	end
	if QuestLogPopupDetailFrame then QuestLogPopupDetailFrame:HookScript("OnShow", UpdateCardPins) end
	local b = CreateFrame("Button", "QuestToggleMapButton", parent, "UIPanelButtonTemplate")
	b:SetSize(80, 22)
	b:SetText("Toggle All")
	b:SetFrameStrata("HIGH")
	b:SetFrameLevel(parent:GetFrameLevel() + 50)
	b:SetPoint("BOTTOMRIGHT", parent, "BOTTOMRIGHT", -30, 12)
	b:SetScript("OnClick", function(...)
		Click()
		QuestToggle_Toggle(...)
	end)
	b:SetScript("OnEnter", function(self) ToggleTip(self, "Track or untrack all quests.") end)
	b:SetScript("OnLeave", GameTooltip_Hide)
	mapButton = b
	UpdateToggleButtons()
end

---------------------------------------------------------------------------
-- Setup
---------------------------------------------------------------------------

local boot = CreateFrame("Frame")
boot:RegisterEvent("ADDON_LOADED")       -- (the map's addon may load later)
boot:RegisterEvent("PLAYER_LOGIN")
boot:RegisterEvent("PLAYER_ENTERING_WORLD")
boot:RegisterEvent("QUEST_WATCH_LIST_CHANGED")   -- (always: a watch added wakes the rest)
boot:SetScript("OnEvent", function(self, event)
	if event == "QUEST_WATCH_LIST_CHANGED" then
		if not db.sort then return end   -- (not logged in yet)
		if db.zoneOnly then ZoneFilter() end
		Evaluate()
		if watching then RequestSync() end
		return
	end
	if event == "PLAYER_LOGIN" then
		QuestToggleDB = QuestToggleDB or {}
		db = QuestToggleDB
		for k, v in pairs(DEFAULTS) do
			if db[k] == nil then db[k] = v end
		end
		db.pinned = db.pinned or {}
		if not C_QuestLog.GetDistanceSqToQuest then
			for i, s in ipairs(SORTS) do
				if s.id == "distance" then tremove(SORTS, i) break end
			end
			if db.sort == "distance" then db.sort = "zone" end
		end
		ns.BuildOptions()
	end
	if event == "PLAYER_ENTERING_WORLD" then
		ApplyZoneOnly()
		-- the quest log is often not filled yet right after a loading screen
		if db.zoneOnly then C_Timer.After(3, ZoneFilter) end
		Evaluate()
		if watching then RequestSync() end
	end
	AttachMap()
	MakeSortButton()
	HookTracker()
	if mapAttached and sortButton then self:UnregisterEvent("ADDON_LOADED") end
end)

local SLASH_IDS = { off = "none", none = "none", zone = "zone", level = "level", levelreversed = "levelReversed",
	title = "title", distance = "distance" }

SLASH_QUESTTOGGLE1 = "/questtoggle"
SLASH_QUESTTOGGLE2 = "/qt"
SlashCmdList["QUESTTOGGLE"] = function(msg)
	msg = strlower(strtrim(msg or ""))
	local id = SLASH_IDS[msg]
	if id then
		ns.SetOption("sort", id)
		Print("sort: " .. id)
	elseif msg == "sort" then
		ShowMenu(sortButton or UIParent)
	elseif msg == "options" then
		ns.OpenOptions()
	elseif msg == "now" then
		lastKey = nil
		Sync()
	else
		QuestToggle_Toggle()
	end
end
