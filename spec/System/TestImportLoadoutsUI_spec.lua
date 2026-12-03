describe("TestImportLoadoutsUI", function()
	-- Headless has no zlib, so use identity "compression"; the code path through
	-- importCodeHandle (base64 decode, then Inflate) is otherwise unchanged
	local origDeflate, origInflate
	local function stubCompression()
		_G.Deflate = function(data) return data end
		_G.Inflate = function(data) return data end
	end
	before_each(function()
		origDeflate, origInflate = Deflate, Inflate
		stubCompression()
	end)

	local function closePopups()
		while #main.popups > 0 do
			main:ClosePopup()
		end
	end

	local function freshBuild()
		newBuild()
		stubCompression()
		closePopups()
	end

	local function makeSourceCode()
		freshBuild()
		build:NewLoadout("SourceA")
		build:NewLoadout("SourceB")
		runCallback("OnFrame")
		local xml = build:SaveDB("source")
		closePopups()
		return (common.base64.encode(Deflate(xml)):gsub("+", "-"):gsub("/", "_"))
	end

	local function setCode(code)
		stubCompression()
		build.importTab.controls.importCodeIn:SetText(code, true)
	end

	after_each(function()
		closePopups()
		_G.Deflate, _G.Inflate = origDeflate, origInflate
	end)

	it("keeps 'Import as loadouts' on an unsaved build when a code is set", function()
		local code = makeSourceCode()
		freshBuild()
		assert.is_falsy(build.dbFileName)
		build.importTab.controls.importCodeMode.selIndex = 4
		setCode(code)
		assert.is_true(build.importTab.importCodeValid)
		assert.are.equals(4, build.importTab.controls.importCodeMode.selIndex)
		assert.is_true(build.importTab.controls.importCodeMode:IsEnabled())
		assert.is_true(build.importTab.controls.importCodeGo:IsEnabled())
	end)

	it("still forces a new-build import for option 1 on unsaved builds", function()
		local code = makeSourceCode()
		freshBuild()
		setCode(code)
		assert.are.equals(2, build.importTab.controls.importCodeMode.selIndex)
		build.importTab.controls.importCodeMode.selIndex = 1
		assert.is_false(build.importTab.controls.importCodeGo:IsEnabled())
		build.importTab.controls.importCodeGo.onClick()
		assert.are.equals(0, #main.popups)
	end)

	it("opens a selection popup and imports only the checked loadouts", function()
		local code = makeSourceCode()
		freshBuild()
		build.importTab.controls.importCodeMode.selIndex = 4
		setCode(code)
		local before = #build.loadoutsList
		build.importTab.controls.importCodeGo.onClick()
		local popup = main.popups[1]
		assert.is_not_nil(popup)
		assert.is_not_nil(popup.controls.check3)
		assert.is_true(popup.controls.check1.state)
		assert.is_true(popup.controls.import:IsEnabled())
		for i = 1, 3 do
			popup.controls["check"..i].state = popup.controls["check"..i].label:find("SourceB", 1, true) ~= nil
		end
		popup.controls.prefix:SetText("P - ")
		popup.controls.import.onClick()
		-- summary popup is shown
		assert.are.equals(1, #main.popups)
		assert.is_nil(main.popups[1].controls.import)
		assert.are.equals(before + 1, #build.loadoutsList)
		local found = false
		for _, loadout in ipairs(build.loadoutsList) do
			if loadout.title == "P - SourceB" then
				found = true
			end
			assert.are_not.equals("P - SourceA", loadout.title)
		end
		assert.is_true(found)
	end)

	it("disables Import when nothing is checked and Cancel changes nothing", function()
		local code = makeSourceCode()
		freshBuild()
		build.importTab.controls.importCodeMode.selIndex = 4
		setCode(code)
		local before = #build.loadoutsList
		build.importTab.controls.importCodeGo.onClick()
		local popup = main.popups[1]
		popup.controls.selectNone.onClick()
		assert.is_false(popup.controls.import:IsEnabled())
		popup.controls.cancel.onClick()
		assert.are.equals(0, #main.popups)
		assert.are.equals(before, #build.loadoutsList)
	end)

	it("shows an error popup for XML without loadouts", function()
		freshBuild()
		build.importTab.controls.importCodeMode.selIndex = 4
		setCode((common.base64.encode("<PathOfBuilding><Tree/></PathOfBuilding>"):gsub("+", "-"):gsub("/", "_")))
		local beforeXML = build:SaveDB("before")
		build.importTab.controls.importCodeGo.onClick()
		assert.are.equals(1, #main.popups)
		assert.are.equals(beforeXML, build:SaveDB("before"))
	end)

	it("shows a message for JSON codes in loadout mode and leaves the build unchanged", function()
		freshBuild()
		local beforeXML = build:SaveDB("before")
		build.importTab.controls.importCodeMode.selIndex = 4
		build.importTab.importCodeValid = true
		build.importTab.importCodeJson = { }
		build.importTab.controls.importCodeGo.onClick()
		assert.are.equals(1, #main.popups)
		assert.are.equals(beforeXML, build:SaveDB("before"))
	end)

	it("keeps option 3 (comparison) usable on unsaved builds", function()
		local code = makeSourceCode()
		freshBuild()
		build.importTab.controls.importCodeMode.selIndex = 3
		setCode(code)
		assert.are.equals(3, build.importTab.controls.importCodeMode.selIndex)
		assert.is_true(build.importTab.controls.importCodeGo:IsEnabled())
	end)

	it("does not import on Enter for option 1 on an unsaved build", function()
		freshBuild()
		local started = false
		local origDownload = buildSites.DownloadBuild
		buildSites.DownloadBuild = function() started = true end
		build.importTab.controls.importCodeMode.selIndex = 1
		build.importTab.importCodeValid = true
		build.importTab.importCodeSite = 1
		build.importTab.controls.importCodeIn.enterFunc()
		buildSites.DownloadBuild = origDownload
		assert.is_false(started)
		assert.is_falsy(build.importTab.importCodeFetching)
		assert.are.equals(0, #main.popups)
	end)

	it("scrolls the selection list and toggles the right checkbox", function()
		freshBuild()
		for i = 1, 14 do
			build:NewLoadout("Src"..i)
		end
		runCallback("OnFrame")
		local code = (common.base64.encode(build:SaveDB("source")):gsub("+", "-"):gsub("/", "_"))
		closePopups()
		freshBuild()
		build.importTab.controls.importCodeMode.selIndex = 4
		setCode(code)
		build.importTab.controls.importCodeGo.onClick()
		local popup = main.popups[1]
		assert.is_not_nil(popup.controls.check15)
		runCallback("OnFrame")
		assert.is_true(popup.controls.check1:IsShown())
		assert.is_false(popup.controls.check15:IsShown())
		for _ = 1, 6 do
			popup:ProcessInput({ { type = "KeyUp", key = "WHEELDOWN" } }, { x = 0, y = 0, width = 1920, height = 1080 })
		end
		runCallback("OnFrame")
		assert.is_false(popup.controls.check1:IsShown())
		assert.is_true(popup.controls.check15:IsShown())
		assert.are.equals(0, popup.controls.scrollBar.offset % 20)
		popup.controls.check15.state = false
		assert.is_true(popup.controls.check1.state)
		assert.is_false(popup.controls.check15.state)
	end)
end)
