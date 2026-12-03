# zyringe
A Zig overlay for Minecraft speedrunning on Linux. Similar to [tuxinjector](https://github.com/uku3lig/tuxinjector), zyringe is loaded into Minecraft with `LD_PRELOAD` and hooks GLFW and OpenGL directly. This allows it to function on both Wayland and X11 with no compositor overhead.

At the moment, it handles resizing, mirrors, image/text overlay, rebinding and keybinding. My goal is to develop zyringe to have similar or exact matching functionality to [waywall](https://github.com/tesselslate/waywall), however I'm unsure how long this will really take, as zyringe is mainly for my own personal use. 

As a result of the nature of this project, feature and pull requests are welcome, but I may be picky to fit things into my particular vision for the project.
