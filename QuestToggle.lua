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
	focusFirst = true,
	zoneOnly = false,
	objectiveSound = true,
}

local db = {}   -- (the saved settings once logged in)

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
	local watched = {}
	for _, id in ipairs(ids) do
		if C_QuestLog.GetQuestWatchType(id) ~= nil then watched[#watched + 1] = id end
	end
	if #watched > 0 then
		for _, id in ipairs(watched) do C_QuestLog.RemoveQuestWatch(id) end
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

local function ByTitle(a, b)
	if a.title ~= b.title then return a.title < b.title end
	return a.questID < b.questID
end

local COMPARATORS = {
	zone = function(a, b)
		if db.currentZoneFirst and a.inZone ~= b.inZone then return a.inZone end
		if a.zone ~= b.zone then
			-- (quests with no known zone last)
			if a.zone == "" then return false end
			if b.zone == "" then return true end
			return a.zone < b.zone
		end
		if a.level ~= b.level then return a.level < b.level end
		return ByTitle(a, b)
	end,
	level = function(a, b)
		if a.level ~= b.level then return a.level < b.level end
		return ByTitle(a, b)
	end,
	levelReversed = function(a, b)
		if a.level ~= b.level then return a.level > b.level end
		return ByTitle(a, b)
	end,
	title = ByTitle,
	distance = function(a, b)
		if a.distance ~= b.distance then return a.distance < b.distance end
		return ByTitle(a, b)
	end,
}

local function SortActive()
	return db.sort ~= "none" or db.sortCompleted ~= "none" or db.focusFirst
end

local function FocusedQuestID()
	local id = C_SuperTrack and C_SuperTrack.GetSuperTrackedQuestID and C_SuperTrack.GetSuperTrackedQuestID()
	return (id and id ~= 0) and id or nil
end

local function MapOpen()
	return WorldMapFrame and WorldMapFrame:IsShown() or false
end

local tried, waitingForMap

local function Sync()
	if not SortActive() or GetNumWatches() < 2 then return end
	if InCombatLockdown() then return end   -- (PLAYER_REGEN_ENABLED retries)
	-- Each watch change fires QUEST_WATCH_LIST_CHANGED and an open map
	-- rebuilds its whole quest log on each: wait until it closes.
	if MapOpen() then
		if not waitingForMap then
			waitingForMap = C_Timer.NewTicker(0.25, function(t)
				if MapOpen() then return end
				t:Cancel()
				waitingForMap = nil
				Sync()
			end)
		end
		return
	end

	local log, playerZone = ScanLog(), GetRealZoneText() or ""
	local byDistance = db.sort == "distance"
	local current, described = {}, {}
	for i = 1, GetNumWatches() do
		local id = WatchIDAt(i)
		if id then
			local n = #current + 1
			current[n] = id
			local entry = log[id]
			local zone = zoneCache[id] or ""
			local done = C_QuestLog.IsComplete(id) or (C_QuestLog.ReadyForTurnIn and C_QuestLog.ReadyForTurnIn(id))
			described[n] = {
				questID = id,
				order = n,
				title = strlower((entry and entry.title) or C_QuestLog.GetTitleForQuestID(id) or ""),
				zone = strlower(zone),
				level = entry and (entry.level or entry.difficultyLevel) or 0,
				inZone = (zone ~= "" and zone == playerZone) or (entry and entry.isOnMap) and true or false,
				distance = byDistance and Distance(id) or huge,
				completed = done and true or false,
			}
		end
	end

	local cmp = COMPARATORS[db.sort]
	local focused = db.focusFirst and FocusedQuestID()
	local completedMode = db.sortCompleted
	tsort(described, function(a, b)
		if focused and (a.questID == focused) ~= (b.questID == focused) then
			return a.questID == focused
		end
		if completedMode ~= "none" and a.completed ~= b.completed then
			if completedMode == "top" then return a.completed end
			return b.completed
		end
		if cmp then
			local ab = cmp(a, b)
			if ab ~= cmp(b, a) then return ab end
		end
		return a.order < b.order   -- (stable)
	end)

	local target = {}
	for i, d in ipairs(described) do target[i] = d.questID end

	-- Only from the last quest out of place up
	local last
	for i = #target, 1, -1 do
		if current[i] ~= target[i] then last = i break end
	end
	if not last then tried = nil return end
	-- An order the game didn't take isn't tried again (no loop)
	local key = concat(target, ",")
	if key == tried then return end
	tried = key

	for i = last, 1, -1 do
		local id = target[i]
		local watchType = C_QuestLog.GetQuestWatchType and C_QuestLog.GetQuestWatchType(id)
		C_QuestLog.RemoveQuestWatch(id)
		C_QuestLog.AddQuestWatch(id, watchType)
	end

	-- The game drops the focus of a quest whose watch is removed: restore it
	if focused then
		local function Refocus()
			if not FocusedQuestID() and C_QuestLog.GetLogIndexForQuestID(focused) then
				C_SuperTrack.SetSuperTrackedQuestID(focused)
			end
		end
		Refocus()
		C_Timer.After(0, Refocus)
	end
end

local pending
local function RequestSync()
	if pending or GetNumWatches() < 2 or not SortActive() then return end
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

local function ZoneFilter()
	if filtering or not db.sort then return end
	local hidden = db.zoneHidden
	if not db.zoneOnly and not (hidden and next(hidden)) then return end
	if InCombatLockdown() then return end   -- (PLAYER_REGEN_ENABLED retries)
	filtering = true
	hidden = hidden or {}
	db.zoneHidden = hidden

	local log, playerZone = ScanLog(), GetRealZoneText() or ""
	local function InZone(id)
		if not db.zoneOnly then return true end
		local zone, entry = zoneCache[id], log[id]
		if not zone and not entry then return true end   -- (nothing known: leave it be)
		return (zone == playerZone) or (entry and entry.isOnMap) and true or false
	end

	local out = {}
	for i = 1, GetNumWatches() do
		local id = WatchIDAt(i)
		if id and not InZone(id) then out[#out + 1] = id end
	end
	for _, id in ipairs(out) do
		hidden[id] = C_QuestLog.GetQuestWatchType(id) or true
		C_QuestLog.RemoveQuestWatch(id)
	end
	for id, watchType in pairs(hidden) do
		if not C_QuestLog.GetLogIndexForQuestID(id) then
			hidden[id] = nil   -- (abandoned or turned in)
		elseif InZone(id) and GetNumWatches() < MAX_WATCHES then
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
		zoneEvents:RegisterEvent("PLAYER_REGEN_ENABLED")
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
local WATCH_EVENTS = { "QUEST_LOG_UPDATE", "ZONE_CHANGED_NEW_AREA", "SUPER_TRACKING_CHANGED", "PLAYER_REGEN_ENABLED" }
local watching, ticker

-- Called whenever the watch list or a setting changes
local function Evaluate()
	local n = GetNumWatches()
	local want = n > 0 and (db.objectiveSound or (n > 1 and SortActive()))
	if want and not watching then
		for _, e in ipairs(WATCH_EVENTS) do frame:RegisterEvent(e) end
		watching = true
	elseif not want and watching then
		for _, e in ipairs(WATCH_EVENTS) do frame:UnregisterEvent(e) end
		watching = false
		objectives, tried = {}, nil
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
	tried = nil
	Evaluate()
	RequestSync()
	if ns.RefreshOptions then ns.RefreshOptions() end   -- (keeps the options panel in step with the menu)
end

function ns.GetDB() return db end

-- Every setting changes through here, from the sort menu or the options panel
function ns.SetOption(key, value)
	db[key] = value
	if key == "zoneOnly" then ApplyZoneOnly() end
	Changed()
end

frame:SetScript("OnEvent", function(_, event)
	if event == "QUEST_LOG_UPDATE" then
		if db.objectiveSound then ScanObjectives() end
		RequestSync()
	elseif event == "SUPER_TRACKING_CHANGED" then
		if db.focusFirst then RequestSync() end
	else
		RequestSync()
	end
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
		root:CreateCheckbox("Focused quest first", function() return db.focusFirst end,
			function() ns.SetOption("focusFirst", not db.focusFirst) end)
		root:CreateDivider()
		root:CreateCheckbox("Only Show Current Zone", function() return db.zoneOnly end,
			function() ns.SetOption("zoneOnly", not db.zoneOnly) end)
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
		b:SetScript("OnEnter", function(self)
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			GameTooltip:SetText("Quest Toggle")
			GameTooltip:AddLine("Track or untrack quests in this category.", 1, 1, 1)
			GameTooltip:Show()
		end)
		b:SetScript("OnLeave", GameTooltip_Hide)
		header.QuestToggleT = b
	end
	if not b:IsShown() then b:Show() end
end

local function UpdateHeaderButtons()
	local pool = QuestScrollFrame and QuestScrollFrame.headerFramePool
	if not (pool and pool.EnumerateActive) then return end
	for header in pool:EnumerateActive() do
		AttachHeaderButton(header)
	end
end

local mapAttached
local function AttachMap()
	local parent = QuestMapFrame
	if mapAttached or not parent then return end
	mapAttached = true
	if QuestLogQuests_Update then hooksecurefunc("QuestLogQuests_Update", UpdateHeaderButtons) end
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
	b:SetScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:SetText("Quest Toggle")
		GameTooltip:AddLine("Track or untrack all quests.", 1, 1, 1)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", GameTooltip_Hide)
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
		Evaluate()
		if watching then RequestSync() end
	end
	AttachMap()
	MakeSortButton()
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
		tried = nil
		Sync()
	else
		QuestToggle_Toggle()
	end
end
