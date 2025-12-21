# Minimal Image Viewer

Minimal image viewer in odin using SDL3 and SDL3 image

## Usage
When passed a filename the viewer will try to display the given file. If the corresponding file is not a recognized image format or a directory was passed, it will display the first image found in the given directory.

Use Arrow left/right to cycle through all images in the opened directory.

ESC to quit.

## Building
Navigate to `viewer` directory and run `odin build .`
Requires `sdl3` and `sdl3_image` libraries
