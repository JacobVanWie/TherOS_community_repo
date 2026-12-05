local component = require("component")
local gpu = component.gpu
local computer = require("computer")
local modem = component.modem
local filesystem = require("filesystem")
local wm = require("windowmanager/libs/wm")
local gui = require("windowmanager/libs/guiElements")
local crypt = require("windowmanager/libs/crypt")

local user = {}
local version = "1.0"




-- see if the file exists
local function file_exists(file)
  local f = io.open(file, "rb")
  if not f then return false end
  f:close()
  return true
end

-- get all lines from a file, returns an empty 
-- list/table if the file does not exist
local function lines_from(file)
  if not file_exists(file) then return {} end
  local input, reason = io.open(file, "r")
  if not input then
    error("Could not read " .. file .. ": " .. tostring(reason))
  end
  local lines = {}
  for line in input:lines() do
    lines[#lines + 1] = line
  end
  input:close()
  return lines
end


local activeUser = ""
local username = ""
local password = ""
local level = 0

local userPasswordTable = {}
local loginWindow
local nameInput
local passwordInput

function writePasswd()
  local path = "/etc/windowmanager/passwd"
  local temporary = path .. ".tmp"
  local backup = path .. ".bak"
  if filesystem.exists(backup) then
    error("Password recovery file exists at " .. backup .. "; inspect it before changing passwords.")
  end
  filesystem.remove(temporary)
  local file, reason = io.open(temporary, "w")
  if not file then
    error("Could not open temporary password file for writing: " .. tostring(reason))
  end
  local lines = {}
  for i = 1, #userPasswordTable do
    lines[i] = userPasswordTable[i].user .. ":" .. tonumber(userPasswordTable[i].level)
      .. ":" .. userPasswordTable[i].password .. "\n"
  end
  local ok, write_error = file:write(table.concat(lines))
  if not ok then
    file:close()
    filesystem.remove(temporary)
    error("Could not write password file: " .. tostring(write_error))
  end
  local closed, close_error = file:close()
  if closed == false or close_error ~= nil then
    filesystem.remove(temporary)
    error("Could not close password file: " .. tostring(close_error))
  end
  if filesystem.exists(path) then
    local moved, move_error = filesystem.rename(path, backup)
    if not moved then
      filesystem.remove(temporary)
      error("Could not preserve the existing password file: " .. tostring(move_error))
    end
  end
  local moved, move_error = filesystem.rename(temporary, path)
  if not moved then
    local restored, restore_error = true, nil
    if filesystem.exists(backup) then
      restored, restore_error = filesystem.rename(backup, path)
    end
    filesystem.remove(temporary)
    if not restored then
      error("Could not install the new password file: " .. tostring(move_error)
        .. "; could not restore the previous file: " .. tostring(restore_error))
    end
    error("Could not install the new password file: " .. tostring(move_error))
  end
  filesystem.remove(backup)
end

function cryptPassword(password)
  return crypt.hashPassword(password)
end

local function checkPassword(stored, password)
  return crypt.verifyPassword(stored, password)
    or crypt.verifyLegacyPassword(stored, password)
end

local function readPasswd()
  userPasswordTable = {}
  local file = "/etc/windowmanager/passwd"
  local lines = lines_from(file)
  
  for _, value in ipairs(lines) do
    local us, access_level, pw = value:match("^([^:]+):(%d+):(.+)$")
    if not us then
      error("Malformed password entry in /etc/windowmanager/passwd")
    end
    table.insert(userPasswordTable, {
      user = us,
      password = pw,
      level = tonumber(access_level),
    })
  end
end

function user.addUser(username, password, level)
  if type(username) ~= "string" or not username:match("^[%w_.%-]+$") then
    return false, "invalid user name"
  end
  if type(password) ~= "string" or password == "" or password:find("[\r\n:]") then
    return false, "invalid password"
  end
  if type(level) ~= "number" or level % 1 ~= 0 or level < 0 or level > 99 then
    return false, "invalid access level"
  end
  readPasswd()
  for i = 1, #userPasswordTable do
    if userPasswordTable[i].user == username then
      return false, "user exists"
    end
  end
  local added, reason = computer.addUser(username)
  if added == true then
    local tmpTable = {}
    tmpTable.user = username
    tmpTable.level = level
    tmpTable.password = cryptPassword(password)
    table.insert(userPasswordTable, tmpTable)
    writePasswd()
    return true
  else
    return false, reason
  end
end

function user.remove(username)
  readPasswd()
  local index
  for i = 1, #userPasswordTable do
    if userPasswordTable[i].user == username then
      index = i
      break
    end
  end
  if not index then
    return false, "user does not exist"
  end
  if computer.removeUser(username) == true then
    table.remove(userPasswordTable, index)
    writePasswd()
    return true
  end
  return false, "could not remove OpenOS user"
end

function user.changePassword(username, oldPassword, password)
  if type(password) ~= "string" or password == "" or password:find("[\r\n:]") then
    return false
  end
  readPasswd()
  local num = 0
  for i = 1, #userPasswordTable do
    if userPasswordTable[i].user == username then
      if checkPassword(userPasswordTable[i].password, oldPassword) == true then
	num = i
	break
      end
    end
  end
  if num > 0 then
    local tmpTable = {}
    tmpTable.level = userPasswordTable[num].level
    table.remove(userPasswordTable, num)
    tmpTable.user = username
    tmpTable.password = cryptPassword(password)
    table.insert(userPasswordTable, tmpTable)
    writePasswd()
    return true
  end
  return false
end

function user.setLevel(username, level)
  if type(level) ~= "number" or level % 1 ~= 0 or level < 0 or level > 99 then
    return false
  end
  readPasswd()
  local num = 0
  for i = 1, #userPasswordTable do
    if username == userPasswordTable[i].user then
      num = i
      break
    end
  end
  if num > 0 then
    local tmpTable = {}
    tmpTable.password = userPasswordTable[num].password
    table.remove(userPasswordTable, num)
    tmpTable.user = username
    tmpTable.level = level
    table.insert(userPasswordTable, tmpTable)
    writePasswd()
    return true
  end
  return false
end


function user.getLevel(username)
  readPasswd()
  for i = 1, #userPasswordTable do
    if userPasswordTable[i].user == username then
      return userPasswordTable[i].level
    end
  end
  return -1
end

local function checkUser(username)
  readPasswd()
  for i = 1, #userPasswordTable do
    if username == userPasswordTable[i].user then
      return true
    end
  end
  return false
end

local ScreenWidth, ScreenHeight = gpu.getResolution()


local function loginCallback(self, win)
  if checkUser(username) == true then
    local p, num
    for i = 1, #userPasswordTable do
      if userPasswordTable[i].user == username then
	p = userPasswordTable[i].password
	num = i
	break
      end
    end
    if checkPassword(p, password) then
      wm.setUserLevel(tonumber(userPasswordTable[num].level))
      activeUser = username
      wm.setUsername(username)
      if not crypt.isPasswordHash(p) then
        userPasswordTable[num].password = cryptPassword(password)
        writePasswd()
      end
      gui.setElementText(nameInput, "")
      gui.setElementText(passwordInput, "")
      wm.closeWindow(loginWindow)
      wm.blockMouse(false) 
    end
  end
end

function user.getActiveUser()
  return activeUser
end

function user.getUserList()
  readPasswd()
  local tmpTable = {}
  for i = 1, #userPasswordTable do
    local tmp = {}
    tmp.user = userPasswordTable[i].user
    tmp.level =userPasswordTable[i].level
    table.insert(tmpTable, tmp)
  end
  return tmpTable
end
  
local function inputNameCallback(self, win)
  username = gui.getElementText(self)
end

local function inputPasswordCallback(self, win)
  password = gui.getElementText(self)
end

function user.login()
  wm.blockMouse(true)
  
  readPasswd()
  
  local windowWidth = 40
  local windowHeight = 7
  
  loginWindow = wm.newWindow(math.floor(ScreenWidth/2) - math.floor(windowWidth/2), math.floor(ScreenHeight/2) - math.floor(windowHeight/2), windowWidth, windowHeight, "Login")
  wm.disableWindowButtons(loginWindow, true)
  wm.setWindowSticky(loginWindow, true)

  wm.addElement(loginWindow, gui.newLabel(2, 2, 11, 1, "Username :"))
  wm.addElement(loginWindow, gui.newLabel(2, 4, 11, 1, "Password :"))
  
  nameInput = gui.newInput(13, 2, 25, "", inputNameCallback)
  passwordInput = gui.newInput(13, 4, 25, "", inputPasswordCallback)
  wm.addElement(loginWindow, nameInput)
  gui.setElementProtected(passwordInput, true)
  wm.addElement(loginWindow, passwordInput)
  
  
  wm.addElement(loginWindow, gui.newLine( 1, 5, windowWidth -2))

  local CloseButton = gui.newButton(math.floor(windowWidth/2) - 3, windowHeight - 1, 5, 1, "login", loginCallback)
  wm.addElement(loginWindow, CloseButton)

  wm.raiseWindow(loginWindow)
  gui.setElementIgnoreMouseBlock(nameInput, true)
  gui.setElementIgnoreMouseBlock(passwordInput, true)
  gui.setElementIgnoreMouseBlock(CloseButton, true)
  -- wm.blockMouse(false)			nicht vergessen :-)
end

function user.logout()
  wm.setUserLevel(0)
  activeUser = ""
  wm.setUsername("")
  username = ""
  password = ""
  level = 0
  user.login()
end



function user.start()
  wm.registerDriver("user manager", "Handles all user managements, rights and passwords", "S.Kempa", version)
end

function user.stop()
end

return user

