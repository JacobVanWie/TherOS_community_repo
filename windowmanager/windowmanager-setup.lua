print([[
    ===========================================================
    Windowmanager 2.2
    Maintained by TherOS
    -----------------------------------------------------------
    This command initializes the window-manager configuration.
    ===========================================================
]])

local fs = require("filesystem")
local shell = require("shell")

for _, directory in ipairs({"/usr/bin", "/usr/lib/windowmanager", "/etc/windowmanager"}) do
  local created, reason = fs.makeDirectory(directory)
  if not created and not fs.exists(directory) then
    io.stderr:write("Could not create " .. directory .. ": " .. tostring(reason) .. "\n")
    return
  end
end

local configuration = {
  "/etc/windowmanager/passwd",
  "/etc/windowmanager/symbol.tbl",
  "/etc/windowmanager/startmenu.tbl",
  "/etc/windowmanager/driver.tbl",
}
local existing = 0
for _, path in ipairs(configuration) do
  if fs.exists(path) then
    existing = existing + 1
  end
end
if existing == #configuration then
  io.stderr:write("Window-manager configuration already exists; it was left unchanged.\n")
  return
elseif existing > 0 then
  io.stderr:write("Partial window-manager configuration exists; review /etc/windowmanager before running setup.\n")
  return
end

local required_files = {
  "/usr/bin/windowmanager.lua",
  "/usr/lib/windowmanager/libs/wm.lua",
  "/usr/lib/windowmanager/libs/guiElements.lua",
  "/usr/lib/windowmanager/libs/crypt.lua",
  "/usr/lib/windowmanager/driver/keyboarddriver.lua",
  "/usr/lib/windowmanager/driver/networkdriver.lua",
  "/usr/lib/windowmanager/driver/printserver.lua",
  "/usr/lib/windowmanager/driver/usermanagement.lua",
}
for _, path in ipairs(required_files) do
  if not fs.exists(path) then
    io.stderr:write("Missing installed file: " .. path .. "\n")
    return
  end
end

print("Running initial setup...")
local ok, reason = shell.execute("windowmanager save-config")
if ok == false then
  io.stderr:write("Windowmanager setup failed: " .. tostring(reason) .. "\n")
  return
end
if not fs.exists("/etc/windowmanager/passwd")
  or not fs.exists("/etc/windowmanager/symbol.tbl")
  or not fs.exists("/etc/windowmanager/startmenu.tbl")
  or not fs.exists("/etc/windowmanager/driver.tbl") then
  io.stderr:write("Setup did not create all configuration files.\n")
  return
end
print("Finished.")
