local component = require("component")
local gpu = component.gpu
local event = require("event")
local ser = require("serialization")
local wm = require("windowmanager/libs/wm")
local gui = require("windowmanager/libs/guiElements")
local term = require("term")
local text = require("text")
local crypt = require("windowmanager/libs/crypt")
local computer = require("computer")

local args = { ... }


local symbolTable = {
  { ["icon"] = "P", ["path"] = "/usr/lib/windowmanager/symbols/printer.lua", ["level"] = 0 },
  { ["icon"] = "N", ["path"] = "/usr/lib/windowmanager/symbols/network.lua", ["level"] = 0 },
--  { ["icon"] = "F", ["path"] = "/usr/lib/windowmanager/symbols/plugin_framework.lua", ["level"] = 0 },
  { ["icon"] = " ", ["path"] = "/usr/lib/windowmanager/symbols/memorymonitor.lua", ["level"] = 0 },
  { ["icon"] = " ", ["path"] = "/usr/lib/windowmanager/symbols/energymonitor.lua", ["level"] = 0 },
}

local startMenuTable = {
  { ["name"] = "User Manager", ["path"] = "/usr/lib/windowmanager/programs/usermanager.lua", ["param"] = nil, ["level"] = 99, ["type"] = 0},
  { ["name"] = "Config Start Menu", ["path"] = "/usr/lib/windowmanager/programs/startmenu_config.lua", ["param"] = nil, ["level"] = 99, ["type"] = 0},
  { ["name"] = "Driver Info", ["path"] = "/usr/lib/windowmanager/programs/driverinfo.lua", ["param"] = nil, ["level"] = 0, ["type"] = 0},
--  { ["name"] = "Program Frame", ["path"] = "/usr/lib/windowmanager/programs/program_frame.lua", ["param"] = nil, ["level"] = 0, ["type"] = 0},
  { ["name"] = "Messenger", ["path"] = "/usr/lib/windowmanager/programs/messenger.lua", ["param"] = nil, ["level"] = 0, ["type"] = 0},
  { ["name"] = "Card Reader", ["path"] = "/usr/lib/windowmanager/programs/cardreader.lua", ["param"] = nil, ["level"] = 0, ["type"] = 0},
  { ["name"] = "Card Writer", ["path"] = "/usr/lib/windowmanager/programs/cardwriter.lua", ["param"] = nil, ["level"] = 0, ["type"] = 0},
}

local driverTable = {
  { ["driver"] = user, ["file"] = "windowmanager/driver/usermanagement", ["startfunc"] = "start", ["extrafunc"] = "login" },
  { ["driver"] = printserver, ["file"] = "windowmanager/driver/printserver", ["startfunc"] = "start", ["extrafunc"] = nil },
  { ["driver"] = networkdriver, ["file"] = "windowmanager/driver/networkdriver", ["startfunc"] = "start", ["extrafunc"] = nil },
  { ["driver"] = keyboard, ["file"] = "windowmanager/driver/keyboarddriver", ["startfunc"] = "start", ["extrafunc"] = nil },
}

local function save(name, tbl)
  print("saving " .. name)
  local file, reason = io.open(name, "w")
  if not file then
    error("Could not open " .. name .. " for writing: " .. tostring(reason))
  end
  local ok, write_error = file:write(ser.serialize(tbl))
  if not ok then
    file:close()
    error("Could not write " .. name .. ": " .. tostring(write_error))
  end
  file:close()
end


local function load(name)
  local file, reason = io.open(name, "r")
  if not file then
    error("Could not open " .. name .. ": " .. tostring(reason) .. ". Run windowmanager save-config first.")
  end
  local data = file:read("*a")
  file:close()
  local tmpTable, unserialize_error = ser.unserialize(data)
  if type(tmpTable) ~= "table" then
    error("Could not parse " .. name .. ": " .. tostring(unserialize_error))
  end
  return tmpTable
end

if args[1] == "save-config" then
  local fs = require("filesystem")
  local created, reason = fs.makeDirectory("/etc/windowmanager")
  if not created and not fs.exists("/etc/windowmanager") then
    error("Could not create /etc/windowmanager: " .. tostring(reason))
  end
  for _, path in ipairs({
    "/etc/windowmanager/passwd",
    "/etc/windowmanager/symbol.tbl",
    "/etc/windowmanager/startmenu.tbl",
    "/etc/windowmanager/driver.tbl",
  }) do
    if fs.exists(path) then
      error("Window-manager configuration already exists; refusing to overwrite " .. path)
    end
  end
  local adminUserPassword, adminUserPassword2
  local adminUserName
  local function readAdminPassword()
    local entered = term.read(nil, nil, nil, "*")
    if entered then
      return entered:gsub("[\r\n]+$", "")
    end
  end
  repeat
    term.write("Admin user name : ")
    local entered = term.read()
    if not entered then
      error("No administrator username was entered.")
    end
    adminUserName = text.trim(entered)
    if not adminUserName:match("^[%w_.%-]+$") then
      print("Use only letters, numbers, periods, underscores, and hyphens in the username.")
    end
  until adminUserName:match("^[%w_.%-]+$")
  
  repeat
    term.write("Admin user password : ")
    adminUserPassword = readAdminPassword()
    term.write("Again : ")
    adminUserPassword2 = readAdminPassword()
    if not adminUserPassword or not adminUserPassword2 then
      error("No administrator password was entered.")
    end
    if adminUserPassword == "" or adminUserPassword:find("[\r\n:]") then
      print("Password must not be empty or contain a colon or newline.")
    elseif adminUserPassword ~= adminUserPassword2 then
      print("Passwords not matching")
    end
  until adminUserPassword ~= "" and not adminUserPassword:find("[\r\n:]") and adminUserPassword == adminUserPassword2
  
  print("saving /etc/windowmanager/passwd")
  local password = crypt.hashPassword(adminUserPassword)
  local file, open_error = io.open("/etc/windowmanager/passwd","w")
  if not file then
    error("Could not open password file: " .. tostring(open_error))
  end
  local written, write_error = file:write(adminUserName .. ":99:" .. password)
  if not written then
    file:close()
    error("Could not write password file: " .. tostring(write_error))
  end
  file:close()
  
  local added, add_error = computer.addUser(adminUserName)
  if not added then
    error("Could not register the administrator with OpenOS: " .. tostring(add_error))
  end
  
  save("/etc/windowmanager/symbol.tbl", symbolTable)
  save("/etc/windowmanager/startmenu.tbl", startMenuTable)
  save("/etc/windowmanager/driver.tbl", driverTable)
  os.exit()
else
  symbolTable = load("/etc/windowmanager/symbol.tbl")
  startMenuTable = load("/etc/windowmanager/startmenu.tbl")
  driverTable = load("/etc/windowmanager/driver.tbl")
end

if args[1] == "single-user" then
  driverTable[1].extrafunc = nil

end

wm.startGui()
--wm.useShadows(false)
local versionMajor, versionMinor, versionState = wm.getVersion()
wm.setTopText(string.format("Window Manager v%d.%d %s", versionMajor, versionMinor, versionState))

for i = 1, #symbolTable do
  wm.newSymbol(symbolTable[i].icon, symbolTable[i].path, symbolTable[i].level)
end

for i = 1, #startMenuTable do
  wm.addStartMenu(startMenuTable[i].name, startMenuTable[i].path, startMenuTable[i].param, startMenuTable[i].level, startMenuTable[i].type)
end

wm.setSystemMenuPos("right")
wm.addSystemMenu("Exit", wm.exitGui, nil, 0, 1)
wm.addSystemMenu("Shutdown", wm.shutdown, nil, 0, 1)
wm.addSystemMenu("Reboot", wm.shutdown, true, 0, 1)
local userManager
wm.addSystemMenu("Login / Logout", function()
  if not userManager then
    error("User-management driver is not available.")
  end
  if wm.getUsername() == "" then
    userManager.login()
  else
    userManager.logout()
  end
end, nil, 0, 1)


for i = 1,# driverTable do
  driverTable[i].driver = require(driverTable[i].file)
  if driverTable[i].file == "windowmanager/driver/usermanagement" then
    userManager = driverTable[i].driver
  end
  driverTable[i].driver[driverTable[i].startfunc]()
  if driverTable[i].extrafunc ~= nil then
    driverTable[i].driver[driverTable[i].extrafunc]()
  end
end

local running = true
while running == true do
  event.pull()
end
