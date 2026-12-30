-- Pandoc Lua filter for EPUB:
-- Converts both TeX Math (InlineMath / DisplayMath) and raw MathML (<math>...</math>)
-- into high-DPI transparent PNG images with baseline alignment.

local script_dir = os.getenv("SIDOC_SRC_DIR") or "src"
local cache_dir = os.getenv("SIDOC_MATH_CACHE") or ".cache/math"
local css_scale = tonumber(os.getenv("MATH_CSS_SCALE")) or 0.45

local function render_math(kind, display, content)
  local args = {
    script_dir .. "/render_math.py",
    "--type", kind,
    "--display", display,
    "--cache-dir", cache_dir
  }
  local out = pandoc.pipe("python3", args, content)
  local meta = pandoc.json.decode(out)
  return meta
end

local function make_math_image(meta, display, alt_text)
  local width_css = string.format("%.1fpx", (meta.width_px or 0) * css_scale)
  local height_css = string.format("%.1fpx", (meta.height_px or 0) * css_scale)
  local classes = {}
  local kv = {}

  if display == "block" then
    classes = { "math-display" }
    kv["style"] = string.format("width:%s;height:%s;", width_css, height_css)
  else
    classes = { "math-inline" }
    local depth_css = (meta.depth_px or 0) * css_scale
    kv["style"] = string.format(
      "width:%s;height:%s;vertical-align:-%.1fpx;",
      width_css,
      height_css,
      depth_css
    )
  end

  local attr = pandoc.Attr("", classes, kv)
  return pandoc.Image({ pandoc.Str(alt_text) }, meta.path, "", attr)
end

local function is_math_open(text)
  return text:match("^%s*<math[%s>]") ~= nil
end

local function is_math_close(text)
  return text:match("</math>%s*$") ~= nil
end

local function is_display_mathml(xml)
  return xml:match('display%s*=%s*["\']block["\']') ~= nil
end

function Math(el)
  local display = (el.mathtype == "DisplayMath") and "block" or "inline"
  local meta = render_math("tex", display, el.text)
  local img = make_math_image(meta, display, el.text)
  if display == "block" then
    return pandoc.Span({ img }, pandoc.Attr("", { "math-display-wrapper" }))
  end
  return img
end

function RawBlock(el)
  if el.format ~= "html" then
    return nil
  end
  if not el.text:match("<math[%s>]") then
    return nil
  end

  local blocks = {}
  local pos = 1
  local len = #el.text
  while pos <= len do
    local s, e = el.text:find("<math[%s>].-</math>", pos)
    if not s then
      local tail = el.text:sub(pos)
      if tail:match("%S") then
        table.insert(blocks, pandoc.RawBlock("html", tail))
      end
      break
    end
    local before = el.text:sub(pos, s - 1)
    if before:match("%S") then
      table.insert(blocks, pandoc.RawBlock("html", before))
    end
    local fragment = el.text:sub(s, e)
    local display = is_display_mathml(fragment) and "block" or "inline"
    local meta = render_math("mathml", display, fragment)
    local img = make_math_image(meta, display, meta.tex or "math")
    if display == "block" then
      table.insert(
        blocks,
        pandoc.Div({ pandoc.Para({ img }) }, pandoc.Attr("", { "math-display-wrapper" }))
      )
    else
      table.insert(blocks, pandoc.Para({ img }))
    end
    pos = e + 1
  end
  return blocks
end

-- Pandoc splits inline <math>...</math> in Markdown into multiple RawInline/Str nodes.
-- Reassemble complete inline MathML fragments before rendering.
function Inlines(inlines)
  local result = pandoc.List()
  local i = 1
  local n = #inlines

  while i <= n do
    local el = inlines[i]
    if el.t == "RawInline" and el.format == "html" and is_math_open(el.text) then
      local buf = { el.text }
      local closed = is_math_close(el.text)
      local j = i + 1
      while not closed and j <= n do
        local cur = inlines[j]
        if cur.t == "RawInline" and cur.format == "html" then
          table.insert(buf, cur.text)
          if is_math_close(cur.text) then
            closed = true
          end
        elseif cur.t == "Str" then
          table.insert(buf, cur.text)
        elseif cur.t == "Space" or cur.t == "SoftBreak" then
          table.insert(buf, " ")
        elseif cur.t == "Code" then
          table.insert(buf, cur.text)
        end
        j = j + 1
      end

      if closed then
        local fragment = table.concat(buf)
        local display = is_display_mathml(fragment) and "block" or "inline"
        local meta = render_math("mathml", display, fragment)
        local img = make_math_image(meta, display, meta.tex or "math")
        result:insert(img)
        i = j
      else
        result:insert(el)
        i = i + 1
      end
    else
      result:insert(el)
      i = i + 1
    end
  end

  return result
end
