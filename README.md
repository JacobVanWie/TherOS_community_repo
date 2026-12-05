# TOCR

Make a pull request with the application you would like to add in a **seperate folder**. Do not remove any other apps in your pull requests.

Read `repo_list.txt` for a list of packages.

## Window Manager

On a fresh OpenOS system with an Internet Card, download and run the standalone installer:

```sh
wget -f https://raw.githubusercontent.com/JacobVanWie/TherOS_community_repo/main/install.lua /tmp/install.lua
lua /tmp/install.lua
```

The installer downloads the window-manager files directly from this repository's `main` branch, saves the package manifest, and prompts to create the initial administrator configuration. It does not require TOCR or Pastebin. When setup completes, start the window manager with `windowmanager`.

To install through TOCR instead, run `tocr -i windowmanager`, then `windowmanager-setup` once before starting it.