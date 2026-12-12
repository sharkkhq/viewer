-- ImageViewer.app controller (Kahlua Lua 5.5)
-- Dark-first elementary OS 8 studio viewer for PNG, VEX v1, and .app icons.
-- Uses strictly freestanding Kahlua stdlib (no table.sort, string.byte, string.format).

local ZOOM_STEPS = {
    { size = 32,  cls = "zoom-32"  },
    { size = 48,  cls = "zoom-48"  },
    { size = 64,  cls = "zoom-64"  },
    { size = 96,  cls = "zoom-96"  },
    { size = 128, cls = "zoom-128" },
    { size = 192, cls = "zoom-192" },
    { size = 256, cls = "zoom-256" },
    { size = 384, cls = "zoom-384" },
    { size = 512, cls = "zoom-512" },
    { size = 640, cls = "zoom-640" },
    { size = 768, cls = "zoom-768" }
}

local FIT_PNG_MAX_IDX   = 8  -- 384 pt comfortable fit inside 900x620 canvas
local FIT_VEC_SMALL_IDX = 7  -- 256 pt crisp vector presentation for icon canvases
local FIT_VEC_LARGE_IDX = 8  -- 384 pt for larger vector artboards

-- Built-in curated elementary VEX v1 system icon showcase (explicit mode)
local SHOWCASE_ITEMS = {
    { name = "icon.vex",                          title = "Image Viewer",         kind = "bundle", icon = "multimedia-photo-viewer"     },
    { name = "multimedia-photo-viewer.vex",       title = "Photos & Media",       kind = "icon",   icon = "multimedia-photo-viewer"     },
    { name = "preferences-desktop-wallpaper.vex", title = "Desktop Wallpaper",    kind = "icon",   icon = "preferences-desktop-wallpaper" },
    { name = "preferences-desktop-display.vex",   title = "Display Calibration",  kind = "icon",   icon = "preferences-desktop-display" },
    { name = "accessories-calculator.vex",        title = "Calculator",           kind = "icon",   icon = "accessories-calculator"      },
    { name = "accessories-text-editor.vex",       title = "Code Editor",          kind = "icon",   icon = "accessories-text-editor"     },
    { name = "utilities-terminal.vex",            title = "Terminal",             kind = "icon",   icon = "utilities-terminal"          },
    { name = "system-file-manager.vex",           title = "Files",                kind = "icon",   icon = "system-file-manager"         },
    { name = "preferences-system.vex",            title = "System Settings",      kind = "icon",   icon = "preferences-system"          },
    { name = "multitasking-view.vex",             title = "Multitasking View",    kind = "icon",   icon = "multitasking-view"           },
    { name = "applications-development.vex",      title = "Developer Showcase",   kind = "icon",   icon = "applications-development"    },
    { name = "system-software-install.vex",       title = "Software Bundles",     kind = "icon",   icon = "system-software-install"     }
}

-- ---- Application State ----

local view_mode      = "welcome"  -- "welcome" | "canvas" | "error"
local source_mode    = "folder"   -- "folder" | "showcase"
local current_dir    = "/Home/Pictures"
local siblings       = {}         -- { path, name, size, ext, is_app }
local sibling_idx    = 0
local showcase_idx   = 1
local active_media   = nil        -- { path, dir, name, ext, media_kind, format_short, format_long, pill, unit, width, height, bytes }
local last_error     = nil        -- { path, dir, name, ext, title, detail }

local zoom_idx       = FIT_VEC_SMALL_IDX
local zoom_mode      = "fit"      -- "fit" | "100" | "custom"
local inspector_open = false
local backdrop_mode  = 0          -- 0 = Checker, 1 = Dark, 2 = Light
local is_dark_theme  = false

local STAGE_THEME_IDS = {
    "viewer-root",
    "workspace-split",
    "stage-stack",
    "page-welcome",
    "page-canvas",
    "canvas-scroll",
    "stage-center",
    "page-error",
    "artwork-frame"
}

-- ---- Pure Path, Format & Natural Collation Helpers ----

local function normalize_path(path)
    if path == nil or path == "" then
        return ""
    end
    local p = path
    if string.sub(p, 1, 1) ~= "/" then
        p = "/" .. p
    end
    local n = string.len(p)
    while n > 1 and string.sub(p, n, n) == "/" do
        p = string.sub(p, 1, n - 1)
        n = n - 1
    end
    return p
end

local function parent_dir_of(path)
    local p = normalize_path(path)
    local n = string.len(p)
    if n <= 1 then
        return "/"
    end
    local last = 0
    for i = 1, n do
        if string.sub(p, i, i) == "/" then
            last = i
        end
    end
    if last <= 1 then
        return "/"
    end
    return string.sub(p, 1, last - 1)
end

local function basename_of(path)
    local p = normalize_path(path)
    local n = string.len(p)
    if n == 0 then
        return ""
    end
    local last = 0
    for i = 1, n do
        if string.sub(p, i, i) == "/" then
            last = i
        end
    end
    if last == 0 then
        return p
    end
    if last >= n then
        return p
    end
    return string.sub(p, last + 1, n)
end

local function join_path(dir, name)
    local d = normalize_path(dir)
    if d == "" or d == "/" then
        return "/" .. name
    end
    return d .. "/" .. name
end

local function ext_lower(name)
    if name == nil then
        return ""
    end
    local n = string.len(name)
    local dot = 0
    for i = n, 2, -1 do
        local c = string.sub(name, i, i)
        if c == "." then
            dot = i
            break
        elseif c == "/" then
            break
        end
    end
    if dot == 0 or dot >= n then
        return ""
    end
    return string.lower(string.sub(name, dot + 1, n))
end

local function is_digit(ch)
    return ch >= "0" and ch <= "9"
end

-- Natural filename collation (case-insensitive, numeric runs compared numerically: img2 < img10)
local function natural_less(a, b)
    local la = string.lower(a or "")
    local lb = string.lower(b or "")
    local na = string.len(la)
    local nb = string.len(lb)
    local ia = 1
    local ib = 1

    while ia <= na and ib <= nb do
        local ca = string.sub(la, ia, ia)
        local cb = string.sub(lb, ib, ib)
        if is_digit(ca) and is_digit(cb) then
            local ja = ia
            while ja <= na and is_digit(string.sub(la, ja, ja)) do
                ja = ja + 1
            end
            local jb = ib
            while jb <= nb and is_digit(string.sub(lb, jb, jb)) do
                jb = jb + 1
            end
            local sa = string.sub(la, ia, ja - 1)
            local sb = string.sub(lb, ib, jb - 1)
            local sla = string.len(sa)
            local slb = string.len(sb)

            local za = 1
            while za < sla and string.sub(sa, za, za) == "0" do
                za = za + 1
            end
            local zb = 1
            while zb < slb and string.sub(sb, zb, zb) == "0" do
                zb = zb + 1
            end

            local ta = string.sub(sa, za, sla)
            local tb = string.sub(sb, zb, slb)
            local lta = string.len(ta)
            local ltb = string.len(tb)
            if lta ~= ltb then
                return lta < ltb
            end
            if ta ~= tb then
                return ta < tb
            end
            if sla ~= slb then
                return sla < slb
            end
            ia = ja
            ib = jb
        else
            if ca ~= cb then
                return ca < cb
            end
            ia = ia + 1
            ib = ib + 1
        end
    end

    if na ~= nb then
        return na < nb
    end
    return (a or "") < (b or "")
end

-- Pure-Lua insertion sort (Kahlua has no table.sort; fast for <= 64 GFS dir entries)
local function sort_siblings(list)
    local n = #list
    for i = 2, n do
        local key = list[i]
        local j = i - 1
        while j >= 1 and natural_less(key.name, list[j].name) do
            list[j + 1] = list[j]
            j = j - 1
        end
        list[j + 1] = key
    end
end

local function is_supported_entry(ent, allow_hidden)
    if type(ent) ~= "table" or type(ent.name) ~= "string" then
        return false
    end
    local name = ent.name
    if name == "" or name == "." or name == ".." then
        return false
    end
    if (not allow_hidden) and string.sub(name, 1, 1) == "." then
        return false
    end
    local ext = ext_lower(name)
    if ent.is_app or ext == "app" then
        return true
    end
    if ent.is_dir then
        return false
    end
    return ext == "png" or ext == "jpg" or ext == "jpeg" or ext == "qoi" or ext == "vex" or ext == "vexb"
end

local function format_int_commas(n)
    local s = tostring(math.floor(n or 0))
    local len = string.len(s)
    if len <= 3 then
        return s
    end
    local parts = {}
    local first = len % 3
    if first == 0 then
        first = 3
    end
    table.insert(parts, string.sub(s, 1, first))
    local i = first + 1
    while i <= len do
        table.insert(parts, string.sub(s, i, i + 2))
        i = i + 3
    end
    return table.concat(parts, ",")
end

local function format_bytes(bytes)
    local b = math.floor(bytes or 0)
    if b <= 0 then
        return "0 B"
    elseif b >= 1048576 then
        local tenths = math.floor((b * 10) / 1048576)
        local whole = math.floor(tenths / 10)
        local frac = tenths % 10
        return tostring(whole) .. "." .. tostring(frac) .. " MiB (" .. format_int_commas(b) .. " B)"
    elseif b >= 1024 then
        local tenths = math.floor((b * 10) / 1024)
        local whole = math.floor(tenths / 10)
        local frac = tenths % 10
        return tostring(whole) .. "." .. tostring(frac) .. " KiB (" .. format_int_commas(b) .. " B)"
    end
    return format_int_commas(b) .. " B"
end

-- ---- Zoom Calculations ----

local function current_native_span()
    if source_mode == "showcase" then
        return 64
    end
    if active_media ~= nil then
        local w = active_media.width or 64
        local h = active_media.height or 64
        local span = math.max(w, h)
        if span < 1 then
            span = 64
        end
        return span
    end
    return 64
end

local function compute_100_zoom_idx()
    local span = current_native_span()
    local best_idx = 1
    local best_diff = math.abs(ZOOM_STEPS[1].size - span)
    for i = 2, #ZOOM_STEPS do
        local diff = math.abs(ZOOM_STEPS[i].size - span)
        if diff < best_diff then
            best_diff = diff
            best_idx = i
        end
    end
    return best_idx
end

local function compute_fit_zoom_idx()
    local span = current_native_span()
    if source_mode == "folder" and active_media ~= nil and active_media.media_kind == "png" then
        -- Never upscale small raster PNGs beyond 100% on initial open
        if span <= ZOOM_STEPS[FIT_PNG_MAX_IDX].size then
            return compute_100_zoom_idx()
        end
        return FIT_PNG_MAX_IDX
    end
    -- VEX v1 vectors & .app icons scale analytically at full Retina clarity
    if span > ZOOM_STEPS[FIT_VEC_SMALL_IDX].size then
        return FIT_VEC_LARGE_IDX
    end
    return FIT_VEC_SMALL_IDX
end

local function current_zoom_pct()
    local z = ZOOM_STEPS[zoom_idx]
    if z == nil then
        return 100
    end
    local span = current_native_span()
    local pct = math.floor((z.size * 100 + math.floor(span / 2)) / span)
    if pct < 1 then
        pct = 1
    end
    return pct
end

local function apply_zoom_classes(target_id, active_cls)
    for i = 1, #ZOOM_STEPS do
        local cls = ZOOM_STEPS[i].cls
        if cls == active_cls then
            ui_add_class(target_id, cls)
        else
            ui_remove_class(target_id, cls)
        end
    end
end

-- ---- Active Item Helpers ----

local function active_path()
    if source_mode == "folder" then
        if view_mode == "canvas" and active_media ~= nil then
            return active_media.path
        elseif view_mode == "error" and last_error ~= nil then
            return last_error.path
        end
    elseif source_mode == "showcase" then
        local sc = SHOWCASE_ITEMS[showcase_idx]
        if sc ~= nil then
            return sc.name
        end
    end
    return nil
end

local function active_ext()
    if source_mode == "folder" then
        if view_mode == "canvas" and active_media ~= nil then
            return active_media.ext or ""
        elseif view_mode == "error" and last_error ~= nil then
            return last_error.ext or ""
        end
    end
    return ""
end

local function current_list_counts()
    if source_mode == "showcase" then
        return showcase_idx, #SHOWCASE_ITEMS
    end
    return sibling_idx, #siblings
end

-- ---- UI Sync Helpers ----

local function sync_backdrop_ui()
    ui_remove_class("artwork-frame", "checkerboard-dark")
    ui_remove_class("artwork-frame", "checkerboard-light")
    ui_remove_class("artwork-frame", "backdrop-dark")
    ui_remove_class("artwork-frame", "backdrop-light")

    if backdrop_mode == 0 then
        ui_add_class("artwork-frame", is_dark_theme and "checkerboard-dark" or "checkerboard-light")
        ui_add_class("btn-checker", "is-active")
    elseif backdrop_mode == 1 then
        ui_add_class("artwork-frame", "backdrop-dark")
        ui_remove_class("btn-checker", "is-active")
    else
        ui_add_class("artwork-frame", "backdrop-light")
        ui_remove_class("btn-checker", "is-active")
    end
    ui_set_value("prop-backdrop", backdrop_mode)
end

local function apply_theme(dark)
    is_dark_theme = (dark == true)
    for i = 1, #STAGE_THEME_IDS do
        if is_dark_theme then
            ui_add_class(STAGE_THEME_IDS[i], "stage-dark")
        else
            ui_remove_class(STAGE_THEME_IDS[i], "stage-dark")
        end
    end
    sync_backdrop_ui()
end

local function set_backdrop_mode(mode)
    local m = math.floor(mode or 0)
    if m < 0 then m = 0 end
    if m > 2 then m = 2 end
    backdrop_mode = m
    sync_backdrop_ui()
end

local function sync_inspector_visibility()
    if inspector_open and view_mode ~= "welcome" then
        ui_remove_class("inspector-drawer", "hidden")
        ui_add_class("btn-info", "is-active")
    else
        ui_add_class("inspector-drawer", "hidden")
        ui_remove_class("btn-info", "is-active")
    end
end

local function update_inspector()
    if view_mode == "welcome" then
        return
    end

    local idx, total = current_list_counts()
    local pos_str = "—"
    if total > 0 and idx > 0 then
        pos_str = tostring(idx) .. " of " .. tostring(total)
        if source_mode == "showcase" then
            pos_str = pos_str .. " (System Icons)"
        end
    elseif total > 0 then
        pos_str = tostring(total) .. " in folder"
    end

    if view_mode == "error" and last_error ~= nil then
        ui_set_text("prop-format-pill", "ERR")
        ui_set_text("prop-name", last_error.name)
        ui_set_text("prop-path", last_error.dir)
        ui_set_text("prop-format", last_error.title)
        ui_set_text("prop-dims", "—")
        ui_set_text("prop-size", "—")
        ui_set_text("prop-zoom", "—")
        ui_set_text("prop-pos", pos_str)

        ui_set_disabled("btn-prop-copy", false)
        if last_error.ext == "vex" then
            ui_remove_class("btn-prop-code", "hidden")
        else
            ui_add_class("btn-prop-code", "hidden")
        end
        ui_remove_class("btn-prop-files", "hidden")
        sync_backdrop_ui()
        return
    end

    local pct_str = tostring(current_zoom_pct()) .. "%"
    local zoom_str = pct_str
    if zoom_mode == "fit" then
        zoom_str = pct_str .. " (Fit)"
    elseif zoom_mode == "100" then
        zoom_str = pct_str .. " (Actual Size)"
    end

    if source_mode == "showcase" then
        local sc = SHOWCASE_ITEMS[showcase_idx]
        if sc == nil then
            return
        end
        ui_set_text("prop-format-pill", "VEX")
        ui_set_text("prop-name", sc.name)
        ui_set_text("prop-path", "System Icon Pack (icons.vpk)")
        ui_set_text("prop-format", "VEX v1 Linear-Light Vector")
        ui_set_text("prop-dims", "64 × 64 pt")
        ui_set_text("prop-size", "Shared RO Asset")
        ui_set_text("prop-zoom", zoom_str)
        ui_set_text("prop-pos", pos_str)

        ui_set_disabled("btn-prop-copy", false)
        ui_add_class("btn-prop-code", "hidden")
        ui_add_class("btn-prop-files", "hidden")
        sync_backdrop_ui()
        return
    end

    if active_media ~= nil then
        local dims = tostring(active_media.width) .. " × " .. tostring(active_media.height) .. " " .. active_media.unit
        ui_set_text("prop-format-pill", active_media.pill)
        ui_set_text("prop-name", active_media.name)
        ui_set_text("prop-path", active_media.dir)
        ui_set_text("prop-format", active_media.format_long)
        ui_set_text("prop-dims", dims)
        ui_set_text("prop-size", format_bytes(active_media.bytes))
        ui_set_text("prop-zoom", zoom_str)
        ui_set_text("prop-pos", pos_str)

        ui_set_disabled("btn-prop-copy", false)
        if active_media.ext == "vex" then
            ui_remove_class("btn-prop-code", "hidden")
        else
            ui_add_class("btn-prop-code", "hidden")
        end
        ui_remove_class("btn-prop-files", "hidden")
        sync_backdrop_ui()
    end
end

local function update_action_bar()
    if view_mode == "welcome" then
        ui_add_class("bottom-bar", "hidden")
        return
    end

    ui_remove_class("bottom-bar", "hidden")
    local idx, total = current_list_counts()
    local has_prev = false
    local has_next = false

    if total > 1 then
        if idx <= 0 then
            -- Errored non-media file inside a folder with valid siblings
            has_prev = true
            has_next = true
        else
            has_prev = (idx > 1)
            has_next = (idx < total)
        end
    elseif total == 1 and idx == 0 then
        has_prev = true
        has_next = true
    end

    ui_set_disabled("btn-prev", not has_prev)
    ui_set_disabled("btn-next", not has_next)
    ui_set_disabled("btn-err-prev", not has_prev)
    ui_set_disabled("btn-err-next", not has_next)

    if total > 0 and idx > 0 then
        ui_set_text("nav-counter", tostring(idx) .. " / " .. tostring(total))
    elseif total > 0 then
        ui_set_text("nav-counter", "— / " .. tostring(total))
    else
        ui_set_text("nav-counter", "1 / 1")
    end

    local in_canvas = (view_mode == "canvas")
    ui_set_disabled("btn-checker", not in_canvas)
    ui_set_disabled("btn-zoom-out", (not in_canvas) or (zoom_idx <= 1))
    ui_set_disabled("btn-zoom-in", (not in_canvas) or (zoom_idx >= #ZOOM_STEPS))
    ui_set_disabled("btn-zoom-fit", not in_canvas)
    ui_set_disabled("btn-zoom-100", not in_canvas)

    if in_canvas and zoom_mode == "fit" then
        ui_add_class("btn-zoom-fit", "is-active")
    else
        ui_remove_class("btn-zoom-fit", "is-active")
    end

    if in_canvas and zoom_mode == "100" then
        ui_add_class("btn-zoom-100", "is-active")
    else
        ui_remove_class("btn-zoom-100", "is-active")
    end
end

local function render_canvas_view()
    local z = ZOOM_STEPS[zoom_idx]
    if z == nil then
        return
    end
    local pct_str = tostring(current_zoom_pct()) .. "%"

    if source_mode == "folder" and active_media ~= nil then
        ui_add_class("bundle-artwork", "hidden")
        ui_add_class("pack-artwork", "hidden")
        ui_remove_class("media-canvas", "hidden")
        apply_zoom_classes("media-canvas", z.cls)

        local dims = tostring(active_media.width) .. "×" .. tostring(active_media.height)
        ui_set_text("hdr-title", active_media.name)
        ui_set_text("hdr-badge", active_media.format_short .. " · " .. dims .. " · " .. pct_str)
        ui_remove_class("hdr-badge", "hidden")
    elseif source_mode == "showcase" then
        local sc = SHOWCASE_ITEMS[showcase_idx]
        if sc == nil then
            return
        end
        if sc.kind == "bundle" then
            ui_remove_class("bundle-artwork", "hidden")
            ui_add_class("media-canvas", "hidden")
            ui_add_class("pack-artwork", "hidden")
            apply_zoom_classes("bundle-artwork", z.cls)
        else
            ui_add_class("bundle-artwork", "hidden")
            ui_add_class("media-canvas", "hidden")
            ui_remove_class("pack-artwork", "hidden")
            ui_set_icon("pack-artwork", sc.icon)
            apply_zoom_classes("pack-artwork", z.cls)
        end

        ui_set_text("hdr-title", sc.name)
        ui_set_text("hdr-badge", "VEX v1 · 64×64 · " .. pct_str)
        ui_remove_class("hdr-badge", "hidden")
    end

    ui_set_disabled("btn-info", false)
    sync_backdrop_ui()
    sync_inspector_visibility()
    update_action_bar()
    update_inspector()
end

local function enter_welcome_state()
    view_mode = "welcome"
    active_media = nil
    last_error = nil
    inspector_open = false

    ui_set_active("stage-stack", "page-welcome")
    ui_set_text("hdr-title", "Image Viewer")
    ui_add_class("hdr-badge", "hidden")
    ui_set_disabled("btn-info", true)
    sync_inspector_visibility()
    update_action_bar()
end

local function show_error_state(path, base, ext, title, detail)
    view_mode = "error"
    active_media = nil
    last_error = {
        path = path,
        dir = parent_dir_of(path),
        name = base,
        ext = ext,
        title = title,
        detail = detail
    }

    ui_set_active("stage-stack", "page-error")
    ui_set_text("hdr-title", base ~= "" and base or "Image Viewer")
    ui_set_text("hdr-badge", "Unable to Open")
    ui_remove_class("hdr-badge", "hidden")
    ui_set_text("err-title", title)
    ui_set_text("err-detail", detail)

    if ext == "vex" then
        ui_remove_class("btn-err-code", "hidden")
    else
        ui_add_class("btn-err-code", "hidden")
    end

    if #siblings > 1 or (#siblings == 1 and sibling_idx == 0) then
        ui_remove_class("err-nav-row", "hidden")
    else
        ui_add_class("err-nav-row", "hidden")
    end

    ui_set_disabled("btn-info", false)
    sync_inspector_visibility()
    update_action_bar()
    update_inspector()
end

-- ---- GFS Sibling Discovery & Media Loading ----

local function scan_directory_siblings(dir, allow_hidden)
    local list = {}
    local raw = ui_list_dir(dir)
    if type(raw) == "table" then
        for i = 1, #raw do
            local ent = raw[i]
            if is_supported_entry(ent, allow_hidden) then
                local name = ent.name
                table.insert(list, {
                    path = join_path(dir, name),
                    name = name,
                    size = ent.size or 0,
                    ext = ext_lower(name),
                    is_app = ent.is_app or (ext_lower(name) == "app")
                })
            end
        end
    end
    sort_siblings(list)
    return list
end

local function find_sibling_index(list, target_path, target_base)
    for i = 1, #list do
        if list[i].path == target_path or list[i].name == target_base then
            return i
        end
    end
    return 0
end

local function make_error_copy(base, ext)
    if ext == "png" or ext == "jpg" or ext == "jpeg" or ext == "qoi" then
        return "Unable to Decode Image",
               "“" .. base .. "” appears damaged, truncated, or exceeds viewer limits."
    elseif ext == "vex" or ext == "vexb" then
        return "Invalid VEX v1 Graphic",
               "“" .. base .. "” could not be parsed as valid VEX v1 vector artwork."
    elseif ext == "app" then
        return "Unable to Open App Icon",
               "“" .. base .. "” does not contain a readable VEX v1 icon."
    end
    return "Unsupported File Format",
           "“" .. base .. "” is not a supported PNG, JPEG, QOI, VEX v1, or .app image file."
end

local function build_media_record(path, dir, base, ext, res, fallback_bytes)
    local is_png = (res.kind == "png")
    local format_short = "VEX v1"
    local format_long = "VEX v1 Text Vector"
    local pill = "VEX"
    local unit = "pt"

    if is_png then
        if ext == "jpg" or ext == "jpeg" then
            format_short = "JPEG"
            format_long = "JPEG Image (Raster)"
            pill = "JPEG"
        elseif ext == "qoi" then
            format_short = "QOI"
            format_long = "QOI Image (Lossless Raster)"
            pill = "QOI"
        else
            format_short = "PNG"
            format_long = "PNG Image (Raster)"
            pill = "PNG"
        end
        unit = "px"
    elseif ext == "app" then
        format_short = ".APP"
        format_long = "App Bundle Icon (VEX v1)"
        pill = ".APP"
        unit = "pt"
    elseif ext == "vexb" then
        format_short = "VEXB"
        format_long = "VEX v1 Binary Vector"
        pill = "VEXB"
        unit = "pt"
    end

    local b = res.bytes or 0
    if b <= 0 and fallback_bytes ~= nil then
        b = fallback_bytes
    end

    return {
        path = path,
        dir = dir,
        name = base,
        ext = ext,
        media_kind = res.kind or "vex",
        format_short = format_short,
        format_long = format_long,
        pill = pill,
        unit = unit,
        width = res.width or 64,
        height = res.height or 64,
        bytes = b
    }
end

local function open_gfs_path(raw_path, silent)
    local path = normalize_path(raw_path)
    if path == "" then
        return false
    end

    local dir = parent_dir_of(path)
    local base = basename_of(path)
    local ext = ext_lower(base)
    local allow_hidden = (string.len(base) > 0 and string.sub(base, 1, 1) == ".")

    source_mode = "folder"
    current_dir = dir

    -- 1. Load media immediately for instant paint or immediate inline error routing
    local res = ui_load_media("media-canvas", path)

    -- 2. Enumerate supported siblings in parent_dir with natural collation
    siblings = scan_directory_siblings(dir, allow_hidden)
    sibling_idx = find_sibling_index(siblings, path, base)

    if res and res.ok then
        -- Graceful fallback if ui_list_dir returned nil or file was beyond cap
        if sibling_idx == 0 then
            table.insert(siblings, {
                path = path,
                name = base,
                size = res.bytes or 0,
                ext = ext,
                is_app = (ext == "app")
            })
            sort_siblings(siblings)
            sibling_idx = find_sibling_index(siblings, path, base)
        end

        local sib = siblings[sibling_idx]
        local fallback_bytes = (sib ~= nil) and sib.size or 0
        active_media = build_media_record(path, dir, base, ext, res, fallback_bytes)
        last_error = nil

        -- Reset zoom to Fit on open; preserve backdrop_mode & inspector_open
        zoom_mode = "fit"
        zoom_idx = compute_fit_zoom_idx()
        view_mode = "canvas"
        ui_set_active("stage-stack", "page-canvas")
        render_canvas_view()

        if not silent then
            ui_show_toast("Opened " .. base)
        end
        return true
    end

    local err_title, err_detail = make_error_copy(base, ext)
    show_error_state(path, base, ext, err_title, err_detail)
    return false
end

local function load_sibling_at(target_idx)
    if target_idx < 1 or target_idx > #siblings then
        return
    end
    local sib = siblings[target_idx]
    sibling_idx = target_idx
    local res = ui_load_media("media-canvas", sib.path)
    if res and res.ok then
        active_media = build_media_record(sib.path, current_dir, sib.name, sib.ext, res, sib.size)
        last_error = nil
        zoom_mode = "fit"
        zoom_idx = compute_fit_zoom_idx()
        view_mode = "canvas"
        ui_set_active("stage-stack", "page-canvas")
        render_canvas_view()
    else
        local err_title, err_detail = make_error_copy(sib.name, sib.ext)
        show_error_state(sib.path, sib.name, sib.ext, err_title, err_detail)
    end
end

local function jump_sibling(target_idx)
    if view_mode == "welcome" then
        return
    end
    if source_mode == "showcase" then
        local n = #SHOWCASE_ITEMS
        if n == 0 then
            return
        end
        local idx = target_idx
        if idx < 1 then idx = 1 end
        if idx > n then idx = n end
        if idx == showcase_idx and view_mode == "canvas" then
            return
        end
        showcase_idx = idx
        zoom_mode = "fit"
        zoom_idx = compute_fit_zoom_idx()
        view_mode = "canvas"
        ui_set_active("stage-stack", "page-canvas")
        render_canvas_view()
        return
    end

    local n = #siblings
    if n == 0 then
        return
    end
    local idx = target_idx
    if idx < 1 then idx = 1 end
    if idx > n then idx = n end
    if idx == sibling_idx and view_mode == "canvas" then
        return
    end
    load_sibling_at(idx)
end

local function step_sibling(delta)
    if view_mode == "welcome" then
        return
    end
    if source_mode == "showcase" then
        jump_sibling(showcase_idx + delta)
        return
    end
    local n = #siblings
    if n == 0 then
        return
    end
    if sibling_idx == 0 then
        if delta > 0 then
            jump_sibling(1)
        else
            jump_sibling(n)
        end
        return
    end
    jump_sibling(sibling_idx + delta)
end

local function set_zoom(idx, mode)
    if view_mode ~= "canvas" then
        return
    end
    local clamped = idx
    if clamped < 1 then clamped = 1 end
    if clamped > #ZOOM_STEPS then clamped = #ZOOM_STEPS end
    zoom_idx = clamped
    zoom_mode = mode or "custom"
    render_canvas_view()
end

-- ---- UI Callbacks ----

function on_open()
    ui_show_file_chooser("open", current_dir, "", "on_file_chosen")
end

function on_file_chosen(path)
    if path == nil or path == "" then
        return
    end
    open_gfs_path(path, false)
end

function on_browse_icons()
    source_mode = "showcase"
    showcase_idx = 1
    active_media = nil
    last_error = nil
    zoom_mode = "fit"
    zoom_idx = compute_fit_zoom_idx()
    view_mode = "canvas"
    ui_set_active("stage-stack", "page-canvas")
    render_canvas_view()
end

function on_prev()
    step_sibling(-1)
end

function on_next()
    step_sibling(1)
end

function on_first()
    jump_sibling(1)
end

function on_last()
    local _, total = current_list_counts()
    if total > 0 then
        jump_sibling(total)
    end
end

function on_zoom_out()
    if view_mode ~= "canvas" then
        return
    end
    set_zoom(zoom_idx - 1, "custom")
end

function on_zoom_in()
    if view_mode ~= "canvas" then
        return
    end
    set_zoom(zoom_idx + 1, "custom")
end

function on_zoom_fit()
    if view_mode ~= "canvas" then
        return
    end
    set_zoom(compute_fit_zoom_idx(), "fit")
end

function on_zoom_100()
    if view_mode ~= "canvas" then
        return
    end
    set_zoom(compute_100_zoom_idx(), "100")
end

function on_toggle_checker()
    if view_mode ~= "canvas" then
        return
    end
    if backdrop_mode == 0 then
        set_backdrop_mode(1)
    else
        set_backdrop_mode(0)
    end
end

function on_backdrop_mode(idx)
    if idx == nil then
        return
    end
    set_backdrop_mode(idx)
end

function on_toggle_info()
    if view_mode == "welcome" then
        return
    end
    inspector_open = not inspector_open
    sync_inspector_visibility()
    if inspector_open then
        update_inspector()
    end
end

function on_close_info()
    if not inspector_open then
        return
    end
    inspector_open = false
    sync_inspector_visibility()
end

local function open_app(bundle_path, arg)
    if app ~= nil and app.open ~= nil then
        app:open(bundle_path, arg)
    else
        ui_launch_app(bundle_path)
    end
end

function on_copy_path()
    local p = active_path()
    if p == nil or p == "" then
        return
    end
    if clipboard ~= nil and clipboard.set ~= nil then
        clipboard:set(p)
    else
        ui_clipboard_copy(p)
    end
    ui_show_toast("File path copied")
end

function on_copy_image()
    if source_mode ~= "folder" then
        return
    end
    local p = active_path()
    if p == nil or p == "" then
        return
    end
    if clipboard ~= nil and clipboard.offer ~= nil then
        clipboard:offer({
            ["ruby/storage-file"] = { file = p },
            ["ruby/file-path"] = p,
            ["text/plain"] = p
        })
        ui_show_toast("Copied image (zero-copy)")
    else
        ui_clipboard_copy(p)
        ui_show_toast("File path copied")
    end
end

function on_reload()
    if source_mode ~= "folder" then
        return
    end
    local p = active_path()
    if p == nil or p == "" then
        return
    end
    local ok = open_gfs_path(p, true)
    if ok then
        ui_show_toast("Reloaded " .. basename_of(p))
    end
end

function on_open_in_code()
    local p = active_path()
    if source_mode ~= "folder" or active_ext() ~= "vex" or p == nil or p == "" then
        return
    end
    open_app("/Applications/Code.app", p)
end

function on_show_in_files()
    local p = active_path()
    if source_mode ~= "folder" or p == nil or p == "" then
        return
    end
    open_app("/Applications/Files.app", p)
end

function on_open_menu()
    local has_canvas = (view_mode == "canvas")
    local has_file = (source_mode == "folder" and active_path() ~= nil)
    local is_vex_text = (source_mode == "folder" and active_ext() == "vex")
    local can_zoom_in = has_canvas and (zoom_idx < #ZOOM_STEPS)
    local can_zoom_out = has_canvas and (zoom_idx > 1)

    local checker_icon = "view-grid-symbolic"
    if backdrop_mode == 0 then
        checker_icon = "object-select-symbolic"
    end
    local info_icon = "dialog-information-symbolic"
    if inspector_open then
        info_icon = "object-select-symbolic"
    end

    -- Exactly 16 entries (Milotic MAX_MENU_ITEMS = 16)
    ui_show_menu({
        anchor = "btn-menu",
        placement = "bottom-end",
        on_select = "on_menu_action",
        items = {
            { id = "open",      label = "Open File…",          icon = "document-open-symbolic",           accel = "Ctrl+O" },
            { separator = true },
            { id = "zoom_fit",  label = "Zoom to Fit",         icon = "zoom-fit-best-symbolic",           accel = "0",            disabled = not has_canvas },
            { id = "zoom_100",  label = "Actual Size (100%)",  icon = "zoom-original-symbolic",           accel = "1",            disabled = not has_canvas },
            { id = "zoom_in",   label = "Zoom In",             icon = "zoom-in-symbolic",                 accel = "+",            disabled = not can_zoom_in },
            { id = "zoom_out",  label = "Zoom Out",            icon = "zoom-out-symbolic",                accel = "-",            disabled = not can_zoom_out },
            { separator = true },
            { id = "checker",    label = "Show Transparency Grid", icon = checker_icon,                    accel = "T",            disabled = not has_canvas },
            { id = "info",       label = "Image Properties",       icon = info_icon,                       accel = "Ctrl+I",       disabled = (view_mode == "welcome") },
            { id = "reload",     label = "Reload File",            icon = "view-refresh-symbolic",         accel = "F5",           disabled = not has_file },
            { id = "copy_image", label = "Copy Image",             icon = "edit-copy-symbolic",            accel = "Ctrl+C",       disabled = not has_file },
            { id = "copy_path",  label = "Copy File Path",         icon = "edit-copy-symbolic",            accel = "Ctrl+Shift+C", disabled = (view_mode == "welcome") },
            { id = "icons",      label = "Browse System Icons",    icon = "image-x-generic-symbolic" },
            { id = "open_code",  label = "Open in Code",           icon = "accessories-text-editor-symbolic", accel = "Ctrl+E",    disabled = not is_vex_text },
            { id = "files",      label = "Show in Files",          icon = "folder-open-symbolic",                                  disabled = not has_file },
            { id = "close",      label = "Close Window",           icon = "window-close-symbolic",         accel = "Ctrl+W" }
        }
    })
end

function on_menu_action(action_id)
    if action_id == "open" then
        on_open()
    elseif action_id == "zoom_fit" then
        on_zoom_fit()
    elseif action_id == "zoom_100" then
        on_zoom_100()
    elseif action_id == "zoom_in" then
        on_zoom_in()
    elseif action_id == "zoom_out" then
        on_zoom_out()
    elseif action_id == "checker" then
        on_toggle_checker()
    elseif action_id == "info" then
        on_toggle_info()
    elseif action_id == "reload" then
        on_reload()
    elseif action_id == "copy_image" then
        on_copy_image()
    elseif action_id == "copy_path" then
        on_copy_path()
    elseif action_id == "icons" then
        on_browse_icons()
    elseif action_id == "open_code" then
        on_open_in_code()
    elseif action_id == "files" then
        on_show_in_files()
    elseif action_id == "close" then
        ui_close()
    end
end

function on_key(key, mods)
    local k = string.lower(key or "")
    local m = mods or 0
    local shift = (m % 2) == 1
    local ctrl = (math.floor(m / 4) % 2) == 1

    if ctrl and k == "o" then
        on_open()
    elseif ctrl and (k == "w" or k == "q") then
        ui_close()
    elseif ctrl and shift and k == "c" then
        on_copy_path()
    elseif ctrl and (not shift) and k == "c" then
        on_copy_image()
    elseif ctrl and k == "i" then
        on_toggle_info()
    elseif ctrl and k == "e" then
        on_open_in_code()
    elseif (not ctrl) and k == "i" then
        on_toggle_info()
    elseif k == "+" or k == "=" then
        on_zoom_in()
    elseif k == "-" then
        on_zoom_out()
    elseif k == "0" or ((not ctrl) and k == "f") then
        on_zoom_fit()
    elseif k == "1" then
        on_zoom_100()
    elseif k == "left" or k == "backspace" or k == "page_up" then
        on_prev()
    elseif k == "right" or k == "space" or k == "page_down" then
        on_next()
    elseif k == "home" then
        on_first()
    elseif k == "end" then
        on_last()
    elseif (not ctrl) and k == "t" then
        on_toggle_checker()
    elseif k == "f5" then
        on_reload()
    elseif k == "escape" then
        -- Forgiving HIG Esc: close Inspector first, else snap to Fit; never quit window
        if inspector_open then
            on_close_info()
        elseif view_mode == "canvas" and zoom_mode ~= "fit" then
            on_zoom_fit()
        end
    end
end

-- ---- Drag-and-Drop (Outbound Lazy DataOffer & Inbound Zero-Copy Drop) ----

function on_drag_start(node_id, x_pt, y_pt)
    if drag == nil or drag.file == nil then
        return
    end
    if source_mode ~= "folder" or view_mode ~= "canvas" then
        return
    end
    local p = active_path()
    if p == nil or p == "" then
        return
    end
    if node_id == "media-canvas" or node_id == "artwork-frame" or node_id == "stage-center" or node_id == "canvas-scroll" then
        drag:file(p, { label = basename_of(p) })
    end
end

function on_drop(offer, x_pt, y_pt)
    if offer == nil or offer.has == nil or offer.get == nil then
        return
    end
    if offer:has("ruby/file-path") then
        offer:get("ruby/file-path", function(path, err)
            if type(path) == "string" and path ~= "" then
                open_gfs_path(path, false)
            end
        end)
        return
    end
    local mime = nil
    if offer:has("ruby/storage-file") then
        mime = "ruby/storage-file"
    elseif offer:has("image/vnd.ruby.vex") then
        mime = "image/vnd.ruby.vex"
    elseif offer:has("image/png") then
        mime = "image/png"
    end
    if mime == nil then
        return
    end
    offer:get(mime, function(reader, err)
        if type(reader) == "table" and reader.load_media ~= nil then
            local res = reader:load_media("media-canvas")
            local sz = (reader.size ~= nil) and reader:size() or 0
            if reader.close ~= nil then
                reader:close()
            end
            if res == nil or res.ok ~= false then
                local kind = (res ~= nil and res.kind) or ((mime == "image/png") and "png" or "vex")
                local ext = (kind == "png") and "png" or "vex"
                local rec_res = (type(res) == "table") and res or { ok = true, kind = kind, width = 256, height = 256, bytes = sz }
                source_mode = "folder"
                siblings = {}
                sibling_idx = 0
                active_media = build_media_record("", "Dropped Media", "Dropped Image", ext, rec_res, sz)
                last_error = nil
                zoom_mode = "fit"
                zoom_idx = compute_fit_zoom_idx()
                view_mode = "canvas"
                ui_set_active("stage-stack", "page-canvas")
                render_canvas_view()
                ui_show_toast("Opened dropped image")
            end
        end
    end)
end

-- ---- Startup: Open launch_arg if present, else /Home/Pictures/emerald-crest.vex (fallback /Home), else Welcome View ----

local function try_open_dir_sample(dir)
    local entries = scan_directory_siblings(dir, false)
    if #entries > 0 then
        local target = entries[1].path
        for i = 1, #entries do
            if entries[i].name == "emerald-crest.vex" then
                target = entries[i].path
                break
            end
        end
        if open_gfs_path(target, true) then
            return true
        end
    end
    return false
end

function on_appearance_changed(theme, accent, scale_q16)
    if theme ~= nil then
        apply_theme(theme == 1)
    end
end

local function startup_init()
    local info = ui_sys_info()
    if info ~= nil and info.theme ~= nil then
        apply_theme(info.theme == 1)
    else
        apply_theme(false)
    end
    if app ~= nil and app.launch_arg ~= nil then
        local arg_path = app:launch_arg()
        if type(arg_path) == "string" and arg_path ~= "" then
            open_gfs_path(arg_path, true)
            return
        end
    end
    if try_open_dir_sample("/Home/Pictures") then
        return
    end
    if try_open_dir_sample("/Home") then
        return
    end
    current_dir = "/Home"
    enter_welcome_state()
end

startup_init()
