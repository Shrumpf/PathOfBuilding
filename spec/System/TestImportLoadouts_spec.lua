local ResolveLoadouts = LoadModule("Modules/ResolveLoadouts")

local function getOuterSocket(spec)
	for nodeId in pairs(spec.tree.sockets) do
		local node = spec.nodes[nodeId]
		if node and node.expansionJewel and node.expansionJewel.size == 2 then
			return node
		end
	end
end

local function getRegularSocket(spec)
	for nodeId in pairs(spec.tree.sockets) do
		local node = spec.nodes[nodeId]
		if node and not node.expansionJewel then
			return node
		end
	end
end

local function countTable(t)
	local n = 0
	for _ in pairs(t) do
		n = n + 1
	end
	return n
end

local function addItem(raw)
	local item = new("Item"):Item(raw)
	build.itemsTab:AddItem(item, true)
	return item
end

local function makeSimpleArmour(name, life)
	return string.format([[Rarity: RARE
%s
Astral Plate
Quality: 20
Sockets: R-R-R-R-R-R
Implicits: 1
+12%% to all Elemental Resistances
+%d to maximum Life]], name, life or 80)
end

local function makeSimpleWeapon(name, phys)
	return string.format([[Rarity: RARE
%s
Vaal Axe
Quality: 20
Sockets: R-R-R-R-R-R
Implicits: 0
Adds %d to %d Physical Damage]], name, phys or 30, (phys or 30) + 40)
end

local function makeSimpleJewel(name, life)
	return string.format([[Rarity: RARE
%s
Crimson Jewel
Implicits: 0
%d%% increased maximum Life]], name, life or 7)
end

local function makeLargeClusterJewel()
	return [[Rarity: RARE
Test Cluster
Large Cluster Jewel
Crafted: true
Cluster Jewel Skill: affliction_chaos_damage
Cluster Jewel Node Count: 8
Quality: 0
LevelReq: 40
Implicits: 3
{crafted}Adds 8 Passive Skills
{crafted}2 Added Passive Skills are Jewel Sockets
{crafted}Added Small Passive Skills grant: 12% increased Chaos Damage
1 Added Passive Skill is Unholy Grace
1 Added Passive Skill is Wicked Pall]]
end

-- Build a source XML in an isolated fresh build via a callback, then return the XML string
local function buildSourceXML(fn)
	newBuild()
	fn(build)
	runCallback("OnFrame")
	return build:SaveDB("source")
end

-- Helper: assert that every loadout currently in `target` resolves via ResolveLoadouts
local function resolveTarget(target)
	return ResolveLoadouts(
		target.treeTab.specList,
		target.itemsTab.itemSets, target.itemsTab.itemSetOrderList,
		target.skillsTab.skillSets, target.skillsTab.skillSetOrderList,
		target.configTab.configSets, target.configTab.configSetOrderList,
		latestTreeVersion, treeVersions, defaultTreeVersion
	)
end

describe("TestImportLoadouts", function()
	describe("Basic import and selection", function()
		it("imports a single loadout into a fresh build without altering the active loadout", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Maps"
				src.itemsTab.itemSets[1].title = "Maps"
				src.skillsTab.skillSets[1].title = "Maps"
				src.configTab.configSets[1].title = "Maps"
				local armour = addItem(makeSimpleArmour("Map Plate", 100))
				src.itemsTab:EquipItemInSet(armour, 1)
				src.configTab.configSets[1].input.usePowerCharges = true
			end)

			newBuild()
			runCallback("OnFrame")
			local beforeActiveSpec = build.treeTab.activeSpec
			local beforeActiveItem = build.itemsTab.activeItemSetId
			local beforeActiveSkill = build.skillsTab.activeSkillSetId
			local beforeActiveConfig = build.configTab.activeConfigSetId
			local beforeXML = build:SaveDB("before")

			-- Prepare must not mutate the build
			local prepared, err = build:PrepareLoadoutImport(sourceXML)
			assert.is_nil(err)
			assert.is_table(prepared)
			assert.are.equals(1, #prepared.loadouts)
			assert.are.equals("Maps", prepared.loadouts[1].name)
			assert.are.equals(0, #prepared.treeOnlySpecs)
			assert.is_false(prepared.retitleInfo.willRetitle)
			assert.are.equals(beforeXML, build:SaveDB("afterPrepare"))

			local summary = build:ImportLoadouts(prepared, nil, "Imported - ")
			assert.are.same({ "Imported - Maps" }, summary.imported)
			assert.are.equals(0, #summary.skippedTreeOnly)
			assert.are.equals(0, #summary.retitled)

			-- Active loadout stays unchanged
			assert.are.equals(beforeActiveSpec, build.treeTab.activeSpec)
			assert.are.equals(beforeActiveItem, build.itemsTab.activeItemSetId)
			assert.are.equals(beforeActiveSkill, build.skillsTab.activeSkillSetId)
			assert.are.equals(beforeActiveConfig, build.configTab.activeConfigSetId)

			-- Target's original "Default" was not retitled
			assert.is_nil(build.treeTab.specList[1].title)
			assert.are.equals("Default", build.itemsTab.itemSets[1].title)

			-- Imported loadout appears in dropdown and activates its 4 imported sets
			local imported = build:GetLoadoutByName("Imported - Maps")
			assert.is_table(imported)
			assert.are.equals(2, imported.specId)
			assert.are.equals(2, imported.itemSetId)
			assert.are.equals(2, imported.skillSetId)
			assert.are.equals(2, imported.configSetId)

			build:SetActiveLoadout(imported)
			assert.are.equals(2, build.treeTab.activeSpec)
			assert.are.equals(2, build.itemsTab.activeItemSetId)
			assert.are.equals(2, build.skillsTab.activeSkillSetId)
			assert.are.equals(2, build.configTab.activeConfigSetId)
			assert.is_true(build.configTab.configSets[2].input.usePowerCharges)
			local equippedId = build.itemsTab.itemSets[2]["Body Armour"].selItemId
			assert.is_true(equippedId > 0)
			assert.are.equals("Map Plate", build.itemsTab.items[equippedId].title)
		end)

		it("imports N loadouts, reports tree-only specs, and imports a chosen subset without orphan items", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Act 2"
				src.itemsTab.itemSets[1].title = "Act 2"
				src.skillsTab.skillSets[1].title = "Act 2"
				src.configTab.configSets[1].title = "Act 2"
				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Act 2 Armour", 50)), 1)

				src:NewLoadout("Act 10")
				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Act 10 Armour", 70)), 2)

				src:NewLoadout("Endgame")
				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Endgame Armour", 120)), 3)

				-- Orphan item not equipped anywhere
				addItem(makeSimpleArmour("Orphan Armour", 99))

				-- Tree-only spec that does not match any item/skill/config set
				local orphanSpec = new("PassiveSpec"):PassiveSpec(src, latestTreeVersion)
				orphanSpec.title = "TreeOnly"
				table.insert(src.treeTab.specList, orphanSpec)
			end)

			-- Import all 3
			newBuild()
			runCallback("OnFrame")
			local prepared = build:PrepareLoadoutImport(sourceXML)
			assert.are.equals(3, #prepared.loadouts)
			assert.are.equals(1, #prepared.treeOnlySpecs)
			assert.are.equals("TreeOnly", prepared.treeOnlySpecs[1].title)

			local summaryAll = build:ImportLoadouts(prepared, nil, "Prog - ")
			assert.are.same({ "Prog - Act 2", "Prog - Act 10", "Prog - Endgame" }, summaryAll.imported)
			assert.are.equals(1, #summaryAll.skippedTreeOnly)
			assert.are.equals("TreeOnly", summaryAll.skippedTreeOnly[1].title)
			assert.are.equals(4, #build.treeTab.specList) -- Default + 3 imported (TreeOnly skipped)
			assert.are.equals(3, #build.itemsTab.itemOrderList) -- No orphan item

			-- Import only a subset: indices 1 and 3 ("Act 2" and "Endgame")
			newBuild()
			runCallback("OnFrame")
			local preparedSub = build:PrepareLoadoutImport(sourceXML)
			local summarySub = build:ImportLoadouts(preparedSub, { 1, 3 }, "")
			assert.are.same({ "Act 2", "Endgame" }, summarySub.imported)
			assert.are.equals(3, #build.treeTab.specList)
			assert.are.equals(3, #build.itemsTab.itemSetOrderList)
			assert.are.equals(3, #build.skillsTab.skillSetOrderList)
			assert.are.equals(3, #build.configTab.configSetOrderList)
			assert.are.equals(2, #build.itemsTab.itemOrderList) -- Only Act 2 + Endgame armours
			assert.is_not_nil(build:GetLoadoutByName("Act 2"))
			assert.is_not_nil(build:GetLoadoutByName("Endgame"))
			assert.is_nil(build:GetLoadoutByName("Act 10"))

			-- Empty selection leaves build unchanged
			local beforeEmpty = build:SaveDB("beforeEmpty")
			local summaryEmpty = build:ImportLoadouts(preparedSub, { }, "")
			assert.are.same({ }, summaryEmpty.imported)
			assert.are.equals(beforeEmpty, build:SaveDB("afterEmpty"))
		end)
	end)

	describe("Name collisions", function()
		it("appends a consistent suffix across all four categories on collision", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Maps"
				src.itemsTab.itemSets[1].title = "Maps"
				src.skillsTab.skillSets[1].title = "Maps"
				src.configTab.configSets[1].title = "Maps"
			end)

			newBuild()
			-- Create a collision only in item sets ("Maps"), plus a full loadout "Default"
			build.itemsTab:NewItemSet(nil, "Maps")
			runCallback("OnFrame")

			local prepared = build:PrepareLoadoutImport(sourceXML)
			local summary1 = build:ImportLoadouts(prepared, nil, "")
			assert.are.same({ "Maps (2)" }, summary1.imported)

			local lo2 = build:GetLoadoutByName("Maps (2)")
			assert.is_table(lo2)
			assert.are.equals("Maps (2)", build.treeTab.specList[lo2.specId].title)
			assert.are.equals("Maps (2)", build.itemsTab.itemSets[lo2.itemSetId].title)
			assert.are.equals("Maps (2)", build.skillsTab.skillSets[lo2.skillSetId].title)
			assert.are.equals("Maps (2)", build.configTab.configSets[lo2.configSetId].title)

			-- Re-importing the same prepared data produces "Maps (3)" across all 4 categories
			local summary2 = build:ImportLoadouts(prepared, nil, "")
			assert.are.same({ "Maps (3)" }, summary2.imported)
			local lo3 = build:GetLoadoutByName("Maps (3)")
			assert.is_table(lo3)
			assert.are.equals("Maps (3)", build.treeTab.specList[lo3.specId].title)
			assert.are.equals("Maps (3)", build.itemsTab.itemSets[lo3.itemSetId].title)
			assert.are.equals("Maps (3)", build.skillsTab.skillSets[lo3.skillSetId].title)
			assert.are.equals("Maps (3)", build.configTab.configSets[lo3.configSetId].title)
		end)
	end)

	describe("Link tags and multi-tag specs", function()
		it("rewrites {1} and {1,2} tags to fresh ids without cross-linking with target's {1}", function()
			local sourceXML = buildSourceXML(function(src)
				-- Spec 1: single link {1}
				src.treeTab.specList[1].title = "Solo {1}"
				src.itemsTab.itemSets[1].title = "Solo Gear {1}"
				src.skillsTab.skillSets[1].title = "Solo Skills {1}"
				src.configTab.configSets[1].title = "Solo Cfg {1}"
				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Solo Plate", 60)), 1)

				-- Spec 2: multi-link {2,3} sharing spec, skill set and config set, with 2 item sets
				local spec2 = new("PassiveSpec"):PassiveSpec(src, latestTreeVersion)
				spec2.title = "Boss {2,3}"
				table.insert(src.treeTab.specList, spec2)
				local tankSet = src.itemsTab:NewItemSet(nil, "Tank {2}")
				local dpsSet = src.itemsTab:NewItemSet(nil, "DPS {3}")
				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Tank Plate", 150)), tankSet.id)
				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("DPS Plate", 40)), dpsSet.id)
				src.skillsTab:NewSkillSet(nil, "Boss Skills {2,3}")
				src.configTab:NewConfigSet(nil, "Boss Cfg {2,3}")
			end)

			-- Target already uses {1}
			newBuild()
			build:NewLoadout("Target {1}")
			build.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Target Plate", 90)), 2)
			runCallback("OnFrame")

			local targetLoBefore = build:GetLoadoutByName("Target {1}")
			assert.is_table(targetLoBefore)

			local prepared = build:PrepareLoadoutImport(sourceXML)
			assert.are.equals(3, #prepared.loadouts)

			local summary = build:ImportLoadouts(prepared, nil, "Imp - ")
			assert.are.equals(3, #summary.imported)
			-- Imported link ids must not reuse "1"
			for _, displayName in ipairs(summary.imported) do
				local tag = displayName:match("%{(%w+)%}")
				assert.is_not_nil(tag)
				assert.are_not.equals("1", tag)
			end

			-- Target's {1} still resolves to its exact original 4 sets (no cross-linking)
			local targetLoAfter = build:GetLoadoutByName("Target {1}")
			assert.are.same(targetLoBefore, targetLoAfter)

			-- Dual spec was imported ONCE with both fresh tags, and both loadouts resolve to distinct item sets
			local loSolo = build:GetLoadoutByName(summary.imported[1])
			local loTank = build:GetLoadoutByName(summary.imported[2])
			local loDps = build:GetLoadoutByName(summary.imported[3])
			assert.is_table(loSolo)
			assert.is_table(loTank)
			assert.is_table(loDps)
			assert.are.equals(loTank.specId, loDps.specId)
			assert.are.equals(loTank.skillSetId, loDps.skillSetId)
			assert.are.equals(loTank.configSetId, loDps.configSetId)
			assert.are_not.equals(loTank.itemSetId, loDps.itemSetId)
			assert.are.equals("Tank Plate", build.itemsTab.items[build.itemsTab.itemSets[loTank.itemSetId]["Body Armour"].selItemId].title)
			assert.are.equals("DPS Plate", build.itemsTab.items[build.itemsTab.itemSets[loDps.itemSetId]["Body Armour"].selItemId].title)
			-- Total specs in target: Default, Target {1}, Solo, Boss (4 specs, not 5)
			assert.are.equals(4, #build.treeTab.specList)
		end)

		it("imports only the selected link id when selecting one loadout from a {1,2} spec", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Dual {1,2}"
				src.itemsTab.itemSets[1].title = "Gear A {1}"
				local setB = src.itemsTab:NewItemSet(nil, "Gear B {2}")
				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Armour A", 50)), 1)
				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Armour B", 110)), setB.id)
				src.skillsTab.skillSets[1].title = "Skills {1,2}"
				src.configTab.configSets[1].title = "Cfg {1,2}"
			end)

			newBuild()
			runCallback("OnFrame")
			local prepared = build:PrepareLoadoutImport(sourceXML)
			assert.are.equals(2, #prepared.loadouts)

			local summary = build:ImportLoadouts(prepared, { 1 }, "")
			assert.are.equals(1, #summary.imported)
			-- Only 1 item set imported (Gear A), not Gear B
			assert.are.equals(2, #build.itemsTab.itemSetOrderList)
			assert.are.equals(1, #build.itemsTab.itemOrderList)
			-- Spec tag has only a single id (no comma)
			local importedSpecTitle = build.treeTab.specList[2].title
			assert.is_nil(importedSpecTitle:match(","))
			local lo = build:GetLoadoutByName(summary.imported[1])
			assert.is_table(lo)
			assert.are.equals("Armour A", build.itemsTab.items[build.itemsTab.itemSets[lo.itemSetId]["Body Armour"].selItemId].title)
		end)
	end)

	describe("Single-set fallback on source and target", function()
		it("preserves all 3 loadouts when source shares one item set across 3 specs", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Act 2"
				src.itemsTab.itemSets[1].title = "Leveling Gear"
				src.skillsTab.skillSets[1].title = "Act 2"
				src.configTab.configSets[1].title = "Act 2"
				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Leveling Plate", 45)), 1)

				for _, name in ipairs({ "Act 5", "Act 10" }) do
					local spec = new("PassiveSpec"):PassiveSpec(src, latestTreeVersion)
					spec.title = name
					table.insert(src.treeTab.specList, spec)
					src.skillsTab:NewSkillSet(nil, name)
					src.configTab:NewConfigSet(nil, name)
				end
			end)

			newBuild()
			runCallback("OnFrame")
			local prepared = build:PrepareLoadoutImport(sourceXML)
			assert.are.equals(3, #prepared.loadouts)
			for i = 1, 3 do
				assert.is_true(prepared.loadouts[i].fallback.item)
			end

			local summary = build:ImportLoadouts(prepared, nil, "Lev - ")
			assert.are.equals(3, #summary.imported)
			-- Shared item set imported ONCE (Default + 1 shared item set = 2)
			assert.are.equals(2, #build.itemsTab.itemSetOrderList)
			assert.are.equals(1, #build.itemsTab.itemOrderList)

			local lo1 = build:GetLoadoutByName(summary.imported[1])
			local lo2 = build:GetLoadoutByName(summary.imported[2])
			local lo3 = build:GetLoadoutByName(summary.imported[3])
			assert.is_table(lo1)
			assert.is_table(lo2)
			assert.is_table(lo3)
			-- All 3 share the same imported item set, with distinct specs/skills/configs
			assert.are.equals(lo1.itemSetId, lo2.itemSetId)
			assert.are.equals(lo2.itemSetId, lo3.itemSetId)
			assert.are_not.equals(lo1.specId, lo2.specId)
			assert.are_not.equals(lo2.specId, lo3.specId)
			assert.are_not.equals(lo1.skillSetId, lo2.skillSetId)
			assert.are_not.equals(lo1.configSetId, lo2.configSetId)
		end)

		it("auto-links existing target loadouts relying on single-set fallback so all old loadouts keep resolving to the same sets", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Imported"
				src.itemsTab.itemSets[1].title = "Imported"
				src.skillsTab.skillSets[1].title = "Imported"
				src.configTab.configSets[1].title = "Imported"
			end)

			-- Target has 3 specs sharing 1 item set, 1 skill set, 1 config set:
			-- Spec 1 "Default" (exact match), Spec 2 "Act 2" (fallback), Spec 3 "Boss {1}" (linked + fallback)
			newBuild()
			local spec2 = new("PassiveSpec"):PassiveSpec(build, latestTreeVersion)
			spec2.title = "Act 2"
			table.insert(build.treeTab.specList, spec2)
			local spec3 = new("PassiveSpec"):PassiveSpec(build, latestTreeVersion)
			spec3.title = "Boss {1}"
			table.insert(build.treeTab.specList, spec3)
			build:SyncLoadouts()
			runCallback("OnFrame")

			local beforeResolved = resolveTarget(build)
			assert.are.equals(3, #beforeResolved.loadouts)
			local beforeBySpec = { }
			for _, lo in ipairs(beforeResolved.loadouts) do
				beforeBySpec[lo.specId] = { lo.specId, lo.itemSetId, lo.skillSetId, lo.configSetId }
			end

			local prepared = build:PrepareLoadoutImport(sourceXML)
			assert.is_true(prepared.retitleInfo.willRetitle)
			assert.is_true(prepared.retitleInfo.categories.item)
			assert.is_true(prepared.retitleInfo.categories.skill)
			assert.is_true(prepared.retitleInfo.categories.config)
			assert.are.equals(3, #prepared.retitleInfo.affectedLoadouts)

			local summary = build:ImportLoadouts(prepared, nil, "")
			assert.is_true(#summary.retitled > 0)
			assert.are.same({ "Imported" }, summary.imported)

			-- No set should ever have two {...} groups
			for _, spec in ipairs(build.treeTab.specList) do
				local count = 0
				for _ in (spec.title or ""):gmatch("%{[%w,]+%}") do count = count + 1 end
				assert.is_true(count <= 1)
			end
			for _, s in pairs(build.itemsTab.itemSets) do
				local count = 0
				for _ in (s.title or ""):gmatch("%{[%w,]+%}") do count = count + 1 end
				assert.is_true(count <= 1)
			end

			-- Every previously visible loadout still resolves to the exact same 4 set ids
			local afterResolved = resolveTarget(build)
			assert.are.equals(4, #afterResolved.loadouts) -- 3 old + 1 imported
			local afterBySpec = { }
			for _, lo in ipairs(afterResolved.loadouts) do
				afterBySpec[lo.specId] = { lo.specId, lo.itemSetId, lo.skillSetId, lo.configSetId }
			end
			for specId, expectedIds in pairs(beforeBySpec) do
				assert.are.same(expectedIds, afterBySpec[specId])
			end
			-- Existing linked loadout "Boss {1}" reused its link id "1"
			local bossLo = build:GetLoadoutByName("Boss {1}")
			assert.is_table(bossLo)
			assert.are.same({ 3, 1, 1, 1 }, { bossLo.specId, bossLo.itemSetId, bossLo.skillSetId, bossLo.configSetId })
		end)
	end)

	describe("Cross-set references: Animate Guardian and tree/cluster jewels", function()
		it("imports and remaps non-loadout Animate Guardian minion item sets and their items", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Summoner"
				src.itemsTab.itemSets[1].title = "Summoner"
				src.skillsTab.skillSets[1].title = "Summoner"
				src.configTab.configSets[1].title = "Summoner"

				-- Non-loadout item set for Animate Guardian
				local agSet = src.itemsTab:NewItemSet(nil, "AG Gear")
				local agArmour = addItem(makeSimpleArmour("AG Garb", 130))
				src.itemsTab:EquipItemInSet(agArmour, agSet.id)

				src.skillsTab:PasteSocketGroup("Animate Guardian 20/0  1")
				local agGem = src.skillsTab.skillSets[1].socketGroupList[1].gemList[1]
				agGem.skillMinionItemSet = agSet.id
				agGem.skillMinionItemSetCalcs = agSet.id
			end)

			-- Populate target with existing items & sets so imported ids are shifted
			newBuild()
			build:NewLoadout("Existing")
			build.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Target Armour 1", 50)), 1)
			build.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Target Armour 2", 60)), 2)
			runCallback("OnFrame")

			local prepared = build:PrepareLoadoutImport(sourceXML)
			assert.are.equals(1, #prepared.loadouts)
			local summary = build:ImportLoadouts(prepared, nil, "Imp - ")
			assert.are.equals(1, #summary.imported)

			local lo = build:GetLoadoutByName(summary.imported[1])
			assert.is_table(lo)

			-- Skill gem's minion item set references were remapped to the new AG item set id
			local importedSkillSet = build.skillsTab.skillSets[lo.skillSetId]
			local importedAgGem = importedSkillSet.socketGroupList[1].gemList[1]
			local newAgSetId = importedAgGem.skillMinionItemSet
			assert.is_not_nil(newAgSetId)
			assert.are.equals(newAgSetId, importedAgGem.skillMinionItemSetCalcs)
			assert.are_not.equals(2, newAgSetId) -- Source AG set id was 2; target already had set 2
			assert.are_not.equals(lo.itemSetId, newAgSetId)

			local newAgSet = build.itemsTab.itemSets[newAgSetId]
			assert.is_table(newAgSet)
			assert.are.equals("Imp - AG Gear", newAgSet.title)
			local newAgArmourId = newAgSet["Body Armour"].selItemId
			assert.is_true(newAgArmourId > 2) -- Shifted past target's 2 items
			assert.are.equals("AG Garb", build.itemsTab.items[newAgArmourId].title)
		end)

		it("remaps regular tree jewels and cluster jewels and rebuilds cluster subgraphs", function()
			local regSocketId, clusterSocketId, notableNodeId
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "ClusterBuild"
				src.itemsTab.itemSets[1].title = "ClusterBuild"
				src.skillsTab.skillSets[1].title = "ClusterBuild"
				src.configTab.configSets[1].title = "ClusterBuild"

				local spec = src.treeTab.specList[1]
				local regSocket = getRegularSocket(spec)
				local outerSocket = getOuterSocket(spec)
				assert.is_not_nil(regSocket)
				assert.is_not_nil(outerSocket)
				regSocketId = regSocket.id
				clusterSocketId = outerSocket.id

				local regJewel = addItem(makeSimpleJewel("Life Jewel", 7))
				local clusterJewel = addItem(makeLargeClusterJewel())
				spec:AllocNode(regSocket)
				spec:AllocNode(outerSocket)
				spec.jewels[regSocket.id] = regJewel.id
				spec.jewels[outerSocket.id] = clusterJewel.id
				spec:BuildClusterJewelGraphs()

				-- Allocate a notable inside the generated cluster subgraph
				for _, subGraph in pairs(spec.subGraphs) do
					for _, node in ipairs(subGraph.nodes) do
						if node.type == "Notable" then
							spec:AllocNode(node)
							notableNodeId = node.id
							break
						end
					end
					if notableNodeId then break end
				end
				assert.is_not_nil(notableNodeId)
			end)

			-- Target already has 2 items so imported jewel ids must be >= 3
			newBuild()
			addItem(makeSimpleArmour("Existing 1", 50))
			addItem(makeSimpleArmour("Existing 2", 60))
			runCallback("OnFrame")

			local prepared = build:PrepareLoadoutImport(sourceXML)
			local summary = build:ImportLoadouts(prepared, nil, "")
			local lo = build:GetLoadoutByName(summary.imported[1])
			assert.is_table(lo)

			local importedSpec = build.treeTab.specList[lo.specId]
			local newRegId = importedSpec.jewels[regSocketId]
			local newClusterId = importedSpec.jewels[clusterSocketId]
			assert.is_true(newRegId and newRegId > 2)
			assert.is_true(newClusterId and newClusterId > 2)
			assert.are.equals("Life Jewel", build.itemsTab.items[newRegId].title)
			assert.are.equals("Test Cluster", build.itemsTab.items[newClusterId].title)
			assert.are.equals(1, countTable(importedSpec.subGraphs))
			assert.is_not_nil(importedSpec.allocNodes[notableNodeId])
		end)
	end)

	describe("Sparse ids, older tree versions, and legacy XML", function()
		it("handles sparse set and item ids in target without collisions", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "SparseImport"
				src.itemsTab.itemSets[1].title = "SparseImport"
				src.skillsTab.skillSets[1].title = "SparseImport"
				src.configTab.configSets[1].title = "SparseImport"
				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Sparse Armour", 75)), 1)
			end)

			newBuild()
			build:NewLoadout("A")
			build:NewLoadout("B")
			addItem(makeSimpleArmour("Item 1", 40))
			addItem(makeSimpleArmour("Item 2", 50))
			addItem(makeSimpleArmour("Item 3", 60))
			-- Leave holes at id 2 in items and all three sparse set maps
			build.itemsTab:DeleteItem(build.itemsTab.items[2])
			build.itemsTab:DeleteItemSet(2, 2)
			build.skillsTab:DeleteSkillSet(2, 2)
			build.configTab:DeleteConfigSet(2, 2)
			runCallback("OnFrame")

			local prepared = build:PrepareLoadoutImport(sourceXML)
			local summary = build:ImportLoadouts(prepared, nil, "")
			local lo = build:GetLoadoutByName(summary.imported[1])
			assert.is_table(lo)

			-- Reuses hole id 2 without overwriting id 1 or id 3
			assert.are.equals(2, lo.itemSetId)
			assert.are.equals(2, lo.skillSetId)
			assert.are.equals(2, lo.configSetId)
			assert.are.equals("B", build.itemsTab.itemSets[3].title)
			assert.are.equals("B", build.skillsTab.skillSets[3].title)
			assert.are.equals("B", build.configTab.configSets[3].title)
			local equippedId = build.itemsTab.itemSets[lo.itemSetId]["Body Armour"].selItemId
			assert.are.equals(2, equippedId)
			assert.are.equals("Sparse Armour", build.itemsTab.items[2].title)
			assert.are.equals("Item 3", build.itemsTab.items[3].title)
		end)

		it("imports a spec on an older tree version via link tag and preserves its treeVersion", function()
			local sourceXML = buildSourceXML(function(src)
				local oldSpec = new("PassiveSpec"):PassiveSpec(src, "3_24")
				oldSpec.title = "LegacyTree"
				src.treeTab.specList[1] = oldSpec
				src.itemsTab.itemSets[1].title = "Default"
				src.skillsTab.skillSets[1].title = "Default"
				src.configTab.configSets[1].title = "Default"
			end)

			newBuild()
			runCallback("OnFrame")
			local prepared = build:PrepareLoadoutImport(sourceXML)
			assert.are.equals(1, #prepared.loadouts)
			assert.are.equals("3_24", prepared.loadouts[1].treeVersion)

			local summary = build:ImportLoadouts(prepared, nil, "Old - ")
			assert.are.equals(1, #summary.imported)
			assert.are.equals("Old - LegacyTree {i001}", summary.imported[1])

			local lo = build:GetLoadoutByName(summary.imported[1])
			assert.is_table(lo)
			local importedSpec = build.treeTab.specList[lo.specId]
			assert.are.equals("3_24", importedSpec.treeVersion)
			-- Stored spec.title must NOT have "[3." baked in
			assert.is_nil(importedSpec.title:find("[3.", 1, true))
			assert.are.equals("Old - LegacyTree {i001}", importedSpec.title)
			-- TreeTab dropdown shows the version prefix exactly once
			local specListEntry = build.treeTab:GetSpecList()[lo.specId]
			assert.are.equals("[3.24] Old - LegacyTree {i001}", specListEntry)

			build:SetActiveLoadout(lo)
			assert.are.equals(lo.specId, build.treeTab.activeSpec)
			assert.are.equals("3_24", build.spec.treeVersion)
		end)

		it("synthesizes default empty sets when source XML omits Config, Items or Skills sections", function()
			local omitConfigXML = [[<?xml version="1.0" encoding="UTF-8"?>
<PathOfBuilding>
	<Tree><Spec title="Default" treeVersion="]] .. latestTreeVersion .. [[" classId="0" ascendClassId="0" nodes="1"/></Tree>
	<Items/>
	<Skills/>
</PathOfBuilding>]]

			local treeOnlySectionsXML = [[<?xml version="1.0" encoding="UTF-8"?>
<PathOfBuilding>
	<Tree><Spec title="Minimal" treeVersion="]] .. latestTreeVersion .. [[" classId="0" ascendClassId="0" nodes="1"/></Tree>
</PathOfBuilding>]]

			newBuild()
			runCallback("OnFrame")
			local p1, err1 = build:PrepareLoadoutImport(omitConfigXML)
			assert.is_nil(err1)
			assert.are.equals(1, #p1.loadouts)
			local s1 = build:ImportLoadouts(p1, nil, "NoCfg - ")
			assert.are.same({ "NoCfg - Default" }, s1.imported)
			assert.is_table(build:GetLoadoutByName("NoCfg - Default"))

			local p2, err2 = build:PrepareLoadoutImport(treeOnlySectionsXML)
			assert.is_nil(err2)
			assert.are.equals(1, #p2.loadouts)
			local s2 = build:ImportLoadouts(p2, nil, "")
			assert.are.equals(1, #s2.imported)
			assert.is_table(build:GetLoadoutByName(s2.imported[1]))
		end)

		it("normalizes legacy XML shapes and specs without treeVersion", function()
			local legacyXML = [[<?xml version="1.0" encoding="UTF-8"?>
<PathOfBuilding>
	<Build level="70" className="Witch" ascendClassName="None"/>
	<Spec title="OldFormat" classId="3" ascendClassId="0" nodes="54447"/>
	<Items>
		<Item id="1">
Rarity: RARE
Legacy Chest
Astral Plate
Implicits: 0
+65 to maximum Life
		</Item>
		<Slot name="Body Armour" itemId="1"/>
	</Items>
	<Skills>
		<Skill enabled="true">
			<Gem nameSpec="Fireball" level="20" quality="0" enabled="true"/>
		</Skill>
	</Skills>
	<Config>
		<Input name="usePowerCharges" boolean="true"/>
	</Config>
</PathOfBuilding>]]

			newBuild()
			runCallback("OnFrame")
			local prepared, err = build:PrepareLoadoutImport(legacyXML)
			assert.is_nil(err)
			assert.are.equals(1, #prepared.loadouts)
			assert.are.equals(defaultTreeVersion, prepared.loadouts[1].treeVersion)

			local summary = build:ImportLoadouts(prepared, nil, "Leg - ")
			local lo = build:GetLoadoutByName(summary.imported[1])
			assert.is_table(lo)
			assert.are.equals(defaultTreeVersion, build.treeTab.specList[lo.specId].treeVersion)
			assert.is_true(build.configTab.configSets[lo.configSetId].input.usePowerCharges)
			local equippedId = build.itemsTab.itemSets[lo.itemSetId]["Body Armour"].selItemId
			assert.are.equals("Legacy Chest", build.itemsTab.items[equippedId].title)
			assert.are.equals("Fireball", build.skillsTab.skillSets[lo.skillSetId].socketGroupList[1].gemList[1].nameSpec)
		end)
	end)

	describe("Invalid input and state preservation", function()
		it("leaves the build unchanged on invalid XML, JSON, missing root, unknown tree version, or zero loadouts", function()
			newBuild()
			build:NewLoadout("KeepMe")
			build.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Keep Plate", 88)), 2)
			runCallback("OnFrame")
			local beforeXML = build:SaveDB("before")

			local badInputs = {
				"",
				"not xml at all",
				'{"class":"Witch","level":90}',
				"<PathOfBuilding><Tree><Spec>",
				"<OtherRoot><Tree/></OtherRoot>",
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="9_99"/></Tree><Items/><Skills/><Config/></PathOfBuilding>',
				'<PathOfBuilding><Tree><Spec title="OnlyTree" treeVersion="' .. latestTreeVersion .. '"/></Tree><Items><ItemSet id="1" title="A"/><ItemSet id="2" title="B"/></Items><Skills><SkillSet id="1" title="A"/><SkillSet id="2" title="B"/></Skills><Config><ConfigSet id="1" title="A"/><ConfigSet id="2" title="B"/></Config></PathOfBuilding>',
			}

			for _, input in ipairs(badInputs) do
				local prepared, err = build:PrepareLoadoutImport(input)
				assert.is_nil(prepared)
				assert.is_string(err)
				assert.are.equals(beforeXML, build:SaveDB("after"))
			end
		end)

		it("ignores invalid items that no loadout references but rejects referenced ones", function()
			newBuild()
			runCallback("OnFrame")
			local tv = latestTreeVersion
			local function xml(slotItemId)
				return '<PathOfBuilding><Tree><Spec title="A" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" nodes="1"/></Tree><Items><Item id="1"/><Item id="2">   </Item><Item id="x">junk</Item><ItemSet id="1" title="A"><Slot name="Body Armour" itemId="' .. slotItemId .. '"/></ItemSet></Items><Skills/><Config/></PathOfBuilding>'
			end
			local prepared, err = build:PrepareLoadoutImport(xml(0))
			assert.is_nil(err)
			assert.are.equals(1, #prepared.loadouts)
			for _, id in ipairs({ 1, 2 }) do
				prepared, err = build:PrepareLoadoutImport(xml(id))
				assert.is_nil(prepared)
				assert.is_string(err)
			end
		end)

		it("rejects invalid items referenced through minion item sets", function()
			newBuild()
			runCallback("OnFrame")
			local tv = latestTreeVersion
			local xml = '<PathOfBuilding><Tree><Spec title="A" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" nodes="1"/></Tree><Items><Item id="1"/><ItemSet id="1" title="A"/><ItemSet id="2" title="Guardian"><Slot name="Body Armour" itemId="1"/></ItemSet></Items><Skills><SkillSet id="1" title="A"><Skill enabled="true"><Gem nameSpec="Animate Guardian" skillMinionItemSet="2"/></Skill></SkillSet></Skills><Config/></PathOfBuilding>'
			local prepared, err = build:PrepareLoadoutImport(xml)
			assert.is_nil(prepared)
			assert.is_string(err)
		end)

		it("rejects malformed Spec, Item, Slot, Gem and Config nodes without mutating the build", function()
			newBuild()
			build:NewLoadout("KeepMe")
			runCallback("OnFrame")
			local beforeXML = build:SaveDB("before")
			local tv = latestTreeVersion

			local malformedCases = {
				-- Non-numeric classId
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="abc" ascendClassId="0" nodes="1"/></Tree><Items/><Skills/><Config/></PathOfBuilding>',
				-- Out-of-range classId
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="99" ascendClassId="0" nodes="1"/></Tree><Items/><Skills/><Config/></PathOfBuilding>',
				-- Non-numeric ascendClassId
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="0" ascendClassId="xyz" nodes="1"/></Tree><Items/><Skills/><Config/></PathOfBuilding>',
				-- Non-numeric secondaryAscendClassId
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" secondaryAscendClassId="xyz" nodes="1"/></Tree><Items/><Skills/><Config/></PathOfBuilding>',
				-- Empty <URL/> without text
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '"><URL/></Spec></Tree><Items/><Skills/><Config/></PathOfBuilding>',
				-- <Override> missing nodeId
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" nodes="1"><Overrides><Override dn="x"/></Overrides></Spec></Tree><Items/><Skills/><Config/></PathOfBuilding>',
				-- <Override> missing dn
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" nodes="1"><Overrides><Override nodeId="1"/></Overrides></Spec></Tree><Items/><Skills/><Config/></PathOfBuilding>',
				-- Non-numeric Socket@nodeId / Socket@itemId
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" nodes="1"><Sockets><Socket nodeId="abc" itemId="1"/></Sockets></Spec></Tree><Items/><Skills/><Config/></PathOfBuilding>',
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" nodes="1"><Sockets><Socket nodeId="1" itemId="abc"/></Sockets></Spec></Tree><Items/><Skills/><Config/></PathOfBuilding>',
				-- <Item> missing raw text
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" nodes="1"/></Tree><Items><Item id="1"/><ItemSet id="1" title="Bad"><Slot name="Body Armour" itemId="1"/></ItemSet></Items><Skills/><Config/></PathOfBuilding>',
				-- <Slot> missing name / non-numeric itemId
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" nodes="1"/></Tree><Items><ItemSet id="1" title="Bad"><Slot itemId="1"/></ItemSet></Items><Skills/><Config/></PathOfBuilding>',
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" nodes="1"/></Tree><Items><ItemSet id="1" title="Bad"><Slot name="Body Armour" itemId="abc"/></ItemSet></Items><Skills/><Config/></PathOfBuilding>',
				-- <Gem> non-numeric skillMinionItemSet
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" nodes="1"/></Tree><Items/><Skills><SkillSet id="1" title="Bad"><Skill enabled="true"><Gem nameSpec="Animate Guardian" skillMinionItemSet="abc"/></Skill></SkillSet></Items><Config/></PathOfBuilding>',
				-- <Input> non-numeric number
				'<PathOfBuilding><Tree><Spec title="Bad" treeVersion="' .. tv .. '" classId="0" ascendClassId="0" nodes="1"/></Tree><Items/><Skills/><Config><ConfigSet id="1" title="Bad"><Input name="enemyLevel" number="abc"/></ConfigSet></Config></PathOfBuilding>',
			}

			for _, xml in ipairs(malformedCases) do
				local prepared, err = build:PrepareLoadoutImport(xml)
				assert.is_nil(prepared)
				assert.is_string(err)
				assert.are.equals(beforeXML, build:SaveDB("after"))
			end
		end)

		it("rolls back cleanly without mutating the build if spec staging fails in ImportLoadouts", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Staged"
				src.itemsTab.itemSets[1].title = "Staged"
				src.skillsTab.skillSets[1].title = "Staged"
				src.configTab.configSets[1].title = "Staged"
				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Staged Armour", 95)), 1)
			end)

			-- Target relies on single-set fallback in items (would be retitled if commit started)
			newBuild()
			local spec2 = new("PassiveSpec"):PassiveSpec(build, latestTreeVersion)
			spec2.title = "FallbackSpec"
			table.insert(build.treeTab.specList, spec2)
			build.skillsTab:NewSkillSet(nil, "FallbackSpec")
			build.configTab:NewConfigSet(nil, "FallbackSpec")
			build:SyncLoadouts()
			runCallback("OnFrame")
			local beforeXML = build:SaveDB("beforeStageFail")

			local prepared = build:PrepareLoadoutImport(sourceXML)
			assert.is_true(prepared.retitleInfo.willRetitle)
			-- Tamper with the spec node after Prepare to exercise ImportLoadouts staging rollback
			prepared._source.specNodes[1].attrib.classId = "99"

			local summary, err = build:ImportLoadouts(prepared, nil, "")
			assert.is_nil(summary)
			assert.is_string(err)
			assert.are.equals(beforeXML, build:SaveDB("afterStageFail"))
			assert.are.equals(0, #build.itemsTab.itemOrderList)
			assert.are.equals(0, countTable(build.itemsTab.items))
		end)

		it("preserves unrelated build settings, tab-wide settings, and undo history", function()
			local sourceXML = buildSourceXML(function(src)
				src.characterLevel = 95
				src.notesTab.controls.edit.buf = "Source notes"
				src.itemsTab.showStatDifferences = false
				src.skillsTab.defaultGemQuality = 20
				src.skillsTab.sortGemsByDPS = false
				src.treeTab.specList[1].title = "Other"
				src.itemsTab.itemSets[1].title = "Other"
				src.skillsTab.skillSets[1].title = "Other"
				src.configTab.configSets[1].title = "Other"
			end)

			newBuild()
			build.characterLevel = 72
			build.notesTab.controls.edit.buf = "Target notes"
			build.itemsTab.showStatDifferences = true
			build.skillsTab.defaultGemQuality = 5
			build.skillsTab.sortGemsByDPS = true
			runCallback("OnFrame")

			local itemsUndoBefore = #build.itemsTab.undo
			local skillsUndoBefore = #build.skillsTab.undo
			local configUndoBefore = #build.configTab.undo

			local prepared = build:PrepareLoadoutImport(sourceXML)
			build:ImportLoadouts(prepared, nil, "")

			assert.are.equals(72, build.characterLevel)
			assert.are.equals("Target notes", build.notesTab.controls.edit.buf)
			assert.is_true(build.itemsTab.showStatDifferences)
			assert.are.equals(5, build.skillsTab.defaultGemQuality)
			assert.is_true(build.skillsTab.sortGemsByDPS)
			-- Undo stacks grew instead of being reset
			assert.are.equals(itemsUndoBefore + 1, #build.itemsTab.undo)
			assert.are.equals(skillsUndoBefore + 1, #build.skillsTab.undo)
			assert.are.equals(configUndoBefore + 1, #build.configTab.undo)
		end)
	end)

	describe("Prefix sanitization, pattern safety, and edge cases", function()
		it("sanitizes braces in prefix so Act {1} - does not hijack Target {1} on plain or linked imports", function()
			local plainXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Maps"
				src.itemsTab.itemSets[1].title = "Maps"
				src.skillsTab.skillSets[1].title = "Maps"
				src.configTab.configSets[1].title = "Maps"
			end)
			local linkedXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Boss {9}"
				src.itemsTab.itemSets[1].title = "Boss {9}"
				src.skillsTab.skillSets[1].title = "Boss {9}"
				src.configTab.configSets[1].title = "Boss {9}"
			end)

			assert.are.equals("Act 1 - ", build:SanitizeLoadoutImportPrefix("Act {1} - "))

			newBuild()
			build:NewLoadout("Target {1}")
			runCallback("OnFrame")
			local targetBefore = build:GetLoadoutByName("Target {1}")

			-- Plain import with brace-containing prefix
			local p1 = build:PrepareLoadoutImport(plainXML)
			local s1 = build:ImportLoadouts(p1, nil, "Act {1} - ")
			assert.are.same({ "Act 1 - Maps" }, s1.imported)
			assert.are.same(targetBefore, build:GetLoadoutByName("Target {1}"))
			local lo1 = build:GetLoadoutByName("Act 1 - Maps")
			assert.is_table(lo1)
			assert.are.equals("Act 1 - Maps", build.treeTab.specList[lo1.specId].title)

			-- Linked import with brace-containing prefix (must have only one {...} group)
			local p2 = build:PrepareLoadoutImport(linkedXML)
			local s2 = build:ImportLoadouts(p2, nil, "Act {1} - ")
			assert.are.same({ "Act 1 - Boss {i001}" }, s2.imported)
			assert.are.same(targetBefore, build:GetLoadoutByName("Target {1}"))
			local lo2 = build:GetLoadoutByName("Act 1 - Boss {i001}")
			assert.is_table(lo2)
			assert.are.equals("Act 1 - Boss {i001}", build.treeTab.specList[lo2.specId].title)
		end)

		it("handles Lua pattern-special characters and stray braces in titles and prefixes", function()
			local specialTitle = "100% (Crit) [T16] +1 -2 . * ? ^ $"
			local specialPrefix = "% [ ] ( ) . - + * ? ^ $ "
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = specialTitle
				src.itemsTab.itemSets[1].title = specialTitle
				src.skillsTab.skillSets[1].title = specialTitle
				src.configTab.configSets[1].title = specialTitle
			end)

			newBuild()
			runCallback("OnFrame")
			local prepared = build:PrepareLoadoutImport(sourceXML)
			local s1 = build:ImportLoadouts(prepared, nil, specialPrefix)
			local expected1 = specialPrefix .. specialTitle
			assert.are.same({ expected1 }, s1.imported)
			assert.is_table(build:GetLoadoutByName(expected1))

			-- Uniqueness suffixing still works on collision
			local s2 = build:ImportLoadouts(prepared, nil, specialPrefix)
			local expected2 = expected1 .. " (2)"
			assert.are.same({ expected2 }, s2.imported)
			assert.is_table(build:GetLoadoutByName(expected2))

			-- Source title carrying stray non-tag braces has them removed
			local strayXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Stray {bad!} {5}"
				src.itemsTab.itemSets[1].title = "Stray {5}"
				src.skillsTab.skillSets[1].title = "Stray {5}"
				src.configTab.configSets[1].title = "Stray {5}"
			end)
			local p3 = build:PrepareLoadoutImport(strayXML)
			local s3 = build:ImportLoadouts(p3, nil, "")
			assert.are.equals("Stray bad! {i001}", s3.imported[1])
			local lo3 = build:GetLoadoutByName(s3.imported[1])
			assert.is_table(lo3)
			local specTitle3 = build.treeTab.specList[lo3.specId].title
			local braceGroups = 0
			for _ in specTitle3:gmatch("%{[^}]+%}") do braceGroups = braceGroups + 1 end
			assert.are.equals(1, braceGroups)
		end)

		it("handles fixed-point cascade in LinkifyExistingLoadouts and keeps active loadout selected in dropdown", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "New"
				src.itemsTab.itemSets[1].title = "New"
				src.skillsTab.skillSets[1].title = "New"
				src.configTab.configSets[1].title = "New"
			end)

			-- Case A: 1 item set "Default", 2 skill/config sets ("Default", "Maps"), specs "Default" & "Maps"
			newBuild()
			local specMaps = new("PassiveSpec"):PassiveSpec(build, latestTreeVersion)
			specMaps.title = "Maps"
			table.insert(build.treeTab.specList, specMaps)
			build.skillsTab:NewSkillSet(nil, "Maps")
			build.configTab:NewConfigSet(nil, "Maps")
			build:SyncLoadouts()
			-- Activate "Maps" so the active loadout itself gets retitled by LinkifyExistingLoadouts
			build:SetActiveLoadout(build:GetLoadoutByName("Maps"))
			runCallback("OnFrame")

			local before = resolveTarget(build)
			assert.are.equals(2, #before.loadouts)
			local beforeMap = { }
			for _, lo in ipairs(before.loadouts) do
				beforeMap[lo.specId] = { lo.specId, lo.itemSetId, lo.skillSetId, lo.configSetId }
			end

			local prepared = build:PrepareLoadoutImport(sourceXML)
			build:ImportLoadouts(prepared, nil, "")

			local after = resolveTarget(build)
			assert.are.equals(3, #after.loadouts)
			local afterMap = { }
			for _, lo in ipairs(after.loadouts) do
				afterMap[lo.specId] = { lo.specId, lo.itemSetId, lo.skillSetId, lo.configSetId }
			end
			for specId, expected in pairs(beforeMap) do
				assert.are.same(expected, afterMap[specId])
			end

			-- Active loadout sets and dropdown selection stayed on the retitled "Maps" loadout
			assert.are.equals(2, build.treeTab.activeSpec)
			assert.are.equals(1, build.itemsTab.activeItemSetId)
			assert.are.equals(2, build.skillsTab.activeSkillSetId)
			assert.are.equals(2, build.configTab.activeConfigSetId)
			assert.is_true(build.controls.buildLoadouts.selIndex > 1)
			assert.are.equals(build.treeTab.specList[2].title, build.controls.buildLoadouts:GetSelValue())

			-- Case B: 1 item set "Gear {1}", 2 skill/config sets ("Skills {1}", "Plain"), specs "Linked {1}" & "Plain"
			newBuild()
			build.itemsTab.itemSets[1].title = "Gear {1}"
			build.skillsTab.skillSets[1].title = "Skills {1}"
			build.configTab.configSets[1].title = "Cfg {1}"
			build.treeTab.specList[1].title = "Linked {1}"
			local specPlain = new("PassiveSpec"):PassiveSpec(build, latestTreeVersion)
			specPlain.title = "Plain"
			table.insert(build.treeTab.specList, specPlain)
			build.skillsTab:NewSkillSet(nil, "Plain")
			build.configTab:NewConfigSet(nil, "Plain")
			build:SyncLoadouts()
			runCallback("OnFrame")

			before = resolveTarget(build)
			assert.are.equals(2, #before.loadouts)
			beforeMap = { }
			for _, lo in ipairs(before.loadouts) do
				beforeMap[lo.specId] = { lo.specId, lo.itemSetId, lo.skillSetId, lo.configSetId }
			end

			prepared = build:PrepareLoadoutImport(sourceXML)
			build:ImportLoadouts(prepared, nil, "")
			after = resolveTarget(build)
			assert.are.equals(3, #after.loadouts)
			afterMap = { }
			for _, lo in ipairs(after.loadouts) do
				afterMap[lo.specId] = { lo.specId, lo.itemSetId, lo.skillSetId, lo.configSetId }
			end
			for specId, expected in pairs(beforeMap) do
				assert.are.same(expected, afterMap[specId])
			end
		end)

		it("handles dangling Slot@itemId, Socket@itemId, and skillMinionItemSet references safely", function()
			local xml = [[<?xml version="1.0" encoding="UTF-8"?>
<PathOfBuilding>
	<Tree>
		<Spec title="Dangling" treeVersion="]] .. latestTreeVersion .. [[" classId="0" ascendClassId="0" nodes="1">
			<Sockets>
				<Socket nodeId="26725" itemId="999"/>
			</Sockets>
		</Spec>
	</Tree>
	<Items>
		<ItemSet id="1" title="Dangling">
			<Slot name="Body Armour" itemId="999"/>
		</ItemSet>
	</Items>
	<Skills>
		<SkillSet id="1" title="Dangling">
			<Skill enabled="true">
				<Gem nameSpec="Animate Guardian" level="20" quality="0" enabled="true" skillMinionItemSet="999" skillMinionItemSetCalcs="999"/>
			</Skill>
		</SkillSet>
	</Skills>
	<Config>
		<ConfigSet id="1" title="Dangling"/>
	</Config>
</PathOfBuilding>]]

			newBuild()
			runCallback("OnFrame")
			local prepared, err = build:PrepareLoadoutImport(xml)
			assert.is_nil(err)
			local summary = build:ImportLoadouts(prepared, nil, "")
			local lo = build:GetLoadoutByName(summary.imported[1])
			assert.is_table(lo)
			assert.are.equals(0, build.itemsTab.itemSets[lo.itemSetId]["Body Armour"].selItemId)
			assert.is_nil(build.treeTab.specList[lo.specId].jewels[26725])
			local gem = build.skillsTab.skillSets[lo.skillSetId].socketGroupList[1].gemList[1]
			assert.is_nil(gem.skillMinionItemSet)
			assert.is_nil(gem.skillMinionItemSetCalcs)
		end)

		it("imports identical items as distinct copies without deduplicating", function()
			local raw = makeSimpleArmour("Identical Plate", 80)
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Dup"
				src.itemsTab.itemSets[1].title = "Dup"
				src.skillsTab.skillSets[1].title = "Dup"
				src.configTab.configSets[1].title = "Dup"
				src.itemsTab:EquipItemInSet(addItem(raw), 1)
			end)

			newBuild()
			build.itemsTab:EquipItemInSet(addItem(raw), 1)
			runCallback("OnFrame")
			assert.are.equals(1, #build.itemsTab.itemOrderList)

			local prepared = build:PrepareLoadoutImport(sourceXML)
			build:ImportLoadouts(prepared, nil, "")
			assert.are.equals(2, #build.itemsTab.itemOrderList)
			local lo = build:GetLoadoutByName("Dup")
			assert.are.equals(2, build.itemsTab.itemSets[lo.itemSetId]["Body Armour"].selItemId)
			assert.are.equals(1, build.itemsTab.itemSets[1]["Body Armour"].selItemId)
		end)
	end)

	describe("Link id collision avoidance", function()
		it("skips existing i001/t001 ids in the target build", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Linked {1}"
				src.itemsTab.itemSets[1].title = "Linked {1}"
				src.skillsTab.skillSets[1].title = "Linked {1}"
				src.configTab.configSets[1].title = "Linked {1}"
			end)

			newBuild()
			-- Target already uses {t001} and {i001}, plus a plain fallback spec "Act 2"
			build:NewLoadout("KeepT {t001}")
			build:NewLoadout("KeepI {i001}")
			-- Delete item sets 2 and 3 so target relies on single-set fallback in items
			build.itemsTab:DeleteItemSet(3, 3)
			build.itemsTab:DeleteItemSet(2, 2)
			build.itemsTab:SetActiveItemSet(1, true)
			local fallbackSpec = new("PassiveSpec"):PassiveSpec(build, latestTreeVersion)
			fallbackSpec.title = "Act 2"
			table.insert(build.treeTab.specList, fallbackSpec)
			build.skillsTab:NewSkillSet(nil, "Act 2")
			build.configTab:NewConfigSet(nil, "Act 2")
			build:SyncLoadouts()
			runCallback("OnFrame")

			local prepared = build:PrepareLoadoutImport(sourceXML)
			assert.is_true(prepared.retitleInfo.willRetitle)
			local summary = build:ImportLoadouts(prepared, nil, "Imp - ")

			-- Imported link id skipped i001 -> i002
			assert.are.equals("Imp - Linked {i002}", summary.imported[1])
			-- Target's plain fallback spec skipped t001 -> got a fresh t002+ id
			local act2Title = build.treeTab.specList[4].title
			assert.is_not_nil(act2Title:match("%{t%d+%}$"))
			assert.is_nil(act2Title:match("%{t001%}$"))
			-- Existing KeepT {t001} and KeepI {i001} still resolve cleanly
			assert.is_table(build:GetLoadoutByName("KeepT {t001}"))
			assert.is_table(build:GetLoadoutByName("KeepI {i001}"))
			assert.is_table(build:GetLoadoutByName("Imp - Linked {i002}"))
		end)

		it("advances to non-substring higher tiers once i001..i999 are exhausted", function()
			local sourceXML = buildSourceXML(function(src)
				src.treeTab.specList[1].title = "Overflow {1,2}"
				src.itemsTab.itemSets[1].title = "Gear A {1}"
				src.itemsTab:NewItemSet(nil, "Gear B {2}")
				src.skillsTab.skillSets[1].title = "Skills {1,2}"
				src.configTab.configSets[1].title = "Cfg {1,2}"
			end)

			newBuild()
			-- Occupy all tier-0 ids i001..i999 in a target item set title
			local allTier0 = { }
			for n = 1, 999 do
				table.insert(allTier0, string.format("i%03d", n))
			end
			build.itemsTab:NewItemSet(nil, "Full {" .. table.concat(allTier0, ",") .. "}")
			runCallback("OnFrame")

			local prepared = build:PrepareLoadoutImport(sourceXML)
			local summary = build:ImportLoadouts(prepared, nil, "")
			assert.are.same({ "Overflow {ix001}", "Overflow {ix002}" }, summary.imported)
			assert.is_table(build:GetLoadoutByName("Overflow {ix001}"))
			assert.is_table(build:GetLoadoutByName("Overflow {ix002}"))
		end)
	end)

	describe("Calculation parity", function()
		it("produces identical Life and TotalDPS for an imported loadout with matching build-level settings", function()
			local sourceLife, sourceDPS
			local sourceXML = buildSourceXML(function(src)
				src.characterLevelAutoMode = false
				src.characterLevel = 80
				src.treeTab.specList[1].title = "Slam"
				src.itemsTab.itemSets[1].title = "Slam"
				src.skillsTab.skillSets[1].title = "Slam"
				src.configTab.configSets[1].title = "Slam"

				-- Allocate Marauder class + a socketed life jewel so tree, items, skills & config all contribute
				local spec = src.treeTab.specList[1]
				spec:SelectClass(1)
				local regSocket = getRegularSocket(spec)
				local jewel = addItem(makeSimpleJewel("Slam Jewel", 7))
				spec:AllocNode(regSocket)
				spec.jewels[regSocket.id] = jewel.id

				src.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Slam Plate", 115)), 1)
				src.itemsTab:EquipItemInSet(addItem(makeSimpleWeapon("Slam Axe", 120)), 1)
				src.skillsTab:PasteSocketGroup("Ground Slam 20/20  1\nBrutality Support 20/0  1")
				src.configTab.configSets[1].input.useFrenzyCharges = true
				src.configTab:BuildModList()
				src.buildFlag = true
				runCallback("OnFrame")
				sourceLife = src.calcsTab.mainOutput.Life
				sourceDPS = src.calcsTab.mainOutput.TotalDPS
			end)

			assert.is_true(sourceLife and sourceLife > 0)
			assert.is_true(sourceDPS and sourceDPS > 0)

			newBuild()
			build.characterLevelAutoMode = false
			build.characterLevel = 80
			build.itemsTab:EquipItemInSet(addItem(makeSimpleArmour("Different Target Plate", 10)), 1)
			runCallback("OnFrame")

			local prepared = build:PrepareLoadoutImport(sourceXML)
			local summary = build:ImportLoadouts(prepared, nil, "Imported - ")
			local lo = build:GetLoadoutByName(summary.imported[1])
			assert.is_table(lo)

			build:SetActiveLoadout(lo)
			build.mainSocketGroup = 1
			build.buildFlag = true
			runCallback("OnFrame")

			assert.are.equals(sourceLife, build.calcsTab.mainOutput.Life)
			assert.are.equals(sourceDPS, build.calcsTab.mainOutput.TotalDPS)
		end)
	end)
end)
