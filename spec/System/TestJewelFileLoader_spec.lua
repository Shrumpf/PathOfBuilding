describe("DataJewelFileLoader", function()
	local loadJewelFile = require("Modules.DataJewelFileLoader")
	local realOpen = io.open
	local saved = { }
	local fs, madeDirs

	local function setGlobal(name, value)
		if saved[name] == nil then
			saved[name] = { value = _G[name] }
		end
		_G[name] = value
	end

	before_each(function()
		saved = { }
		fs = { }
		madeDirs = { }
		setGlobal("GetScriptPath", function() return "/app/scripts" end)
		setGlobal("MakeDir", function(path) table.insert(madeDirs, path) return true end)
		setGlobal("Inflate", function(data) return "inflated:" .. data end)
		setGlobal("ConPrintf", function() end)
		setGlobal("NewFileSearch", function(path)
			if fs[path] then
				return {
					GetFileName = function() return path:match("[^/]+$") end,
					GetFileModifiedTime = function() return fs[path].modified end,
				}
			end
		end)
		io.open = function(path, mode)
			if mode:find("w") then
				return {
					write = function(_, data) fs[path] = { data = data, modified = 100 } end,
					close = function() end,
				}
			elseif fs[path] then
				return {
					read = function() return fs[path].data end,
					close = function() end,
				}
			end
		end
		setGlobal("launch", { updatesSupported = false })
		setGlobal("main", { userPath = "/user/PoB/" })
		fs["/app/scripts/Data/TimelessJewelData/Test.zip"] = { data = "zip", modified = 10 }
	end)

	after_each(function()
		io.open = realOpen
		for name, entry in pairs(saved) do
			_G[name] = entry.value
		end
	end)

	it("caches the uncompressed data in the user folder when updates are unsupported", function()
		assert.are.equal("inflated:zip", loadJewelFile("Test"))
		assert.are.equal("inflated:zip", fs["/user/PoB/Data/TimelessJewelData/Test.bin"].data)
		assert.is_nil(fs["/app/scripts/Data/TimelessJewelData/Test.bin"])
		assert.are.same({ "/user/PoB/Data", "/user/PoB/Data/TimelessJewelData/" }, madeDirs)
	end)

	it("reads an up-to-date cache from the user folder", function()
		fs["/user/PoB/Data/TimelessJewelData/Test.bin"] = { data = "cached", modified = 20 }
		assert.are.equal("cached", loadJewelFile("Test"))
	end)

	it("still accepts an up-to-date cache next to the scripts", function()
		fs["/app/scripts/Data/TimelessJewelData/Test.bin"] = { data = "bundled", modified = 20 }
		assert.are.equal("bundled", loadJewelFile("Test"))
	end)

	it("caches next to the scripts when updates are supported", function()
		launch.updatesSupported = true
		assert.are.equal("inflated:zip", loadJewelFile("Test"))
		assert.are.equal("inflated:zip", fs["/app/scripts/Data/TimelessJewelData/Test.bin"].data)
		assert.are.equal(0, #madeDirs)
	end)

	it("caches next to the scripts when the user folder is not known yet", function()
		main.userPath = nil
		assert.are.equal("inflated:zip", loadJewelFile("Test"))
		assert.is_not_nil(fs["/app/scripts/Data/TimelessJewelData/Test.bin"])
	end)
end)
