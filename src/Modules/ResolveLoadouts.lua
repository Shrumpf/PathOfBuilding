-- Path of Building
--
-- Module: ResolveLoadouts
-- Pure function that works out which tree specs and item/skill/config sets form loadouts.
-- Loadouts are not stored anywhere, they are derived from the set titles (see Build:SyncLoadouts()).
-- Works on lightweight tables only (no tab objects), so it can also be used on data parsed straight from XML.
--
-- Usage:
--   local ResolveLoadouts = LoadModule("Modules/ResolveLoadouts")
--   local result = ResolveLoadouts(specs, itemSets, itemSetOrder, skillSets, skillSetOrder, configSets, configSetOrder)
--
-- Inputs:
--   specs                         array of { title = string?, treeVersion = string? }, e.g. treeTab.specList
--                                 the spec id is the array index, `title` defaults to "Default"
--                                 a missing `treeVersion` counts as the default tree version (like TreeTab:Load)
--   itemSets/skillSets/configSets map of setId -> { title = string? } (title defaults to "Default"); may be sparse
--   itemSetOrder/skillSetOrder/configSetOrder
--                                 array of setIds in display order, e.g. itemsTab.itemSetOrderList
--   latestVersion                 optional, defaults to the global latestTreeVersion
--   versions                      optional, defaults to the global treeVersions (`.display` is used for the "[3.xx] " prefix,
--                                 a version missing from it is shown with its raw version string instead)
--   defaultVersion                optional, defaults to the global defaultTreeVersion
--
-- Rules:
--   1. Exact title match of spec, item set, skill set and config set. Specs on a tree version other than the latest
--      have "[<display>] " prepended to their title for matching.
--   2. Link tags: a title containing {id} or {id1,id2} (only [%w,] allowed, only the first {...} group is read) links
--      sets sharing an id. Link ids are global per category, a duplicate id overwrites the earlier one.
--      Tagged loadouts are not "plain" loadouts, but they are listed as "Name {id}" in the dropdown.
--   3. Single-set fallback: a category with exactly one set matches every spec.
--
-- Result (table):
--   loadouts      array of resolved loadouts, plain ones first (spec order), then linked ones (spec order, then tag order):
--                 { name = string,        loadout name (plain: title incl. version prefix, linked: title without the tag)
--                   displayName = string, entry shown in the dropdown (linked: "name {linkId}")
--                   specId, itemSetId, skillSetId, configSetId = number,
--                   linkId = string?,     only for linked loadouts
--                   fallback = { item = bool, skill = bool, config = bool } true where the loadout only matches through
--                                         the single-set fallback, i.e. it would not resolve without it }
--   oneItem, oneSkill, oneConfig  true if the category has exactly one set
--   dropdown      array of displayName of all loadouts, in dropdown order
--   titles        { tree = {}, item = {}, skill = {}, config = {} } plain title -> first set id
--                 (tree: array of the version-prefixed titles of all untagged specs)
--   links         { tree = {}, item = {}, skill = {}, config = {} } linkId -> { setId, setName[, linkId] }
--   plainSpecIds  array of spec ids of the plain loadouts
local ipairs = ipairs
local t_insert = table.insert

local function ResolveLoadouts(specs, itemSets, itemSetOrder, skillSets, skillSetOrder, configSets, configSetOrder, latestVersion, versions, defaultVersion)
	latestVersion = latestVersion or latestTreeVersion
	versions = versions or treeVersions
	defaultVersion = defaultVersion or defaultTreeVersion
	local result = {
		loadouts = { },
		dropdown = { },
		plainSpecIds = { },
		titles = { tree = { }, item = { }, skill = { }, config = { } },
		links = { tree = { }, item = { }, skill = { }, config = { } },
		oneItem = #itemSetOrder == 1,
		oneSkill = #skillSetOrder == 1,
		oneConfig = #configSetOrder == 1,
	}
	local oneItem, oneSkill, oneConfig = result.oneItem, result.oneSkill, result.oneConfig
	local titles, links = result.titles, result.links
	local filteredSpecs = { }
	local sortedTreeLinks = { }

	for id, spec in ipairs(specs) do
		local specTitle = spec.title or "Default"
		-- only alphanumeric and comma are allowed in the braces { }
		local linkIdentifier = string.match(specTitle, "%{([%w,]+)%}")

		if linkIdentifier then
			local setName = specTitle:gsub("%{" .. linkIdentifier .. "%}", ""):gsub("^%s*", ""):gsub("%s*$", "")
			if not setName or setName == "" then
				setName = "Default"
			end

			-- iterate over each identifier, delimited by comma
			for linkId in string.gmatch(linkIdentifier, "[^%,]+") do
				local entry = { setId = id, setName = setName, linkId = linkId }
				links.tree[linkId] = entry
				t_insert(sortedTreeLinks, entry)
			end
		else
			t_insert(filteredSpecs, { id = id, spec = spec })
		end
	end

	-- item, skill, and config sets have identical structure
	local function identifyLinks(setOrderList, sets, titleMap, linkMap)
		for _, set in ipairs(setOrderList) do
			local setTitle = sets[set].title or "Default"
			local linkIdentifier = string.match(setTitle, "%{([%w,]+)%}")

			-- this if/else prioritizes group identifier in case the user creates sets with same name AND same identifiers
			-- result is only the group is recognized and one loadout is created rather than a duplicate from each condition met
			if linkIdentifier then
				local setName = setTitle:gsub("%{" .. linkIdentifier .. "%}", ""):gsub("^%s*", ""):gsub("%s*$", "")
				if not setName or setName == "" then
					setName = "Default"
				end

				for linkId in string.gmatch(linkIdentifier, "[^%,]+") do
					linkMap[linkId] = { setId = set, setName = setName }
				end
			elseif not titleMap[setTitle] then
				-- first set with a given title wins, like Build:GetLoadoutByName()
				titleMap[setTitle] = set
			end
		end
	end
	identifyLinks(itemSetOrder, itemSets, titles.item, links.item)
	identifyLinks(skillSetOrder, skillSets, titles.skill, links.skill)
	identifyLinks(configSetOrder, configSets, titles.config, links.config)

	for _, filtered in ipairs(filteredSpecs) do
		local spec = filtered.spec
		local specTitle = spec.title or "Default"
		local treeVersion = spec.treeVersion or defaultVersion
		local versionData = versions[treeVersion]
		local tree = (treeVersion ~= latestVersion and ("[" .. (versionData and versionData.display or treeVersion) .. "] ") or "") .. specTitle
		t_insert(titles.tree, tree)
		-- only exact match loadouts
		if (oneItem or titles.item[tree]) and (oneSkill or titles.skill[tree]) and (oneConfig or titles.config[tree]) then
			t_insert(result.loadouts, {
				name = tree,
				displayName = tree,
				specId = filtered.id,
				itemSetId = titles.item[tree] or itemSetOrder[1],
				skillSetId = titles.skill[tree] or skillSetOrder[1],
				configSetId = titles.config[tree] or configSetOrder[1],
				fallback = { item = not titles.item[tree], skill = not titles.skill[tree], config = not titles.config[tree] },
			})
			t_insert(result.plainSpecIds, filtered.id)
		end
	end

	-- loop over the identifiers found within braces and set the loadout name to the TreeSet
	for _, tree in ipairs(sortedTreeLinks) do
		local linkId = tree.linkId
		local item, skill, config = links.item[linkId], links.skill[linkId], links.config[linkId]
		if (oneItem or item) and (oneSkill or skill) and (oneConfig or config) then
			t_insert(result.loadouts, {
				name = tree.setName,
				displayName = tree.setName .. " {" .. linkId .. "}",
				specId = tree.setId,
				itemSetId = item and item.setId or itemSetOrder[1],
				skillSetId = skill and skill.setId or skillSetOrder[1],
				configSetId = config and config.setId or configSetOrder[1],
				linkId = linkId,
				fallback = { item = not item, skill = not skill, config = not config },
			})
		end
	end

	for _, loadout in ipairs(result.loadouts) do
		t_insert(result.dropdown, loadout.displayName)
	end
	return result
end

return ResolveLoadouts
