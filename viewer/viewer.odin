package viewer

import "core:os/os2"
import "vendor:sdl3"
import "vendor:sdl3/image"
import "core:log"
import "core:fmt"
import "core:path/filepath"
import "core:strings"

WINDOW_WIDTH  :: 1200
WINDOW_HEIGHT :: 900
WINDOW_TITLE  :: "Image Viewer"
WINDOW_FLAGS  :: sdl3.WindowFlags{.RESIZABLE}

ZOOM_MULTIPLIER :: 1.08
ZOOM_MOVE_PIXEL_AMOUNT :: 250

ZOOM_ANIMATION_RATE :: 0.0006
MOVE_ANIMATION_RATE :: 0.0005


CTX :: struct
{
    window: ^sdl3.Window,
    renderer: ^sdl3.Renderer,
    window_texture: ^sdl3.Texture,
}

ctx : CTX

init_sdl :: proc() -> (ok: bool)
{
    sdl_ok := sdl3.Init(sdl3.INIT_VIDEO)
    if !sdl_ok
    {
        log.error("Error initializing SDL3: ", sdl3.GetError())
        return false
    }

    ctx.window = sdl3.CreateWindow(WINDOW_TITLE, WINDOW_WIDTH, WINDOW_HEIGHT, WINDOW_FLAGS)

    if ctx.window == nil
    {
        log.error("Error creating SDL3 window: ", sdl3.GetError())
        return false
    }
    
    ctx.renderer = sdl3.CreateRenderer(ctx.window, nil)
    if ctx.renderer == nil
    {
        log.error("Error creating SDL3 renderer: ", sdl3.GetError())
        return false
    }

    ctx.window_texture = sdl3.CreateTexture(ctx.renderer, .RGBX8888, .TARGET, WINDOW_WIDTH, WINDOW_HEIGHT)
    if ctx.window_texture == nil
    {
        log.error("Error creating SDL3 window texture: ", sdl3.GetError())
        return false
    }
    return true
}

load_image :: proc(file: string) -> ^sdl3.Texture
{
    stream  := sdl3.IOFromFile(fmt.ctprintf("%s", file), "r")
    surface := image.Load_IO(stream, true)
    defer sdl3.DestroySurface(surface)
    texture := sdl3.CreateTextureFromSurface(ctx.renderer,surface)
    return texture
}

list_directory :: proc(dir: string) -> [dynamic]string
{
    file_list : [dynamic]string
    directory, err := os2.open(dir)
    defer os2.close(directory)
    it := os2.read_directory_iterator_create(directory)
    defer os2.read_directory_iterator_destroy(&it)
    for info in os2.read_directory_iterator(&it)
    {
        if strings.has_suffix(info.name, ".png") || strings.has_suffix(info.name, ".jpeg") || strings.has_suffix(info.name, ".jpg")
        {
            buffer := make([]u8, len(info.fullpath))
            copy(buffer[:], info.fullpath)
            append(&file_list, string(buffer))
        }
    }
    return file_list
}

main :: proc ()
{
    context.logger = log.create_console_logger()

    if len(os2.args) < 2
    {
        fmt.println("usage: ", os2.args[0], "<dir>")
        os2.exit(1)
    }

    ok := init_sdl()
    if !ok
    {
        os2.exit(1)
    }
    running : bool = true

    file := os2.args[1]
    dir  :  string

    if !os2.is_dir(file)
    {
        dir = filepath.dir(file)
    } else
    {
        dir = file
    }

    image_files  := list_directory(dir)
    current_image_idx : int = 0

    if !os2.is_dir(file)
    {
        for image, i in image_files
        {
            if filepath.base(image) == filepath.base(file)
            {
                current_image_idx = i
            }
        }
    }

    if len(image_files) <= 0
    {
        fmt.println("directory contains no images")
        os2.exit(1)
    }

    current_image_texture := load_image(image_files[current_image_idx])
    image_texture_cache   := make([]^sdl3.Texture, len(image_files))
    image_texture_cache[current_image_idx] = current_image_texture

    zoom_center_x_target : f32 = WINDOW_WIDTH  / 2
    zoom_center_y_target : f32 = WINDOW_HEIGHT / 2
    zoom_center_x_animate: f32 = zoom_center_x_target
    zoom_center_y_animate: f32 = zoom_center_y_target
    zoom_factor_target   : f32 = 1
    zoom_factor_animate  : f32 = 1

    window_rect: sdl3.FRect
    zoom_rect: sdl3.FRect

    mouse_x: f32 
    mouse_y: f32
    drag_x, drag_y : f32
    mouse_down: bool = false

    mouse_rel_x, mouse_rel_y: f32
    for running
    {
        left_idx, right_idx := current_image_idx - 1, current_image_idx + 1
        if left_idx < 0
        {
            left_idx = len(image_texture_cache) - 1 
        }
        if right_idx >= len(image_texture_cache)
        {
            right_idx = 0
        }
        if image_texture_cache[left_idx] == nil
        {
            image_texture_cache[left_idx] = load_image(image_files[left_idx])
        }
        if image_texture_cache[right_idx] == nil
        {
            image_texture_cache[right_idx] = load_image(image_files[right_idx])
        }

        change_image : bool = false
        event : sdl3.Event
        drag_x = 0
        drag_y = 0
        for sdl3.PollEvent(&event)
        {
            if event.type == .KEY_UP && event.key.key == sdl3.K_ESCAPE
            {
                running = false
            }

            if event.type == .QUIT
            {
                running = false
            }

            if event.type == .KEY_UP && event.key.key == sdl3.K_RIGHT
            {
                change_image = true
                current_image_idx += 1
            }

            if event.type == .KEY_UP && event.key.key == sdl3.K_LEFT
            {
                change_image = true
                current_image_idx -= 1
            }
            if event.type == .MOUSE_WHEEL
            {
                if event.wheel.y >= 1
                {
                    window_x := mouse_x - window_rect.x
                    window_y := mouse_y - window_rect.y
                    if window_x > 0 && window_x < window_rect.w &&
                       window_y > 0 && window_y < window_rect.h
                    {
                        window_x_rel := window_x / window_rect.w - 0.5
                        window_y_rel := window_y / window_rect.h - 0.5
                        move_x := 2 * window_x_rel * ZOOM_MOVE_PIXEL_AMOUNT / zoom_factor_animate
                        move_y := 2 * window_y_rel * ZOOM_MOVE_PIXEL_AMOUNT / zoom_factor_animate
                        zoom_center_x_target += move_x
                        zoom_center_y_target += move_y
                        zoom_factor_target = min(20, zoom_factor_target * ZOOM_MULTIPLIER)
                    }
                }
                if event.wheel.y <= -1
                {
                    zoom_factor_target = max(1, zoom_factor_target / ZOOM_MULTIPLIER)
                }
            }
            if event.type == .WINDOW_RESIZED || event.type == .WINDOW_PIXEL_SIZE_CHANGED
            {
                w, h : i32
                sdl3.GetWindowSize(ctx.window, &w, &h)
                sdl3.DestroyTexture(ctx.window_texture)
                ctx.window_texture = sdl3.CreateTexture(ctx.renderer, .RGBX8888, .TARGET, w, h)
                if ctx.window_texture == nil
                {
                    log.error("Error creating SDL3 window texture: ", sdl3.GetError())
                }
            }
            if event.type == .MOUSE_MOTION
            {
                if mouse_down
                {
                    drag_x += event.motion.xrel
                    drag_y += event.motion.yrel                
                }
                mouse_x = event.motion.x
                mouse_y = event.motion.y
            }
            if event.type == .MOUSE_BUTTON_DOWN
            {
                if event.button.button == 1
                {
                    mouse_down = true
                }
            }
            if event.type == .MOUSE_BUTTON_UP
            {
                if event.button.button == 1
                {
                    mouse_down = false
                }
            }
        }


        for current_image_idx < 0
        {
            current_image_idx +=  len(image_files)
        }
        for current_image_idx >= len(image_files)
        {
            current_image_idx -= len(image_files)
        }

        if (change_image)
        {
            zoom_factor_target  = 1
            zoom_factor_animate = zoom_factor_target
            if image_texture_cache[current_image_idx] == nil
            {
                current_image_texture = load_image(image_files[current_image_idx])
                image_texture_cache[current_image_idx] = current_image_texture
            } else
            {
                current_image_texture = image_texture_cache[current_image_idx]
            }
        }

        window_width, window_height : i32
        image_width, image_height := f32(current_image_texture.w), f32(current_image_texture.h)

        sdl3.GetWindowSize(ctx.window, &window_width, &window_height)
        window_aspect_ratio := f32(window_width) / f32(window_height)

        zoom_factor_animate += (zoom_factor_target - zoom_factor_animate) * ZOOM_ANIMATION_RATE

        zoom_rect.w = image_width / zoom_factor_animate
        zoom_rect.h = image_height / zoom_factor_animate
        zoom_aspect_ratio := zoom_rect.w / zoom_rect.h

        if zoom_aspect_ratio > window_aspect_ratio
        {
            zoom_rect.h = zoom_rect.w / window_aspect_ratio
        } else if window_aspect_ratio > zoom_aspect_ratio
        {
            zoom_rect.w = zoom_rect.h * window_aspect_ratio
        }

        zoom_rect.w = min(zoom_rect.w, image_width)
        zoom_rect.w = max(zoom_rect.w, 0)
        zoom_rect.h = min(zoom_rect.h, image_height)
        zoom_rect.h = max(zoom_rect.h, 0)

        image_ratio_x := zoom_rect.w / f32(window_width)
        image_ratio_y := zoom_rect.h / f32(window_height)
        
        image_ratio   := max(image_ratio_x, image_ratio_y)

        zoom_center_x_target -= drag_x * image_ratio
        zoom_center_y_target -= drag_y * image_ratio

        zoom_center_x_target = min(zoom_center_x_target, image_width - zoom_rect.w / 2)
        zoom_center_x_target = max(zoom_center_x_target, zoom_rect.w / 2)
        zoom_center_y_target = min(zoom_center_y_target, image_height - zoom_rect.h / 2)
        zoom_center_y_target = max(zoom_center_y_target, zoom_rect.h / 2)

        zoom_center_x_animate += (zoom_center_x_target - zoom_center_x_animate) * MOVE_ANIMATION_RATE
        zoom_center_y_animate += (zoom_center_y_target - zoom_center_y_animate) * MOVE_ANIMATION_RATE

        if change_image
        {
            zoom_center_x_animate = zoom_center_x_target
            zoom_center_y_animate = zoom_center_y_target
        }

        zoom_rect.x = zoom_center_x_animate - zoom_rect.w / 2
        zoom_rect.y = zoom_center_y_animate - zoom_rect.h / 2


        window_rect.w = zoom_rect.w / image_ratio
        window_rect.h = zoom_rect.h / image_ratio
        window_rect.x = (f32(window_width) - window_rect.w)  / 2
        window_rect.y = (f32(window_height) - window_rect.h) / 2
        sdl3.RenderClear(ctx.renderer)
        sdl3.RenderTexture(ctx.renderer, current_image_texture, &zoom_rect, &window_rect)
        sdl3.RenderPresent(ctx.renderer)
    }

    for texture in image_texture_cache
    {
        sdl3.DestroyTexture(texture)
    }
    for file in image_files
    {
        delete(file)
    }
    delete(image_files)
    delete(image_texture_cache)
}

