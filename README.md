# zyringe
> [!WARNING]
> This is **not** legal in any speedrunning context (yet). There is still a long way to go before this is allowed to be used.

A Zig overlay for Minecraft speedrunning on Linux.
Similar to [tuxinjector](https://github.com/uku3lig/tuxinjector), zyringe is loaded into Minecraft with `LD_PRELOAD` and hooks GLFW and OpenGL directly, so it works on both Wayland and X11 with no compositor overhead.

My goal is for zyringe to match the functionality of [waywall](https://github.com/tesselslate/waywall). It's mainly for my own personal use, so I'm not sure how long that will take. Feature requests and pull requests are welcome, but I may be picky about fitting them into my vision for the project.

## Features
- **Modes**, dictating window resolution & allowing for sensitivity changes (e.g. boat eye)
- **Mirrors**, for showing pie chart or counters in said modes
- **Images and text**, for measuring overlay and (potentially) NBB results
- **Keybinds**, for changing modes (and more) and **rebinds** for keys/mouse

## Stuff I plan on doing
- Native stronghold calculation
    - waywall does this much more effectively by allowing Ninjabrain Bot to be embedded over the window, due to it being a compositor. However, zyringe hooks the game's GLFW directly, so it can only draw inside Minecraft's window. I'll probably do this by either:
        - recreating the Ninjabrain Bot UI in game (or something that looks and functions similarly), with the results taken from the API of the actual calculator, or
        - porting the calculation code to Zig itself, essentially making my own one, and just vendoring that as a library into zyringe
    - Either way, it's going to take me a while, and for now I'm just going to deal with Ninjabrain Bot being on my second monitor until I have more motivation to deal with this specific issue.
- Non-GLFW remapping and rebinding
    - justin and I had a pretty lengthy discussion in Linuxcord about this, and to me it seems like I would be best off finding a way to effectively apply remaps and custom xkb layouts outside of GLFW injection due to upcoming rule discussions and whatnot. Once again this is something that will take me quite a long time and that I am not prepared to change just yet, but it will probably have to happen for legality's sake in the future.
- Moving State Output functionality to Hermes
    - State Output is marked as planned for obsoletion within the year, so this is a pretty trivial change. I don't know why I didn't do this in the first place, but we all make mistakes. I'll probably get to this within the week (date is 4th Dec 2026 as of writing).

## Requirements
- LuaJIT (`libluajit-5.1.so.2`)
- [State Output](https://github.com/tildejustin/state-output), optional, for game state
- libxkbcommon and libxcb, optional, for keyboard layouts and NBB clipboard support

## Build
```
zig build --release
```
Requires Zig 0.17.1+, build will end up in `zig-out/lib/libzyringe.so`.

## Usage
Edit your instance in Prism Launcher, go to **Settings → Environment Variables → Add**, and set `LD_PRELOAD` to:
```
/path/to/libzyringe.so
```

If you already preload something else, such as jemalloc, put both in the same `LD_PRELOAD`, separated by a `:`:
```
/path/to/libjemalloc.so:/path/to/libzyringe.so
```

You can edit your config in `$XDG_CONFIG_HOME/zyringe/config.lua` (99.9% of the time this will be `~/.config/zyringe/config.lua`).
