describe("TestSetIdAllocation", function()
	before_each(function()
		newBuild()
	end)

	-- Item, skill and config sets live in sparse maps (id -> set), deleting a set leaves a hole.
	-- Every way of creating a set hands out the lowest free id, so holes are reused.
	local kinds = {
		{
			name = "item",
			sets = function() return build.itemsTab.itemSets end,
			order = function() return build.itemsTab.itemSetOrderList end,
			new = function(title) return build.itemsTab:NewItemSet(nil, title) end,
			delete = function(id, index) build.itemsTab:DeleteItemSet(id, index) end,
			copy = function(id, title) return build.itemsTab:CopyItemSet(id, title) end,
		},
		{
			name = "skill",
			sets = function() return build.skillsTab.skillSets end,
			order = function() return build.skillsTab.skillSetOrderList end,
			new = function(title) return build.skillsTab:NewSkillSet(nil, title) end,
			delete = function(id, index) build.skillsTab:DeleteSkillSet(id, index) end,
			copy = function(id, title) return build.skillsTab:CopySkillSet(id, title) end,
		},
		{
			name = "config",
			sets = function() return build.configTab.configSets end,
			order = function() return build.configTab.configSetOrderList end,
			new = function(title) return build.configTab:NewConfigSet(nil, title) end,
			delete = function(id, index) build.configTab:DeleteConfigSet(id, index) end,
			copy = function(id, title) return build.configTab:CopyConfigSet(id, title) end,
		},
	}

	for _, kind in ipairs(kinds) do
		describe(kind.name .. " sets", function()
			it("New fills the hole left by a deleted set", function()
				kind.new("B")
				kind.new("C")
				kind.delete(2, 2)
				local set = kind.new("D")
				assert.are.equals(2, set.id)
				assert.are.equals("C", kind.sets()[3].title)
				assert.are.equals(3, #kind.order())
			end)

			it("Copy uses the lowest free id after a lower id was deleted", function()
				kind.new("B")
				kind.new("C")
				-- sets 1, 2 and 3, delete 1
				kind.delete(1, 1)
				local copy = kind.copy(3, "Copy of C")
				assert.are.equals(1, copy.id)
				assert.are.equals("B", kind.sets()[2].title)
				assert.are.equals("C", kind.sets()[3].title)
				assert.are.equals("Copy of C", kind.sets()[1].title)
				assert.are.equals(3, #kind.order())
				assert.are.equals(copy.id, kind.order()[3])
			end)

			it("Copy uses the lowest free id after a middle id was deleted", function()
				kind.new("B")
				kind.new("C")
				kind.delete(2, 2)
				local copy = kind.copy(1, "Copy of Default")
				assert.are.equals(2, copy.id)
				assert.are.equals("C", kind.sets()[3].title)
				assert.are.equals("Copy of Default", kind.sets()[2].title)
				assert.are.equals(3, #kind.order())
			end)
		end)
	end

	describe("Build:NewLoadout", function()
		it("uses the lowest free set ids after a deletion", function()
			build:NewLoadout("A")
			build:NewLoadout("B")
			-- sets 1, 2 and 3, delete the middle ones
			build.itemsTab:DeleteItemSet(2, 2)
			build.skillsTab:DeleteSkillSet(2, 2)
			build.configTab:DeleteConfigSet(2, 2)
			build:NewLoadout("C")

			assert.are.equals(3, #build.itemsTab.itemSetOrderList)
			assert.are.equals(3, #build.skillsTab.skillSetOrderList)
			assert.are.equals(3, #build.configTab.configSetOrderList)
			assert.are.equals("B", build.itemsTab.itemSets[3].title)
			assert.are.equals("B", build.skillsTab.skillSets[3].title)
			assert.are.equals("B", build.configTab.configSets[3].title)
			assert.are.equals("C", build.itemsTab.itemSets[2].title)
			assert.are.equals("C", build.skillsTab.skillSets[2].title)
			assert.are.equals("C", build.configTab.configSets[2].title)
		end)
	end)

	describe("Build:CustomLoadout", function()
		it("uses the lowest free set ids after a deletion", function()
			build:NewLoadout("A")
			build:NewLoadout("B")
			build.itemsTab:DeleteItemSet(2, 2)
			build.skillsTab:DeleteSkillSet(2, 2)
			build.configTab:DeleteConfigSet(2, 2)
			build:CustomLoadout(-1, -1, -1, -1, "C")

			assert.are.equals(3, #build.itemsTab.itemSetOrderList)
			assert.are.equals(3, #build.skillsTab.skillSetOrderList)
			assert.are.equals(3, #build.configTab.configSetOrderList)
			assert.are.equals("B", build.itemsTab.itemSets[3].title)
			assert.are.equals("B", build.skillsTab.skillSets[3].title)
			assert.are.equals("B", build.configTab.configSets[3].title)
			assert.are.equals("C", build.itemsTab.itemSets[2].title)
			assert.are.equals("C", build.skillsTab.skillSets[2].title)
			assert.are.equals("C", build.configTab.configSets[2].title)
		end)
	end)
end)
