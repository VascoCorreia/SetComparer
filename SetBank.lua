-- SetComparer: bank buttons for each set in the Equipment Manager.
--   Bag icon:   take the set's items from the bank into your bags.
--   Chest icon: put the set's items from your bags into the bank.

local _, SetComparer = ...

local DecodeLocation = SetComparer.DecodeLocation
local GetContainerLink = SetComparer.GetContainerLink
local LinkItemID = SetComparer.LinkItemID

local LOCATION_EMPTY, LOCATION_IGNORED, LOCATION_MISSING = 0, 1, -1
local NUM_CHARACTER_BANK_TABS = 6

-- Container helpers (C_Container with fallbacks to the old globals)

local function NumSlots(bag)
	if C_Container and C_Container.GetContainerNumSlots then
		return C_Container.GetContainerNumSlots(bag) or 0
	end
	return GetContainerNumSlots and GetContainerNumSlots(bag) or 0
end

local function NumFreeSlots(bag)
	if C_Container and C_Container.GetContainerNumFreeSlots then
		return C_Container.GetContainerNumFreeSlots(bag)
	end
	return GetContainerNumFreeSlots(bag)
end

-- Item ID in a container slot, without parsing the link when the client can tell us directly
local function ContainerItemID(bag, slot)
	if C_Container and C_Container.GetContainerItemID then
		return C_Container.GetContainerItemID(bag, slot)
	end
	return LinkItemID(GetContainerLink(bag, slot))
end

-- Number key for a container position (slots stay well below 1000)
local function PositionKey(bag, slot)
	return bag * 1000 + slot
end

local function UseItem(bag, slot)
	if C_Container and C_Container.UseContainerItem then
		C_Container.UseContainerItem(bag, slot)
	else
		UseContainerItem(bag, slot)
	end
end

-- Your bags: backpack + 4 bags. The reagent bag (5) can't hold gear.
local function GetBagContainers()
	local bagContainers = {}
	for bag = 0, NUM_BAG_SLOTS or 4 do
		if NumSlots(bag) > 0 then bagContainers[#bagContainers + 1] = bag end
	end
	return bagContainers
end

-- Character bank tabs (containers 6-11 on this client), plus the old-style
-- main bank container if it has any slots. Unbought tabs have 0 slots.
local function GetBankContainers()
	local bankContainers, alreadyAdded = {}, {}
	local function addContainer(bag)
		if bag and not alreadyAdded[bag] and NumSlots(bag) > 0 then
			alreadyAdded[bag] = true
			bankContainers[#bankContainers + 1] = bag
		end
	end
	local bagIndexEnum = Enum and Enum.BagIndex
	if bagIndexEnum and bagIndexEnum.CharacterBankTab_1 then
		for tabNumber = 1, NUM_CHARACTER_BANK_TABS do
			addContainer(bagIndexEnum["CharacterBankTab_" .. tabNumber])
		end
	else
		local firstBankTab = (NUM_BAG_SLOTS or 4) + 2 -- bags 0-4, reagent bag 5
		for bag = firstBankTab, firstBankTab + NUM_CHARACTER_BANK_TABS - 1 do addContainer(bag) end
	end
	addContainer(BANK_CONTAINER)
	return bankContainers
end

-- Free slots that can hold gear (bag family 0 = ordinary bag / bank tab)
local function FreeSlots(containers)
	local freeSlotCount = 0
	for _, bag in ipairs(containers) do
		local containerFreeSlots, bagFamily = NumFreeSlots(bag)
		if containerFreeSlots and (bagFamily == nil or bagFamily == 0) then
			freeSlotCount = freeSlotCount + containerFreeSlots
		end
	end
	return freeSlotCount
end

-- Finding a set's items in the bank or in your bags

-- source is "bank" or "bags". Returns a list of { bag, slot, itemID } for every
-- item of the set found there. Each container position is used at most once.
local function FindSetItems(setID, source)
	local setItemIDs = C_EquipmentSet.GetItemIDs(setID) or {}
	local setItemLocations = C_EquipmentSet.GetItemLocations(setID) or {}
	local searchBank = (source == "bank")
	local containers = searchBank and GetBankContainers() or GetBagContainers()
	local claimedPositions, foundItems = {}, {}

	-- Built on first need, by one pass over the containers:
	-- positionKeysByItemID[itemID] = { positionKey, ... } in container order, then slot order
	local positionKeysByItemID, bagByPositionKey, slotByPositionKey

	local function indexContainers()
		positionKeysByItemID, bagByPositionKey, slotByPositionKey = {}, {}, {}
		for _, bag in ipairs(containers) do
			for slot = 1, NumSlots(bag) do
				local containerItemID = ContainerItemID(bag, slot)
				if containerItemID then
					local positionKey = PositionKey(bag, slot)
					local positionKeys = positionKeysByItemID[containerItemID]
					if not positionKeys then
						positionKeys = {}
						positionKeysByItemID[containerItemID] = positionKeys
					end
					positionKeys[#positionKeys + 1] = positionKey
					bagByPositionKey[positionKey] = bag
					slotByPositionKey[positionKey] = slot
				end
			end
		end
	end

	local function findUnclaimedPosition(itemID)
		if not positionKeysByItemID then indexContainers() end
		local positionKeys = positionKeysByItemID[itemID]
		if not positionKeys then return nil end
		for _, positionKey in ipairs(positionKeys) do
			if not claimedPositions[positionKey] then
				return bagByPositionKey[positionKey], slotByPositionKey[positionKey]
			end
		end
	end

	for inventorySlot = 1, 19 do
		local itemID, location = setItemIDs[inventorySlot], setItemLocations[inventorySlot]
		if itemID and itemID ~= 0 and location and location ~= LOCATION_EMPTY and location ~= LOCATION_IGNORED then
			-- Missing items are only looked for in the bank (the game would know if they were in your bags)
			local isInSource, bag, slot = (location == LOCATION_MISSING and searchBank), nil, nil
			if location > LOCATION_IGNORED then
				local _, isBank, isBags, decodedSlot, decodedBag = DecodeLocation(location)
				if searchBank then
					isInSource = isBank
				else
					isInSource = isBags and not isBank
				end
				-- Trust the decoded position only if it really holds this item
				if isInSource and isBags and not claimedPositions[PositionKey(decodedBag, decodedSlot)]
					and ContainerItemID(decodedBag, decodedSlot) == itemID then
					bag, slot = decodedBag, decodedSlot
				end
			end
			if isInSource then
				if not bag then bag, slot = findUnclaimedPosition(itemID) end
				if bag then
					claimedPositions[PositionKey(bag, slot)] = true
					foundItems[#foundItems + 1] = { bag = bag, slot = slot, itemID = itemID }
				end
			end
		end
	end
	return foundItems
end

function SetComparer.FindSetItemsInBank(setID) return FindSetItems(setID, "bank") end
function SetComparer.FindSetItemsInBags(setID) return FindSetItems(setID, "bags") end

-- Moving items

local isBankOpen = false

function SetComparer.IsBankOpen() return isBankOpen end

local function ShowErrorText(message, red, green, blue)
	UIErrorsFrame:AddMessage(message, red or 1.0, green or 0.1, blue or 0.1, 1.0)
end

-- source "bank": bank -> bags. source "bags": bags -> bank.
-- With the bank open, "using" an item moves it to the other side.
local function MoveSet(setID, source)
	if not isBankOpen then
		ShowErrorText("Bank not open")
		return 0
	end

	local movingToBags = (source == "bank")
	local setName = C_EquipmentSet.GetEquipmentSetInfo(setID) or "?"
	local setItems = FindSetItems(setID, source)
	if #setItems == 0 then
		ShowErrorText(("No items from %s in %s"):format(setName, movingToBags and "bank" or "bags"), 1.0, 0.82, 0)
		return 0
	end

	local freeSlotCount = FreeSlots(movingToBags and GetBagContainers() or GetBankContainers())
	local movedCount = 0
	for _, setItem in ipairs(setItems) do
		if movedCount >= freeSlotCount then break end
		UseItem(setItem.bag, setItem.slot)
		movedCount = movedCount + 1
	end

	if movedCount < #setItems then
		ShowErrorText(("Not enough %s space (moved %d of %d)"):format(movingToBags and "bag" or "bank", movedCount, #setItems))
	end
	if movedCount > 0 then
		print(("|cffffd100SetComparer|r: moved %d item%s of %s %s bank."):format(
			movedCount, movedCount == 1 and "" or "s", setName, movingToBags and "from" or "to"))
	end
	return movedCount
end

function SetComparer.TakeSetFromBank(setID) return MoveSet(setID, "bank") end
function SetComparer.PutSetInBank(setID) return MoveSet(setID, "bags") end

-- Equipment Manager row buttons

-- Listed right to left: the first button sits just left of the equipped checkmark,
-- each following button sits left of the previous one.
local BANK_BUTTON_DEFINITIONS = {
	{ frameKey = "setComparerTakeFromBankButton", source = "bank", icon = "Interface\\Icons\\INV_Misc_Bag_10",
		title = "Take items from bank", itemsLocationName = "bank" },
	{ frameKey = "setComparerPutInBankButton", source = "bags", icon = "Interface\\Icons\\INV_Box_02",
		title = "Put items in bank", itemsLocationName = "bags" },
}
local BUTTON_SIZE, BUTTON_GAP = 16, 2
local CHECKMARK_FALLBACK_OFFSET = -32 -- from the row's right edge, when the row has no .Check

local function IsFrame(value)
	return type(value) == "table" and type(value.GetObjectType) == "function"
end

-- The data a scroll-box row currently shows (a plain table), if the client provides it
local function RowElementData(row)
	if type(row.GetElementData) == "function" then
		local succeeded, elementData = pcall(row.GetElementData, row)
		if succeeded and type(elementData) == "table" and not IsFrame(elementData) then return elementData end
	end
end

-- The set a row currently shows. Rows are recycled, so this is read at click time.
local function RowSetID(row)
	local elementData = RowElementData(row)
	if elementData then
		if elementData.setID then return elementData.setID end
		if elementData.addSetButton then return nil end -- the "New Set" row
	end
	if row.setID then return row.setID end
	if row.name and row.name ~= "" and C_EquipmentSet.GetEquipmentSetID then
		return C_EquipmentSet.GetEquipmentSetID(row.name)
	end
end

local function Button_OnClick(self)
	local setID = RowSetID(self:GetParent())
	if setID then MoveSet(setID, self.setComparerButtonDefinition.source) end
end

local function Button_OnEnter(self)
	local buttonDefinition = self.setComparerButtonDefinition
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:SetText(buttonDefinition.title)
	local setID = RowSetID(self:GetParent())
	if not isBankOpen then
		GameTooltip:AddLine("Open your bank first", 1, 0.1, 0.1)
	elseif setID then
		local itemCount = #FindSetItems(setID, buttonDefinition.source)
		GameTooltip:AddLine(("%d item%s of this set %s in your %s"):format(
			itemCount, itemCount == 1 and "" or "s", itemCount == 1 and "is" or "are",
			buttonDefinition.itemsLocationName), 1, 1, 1)
	end
	GameTooltip:Show()
end

local function Button_OnLeave()
	GameTooltip:Hide()
end

local function DecorateRow(row)
	if not IsFrame(row) then return end
	local showButtons = not (SetComparerDB and SetComparerDB.showBankButtons == false)
	local rowShowsSet = showButtons and RowSetID(row) ~= nil
	local previousButton
	for _, buttonDefinition in ipairs(BANK_BUTTON_DEFINITIONS) do
		local button = row[buttonDefinition.frameKey]
		if not button then
			button = CreateFrame("Button", nil, row)
			button.setComparerButtonDefinition = buttonDefinition
			button:SetSize(BUTTON_SIZE, BUTTON_SIZE)
			if previousButton then
				button:SetPoint("RIGHT", previousButton, "LEFT", -BUTTON_GAP, 0)
			elseif row.Check then
				-- Keep clear of the green "equipped" checkmark
				button:SetPoint("RIGHT", row.Check, "LEFT", -BUTTON_GAP, 0)
			else
				button:SetPoint("RIGHT", row, "RIGHT", CHECKMARK_FALLBACK_OFFSET, 0)
			end
			button:SetFrameLevel(row:GetFrameLevel() + 5)
			button:SetNormalTexture(buttonDefinition.icon)
			button:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
			button:SetScript("OnClick", Button_OnClick)
			button:SetScript("OnEnter", Button_OnEnter)
			button:SetScript("OnLeave", Button_OnLeave)
			row[buttonDefinition.frameKey] = button
		end
		button:SetShown(rowShowsSet)
		previousButton = button
	end
end

local function GetPane()
	return PaperDollEquipmentManagerPane or (PaperDollFrame and PaperDollFrame.EquipmentManagerPane)
end

-- All row frames currently in the set list. Asks the list for its rows instead of
-- relying on the argument order of the row-init callback (which differs between clients).
local function GetRows(pane)
	local scrollBox = pane.ScrollBox
	if scrollBox then
		if type(scrollBox.GetFrames) == "function" then
			local succeeded, frames = pcall(scrollBox.GetFrames, scrollBox)
			if succeeded and type(frames) == "table" and #frames > 0 then return frames end
		end
		if scrollBox.ScrollTarget and scrollBox.ScrollTarget.GetChildren then
			return { scrollBox.ScrollTarget:GetChildren() }
		end
		return {}
	end
	return pane.buttons or {} -- older hybrid scroll frame
end

local function DecorateAllRows()
	local pane = GetPane()
	if not pane then return end
	for _, row in ipairs(GetRows(pane)) do DecorateRow(row) end
end

SetComparer.DecorateAllRows = DecorateAllRows

local isPaneHooked = false
local function HookEquipmentManager()
	if isPaneHooked then return end
	local pane = GetPane()
	if not pane then return end
	isPaneHooked = true

	if pane.ScrollBox and ScrollUtil and ScrollUtil.AddInitializedFrameCallback then
		-- Called whenever a row is (re)assigned to a set; arguments are ignored on purpose
		ScrollUtil.AddInitializedFrameCallback(pane.ScrollBox, DecorateAllRows, pane, true)
	end
	if PaperDollEquipmentManagerPane_Update then
		hooksecurefunc("PaperDollEquipmentManagerPane_Update", DecorateAllRows)
	end
	pane:HookScript("OnShow", DecorateAllRows)
end

-- Events

local eventFrame = CreateFrame("Frame")
for _, eventName in ipairs({
	"PLAYER_LOGIN", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
	"PLAYER_INTERACTION_MANAGER_FRAME_SHOW", "PLAYER_INTERACTION_MANAGER_FRAME_HIDE",
}) do
	pcall(eventFrame.RegisterEvent, eventFrame, eventName) -- not every client has every event
end

local function IsBankerInteraction(interactionType)
	local interactionTypes = Enum and Enum.PlayerInteractionType
	return interactionTypes and interactionTypes.Banker and interactionType == interactionTypes.Banker
end

eventFrame:SetScript("OnEvent", function(_, eventName, firstArgument)
	if eventName == "PLAYER_LOGIN" then
		HookEquipmentManager()
	elseif eventName == "BANKFRAME_OPENED" then
		isBankOpen = true
	elseif eventName == "BANKFRAME_CLOSED" then
		isBankOpen = false
	elseif eventName == "PLAYER_INTERACTION_MANAGER_FRAME_SHOW" then
		if IsBankerInteraction(firstArgument) then isBankOpen = true end
	elseif eventName == "PLAYER_INTERACTION_MANAGER_FRAME_HIDE" then
		if IsBankerInteraction(firstArgument) then isBankOpen = false end
	end
end)

HookEquipmentManager()
