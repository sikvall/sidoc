-- Pandoc Lua filter for sidoc (EPUB & PDF):
-- Renders fenced diagram code blocks (dot, graphviz, neato, fdp, circo, twopi,
-- mermaid, plantuml) into cached vector PDF (for LaTeX/PDF) or high-DPI PNG
-- (for EPUB).

local script_dir = os.getenv("SIDOC_SRC_DIR") or "src"
local cache_dir = os.getenv("SIDOC_DIAGRAM_CACHE") or ".cache/diagrams"

local DIAGRAM_LANGS = {
  dot = true,
  graphviz = true,
  neato = true,
  fdp = true,
  circo = true,
  twopi = true,
  mermaid = true,
  plantuml = true,
}

local function target_format()
  if FORMAT:match("latex") or FORMAT:match("pdf") then
    return "pdf"
  end
  return "png"
end

local function detect_diagram_lang(classes)
  for _, cls in ipairs(classes) do
    local lower = cls:lower()
    if DIAGRAM_LANGS[lower] then
      return lower
    end
  end
  return nil
end

function CodeBlock(el)
  local lang = detect_diagram_lang(el.classes)
  if not lang then
    return nil
  end

  local fmt = target_format()
  local args = {
    script_dir .. "/render_diagram.py",
    "--lang", lang,
    "--format", fmt,
    "--cache-dir", cache_dir,
  }

  local out = pandoc.pipe("python3", args, el.text)
  local meta = pandoc.json.decode(out)

  local caption_text = el.attributes["caption"] or ""
  local width = el.attributes["width"]
  local height = el.attributes["height"]

  local img_kv = {}
  if width then
    img_kv["width"] = width
  end
  if height then
    img_kv["height"] = height
  end

  local img_attr = pandoc.Attr(el.identifier or "", { "diagram" }, img_kv)
  local alt = (caption_text ~= "") and { pandoc.Str(caption_text) } or { pandoc.Str(lang .. " diagram") }
  local img = pandoc.Image(alt, meta.path, "", img_attr)

  if caption_text ~= "" then
    local cap = pandoc.Caption({ pandoc.Plain({ pandoc.Str(caption_text) }) })
    return pandoc.Figure({ pandoc.Plain({ img }) }, cap, pandoc.Attr(el.identifier or "", { "diagram-figure" }))
  end

  return pandoc.Div({ pandoc.Para({ img }) }, pandoc.Attr("", { "diagram-wrapper" }))
end
