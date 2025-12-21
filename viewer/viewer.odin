package viewer

import "core:os/os2"
import "vendor:sdl3"
import "vendor:sdl3/image"
import "core:log"
import "core:fmt"
import "core:path/filepath"
import "core:c"
import "core:strings"
import "base:runtime"

REFRESH_HZ             :: 60.0

WINDOW_WIDTH           :: 1200
WINDOW_HEIGHT          :: 900
WINDOW_TITLE           :: "Image Viewer"
WINDOW_FLAGS           :: sdl3.WindowFlags{.RESIZABLE}

ZOOM_MULTIPLIER        :: 1.08
ZOOM_MOVE_PIXEL_AMOUNT :: 100
ZOOM_MOVE_PERCENT      :: 10

ZOOM_THRESHOLD_X       :: 0.15
ZOOM_THRESHOLD_Y       :: 0.15

ZOOM_ANIMATION_RATE    :: 0.1
MOVE_ANIMATION_RATE    :: 0.1


CTX :: struct
{
    window: ^sdl3.Window,
    renderer: ^sdl3.Renderer,
    window_texture: ^sdl3.Texture,
}

ctx : CTX
file_selected: bool = false

loaded_file :: struct
{
    loaded: bool,
    is_image: bool,
    file: string,
    texture: ^sdl3.Texture,
}

SDLGetSecondsBetween :: proc(a: u64, b: u64) -> f32
{
    return f32(b - a) / f32(sdl3.GetPerformanceFrequency())
}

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

load_image_as_texture :: proc(file: string) -> ^sdl3.Texture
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
            buffer := make([]u8, len(info.fullpath))
            copy(buffer[:], info.fullpath[:])
            append(&file_list, string(buffer))
    }
    return file_list
}

FileDialogCallback : sdl3.DialogFileCallback = proc "c" (userdata: rawptr, files: [^]cstring, filter: c.int)
{
    a := cast(^string)userdata
    if files == nil
    {
        os2.exit(1)
    }
    context = runtime.default_context()
    a^ = strings.clone_from_cstring(files[0])
    file_selected = true
}

main :: proc ()
{
    context.logger = log.create_console_logger()

    file: string

    ok := init_sdl()
    if !ok
    {
        os2.exit(1)
    }
    image_filter : []sdl3.DialogFileFilter = {{name="Images", pattern="png;jpg;jpeg;webp"}}
    if len(os2.args) < 2
    {
        sdl3.ShowOpenFileDialog(FileDialogCallback, &file, ctx.window, raw_data(image_filter), 1, nil, false)
        for !file_selected
        {
            sdl3.PumpEvents()
        }
    } else
    {
        file = os2.args[1]
    }

    directory: string

    if !os2.is_dir(file)
    {
        directory = filepath.dir(file)
    } else
    {
        directory = file
    }

    files  := list_directory(directory)

    images := make([]loaded_file, len(files))
    current_image_idx : int = -1

    for filename, i in files
    {
        images[i].file = filename
        if filepath.base(filename) == filepath.base(file)
        {
            texture := load_image_as_texture(filename)
            if texture != nil
            {
                current_image_idx = i
                images[current_image_idx].is_image = true
                images[current_image_idx].loaded   = true
                images[current_image_idx].texture  = texture
            }
        }
    }

    if current_image_idx == -1
    {
        for image, i in images
        {
            texture := load_image_as_texture(image.file)
            if texture != nil
            {
                current_image_idx = i
                images[current_image_idx].is_image = true
                images[current_image_idx].loaded   = true
                images[current_image_idx].texture  = texture
                break
            }
        }
    }
    
    if current_image_idx == -1
    {
        fmt.println("directory contains no images")
        os2.exit(1)
    }

    current_image_texture := images[current_image_idx].texture

    Zoom :: struct
    {
        center_x_target : f32,
        center_y_target : f32,
        center_x_animate: f32,
        center_y_animate: f32,
        factor_target   : f32,
        factor_animate  : f32,
    }
    zoom : Zoom
    zoom.center_x_target = WINDOW_WIDTH  / 2
    zoom.center_y_target = WINDOW_HEIGHT / 2
    zoom.center_x_animate= zoom.center_x_target
    zoom.center_y_animate= zoom.center_y_target
    zoom.factor_target   = 1
    zoom.factor_animate  = 1

    window_rect: sdl3.FRect
    zoom_rect: sdl3.FRect

    mouse_x: f32 
    mouse_y: f32
    drag_x : f32
    drag_y : f32
    mouse_down: bool = false

    mouse_rel_x: f32
    mouse_rel_y: f32

    running : bool = true

    seconds_per_frame: f32 = 1.0/REFRESH_HZ
    last_counter : u64 = sdl3.GetPerformanceCounter()
    for running
    {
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
                if current_image_idx >= len(images)
                {
                    current_image_idx = 0
                }

                for !images[current_image_idx].is_image
                {
                    current_image_idx += 1
                    if current_image_idx >= len(images)
                    {
                        current_image_idx = 0
                    }
                }
            }

            if event.type == .KEY_UP && event.key.key == sdl3.K_LEFT
            {
                current_image_idx -= 1
                if current_image_idx < 0
                {
                    current_image_idx = len(images) - 1
                }
                change_image = true
                for !images[current_image_idx].is_image
                {
                    current_image_idx -= 1
                    if current_image_idx < 0
                    {
                        current_image_idx = len(images) - 1
                    }
                }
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
                        zoom_pixel_move_x := window_rect.w / (zoom.factor_target * zoom.factor_target)
                        zoom_pixel_move_y := window_rect.h / (zoom.factor_target * zoom.factor_target)

                        zoom_center_move_x : f32 = 0
                        zoom_center_move_y : f32 = 0
                        if window_x_rel > ZOOM_THRESHOLD_X || window_x_rel < -ZOOM_THRESHOLD_X 
                        {
                            zoom_center_move_x = window_x_rel * zoom_pixel_move_x 
                        }
                        if window_y_rel >  ZOOM_THRESHOLD_Y || window_y_rel < -ZOOM_THRESHOLD_Y
                        {
                            zoom_center_move_y = zoom_pixel_move_y * window_y_rel  
                        }
                        zoom.center_x_target += zoom_center_move_x
                        zoom.center_y_target += zoom_center_move_y
                        zoom.factor_target = min(20, zoom.factor_target * ZOOM_MULTIPLIER)
                    }
                }
                if event.wheel.y <= -1
                {
                    zoom.factor_target = max(1, zoom.factor_target / ZOOM_MULTIPLIER)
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

        if (change_image)
        {
            zoom.factor_target  = 1
            zoom.factor_animate = zoom.factor_target
            if images[current_image_idx].texture == nil
            {
                panic("trying to display non image file")
            } else
            {
                current_image_texture = images[current_image_idx].texture
            }
        }

        window_width :  i32
        window_height:  i32
        image_width  := f32(current_image_texture.w) 
        image_height := f32(current_image_texture.h)

        sdl3.GetWindowSize(ctx.window, &window_width, &window_height)
        window_aspect_ratio := f32(window_width) / f32(window_height)

        zoom.factor_animate += (zoom.factor_target - zoom.factor_animate) * ZOOM_ANIMATION_RATE

        zoom_rect.w = image_width / zoom.factor_animate
        zoom_rect.h = image_height / zoom.factor_animate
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

        zoom.center_x_target -= drag_x * image_ratio
        zoom.center_y_target -= drag_y * image_ratio

        zoom.center_x_target = min(zoom.center_x_target, image_width - zoom_rect.w / 2)
        zoom.center_x_target = max(zoom.center_x_target, zoom_rect.w / 2)
        zoom.center_y_target = min(zoom.center_y_target, image_height - zoom_rect.h / 2)
        zoom.center_y_target = max(zoom.center_y_target, zoom_rect.h / 2)

        zoom.center_x_animate += (zoom.center_x_target - zoom.center_x_animate) * MOVE_ANIMATION_RATE
        zoom.center_y_animate += (zoom.center_y_target - zoom.center_y_animate) * MOVE_ANIMATION_RATE

        if change_image
        {
            zoom.center_x_animate = zoom.center_x_target
            zoom.center_y_animate = zoom.center_y_target
        }

        zoom_rect.x = zoom.center_x_animate - zoom_rect.w / 2
        zoom_rect.y = zoom.center_y_animate - zoom_rect.h / 2

        window_rect.w = zoom_rect.w / image_ratio
        window_rect.h = zoom_rect.h / image_ratio
        window_rect.x = (f32(window_width) - window_rect.w)  / 2
        window_rect.y = (f32(window_height) - window_rect.h) / 2
        sdl3.RenderClear(ctx.renderer)
        sdl3.RenderTexture(ctx.renderer, current_image_texture, &zoom_rect, &window_rect)
        sdl3.RenderPresent(ctx.renderer)

        left_idx, right_idx := current_image_idx - 1, current_image_idx + 1
        if left_idx < 0
        {
            left_idx = len(images) - 1 
        }
        if right_idx >= len(images)
        {
            right_idx = 0
        }

        for !(images[left_idx].is_image && images[left_idx].loaded)
        {
            images[left_idx].texture = load_image_as_texture(images[left_idx].file)
            images[left_idx].loaded = true
            if images[left_idx].texture == nil
            {
                images[left_idx].is_image = false
                left_idx -= 1
            }
            else
            {
                images[left_idx].is_image = true
            }
            if left_idx < 0
            {
                left_idx = len(images) - 1 
            }
        }
        for !(images[right_idx].is_image && images[right_idx].loaded)
        {
            images[right_idx].texture = load_image_as_texture(images[right_idx].file)
            images[right_idx].loaded = true
            if images[right_idx].texture == nil
            {
                images[right_idx].is_image = false
                right_idx += 1
            } else
            {
                images[right_idx].is_image = true
            }
            if right_idx >= len(images)
            {
                right_idx = 0
            }
        }

        seconds_elapsed := SDLGetSecondsBetween(last_counter, sdl3.GetPerformanceCounter())
        for seconds_elapsed < seconds_per_frame
        {
            seconds_to_wait := seconds_per_frame - seconds_elapsed
            sdl3.Delay(u32(seconds_to_wait * 1000 - 1))
            seconds_elapsed = SDLGetSecondsBetween(last_counter, sdl3.GetPerformanceCounter())
        }
        for seconds_elapsed < seconds_per_frame
        {
            seconds_elapsed = SDLGetSecondsBetween(last_counter, sdl3.GetPerformanceCounter())
        }
        last_counter = sdl3.GetPerformanceCounter()
    }

    for image in images
    {
        sdl3.DestroyTexture(image.texture)
    }
    for file in files
    {
        delete(file)
    }
    delete(files)
    delete(images)
}

