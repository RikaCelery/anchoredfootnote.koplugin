local BB = require("ffi/blitbuffer")
local FontList = require("fontlist")
local FootnoteWidget = require("ui/widget/footnotewidget")
local Geom = require("ui/geometry")
local Screen = require("device").screen
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")

local Bubble = FootnoteWidget:extend{ modal = true }
local new_footnote = FootnoteWidget.new
local ink = BB.COLOR_GRAY_2
local size_setting = "anchored_footnote_font_size"
local font_setting = "anchored_footnote_font_file"
local dim_setting = "anchored_footnote_dim_background"
local hide_setting = "anchored_footnote_hide_endnotes"
local hidden_notes_css = [[
aside[type~="footnote"], aside[type~="endnote"],
section[type~="footnotes"], section[type~="endnotes"],
[role~="doc-footnote"], [role~="doc-endnote"], [role~="doc-endnotes"],
.duokan-footnote-content, .duokan-footnote-item {
    display: none !important;
}
]]

local function fontSize()
    return G_reader_settings:readSetting(size_setting, 24)
end

local function fontName(path)
    local face = FontList.fontinfo[path] and FontList.fontinfo[path][1]
    local localized = FontList:getLocalizedFontName(path, 0)
    if localized then return localized end
    if not face then return path:match("[^/]+$") end
    return face.name .. (face.bold and " Bold" or "") .. (face.italic and " Italic" or "")
end

local function fontFile()
    local selected = G_reader_settings:readSetting(font_setting)
    local default
    for _, path in ipairs(FontList:getFontList()) do
        if path == selected then return path end
        if path:match("/NotoSansCJKsc%-Regular%.otf$") then default = path end
    end
    return default
end

local function fontCSS(path)
    if not path then return "" end
    local url = path:gsub("[%%'\\<>&#?]", function(char)
        return string.format("%%%02X", char:byte())
    end)
    return string.format([[
@font-face { font-family: 'AnchoredFootnote'; src: url('%s'); }
@page { font-family: 'AnchoredFootnote'; }
body, body * { font-family: 'AnchoredFootnote' !important; }
]], url)
end

local function clamp(value, low, high)
    return math.max(low, math.min(high, value))
end

function Bubble:init()
    local scale = function(value) return Screen:scaleBySize(value) end
    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    local margin, padding, gap = scale(12), scale(12), scale(10)
    self.border, self.radius, self.arrow = scale(1), scale(14), scale(9)
    local width = math.min(math.floor(screen_w * 0.82), screen_w - 2 * margin)
    local above = self.anchor_y - gap - self.arrow - margin
    local below = screen_h - self.anchor_y - gap - self.arrow - margin
    local max_height = math.min(math.floor(screen_h / 3), math.max(above, below))

    -- Keep KOReader's HTML cleanup and input bindings. Lay out
    -- the HTML at the bubble's size before MuPDF paginates it.
    self.doc_margins = { left = 0, right = 0 }
    self.doc_font_name = "Noto Sans"
    self.css = (self.css or "") .. "\na { color: black !important; }\n" .. fontCSS(fontFile())
    local raw_new, new = rawget(ScrollHtmlWidget, "new"), ScrollHtmlWidget.new
    ScrollHtmlWidget.new = function(class, options)
        options.width = width - 2 * padding
        options.height = max_height - 2 * padding
        options.scroll_bar_width = scale(5)
        options.text_scroll_span = scale(5)
        options.default_font_size = scale(fontSize())
        return new(class, options)
    end
    local ok, err = pcall(FootnoteWidget.init, self)
    ScrollHtmlWidget.new = raw_new
    if not ok then error(err, 0) end

    local html = self.htmlwidget
    local used_height = html:getSinglePageHeight()
    if used_height then
        html.dimen.h = clamp(used_height, 1, html.dimen.h)
        html.htmlbox_widget.dimen.h = html.dimen.h
        -- The standard horizontal group still allocates the original page
        -- height for its hidden scrollbar. Paint only the shortened text box.
        html.paintTo = function(widget, bb, x, y)
            widget.dimen.x, widget.dimen.y = x, y
            widget.htmlbox_widget:paintTo(bb, x, y)
        end
    end

    local height = html.dimen.h + 2 * padding
    local x = clamp(self.anchor_x - math.floor(width / 2), margin, screen_w - width - margin)
    self.above = height <= above
    local y = self.above and self.anchor_y - gap - self.arrow - height
        or self.anchor_y + gap + self.arrow
    self.tip_x = clamp(self.anchor_x, x + self.radius + self.arrow, x + width - self.radius - self.arrow)

    -- Keep native tap, scroll and text-selection dispatch through the HTML child.
    self.container = { dimen = Geom:new{ x = x, y = y, w = width, h = height } }
    self[1] = html
    self.dimen = Screen:getSize()
    self.padding = padding
    self.height = nil -- Native close callbacks assume a bottom-aligned panel.
end

function Bubble:paintTo(bb, x, y)
    if G_reader_settings:nilOrTrue(dim_setting) then
        bb:lightenRect(x, y, self.dimen.w, self.dimen.h, 0.72)
    end
    local rect = self.container.dimen
    local left, top = x + rect.x, y + rect.y
    local border, arrow, tip = self.border, self.arrow, x + self.tip_x
    bb:paintRoundedRect(left, top, rect.w, rect.h, ink, self.radius)
    bb:paintRoundedRect(left + border, top + border, rect.w - 2 * border,
        rect.h - 2 * border, BB.COLOR_WHITE, self.radius - border)

    local base = self.above and top + rect.h - 1 or top
    local direction = self.above and 1 or -1
    for row = 1 - border, arrow do
        local half_width = arrow - row
        bb:paintRect(tip - half_width, base + direction * row, 2 * half_width + 1, 1, ink)
        local inside = half_width - 2 * border
        if inside >= 0 then
            bb:paintRect(tip - inside, base + direction * row, 2 * inside + 1, 1, BB.COLOR_WHITE)
        end
    end

    self.htmlwidget:paintTo(bb, left + self.padding, top + self.padding)
end

function Bubble:onShow()
    UIManager:setDirty(self.dialog, "ui", self.dimen)
end

function Bubble:onCloseWidget()
    UIManager:setDirty(self.dialog, "partial", self.dimen)
end

local AnchoredFootnote = WidgetContainer:extend{
    name = "anchoredfootnote",
}

function AnchoredFootnote:init()
    local reader = self.ui.link
    if not reader or not self.ui.rolling or not reader.showAsFootnotePopup then return end
    self.ui.menu:registerToMainMenu(self)
    if not G_reader_settings:has("footnote_link_in_popup") then
        G_reader_settings:saveSetting("footnote_link_in_popup", true)
    end
    local styles = self.ui.styletweak
    self.can_hide_endnotes = styles and self.document.file:lower():match("%.epub$")
    if self.can_hide_endnotes then
        local get_css = styles.getCssText
        styles.getCssText = function(style_tweak)
            local css = get_css(style_tweak)
            if G_reader_settings:nilOrTrue(hide_setting) then
                return (css or "") .. "\n" .. hidden_notes_css
            end
            return css
        end
    end

    local get_link = reader.getLinkFromGes
    reader.getLinkFromGes = function(link_reader, gesture)
        local link = get_link(link_reader, gesture)
        if link then link.anchored_footnote_x = gesture.pos.x end
        return link
    end

    local show_popup = reader.showAsFootnotePopup
    reader.showAsFootnotePopup = function(link_reader, link, ...)
        local anchor_x, anchor_y = link.anchored_footnote_x, link.link_y
        if not anchor_x and link.from_xpointer then
            anchor_y, anchor_x = link_reader.document:getScreenPositionFromXPointer(link.from_xpointer)
        end
        if not anchor_x or not anchor_y or anchor_x < 0 or anchor_x >= Screen:getWidth()
                or anchor_y < 0 or anchor_y >= Screen:getHeight() then
            return show_popup(link_reader, link, ...)
        end

        local original_new = rawget(FootnoteWidget, "new")
        FootnoteWidget.new = function(_, options)
            options.anchor_x = math.floor(anchor_x)
            options.anchor_y = math.floor(anchor_y)
            return new_footnote(Bubble, options)
        end
        local ok, result = pcall(show_popup, link_reader, link, ...)
        FootnoteWidget.new = original_new
        if not ok then error(result, 0) end
        return result
    end
end

function AnchoredFootnote:addToMainMenu(menu_items)
    local fonts = {}
    for _, path in ipairs(FontList:getFontList()) do
        if FontList.fontinfo[path] and FontList.fontinfo[path][1] then
            fonts[#fonts + 1] = {
                text = fontName(path),
                radio = true,
                checked_func = function() return fontFile() == path end,
                callback = function() G_reader_settings:saveSetting(font_setting, path):flush() end,
            }
        end
    end
    table.sort(fonts, function(a, b) return a.text < b.text end)
    menu_items.anchoredfootnote = {
        text = "弹注",
        sorting_hint = "typeset",
        sub_item_table = {
            {
                text_func = function() return ("弹注字号：%g pt"):format(fontSize()) end,
                keep_menu_open = true,
                callback = function()
                    UIManager:show(require("ui/widget/spinwidget"):new{
                        title_text = "弹注字号",
                        width = math.floor(Screen:getWidth() * 0.75),
                        value = fontSize(),
                        value_min = 12,
                        value_max = 255,
                        value_step = 0.5,
                        value_hold_step = 4,
                        precision = "%.1f",
                        unit = "pt",
                        callback = function(spin)
                            G_reader_settings:saveSetting(size_setting, spin.value):flush()
                        end,
                    })
                end,
            },
            {
                text_func = function()
                    local path = fontFile()
                    return "弹注字体：" .. (path and fontName(path) or "Noto Sans")
                end,
                sub_item_table = fonts,
            },
            {
                text = "背景半透明",
                keep_menu_open = true,
                checked_func = function() return G_reader_settings:nilOrTrue(dim_setting) end,
                callback = function()
                    G_reader_settings:flipNilOrTrue(dim_setting):flush()
                end,
            },
            {
                text = "隐藏章末注解",
                enabled_func = function() return self.can_hide_endnotes ~= nil end,
                checked_func = function() return G_reader_settings:nilOrTrue(hide_setting) end,
                callback = function()
                    G_reader_settings:flipNilOrTrue(hide_setting):flush()
                    self.ui.typeset:onApplyStyleSheet()
                end,
            },
        },
    }
end

return AnchoredFootnote
