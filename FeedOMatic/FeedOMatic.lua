------------------------------------------------------
-- FeedOMatic.lua
------------------------------------------------------
local addonName, addonTable = ...; 

-- letting these be global inside Ace callbacks causes bugs
local FOM_Config, FOM_IsInDiet, FOM_IsKnownFood, FOM_CategoryNames, FOM_FoodsUIList

-- Food quality by itemLevel
--
-- levelDelta = petLevel - foodItemLevel
-- levelDelta > 10 = won't eat
FOM_DELTA_EATS = 10;	-- levelDelta > 10 = won't eat
FOM_DELTA_LIKES = 6;   -- 6 < levelDelta ≤ 10 = 17 happiness per tick (WILL EAT)
FOM_DELTA_LOVES = 2;   -- 2 < levelDelta ≤ 6 = 17 happiness per tick (LIKES)
-- levelDelta ≤ 2 = 35 happiness per tick (LOVES)

-- constants
MAX_KEEPOPEN_SLOTS = 150;
FOM_FEED_PET_SPELL_ID = 1106991;  -- Feed Pet spell ID for 3.3.5
FOM_COOKING_SPELL_ID = 2550;   -- Cooking profession spell ID for 3.3.5

-- Variables
FOM_LastPetName = nil;
FOM_LastMountState = nil;

FOM_CookingDifficulty = {};
FOM_CookingRecipes = {};

-- Anti-freeze code borrowed from ReagentInfo (in turn, from Quest-I-On):
-- keeps WoW from locking up if we try to scan the tradeskill window too fast.
FOM_TradeSkillLock = { };
FOM_TradeSkillLock.Locked = false;
FOM_TradeSkillLock.EventTimer = 0;
FOM_TradeSkillLock.EventCooldown = 0;
FOM_TradeSkillLock.EventCooldownTime = 1;

FOM_DifficultyLabels = {
	GFWUtils.Hilite("all"),
	GFWUtils.ColorText("easy", QuestDifficultyColors["standard"]),
	GFWUtils.ColorText("medium", QuestDifficultyColors["difficult"]),
	GFWUtils.ColorText("difficult", QuestDifficultyColors["verydifficult"]),
	GFWUtils.ColorText("unknown", QuestDifficultyColors["impossible"]),
};

FOM_DifficultyColors = {
	QuestDifficultyColors["trivial"],
	QuestDifficultyColors["standard"],
	QuestDifficultyColors["difficult"],
	QuestDifficultyColors["verydifficult"],
	QuestDifficultyColors["impossible"],
};

FOM_CategoryNames = { -- localized keys for FOM_FoodTypes indexes
	FOM_OPTIONS_FOODS_CONJURED,
	FOM_OPTIONS_FOODS_BASIC,
	FOM_OPTIONS_FOODS_BONUS,
	FOM_OPTIONS_FOODS_INEDIBLE,
};

function FOM_FeedButton_PostClick(self, button, down)
    if (not FOM_GetFeedPetSpellName()) then
        local version = GetAddOnMetadata(addonName, "Version");
        GFWUtils.PrintOnce(GFWUtils.Red("Feed-O-Matic v."..version.." error:").."Can't find Feed Pet spell. (Have you finished your level 10 Hunter quests?)");
        return;
    end
    if not (UnitExists("pet") and HasPetUI()) then
        return;
    end
    
    if (not down) then
        if (button == "RightButton") then
            -- Show button menu instead of config
            FOM_ShowButtonMenu();
        elseif (FOM_NextFoodLink and not FOM_NoFoodError and not InCombatLockdown()) then
            -- successful feed, messages are produced elsewhere
        elseif (FOM_NoFoodError and not IsAltKeyDown()) then
            if (FOM_NextFoodLink) then
                GFWUtils.Note(FOM_NoFoodError.."\n"..string.format(FOM_FALLBACK_MESSAGE, FOM_NextFoodLink));
            else
                GFWUtils.Note(FOM_NoFoodError);
            end
        end
    end
end

function FOM_FeedButton_OnEnter()
    if (FOM_Config.NoFeedButtonTooltip) then return; end
    
    FOM_FeedTooltip:SetOwner(FOM_FeedButton, "ANCHOR_RIGHT");
    FOM_FeedTooltip:ClearLines(); -- Clear any previous content
    
    local blankLine = false;
    local linesAdded = 0;
    
    if UnitExists("pet") and HasPetUI() then
        -- Add happiness status at the top
        local happiness = GetPetHappiness();
        if (happiness == 3) then
            FOM_FeedTooltip:AddLine(FOM_PET_ALREADY_HAPPY, 0, 1, 0); -- Green text
            linesAdded = linesAdded + 1;
            blankLine = true;
        end
    end
    
    if (FOM_NextFoodLink) then
        -- DON'T use SetBagItem() - that shows the full item tooltip
        -- Instead, just get the item name from the link
        local itemName = FOM_NameFromLink(FOM_NextFoodLink);
        
        if itemName then
            -- Add item name in yellow/gold color
            FOM_FeedTooltip:AddLine(itemName, 1, 1, 0); -- Yellow text for item name
            
            -- Get and add item level
            local itemID = FOM_IDFromLink(FOM_NextFoodLink);
            if itemID then
                local _, _, _, itemLevel = GetItemInfo(itemID);
                if itemLevel then
                    FOM_FeedTooltip:AddLine("Item Level: " .. itemLevel, 0.8, 0.8, 0.8);
                    linesAdded = linesAdded + 1;
                    
                    -- Calculate and add pet reaction to food (likes/loves)
                    if UnitExists("pet") then
                        local petLevel = UnitLevel("pet");
                        local levelDelta = petLevel - itemLevel;
                        
                        -- Determine food quality based on level delta
                        local reactionText, reactionColor;
						if levelDelta > FOM_DELTA_EATS then
							reactionText = "Won't Eat";
							reactionColor = QuestDifficultyColors["trivial"];
						elseif levelDelta > FOM_DELTA_LIKES then  -- Changed from: and levelDelta <= FOM_DELTA_EATS
							reactionText = "Will Eat";
							reactionColor = QuestDifficultyColors["standard"];
						elseif levelDelta > FOM_DELTA_LOVES then  -- Changed from: and levelDelta <= FOM_DELTA_LIKES
							reactionText = "Likes";
							reactionColor = QuestDifficultyColors["difficult"];
						elseif levelDelta <= FOM_DELTA_LOVES then
							reactionText = "Loves!";
							reactionColor = QuestDifficultyColors["verydifficult"];
						else
							reactionText = "Unknown";
							reactionColor = {r = 0.8, g = 0.8, b = 0.8};
						end
                        
                        -- Add reaction to tooltip
                        FOM_FeedTooltip:AddLine("Pet Reaction: " .. reactionText, 
                                               reactionColor.r, reactionColor.g, reactionColor.b);
                        linesAdded = linesAdded + 1;
                        
                        -- Optional: Add happiness gain information
						if levelDelta <= FOM_DELTA_EATS then
							local happinessGain;
							if levelDelta > FOM_DELTA_LIKES then
								happinessGain = "17 happiness per tick";  -- Changed from 8
							elseif levelDelta > FOM_DELTA_LOVES then
								happinessGain = "35 happiness per tick";  -- Changed from 17 (stays same)
							else
								happinessGain = "35 happiness per tick";
							end
							FOM_FeedTooltip:AddLine("Happiness: " .. happinessGain, 0.6, 0.8, 0.6);
							linesAdded = linesAdded + 1;
						end
                    end
                end
            end
        end
        
        if (FOM_NoFoodError) then
            FOM_FeedTooltip:AddLine(FOM_NoFoodError, RED_FONT_COLOR.r, RED_FONT_COLOR.g, RED_FONT_COLOR.b, 1);
            linesAdded = linesAdded + 1;
        end
    else
        FOM_FeedTooltip:AddLine(FOM_BUTTON_TOOLTIP_NOFOOD, 1, 1, 1);
        if FOM_NoFoodError then
            FOM_FeedTooltip:AddLine(FOM_NoFoodError, RED_FONT_COLOR.r, RED_FONT_COLOR.g, RED_FONT_COLOR.b, 1);
            linesAdded = linesAdded + 1;
        end
    end
    
    if (not blankLine) then
        FOM_FeedTooltip:AddLine(" ");
    end
    FOM_FeedTooltip:AddLine(FOM_BUTTON_TOOLTIP2, GRAY_FONT_COLOR.r, GRAY_FONT_COLOR.g, GRAY_FONT_COLOR.b);
    linesAdded = linesAdded + 1;
    
    FOM_TooltipDebug();
    
    FOM_FeedTooltip:Show();
end

function FOM_TooltipDebug()	
	-- old	
	if (FOM_Debug) then
		FOM_FeedTooltip:AddLine(" ");
		FOM_FeedTooltip:AddLine("Next Foods:");
		for _, foodInfo in pairs(SortedFoodList) do
			local line = string.format("%dx%s (bag %d, slot %d)", foodInfo.count, foodInfo.link, foodInfo.bag, foodInfo.slot);
			if (foodInfo.useful) then
				line = line .. " (useful)";
			end
			if (foodInfo.temp) then
				line = line .. " (temp)";
			end
			local color;
			if (foodInfo.delta > FOM_DELTA_EATS) then
				color = QuestDifficultyColors["trivial"];
			elseif (foodInfo.delta > FOM_DELTA_LIKES and foodInfo.delta <= FOM_DELTA_EATS) then
				color = QuestDifficultyColors["standard"];
			elseif (foodInfo.delta > FOM_DELTA_LOVES and foodInfo.delta <= FOM_DELTA_LIKES) then
				color = QuestDifficultyColors["difficult"];
			elseif (foodInfo.delta <= FOM_DELTA_LOVES) then
				color = QuestDifficultyColors["verydifficult"];
			end
			FOM_FeedTooltip:AddLine(line, color.r, color.g, color.b);
		end
	end
end

function FOM_FeedButton_OnLeave()
	FOM_FeedTooltip:Hide();
end

function FOM_OnLoad(self)

	-- Register for Events
	self:RegisterEvent("VARIABLES_LOADED");
	self:RegisterEvent("SPELLS_CHANGED");

	-- Register Slash Commands
	SLASH_FEEDOMATIC1 = "/feedomatic";
	SLASH_FEEDOMATIC2 = "/fom";
	SLASH_FEEDOMATIC3 = "/feed";
	SLASH_FEEDOMATIC4 = "/petfeed"; -- Rauen's PetFeed compatibility
	SLASH_FEEDOMATIC5 = "/pf";
	SlashCmdList["FEEDOMATIC"] = function(msg)
		FOM_ChatCommandHandler(msg);
	end
		
	BINDING_HEADER_GFW_FEEDOMATIC = GetAddOnMetadata(addonName, "Title"); -- gets us the localized title if needed
	
	--GFWUtils.Debug = true;

end

function FOM_HookTooltip(frame)
	if (frame:GetScript("OnTooltipSetItem")) then
		frame:HookScript("OnTooltipSetItem", FOM_OnTooltipSetItem);
	else
		frame:SetScript("OnTooltipSetItem", FOM_OnTooltipSetItem);
	end
end

function FOM_OnTooltipSetItem(self)
	local name, link = self:GetItem();

	if (FOM_Config.Tooltip and link and UnitExists("pet") and HasPetUI()) then
				
		local itemID = FOM_IDFromLink(link);
		if (not FOM_IsInDiet(itemID)) then
			return false;
		end
		
		local color;
		local _, _, _, itemLevel = GetItemInfo(itemID);
		if (itemLevel) then
			local levelDelta = UnitLevel("pet") - itemLevel;
			local petName = UnitName("pet");
			if (levelDelta > FOM_DELTA_EATS) then
				color = QuestDifficultyColors["trivial"];
				self:AddLine(string.format(FOM_QUALITY_UNDER, petName), color.r, color.g, color.b);
				return true;
			elseif (levelDelta >= FOM_DELTA_LIKES and levelDelta <= FOM_DELTA_EATS) then
				color = QuestDifficultyColors["standard"];
				self:AddLine(string.format(FOM_QUALITY_WILL, petName), color.r, color.g, color.b);
				return true;
			elseif (levelDelta >= FOM_DELTA_LOVES and levelDelta < FOM_DELTA_LIKES) then
				color = QuestDifficultyColors["difficult"];
				self:AddLine(string.format(FOM_QUALITY_LIKE, petName), color.r, color.g, color.b);
				return true;
			elseif (levelDelta < FOM_DELTA_LOVES) then
				color = QuestDifficultyColors["verydifficult"];
				self:AddLine(string.format(FOM_QUALITY_LOVE, petName), color.r, color.g, color.b);
				return true;
			end
		end
	end
end

function FOM_GetFeedPetSpellName()
	-- we can get the spell name from the ID
	local _;
	FOM_FeedPetSpellName, _, FOM_FeedPetSpellIcon = GetSpellInfo(FOM_FEED_PET_SPELL_ID);
	
	BINDING_NAME_FOM_FEED = FOM_FeedPetSpellName;
	
	-- but we also want to know whether the player knows the spell	
	if (IsSpellKnown(FOM_FEED_PET_SPELL_ID) or IsSpellKnown(FOM_FEED_PET_SPELL_ID, true)) then
		return FOM_FeedPetSpellName;
	end
	
	return nil;
end

function FOM_Initialize(self)
    
    local _, realClass = UnitClass("player");
    if (realClass ~= "HUNTER") then
        self:UnregisterAllEvents();
        return;
    end
    
    if (UnitLevel("player") < 10) then return; end
        
    -- track whether foods are useful for Cooking 
    self:RegisterEvent("TRADE_SKILL_SHOW");
    self:RegisterEvent("TRADE_SKILL_UPDATE");

    -- Catch when feeding happened so we can notify/emote
    self:RegisterEvent("CHAT_MSG_PET_INFO");
    self:RegisterEvent("CHAT_MSG_SPELL_TRADESKILLS");
    
    -- Only subscribe to inventory updates once we're in the world
    self:RegisterEvent("PLAYER_ENTERING_WORLD");
    self:RegisterEvent("PLAYER_LEAVING_WORLD");
    -- Add mount/dismount event
    self:RegisterEvent("UPDATE_BONUS_ACTIONBAR"); -- Fires when mounting/dismounting

    -- Events for trying to catch when the pet needs feeding
    self:RegisterEvent("UNIT_PET");
    self:RegisterEvent("PET_BAR_SHOWGRID");
    self:RegisterEvent("UNIT_NAME_UPDATE");
    self:RegisterEvent("PET_BAR_UPDATE");
    self:RegisterEvent("PET_UI_UPDATE");
    self:RegisterEvent("PLAYER_REGEN_ENABLED");
    self:RegisterEvent("UNIT_HAPPINESS");

    -- events for managing feed button
    self:RegisterEvent("SPELL_UPDATE_COOLDOWN");
    self:RegisterEvent("SPELL_UPDATE_USABLE");
    
    -- create feed button - DETACHED from PetFrame
    FOM_FeedButton = CreateFrame("Button", "FOM_FeedButton", UIParent, "SecureActionButtonTemplate");
    FOM_FeedButton:SetWidth(23);
    FOM_FeedButton:SetHeight(22);
    
    -- Set to a reasonable frame level
    FOM_FeedButton:SetFrameLevel(10);
    FOM_FeedButton:SetFrameStrata("MEDIUM");
    
    -- Create the button elements
    FOM_FeedButton:SetNormalTexture("");
    FOM_FeedButton:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress");
    FOM_FeedButton:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD");
    
    -- Create icon
    FOM_FeedButtonIcon = FOM_FeedButton:CreateTexture("FOM_FeedButtonIcon", "ARTWORK");
    FOM_FeedButtonIcon:SetAllPoints();
    FOM_FeedButtonIcon:SetTexCoord(0.1, 0.9, 0.1, 0.9);
    
    -- Create cooldown
    FOM_FeedButtonCooldown = CreateFrame("Cooldown", "FOM_FeedButtonCooldown", FOM_FeedButton, "CooldownFrameTemplate");
    FOM_FeedButtonCooldown:SetAllPoints();
    
    -- Create count text
    FOM_FeedButtonCount = FOM_FeedButton:CreateFontString("FOM_FeedButtonCount", "OVERLAY", "NumberFontNormal");
    FOM_FeedButtonCount:SetPoint("BOTTOMRIGHT", FOM_FeedButton, "BOTTOMRIGHT", -2, 2);
    FOM_FeedButtonCount:SetJustifyH("RIGHT");
    
    -- Set initial position - make it movable so user can reposition
    FOM_FeedButton:SetPoint("CENTER", UIParent, "CENTER", 0, 0);
    FOM_FeedButton:ClearAllPoints();
    
    -- Load saved position if it exists
    if FOM_Config.ButtonPosition then
		local pos = FOM_Config.ButtonPosition
		local relativeTo = pos.relativeTo and _G[pos.relativeTo] or UIParent
		
		FOM_FeedButton:SetPoint(pos.point or "CENTER", 
							relativeTo, 
							pos.relativePoint or "CENTER", 
							pos.x or 0, 
							pos.y or 0);
	else
		-- Default position (near default PetFrame)
		FOM_FeedButton:SetPoint("LEFT", PetFrame, "RIGHT", -7, -4);
	end
    
    FOM_FeedButton:RegisterForClicks("LeftButtonUp", "RightButtonUp");
    FOM_FeedButton:SetScript("PostClick", FOM_FeedButton_PostClick);
    FOM_FeedButton:SetScript("OnEnter", FOM_FeedButton_OnEnter);
    FOM_FeedButton:SetScript("OnLeave", FOM_FeedButton_OnLeave);
    
    -- Make it movable for positioning
    FOM_FeedButton:SetMovable(true);
    FOM_FeedButton:SetUserPlaced(true);
    FOM_FeedButton:RegisterForDrag("LeftButton");
    FOM_FeedButton:SetScript("OnDragStart", function(self) 
        self:StartMoving();
    end);
    FOM_FeedButton:SetScript("OnDragStop", function(self) 
        self:StopMovingOrSizing();
        -- Save position
        FOM_SaveButtonPosition();
    end);
    
    if (FOM_Config.NoButton) then
        FOM_FeedButton:Hide();
    else
        FOM_FeedButton:Show();
    end
    
    FOM_FeedButtonLoyalty = FOM_FeedButton:CreateFontString("FOM_FeedButtonLoyalty", "OVERLAY", "GameFontNormalSmall");
    FOM_FeedButtonLoyalty:SetPoint("BOTTOM", FOM_FeedButton, "TOP", 0, 2); -- ABOVE the button
    FOM_FeedButtonLoyalty:SetJustifyH("CENTER");
    FOM_FeedButtonLoyalty:SetTextColor(1, 0.82, 0); -- Gold color for better visibility

    FOM_FeedButtonLoyalty:SetFont("Fonts\\FRIZQT__.TTF", 10); -- 10 is quite small
    
    -- set key binding to click FOM_FeedButton
    FOM_UpdateBindings();
    self:RegisterEvent("UPDATE_BINDINGS");
    
    FOM_HookTooltip(GameTooltip);
    FOM_HookTooltip(ItemRefTooltip);
    
    Frame_GFW_FeedOMatic:SetScript("OnUpdate", FOM_OnUpdate);

    self:UnregisterEvent("VARIABLES_LOADED");
    self:UnregisterEvent("SPELLS_CHANGED");

    FOM_Initialized = true;
    
    -- Initial loyalty update
    FOM_UpdateLoyaltySimple();
        
end

function FOM_OnEvent(self, event, arg1, arg2)
	--print(event)

	if ( event == "VARIABLES_LOADED" or event == "SPELLS_CHANGED") then
				
		if (not FOM_Initialized) then FOM_Initialize(self); end
		FOM_PickFoodQueued = true;
		
	elseif ( event == "UPDATE_BINDINGS" ) then

		FOM_UpdateBindings();
		return;
		
	elseif ( event == "PLAYER_ENTERING_WORLD" ) then

		self:RegisterEvent("BAG_UPDATE");
		if (InCombatLockdown()) then
			FOM_PickFoodQueued = true;
		else
			FOM_PickFoodForButton();
		end
		return;
	elseif (event == "UPDATE_BONUS_ACTIONBAR") then
        -- Force update when mounting/dismounting
        FOM_PickFoodQueued = true;
        if not InCombatLockdown() then
            FOM_PickFoodForButton();
        end
        return;
	elseif ( event == "PLAYER_LEAVING_WORLD" ) then

		self:UnregisterEvent("BAG_UPDATE");
		
	elseif (event == "BAG_UPDATE" ) then
		
		if (arg1 < 0 or arg1 > 4) then return; end	-- don't bother looking in keyring, bank, etc for food
		if (FOM_IsSpecialBag(arg1)) then return; end	-- don't look in bags that can't hold food, either
		
		FOM_PickFoodQueued = true;
	
	elseif ((event == "UNIT_NAME_UPDATE" and arg1 == "pet") or event == "PET_BAR_UPDATE" or event == "PLAYER_REGEN_ENABLED") then
	
		FOM_PickFoodQueued = true;
	
	elseif (event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_UPDATE") then
		FOM_ScanTradeSkill();
		return;

	elseif (event == "CHAT_MSG_PET_INFO" or event == "CHAT_MSG_SPELL_TRADESKILLS") then
		if (not FOM_FEEDPET_LOG_FIRSTPERSON) then
			FOM_FEEDPET_LOG_FIRSTPERSON = GFWUtils.FormatToPattern(FEEDPET_LOG_FIRSTPERSON);
		end
		local _, _, foodEaten = string.find(arg1, FOM_FEEDPET_LOG_FIRSTPERSON);
		if (foodEaten) then
			local foodName = foodEaten;
			if (FOM_NextFoodLink and FOM_NameFromLink(FOM_NextFoodLink) == foodEaten) then
				foodName = FOM_NextFoodLink;
			end
			local pet = UnitName("pet");
			if (pet) then
				if ( FOM_Config.AlertType == 2) then
					GFWUtils.Print(string.format(FOM_FEEDING_EAT, pet, foodName));
				elseif ( FOM_Config.AlertType == 1) then
					SendChatMessage(string.format(FOM_FEEDING_FEED, pet, foodName).. FOM_RandomEmote(foodName), "EMOTE");
				end
			end
		end
	elseif (event == "UNIT_HAPPINESS") then
		FOM_UpdateLoyaltySimple();
		FOM_PickFoodQueued = true;
	elseif (event == "SPELL_UPDATE_COOLDOWN") then
		local start, duration, enable = GetSpellCooldown(FOM_FEED_PET_SPELL_ID);
		CooldownFrame_Set(FOM_FeedButtonCooldown, start, duration, enable);
	elseif (event == "SPELL_UPDATE_USABLE") then
		local isUsable, notEnoughtMana = IsUsableSpell(FOM_FEED_PET_SPELL_ID);
		if (not isUsable) then
			FOM_FeedButtonIcon:SetVertexColor(0.4, 0.4, 0.4);
		elseif (FOM_NoFoodError) then
			FOM_FeedButtonIcon:SetVertexColor(0.5, 0.5, 0.1);
		else
			FOM_FeedButtonIcon:SetVertexColor(1, 1, 1);
		end		
	end
	
	if (FOM_PickFoodQueued and not InCombatLockdown()) then
		FOM_PickFoodForButton();
	end

	if (FOM_FoodListBorder and FOM_FoodListBorder:IsVisible() and FOM_FoodsPanel and FOM_FoodsPanel.refresh and type(FOM_FoodsPanel.refresh) == "function") then
		-- Use pcall to catch any errors
		local success, err = pcall(FOM_FoodListUI_UpdateList);
		if not success then
			GFWUtils.DebugLog("Error updating food list: " .. tostring(err));
		end
		success, err = pcall(FOM_FoodsPanel.refresh);
		if not success then
			GFWUtils.DebugLog("Error in foods panel refresh: " .. tostring(err));
		end
	end
	
end

function FOM_ScanTradeSkill()
	if (GetTradeSkillLine() and GetTradeSkillLine() == FOM_CookingSpellName()) then
		-- Update Cooking reagents list so we can avoid consuming food we could skillup from.
		if (FOM_CookingDifficulty == nil) then
			FOM_CookingDifficulty = { };
		end
		if (FOM_CookingDifficulty and TradeSkillFrame and TradeSkillFrame:IsVisible() and not FOM_TradeSkillLock.Locked) then
			-- This prevents further update events from being handled if we're already processing one.
			-- This is done to prevent the game from freezing under certain conditions.
			FOM_TradeSkillLock.Locked = true;

			GFWUtils.DebugLog("scanning Cooking list");
			for i=1, GetNumTradeSkills() do
				local itemName, type, _, _ = GetTradeSkillInfo(i);
				if (type ~= "header") then
					local itemLink = GetTradeSkillItemLink(i);
					local itemID;
					if (itemLink) then
						_, _, itemID = string.find(itemLink, "item:(%d+)");
						if (itemID) then
							itemID = tonumber(itemID);
							FOM_CookingDifficulty[itemID] = FOM_DifficultyToNum(type);
							local recipeLink = GetTradeSkillRecipeLink(i);
							if (recipeLink) then
								local _, _, spellID = string.find(recipeLink, "enchant:(%d+)");
								if (spellID) then
									FOM_CookingRecipes[itemID] = tonumber(spellID);
								end
							end
						end
					end
				end
			end
		end
	end
end

function FOM_UpdateBindings()
	if (not InCombatLockdown()) then
		ClearOverrideBindings(FOM_FeedButton);
		local key = GetBindingKey("FOM_FEED");
		if (key) then
			SetOverrideBindingClick(FOM_FeedButton, nil, key, "FOM_FeedButton");
		end
	end
end

-- Update our list of quest objectives so we can avoid consuming food we want to accumulate for a quest.
function FOM_ScanQuests()
	for questNum = 1, GetNumQuestLogEntries() do
		local _, _, _, _, isHeader, isCollapsed, isComplete  = GetQuestLogTitle(questNum);
		if (not isHeader) then
			for objectiveNum = 1, GetNumQuestLeaderBoards(questNum) do
				local text, type, finished = GetQuestLogLeaderBoard(objectiveNum, questNum);
				if (text and strlen(text) > 0) then
					local _, _, objectiveName, numCurrent, numRequired = string.find(text, "(.*): (%d+)/(%d+)");
					if (objectiveName) then
						local _, link = GetItemInfo(objectiveName);
						-- not guaranteed to get us a link if we don't have the item,
						-- but we shouldn't be here unless we have the item anyway.
						local itemID = FOM_IDFromLink(link);
						if (itemID and FOM_IsKnownFood(itemID)) then
							if (FOM_QuestFood == nil) then
								FOM_QuestFood = { };
							end
							if (FOM_QuestFood[itemID] == nil) then
								FOM_QuestFood[itemID] = tonumber(numRequired);
							else             
								FOM_QuestFood[itemID] = max(FOM_QuestFood[itemID], tonumber(numRequired));
							end
						end
					end
				end
			end
		end
	end
end

function FOM_DifficultyToNum(level)
	if (level == "optimal" or level == "orange") then
		return 4;
	elseif (level == "medium" or level == "yellow") then
		return 3;
	elseif (level == "easy" or level == "green") then
		return 2;
	elseif (level == "trivial" or level == "gray" or level == "grey") then
		return 1;
	else -- bad input
		return nil;
	end
end

function FOM_OnUpdate(self, elapsed)
    -- If it's been more than a second since our last tradeskill update,
    -- we can allow the event to process again.
    FOM_TradeSkillLock.EventTimer = FOM_TradeSkillLock.EventTimer + elapsed;
    if (FOM_TradeSkillLock.Locked) then
        FOM_TradeSkillLock.EventCooldown = FOM_TradeSkillLock.EventCooldown + elapsed;
        if (FOM_TradeSkillLock.EventCooldown > FOM_TradeSkillLock.EventCooldownTime) then
            FOM_TradeSkillLock.EventCooldown = 0;
            FOM_TradeSkillLock.Locked = false;
        end
    end
    
    -- Check mount state periodically (every 0.5 seconds)
    FOM_TradeSkillLock.EventTimer = FOM_TradeSkillLock.EventTimer + elapsed;
    if (FOM_TradeSkillLock.EventTimer > 0.5) then
        FOM_TradeSkillLock.EventTimer = 0;
        
        -- Check if mount state changed
        local currentMounted = IsMounted();
        if (FOM_LastMountState == nil) then
            FOM_LastMountState = currentMounted;
        elseif (FOM_LastMountState ~= currentMounted) then
            FOM_LastMountState = currentMounted;
            FOM_PickFoodQueued = true;
        end
    end
end

function FOM_ChatCommandHandler(msg)

	if ( msg == "" ) then
		GFW_FeedOMatic:ShowConfig();
		return;
	end
		
	-- Print Help
	if ( msg == "help" ) then
		local version = GetAddOnMetadata(addonName, "Version");
		GFWUtils.Print("Fizzwidget Feed-O-Matic "..version..":");
		GFWUtils.Print("/feedomatic /fom <command>");
		GFWUtils.Print("- "..GFWUtils.Hilite("help").." - Print this helplist.");
		GFWUtils.Print("- "..GFWUtils.Hilite("reset").." - Reset to default settings.");
		GFWUtils.Print("- "..GFWUtils.Hilite("notooltip").." - Disable/enable feed button tooltip.");
		return;
	end

	if ( msg == "version" ) then
		local version = GetAddOnMetadata(addonName, "Version");
		GFWUtils.Print("Fizzwidget Feed-O-Matic "..version..":");
		return;
	end

	if ( msg == "debug" ) then
		FOM_Debug = not FOM_Debug;
		GFWUtils.Print((not FOM_Debug and "Not " or "").."Showing food list in feed button tooltip.");
	end

	if ( msg == "notooltip" ) then
		FOM_Config.NoFeedButtonTooltip = not FOM_Config.NoFeedButtonTooltip;
		GFWUtils.Print((FOM_Config.NoFeedButtonTooltip and "Not " or "").."Showing feed button tooltip.");
	end
	
	-- Reset Variables
	if ( msg == "reset" ) then
		GFW_FeedOMatic.db:ResetProfile();
		FOM_CookingDifficulty = nil;
		FOM_QuestFood = nil;
		GFWUtils.Print("Feed-O-Matic configuration reset.");
		return;
	end
	
	-- if we got down to here, we got bad input
	FOM_ChatCommandHandler("help");
end

-- Check Feed Effect
function FOM_HasFeedEffect()

	local i = 1;
	local _, _, buff = UnitBuff("pet", i);
	while buff do
		if ( string.find(buff, "Ability_Hunter_BeastTraining") ) then
			return true;
		end
		i = i + 1;
		_, _, buff = UnitBuff("pet", i);
	end
	return false;

end

function FOM_PickFoodForButton()
    if (not FOM_GetFeedPetSpellName()) then
        return;
    end
    
    -- Check if pet is actually present before doing anything
    if not (UnitExists("pet") and HasPetUI()) then
        FOM_FeedButton:Hide();
        FOM_FeedButtonLoyalty:Hide();
        -- Clear any PreClick script when hiding
        FOM_FeedButton:SetScript("PreClick", nil);
        return;
    end
    
    local pet = UnitName("pet");
    if (not pet) then 
        FOM_PickFoodQueued = true;
        return;
    end
    
    local dietList = {GetPetFoodTypes()};
    if ( dietList == nil or #dietList == 0) then
        FOM_PickFoodQueued = true;
        FOM_FeedButton:Hide();
        return;
    elseif (not FOM_Config.NoButton) then
        FOM_FeedButton:Show();
        -- Ensure button is visible and positioned correctly
        FOM_FeedButton:SetFrameLevel(10); -- Keep it above most UI elements
    end
	
	-- Update loyalty display
    FOM_UpdateLoyaltySimple();
	
	local foodBag, foodSlot, foodIcon;
	foodBag, foodSlot, FOM_NextFoodLink, foodIcon = FOM_NewFindFood();
	
	FOM_SetupButton(foodBag, foodSlot);
	
	if ( foodBag == nil) then
		local fallbackBag, fallbackSlot;
		fallbackBag, fallbackSlot, FOM_NextFoodLink, foodIcon = FOM_NewFindFood(1);
		
		if (fallbackBag) then
			FOM_NoFoodError = string.format(FOM_ERROR_NO_FOOD_NO_FALLBACK, pet);
			FOM_SetupButton(fallbackBag, fallbackSlot, "alt");
			FOM_FeedButtonIcon:SetTexture(foodIcon);
			FOM_FeedButtonCount:SetText(GetItemCount(FOM_NextFoodLink))
		else
			-- No Food Could be Found
			FOM_NoFoodError = string.format(FOM_ERROR_NO_FOOD, pet);
			FOM_NextFoodLink = nil;
			FOM_FeedButtonIcon:SetTexture(FOM_FeedPetSpellIcon);
			FOM_FeedButtonCount:SetText("")
			
		end
		
		FOM_FeedButtonIcon:SetVertexColor(0.5, 0.5, 1);
	else
		FOM_NoFoodError = nil;
		FOM_FeedButtonIcon:SetVertexColor(1, 1, 1);
		FOM_FeedButtonIcon:SetTexture(foodIcon);
		FOM_FeedButtonCount:SetText(GetItemCount(FOM_NextFoodLink))
		
	end
	
	-- debug
	if (false and FOM_NextFoodLink) then
		if (FOM_NoFoodError) then
			GFWUtils.PrintOnce("Next food (fallback):"..FOM_NextFoodLink, 1);
		else
			GFWUtils.PrintOnce("Next food:"..FOM_NextFoodLink, 1);
		end
	end
end

function FOM_SetupButton(bag, slot, modifier)
    if (not FOM_GetFeedPetSpellName()) then
        return;
    end
    
    -- Clear attributes first
    FOM_FeedButton:SetAttribute("type1", nil);
    FOM_FeedButton:SetAttribute("spell1", nil);
    FOM_FeedButton:SetAttribute("target-bag", nil);
    FOM_FeedButton:SetAttribute("target-slot", nil);
    
    -- SAFETY CHECK: If pet isn't actually present, don't set up anything
    if not (UnitExists("pet") and HasPetUI()) then
        FOM_FeedButton:SetScript("PreClick", nil);
        return;
    end
    
    -- Check if pet is actually present and visible
    local happiness = GetPetHappiness();
    if (happiness == 3) then
        -- Pet is happy, show message and disable button
        FOM_FeedButtonIcon:SetVertexColor(0.5, 0.5, 0.5); -- Grey out icon
        FOM_FeedButtonCooldown:Hide(); -- Hide cooldown spiral
        FOM_PickFoodQueued = nil;
        
        -- Optional: Show message when button would be clicked
        FOM_FeedButton:SetScript("PreClick", function(self, button, down)
            if (button == "LeftButton" and not down) then
                GFWUtils.Note(FOM_PET_ALREADY_HAPPY);
            end
        end);
        
        return; -- Exit early, don't set up feeding
    else
        -- Pet needs feeding, clear any PreClick message script
        FOM_FeedButton:SetScript("PreClick", nil);
    end
    
    -- If we get here, pet needs feeding OR is not out - set up normal attributes
    FOM_FeedButtonIcon:SetVertexColor(1, 1, 1); -- Normal color
    
    if (bag and slot) then
        -- For left-click: Feed Pet with target item
        FOM_FeedButton:SetAttribute("type1", "spell");
        FOM_FeedButton:SetAttribute("spell1", FOM_FeedPetSpellName);
        FOM_FeedButton:SetAttribute("target-bag", bag);
        FOM_FeedButton:SetAttribute("target-slot", slot);
    else
        -- No food available
        DEFAULT_CHAT_FRAME:AddMessage("Feed-O-Matic: No food found");
    end
    
    FOM_PickFoodQueued = nil;
end

function FOM_UpdateLoyaltySimple()
    if not FOM_FeedButtonLoyalty then return end
    
    -- Track previous happiness state
    if not FOM_LastHappiness then
        FOM_LastHappiness = GetPetHappiness() or 0
    end
    
    -- Only show loyalty if pet is actually out
    if UnitExists("pet") and HasPetUI() then
        local happiness = GetPetHappiness();
        
        -- Check if happiness changed AND we want to show notifications
        if happiness ~= FOM_LastHappiness and FOM_Config.ShowLoyaltyNotifications then
            -- Show center screen notification using GFWUtils.Note
            if happiness == 1 then
                GFWUtils.Note("|cFFFF0000Pet is now: UNHAPPY|r");
            elseif happiness == 2 then
                GFWUtils.Note("|cFFFFFF00Pet is now: CONTENT|r");
            elseif happiness == 3 then
                GFWUtils.Note("|cFF00FF00Pet is now: HAPPY|r");
            end
            
            -- Update last happiness
            FOM_LastHappiness = happiness
        elseif happiness ~= FOM_LastHappiness then
            -- Still update last happiness even if not showing notification
            FOM_LastHappiness = happiness
        end
        
        if happiness == 1 then
            FOM_FeedButtonLoyalty:SetText("Unhappy");
            FOM_FeedButtonLoyalty:SetTextColor(1, 0, 0);
            FOM_FeedButtonLoyalty:Show();
        elseif happiness == 2 then
            FOM_FeedButtonLoyalty:SetText("Content");
            FOM_FeedButtonLoyalty:SetTextColor(1, 1, 0);
            FOM_FeedButtonLoyalty:Show();
        elseif happiness == 3 then
            FOM_FeedButtonLoyalty:SetText("Happy");
            FOM_FeedButtonLoyalty:SetTextColor(0, 1, 0);
            FOM_FeedButtonLoyalty:Show();
        else
            FOM_FeedButtonLoyalty:Hide();
        end
    else
        FOM_FeedButtonLoyalty:Hide();
        -- Reset happiness tracking when pet is dismissed
        FOM_LastHappiness = nil
    end
end

function FOM_RandomEmote(foodLink)
	
	local localeEmotes = FOM_Emotes[GetLocale()];
	if (localeEmotes) then
		local randomEmotes = {};
		if (UnitSex("pet") == 2) then
			randomEmotes = GFWTable.Merge(randomEmotes, localeEmotes["male"]);
		elseif (UnitSex("pet") == 3) then
			randomEmotes = GFWTable.Merge(randomEmotes, localeEmotes["female"]);
		end
		
		local itemID = FOM_IDFromLink(foodLink);
		if (itemID) then
			randomEmotes = GFWTable.Merge(randomEmotes, localeEmotes[itemID]);

			local diet = FOM_DietForFood(itemID);
			randomEmotes = GFWTable.Merge(randomEmotes, localeEmotes[diet]);
		end
			
		randomEmotes = GFWTable.Merge(randomEmotes, localeEmotes[UnitCreatureFamily("pet")]);
		randomEmotes = GFWTable.Merge(randomEmotes, localeEmotes["any"]);
	
		return randomEmotes[math.random(table.getn(randomEmotes))];
	else
		return "";
	end
end

function FOM_FlatFoodList(fallback)
	local foodList = {};
	local petLevel = UnitLevel("pet");
	
	for bagNum = 0, 4 do
		if (not FOM_IsSpecialBag(bagNum)) then
		-- skip bags that can't contain food
			for itemNum = 1, GetContainerNumSlots(bagNum) do
				local itemLink = GetContainerItemLink(bagNum, itemNum);
				local itemID = FOM_IDFromLink(itemLink);
				if (itemID) then
					local itemIcon, itemCount = GetContainerItemInfo(bagNum, itemNum);
					local _, _, _, level = GetItemInfo(itemID);
					if (not level) then
						-- how can we not have cached info for an item in your bags?
						-- make sure it's cached for future runs
						FOMTooltip:SetHyperlink("item:"..itemID);
					elseif (petLevel - level <= FOM_DELTA_EATS) then
						local diet = FOM_IsInDiet(itemID);
						if ( diet ) then
							local avoid = FOM_ShouldAvoidFood(itemID, itemCount, diet);
							if (fallback or not avoid) then
								local categoryIndex = FOM_Foods[diet][itemID];
								table.insert(foodList, {bag=bagNum, slot=itemNum, link=itemLink, count=itemCount, delta=(petLevel - level), priority=categoryIndex, icon=itemIcon});
							end
						end
					end
				end
			end
		end
	end
	return foodList;
end

function FOM_NewFindFood(fallback)
	SortedFoodList = FOM_FlatFoodList(fallback);

	-- if there are any conjured foods, drop everything else from the list
	local tempFoodsOnly = {};
	for _, foodInfo in pairs(SortedFoodList) do
		if (foodInfo.temp) then
			table.insert(tempFoodsOnly, foodInfo);
		end
	end
	if (table.getn(tempFoodsOnly) > 0) then
		SortedFoodList = tempFoodsOnly;
	end
	
	-- Updated sorting functions that handle ties
	local function sortCount(a, b)
		if a.count == b.count then
			-- If counts are equal, sort by delta (quality)
			if a.delta == b.delta then
				-- If deltas are equal, sort by priority
				return a.priority < b.priority;
			end
			return a.delta < b.delta;  -- Lower delta (better) first
		end
		return a.count < b.count;
	end
	
	local function sortQualityDescending(a, b)
		if a.delta == b.delta then
			-- If deltas are equal, sort by count
			if a.count == b.count then
				-- If counts are equal, sort by priority
				return a.priority < b.priority;
			end
			return a.count < b.count;  -- Smaller stacks first
		end
		return a.delta < b.delta;  -- Lower delta (better food) first
	end
	
	local function sortQualityAscending(a, b)
		if a.delta == b.delta then
			-- If deltas are equal, sort by count
			if a.count == b.count then
				-- If counts are equal, sort by priority
				return a.priority < b.priority;
			end
			return a.count < b.count;  -- Smaller stacks first
		end
		return a.delta > b.delta;  -- Higher delta (worse food) first
	end
	
	local function sortPriority(a, b)
		if a.priority == b.priority then
			-- If priorities are equal, sort by delta
			if a.delta == b.delta then
				-- If deltas are equal, sort by count
				return a.count < b.count;
			end
			if (not FOM_Config.UseLowLevelFirst) then
				return a.delta < b.delta;  -- Better food first
			else
				return a.delta > b.delta;  -- Worse food first
			end
		end
		return a.priority < b.priority;
	end
	
	-- Apply sorting
	table.sort(SortedFoodList, sortCount); -- small stacks first
	if (not FOM_Config.UseLowLevelFirst) then
		table.sort(SortedFoodList, sortQualityDescending); -- higher quality first
	else
		table.sort(SortedFoodList, sortQualityAscending); -- lower quality first
	end
	table.sort(SortedFoodList, sortPriority); -- category priorities (conjured ahead of normal ahead of bonus etc)
	
	if (GFWUtils.Debug) then
		if (fallback) then
			GFWUtils.DebugLog("Food list (with fallback):")
		else
			GFWUtils.DebugLog("Food list:")
		end
		for num, foodInfo in pairs(SortedFoodList) do
			GFWUtils.DebugLog(string.format("%d: %dx%s, delta %d", num, foodInfo.count, foodInfo.link, foodInfo.delta));
		end
	end
	for _, foodInfo in pairs(SortedFoodList) do
		return foodInfo.bag, foodInfo.slot, foodInfo.link, foodInfo.icon;
	end
	
	return nil;
end

function FOM_ShouldAvoidFood(itemID, quantity, diet)
	if (FOM_Config.excludedFoods[itemID]) then
		return true;
	end
	local foodName = GetItemInfo(itemID);
	if (foodName == nil) then
		GFWUtils.DebugLog("Can't get info for item ID "..itemID..", assuming it's OK to eat.");
		return false;
	end
	if (FOM_Config.AvoidQuestFood) then
		if (FOM_IsQuestFood(itemID, quantity)) then
			GFWUtils.DebugLog("Skipping "..quantity.."x "..foodName.."; is needed for quest.");
			return true;
		end
	end
	for category in pairs(FOM_Config.excludedCategories) do
		local foodCategory = FOM_Foods[diet][itemID];
		if (category == foodCategory ) then
			GFWUtils.DebugLog("Skipping "..quantity.."x "..foodName.."; is in category "..category..".");
			return true;
		end
	end
	--GFWUtils.DebugLog("Not skipping "..quantity.."x "..foodName.."; doesn't have other uses.");
	return false;
end

function FOM_IsQuestFood(itemID, quantity)
	FOM_ScanQuests();
	if (FOM_QuestFood and FOM_QuestFood[itemID]) then
		return GetItemCount(itemID) <= FOM_QuestFood[itemID];
	end
end

function FOM_IsInDiet(foodItemID, dietList)

	-- pass no dietList to query against current pet's diets
	if ( dietList == nil ) then
		dietList = {GetPetFoodTypes()};
	end
	-- no current pet means try again later
	if ( dietList == nil or #dietList == 0) then
		FOM_PickFoodQueued = true;
		return nil;
	end
	if (type(dietList) ~= "table") then
		dietList = {dietList};
	end
	
	for _, diet in pairs(dietList) do
		local table = FOM_Foods[diet];
		if (table and table[foodItemID] ~= nil) then
			return diet;
		end
	end
	
	return nil;

end
FOM_DietForFood = FOM_IsInDiet

function FOM_IsKnownFood(itemID)
	return FOM_IsInDiet(itemID, {FOM_DIET_MEAT, FOM_DIET_FISH, FOM_DIET_BREAD, FOM_DIET_CHEESE, FOM_DIET_FRUIT, FOM_DIET_FUNGUS});
end

function FOM_CookingSpellName()
	return (GetSpellInfo(FOM_COOKING_SPELL_ID));
end

function FOM_IsSpecialBag(bagNum)
	-- this used to be for quivers, but they're obsolete (and gone?) now
	-- other special bags can't contain food, though, so we may as well skip 'em
	if (bagNum == 0) then return false; end
	local _, bagType = GetContainerNumFreeSlots(bagNum);
	return bagType ~= 0; 	
end

function FOM_IDFromLink(itemLink)
	if (itemLink == nil) then return nil; end
	local _, _, itemID  = string.find(itemLink, "item:(%d+)");
	if (tonumber(itemID)) then
		return tonumber(itemID);
	else
		return nil;
	end
end

function FOM_NameFromLink(itemLink)
	if (itemLink == nil) then return nil; end
	local _, _, name = string.find(itemLink, "%[(.-)%]"); 
	if (name) then
		return name;
	end
	return itemLink;
end

------------------------------------------------------
-- foods list options pansl
------------------------------------------------------

local FOM_LIST_HEIGHT = 24;
local FOM_MAX_LIST_DISPLAYed = 10;
local MAX_COOKING_RESULTS = 6;

function FOM_BuildFoodsUI(panel)
	
	FOM_FoodsPanel = panel;
		
	local borderFrame = CreateFrame("Frame", "FOM_FoodListBorder", panel, "OptionsBoxTemplate");
	borderFrame:SetHeight(273);
	borderFrame:SetPoint("BOTTOMLEFT", panel, "BOTTOMLEFT", 15, 15);
	borderFrame:SetPoint("RIGHT", panel, -15, 0);
	borderFrame:Show();
	
	local headerBgLeft = panel:CreateTexture("FOM_FoodList_HeaderBGLeft", "ARTWORK");
	headerBgLeft:SetTexture("Interface\\TokenFrame\\UI-TokenFrame-CategoryButton");
	headerBgLeft:SetDesaturated(1);
	headerBgLeft:SetTexCoord(0, 1, 0, 0.28125);
	headerBgLeft:SetHeight(24);
	headerBgLeft:SetPoint("TOPLEFT",borderFrame,"TOPLEFT",5,-5);
	headerBgLeft:SetPoint("RIGHT",borderFrame,-66,0);
	headerBgLeft:Show();

	local headerBgRight = panel:CreateTexture("FOM_FoodList_HeaderBGRight", "ARTWORK");
	headerBgRight:SetTexture("Interface\\TokenFrame\\UI-TokenFrame-CategoryButton");
	headerBgRight:SetDesaturated(1);
	headerBgRight:SetTexCoord(0, 0.14453125, 0.296875, 0.578125);
	headerBgRight:SetWidth(61);
	headerBgRight:SetHeight(24);
	headerBgRight:SetPoint("TOPRIGHT",borderFrame,"TOPRIGHT",-5,-5);
	
	local s = panel:CreateFontString("FOM_FoodList_NameHeader", "OVERLAY", "GameFontNormalSmall");
	s:SetPoint("TOPLEFT", borderFrame, "TOPLEFT", 53, -12);
	s:SetText(FOM_OPTIONS_FOODS_NAME);
	
	-- DISABLED until I replace PT TradeskillResultMats
	-- s = panel:CreateFontString("FOM_FoodList_CookingHeader", "OVERLAY", "GameFontNormalSmall");
	-- s:SetPoint("TOPRIGHT", borderFrame, "TOPRIGHT", -26, -12);
	-- s:SetText(FOM_OPTIONS_FOODS_COOKING);
	
	local listItem = CreateFrame("Button", "FOM_FoodList1", panel, "FOM_FoodListItemTemplate");
	listItem:SetPoint("TOPLEFT", borderFrame, "TOPLEFT", 5, -29);
	listItem:SetPoint("TOPRIGHT", borderFrame, "TOPRIGHT", -24, -29);
	for i = 2, FOM_MAX_LIST_DISPLAYed do
		listItem = CreateFrame("Button", "FOM_FoodList" .. i, panel, "FOM_FoodListItemTemplate");
		listItem:SetPoint("TOPLEFT", "FOM_FoodList" .. (i - 1), "BOTTOMLEFT", 0, 0);
		listItem:SetPoint("TOPRIGHT", "FOM_FoodList" .. (i - 1), "BOTTOMRIGHT", 0, 0);
	end
	
	local scrollFrame = CreateFrame("ScrollFrame", "FOM_FoodListScrollFrame", panel, "FauxScrollFrameTemplate");
	scrollFrame:SetHeight(240);
	scrollFrame:SetPoint("TOPLEFT", borderFrame, "TOPLEFT", 5, -29);
	scrollFrame:SetPoint("RIGHT", borderFrame, -27, 0);
	scrollFrame:SetFrameLevel(scrollFrame:GetFrameLevel() + 5);
	scrollFrame:SetScript("OnVerticalScroll", function(self, offset) 
		FauxScrollFrame_OnVerticalScroll(self, offset, FOM_LIST_HEIGHT, FOM_FoodListUIUpdate);
	end);
		
end

function FOM_FoodListShowTooltip(button)
	if (button.recipe) then
		local recipe = FOM_CookingRecipes[button.item];
		if (recipe) then
			GameTooltip:SetHyperlink("enchant:"..recipe);
		else
			GameTooltip:SetHyperlink("item:"..button.item);
		end
		local difficulty = FOM_CookingDifficulty[button.item] or 5;
		local c = FOM_DifficultyColors[difficulty];
		GameTooltip:AddDoubleLine(FOM_DIFFICULTY_HEADER, getglobal("FOM_DIFFICULTY_"..difficulty), c.r,c.g,c.b, c.r,c.g,c.b);
		GameTooltip:Show();
	elseif (button.item) then
		GameTooltip:SetHyperlink("item:"..button.item);
		GameTooltip:Show();
	end	
end

function FOM_FoodListButton_OnLoad(self)
	local name = self:GetName();
	self.check = getglobal(name.."Check");
	self.icon = getglobal(name.."Icon");
	self.name = getglobal(name.."Name");
	self.categoryLeft = getglobal(name.."CategoryLeft");
	self.categoryRight = getglobal(name.."CategoryRight");
	self.cookingIcons = {};
	self.cookingItems = {};
	for i = 1, MAX_COOKING_RESULTS do
		self.cookingIcons[i] = getglobal(name.."CreatedIcon"..i);
		self.cookingItems[i] = getglobal(name.."CreatedItem"..i);
	end
end

function FOM_FoodListButton_OnClick(self)
	if (self.header and not self.item) then
		if (FOM_Config.excludedCategories[self.header]) then
			FOM_Config.excludedCategories[self.header] = nil;
		else
			FOM_Config.excludedCategories[self.header] = 1;
		end
	elseif (self.item and not FOM_Config.excludedCategories[self.header]) then
		if (FOM_Config.excludedFoods[self.item]) then
			FOM_Config.excludedFoods[self.item] = nil;
		else
			FOM_Config.excludedFoods[self.item] = 1;
		end
	end
	FOM_FoodListUIUpdate();
	if (InCombatLockdown()) then
		FOM_PickFoodQueued = true;
	else
		FOM_PickFoodForButton();
	end
end

function FOM_FoodListUI_UpdateList()
	FOM_FoodsUIList = {};
	for header = 1, #FOM_CategoryNames do
		local list = {};
		local uniqueList = {};
		-- build list of foods from matching criteria
		local petLevel = UnitLevel("player");	-- pet level is always == player level now
		local itemNamesCache = {};
		for diet, table in pairs(FOM_Foods) do
			for itemID, foodType in pairs(table) do
				local name, _, _, iLvl = GetItemInfo(itemID);
				local skip = false;
				if (name and header == foodType) then
					itemNamesCache[itemID] = name;
					local delta = petLevel - iLvl;
					if (FOM_Config.ShowOnlyInventory) then
						if (GetItemCount(itemID) == 0) then
							skip = true;
						end
					end
					-- TODO: invert diet check for efficiency now that we're inside a diet loop
					local dietChecked = false;
					if (not skip and FOM_Config.ShowOnlyPetFoods) then
						if (UnitExists("pet")) then
							if (not FOM_IsInDiet(itemID)) then
								skip = true;
							end
							dietChecked = true;
						end
						if (not skip and delta >= FOM_DELTA_EATS) then
							skip = true;
						end
					end
				
					if (not skip) then
						if (not uniqueList[itemID]) then
							tinsert(list, itemID);
						end
						if (delta >= FOM_DELTA_EATS) then
							uniqueList[itemID] = 3;
						elseif (delta >= FOM_DELTA_LIKES and delta < FOM_DELTA_EATS) then
							uniqueList[itemID] = 2;
						elseif (delta >= FOM_DELTA_LOVES and delta < FOM_DELTA_LIKES) then
							uniqueList[itemID] = 1;
						elseif (delta < FOM_DELTA_LOVES) then
							uniqueList[itemID] = 0;
						end
					end
				end
			end
		end

		-- sort list for display
		local function sortHigherQualityFirst(a,b)
			if (uniqueList[a] == uniqueList[b]) then
				return itemNamesCache[a] < itemNamesCache[b];
			else
				return uniqueList[a] < uniqueList[b];
			end
		end
		local function sortLowerQualityFirst(a,b)
			if (uniqueList[a] == uniqueList[b]) then
				return itemNamesCache[a] < itemNamesCache[b];
			else
				return uniqueList[a] > uniqueList[b];
			end
		end
		if (not FOM_Config.UseLowLevelFirst) then
			table.sort(list, sortHigherQualityFirst);
		else
			table.sort(list, sortLowerQualityFirst);
		end
		tinsert(FOM_FoodsUIList, header);
		for _, itemID in pairs(list) do
			tinsert(FOM_FoodsUIList, {id=itemID,header=header});
		end
	end
	FOM_List = FOM_FoodsUIList
	FOM_FoodListUIUpdate();
end

function FOM_FoodListUIUpdate()

	local numListItems = #FOM_FoodsUIList;
	local listOffset = FauxScrollFrame_GetOffset(FOM_FoodListScrollFrame);
	if (listOffset > numListItems - FOM_MAX_LIST_DISPLAYed) then
		listOffset = math.max(0, numListItems - FOM_MAX_LIST_DISPLAYed);
		FauxScrollFrame_SetOffset(FOM_FoodListScrollFrame, listOffset);
	end
	
	FauxScrollFrame_Update(FOM_FoodListScrollFrame, numListItems, FOM_MAX_LIST_DISPLAYed, FOM_LIST_HEIGHT);
	
	local petLevel = UnitLevel("player"); -- pet level is always == player level now
	if (UnitExists("pet")) then
		petLevel = UnitLevel("pet");
	end
	for i=1, FOM_MAX_LIST_DISPLAYed, 1 do
		local listIndex = i + listOffset;
		local listItem = FOM_FoodsUIList[listIndex];
		local listButton = getglobal("FOM_FoodList"..i);
		
		if ( listIndex <= numListItems ) then	
			-- Set button widths if scrollbar is shown or hidden
			if ( FOM_FoodListScrollFrame:IsShown() ) then
				listButton:SetWidth(350);
			else
				listButton:SetWidth(368);
			end
							
			listButton:SetID(listIndex);
			listButton:Show();
			
			if ( type(listItem) == "number" ) then
				-- it's a header
				listButton.header = listItem;
				listButton.item = nil;

				listButton.categoryRight:Show();
				listButton.categoryLeft:Show();
				listButton.icon:SetTexture("");
				listButton.name:SetText("");
				listButton:SetText(FOM_CategoryNames[listItem]);
				
				for iconIndex = 1, MAX_COOKING_RESULTS do
					listButton.cookingIcons[iconIndex]:SetTexture("");
					listButton.cookingItems[iconIndex]:Hide();
				end
				
				if (FOM_Config.excludedCategories[listItem]) then
					listButton.check:Hide();
				else
					listButton.check:Show();
				end
				listButton:SetAlpha(1);
				
			else
				listButton.header = listItem.header;
				listButton.item = listItem.id;
		
				listButton.categoryLeft:Hide();
				listButton.categoryRight:Hide();

				local name, _, _, iLvl, _, _, _, _, _, texture = GetItemInfo(listItem.id);
				listButton:SetText("");
				listButton.name:SetText(name);
				local color;
				local delta = petLevel - iLvl;
				if (delta > FOM_DELTA_EATS) then
					color = QuestDifficultyColors["trivial"];
				elseif (delta > FOM_DELTA_LIKES and delta <= FOM_DELTA_EATS) then
					color = QuestDifficultyColors["standard"];
				elseif (delta > FOM_DELTA_LOVES and delta <= FOM_DELTA_LIKES) then
					color = QuestDifficultyColors["difficult"];
				elseif (delta <= FOM_DELTA_LOVES) then
					color = QuestDifficultyColors["verydifficult"];
				end
				listButton.name:SetTextColor(color.r, color.g, color.b);
				listButton.icon:SetTexture(texture);

				-- show cooking results
				for iconIndex = 1, MAX_COOKING_RESULTS do
					listButton.cookingIcons[iconIndex]:SetTexture("");
					listButton.cookingItems[iconIndex]:Hide();
				end
				-- DISABLED until I have a replacement for PT TradeskillResultMats
				-- local cookingResultString = PT:ItemInSet(listItem.id, "TradeskillResultMats.Reverse.Cooking");
				-- if (cookingResultString) then
				-- 	local resultIndex = 1;
				-- 	local cookingResults = {strsplit(";", cookingResultString)};
				-- 	for _, resultString in pairs(cookingResults) do
				-- 		local _, _, itemID = string.find(resultString, "^(%d+)");
				-- 		if (itemID) then
				-- 			if (resultIndex > MAX_COOKING_RESULTS) then
				-- 				--print(GetItemInfo(listItem.id), resultIndex)
				-- 				break;
				-- 			end
				--
				-- 			itemID = tonumber(itemID);
				-- 			icon = GetItemIcon(itemID);
				-- 			listButton.cookingIcons[resultIndex]:SetTexture(icon);
				-- 			listButton.cookingItems[resultIndex]:Show();
				-- 			listButton.cookingItems[resultIndex].item = itemID;
				-- 			listButton.cookingItems[resultIndex].recipe = true;
				--
				-- 			local difficulty = FOM_CookingDifficulty[itemID];
				-- 			if (difficulty) then
				-- 				listButton.cookingIcons[resultIndex]:SetVertexColor(1, 1, 1);
				-- 			else
				-- 				listButton.cookingIcons[resultIndex]:SetVertexColor(0.25, 0.25, 0.25);
				-- 			end
				-- 			resultIndex = resultIndex + 1;
				-- 		end
				-- 	end
				-- end
				--
							
				if (FOM_Config.excludedFoods[listItem.id] or FOM_Config.excludedCategories[listItem.header]) then
					listButton.check:Hide();
				else
					listButton.check:Show();
				end
				
				if (FOM_Config.excludedCategories[listItem.header]) then
					listButton:SetAlpha(0.5);
				else
					listButton:SetAlpha(1);
				end
			end
			
		else
			listButton:Hide();
		end
	end
	
end

------------------------------------------------------
-- Ace3 options panel stuff
------------------------------------------------------

local AceConfig = LibStub("AceConfig-3.0")
local AceConfigDialog = LibStub("AceConfigDialog-3.0")
local AceDB = LibStub("AceDB-3.0")

-- AceAddon Initialization
GFW_FeedOMatic = LibStub("AceAddon-3.0"):NewAddon(addonName)
GFW_FeedOMatic.date = gsub("$Date: 2012-12-27 22:17:15 -0800 (Thu, 27 Dec 2012) $", "^.-(%d%d%d%d%-%d%d%-%d%d).-$", "%1")

function GFW_FeedOMatic:OnProfileChanged(event, database, newProfileKey)
	-- this is called every time our profile changes (after the change)
	FOM_Config = database.profile

	if (FOM_FoodListBorder and FOM_FoodListBorder:IsVisible()) then
		FOM_FoodListUI_UpdateList();
	end
	if (InCombatLockdown()) then
		FOM_PickFoodQueued = true;
	else
		FOM_PickFoodForButton();
	end
end

local function getProfileOption(info)
	return FOM_Config[info.arg]
end

local function setProfileOption(info, value)
	FOM_Config[info.arg] = value

	if (FOM_FoodListBorder and FOM_FoodListBorder:IsVisible() and FOM_FoodsPanel and FOM_FoodsPanel.refresh) then
		FOM_FoodListUI_UpdateList();
	end
	if (InCombatLockdown()) then
		FOM_PickFoodQueued = true;
	else
		FOM_PickFoodForButton();
	end
	
	if (info.arg == "NoButton") then
		if (FOM_Config.NoButton) then
			FOM_FeedButton:Hide();
		else
			FOM_FeedButton:Show();
		end
	end
	
end

local titleText = GetAddOnMetadata(addonName, "Title");
local version = GetAddOnMetadata(addonName, "Version");
titleText = titleText .. " " .. version;

function FOM_ResetButtonPosition()
    FOM_Config.ButtonPosition = nil
    FOM_FeedButton:ClearAllPoints()
    
    -- Find PetFrame safely
    local petFrame = PetFrame
    if petFrame and petFrame:IsVisible() then
        FOM_FeedButton:SetPoint("LEFT", petFrame, "RIGHT", -7, -4)
    else
        -- Fallback to UIParent center if PetFrame doesn't exist
        FOM_FeedButton:SetPoint("CENTER", UIParent, "CENTER", 0, 0)
    end
    
    FOM_SaveButtonPosition()
end

function FOM_SaveButtonPosition()
    local point, relativeTo, relativePoint, x, y = FOM_FeedButton:GetPoint()
    
    local relativeToName = nil
    if relativeTo then
        relativeToName = relativeTo:GetName()
    end
    
    FOM_Config.ButtonPosition = {
        point = point,
        relativeTo = relativeToName,  -- Use the name or nil
        relativePoint = relativePoint,
        x = x,
        y = y
    }
end

function FOM_ShowButtonMenu()
    -- Create or get a dropdown menu frame
    local menuFrame
    if UIDROPDOWNMENU_OPEN_MENU then
        menuFrame = UIDROPDOWNMENU_OPEN_MENU
    else
        menuFrame = CreateFrame("Frame", "FOM_ButtonMenuFrame", UIParent, "UIDropDownMenuTemplate")
    end
    
    local menu = {
        {
            text = "Feed Pet",
            isTitle = true,
            notCheckable = true,
        },
        {
            text = "Reset Position",
            func = FOM_ResetButtonPosition,
            notCheckable = true,
        },
        {
            text = "Lock/Unlock", 
            checked = FOM_Config.ButtonLocked,
            func = function() 
                FOM_Config.ButtonLocked = not FOM_Config.ButtonLocked
                if FOM_FeedButton then
                    if FOM_Config.ButtonLocked then
                        FOM_FeedButton:RegisterForDrag()
                    else
                        FOM_FeedButton:RegisterForDrag("LeftButton")
                    end
                end
            end,
            isNotRadio = true,
        },
        {
            text = "Show Tooltip",
            checked = not FOM_Config.NoFeedButtonTooltip,
            func = function()
                FOM_Config.NoFeedButtonTooltip = not FOM_Config.NoFeedButtonTooltip
            end,
            isNotRadio = true,
        },
        {
            text = "Use Low Level Food First",
            checked = FOM_Config.UseLowLevelFirst,
            func = function()
                FOM_Config.UseLowLevelFirst = not FOM_Config.UseLowLevelFirst
                if not InCombatLockdown() then
                    FOM_PickFoodForButton()
                end
            end,
            isNotRadio = true,
        },
        {
            text = "Show Loyalty Notifications",
            checked = FOM_Config.ShowLoyaltyNotifications,
            func = function()
                FOM_Config.ShowLoyaltyNotifications = not FOM_Config.ShowLoyaltyNotifications
            end,
            isNotRadio = true,
        },
        {
            text = " ",
            disabled = true,
            notCheckable = true,
        },
        {
            text = "Open Options",
            func = function()
                if InterfaceOptionsFrame:IsVisible() then
                    InterfaceOptionsFrame:Hide()
                else
                    GFW_FeedOMatic:ShowConfig()
                end
            end,
            notCheckable = true,
        },
        {
            text = "Close",
            func = function() end,
            notCheckable = true,
        },
    }
    
   EasyMenu(menu, menuFrame, "cursor", 0, 0, "MENU")
end

local options = {
    type = 'group',
    get = getProfileOption,
    set = setProfileOption,
    name = titleText,
    args = {
        general = {
            type = 'group',
            order = -1,
            name = FOM_OPTIONS_GENERAL,
            args = {
                tips = {
                    type = "description",
                    name = FOM_OPTIONS_SUBTEXT,
                    order = 1,
                },
                tooltip = {
                    type = 'toggle',
                    order = 2,
                    width = "double",
                    name = FOM_OPTIONS_TOOLTIP,
                    desc = FOM_OPTIONS_TOOLTIP_TIP,
                    arg = "Tooltip",
                },
                useLowLevelFirst = {
                    type = 'toggle',
                    order = 3,
                    width = "double",
                    name = FOM_OPTIONS_LOW_LVL_1ST,
                    desc = FOM_OPTIONS_LOW_LVL_1ST_TIP,
                    arg = "UseLowLevelFirst",
                },
                avoidQuestFood = {
                    type = 'toggle',
                    order = 4,
                    width = "double",
                    name = FOM_OPTIONS_AVOID_QUEST,
                    desc = FOM_OPTIONS_AVOID_QUEST_TIP,
                    arg = "AvoidQuestFood",
                },
                alertType = {
                    type = 'select',
                    order = 5,
                    name = FOM_OPTIONS_FEED_NOTIFY,
                    values = {
                        [1] = FOM_OPTIONS_NOTIFY_EMOTE,
                        [2] = FOM_OPTIONS_NOTIFY_TEXT,
                        [3] = FOM_OPTIONS_NOTIFY_NONE,
                    },
                    arg = "AlertType",
                },
                showLoyaltyNotifications = {
                    type = 'toggle',
                    order = 6,
                    width = "double",
                    name = "Show Loyalty Notifications",
                    desc = "Show center-screen notifications when pet happiness changes",
                    arg = "ShowLoyaltyNotifications",
                },
                noButton = {
                    type = 'toggle',
                    order = 7,
                    width = "double",
                    name = FOM_OPTIONS_NO_BUTTON,
                    desc = FOM_OPTIONS_NO_BUTTON_TIP,
                    arg = "NoButton",
                },
                buttonLocked = {
                    type = 'toggle',
                    order = 8,
                    width = "double",
                    name = "Lock Button Position",
                    desc = "Lock the button in place to prevent accidental movement",
                    arg = "ButtonLocked",
                    set = function(info, value)
                        FOM_Config[info.arg] = value
                        if FOM_FeedButton then
                            if value then
                                FOM_FeedButton:RegisterForDrag()
                            else
                                FOM_FeedButton:RegisterForDrag("LeftButton")
                            end
                        end
                    end,
                },
                resetButton = {
                    type = 'execute',
                    order = 9,
                    name = "Reset Button Position",
                    desc = "Reset the button to its default position",
                    func = function()
                        FOM_ResetButtonPosition()
                    end,
                },
            },
        },
        foods = {
            type = 'group',
            order = 0,
            name = FOM_OPTIONS_FOODS_TITLE,
            args = {
                tips = {
                    type = "description",
                    name = FOM_OPTIONS_FOODS_TEXT,
                    order = 1,
                },
                showOnlyPetFoods = {
                    type = 'toggle',
                    order = 2,
                    width = "double",
                    name = FOM_OPTIONS_FOODS_ONLY_PET,
                    desc = function()
                        if (UnitExists("pet")) then
                            return format(FOM_OPTIONS_FOODS_ONLY_PET_TIP, UnitLevel("pet"), UnitCreatureFamily("pet"));
                        else
                            return format(FOM_OPTIONS_FOODS_ONLY_LVL_TIP, UnitLevel("player"));
                        end
                    end,
                    arg = "ShowOnlyPetFoods",
                },
                showOnlyInventory = {
                    type = 'toggle',
                    order = 3,
                    width = "double",
                    name = FOM_OPTIONS_FOODS_ONLY_INV,
                    desc = FOM_OPTIONS_FOODS_ONLY_INV_TIP,
                    arg = "ShowOnlyInventory",
                },
            },
        },
    },
}
local profileDefault = {
    Tooltip                 = true,
    UseLowLevelFirst        = true,
    AvoidQuestFood          = true,
    AlertType               = 1,
    ButtonLocked            = false,
    ShowLoyaltyNotifications = true,
    
    ShowOnlyPetFoods        = false,
    ShowOnlyInventory       = false,
    
    excludedCategories = {
        ["Consumable.Food.Edible.Bonus"] = 1;
    },
    excludedFoods = {},
    ButtonPosition = nil, -- Will be saved when user moves button
}
local defaults = {}
defaults.profile = profileDefault

function GFW_FeedOMatic:SetupOptions()
    -- Inject profile options
    options.args.profile = LibStub("AceDBOptions-3.0"):GetOptionsTable(self.db)
    options.args.profile.order = -2
    
    -- Register options table
    AceConfig:RegisterOptionsTable(addonName, options)
    
    local titleText = GetAddOnMetadata(addonName, "Title");
    titleText = string.gsub(titleText, "Fizzwidget", "GFW");     -- shorter so it fits in the list width

    -- Setup Blizzard option frames
    self.optionsFrames = {}
    -- The ordering here matters, it determines the order in the Blizzard Interface Options
    self.optionsFrames.general = AceConfigDialog:AddToBlizOptions(addonName, titleText, nil, "general")
    self.optionsFrames.foods = AceConfigDialog:AddToBlizOptions(addonName, FOM_OPTIONS_FOODS_TITLE, titleText, "foods")
    self.optionsFrames.profile = AceConfigDialog:AddToBlizOptions(addonName, FOM_OPTIONS_PROFILE, titleText, "profile")
    
    -- Build food list UI in the foods tab
    FOM_BuildFoodsUI(self.optionsFrames.foods);
    
    -- Safely wrap the refresh function for foods tab
	if self.optionsFrames.foods then
		local aceRefresh = self.optionsFrames.foods.refresh;
		self.optionsFrames.foods.refresh = function(...)
			if aceRefresh then
				local success, err = pcall(aceRefresh, ...);
				if not success then
					-- Log error but don't crash
					GFWUtils.DebugLog("Error in aceRefresh: " .. tostring(err));
				end
			end
			-- Only update food list if the frame exists
			if FOM_FoodListBorder and FOM_FoodListBorder:IsVisible() then
				FOM_FoodListUI_UpdateList();
			end
		end;
	end
end

function GFW_FeedOMatic:OnInitialize()

	local _, realClass = UnitClass("player");
	if (realClass ~= "HUNTER") then
		return;
	end

	-- Create DB
	self.db = AceDB:New("GFW_FeedOMatic_DB", defaults, "Default")
	self.db.RegisterCallback(self, "OnProfileChanged", "OnProfileChanged")
	self.db.RegisterCallback(self, "OnProfileCopied", "OnProfileChanged")
	self.db.RegisterCallback(self, "OnProfileReset", "OnProfileChanged")
	
	FOM_Config = self.db.profile
	self:SetupOptions()
end

function GFW_FeedOMatic:ShowConfig()
	InterfaceOptionsFrame_OpenToCategory(self.optionsFrames.general)
end