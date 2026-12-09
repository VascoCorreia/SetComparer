-- SetComparer: Equipment-set comparison tooltips
-- When the default item comparison is shown (shift-hover), adds one extra tooltip per
-- saved Equipment Manager set, showing that set's item for the same slot.

local ADDON_NAME, SetComparer = ...

local bitAnd, bitShiftRight, bitShiftLeft = bit.band, bit.rshift, bit.lshift

-- Static data

local INVENTORY_SLOTS_BY_EQUIP_LOCATION = {
	INVTYPE_HEAD = { 1 },
	INVTYPE_NECK = { 2 },
	INVTYPE_SHOULDER = { 3 },
	INVTYPE_BODY = { 4 },
	INVTYPE_CHEST = { 5 },
	INVTYPE_ROBE = { 5 },
	INVTYPE_WAIST = { 6 },
	INVTYPE_LEGS = { 7 },
	INVTYPE_FEET = { 8 },
	INVTYPE_WRIST = { 9 },
	INVTYPE_HAND = { 10 },
	INVTYPE_FINGER = { 11, 12 },
	INVTYPE_TRINKET = { 13, 14 },
	INVTYPE_CLOAK = { 15 },
	INVTYPE_WEAPON = { 16, 17 },
	INVTYPE_2HWEAPON = { 16 },
	INVTYPE_WEAPONMAINHAND = { 16 },
	INVTYPE_WEAPONOFFHAND = { 17 },
	INVTYPE_SHIELD = { 17 },
	INVTYPE_HOLDABLE = { 17 },
	INVTYPE_RANGED = { 18 },
	INVTYPE_RANGEDRIGHT = { 18 },
	INVTYPE_THROWN = { 18 },
	INVTYPE_RELIC = { 18 },
	INVTYPE_TABARD = { 19 },
}

local SLOT_LABELS = {
	[11] = "Ring 1", [12] = "Ring 2",
	[13] = "Trinket 1", [14] = "Trinket 2",
	[16] = "Main Hand", [17] = "Off Hand",
}

-- Equipment set location encoding (see Blizzard EquipmentManager)
local LOCATION_FLAG_PLAYER = ITEM_INVENTORY_LOCATION_PLAYER or 0x00100000
local LOCATION_FLAG_BAGS = ITEM_INVENTORY_LOCATION_BAGS or 0x00200000
local LOCATION_FLAG_BANK = ITEM_INVENTORY_LOCATION_BANK or 0x00400000
-- Fallbacks match the live retail client (bank tabs hold 98 slots, so the slot
-- part needs 8 bits; containers 0-5 are bags + reagent bag, so bank tabs start at 6).
local BAG_BIT_OFFSET = ITEM_INVENTORY_BAG_BIT_OFFSET or 8
local BANK_BAG_OFFSET = ITEM_INVENTORY_BANK_BAG_OFFSET or 5
local LOCATION_POSITION_MASK = 0x000FFFFF

-- Helpers

local function GetInstantInfo(itemReference)
	if C_Item and C_Item.GetItemInfoInstant then
		return C_Item.GetItemInfoInstant(itemReference)
	end
	return GetItemInfoInstant(itemReference)
end

local function LinkItemID(itemLink)
	if not itemLink then return nil end
	return tonumber(itemLink:match("item:(%d+)"))
end

local function GetContainerLink(bag, slot)
	if C_Container and C_Container.GetContainerItemLink then
		return C_Container.GetContainerItemLink(bag, slot)
	elseif GetContainerItemLink then
		return GetContainerItemLink(bag, slot)
	end
end

-- Returns isPlayer, isBank, isBags, slot, bag
local function DecodeLocation(location)
	local isPlayer = bitAnd(location, LOCATION_FLAG_PLAYER) ~= 0
	local isBank = bitAnd(location, LOCATION_FLAG_BANK) ~= 0
	local isBags = bitAnd(location, LOCATION_FLAG_BAGS) ~= 0
	local positionBits = bitAnd(location, LOCATION_POSITION_MASK)
	if isBags then
		local bag = bitShiftRight(positionBits, BAG_BIT_OFFSET)
		local slot = positionBits - bitShiftLeft(bag, BAG_BIT_OFFSET)
		if isBank then bag = bag + BANK_BAG_OFFSET end
		return isPlayer, isBank, true, slot, bag
	end
	return isPlayer, isBank, false, positionBits, nil
end

-- Shared with the addon's other files (SetBank.lua)
SetComparer.DecodeLocation = DecodeLocation
SetComparer.GetContainerLink = GetContainerLink
SetComparer.LinkItemID = LinkItemID

-- Work out where a set's item for an inventory slot lives.
-- Returns nil when the set has nothing (or ignores) that slot, else a table:
--   { kind = "inv"|"bag"|"saved"|"id", itemID, link, slot, bag, worn, seen }
-- "saved": not readable right now, but we saved its exact link earlier (see SnapshotSets)
-- "id": not readable and never seen, only the generic item ID is known
-- setItemIDs / setItemLocations are optional: callers resolving several slots of the
-- same set pass them in so the game is asked only once per set.
local function ResolveSetItem(setID, inventorySlot, setItemIDs, setItemLocations)
	setItemIDs = setItemIDs or C_EquipmentSet.GetItemIDs(setID)
	setItemLocations = setItemLocations or C_EquipmentSet.GetItemLocations(setID)
	local itemID = setItemIDs and setItemIDs[inventorySlot]
	local location = setItemLocations and setItemLocations[inventorySlot]

	if location == 0 or location == 1 then return nil end -- empty / ignored slot
	if (not itemID or itemID == 0) and (not location or location <= 1) then return nil end
	if itemID == 0 then itemID = nil end

	if location and location > 1 then
		local isPlayer, isBank, isBags, slot, bag = DecodeLocation(location)
		if isBags then
			local itemLink = GetContainerLink(bag, slot)
			if itemLink and (not itemID or LinkItemID(itemLink) == itemID) then
				return { kind = "bag", bag = bag, slot = slot, link = itemLink, itemID = LinkItemID(itemLink) }
			end
		elseif isPlayer or isBank then
			local itemLink = GetInventoryItemLink("player", slot)
			if itemLink and (not itemID or LinkItemID(itemLink) == itemID) then
				return {
					kind = "inv", slot = slot, link = itemLink, itemID = LinkItemID(itemLink),
					worn = isPlayer and not isBank and slot >= 1 and slot <= 19,
				}
			end
		end
	end

	if itemID then
		local savedEntry = SetComparerCharDB and SetComparerCharDB.savedItems
		savedEntry = savedEntry and savedEntry[setID] and savedEntry[setID][inventorySlot]
		if savedEntry and LinkItemID(savedEntry.link) == itemID then
			return { kind = "saved", itemID = itemID, link = savedEntry.link, seen = savedEntry.seen }
		end
		return { kind = "id", itemID = itemID }
	end
	return nil
end

-- Tooltip pool

local setTooltipPool = {}        -- our tooltips, in creation order
local isSetComparerTooltip = {}  -- [frame] = true
local framesWithHideHook = {}
local activeOwnerTooltip         -- tooltip the set frames are currently attached to
local displayedContentKey        -- cache key of what is currently displayed
local isDisplayingNothing        -- the cached result for displayedContentKey is "no set frames"
local itemIDsAwaitingInfo = {}   -- [itemID] = true: displayed but not cached yet (redraw on its GET_ITEM_INFO_RECEIVED)

local function CreateHeader(tooltip)
	local header = CreateFrame("Frame", nil, tooltip, BackdropTemplateMixin and "BackdropTemplate" or nil)
	if header.SetBackdrop then
		header:SetBackdrop({
			bgFile = "Interface\\Tooltips\\UI-Tooltip-Background",
			edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
			tile = true, tileSize = 16, edgeSize = 12,
			insets = { left = 3, right = 3, top = 3, bottom = 3 },
		})
		header:SetBackdropColor(0, 0, 0, 0.9)
		header:SetBackdropBorderColor(1, 0.82, 0, 1)
	end
	header.text = header:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	header.text:SetPoint("CENTER", 0, 0)
	header:SetPoint("BOTTOMLEFT", tooltip, "TOPLEFT", 0, -1)
	header:SetHeight(20)
	tooltip.setComparerHeader = header
end

local function GetTooltip(index)
	local tooltip = setTooltipPool[index]
	if not tooltip then
		local frameName = "SetComparerTooltip" .. index
		tooltip = CreateFrame("GameTooltip", frameName, UIParent, "GameTooltipTemplate")
		tooltip:SetFrameStrata("TOOLTIP")
		CreateHeader(tooltip)
		setTooltipPool[index] = tooltip
		isSetComparerTooltip[tooltip] = true
	end
	return tooltip
end

local function HideAll()
	for _, tooltip in ipairs(setTooltipPool) do
		tooltip:Hide()
	end
	activeOwnerTooltip = nil
	displayedContentKey = nil
	isDisplayingNothing = nil
	wipe(itemIDsAwaitingInfo)
end

-- Layout: chain set tooltips beside the existing compare tooltips

local function ScreenLeft(frame) return frame:GetLeft() * frame:GetEffectiveScale() end
local function ScreenRight(frame) return frame:GetRight() * frame:GetEffectiveScale() end
local function ScreenCenterX(frame) return (frame:GetCenter()) * frame:GetEffectiveScale() end

-- The compare frames already beside the main tooltip: the default ones, plus any another
-- addon shows in their place (see DungeonJournal.lua, SetComparer.GetExtraCompareFrames)
local function CompareFramesBeside(owner)
	local compareFrames = {}
	for _, shoppingTooltip in ipairs(owner.shoppingTooltips or {}) do
		compareFrames[#compareFrames + 1] = shoppingTooltip
	end
	if SetComparer.GetExtraCompareFrames then
		for _, extraFrame in ipairs(SetComparer.GetExtraCompareFrames(owner) or {}) do
			compareFrames[#compareFrames + 1] = extraFrame
		end
	end
	return compareFrames
end

-- True while another addon keeps the comparison open on this tooltip without the
-- compare modifier (see DungeonJournal.lua): it decides when the set frames go away
local function IsCompareKeptOpen(tooltip)
	return tooltip ~= nil and SetComparer.IsCompareKeptOpen ~= nil and SetComparer.IsCompareKeptOpen(tooltip) == true
end

local function Layout(owner, tooltips)
	if not owner:GetLeft() then return end
	local screenWidth = UIParent:GetRight() * UIParent:GetEffectiveScale()

	-- Outermost frames on each side, starting from the main tooltip
	local leftFrame, rightFrame = owner, owner
	local leftEdge, rightEdge = ScreenLeft(owner), ScreenRight(owner)
	local compareSide
	local ownerCenterX = ScreenCenterX(owner)

	for _, compareFrame in ipairs(CompareFramesBeside(owner)) do
		if compareFrame:IsShown() and compareFrame:GetLeft() then
			local compareLeft, compareRight = ScreenLeft(compareFrame), ScreenRight(compareFrame)
			if compareLeft < leftEdge then leftFrame, leftEdge = compareFrame, compareLeft end
			if compareRight > rightEdge then rightFrame, rightEdge = compareFrame, compareRight end
			if not compareSide then
				compareSide = (ScreenCenterX(compareFrame) < ownerCenterX) and "left" or "right"
			end
		end
	end

	local placementSide = compareSide
	local hasSwitchedSide = false
	for _, tooltip in ipairs(tooltips) do
		local tooltipWidth = tooltip:GetWidth() * tooltip:GetEffectiveScale()
		if not placementSide then
			placementSide = (rightEdge + tooltipWidth <= screenWidth) and "right" or "left"
		end
		if not hasSwitchedSide then
			if placementSide == "left" and leftEdge - tooltipWidth < 0 then
				placementSide, hasSwitchedSide = "right", true
			elseif placementSide == "right" and rightEdge + tooltipWidth > screenWidth then
				placementSide, hasSwitchedSide = "left", true
			end
		end

		tooltip:ClearAllPoints()
		if placementSide == "left" then
			tooltip:SetPoint("TOPRIGHT", leftFrame, "TOPLEFT", 0, 0)
			leftFrame, leftEdge = tooltip, leftEdge - tooltipWidth
		else
			tooltip:SetPoint("TOPLEFT", rightFrame, "TOPRIGHT", 0, 0)
			rightFrame, rightEdge = tooltip, rightEdge + tooltipWidth
		end
	end
end

-- Main update

local dataVersion = 0

-- Settings helpers (used by Options.lua and SetBank.lua)
function SetComparer.IsSetCompared(setID)
	local hiddenSets = SetComparerCharDB and SetComparerCharDB.hiddenSets
	return not (hiddenSets and hiddenSets[setID])
end

function SetComparer.SetSetCompared(setID, compared)
	SetComparerCharDB.hiddenSets[setID] = (not compared) or nil
	SetComparer.RefreshCompare()
end

function SetComparer.SetCompareEnabled(enabled)
	SetComparerDB.enabled = enabled and true or false
	SetComparer.RefreshCompare()
end

-- Forget what is displayed so the next shift-hover rebuilds with the current settings
function SetComparer.RefreshCompare()
	dataVersion = dataVersion + 1
	HideAll()
end

function SetComparer.SetStatChangesEnabled(enabled)
	SetComparerDB.showStatChanges = enabled and true or false
	SetComparer.RefreshCompare()
end

function SetComparer.SetCompactEnabled(enabled)
	SetComparerDB.compactFrames = enabled and true or false
	SetComparer.RefreshCompare()
end

-- Saved item links: remember each set item's exact copy (enchant, suffix, gems)
-- while it is readable, so it can still be shown once it is out of reach (bank closed)

-- SetComparerCharDB.savedItems[setID][inventorySlot] = { link = "<item link>", seen = time() }

-- Link of the set's item in this slot if we can read it right now (worn or in the bags), else nil
local function ReadableSetItemLink(setID, inventorySlot, setItemIDs, setItemLocations)
	local item = ResolveSetItem(setID, inventorySlot, setItemIDs, setItemLocations)
	if item and (item.kind == "inv" or item.kind == "bag") then
		return item.link
	end
	return nil
end

-- Brings one set's saved links up to date. Returns true if any of them changed.
local function SnapshotSet(setID, savedSlots, now)
	local changed = false
	local setItemIDs = C_EquipmentSet.GetItemIDs(setID) or {}
	local setItemLocations = C_EquipmentSet.GetItemLocations(setID) or {}

	for inventorySlot = 1, 19 do
		local expectedItemID = setItemIDs[inventorySlot]
		if expectedItemID == 0 then expectedItemID = nil end

		-- Slot emptied, or the set now uses a different item: forget the old copy
		local saved = savedSlots[inventorySlot]
		if saved and LinkItemID(saved.link) ~= expectedItemID then
			savedSlots[inventorySlot] = nil
			saved = nil
			changed = true
		end

		-- The item is readable right now: remember this exact copy
		local link = expectedItemID and ReadableSetItemLink(setID, inventorySlot, setItemIDs, setItemLocations)
		if link then
			if saved and saved.link == link then
				saved.seen = now -- same copy: no new table
			else
				savedSlots[inventorySlot] = { link = link, seen = now }
				changed = true
			end
		end
	end

	return changed
end

-- Drops the saved links of sets that no longer exist. Returns true if any were dropped.
local function ForgetDeletedSetsItems(savedItemsBySet, existingSetIDs)
	local changed = false
	for setID in pairs(savedItemsBySet) do
		if not existingSetIDs[setID] then
			savedItemsBySet[setID] = nil
			changed = true
		end
	end
	return changed
end

-- Forgets that deleted sets were unticked: the client reuses set IDs, and a new set
-- must start ticked.
local function ForgetDeletedSetsHidden(existingSetIDs)
	local hiddenSets = SetComparerCharDB.hiddenSets
	if not hiddenSets then return end

	-- An empty set list while the client still reports sets means the list hasn't
	-- loaded yet (slow login). Skip, so the player's choices aren't wiped.
	local noSetsListed = next(existingSetIDs) == nil
	if noSetsListed and C_EquipmentSet.GetNumEquipmentSets() > 0 then return end

	for setID in pairs(hiddenSets) do
		if not existingSetIDs[setID] then
			hiddenSets[setID] = nil
		end
	end
end

local function SnapshotSets()
	-- The saved variables are set up on ADDON_LOADED; nothing to snapshot before that
	if not SetComparerCharDB then return false end
	-- Client without the Equipment Manager
	if not C_EquipmentSet then return false end

	local savedItemsBySet = SetComparerCharDB.savedItems
	local now = time()
	local existingSetIDs = {}
	local anythingChanged = false

	for _, setID in ipairs(C_EquipmentSet.GetEquipmentSetIDs() or {}) do
		existingSetIDs[setID] = true

		local savedSlots = savedItemsBySet[setID] or {}
		if SnapshotSet(setID, savedSlots, now) then
			anythingChanged = true
		end

		-- Don't keep an empty table for a set with nothing saved
		if next(savedSlots) then
			savedItemsBySet[setID] = savedSlots
		else
			savedItemsBySet[setID] = nil
		end
	end

	if ForgetDeletedSetsItems(savedItemsBySet, existingSetIDs) then
		anythingChanged = true
	end
	ForgetDeletedSetsHidden(existingSetIDs)

	if anythingChanged then SetComparer.RefreshCompare() end
	return anythingChanged
end
SetComparer.SnapshotSets = SnapshotSets

-- Several triggering events fire in bursts: run the snapshot once, on the next frame
local snapshotPending
local function RunSnapshot()
	snapshotPending = nil
	SnapshotSets()
end
local function ScheduleSnapshot()
	if snapshotPending then return end
	if C_Timer and C_Timer.After then
		snapshotPending = true
		C_Timer.After(0, RunSnapshot)
	else
		SnapshotSets()
	end
end


-- Stat changes ("If you replace this item, ...") for set frames

-- Same order as the default compare tooltip; anything else follows alphabetically
local STAT_ORDER = {
	"RESISTANCE0_NAME",
	"ITEM_MOD_AGILITY_SHORT", "ITEM_MOD_STRENGTH_SHORT", "ITEM_MOD_INTELLECT_SHORT",
	"ITEM_MOD_SPIRIT_SHORT", "ITEM_MOD_STAMINA_SHORT",
	"ITEM_MOD_SPELL_POWER_SHORT", "ITEM_MOD_ATTACK_POWER_SHORT",
	"ITEM_MOD_HIT_RATING_SHORT", "ITEM_MOD_CRIT_RATING_SHORT",
	"ITEM_MOD_DAMAGE_PER_SECOND_SHORT",
}
local STAT_RANK = {}
for rank, statKey in ipairs(STAT_ORDER) do STAT_RANK[statKey] = rank end

local function GetStats(itemLink)
	if not itemLink then return {} end
	local stats
	if C_Item and C_Item.GetItemStats then
		stats = C_Item.GetItemStats(itemLink)
	elseif GetItemStats then
		stats = GetItemStats(itemLink)
	end
	return stats or {}
end

local function FormatDelta(value)
	if value == math.floor(value) then return string.format("%+d", value) end
	return string.format("%+.1f", value)
end

-- Stat difference of wearing hoveredLink instead of setLink, sorted like the default compare
local function GetStatDeltas(hoveredLink, setLink)
	local hoveredStats, setStats = GetStats(hoveredLink), GetStats(setLink)
	local deltas = {}
	local visitedStatKeys = {}
	for _, statTable in ipairs({ hoveredStats, setStats }) do
		for statKey in pairs(statTable) do
			if not visitedStatKeys[statKey] then
				visitedStatKeys[statKey] = true
				local difference = (tonumber(hoveredStats[statKey]) or 0) - (tonumber(setStats[statKey]) or 0)
				local statName = _G[statKey]
				if difference ~= 0 and type(statName) == "string" then
					deltas[#deltas + 1] = { key = statKey, name = statName, value = difference }
				end
			end
		end
	end
	table.sort(deltas, function(first, second)
		local firstRank, secondRank = STAT_RANK[first.key], STAT_RANK[second.key]
		if firstRank and secondRank then return firstRank < secondRank end
		if firstRank or secondRank then return firstRank ~= nil end
		return first.name < second.name
	end)
	return deltas
end

-- Appends the stat changes. Compact: just the +/- lines (or "No stat changes"), no sentence.
local function AddStatDelta(tooltip, hoveredLink, setLink, isCompact)
	local deltas = GetStatDeltas(hoveredLink, setLink)
	if #deltas == 0 then
		if isCompact then tooltip:AddLine("No stat changes", 0.6, 0.6, 0.6) end
		return
	end

	if not isCompact then
		tooltip:AddLine(" ")
		tooltip:AddLine(ITEM_DELTA_DESCRIPTION or "If you replace this item, the following stat changes will occur:", 1, 0.82, 0, true)
	end
	for _, delta in ipairs(deltas) do
		if delta.value > 0 then
			tooltip:AddLine(FormatDelta(delta.value) .. " " .. delta.name, 0, 1, 0)
		else
			tooltip:AddLine(FormatDelta(delta.value) .. " " .. delta.name, 1, 0, 0)
		end
	end
end

-- "[Name]" link -> colored "Name" line, keeping whatever color escape the link uses
local function ItemNameLine(itemLink)
	local colorPrefix, itemName = itemLink:match("^(.-)|H.-|h%[(.-)%]|h")
	if not itemName then return itemLink end
	return colorPrefix .. itemName .. "|r"
end

local function GetItemLinkByID(itemID)
	local getItemInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	return getItemInfo and select(2, getItemInfo(itemID))
end

local function IsItemInfoCached(itemID)
	if C_Item and C_Item.IsItemDataCachedByID then
		return C_Item.IsItemDataCachedByID(itemID)
	end
	return GetItemLinkByID(itemID) ~= nil
end

-- Remember an item still loading, so its GET_ITEM_INFO_RECEIVED redraws the frames
local function WatchItemInfo(itemID)
	if itemID and not IsItemInfoCached(itemID) then
		itemIDsAwaitingInfo[itemID] = true
		-- Nothing else may ask for it (a saved link or stats alone don't): make sure the event comes
		if C_Item and C_Item.RequestLoadItemDataByID then
			C_Item.RequestLoadItemDataByID(itemID)
		end
	end
end

local NO_SLOTS = {} -- shared empty list for sets that aren't compared

local function Update(owner)
	if not (SetComparerDB and SetComparerDB.enabled) then return end
	if not owner or isSetComparerTooltip[owner] or not owner.GetItem then return end
	if not C_EquipmentSet or C_EquipmentSet.GetNumEquipmentSets() == 0 then
		HideAll()
		return
	end

	local _, hoveredLink = owner:GetItem()
	if not hoveredLink then HideAll() return end

	local _, _, _, equipLocation = GetInstantInfo(hoveredLink)
	local candidateSlots = equipLocation and INVENTORY_SLOTS_BY_EQUIP_LOCATION[equipLocation]
	if not candidateSlots then HideAll() return end

	local contentKey = tostring(owner) .. hoveredLink .. "#" .. dataVersion
	if contentKey == displayedContentKey and activeOwnerTooltip == owner
		and (isDisplayingNothing or (setTooltipPool[1] and setTooltipPool[1]:IsShown())) then
		return
	end

	-- Collect set items, merging identical items from different sets
	local comparisonEntries, entryByItemKey = {}, {}
	for _, setID in ipairs(C_EquipmentSet.GetEquipmentSetIDs() or {}) do
		local setName = C_EquipmentSet.GetEquipmentSetInfo(setID)
		local slotsToCompare, setItemIDs, setItemLocations = NO_SLOTS, nil, nil
		if SetComparer.IsSetCompared(setID) then
			slotsToCompare = candidateSlots
			setItemIDs = C_EquipmentSet.GetItemIDs(setID) or {}
			setItemLocations = C_EquipmentSet.GetItemLocations(setID) or {}
		end
		for _, inventorySlot in ipairs(slotsToCompare) do
			local setItem = ResolveSetItem(setID, inventorySlot, setItemIDs, setItemLocations)
			local shouldSkip = not setItem
			if setItem then
				-- Same item you're wearing in a compared slot: already shown by default compare
				if setItem.worn then
					for _, comparedSlot in ipairs(candidateSlots) do
						if setItem.slot == comparedSlot then shouldSkip = true end
					end
				elseif setItem.kind == "saved" then
					-- Only the exact copy (same enchant/suffix): a different copy of the
					-- same item worn in that slot is still worth comparing
					for _, comparedSlot in ipairs(candidateSlots) do
						if GetInventoryItemLink("player", comparedSlot) == setItem.link then shouldSkip = true end
					end
				elseif setItem.kind == "id" then
					for _, comparedSlot in ipairs(candidateSlots) do
						if GetInventoryItemID("player", comparedSlot) == setItem.itemID then shouldSkip = true end
					end
				end
				-- The exact item you're hovering
				if setItem.link and setItem.link == hoveredLink then shouldSkip = true end
			end

			if not shouldSkip then
				local itemKey = setItem.link or ("id:" .. setItem.itemID)
				local entry = entryByItemKey[itemKey]
				if not entry then
					entry = { item = setItem, setLabels = {}, slot = inventorySlot }
					entryByItemKey[itemKey] = entry
					comparisonEntries[#comparisonEntries + 1] = entry
				elseif entry.item.kind == "saved" and setItem.kind ~= "saved" then
					entry.item = setItem -- same copy is readable via another set: show it live
				end
				local setLabel = setName or "?"
				if #candidateSlots > 1 and SLOT_LABELS[inventorySlot] then
					setLabel = setLabel .. " (" .. SLOT_LABELS[inventorySlot] .. ")"
				end
				entry.setLabels[#entry.setLabels + 1] = setLabel
			end
		end
	end

	-- Hide stale
	for index = #comparisonEntries + 1, #setTooltipPool do setTooltipPool[index]:Hide() end
	wipe(itemIDsAwaitingInfo)
	if #comparisonEntries == 0 then
		displayedContentKey, activeOwnerTooltip = contentKey, owner
		isDisplayingNothing = true
		return
	end

	local shownTooltips = {}
	local ownerScale = owner:GetScale()
	local showStatChanges = SetComparerDB.showStatChanges ~= false
	local useCompactFrames = SetComparerDB.compactFrames
	-- Stat changes read the hovered item's stats too: redraw once it has loaded
	if showStatChanges then WatchItemInfo(LinkItemID(hoveredLink)) end
	for index, entry in ipairs(comparisonEntries) do
		local tooltip = GetTooltip(index)
		tooltip:SetScale(ownerScale)
		tooltip:SetOwner(owner, "ANCHOR_NONE")
		tooltip:ClearLines()
		local setItem = entry.item
		if useCompactFrames then
			-- Only the item name and the stat changes
			local setLink = setItem.link
			if setItem.kind == "saved" or setItem.kind == "id" then WatchItemInfo(setItem.itemID) end
			if not setLink and setItem.itemID then
				setLink = GetItemLinkByID(setItem.itemID) -- not cached yet: GET_ITEM_INFO_RECEIVED redraws
			end
			if setLink then
				tooltip:AddLine(ItemNameLine(setLink))
				if showStatChanges then AddStatDelta(tooltip, hoveredLink, setLink, true) end
			else
				tooltip:AddLine(RETRIEVING_ITEM_INFO or "Retrieving item information", 0.6, 0.6, 0.6)
			end
		elseif setItem.kind == "inv" then
			tooltip:SetInventoryItem("player", setItem.slot)
			if showStatChanges then AddStatDelta(tooltip, hoveredLink, setItem.link) end
		elseif setItem.kind == "bag" then
			tooltip:SetBagItem(setItem.bag, setItem.slot)
			if showStatChanges then AddStatDelta(tooltip, hoveredLink, setItem.link) end
		elseif setItem.kind == "saved" then
			tooltip:SetHyperlink(setItem.link)
			WatchItemInfo(setItem.itemID)
			if showStatChanges then AddStatDelta(tooltip, hoveredLink, setItem.link) end
		else
			tooltip:SetItemByID(setItem.itemID)
			WatchItemInfo(setItem.itemID)
			if showStatChanges then
				local setLink = GetItemLinkByID(setItem.itemID)
				-- Not cached yet: GET_ITEM_INFO_RECEIVED redraws once it is
				if setLink then AddStatDelta(tooltip, hoveredLink, setLink) end
			end
			tooltip:AddLine("(item never seen - base stats shown)", 0.6, 0.6, 0.6)
		end
		tooltip.setComparerHeader.text:SetText("Set: " .. table.concat(entry.setLabels, ", "))
		tooltip.setComparerHeader:SetWidth(tooltip.setComparerHeader.text:GetStringWidth() + 20)
		tooltip:Show()
		shownTooltips[#shownTooltips + 1] = tooltip
	end

	Layout(owner, shownTooltips)
	displayedContentKey, activeOwnerTooltip = contentKey, owner
	isDisplayingNothing = false
end

-- Hooks

local function HookHide(frame)
	if not frame or framesWithHideHook[frame] or isSetComparerTooltip[frame] then return end
	framesWithHideHook[frame] = true
	frame:HookScript("OnHide", HideAll)
end

local function OnShowCompare(tooltip)
	tooltip = tooltip or GameTooltip
	if isSetComparerTooltip[tooltip] then return end
	HookHide(tooltip)
	if tooltip.shoppingTooltips then
		HookHide(tooltip.shoppingTooltips[1])
	end
	Update(tooltip)
end

-- Shared with DungeonJournal.lua, which shows the set frames for tooltips that don't go
-- through the default compare
SetComparer.ShowSetFrames = OnShowCompare
SetComparer.HideSetFrames = HideAll

-- Place the shown set frames again beside the compare frames now shown next to owner
-- (the compare frames changed after the set frames were placed)
function SetComparer.LayoutSetFrames(owner)
	if not owner or owner ~= activeOwnerTooltip or isDisplayingNothing then return end
	local shownTooltips = {}
	for _, tooltip in ipairs(setTooltipPool) do
		if tooltip:IsShown() then shownTooltips[#shownTooltips + 1] = tooltip end
	end
	if #shownTooltips > 0 then Layout(owner, shownTooltips) end
end

if GameTooltip_ShowCompareItem then
	hooksecurefunc("GameTooltip_ShowCompareItem", OnShowCompare)
elseif TooltipComparisonManager and TooltipComparisonManager.CompareItem then
	hooksecurefunc(TooltipComparisonManager, "CompareItem", function(_, _, tooltip)
		OnShowCompare(tooltip)
	end)
end

if GameTooltip_HideShoppingTooltips then
	hooksecurefunc("GameTooltip_HideShoppingTooltips", function(tooltip)
		if not isSetComparerTooltip[tooltip] and (not activeOwnerTooltip or tooltip == activeOwnerTooltip)
			and not IsCompareKeptOpen(activeOwnerTooltip) then
			HideAll()
		end
	end)
end

-- Events

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("ADDON_LOADED")
eventFrame:RegisterEvent("MODIFIER_STATE_CHANGED")
eventFrame:RegisterEvent("EQUIPMENT_SETS_CHANGED")
eventFrame:RegisterEvent("PLAYER_EQUIPMENT_CHANGED")
eventFrame:RegisterEvent("BAG_UPDATE_DELAYED")
eventFrame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
eventFrame:RegisterEvent("PLAYER_LOGIN")
for _, eventName in ipairs({ "BANKFRAME_OPENED", "PLAYERBANKSLOTS_CHANGED", "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" }) do
	pcall(eventFrame.RegisterEvent, eventFrame, eventName) -- not every client has every event
end

-- Events after which a set's items may be readable (or different): re-save their links
local SNAPSHOT_EVENTS = {
	PLAYER_LOGIN = true, -- sets and items are loaded by now (ADDON_LOADED is too early)
	EQUIPMENT_SETS_CHANGED = true,
	PLAYER_EQUIPMENT_CHANGED = true,
	BAG_UPDATE_DELAYED = true,
	BANKFRAME_OPENED = true,
	PLAYERBANKSLOTS_CHANGED = true,
}

eventFrame:SetScript("OnEvent", function(_, eventName, firstArgument, secondArgument)
	if eventName == "ADDON_LOADED" then
		if firstArgument == ADDON_NAME then
			SetComparerDB = SetComparerDB or {}
			if SetComparerDB.enabled == nil then SetComparerDB.enabled = true end
			if SetComparerDB.showBankButtons == nil then SetComparerDB.showBankButtons = true end
			if SetComparerDB.showStatChanges == nil then SetComparerDB.showStatChanges = true end
			if SetComparerDB.compactFrames == nil then SetComparerDB.compactFrames = false end
			-- Per character: set IDs are per character. Sets not listed here are compared.
			SetComparerCharDB = SetComparerCharDB or {}
			SetComparerCharDB.hiddenSets = SetComparerCharDB.hiddenSets or {}
			SetComparerCharDB.savedItems = SetComparerCharDB.savedItems or {}
		end
	elseif eventName == "MODIFIER_STATE_CHANGED" then
		if setTooltipPool[1] and setTooltipPool[1]:IsShown() and not IsModifiedClick("COMPAREITEMS")
			and not (GetCVarBool and GetCVarBool("alwaysCompareItems"))
			and not IsCompareKeptOpen(activeOwnerTooltip) then
			HideAll()
		end
	elseif eventName == "GET_ITEM_INFO_RECEIVED" then
		-- Fires for every item the client loads: only redraw for one we are waiting on
		local loadedItemID, loadSucceeded = firstArgument, secondArgument
		if loadedItemID and itemIDsAwaitingInfo[loadedItemID] then
			itemIDsAwaitingInfo[loadedItemID] = nil
			-- An item the server can't return: redrawing would only ask for it again
			if loadSucceeded ~= false and activeOwnerTooltip and activeOwnerTooltip:IsShown() then
				local owner = activeOwnerTooltip
				displayedContentKey = nil
				Update(owner)
			end
		end
	elseif eventName == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
		local bankerInteractionType = Enum and Enum.PlayerInteractionType and Enum.PlayerInteractionType.Banker
		if bankerInteractionType and firstArgument == bankerInteractionType then
			dataVersion = dataVersion + 1
			ScheduleSnapshot()
		end
	else
		dataVersion = dataVersion + 1
		if SNAPSHOT_EVENTS[eventName] then ScheduleSnapshot() end
	end
end)

-- Slash command

SLASH_SETCOMPARER1 = "/setcompare"
SlashCmdList.SETCOMPARER = function(commandText)
	commandText = (commandText or ""):lower()
	if commandText:match("^%s*toggle") then
		-- Quick on/off without opening the panel
		SetComparer.SetCompareEnabled(not SetComparerDB.enabled)
		if SetComparer.RefreshOptions then SetComparer.RefreshOptions() end
		print("|cffffd100SetComparer|r set comparison " .. (SetComparerDB.enabled and "|cff00ff00enabled|r" or "|cffff0000disabled|r"))
		return
	end
	-- /setcompare (and anything else) opens the options panel
	if SetComparer.OpenOptions then
		SetComparer.OpenOptions()
	end
end
