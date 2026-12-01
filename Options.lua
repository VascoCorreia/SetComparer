-- SetComparer: options panel (Esc > Options > AddOns > SetComparer, or /setcompare options)

local _, SetComparer = ...

local optionsPanel = CreateFrame("Frame")
optionsPanel.name = "SetComparer"
optionsPanel:Hide()

local titleText = optionsPanel:CreateFontString(nil, "ARTWORK", "GameFontNormalLarge")
titleText:SetPoint("TOPLEFT", 16, -16)
titleText:SetText("SetComparer")

local subtitleText = optionsPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
subtitleText:SetPoint("TOPLEFT", titleText, "BOTTOMLEFT", 0, -8)
subtitleText:SetText("Compare items against your saved equipment sets, and move sets to and from the bank.")

-- Checkbox helper

local function CreateCheckbox(labelText, tooltipText, onClick)
	local checkbox = CreateFrame("CheckButton", nil, optionsPanel, "UICheckButtonTemplate")
	checkbox:SetSize(26, 26)
	-- Own label: the template's text field is named differently between clients
	checkbox.label = checkbox:CreateFontString(nil, "ARTWORK", "GameFontHighlight")
	checkbox.label:SetPoint("LEFT", checkbox, "RIGHT", 4, 1)
	checkbox.label:SetText(labelText)
	checkbox.tooltipText = tooltipText
	checkbox:SetScript("OnClick", function(self) onClick(self, self:GetChecked() and true or false) end)
	checkbox:SetScript("OnEnter", function(self)
		if not self.tooltipText then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:SetText(self.label:GetText(), 1, 1, 1)
		GameTooltip:AddLine(self.tooltipText, nil, nil, nil, true)
		GameTooltip:Show()
	end)
	checkbox:SetScript("OnLeave", function() GameTooltip:Hide() end)
	return checkbox
end

local function SetCheckboxEnabled(checkbox, enabled)
	checkbox:SetEnabled(enabled)
	if enabled then
		checkbox.label:SetTextColor(1, 1, 1)
	else
		checkbox.label:SetTextColor(0.5, 0.5, 0.5)
	end
end

-- Settings

local compareFramesCheckbox = CreateCheckbox("Show set comparison frames",
	"When you shift-hover an item, show the matching item from each of your equipment sets next to the default comparison.",
	function(_, checked)
		SetComparer.SetCompareEnabled(checked)
		SetComparer.RefreshOptions()
	end)
compareFramesCheckbox:SetPoint("TOPLEFT", subtitleText, "BOTTOMLEFT", -2, -16)

local statChangesCheckbox = CreateCheckbox("Show stat changes on set frames",
	"Add the \"If you replace this item...\" stat changes to each set's comparison frame.",
	function(_, checked)
		SetComparer.SetStatChangesEnabled(checked)
	end)
statChangesCheckbox:SetPoint("TOPLEFT", compareFramesCheckbox, "BOTTOMLEFT", 0, -6)

local compactFramesCheckbox = CreateCheckbox("Compact set frames",
	"Show only the item name and stat changes on each set's comparison frame.",
	function(_, checked)
		SetComparer.SetCompactEnabled(checked)
	end)
compactFramesCheckbox:SetPoint("TOPLEFT", statChangesCheckbox, "BOTTOMLEFT", 0, -6)

local bankButtonsCheckbox = CreateCheckbox("Show bank buttons in the Equipment Manager",
	"Show the \"Put items in bank\" and \"Take items from bank\" buttons on each set in the Equipment Manager.",
	function(_, checked)
		SetComparerDB.showBankButtons = checked
		if SetComparer.DecorateAllRows then SetComparer.DecorateAllRows() end
	end)
bankButtonsCheckbox:SetPoint("TOPLEFT", compactFramesCheckbox, "BOTTOMLEFT", 0, -6)

local setsHeader = optionsPanel:CreateFontString(nil, "ARTWORK", "GameFontNormal")
setsHeader:SetPoint("TOPLEFT", bankButtonsCheckbox, "BOTTOMLEFT", 2, -20)
setsHeader:SetText("Sets to compare against (this character)")

local setsNote = optionsPanel:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
setsNote:SetPoint("TOPLEFT", setsHeader, "BOTTOMLEFT", 0, -4)
setsNote:SetJustifyH("LEFT")

-- One checkbox per saved set (rebuilt whenever the panel is shown or sets change)

local setCheckboxes = {}

local function RefreshSetList()
	local setIDs = C_EquipmentSet and C_EquipmentSet.GetEquipmentSetIDs() or {}
	local isCompareEnabled = SetComparerDB and SetComparerDB.enabled

	if #setIDs == 0 then
		setsNote:SetText("You have no saved equipment sets.")
	elseif not isCompareEnabled then
		setsNote:SetText("Turn on \"Show set comparison frames\" to choose sets.")
	else
		setsNote:SetText("Unticked sets get no comparison frame. New sets are compared by default.")
	end

	for index, setID in ipairs(setIDs) do
		local checkbox = setCheckboxes[index]
		if not checkbox then
			checkbox = CreateCheckbox("", nil, function(self, checked)
				SetComparer.SetSetCompared(self.setID, checked)
			end)
			if index == 1 then
				checkbox:SetPoint("TOPLEFT", setsNote, "BOTTOMLEFT", -2, -8)
			else
				checkbox:SetPoint("TOPLEFT", setCheckboxes[index - 1], "BOTTOMLEFT", 0, -2)
			end
			setCheckboxes[index] = checkbox
		end
		local setName, setIcon = C_EquipmentSet.GetEquipmentSetInfo(setID)
		checkbox.setID = setID
		checkbox.label:SetText(setIcon and ("|T" .. setIcon .. ":16|t " .. (setName or "?")) or (setName or "?"))
		checkbox:SetChecked(SetComparer.IsSetCompared(setID))
		SetCheckboxEnabled(checkbox, isCompareEnabled)
		checkbox:Show()
	end
	for index = #setIDs + 1, #setCheckboxes do setCheckboxes[index]:Hide() end
end

function SetComparer.RefreshOptions()
	if not SetComparerDB then return end
	compareFramesCheckbox:SetChecked(SetComparerDB.enabled)
	statChangesCheckbox:SetChecked(SetComparerDB.showStatChanges ~= false)
	SetCheckboxEnabled(statChangesCheckbox, SetComparerDB.enabled)
	compactFramesCheckbox:SetChecked(SetComparerDB.compactFrames == true)
	SetCheckboxEnabled(compactFramesCheckbox, SetComparerDB.enabled)
	bankButtonsCheckbox:SetChecked(SetComparerDB.showBankButtons ~= false)
	RefreshSetList()
end

optionsPanel:SetScript("OnShow", SetComparer.RefreshOptions)

local eventFrame = CreateFrame("Frame")
eventFrame:RegisterEvent("EQUIPMENT_SETS_CHANGED")
eventFrame:SetScript("OnEvent", function()
	if optionsPanel:IsShown() then RefreshSetList() end
end)

-- Register with the game's options window

local settingsCategory
if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
	settingsCategory = Settings.RegisterCanvasLayoutCategory(optionsPanel, optionsPanel.name)
	Settings.RegisterAddOnCategory(settingsCategory)
elseif InterfaceOptions_AddCategory then
	InterfaceOptions_AddCategory(optionsPanel)
end

SetComparer.OptionsPanel = optionsPanel

function SetComparer.OpenOptions()
	if settingsCategory and Settings and Settings.OpenToCategory then
		Settings.OpenToCategory(settingsCategory.GetID and settingsCategory:GetID() or settingsCategory.ID)
	elseif InterfaceOptionsFrame_OpenToCategory then
		-- Called twice: the first call sometimes only opens the window
		InterfaceOptionsFrame_OpenToCategory(optionsPanel)
		InterfaceOptionsFrame_OpenToCategory(optionsPanel)
	end
end
