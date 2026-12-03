-- Path of Building
--
-- Module: ImportLoadouts
-- Core pipeline for importing loadouts from a PoB XML build into an open build:
--
-- ImportLoadouts.SanitizePrefix(prefix) -> string
--   Removes '{' and '}' characters from a user-supplied prefix so it can never
--   inject link tags or create duplicate {...} groups.
--
-- ImportLoadouts.Prepare(build, xmlText) -> prepared | nil, errMsg
--   Parses, validates and resolves loadouts from a PoB XML build without
--   mutating `build`. Non-XML input (including JSON build codes), missing
--   PathOfBuilding root, unknown tree versions, malformed XML nodes, or builds
--   with zero resolved loadouts return nil, errMsg.
--
--   prepared = {
--     loadouts = {
--       {
--         name = string,         -- resolved loadout name from ResolveLoadouts
--         displayName = string,  -- dropdown name (linked: "name {linkId}")
--         specId = number,       -- 1-based spec index in source XML
--         itemSetId = number,    -- source item set id
--         skillSetId = number,   -- source skill set id
--         configSetId = number,  -- source config set id
--         linkId = string?,      -- source link id if linked, nil if plain
--         treeVersion = string,  -- spec treeVersion (defaultTreeVersion if omitted)
--         fallback = { item = bool, skill = bool, config = bool },
--       }, ...
--     },
--     treeOnlySpecs = {
--       { specId = number, title = string, treeVersion = string }, ...
--     },
--     retitleInfo = {
--       willRetitle = boolean,
--       categories = { item = bool, skill = bool, config = bool },
--       affectedLoadouts = { string, ... }, -- target loadout displayNames that will be retitled
--     },
--     _source = { ... }, -- internal normalized XML tables consumed by Import
--   }
--
-- ImportLoadouts.LinkifyExisting(build, categories, deferUndo) -> retitled
--   Protects existing loadouts in `build` before appending sets to any category
--   where the target currently has a single set (single-set fallback). Converts
--   dependent loadouts (and any plain loadouts sharing a newly-tagged set) to
--   explicit link tags using fresh fixed-width ids ("t001", "t002", ...) or
--   reusing existing link ids without ever adding a second {...} group.
--
--   categories = { item = bool, skill = bool, config = bool } (default all true)
--   retitled = {
--     { category = "tree"|"item"|"skill"|"config", id = number, oldTitle = string, newTitle = string }, ...
--   }
--
-- ImportLoadouts.Import(build, prepared, selectedIndices, prefix) -> summary | nil, errMsg
--   Imports the selected loadouts (all if selectedIndices is nil) from a
--   prepared table, with optional title prefix (default "", sanitized). Stages
--   items and PassiveSpec construction before mutating the build, preserves the
--   currently active loadout and all unrelated build/tab state.
--
--   summary = {
--     imported = { string, ... },        -- final dropdown displayNames of imported loadouts
--     skippedTreeOnly = {                -- source specs that formed no loadout
--       { specId = number, title = string, treeVersion = string }, ...
--     },
--     retitled = {                       -- existing target sets retitled by LinkifyExisting
--       { category = string, id = number, oldTitle = string, newTitle = string }, ...
--     },
--   }

local pairs = pairs
local ipairs = ipairs
local next = next
local type = type
local tonumber = tonumber
local tostring = tostring
local pcall = pcall
local t_insert = table.insert
local t_sort = table.sort
local t_concat = table.concat
local m_floor = math.floor
local s_format = string.format
local s_rep = string.rep

local ResolveLoadouts = LoadModule("Modules/ResolveLoadouts")

local ImportLoadouts = { }

local function isInteger(n)
	return type(n) == "number" and n == m_floor(n)
end

-- Removes '{' and '}' so user-provided prefixes cannot inject link tags or produce
-- multiple {...} groups.
function ImportLoadouts.SanitizePrefix(prefix)
	if type(prefix) ~= "string" then
		return ""
	end
	return (prefix:gsub("[{}]", ""))
end

local function stripLinkTag(title)
	title = title or "Default"
	if not title:match("%{[%w,]+%}") then
		return title
	end
	local setName = title:gsub("%{[%w,]+%}", "", 1):gsub("^%s*", ""):gsub("%s*$", "")
	if setName == "" then
		return "Default"
	end
	return setName
end

local function stripAllLinkTags(title)
	title = title or "Default"
	local stripped = title:gsub("%{[%w,]+%}", ""):gsub("[{}]", ""):gsub("^%s*", ""):gsub("%s*$", "")
	if stripped == "" then
		return "Default"
	end
	return stripped
end

local function appendLinkTag(title, linkId)
	title = title or "Default"
	local existing = title:match("%{([%w,]+)%}")
	if existing then
		for token in existing:gmatch("[^,]+") do
			if token == linkId then
				return title
			end
		end
		local newGroup = "{" .. existing .. "," .. linkId .. "}"
		return (title:gsub("%{[%w,]+%}", function() return newGroup end, 1))
	end
	return title .. " {" .. linkId .. "}"
end

local function collectBuildLinkIds(build)
	local used = { }
	local function scanTitle(title)
		if not title then
			return
		end
		local group = title:match("%{([%w,]+)%}")
		if group then
			for token in group:gmatch("[^,]+") do
				used[token] = true
			end
		end
	end
	for _, spec in ipairs(build.treeTab.specList) do
		scanTitle(spec.title)
	end
	for _, itemSet in pairs(build.itemsTab.itemSets) do
		scanTitle(itemSet.title)
	end
	for _, skillSet in pairs(build.skillsTab.skillSets) do
		scanTitle(skillSet.title)
	end
	for _, configSet in pairs(build.configTab.configSets) do
		scanTitle(configSet.title)
	end
	return used
end

-- Generates unbounded, alphanumeric ([%w]) link ids using fixed-width tiers:
-- tier 0: <p>001..<p>999; tier w >= 1: <p> + ('x' * w) + 001..999.
-- Because <p> ('i' or 't') only appears at position 1 and tiers differ at the first
-- digit vs 'x', no generated id is ever a substring of another generated id.
local function makeLinkIdAllocator(prefixChar, usedLinkIds)
	local tier = 0
	local num = 0
	return function()
		while true do
			num = num + 1
			if num > 999 then
				num = 1
				tier = tier + 1
			end
			local candidate = prefixChar .. s_rep("x", tier) .. s_format("%03d", num)
			if not usedLinkIds[candidate] then
				-- Avoid generating an id that is a substring of an existing link id
				-- (SyncLoadouts active-loadout matching uses plain substring find)
				local conflict = false
				for existing in pairs(usedLinkIds) do
					if existing:find(candidate, 1, true) then
						conflict = true
						break
					end
				end
				if not conflict then
					usedLinkIds[candidate] = true
					return candidate
				end
			end
		end
	end
end

-- Computes which existing target sets must be tagged with explicit link ids so that
-- adding new sets to `categories` does not break any previously visible target loadout.
-- Pure / read-only: does not mutate the build. Returns nil if no retitling is needed.
local function planLinkifyExistingLoadouts(build, categories)
	categories = categories or { item = true, skill = true, config = true }
	local resolved = ResolveLoadouts(
		build.treeTab.specList,
		build.itemsTab.itemSets, build.itemsTab.itemSetOrderList,
		build.skillsTab.skillSets, build.skillsTab.skillSetOrderList,
		build.configTab.configSets, build.configTab.configSetOrderList,
		latestTreeVersion, treeVersions, defaultTreeVersion
	)

	local checkItem = categories.item and resolved.oneItem
	local checkSkill = categories.skill and resolved.oneSkill
	local checkConfig = categories.config and resolved.oneConfig
	if not checkItem and not checkSkill and not checkConfig then
		return nil
	end

	local affected = { }
	local affectedCategories = { item = false, skill = false, config = false }
	for idx, loadout in ipairs(resolved.loadouts) do
		local depItem = checkItem and loadout.fallback.item
		local depSkill = checkSkill and loadout.fallback.skill
		local depConfig = checkConfig and loadout.fallback.config
		if depItem or depSkill or depConfig then
			affected[idx] = true
			if depItem then affectedCategories.item = true end
			if depSkill then affectedCategories.skill = true end
			if depConfig then affectedCategories.config = true end
		end
	end
	if not next(affected) then
		return nil
	end

	-- Fixed-point cascade: any untagged (plain) loadout that shares a set now receiving a link tag
	-- loses plain-title matching for that set once one* becomes false, so convert it too.
	local taggedSets = { tree = { }, item = { }, skill = { }, config = { } }
	local changed = true
	while changed do
		changed = false
		for idx in pairs(affected) do
			local loadout = resolved.loadouts[idx]
			if loadout.linkId then
				if checkItem and loadout.fallback.item then taggedSets.item[loadout.itemSetId] = true end
				if checkSkill and loadout.fallback.skill then taggedSets.skill[loadout.skillSetId] = true end
				if checkConfig and loadout.fallback.config then taggedSets.config[loadout.configSetId] = true end
			else
				taggedSets.tree[loadout.specId] = true
				taggedSets.item[loadout.itemSetId] = true
				taggedSets.skill[loadout.skillSetId] = true
				taggedSets.config[loadout.configSetId] = true
			end
		end
		for idx, loadout in ipairs(resolved.loadouts) do
			if not affected[idx] and not loadout.linkId then
				if taggedSets.tree[loadout.specId]
					or taggedSets.item[loadout.itemSetId]
					or taggedSets.skill[loadout.skillSetId]
					or taggedSets.config[loadout.configSetId] then
					affected[idx] = true
					changed = true
				end
			end
		end
	end

	local usedLinkIds = collectBuildLinkIds(build)
	local allocTargetLinkId = makeLinkIdAllocator("t", usedLinkIds)
	local pendingTags = { tree = { }, item = { }, skill = { }, config = { } }
	local function queueTag(cat, id, linkId)
		if not pendingTags[cat][id] then
			pendingTags[cat][id] = { }
		end
		t_insert(pendingTags[cat][id], linkId)
	end

	local affectedLoadouts = { }
	for idx, loadout in ipairs(resolved.loadouts) do
		if affected[idx] then
			t_insert(affectedLoadouts, loadout.displayName)
			if loadout.linkId then
				if checkItem and loadout.fallback.item then queueTag("item", loadout.itemSetId, loadout.linkId) end
				if checkSkill and loadout.fallback.skill then queueTag("skill", loadout.skillSetId, loadout.linkId) end
				if checkConfig and loadout.fallback.config then queueTag("config", loadout.configSetId, loadout.linkId) end
			else
				local linkId = allocTargetLinkId()
				queueTag("tree", loadout.specId, linkId)
				queueTag("item", loadout.itemSetId, linkId)
				queueTag("skill", loadout.skillSetId, linkId)
				queueTag("config", loadout.configSetId, linkId)
			end
		end
	end

	return {
		categories = affectedCategories,
		affectedLoadouts = affectedLoadouts,
		pendingTags = pendingTags,
	}
end

local function applyLinkifyPlan(build, plan, deferUndo)
	if not plan then
		return { }
	end

	local retitled = { }
	local modified = { tree = false, item = false, skill = false, config = false }

	local function collectKeys(t)
		local keys = { }
		for k in pairs(t) do
			t_insert(keys, k)
		end
		return keys
	end

	local function applyCategory(cat, ids, getSet)
		t_sort(ids)
		for _, id in ipairs(ids) do
			local set = getSet(id)
			if set then
				local oldTitle = set.title or "Default"
				local newTitle = oldTitle
				for _, linkId in ipairs(plan.pendingTags[cat][id]) do
					newTitle = appendLinkTag(newTitle, linkId)
				end
				if newTitle ~= oldTitle then
					set.title = newTitle
					modified[cat] = true
					t_insert(retitled, {
						category = cat,
						id = id,
						oldTitle = oldTitle,
						newTitle = newTitle,
					})
				end
			end
		end
	end

	applyCategory("tree", collectKeys(plan.pendingTags.tree), function(id) return build.treeTab.specList[id] end)
	applyCategory("item", collectKeys(plan.pendingTags.item), function(id) return build.itemsTab.itemSets[id] end)
	applyCategory("skill", collectKeys(plan.pendingTags.skill), function(id) return build.skillsTab.skillSets[id] end)
	applyCategory("config", collectKeys(plan.pendingTags.config), function(id) return build.configTab.configSets[id] end)

	if #retitled > 0 then
		if modified.tree then
			build.treeTab.modFlag = true
		end
		if modified.item then
			build.itemsTab.modFlag = true
			if not deferUndo then
				build.itemsTab:AddUndoState()
			end
		end
		if modified.skill then
			build.skillsTab.modFlag = true
			if not deferUndo then
				build.skillsTab:AddUndoState()
			end
		end
		if modified.config then
			build.configTab.modFlag = true
			if not deferUndo then
				build.configTab:AddUndoState()
			end
		end
		build.modFlag = true
		if not deferUndo then
			build:SyncLoadouts()
		end
	end

	return retitled
end

function ImportLoadouts.LinkifyExisting(build, categories, deferUndo)
	local plan = planLinkifyExistingLoadouts(build, categories)
	return applyLinkifyPlan(build, plan, deferUndo)
end

-- XML validation helpers for Prepare
local function validateSpecNode(node)
	local attrib = node.attrib or { }
	local tv = attrib.treeVersion
	if tv and not treeVersions[tv] then
		return "Unknown passive tree version '" .. tostring(tv) .. "'"
	end
	local resolvedTv = tv or defaultTreeVersion
	if attrib.nodes then
		local classId = tonumber(attrib.classId)
		if not isInteger(classId) then
			return "Invalid spec: missing or non-numeric 'classId' attribute"
		end
		local ascendClassId = tonumber(attrib.ascendClassId)
		if not isInteger(ascendClassId) then
			return "Invalid spec: missing or non-numeric 'ascendClassId' attribute"
		end
		if attrib.secondaryAscendClassId ~= nil and attrib.secondaryAscendClassId ~= "nil" then
			local secondaryId = tonumber(attrib.secondaryAscendClassId)
			if not isInteger(secondaryId) then
				return "Invalid spec: non-numeric 'secondaryAscendClassId' attribute"
			end
		end
		-- Check class/ascendancy against loaded tree data if already in memory;
		-- otherwise apply basic bounds check (full tree check runs in TreeTab:PrepareSpec).
		local loadedTree = main and main.tree and main.tree[resolvedTv]
		if loadedTree and loadedTree.classes then
			local classData = loadedTree.classes[classId]
			if not classData then
				return "Invalid spec: unknown 'classId' " .. tostring(classId) .. " for tree version '" .. tostring(resolvedTv) .. "'"
			end
			if classData.classes and not classData.classes[ascendClassId] then
				return "Invalid spec: unknown 'ascendClassId' " .. tostring(ascendClassId) .. " for class " .. tostring(classId)
			end
		elseif classId < 0 or classId > 6 then
			return "Invalid spec: out-of-range 'classId' " .. tostring(classId)
		end
	end
	for _, child in ipairs(node) do
		if type(child) == "table" then
			if child.elem == "URL" then
				if type(child[1]) ~= "string" or not child[1]:match("%S") then
					return "Invalid spec: 'URL' element missing content"
				end
			elseif child.elem == "Sockets" then
				for _, socket in ipairs(child) do
					if type(socket) == "table" and socket.elem == "Socket" then
						if not socket.attrib or not tonumber(socket.attrib.nodeId) then
							return "Invalid spec: 'Socket' element missing numeric 'nodeId' attribute"
						end
						if not tonumber(socket.attrib.itemId) then
							return "Invalid spec: 'Socket' element missing numeric 'itemId' attribute"
						end
					end
				end
			elseif child.elem == "Overrides" then
				for _, override in ipairs(child) do
					if type(override) ~= "table" or not override.attrib then
						return "Invalid spec: malformed child in 'Overrides'"
					end
					if not tonumber(override.attrib.nodeId) then
						return "Invalid spec: 'Override' element missing numeric 'nodeId' attribute"
					end
					if type(override.attrib.dn) ~= "string" then
						return "Invalid spec: 'Override' element missing 'dn' attribute"
					end
				end
			end
		end
	end
	return nil
end

local function validateItemNode(node)
	if not node.attrib or not tonumber(node.attrib.id) then
		return "Invalid item: 'Item' element missing numeric 'id' attribute"
	end
	local hasRawText = false
	for _, child in ipairs(node) do
		if type(child) == "string" then
			if child:match("%S") then
				hasRawText = true
			end
		elseif type(child) == "table" and child.elem == "ModRange" then
			if not child.attrib then
				return "Invalid item: 'ModRange' element missing attributes"
			end
		end
	end
	if not hasRawText then
		return "Invalid item: 'Item' element missing raw item text"
	end
	return nil
end

local function validateSlotNode(node)
	if not node.attrib or type(node.attrib.name) ~= "string" then
		return "Invalid item set: 'Slot' element missing 'name' attribute"
	end
	if node.attrib.itemId ~= nil and not tonumber(node.attrib.itemId) then
		return "Invalid item set: 'Slot' element has non-numeric 'itemId' attribute"
	end
	return nil
end

local function validateItemSetChildren(children)
	for _, child in ipairs(children) do
		if type(child) == "table" then
			if child.elem == "Slot" then
				local err = validateSlotNode(child)
				if err then
					return err
				end
			elseif child.elem == "SocketIdURL" then
				if not child.attrib or not tonumber(child.attrib.nodeId) then
					return "Invalid item set: 'SocketIdURL' element missing numeric 'nodeId' attribute"
				end
			end
		end
	end
	return nil
end

local function validateSkillNode(node)
	if not node.attrib then
		return "Invalid skill set: 'Skill' element missing attributes"
	end
	for _, child in ipairs(node) do
		if type(child) ~= "table" or not child.attrib then
			return "Invalid skill set: malformed gem child in 'Skill'"
		end
		if child.attrib.skillMinionItemSet ~= nil and not tonumber(child.attrib.skillMinionItemSet) then
			return "Invalid skill set: 'Gem' element has non-numeric 'skillMinionItemSet' attribute"
		end
		if child.attrib.skillMinionItemSetCalcs ~= nil and not tonumber(child.attrib.skillMinionItemSetCalcs) then
			return "Invalid skill set: 'Gem' element has non-numeric 'skillMinionItemSetCalcs' attribute"
		end
	end
	return nil
end

local function validateConfigChildren(children)
	for _, child in ipairs(children) do
		if type(child) == "table" then
			if child.elem == "Input" then
				if not child.attrib or not child.attrib.name then
					return "Invalid config: 'Input' element missing 'name' attribute"
				end
				if child.attrib.number ~= nil then
					if not tonumber(child.attrib.number) then
						return "Invalid config: 'Input' element has non-numeric 'number' attribute"
					end
				elseif child.attrib.string == nil and child.attrib.boolean == nil then
					return "Invalid config: 'Input' element missing number, string or boolean attribute"
				end
			elseif child.elem == "Placeholder" then
				if not child.attrib or not child.attrib.name then
					return "Invalid config: 'Placeholder' element missing 'name' attribute"
				end
				if child.attrib.number ~= nil then
					if not tonumber(child.attrib.number) then
						return "Invalid config: 'Placeholder' element has non-numeric 'number' attribute"
					end
				elseif child.attrib.string == nil then
					return "Invalid config: 'Placeholder' element missing number or string attribute"
				end
			elseif child.elem == "CustomModifierBlock" then
				if not child.attrib then
					return "Invalid config: 'CustomModifierBlock' element missing attributes"
				end
			end
		end
	end
	return nil
end

function ImportLoadouts.Prepare(build, xmlText)
	local dbXML, errMsg = build:ParseXML(xmlText, "import")
	if not dbXML then
		return nil, errMsg
	end

	local treeSection, legacySpec, itemsSection, skillsSection, configSection
	for _, node in ipairs(dbXML[1]) do
		if type(node) == "table" then
			if node.elem == "Tree" then
				treeSection = node
			elseif node.elem == "Spec" then
				legacySpec = node
			elseif node.elem == "Items" then
				itemsSection = node
			elseif node.elem == "Skills" then
				skillsSection = node
			elseif node.elem == "Config" then
				configSection = node
			end
		end
	end

	-- 1. Specs (validate tree versions and required attributes before touching anything)
	local specs = { }
	local specNodes = { }
	local function addSpecNode(node)
		local specErr = validateSpecNode(node)
		if specErr then
			return specErr
		end
		local tv = node.attrib and node.attrib.treeVersion
		t_insert(specs, {
			title = (node.attrib and node.attrib.title) or "Default",
			treeVersion = tv or defaultTreeVersion,
		})
		t_insert(specNodes, node)
		return nil
	end

	if treeSection then
		for _, node in ipairs(treeSection) do
			if type(node) == "table" and node.elem == "Spec" then
				local specErr = addSpecNode(node)
				if specErr then
					return nil, specErr
				end
			end
		end
	elseif legacySpec then
		local specErr = addSpecNode(legacySpec)
		if specErr then
			return nil, specErr
		end
	end

	if #specs == 0 then
		return nil, "No loadouts found in this build"
	end

	-- 2. Items & ItemSets (normalize omitted section, empty <Items>, or legacy bare <Slot>)
	local itemNodes = { }
	local invalidItems = { }
	local itemOrder = { }
	local itemSets = { }
	local itemSetOrder = { }
	local itemSetNodes = { }
	local legacySlots = { }
	if itemsSection then
		local nextFallbackId = 1
		for _, node in ipairs(itemsSection) do
			if type(node) == "table" then
				if node.elem == "Item" then
					-- Like ItemsTab:Load, ignore unusable items; only reject them if a loadout references them
					local itemErr = validateItemNode(node)
					local id = node.attrib and tonumber(node.attrib.id)
					if itemErr then
						if id then
							invalidItems[id] = itemErr
							itemNodes[id] = nil
						end
					elseif id then
						invalidItems[id] = nil
						if not itemNodes[id] then
							t_insert(itemOrder, id)
						end
						itemNodes[id] = node
					end
				elseif node.elem == "Slot" then
					local slotErr = validateSlotNode(node)
					if slotErr then
						return nil, slotErr
					end
					t_insert(legacySlots, node)
				elseif node.elem == "ItemSet" then
					local setErr = validateItemSetChildren(node)
					if setErr then
						return nil, setErr
					end
					local id = tonumber(node.attrib and node.attrib.id)
					if not id then
						while itemSets[nextFallbackId] do
							nextFallbackId = nextFallbackId + 1
						end
						id = nextFallbackId
					end
					itemSets[id] = { title = (node.attrib and node.attrib.title) or "Default" }
					itemSetNodes[id] = node
					t_insert(itemSetOrder, id)
				end
			end
		end
	end
	if #itemSetOrder == 0 then
		local defaultNode = {
			elem = "ItemSet",
			attrib = {
				id = "1",
				title = "Default",
				useSecondWeaponSet = itemsSection and itemsSection.attrib and itemsSection.attrib.useSecondWeaponSet or nil,
			},
		}
		for _, slotNode in ipairs(legacySlots) do
			t_insert(defaultNode, slotNode)
		end
		itemSets[1] = { title = "Default" }
		itemSetNodes[1] = defaultNode
		t_insert(itemSetOrder, 1)
	end

	-- 3. Skills & SkillSets (normalize omitted section, empty <Skills>, or legacy bare <Skill>)
	local skillSets = { }
	local skillSetOrder = { }
	local skillSetNodes = { }
	local legacySkills = { }
	if skillsSection then
		local nextFallbackId = 1
		for _, node in ipairs(skillsSection) do
			if type(node) == "table" then
				if node.elem == "Skill" then
					local skillErr = validateSkillNode(node)
					if skillErr then
						return nil, skillErr
					end
					t_insert(legacySkills, node)
				elseif node.elem == "SkillSet" then
					for _, subNode in ipairs(node) do
						if type(subNode) == "table" and subNode.elem == "Skill" then
							local skillErr = validateSkillNode(subNode)
							if skillErr then
								return nil, skillErr
							end
						end
					end
					local id = tonumber(node.attrib and node.attrib.id)
					if not id then
						while skillSets[nextFallbackId] do
							nextFallbackId = nextFallbackId + 1
						end
						id = nextFallbackId
					end
					skillSets[id] = { title = (node.attrib and node.attrib.title) or "Default" }
					skillSetNodes[id] = node
					t_insert(skillSetOrder, id)
				end
			end
		end
	end
	if #skillSetOrder == 0 then
		local defaultNode = {
			elem = "SkillSet",
			attrib = { id = "1", title = "Default" },
		}
		for _, skillNode in ipairs(legacySkills) do
			t_insert(defaultNode, skillNode)
		end
		skillSets[1] = { title = "Default" }
		skillSetNodes[1] = defaultNode
		t_insert(skillSetOrder, 1)
	end

	-- 4. Config & ConfigSets (normalize omitted section, empty <Config>, or legacy bare children)
	local configSets = { }
	local configSetOrder = { }
	local configSetNodes = { }
	local legacyConfigChildren = { }
	if configSection then
		local nextFallbackId = 1
		for _, node in ipairs(configSection) do
			if type(node) == "table" then
				if node.elem == "ConfigSet" then
					local cfgErr = validateConfigChildren(node)
					if cfgErr then
						return nil, cfgErr
					end
					local id = tonumber(node.attrib and node.attrib.id)
					if not id then
						while configSets[nextFallbackId] do
							nextFallbackId = nextFallbackId + 1
						end
						id = nextFallbackId
					end
					configSets[id] = { title = (node.attrib and node.attrib.title) or "Default" }
					configSetNodes[id] = node
					t_insert(configSetOrder, id)
				else
					t_insert(legacyConfigChildren, node)
				end
			end
		end
	end
	if #configSetOrder == 0 then
		local cfgErr = validateConfigChildren(legacyConfigChildren)
		if cfgErr then
			return nil, cfgErr
		end
		local defaultNode = {
			elem = "ConfigSet",
			attrib = { id = "1", title = "Default" },
		}
		for _, child in ipairs(legacyConfigChildren) do
			t_insert(defaultNode, child)
		end
		configSets[1] = { title = "Default" }
		configSetNodes[1] = defaultNode
		t_insert(configSetOrder, 1)
	end

	-- 5. Resolve source loadouts using ResolveLoadouts
	local sourceResolved = ResolveLoadouts(
		specs,
		itemSets, itemSetOrder,
		skillSets, skillSetOrder,
		configSets, configSetOrder,
		latestTreeVersion, treeVersions, defaultTreeVersion
	)

	local loadouts = { }
	local matchedSpecIds = { }
	for _, loadout in ipairs(sourceResolved.loadouts) do
		matchedSpecIds[loadout.specId] = true
		t_insert(loadouts, {
			name = loadout.name,
			displayName = loadout.displayName,
			specId = loadout.specId,
			itemSetId = loadout.itemSetId,
			skillSetId = loadout.skillSetId,
			configSetId = loadout.configSetId,
			linkId = loadout.linkId,
			treeVersion = specs[loadout.specId].treeVersion,
			fallback = {
				item = loadout.fallback.item,
				skill = loadout.fallback.skill,
				config = loadout.fallback.config,
			},
		})
	end

	local treeOnlySpecs = { }
	for specId, spec in ipairs(specs) do
		if not matchedSpecIds[specId] then
			t_insert(treeOnlySpecs, {
				specId = specId,
				title = spec.title,
				treeVersion = spec.treeVersion,
			})
		end
	end

	if #loadouts == 0 then
		return nil, "No loadouts found in this build"
	end

	-- Reject unusable items that a resolved loadout references
	if next(invalidItems) then
		local function check(itemId)
			itemId = tonumber(itemId)
			return itemId and invalidItems[itemId]
		end
		for _, loadout in ipairs(loadouts) do
			-- The loadout's item set plus minion item sets referenced by its skills
			local setIds = { loadout.itemSetId }
			for _, skillNode in ipairs(skillSetNodes[loadout.skillSetId] or { }) do
				if type(skillNode) == "table" and skillNode.elem == "Skill" then
					for _, gemNode in ipairs(skillNode) do
						if type(gemNode) == "table" and gemNode.elem == "Gem" and gemNode.attrib then
							t_insert(setIds, tonumber(gemNode.attrib.skillMinionItemSet))
							t_insert(setIds, tonumber(gemNode.attrib.skillMinionItemSetCalcs))
						end
					end
				end
			end
			for _, setId in ipairs(setIds) do
				for _, child in ipairs(itemSetNodes[setId] or { }) do
					if type(child) == "table" and child.elem == "Slot" and child.attrib and check(child.attrib.itemId) then
						return nil, check(child.attrib.itemId)
					end
				end
			end
			for _, child in ipairs(specNodes[loadout.specId]) do
				if type(child) == "table" and child.elem == "Sockets" then
					for _, socket in ipairs(child) do
						if type(socket) == "table" and socket.elem == "Socket" and socket.attrib and check(socket.attrib.itemId) then
							return nil, check(socket.attrib.itemId)
						end
					end
				end
			end
		end
	end

	-- 6. Preview whether step 6 would retitle existing target sets
	local linkifyPlan = planLinkifyExistingLoadouts(build, { item = true, skill = true, config = true })
	local retitleInfo = {
		willRetitle = linkifyPlan ~= nil,
		categories = linkifyPlan and linkifyPlan.categories or { item = false, skill = false, config = false },
		affectedLoadouts = linkifyPlan and linkifyPlan.affectedLoadouts or { },
	}

	return {
		loadouts = loadouts,
		treeOnlySpecs = treeOnlySpecs,
		retitleInfo = retitleInfo,
		_source = {
			specs = specs,
			specNodes = specNodes,
			itemNodes = itemNodes,
			itemOrder = itemOrder,
			itemSets = itemSets,
			itemSetOrder = itemSetOrder,
			itemSetNodes = itemSetNodes,
			skillSets = skillSets,
			skillSetOrder = skillSetOrder,
			skillSetNodes = skillSetNodes,
			configSets = configSets,
			configSetOrder = configSetOrder,
			configSetNodes = configSetNodes,
		},
	}
end

function ImportLoadouts.Import(build, prepared, selectedIndices, prefix)
	if type(prepared) ~= "table" or not prepared._source or not prepared.loadouts then
		return nil, "Invalid prepared loadout import data"
	end

	local skippedTreeOnly = { }
	for _, specInfo in ipairs(prepared.treeOnlySpecs or { }) do
		t_insert(skippedTreeOnly, {
			specId = specInfo.specId,
			title = specInfo.title,
			treeVersion = specInfo.treeVersion,
		})
	end

	local selectedLoadouts = { }
	if selectedIndices == nil then
		for _, loadout in ipairs(prepared.loadouts) do
			t_insert(selectedLoadouts, loadout)
		end
	else
		local seen = { }
		for _, idx in ipairs(selectedIndices) do
			if not seen[idx] and prepared.loadouts[idx] then
				seen[idx] = true
				t_insert(selectedLoadouts, prepared.loadouts[idx])
			end
		end
	end

	if #selectedLoadouts == 0 then
		return {
			imported = { },
			skippedTreeOnly = skippedTreeOnly,
			retitled = { },
		}
	end

	prefix = ImportLoadouts.SanitizePrefix(prefix)
	local source = prepared._source

	-- Step 4: Closure - collect unique specs, sets, minion item sets, and referenced items
	local specIds, specIdSet = { }, { }
	local itemSetIds, itemSetIdSet = { }, { }
	local skillSetIds, skillSetIdSet = { }, { }
	local configSetIds, configSetIdSet = { }, { }

	local function addUnique(list, set, id)
		if id and not set[id] then
			set[id] = true
			t_insert(list, id)
		end
	end

	for _, loadout in ipairs(selectedLoadouts) do
		addUnique(specIds, specIdSet, loadout.specId)
		addUnique(itemSetIds, itemSetIdSet, loadout.itemSetId)
		addUnique(skillSetIds, skillSetIdSet, loadout.skillSetId)
		addUnique(configSetIds, configSetIdSet, loadout.configSetId)
	end

	-- Include non-loadout minion item sets (e.g. Animate Guardian) referenced by selected skills
	for _, skillSetId in ipairs(skillSetIds) do
		local skillSetNode = source.skillSetNodes[skillSetId]
		if skillSetNode then
			for _, skillNode in ipairs(skillSetNode) do
				if type(skillNode) == "table" and skillNode.elem == "Skill" then
					for _, gemNode in ipairs(skillNode) do
						if type(gemNode) == "table" and gemNode.elem == "Gem" and gemNode.attrib then
							local refId = tonumber(gemNode.attrib.skillMinionItemSet)
							if refId and source.itemSetNodes[refId] then
								addUnique(itemSetIds, itemSetIdSet, refId)
							end
							local refCalcsId = tonumber(gemNode.attrib.skillMinionItemSetCalcs)
							if refCalcsId and source.itemSetNodes[refCalcsId] then
								addUnique(itemSetIds, itemSetIdSet, refCalcsId)
							end
						end
					end
				end
			end
		end
	end

	-- Collect items referenced by collected item sets' slots and selected specs' jewel sockets
	local neededItemIds = { }
	for _, itemSetId in ipairs(itemSetIds) do
		local itemSetNode = source.itemSetNodes[itemSetId]
		if itemSetNode then
			for _, child in ipairs(itemSetNode) do
				if type(child) == "table" and child.elem == "Slot" and child.attrib then
					local itemId = tonumber(child.attrib.itemId)
					if itemId and itemId > 0 and source.itemNodes[itemId] then
						neededItemIds[itemId] = true
					end
				end
			end
		end
	end
	for _, specId in ipairs(specIds) do
		local specNode = source.specNodes[specId]
		if specNode then
			for _, child in ipairs(specNode) do
				if type(child) == "table" and child.elem == "Sockets" then
					for _, socket in ipairs(child) do
						if type(socket) == "table" and socket.elem == "Socket" and socket.attrib then
							local itemId = tonumber(socket.attrib.itemId)
							if itemId and itemId > 0 and source.itemNodes[itemId] then
								neededItemIds[itemId] = true
							end
						end
					end
				end
			end
		end
	end
	local neededItemOrder = { }
	for _, oldItemId in ipairs(source.itemOrder) do
		if neededItemIds[oldItemId] then
			t_insert(neededItemOrder, oldItemId)
		end
	end

	-- Step 6 (plan only, read-only): determine which target loadouts need auto-linking
	local linkifyPlan = planLinkifyExistingLoadouts(build, {
		item = #itemSetIds > 0,
		skill = #skillSetIds > 0,
		config = #configSetIds > 0,
	})

	-- Step 5 (pure planning): compute names & link ids accounting for existing and planned target tags
	local usedNames = { }
	local function registerTitle(title)
		title = title or "Default"
		usedNames[title] = true
		usedNames[stripLinkTag(title)] = true
	end
	for _, spec in ipairs(build.treeTab.specList) do
		registerTitle(spec.title)
	end
	for _, specName in ipairs(build.treeTab:GetSpecList()) do
		registerTitle(specName)
	end
	for _, itemSet in pairs(build.itemsTab.itemSets) do
		registerTitle(itemSet.title)
	end
	for _, skillSet in pairs(build.skillsTab.skillSets) do
		registerTitle(skillSet.title)
	end
	for _, configSet in pairs(build.configTab.configSets) do
		registerTitle(configSet.title)
	end
	local targetResolved = ResolveLoadouts(
		build.treeTab.specList,
		build.itemsTab.itemSets, build.itemsTab.itemSetOrderList,
		build.skillsTab.skillSets, build.skillsTab.skillSetOrderList,
		build.configTab.configSets, build.configTab.configSetOrderList,
		latestTreeVersion, treeVersions, defaultTreeVersion
	)
	for _, loadout in ipairs(targetResolved.loadouts) do
		usedNames[loadout.name] = true
		usedNames[loadout.displayName] = true
	end

	local usedLinkIds = collectBuildLinkIds(build)
	if linkifyPlan then
		for _, catTags in pairs(linkifyPlan.pendingTags) do
			for _, ids in pairs(catTags) do
				for _, linkId in ipairs(ids) do
					usedLinkIds[linkId] = true
				end
			end
		end
	end

	local function uniquifyName(base)
		if not base or base == "" then
			base = "Default"
		end
		local candidate = base
		local suffix = 2
		while usedNames[candidate] do
			candidate = base .. " (" .. suffix .. ")"
			suffix = suffix + 1
		end
		usedNames[candidate] = true
		return candidate
	end

	local allocImportLinkId = makeLinkIdAllocator("i", usedLinkIds)

	local specUseCount, itemSetUseCount, skillSetUseCount, configSetUseCount = { }, { }, { }, { }
	for _, loadout in ipairs(selectedLoadouts) do
		specUseCount[loadout.specId] = (specUseCount[loadout.specId] or 0) + 1
		itemSetUseCount[loadout.itemSetId] = (itemSetUseCount[loadout.itemSetId] or 0) + 1
		skillSetUseCount[loadout.skillSetId] = (skillSetUseCount[loadout.skillSetId] or 0) + 1
		configSetUseCount[loadout.configSetId] = (configSetUseCount[loadout.configSetId] or 0) + 1
	end

	local specTitles, itemSetTitles, skillSetTitles, configSetTitles = { }, { }, { }, { }
	local specBaseName = { }
	local specLinkIds, itemSetLinkIds, skillSetLinkIds, configSetLinkIds = { }, { }, { }, { }
	local itemSingleBase, skillSingleBase, configSingleBase = { }, { }, { }
	local importedNames = { }

	local function addLinkId(map, id, linkId)
		if not map[id] then
			map[id] = { }
		end
		t_insert(map[id], linkId)
	end

	for _, loadout in ipairs(selectedLoadouts) do
		local needsLink = (loadout.linkId ~= nil)
			or loadout.fallback.item or loadout.fallback.skill or loadout.fallback.config
			or (loadout.treeVersion ~= latestTreeVersion)
			or specUseCount[loadout.specId] > 1
			or itemSetUseCount[loadout.itemSetId] > 1
			or skillSetUseCount[loadout.skillSetId] > 1
			or configSetUseCount[loadout.configSetId] > 1

		if not specBaseName[loadout.specId] then
			-- Build from the raw source spec title (never loadout.name, which includes "[3.xx] ")
			local rawSpecTitle = source.specs[loadout.specId] and source.specs[loadout.specId].title or "Default"
			local cleanSourceName = stripAllLinkTags(rawSpecTitle)
			specBaseName[loadout.specId] = uniquifyName(prefix .. cleanSourceName)
		end
		local finalBaseName = specBaseName[loadout.specId]

		if needsLink then
			local newLinkId = allocImportLinkId()
			addLinkId(specLinkIds, loadout.specId, newLinkId)
			addLinkId(itemSetLinkIds, loadout.itemSetId, newLinkId)
			addLinkId(skillSetLinkIds, loadout.skillSetId, newLinkId)
			addLinkId(configSetLinkIds, loadout.configSetId, newLinkId)
			itemSingleBase[loadout.itemSetId] = finalBaseName
			skillSingleBase[loadout.skillSetId] = finalBaseName
			configSingleBase[loadout.configSetId] = finalBaseName
			t_insert(importedNames, finalBaseName .. " {" .. newLinkId .. "}")
		else
			specTitles[loadout.specId] = finalBaseName
			itemSetTitles[loadout.itemSetId] = finalBaseName
			skillSetTitles[loadout.skillSetId] = finalBaseName
			configSetTitles[loadout.configSetId] = finalBaseName
			t_insert(importedNames, finalBaseName)
		end
	end

	for _, specId in ipairs(specIds) do
		if not specTitles[specId] then
			specTitles[specId] = specBaseName[specId] .. " {" .. t_concat(specLinkIds[specId], ",") .. "}"
		end
	end

	local function finalizeSetTitle(setId, sourceSets, useCount, linkIds, singleBase)
		local ids = linkIds[setId]
		if ids then
			local base
			if useCount[setId] == 1 then
				base = singleBase[setId]
			else
				local stripped = stripAllLinkTags(sourceSets[setId] and sourceSets[setId].title or "Default")
				base = uniquifyName(prefix .. stripped)
			end
			return base .. " {" .. t_concat(ids, ",") .. "}"
		end
		-- Non-loadout set (e.g. Animate Guardian item set): clean unique untagged title
		local stripped = stripAllLinkTags(sourceSets[setId] and sourceSets[setId].title or "Default")
		return uniquifyName(prefix .. stripped)
	end

	for _, id in ipairs(itemSetIds) do
		if not itemSetTitles[id] then
			itemSetTitles[id] = finalizeSetTitle(id, source.itemSets, itemSetUseCount, itemSetLinkIds, itemSingleBase)
		end
	end
	for _, id in ipairs(skillSetIds) do
		if not skillSetTitles[id] then
			skillSetTitles[id] = finalizeSetTitle(id, source.skillSets, skillSetUseCount, skillSetLinkIds, skillSingleBase)
		end
	end
	for _, id in ipairs(configSetIds) do
		if not configSetTitles[id] then
			configSetTitles[id] = finalizeSetTitle(id, source.configSets, configSetUseCount, configSetLinkIds, configSingleBase)
		end
	end

	-- Staging phase (before any build mutation): parse all items and build all PassiveSpecs
	local stagedItems = { }
	local itemIdMap = { }
	local reservedItemIds = { }
	local nextFreeItemId = 1
	for _, oldItemId in ipairs(neededItemOrder) do
		local ok, item = pcall(function()
			return build.itemsTab:ParseItemFromXML(source.itemNodes[oldItemId])
		end)
		if not ok then
			return nil, "Failed to parse imported item: " .. tostring(item)
		end
		if item then
			while build.itemsTab.items[nextFreeItemId] or reservedItemIds[nextFreeItemId] do
				nextFreeItemId = nextFreeItemId + 1
			end
			local newId = nextFreeItemId
			reservedItemIds[newId] = true
			item.id = newId
			local buildOk, buildErr = pcall(function()
				item:BuildModList()
			end)
			if not buildOk then
				return nil, "Failed to build imported item mod list: " .. tostring(buildErr)
			end
			itemIdMap[oldItemId] = newId
			t_insert(stagedItems, { newId = newId, item = item })
		end
	end

	-- Temporarily expose staged items in itemsTab.items so PassiveSpec:Load/PostLoad can
	-- read radius and cluster jewels, rolling back cleanly if any spec fails.
	for _, entry in ipairs(stagedItems) do
		build.itemsTab.items[entry.newId] = entry.item
	end

	local stagedSpecs = { }
	local stageErr = nil
	for _, oldSpecId in ipairs(specIds) do
		local ok, newSpec, errMsg = pcall(function()
			return build.treeTab:PrepareSpec(source.specNodes[oldSpecId], specTitles[oldSpecId], itemIdMap, build.dbFileName)
		end)
		if not ok then
			stageErr = "Failed to load passive spec: " .. tostring(newSpec)
			break
		elseif not newSpec then
			stageErr = errMsg or "Failed to load passive spec"
			break
		end
		t_insert(stagedSpecs, newSpec)
	end

	if stageErr then
		for _, entry in ipairs(stagedItems) do
			build.itemsTab.items[entry.newId] = nil
		end
		return nil, stageErr
	end

	-- Commit phase: all fallible item/spec construction has succeeded.
	-- 1. Apply target auto-link retitling (Step 6)
	local retitled = applyLinkifyPlan(build, linkifyPlan, true)

	-- 2. Commit staged items (already in itemsTab.items with mod lists built)
	if #stagedItems > 0 then
		for _, entry in ipairs(stagedItems) do
			t_insert(build.itemsTab.itemOrderList, entry.newId)
		end
		build.itemsTab.modFlag = true
	end

	-- 3. Append item sets (remap Slot@itemId, keep SocketIdURL/pbURL)
	local itemSetIdMap = { }
	for _, oldItemSetId in ipairs(itemSetIds) do
		local newItemSet = build.itemsTab:AppendItemSet(source.itemSetNodes[oldItemSetId], itemSetTitles[oldItemSetId], itemIdMap)
		itemSetIdMap[oldItemSetId] = newItemSet.id
	end

	-- 4. Append skill sets (remap skillMinionItemSet / skillMinionItemSetCalcs)
	for _, oldSkillSetId in ipairs(skillSetIds) do
		build.skillsTab:AppendSkillSet(source.skillSetNodes[oldSkillSetId], skillSetTitles[oldSkillSetId], itemSetIdMap)
	end

	-- 5. Commit staged specs (already loaded and PostLoaded without activating)
	for _, newSpec in ipairs(stagedSpecs) do
		t_insert(build.treeTab.specList, newSpec)
	end
	if #stagedSpecs > 0 then
		build.treeTab.modFlag = true
	end

	-- 6. Append config sets
	for _, oldConfigSetId in ipairs(configSetIds) do
		build.configTab:AppendConfigSet(source.configSetNodes[oldConfigSetId], configSetTitles[oldConfigSetId], build.dbFileName)
	end

	-- Record undo states on modified tabs (never ResetUndo)
	build.itemsTab:AddUndoState()
	build.skillsTab:AddUndoState()
	build.configTab:AddUndoState()

	-- Step 9: Refresh derived state while keeping the currently active loadout
	build.itemsTab:PopulateSlots()
	build.skillsTab:UpdateSocketGroups()
	build:SyncLoadouts()
	build.modFlag = true
	build.buildFlag = true

	return {
		imported = importedNames,
		skippedTreeOnly = skippedTreeOnly,
		retitled = retitled,
	}
end

return ImportLoadouts
