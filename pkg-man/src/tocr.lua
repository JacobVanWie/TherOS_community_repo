local shell = require("shell")
local fs    = require("filesystem")
local function get_internet_api()
  local loaded, api = pcall(require, "internet")
  if loaded and type(api) == "table" and type(api.request) == "function" then
    return api
  end

  local loaded_component, component = pcall(require, "component")
  if not loaded_component then
    return nil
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
local int = get_internet_api()

local args, ops = shell.parse(...)

local help = [[
TherOS Community Repository (TOCR) Package Manager
Usage:
tocr -i, --install (package(s)) -- Installs the specified packages
tocr -r, --remove (package(s))  -- removes the specified packages from the system
tocr -s, --search (package)     -- searches for a package in the repository
tocr -u, --upgrade              -- upgrades all installed packages
tocr -l, --list                 -- list all repository packages
tocr -a, --all                  -- list all installed packages
tocr -h, --help                 -- displays this help message


Internet card required to install/update/list repository.
]]

local function replace_file(temporary, file)
  local backup = file .. ".bak"
  if fs.exists(backup) then
    fs.remove(temporary)
    return nil, "Recovery backup exists at " .. backup .. "; inspect it before replacing this file."
  end
  if fs.exists(file) then
    local moved, move_error = fs.rename(file, backup)
    if not moved then
      fs.remove(temporary)
      return nil, "Could not preserve existing " .. file .. ": " .. tostring(move_error)
    end
  end

  local moved, move_error = fs.rename(temporary, file)
  if not moved then
    local restored, restore_error = true, nil
    if fs.exists(backup) then
      restored, restore_error = fs.rename(backup, file)
    end
    fs.remove(temporary)
    if not restored then
      return nil, "Could not install " .. file .. ": " .. tostring(move_error)
        .. "; could not restore the previous file: " .. tostring(restore_error)
    end
    return nil, "Could not install " .. file .. ": " .. tostring(move_error)
  end
  fs.remove(backup)
  return true
end

local function install_from_internet(url, file)
  if not int then
    return nil, "Could not access the OpenOS Internet API; verify that an Internet Card is installed and enabled."
  end
  if type(int.request) ~= "function" then
    return nil, "Internet component does not provide HTTP requests."
  end

  local directory = file:match("^(.*)/[^/]+$")
  if directory and directory ~= "" and not fs.exists(directory) then
    local created, create_error = fs.makeDirectory(directory)
    if not created then
      return nil, "Could not create " .. directory .. ": " .. tostring(create_error)
    end
  end

  local ok, response, request_error = pcall(int.request, url)
  if not ok then
    return nil, "HTTP request failed: " .. tostring(response)
  end
  if not response then
    return nil, "HTTP request failed: " .. tostring(request_error)
  end
  local response_type = type(response)
  if response_type ~= "function" and response_type ~= "table" and response_type ~= "userdata" then
    return nil, "HTTP request returned an invalid response stream (" .. response_type .. ")."
  end
  local response_metatable = getmetatable(response)
  local callable_response = response_type == "function"
    or (type(response_metatable) == "table" and type(response_metatable.__call) == "function")

  local temporary = file .. ".part"
  fs.remove(temporary)
  local output, open_error = io.open(temporary, "wb")
  if not output then
    return nil, "Could not open " .. temporary .. ": " .. tostring(open_error)
  end

  local bytes = 0
  local success, err = pcall(function()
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
        error("HTTP response returned a non-string chunk")
      end
      local wrote, write_error = output:write(chunk)
      if not wrote then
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
      err = close_error
    end
  end

  local closed, close_error = output:close()
  if not success then
    fs.remove(temporary)
    return nil, "Error during download: " .. tostring(err)
  end
  if closed == false or close_error ~= nil then
    fs.remove(temporary)
    return nil, "Could not close " .. temporary .. ": " .. tostring(close_error)
  end
  if bytes == 0 then
    fs.remove(temporary)
    return nil, "The server returned an empty response."
  end

  return replace_file(temporary, file)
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

local function parse_manifest(data)
  local fields = {}
  for line in data:gmatch("[^\r\n]+") do
    local key, value = line:match("^([%w%-]+):%s*(.-)%s*$")
    if key then
      fields[key] = fields[key] or {}
      table.insert(fields[key], value)
    end
  end
  return fields
end

local function relative_source_path(path)
  if type(path) ~= "string" or path == "" or path:sub(1, 1) == "/"
    or path:find("\\", 1, true) or path:find("[%c]") then
    return nil
  end
  for part in path:gmatch("[^/]+") do
    if part == "." or part == ".." then
      return nil
    end
  end
  return path
end

local function source_filename(source)
  local path = source:gsub("[?#].*$", ""):gsub("/+$", "")
  local filename = path:match("([^/]+)$")
  if not filename or filename == "." or filename == ".."
    or not filename:match("^[%w_.%-]+$") then
    return nil
  end
  return filename
end

local function install_package(package, installed, installing)
  if type(package) ~= "string" or not package:match("^[%w_.%-]+$") or package == "." or package == ".." then
    return nil, "Invalid package name: " .. tostring(package)
  end
  if installed[package] then
    return true
  end
  if installing[package] then
    return nil, "Dependency cycle includes " .. package
  end
  installing[package] = true

  local manifest_path = "/usr/pkg/" .. package .. "_pkg.tc"
  local staged_manifest = "/tmp/tocr-" .. package .. "-package.tc"
  local downloaded, download_error = install_from_internet(
    "https://raw.githubusercontent.com/JacobVanWie/TherOS_community_repo/main/" .. package .. "/package.tc",
    staged_manifest
  )
  if not downloaded then
    installing[package] = nil
    return nil, "Could not fetch package.tc for " .. package .. ": " .. tostring(download_error)
  end
  local data, read_error = read_file(staged_manifest)
  if not data then
    fs.remove(staged_manifest)
    installing[package] = nil
    return nil, "Could not read package manifest for " .. package .. ": " .. tostring(read_error)
  end
  local fields = parse_manifest(data)
  if not fields.NAME or not fields.VERSION then
    fs.remove(staged_manifest)
    installing[package] = nil
    return nil, "Downloaded package manifest is invalid."
  end

  for _, dependency in ipairs(fields.DEPEND or {}) do
    local source = relative_source_path(dependency)
    local relative = source and source:match("^src/lib/(.+)$")
    if not relative then
      fs.remove(staged_manifest)
      installing[package] = nil
      return nil, "Invalid library dependency path: " .. dependency
    end
    local target = "/usr/lib/" .. relative
    downloaded, download_error = install_from_internet(
      "https://raw.githubusercontent.com/JacobVanWie/TherOS_community_repo/main/" .. package .. "/" .. source,
      target
    )
    if not downloaded then
      fs.remove(staged_manifest)
      installing[package] = nil
      return nil, "Could not install dependency " .. dependency .. ": " .. tostring(download_error)
    end
  end

  for _, source in ipairs(fields["DEPEND-source"] or {}) do
    local filename = source_filename(source)
    if source:match("^https://") == nil then
      installing[package] = nil
      fs.remove(staged_manifest)
      return nil, "Dependency source must use HTTPS: " .. source
    end
    if not filename or filename == "" then
      fs.remove(staged_manifest)
      installing[package] = nil
      return nil, "Could not identify dependency filename from " .. source
    end
    downloaded, download_error = install_from_internet(source, "/usr/lib/" .. filename)
    if not downloaded then
      fs.remove(staged_manifest)
      installing[package] = nil
      return nil, "Could not install dependency " .. source .. ": " .. tostring(download_error)
    end
  end

  for _, dependency in ipairs(fields["DEPEND-package"] or {}) do
    local dependency_installed, dependency_error = install_package(dependency, installed, installing)
    if not dependency_installed then
      fs.remove(staged_manifest)
      installing[package] = nil
      return nil, dependency_error
    end
  end

  for _, program in ipairs(fields.PROGRAM or {}) do
    local source = relative_source_path(program)
    local filename = source and source:match("([^/]+)$")
    if not filename then
      fs.remove(staged_manifest)
      installing[package] = nil
      return nil, "Invalid program path: " .. program
    end
    downloaded, download_error = install_from_internet(
      "https://raw.githubusercontent.com/JacobVanWie/TherOS_community_repo/main/" .. package .. "/" .. source,
      "/usr/bin/" .. filename
    )
    if not downloaded then
      fs.remove(staged_manifest)
      installing[package] = nil
      return nil, "Could not install program " .. program .. ": " .. tostring(download_error)
    end
  end

  for _, source in ipairs(fields["PROGRAM-source"] or {}) do
    local filename = source_filename(source)
    if source:match("^https://") == nil then
      installing[package] = nil
      fs.remove(staged_manifest)
      return nil, "Program source must use HTTPS: " .. source
    end
    if not filename or filename == "" then
      fs.remove(staged_manifest)
      installing[package] = nil
      return nil, "Could not identify program filename from " .. source
    end
    downloaded, download_error = install_from_internet(source, "/usr/bin/" .. filename)
    if not downloaded then
      fs.remove(staged_manifest)
      installing[package] = nil
      return nil, "Could not install program " .. source .. ": " .. tostring(download_error)
    end
  end

  if package == "windowmanager" and fs.exists("/usr/bin/windowmanager-install.lua") then
    local removed, remove_error = fs.remove("/usr/bin/windowmanager-install.lua")
    if not removed and fs.exists("/usr/bin/windowmanager-install.lua") then
      fs.remove(staged_manifest)
      installing[package] = nil
      return nil, "Could not remove the obsolete windowmanager-install command: " .. tostring(remove_error)
    end
  end

  local manifest_installed, manifest_error = replace_file(staged_manifest, manifest_path)
  if not manifest_installed then
    installing[package] = nil
    return nil, "Could not record package installation: " .. tostring(manifest_error)
  end
  installing[package] = nil
  installed[package] = true
  return true
end



if ops.h or ops.help or not next(ops) then
    print(help)
end
if ops.i or ops.install then
  for _, directory in ipairs({"/usr/bin", "/usr/lib", "/usr/pkg"}) do
    local created, reason = fs.makeDirectory(directory)
    if not created and not fs.exists(directory) then
      print("Could not create " .. directory .. ": " .. tostring(reason))
      return
    end
  end
  if #args == 0 then
    print("Specify at least one package to install.")
    return
  end
  print("You are installing the following packages:")
  for _, package in ipairs(args) do
    print(package)
  end
  io.write("Do you want to continue? [Y/n] ")
  if (io.read() or ""):lower() == "n" then
    print("Operation cancelled.")
    return
  end

  local installed, installing = {}, {}
  for _, package in ipairs(args) do
    io.write("Installing " .. tostring(package) .. "... ")
    local ok, reason = install_package(package, installed, installing)
    if not ok then
      print("[FAILED]\n" .. tostring(reason))
      return
    end
    print("[DONE]")
  end
end
local function remove_package(package)
  if type(package) ~= "string" or not package:match("^[%w_.%-]+$") or package == "." or package == ".." then
    return nil, "Invalid package name: " .. tostring(package)
  end
  local manifest_path = "/usr/pkg/" .. package .. "_pkg.tc"
  local data, reason = read_file(manifest_path)
  if not data then
    return nil, "Cannot open " .. manifest_path .. ": " .. tostring(reason)
  end
  local fields = parse_manifest(data)
  local programs = {}
  for _, program in ipairs(fields.PROGRAM or {}) do
    table.insert(programs, program)
  end
  for _, source in ipairs(fields["PROGRAM-source"] or {}) do
    table.insert(programs, source)
  end
  for _, program in ipairs(programs) do
    local filename = source_filename(program)
    if filename then
      local path = "/usr/bin/" .. filename
      fs.remove(path)
      if fs.exists(path) then
        return nil, "Could not remove " .. path
      end
    end
  end
  fs.remove(manifest_path)
  if fs.exists(manifest_path) then
    return nil, "Could not remove " .. manifest_path
  end
  return true
end

if ops.r or ops.remove then
  io.write("The following packages will be removed: ")
  for _, package in ipairs(args) do
    io.write(tostring(package), " ")
  end
  io.write("\nDo you want to continue? [y/N] ")
  if (io.read() or ""):lower() ~= "y" then
    print("Operation cancelled.")
    return
  end
  for _, package in ipairs(args) do
    io.write("Removing " .. tostring(package) .. "... ")
    local removed, reason = remove_package(package)
    if removed then
      print("[DONE]")
    else
      print("[FAILED]\n" .. tostring(reason))
    end
  end
end
if ops.l or ops.list then
	local downloaded, reason = install_from_internet(
	  "https://raw.githubusercontent.com/JacobVanWie/TherOS_community_repo/main/repo_list.txt",
	  "/tmp/repo_list.txt"
	)
	if not downloaded then
	  print("Could not fetch repository list: " .. tostring(reason))
	else
	  local data, read_error = read_file("/tmp/repo_list.txt")
	  fs.remove("/tmp/repo_list.txt")
	  if not data then
	    print("Could not read repository list: " .. tostring(read_error))
	  else
	    print(data)
	  end
	end
end
if ops.b or ops.build then
	print("Preparing to build TherOS...")
	print("Looking for theros-core and theros-apps packages. (1/6)")
	local missing_packages = {}
	if not fs.exists("/usr/pkg/theros-core_pkg.tc") then
		print("Not found theros-core_pkg.tc")
		table.insert(missing_packages, "theros-core")
	end
	if not fs.exists("/usr/pkg/theros-apps_pkg.tc") then
		print("Not found theros-apps_pkg.tc")
		table.insert(missing_packages, "theros-apps")
	end
	if #missing_packages > 0 then
	  io.write("Install the missing packages? [Y/n] ")
	  if (io.read() or ""):lower() == "n" then
	    print("Build cancelled.")
	    return
	  end
	  for _, package in ipairs(missing_packages) do
	    local ok, reason = install_package(package, {}, {})
	    if not ok then
	      print("Could not install " .. package .. ": " .. tostring(reason))
	      return
	    end
	  end
	end

	print("Creating directories... (2/6)")
	for _, directory in ipairs({"/sys/apps", "/sys/.config", "/sys/env", "/sys/util", "/lib", "/boot"}) do
	  local created, reason = fs.makeDirectory(directory)
	  if not created and not fs.exists(directory) then
	    print("Could not create " .. directory .. ": " .. tostring(reason))
	    return
	  end
	end
	local function copy_required(source, target)
	  local copied, reason = fs.copy(source, target)
	  if not copied then
	    print("Could not copy " .. source .. " to " .. target .. ": " .. tostring(reason))
	    return false
	  end
	  return true
	end
	io.write("Tier 1/2 compatibility? [y/n]")
	local compat = (io.read() or ""):lower()
	print("Copying config files... (3/6)")
	local config_source = "/usr/lib/general.tc"
	if compat:lower() == "y" then
	  config_source = "/usr/lib/gn-t1compat.tc"
	end
	if not copy_required(config_source, "/sys/.config/general.tc")
	  or not copy_required("/usr/lib/version.tc", "/sys/.config/version.tc") then return end
	print("Copying libraries... (4/6)")
	local libraries = {"conlib.lua", "centertext.lua", "theros.lua", "fsutils.lua"}
	for _, library in ipairs(libraries) do
		print("> " .. library)
		if not copy_required("/usr/lib/" .. library, "/lib/" .. library) then return end
	end
	print("Copying apps... (5/6)")
	local apps = {"installer.lua", "program_installer.lua", "file_manager.lua", "manual.lua"}
	for _, app in ipairs(apps) do
		print("> " .. app)
		if not copy_required("/usr/bin/" .. app, "/sys/apps/" .. app) then return end
	end
	print("Copying env, therterm, boot... (6/6)")
	if not copy_required("/usr/bin/main.lua", "/sys/env/main.lua")
	  or not copy_required("/usr/bin/therterm.lua", "/sys/util/therterm.lua")
	  or not copy_required("/usr/bin/94_therboot.lua", "/boot/94_therboot.lua") then return end
	io.write("Done. Reboot? [Y/n]")
	local yn = (io.read() or ""):lower()
	if yn:lower() ~= "n" then
		print("Rebooting...")
		require("computer").shutdown(true)
	end
end
if ops.a or ops.all then
  print("Listing all installed packages:")
  if not fs.exists("/usr/pkg") then
    print("No packages are installed.")
  else
    for file in fs.list("/usr/pkg") do
      print(file)
    end
  end
end
local function parse_version(version)
  local parts = {}
  for part in version:gmatch("[^.]+") do
    table.insert(parts, tonumber(part) or 0)
  end
  while #parts < 3 do
    table.insert(parts, 0)
  end
  return parts
end


local function is_version_newer(local_ver, remote_ver)
  local lv = parse_version(local_ver)
  local rv = parse_version(remote_ver)
  local len = math.max(#lv, #rv)
  for i = 1, len do
    local l = lv[i] or 0
    local r = rv[i] or 0
    if r > l then return true end
    if r < l then return false end
  end
  return false
end

local function upgrade_package(package, file)
  local local_path = "/usr/pkg/" .. file
  local local_data, local_error = read_file(local_path)
  if not local_data then
    print("Could not read " .. local_path .. ": " .. tostring(local_error))
    return
  end
  local local_version = first_field(parse_manifest(local_data), "VERSION")
  local remote_temp = "/tmp/latest_package.tc"
  local downloaded, download_error = install_from_internet(
    "https://raw.githubusercontent.com/JacobVanWie/TherOS_community_repo/main/" .. package .. "/package.tc",
    remote_temp
  )
  if not downloaded then
    print("Could not fetch latest info for " .. package .. ": " .. tostring(download_error))
    return
  end

  local remote_data, remote_error = read_file(remote_temp)
  fs.remove(remote_temp)
  if not remote_data then
    print("Could not read latest info for " .. package .. ": " .. tostring(remote_error))
    return
  end
  local remote_fields = parse_manifest(remote_data)
  local remote_version = first_field(remote_fields, "VERSION")
  if not remote_version then
    print("No VERSION in remote package for " .. package .. ", skipping.")
    return
  end

  if not local_version or is_version_newer(local_version, remote_version) then
    print("Upgrading " .. package .. " from " .. (local_version or "unknown") .. " to " .. remote_version .. "...")
    io.write("Continue? [Y/n] ")
    if (io.read() or ""):lower() == "n" then
      print("Skipping " .. package)
      return
    end
    local upgraded, upgrade_error = install_package(package, {}, {})
    if not upgraded then
      print("Could not upgrade " .. package .. ": " .. tostring(upgrade_error))
    end
    return
  end

  print(package .. " is up to date, checking dependencies...")
  for _, dependency in ipairs(remote_fields.DEPEND or {}) do
    local relative = dependency:match("^src/lib/(.+)$")
    if relative and not fs.exists("/usr/lib/" .. relative) then
      print("Missing dependency: " .. dependency)
      local repaired, repair_error = install_package(package, {}, {})
      if not repaired then
        print("Could not repair " .. package .. ": " .. tostring(repair_error))
      end
      return
    end
  end
end

if ops.u or ops.upgrade then
  print("Preparing all packages upgrade...")
  local packages = {}
  for file in fs.list("/usr/pkg") do
    local package = file:match("^(.-)_pkg%.tc$")
    if package then
      table.insert(packages, {name = package, file = file})
    end
  end
  for _, package in ipairs(packages) do
    upgrade_package(package.name, package.file)
  end
  return
end

--installedlist:write(tblstring(packages))
--installedlist:close()
