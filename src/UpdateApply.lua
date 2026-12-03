#@
-- Path of Building
--
-- Module: Update Apply
-- Applies updates.
--

-- No portable sleep is available, so a locked file is retried in a busy loop until
-- this deadline (wall-clock time, as os.clock() is CPU time on POSIX)
local MAX_OPEN_WAIT_SECONDS = 10

---@param opFileName string
local function applyUpdate(opFileName)
	print("Applying update...")
	local opFile = io.open(opFileName, "r")
	if not opFile then
		print("No operations list present.\n")
		return
	end
	local lines = {}
	for line in opFile:lines() do
		table.insert(lines, line)
	end
	opFile:close()
	os.remove(opFileName)
	for _, line in ipairs(lines) do
		local op, args = line:match("(%a+) ?(.*)")
		if op == "move" then
			local src, dst = args:match('"(.*)" "(.*)"')
			dst = dst:gsub("{space}", " ")
			print("Updating '" .. dst .. "'")
			local srcFile = io.open(src, "rb")
			assert(srcFile, "couldn't open " .. src)
			-- The destination may still be locked by the exiting process, so retry
			-- for a while, but give up rather than spinning forever (e.g. read-only target)
			local deadline = os.time() + MAX_OPEN_WAIT_SECONDS
			local dstFile
			repeat
				dstFile = io.open(dst, "w+b")
			until dstFile or os.time() >= deadline
			if dstFile then
				dstFile:write(srcFile:read("*a"))
				dstFile:close()
				srcFile:close()
				os.remove(src)
			else
				print("Error: couldn't open '" .. dst .. "' for writing, skipping update of this file")
				srcFile:close()
			end
		elseif op == "delete" then
			local file = args:match('"(.*)"')
			print("Deleting '" .. file .. "'")
			os.remove(file)
		elseif op == "start" then
			local target = args:match('"(.*)"')
			SpawnProcess(target)
		end
	end
end

-- this file is used both as a module and as a script depending on the update
-- mode. basic mode will spawn a process, while normal mode will use this as a
-- module.

local opFileName = ...
if opFileName then
	return applyUpdate(opFileName)
end

return applyUpdate
