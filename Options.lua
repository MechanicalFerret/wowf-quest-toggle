local ADDON, ns = ...

local panel, category
local refreshers = {}

-- Section title with a thin rule under it
local function Header(parent, text, x, y, width)
	local fs = parent:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
	fs:SetPoint("TOPLEFT", x, y)
	fs:SetText(text)
	local line = parent:CreateTexture(nil, "ARTWORK")
	line:SetColorTexture(1, 1, 1, 0.15)
	line:SetHeight(1)
	line:SetPoint("TOPLEFT", x, y - 22)
	line:SetWidth(width or 280)
	return fs
end

-- Hover explanations, keyed by the option's label
local TIPS = {
	["Sort"] = "How tracked quests are ordered in the objective tracker.",
	["Completed quests"] = "Where finished quests sit in the tracker.",
	["Current zone first"] = "With the zone sort, quests in the zone you are in come first.",
	["Focused quest first"] = "Keeps the quest you are focused on at the top.",
	["Only Show Current Zone"] = "Untracks quests from other zones and tracks them again when you enter their zone or turn this off.",
	["Objective complete sound"] = "Plays the game's quest sound when an objective of a tracked quest is finished.",
}

local function Tip(frame, title, text)
	if not text then return end
	frame:HookScript("OnEnter", function(self)
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(title, 1, 1, 1)
		GameTooltip:AddLine(text, nil, nil, nil, true)
		GameTooltip:Show()
	end)
	frame:HookScript("OnLeave", function() GameTooltip:Hide() end)
end

-- Every option is one row: the label on the left, its control on the right.
-- parent.labelW is the width of the label column.
local function RowLabel(parent, text, x, y, labelW)
	local fs = parent:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	fs:SetPoint("TOPLEFT", x, y - 5)
	fs:SetWidth(labelW - 8)
	fs:SetJustifyH("LEFT")
	fs:SetWordWrap(false)
	fs:SetText(text)
	return fs
end

-- The label is part of the hit area, so clicking it toggles the box too
local function Checkbox(parent, label, x, y, key)
	local labelW = parent.labelW
	local c = CreateFrame("CheckButton", nil, parent, "UICheckButtonTemplate")
	c:SetPoint("TOPLEFT", x + labelW, y)
	c:SetHitRectInsets(-labelW, 0, 0, 0)
	local text = c.text or c.Text or _G[c:GetName() and (c:GetName() .. "Text") or ""]
	if text then text:SetText("") end
	RowLabel(parent, label, x, y, labelW)
	c:SetScript("OnClick", function(self)
		ns.SetOption(key, self:GetChecked() and true or false)
	end)
	refreshers[#refreshers + 1] = function() c:SetChecked(ns.GetDB()[key]) end
	Tip(c, label, TIPS[label])
	return c
end

local ddCount = 0
-- choices: { { id =, text = }, ... }; the first one is the default for a missing/unknown value
local function Dropdown(parent, label, x, y, key, choices)
	local labelW = parent.labelW
	local function current()
		local v = ns.GetDB()[key]
		for _, c in ipairs(choices) do
			if c.id == v then return c end
		end
		return choices[1]
	end
	RowLabel(parent, label, x, y - 3, labelW)
	ddCount = ddCount + 1
	local dd = CreateFrame("Frame", "QuestToggleDropdown" .. ddCount, parent, "UIDropDownMenuTemplate")
	-- the template has about 16px of padding on its left edge
	dd:SetPoint("TOPLEFT", x + labelW - 16, y + 2)
	UIDropDownMenu_SetWidth(dd, parent.controlW - 10)
	UIDropDownMenu_Initialize(dd, function()
		for _, c in ipairs(choices) do
			local info = UIDropDownMenu_CreateInfo()
			info.text = c.text
			info.checked = current() == c
			info.func = function()
				ns.SetOption(key, c.id)
			end
			UIDropDownMenu_AddButton(info)
		end
	end)
	refreshers[#refreshers + 1] = function() UIDropDownMenu_SetText(dd, current().text) end
	local name = dd:GetName()
	local button = dd.Button or (name and _G[name .. "Button"])
	Tip(button or dd, label, TIPS[label])
	return dd
end


function ns.RefreshOptions()
	for _, fn in ipairs(refreshers) do fn() end
end

function ns.OpenOptions()
	if category and Settings and Settings.OpenToCategory then
		Settings.OpenToCategory(category:GetID())
	end
end

function ns.BuildOptions()
	panel = CreateFrame("Frame")
	panel.name = "Quest Toggle"

	local title = panel:CreateFontString(nil, "ARTWORK", "GameFontNormalHuge")
	title:SetPoint("TOPLEFT", 16, -16)
	title:SetText("Quest Toggle")

	panel.labelW, panel.controlW = 170, 110

	Header(panel, "Sorting", 16, -64)
	Dropdown(panel, "Sort", 16, -96, "sort", ns.SORTS)
	Dropdown(panel, "Completed quests", 16, -128, "sortCompleted", ns.COMPLETED)
	Checkbox(panel, "Current zone first", 16, -160, "currentZoneFirst")
	Checkbox(panel, "Focused quest first", 16, -190, "focusFirst")

	Header(panel, "Tracking", 16, -240)
	Checkbox(panel, "Only Show Current Zone", 16, -272, "zoneOnly")

	Header(panel, "Sound", 16, -322)
	Checkbox(panel, "Objective complete sound", 16, -354, "objectiveSound")

	-- The settings window can show the panel without a usable OnShow, so sync on
	-- every hook it offers and once up front.
	panel.OnRefresh = ns.RefreshOptions
	panel:SetScript("OnShow", function()
		ns.RefreshOptions()
		C_Timer.After(0, ns.RefreshOptions)
	end)
	ns.RefreshOptions()

	if Settings and Settings.RegisterCanvasLayoutCategory then
		category = Settings.RegisterCanvasLayoutCategory(panel, panel.name)
		Settings.RegisterAddOnCategory(category)
	end
end
