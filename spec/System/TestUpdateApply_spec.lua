describe("UpdateApply", function()
	-- Strip the "#@" header line, which is only understood by SimpleGraphic
	local scriptFile = assert(io.open("UpdateApply.lua", "r"))
	local script = scriptFile:read("*a"):gsub("^#@[^\n]*", "")
	scriptFile:close()
	local applyUpdate = assert(loadstring(script, "@UpdateApply.lua"))()
	local realOpen, realRemove, realPrint, realTime = io.open, os.remove, _G.print, os.time
	local files, removed, dstOpenAttempts, printed, now

	local function fakeFile(content)
		local file = { closed = false, written = nil }
		function file:lines()
			return content:gmatch("[^\n]+")
		end
		function file:read()
			return content
		end
		function file:write(data)
			self.written = data
		end
		function file:close()
			self.closed = true
		end
		return file
	end

	before_each(function()
		files = { }
		removed = { }
		printed = { }
		dstOpenAttempts = 0
		now = 1000
		io.open = function(name, mode)
			if name == "dst.txt" and mode == "w+b" then
				dstOpenAttempts = dstOpenAttempts + 1
				-- Each failed attempt advances the clock so the deadline is reached
				now = now + 1
				return files[name](dstOpenAttempts)
			end
			return files[name]
		end
		os.time = function()
			return now
		end
		os.remove = function(name)
			table.insert(removed, name)
			return true
		end
		-- Assign via _G, as UpdateApply sees the real globals rather than busted's test environment
		_G.print = function(...)
			table.insert(printed, table.concat({ ... }, " "))
		end
	end)

	after_each(function()
		io.open, os.remove, _G.print, os.time = realOpen, realRemove, realPrint, realTime
	end)

	it("copies the file and removes the source", function()
		local dst = fakeFile("")
		files["ops.txt"] = fakeFile('move "src.txt" "dst.txt"')
		files["src.txt"] = fakeFile("new content")
		files["dst.txt"] = function() return dst end
		applyUpdate("ops.txt")
		assert.are.equal("new content", dst.written)
		assert.is_true(dst.closed)
		assert.is_true(files["src.txt"].closed)
		assert.are.same({ "ops.txt", "src.txt" }, removed)
	end)

	it("retries while the destination is locked", function()
		local dst = fakeFile("")
		files["ops.txt"] = fakeFile('move "src.txt" "dst.txt"')
		files["src.txt"] = fakeFile("new content")
		files["dst.txt"] = function(attempt) return attempt >= 5 and dst or nil end
		applyUpdate("ops.txt")
		assert.are.equal(5, dstOpenAttempts)
		assert.are.equal("new content", dst.written)
	end)

	it("gives up on an unwritable destination and carries on with later operations", function()
		files["ops.txt"] = fakeFile('move "src.txt" "dst.txt"\ndelete "old.txt"')
		files["src.txt"] = fakeFile("new content")
		files["dst.txt"] = function() return nil end
		applyUpdate("ops.txt")
		assert.is_true(dstOpenAttempts > 1)
		assert.is_true(files["src.txt"].closed)
		-- The source is kept and the later delete still runs
		assert.are.same({ "ops.txt", "old.txt" }, removed)
		local found = false
		for _, msg in ipairs(printed) do
			if msg:find("dst.txt", 1, true) and msg:find("Error", 1, true) then
				found = true
			end
		end
		assert.is_true(found)
	end)
end)
