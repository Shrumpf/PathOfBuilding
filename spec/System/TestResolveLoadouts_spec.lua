local ResolveLoadouts = LoadModule("Modules/ResolveLoadouts")

describe("TestResolveLoadouts", function()
	local latest = latestTreeVersion
	local older
	for _, version in ipairs(treeVersionList) do
		if version ~= latest then older = version end
	end

	-- titles: array of set titles, set ids are the array indexes
	local function sets(titles)
		local map, order = { }, { }
		for id, title in ipairs(titles) do
			map[id] = { title = title }
			order[id] = id
		end
		return map, order
	end

	local function resolve(specTitles, itemTitles, skillTitles, configTitles)
		local specs = { }
		for i, title in ipairs(specTitles) do
			specs[i] = { title = title, treeVersion = latest }
		end
		local itemSets, itemOrder = sets(itemTitles)
		local skillSets, skillOrder = sets(skillTitles)
		local configSets, configOrder = sets(configTitles)
		return ResolveLoadouts(specs, itemSets, itemOrder, skillSets, skillOrder, configSets, configOrder)
	end

	it("returns nothing for empty input", function()
		local result = ResolveLoadouts({ }, { }, { }, { }, { }, { }, { })
		assert.are.same({ }, result.loadouts)
		assert.are.same({ }, result.dropdown)
		assert.is_false(result.oneItem)
	end)

	describe("exact title match", function()
		it("matches specs with sets of the same title", function()
			local result = resolve({ "A", "B" }, { "A", "B" }, { "B", "A" }, { "A", "B" })
			assert.are.equals(2, #result.loadouts)
			assert.are.same({ "A", "B" }, result.dropdown)
			local a, b = result.loadouts[1], result.loadouts[2]
			assert.are.same({ 1, 1, 2, 1 }, { a.specId, a.itemSetId, a.skillSetId, a.configSetId })
			assert.are.same({ 2, 2, 1, 2 }, { b.specId, b.itemSetId, b.skillSetId, b.configSetId })
			assert.is_nil(a.linkId)
			assert.are.same({ 1, 2 }, result.plainSpecIds)
		end)

		it("resolves duplicate plain titles to the first set in the order list", function()
			local sets = { [1] = { title = "X" }, [2] = { title = "A" }, [3] = { title = "A" } }
			local result = ResolveLoadouts({ { title = "A", treeVersion = latest } }, sets, { 3, 2, 1 }, sets, { 2, 3, 1 }, sets, { 1, 2, 3 })
			local l = result.loadouts[1]
			assert.are.same({ 3, 2, 2 }, { l.itemSetId, l.skillSetId, l.configSetId })
		end)

		it("does not create a loadout when one category is missing", function()
			local result = resolve({ "A", "B" }, { "A", "B" }, { "A", "B" }, { "A", "X" })
			assert.are.same({ "A" }, result.dropdown)
			assert.are.same({ 1 }, result.plainSpecIds)
		end)

		it("defaults missing titles to Default", function()
			local result = ResolveLoadouts({ { treeVersion = latest } }, { [1] = { }, [2] = { title = "x" } }, { 1, 2 },
				{ [1] = { }, [2] = { title = "x" } }, { 1, 2 }, { [1] = { }, [2] = { title = "x" } }, { 1, 2 })
			assert.are.same({ "Default" }, result.dropdown)
		end)

		it("works with sparse set ids", function()
			local result = ResolveLoadouts({ { title = "A", treeVersion = latest } },
				{ [3] = { title = "A" }, [7] = { title = "B" } }, { 3, 7 },
				{ [2] = { title = "A" }, [5] = { title = "B" } }, { 2, 5 },
				{ [4] = { title = "A" }, [9] = { title = "B" } }, { 4, 9 })
			local l = result.loadouts[1]
			assert.are.same({ 1, 3, 2, 4 }, { l.specId, l.itemSetId, l.skillSetId, l.configSetId })
		end)
	end)

	describe("non-latest tree version", function()
		it("requires the version prefix in the set titles", function()
			assert.is_truthy(older)
			local display = treeVersions[older].display
			local specs = { { title = "A", treeVersion = older } }
			local plain = ResolveLoadouts(specs, { [1] = { title = "A" }, [2] = { title = "B" } }, { 1, 2 },
				{ [1] = { title = "A" }, [2] = { title = "B" } }, { 1, 2 }, { [1] = { title = "A" }, [2] = { title = "B" } }, { 1, 2 })
			assert.are.equals(0, #plain.loadouts)
			local prefix = "[" .. display .. "] A"
			local prefixed = ResolveLoadouts(specs, { [1] = { title = prefix }, [2] = { title = "B" } }, { 1, 2 },
				{ [1] = { title = prefix }, [2] = { title = "B" } }, { 1, 2 }, { [1] = { title = prefix }, [2] = { title = "B" } }, { 1, 2 })
			assert.are.same({ prefix }, prefixed.dropdown)
			assert.are.equals(prefix, prefixed.loadouts[1].name)
		end)

		it("treats a missing treeVersion as the default tree version", function()
			local s = { [1] = { title = "A" }, [2] = { title = "B" } }
			local versions = { ["1_0"] = { display = "1.0" }, ["2_0"] = { display = "2.0" } }
			local result = ResolveLoadouts({ { title = "A" } }, s, { 1, 2 }, s, { 1, 2 }, s, { 1, 2 }, "2_0", versions, "1_0")
			assert.are.equals(0, #result.loadouts)
			assert.are.same({ "[1.0] A" }, result.titles.tree)
			-- the default being the latest version means no prefix
			local latestResult = ResolveLoadouts({ { title = "A" } }, s, { 1, 2 }, s, { 1, 2 }, s, { 1, 2 }, "2_0", versions, "2_0")
			assert.are.same({ "A" }, latestResult.dropdown)
			-- global default
			local globalResult = ResolveLoadouts({ { title = "A" } }, s, { 1, 2 }, s, { 1, 2 }, s, { 1, 2 })
			assert.are.same({ (defaultTreeVersion ~= latest and ("[" .. treeVersions[defaultTreeVersion].display .. "] ") or "") .. "A" }, globalResult.titles.tree)
		end)

		it("uses the raw version string for a version missing from the versions table", function()
			local specs = { { title = "A", treeVersion = "9_9" } }
			local s = { [1] = { title = "[9_9] A" }, [2] = { title = "B" } }
			local result = ResolveLoadouts(specs, s, { 1, 2 }, s, { 1, 2 }, s, { 1, 2 }, "2_0", { ["2_0"] = { display = "2.0" } })
			assert.are.same({ "[9_9] A" }, result.dropdown)
		end)

		it("uses a custom versions table for the prefix", function()
			local specs = { { title = "A", treeVersion = "1_0" } }
			local s = { [1] = { title = "[One] A" }, [2] = { title = "B" } }
			local result = ResolveLoadouts(specs, s, { 1, 2 }, s, { 1, 2 }, s, { 1, 2 }, "2_0", { ["1_0"] = { display = "One" } })
			assert.are.same({ "[One] A" }, result.dropdown)
		end)

		it("honours the latestVersion parameter", function()
			local specs = { { title = "A", treeVersion = latest } }
			local s = { [1] = { title = "A" }, [2] = { title = "B" } }
			local result = ResolveLoadouts(specs, s, { 1, 2 }, s, { 1, 2 }, s, { 1, 2 }, older)
			assert.are.equals(0, #result.loadouts)
		end)
	end)

	describe("link tags", function()
		it("links sets by id and lists them in the dropdown only", function()
			local result = resolve({ "Act 1 {1}", "Act 2 {2}" }, { "I1 {1}", "I2 {2}" }, { "S1 {1}", "S2 {2}" }, { "C1 {1}", "C2 {2}" })
			assert.are.same({ }, result.plainSpecIds)
			assert.are.same({ "Act 1 {1}", "Act 2 {2}" }, result.dropdown)
			local l = result.loadouts[2]
			assert.are.same({ "Act 2", "2", 2, 2, 2, 2 }, { l.name, l.linkId, l.specId, l.itemSetId, l.skillSetId, l.configSetId })
			assert.are.same({ setId = 2, setName = "I2" }, result.links.item["2"])
		end)

		it("supports comma separated ids, one set serving several loadouts", function()
			local result = resolve({ "A {1}", "B {2}" }, { "Shared {1,2}", "Other" }, { "S {1,2}", "O" }, { "C {1,2}", "O" })
			assert.are.same({ "A {1}", "B {2}" }, result.dropdown)
			assert.are.equals(1, result.loadouts[1].itemSetId)
			assert.are.equals(1, result.loadouts[2].itemSetId)
			-- one spec serving several loadouts
			local result2 = resolve({ "A {1,2}" }, { "I {1}", "J {2}" }, { "S {1}", "T {2}" }, { "C {1}", "D {2}" })
			assert.are.same({ "A {1}", "A {2}" }, result2.dropdown)
			assert.are.same({ 1, 2 }, { result2.loadouts[1].itemSetId, result2.loadouts[2].itemSetId })
		end)

		it("only reads the first {...} group", function()
			local result = resolve({ "A {1} {2}", "B" }, { "I {1}", "I2 {2}" }, { "S {1}", "S2 {2}" }, { "C {1}", "C2 {2}" })
			assert.are.equals(1, #result.loadouts)
			assert.are.equals("1", result.loadouts[1].linkId)
			assert.is_nil(result.links.tree["2"])
		end)

		it("ignores groups with characters other than alphanumerics and commas", function()
			local result = resolve({ "A {a b}", "B {x-y}" }, { "A {a b}", "B {x-y}" }, { "A {a b}", "B {x-y}" }, { "A {a b}", "B {x-y}" })
			-- not tags, so they are plain titles and match exactly
			assert.are.same({ "A {a b}", "B {x-y}" }, result.dropdown)
			assert.are.same({ 1, 2 }, result.plainSpecIds)
		end)

		it("lets a duplicate link id overwrite the earlier one", function()
			local result = resolve({ "A {1}" }, { "I {1}", "J {1}" }, { "S {1}", "T {1}" }, { "C {1}", "D {1}" })
			local l = result.loadouts[1]
			assert.are.same({ 2, 2, 2 }, { l.itemSetId, l.skillSetId, l.configSetId })
		end)

		it("does not create a loadout if a category lacks the link id", function()
			local result = resolve({ "A {1}", "B {2}" }, { "I {1}", "J {2}" }, { "S {1}", "T {3}" }, { "C {1}", "D {2}" })
			assert.are.same({ "A {1}" }, result.dropdown)
		end)

		it("names a loadout Default if only the tag is given", function()
			local result = resolve({ "{1}" }, { "{1}", "x" }, { "{1}", "x" }, { "{1}", "x" })
			assert.are.same({ "Default {1}" }, result.dropdown)
		end)

		it("lists plain loadouts before linked ones", function()
			local result = resolve({ "L {1}", "P" }, { "I {1}", "P" }, { "S {1}", "P" }, { "C {1}", "P" })
			assert.are.same({ "P", "L {1}" }, result.dropdown)
		end)
	end)

	describe("single-set fallback", function()
		it("matches every spec when a category has one set", function()
			local result = resolve({ "A", "B" }, { "Only" }, { "A", "B" }, { "A", "B" })
			assert.are.same({ "A", "B" }, result.dropdown)
			assert.is_true(result.oneItem)
			assert.is_false(result.oneSkill)
			for _, l in ipairs(result.loadouts) do
				assert.are.equals(1, l.itemSetId)
				assert.is_true(l.fallback.item)
				assert.is_false(l.fallback.skill)
				assert.is_false(l.fallback.config)
			end
		end)

		it("does not flag a fallback when the title matches exactly", function()
			local result = resolve({ "Default" }, { "Default" }, { "Default" }, { "Default" })
			assert.are.same({ item = false, skill = false, config = false }, result.loadouts[1].fallback)
		end)

		it("works for linked loadouts and flags categories relying on it", function()
			local result = resolve({ "A {1}", "B {2}" }, { "I {1,2}" }, { "S" }, { "C {1}", "D {2}" })
			assert.are.same({ "A {1}", "B {2}" }, result.dropdown)
			assert.are.same({ item = false, skill = true, config = false }, result.loadouts[1].fallback)
			-- a tagged set that does not carry the id is still the only set
			local result2 = resolve({ "A {5}" }, { "I {1}" }, { "S" }, { "C" })
			assert.are.same({ "A {5}" }, result2.dropdown)
			assert.are.same({ item = true, skill = true, config = true }, result2.loadouts[1].fallback)
		end)

		it("is not applied to specs", function()
			local result = ResolveLoadouts({ }, { [1] = { title = "A" } }, { 1 }, { [1] = { title = "A" } }, { 1 }, { [1] = { title = "A" } }, { 1 })
			assert.are.equals(0, #result.loadouts)
		end)
	end)
end)
