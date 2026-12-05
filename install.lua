local component = require("component")
local filesystem = require("filesystem")
local shell = require("shell")

local repository = "https://raw.githubusercontent.com/JacobVanWie/TherOS_community_repo/main"

local function get_internet_api()
  local loaded, api = pcall(require, "internet")
  if loaded and type(api) == "table" and type(api.request) == "function" then
    return api
  end

  local direct = component.internet
  if direct and type(direct.request) == "function" then
    return direct
  end

  if type(component.list) == "function" and type(component.proxy) == "function" then
    for address in component.list("internet") do
      local ok, proxy = pcall(component.proxy, address)
      if ok and proxy and type(proxy.request) == "function" then
        return proxy
      end
    end
  end
end

local internet = get_internet_api()

local function ensure_directory(path)
  if filesystem.exists(path) then
    if not filesystem.isDirectory(path) then
      return nil, path .. " exists but is not a directory"
    end
    return true
  end

  local ok, reason = filesystem.makeDirectory(path)
  if not ok and not filesystem.isDirectory(path) then
    return nil, "Could not create " .. path .. ": " .. tostring(reason)
  end
  return true
end

local function write_data(path, data)
  local directory = path:match("^(.*)/[^/]+$")
  local ok, reason = ensure_directory(directory)
  if not ok then
    return nil, reason
  end

  local temporary = path .. ".part"
  filesystem.remove(temporary)
  local file, open_error = io.open(temporary, "wb")
  if not file then
    return nil, "Could not open " .. temporary .. ": " .. tostring(open_error)
  end
  local written, write_error = file:write(data)
  local closed, close_error = file:close()
  if not written then
    filesystem.remove(temporary)
    return nil, "Could not write " .. temporary .. ": " .. tostring(write_error)
  end
  if closed == false or close_error ~= nil then
    filesystem.remove(temporary)
    return nil, "Could not close " .. temporary .. ": " .. tostring(close_error)
  end

  local backup = path .. ".bak"
  if filesystem.exists(backup) then
    filesystem.remove(temporary)
    return nil, "Recovery backup exists at " .. backup .. "; inspect it before replacing this file."
  end
  if filesystem.exists(path) then
    local moved, move_error = filesystem.rename(path, backup)
    if not moved then
      filesystem.remove(temporary)
      return nil, "Could not preserve " .. path .. ": " .. tostring(move_error)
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
      return nil, "Could not install " .. path .. ": " .. tostring(move_error)
        .. "; could not restore the previous file: " .. tostring(restore_error)
    end
    return nil, "Could not install " .. path .. ": " .. tostring(move_error)
  end
  filesystem.remove(backup)
  return true
end

local function download(url, path)
  if not internet or type(internet.request) ~= "function" then
    return nil, "Could not access the OpenOS Internet API; verify that an Internet Card is installed and enabled."
  end

  local called, response, request_error = pcall(
    internet.request,
    url,
    nil,
    {["user-agent"] = "TherOS-Community-Installer"}
  )
  if not called then
    return nil, "Request failed: " .. tostring(response)
  end
  local response_type = type(response)
  if response_type ~= "function" and response_type ~= "table" and response_type ~= "userdata" then
    return nil, "Request failed: " .. tostring(request_error or ("invalid response stream (" .. response_type .. ")"))
  end
  local response_metatable = getmetatable(response)
  local callable_response = response_type == "function"
    or (type(response_metatable) == "table" and type(response_metatable.__call) == "function")

  local directory = path:match("^(.*)/[^/]+$")
  local ok, reason = ensure_directory(directory)
  if not ok then
    return nil, reason
  end

  local temporary = path .. ".part"
  filesystem.remove(temporary)
  local output, open_error = io.open(temporary, "wb")
  if not output then
    return nil, "Could not open " .. temporary .. ": " .. tostring(open_error)
  end

  local bytes = 0
  local success, stream_error = pcall(function()
    local next_chunk
    if callable_response then
      next_chunk = function()
        return response()
      end
    else
      local function call_response_method(name, ...)
        local method = response[name]
        if type(method) ~= "function" then
          error("Response handle does not provide " .. name .. "()")
        end
        local called, first, second, third = pcall(method, ...)
        if called then
          return first, second, third
        end
        local retried, retry_first, retry_second, retry_third = pcall(method, response, ...)
        if retried then
          return retry_first, retry_second, retry_third
        end
        error(tostring(first) .. "; " .. tostring(retry_first))
      end

      if type(response.finishConnect) == "function" then
        local connected, connect_error
        repeat
          connected, connect_error = call_response_method("finishConnect")
          if connected == false then
            os.sleep(0)
          end
        until connected ~= false
        if not connected then
          error("Could not establish the HTTP connection: " .. tostring(connect_error))
        end
      end
      if type(response.response) == "function" then
        local status, message = call_response_method("response")
        if type(status) == "number" and (status < 200 or status >= 300) then
          error("HTTP request returned " .. tostring(status) .. " " .. tostring(message))
        end
      end
      next_chunk = function()
        while true do
          local chunk, read_error = call_response_method("read", 4096)
          if chunk == "" and not read_error then
            os.sleep(0)
          else
            return chunk, read_error
          end
        end
      end
    end

    local chunk, read_error = next_chunk()
    while chunk do
      if type(chunk) ~= "string" then
        error("Response stream returned a non-string chunk")
      end
      local written, write_error = output:write(chunk)
      if not written then
        error("Could not write " .. temporary .. ": " .. tostring(write_error))
      end
      bytes = bytes + #chunk
      chunk, read_error = next_chunk()
    end
    if read_error then
      error(read_error)
    end
  end)

  local close_method
  if response_type == "table" or response_type == "userdata" then
    close_method = response.close
  end
  local close_type = type(close_method)
  local close_metatable = close_type == "table" and getmetatable(close_method) or nil
  local callable_close = type(close_metatable) == "table" and type(close_metatable.__call) == "function"
  if (not success or not callable_response)
    and (close_type == "function" or callable_close) then
    local close_ok, close_error = pcall(close_method)
    if not close_ok then
      close_ok, close_error = pcall(close_method, response)
    end
    if success and not close_ok then
      success = false
      stream_error = close_error
    end
  end
  local closed, close_error = output:close()
  if not success then
    filesystem.remove(temporary)
    return nil, "Download failed: " .. tostring(stream_error)
  end
  if closed == false or close_error ~= nil then
    filesystem.remove(temporary)
    return nil, "Could not close " .. temporary .. ": " .. tostring(close_error)
  end
  if bytes == 0 then
    filesystem.remove(temporary)
    return nil, "The server returned an empty file for " .. url
  end

  local backup = path .. ".bak"
  if filesystem.exists(backup) then
    filesystem.remove(temporary)
    return nil, "Recovery backup exists at " .. backup .. "; inspect it before replacing this file."
  end
  if filesystem.exists(path) then
    local moved, move_error = filesystem.rename(path, backup)
    if not moved then
      filesystem.remove(temporary)
      return nil, "Could not preserve " .. path .. ": " .. tostring(move_error)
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
      return nil, "Could not install " .. path .. ": " .. tostring(move_error)
        .. "; could not restore the previous file: " .. tostring(restore_error)
    end
    return nil, "Could not install " .. path .. ": " .. tostring(move_error)
  end
  filesystem.remove(backup)
  return true
end

local function read_file(path)
  local file, reason = io.open(path, "rb")
  if not file then
    return nil, reason
  end
  local data = file:read("*a")
  file:close()
  return data
end

local function valid_relative_path(path)
  if type(path) ~= "string" or path == "" or path:sub(1, 1) == "/" or path:find("\\", 1, true) then
    return false
  end
  for segment in path:gmatch("[^/]+") do
    if segment == "." or segment == ".." then
      return false
    end
  end
  return true
end

local function parse_package(data)
  local files = {}
  for line in data:gmatch("[^\r\n]+") do
    local key, value = line:match("^([%w%-]+):%s*(.-)%s*$")
    if key == "PROGRAM" then
      if not valid_relative_path(value) then
        return nil, "Invalid PROGRAM path in windowmanager/package.tc: " .. value
      end
      local filename = value:match("([^/]+)$")
      table.insert(files, {source = "windowmanager/" .. value, target = "/usr/bin/" .. filename})
    elseif key == "DEPEND" then
      local relative = value:match("^src/lib/(.+)$")
      if not relative or not valid_relative_path(relative) then
        return nil, "Invalid DEPEND path in windowmanager/package.tc: " .. value
      end
      table.insert(files, {
        source = "windowmanager/" .. value,
        target = "/usr/lib/" .. relative,
      })
    end
  end

  if #files == 0 then
    return nil, "windowmanager/package.tc contains no installable files."
  end
  return files
end

local function main()
  if not internet or type(internet.request) ~= "function" then
    error("Could not access the OpenOS Internet API; verify that an Internet Card is installed and enabled.")
  end

  print("Downloading the window-manager package manifest...")
  local manifest_path = "/tmp/windowmanager-package.tc"
  local ok, reason = download(repository .. "/windowmanager/package.tc", manifest_path)
  if not ok then
    error(reason)
  end
  local manifest, read_error = read_file(manifest_path)
  if not manifest then
    error("Could not read package manifest: " .. tostring(read_error))
  end

  local files, parse_error = parse_package(manifest)
  if not files then
    error(parse_error)
  end

  local existing = {}
  for _, entry in ipairs(files) do
    if filesystem.exists(entry.target) then
      existing[#existing + 1] = entry.target
    end
  end
  if filesystem.exists("/usr/bin/windowmanager-install.lua") then
    existing[#existing + 1] = "/usr/bin/windowmanager-install.lua"
  end
  if filesystem.exists("/usr/pkg/windowmanager_pkg.tc") then
    existing[#existing + 1] = "/usr/pkg/windowmanager_pkg.tc"
  end
  if #existing > 0 then
    print("Existing window-manager files will be replaced:")
    for _, path in ipairs(existing) do
      print("  " .. path)
    end
    io.write("Continue and overwrite these program files? [y/N] ")
    if (io.read() or ""):lower() ~= "y" then
      filesystem.remove(manifest_path)
      error("Installation cancelled; existing files were left unchanged.")
    end
  end

  for _, path in ipairs({"/usr/bin", "/usr/lib", "/usr/pkg", "/etc/windowmanager"}) do
    local created, create_error = ensure_directory(path)
    if not created then
      error(create_error)
    end
  end

  for _, entry in ipairs(files) do
    print("Installing " .. entry.target)
    local downloaded, download_error = download(repository .. "/" .. entry.source, entry.target)
    if not downloaded then
      error(download_error)
    end
  end

  if filesystem.exists("/usr/bin/windowmanager-install.lua") then
    local removed, remove_error = filesystem.remove("/usr/bin/windowmanager-install.lua")
    if not removed and filesystem.exists("/usr/bin/windowmanager-install.lua") then
      error("Could not remove the obsolete windowmanager-install command: " .. tostring(remove_error))
    end
  end

  local saved, save_error = write_data("/usr/pkg/windowmanager_pkg.tc", manifest)
  if not saved then
    error("Could not save package manifest: " .. tostring(save_error))
  end
  filesystem.remove(manifest_path)

  local config_paths = {
    "/etc/windowmanager/passwd",
    "/etc/windowmanager/symbol.tbl",
    "/etc/windowmanager/startmenu.tbl",
    "/etc/windowmanager/driver.tbl",
  }
  local existing_configs = 0
  for _, path in ipairs(config_paths) do
    if filesystem.exists(path) then
      existing_configs = existing_configs + 1
    end
  end
  if existing_configs == 0 then
    print("Creating the initial window-manager configuration...")
    shell.execute("windowmanager-setup")
    for _, path in ipairs(config_paths) do
      if not filesystem.exists(path) then
        error("Setup did not create " .. path .. ". Run windowmanager-setup after fixing the reported error.")
      end
    end
  elseif existing_configs ~= #config_paths then
    error("Existing configuration is incomplete. No configuration files were changed; review /etc/windowmanager before running setup.")
  else
    print("Existing window-manager configuration found; leaving it unchanged.")
  end
  print("Window Manager installed and configured. Run 'windowmanager' to start it.")
end

local ok, reason = pcall(main)
if not ok then
  filesystem.remove("/tmp/windowmanager-package.tc")
  filesystem.remove("/tmp/windowmanager-package.tc.part")
  io.stderr:write("Installation failed: " .. tostring(reason) .. "\n")
  os.exit(1)
end
