-- Pandoc Lua filter for PDF (XeLaTeX):
-- Converts raw MathML (<math>...</math>) into native Pandoc Math AST nodes
-- so XeLaTeX renders both TeX math and MathML with identical vector typography.

local script_dir = os.getenv("SIDOC_SRC_DIR") or "src"

local function mathml_to_tex(fragment)
  local tex = pandoc.pipe("python3", { script_dir .. "/mathml2tex.py" }, fragment)
  return (tex:gsub("^%s+", ""):gsub("%s+$", ""))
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
    local tex = mathml_to_tex(fragment)
    local mtype = is_display_mathml(fragment) and "DisplayMath" or "InlineMath"
    table.insert(blocks, pandoc.Para({ pandoc.Math(mtype, tex) }))
    pos = e + 1
  end
  return blocks
end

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
        local tex = mathml_to_tex(fragment)
        local mtype = is_display_mathml(fragment) and "DisplayMath" or "InlineMath"
        result:insert(pandoc.Math(mtype, tex))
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
