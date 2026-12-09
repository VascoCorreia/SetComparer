-- SetComparer: ForeverDungeonJournal integration
-- The journal's loot list shows items in GameTooltip. To compare, it first asks the default
-- compare, and when that shows nothing it fills its own two compare tooltips about half a
-- second later, where SetComparer's compare hook never fires.
-- Each loot row records whether it is comparing in row.fdjComparing (Shift, or the
-- journal's "auto compare" option): follow that flag and show the set frames next to
-- whichever compare tooltips are shown, placing them again when those change.

local ADDON_NAME, SetComparer = ...

local JOURNAL_ADDON_NAME = "ForeverDungeonJournal"
local JOURNAL_COMPARE_TOOLTIP_NAMES = {
	"ForeverDungeonJournalCompareTooltip1",
	"ForeverDungeonJournalCompareTooltip2",
}

-- The journal loot row GameTooltip is showing, or nil when it shows something else
local function JournalLootRow(tooltip)
	if tooltip ~= GameTooltip or not tooltip:IsShown() then return nil end
	local owner = tooltip:GetOwner()
	if type(owner) == "table" and type(owner.item) == "table" and owner.fdjComparing ~= nil then
		return owner
	end
	return nil
end

local function IsJournalComparing(tooltip)
	local lootRow = JournalLootRow(tooltip)
	return lootRow ~= nil and lootRow.fdjComparing == true
end

-- Layout: the journal's compare tooltips for this row count as compare frames already shown
function SetComparer.GetExtraCompareFrames(tooltip)
	if not IsJournalComparing(tooltip) then return nil end
	local lootRow = tooltip:GetOwner()
	local compareFrames = {}
	for _, frameName in ipairs(JOURNAL_COMPARE_TOOLTIP_NAMES) do
		local compareTooltip = _G[frameName]
		if compareTooltip and compareTooltip:IsShown() and compareTooltip:GetOwner() == lootRow then
			compareFrames[#compareFrames + 1] = compareTooltip
		end
	end
	return compareFrames
end

-- The journal decides when its comparison closes (its auto compare keeps it open without Shift)
SetComparer.IsCompareKeptOpen = IsJournalComparing

local watchedLootRow          -- the loot row whose comparison state was last seen
local watchedComparing        -- that row's last seen fdjComparing == true
local watchedCompareFrames    -- the compare frames last seen beside it (CompareFramesShown)

-- Which compare frames are shown beside GameTooltip for this row, as one number. The
-- journal first asks the game's compare (ShoppingTooltip1/2) and, when that shows nothing,
-- fills its own two tooltips about half a second later: this changes when it does.
local function CompareFramesShown(lootRow)
	local shownFlags, flagValue = 0, 1
	for _, shoppingTooltip in ipairs(GameTooltip.shoppingTooltips or {}) do
		if shoppingTooltip:IsShown() then shownFlags = shownFlags + flagValue end
		flagValue = flagValue * 2
	end
	for _, frameName in ipairs(JOURNAL_COMPARE_TOOLTIP_NAMES) do
		local compareTooltip = _G[frameName]
		if compareTooltip and compareTooltip:IsShown() and compareTooltip:GetOwner() == lootRow then
			shownFlags = shownFlags + flagValue
		end
		flagValue = flagValue * 2
	end
	return shownFlags
end

local function ShowSetFramesIfStillComparing(lootRow)
	if JournalLootRow(GameTooltip) == lootRow and lootRow.fdjComparing == true then
		SetComparer.ShowSetFrames(GameTooltip)
		-- Already shown for this item: place them again beside the compare frames shown now
		SetComparer.LayoutSetFrames(GameTooltip)
	end
end

-- Runs every frame while GameTooltip is shown: cheap unless the comparison state changed
local function WatchJournalComparison(tooltip)
	local lootRow = JournalLootRow(tooltip)
	if not lootRow then
		watchedLootRow, watchedComparing, watchedCompareFrames = nil, nil, nil
		return
	end

	local isComparing = lootRow.fdjComparing == true
	local compareFrames = isComparing and CompareFramesShown(lootRow) or 0
	if lootRow == watchedLootRow and isComparing == watchedComparing and compareFrames == watchedCompareFrames then
		return
	end
	local wasComparingThisRow = lootRow == watchedLootRow and watchedComparing
	watchedLootRow, watchedComparing, watchedCompareFrames = lootRow, isComparing, compareFrames

	if isComparing then
		-- Wait a frame: the journal positions its compare tooltips after showing them
		if C_Timer and C_Timer.After then
			C_Timer.After(0, function() ShowSetFramesIfStillComparing(lootRow) end)
		else
			ShowSetFramesIfStillComparing(lootRow)
		end
	elseif wasComparingThisRow then
		SetComparer.HideSetFrames()
	end
end

-- GameTooltip hidden (it doesn't run OnUpdate then): forget the row, so the next time it
-- shows, its comparison state counts as new. With auto compare, hovering the same row
-- again flags it as comparing before any OnUpdate, so no change would be seen otherwise.
local function ForgetWatchedComparison()
	watchedLootRow, watchedComparing, watchedCompareFrames = nil, nil, nil
end

local isHooked = false
local function HookJournal()
	if isHooked or not GameTooltip then return end
	isHooked = true
	GameTooltip:HookScript("OnUpdate", WatchJournalComparison)
	GameTooltip:HookScript("OnHide", ForgetWatchedComparison)
end

local function IsJournalLoaded()
	if C_AddOns and C_AddOns.IsAddOnLoaded then
		return C_AddOns.IsAddOnLoaded(JOURNAL_ADDON_NAME)
	end
	return IsAddOnLoaded and IsAddOnLoaded(JOURNAL_ADDON_NAME)
end

if IsJournalLoaded() then
	HookJournal()
else
	-- Not loaded (yet): hook once it is, or never if it isn't installed
	local loadWatcher = CreateFrame("Frame")
	loadWatcher:RegisterEvent("ADDON_LOADED")
	loadWatcher:SetScript("OnEvent", function(watcherFrame, _, loadedAddonName)
		if loadedAddonName == JOURNAL_ADDON_NAME then
			HookJournal()
			watcherFrame:UnregisterEvent("ADDON_LOADED")
		end
	end)
end
