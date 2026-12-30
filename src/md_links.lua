-- Pandoc Lua filter for sidoc (EPUB & PDF):
-- Resolves local Markdown-to-Markdown links (.md):
--   1. Intra-book / intra-document links -> internal clickable #anchor links
--      (targeting the fragment if given, otherwise the target file's first heading ID,
--      or a synthetic anchor if the target file has no headings).
--   2. Cross-document links (outside the current render):
--      - In "auto" mode (default):
--        * PDF/LaTeX: rewritten to relative path to the target's rendered .pdf
--          (respecting book.yaml directories and custom `output:` names).
--        * EPUB: unwrapped to plain text (keeps prose clean and EPUB valid).
--      - In "unwrap" mode: unwrapped to plain text in both PDF and EPUB.
--      - In "keep" mode: left untouched.
--   3. Broken local .md links (target file does not exist):
--      emits a warning on stderr and unwraps to plain text.
--   4. External URLs (http://, https://, etc.) and non-.md links: untouched.
--
-- Controlled via metadata key `md-links`: auto (default) | unwrap | keep.

local path = pandoc.path

local ORIGINAL_DIR = os.getenv("SIDOC_ORIGINAL_DIR") or ""
local RENDERED_DIR = os.getenv("SIDOC_RENDERED_DIR") or ""
local OUTPUT_FILE = os.getenv("SIDOC_OUTPUT_FILE") or ""
local DEFAULT_INPUT = os.getenv("SIDOC_CURRENT_INPUT") or ""
local BOOK_FILES_ENV = os.getenv("SIDOC_BOOK_FILES") or ""

local MARKER_PREFIX = "<!-- SIDOC_SRC:"
local MARKER_SUFFIX = " -->"

local function trim(s)
  return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function url_decode(s)
  return (s:gsub("%%(%x%x)", function(hex)
    return string.char(tonumber(hex, 16))
  end))
end

local function url_encode_path(s)
  return (s:gsub(" ", "%%20"))
end

local function file_exists(filepath)
  local f = io.open(filepath, "r")
  if f then
    f:close()
    return true
  end
  return false
end

local function has_uri_scheme(target)
  return target:match("^[%a][%w%+%-%.]*:") ~= nil
end

local function normalize_abs(p)
  if p == "" then
    return ""
  end
  local is_abs = p:sub(1, 1) == "/"
  local parts = {}
  for seg in p:gmatch("[^/]+") do
    if seg == "." then
      -- skip
    elseif seg == ".." then
      if #parts > 0 and parts[#parts] ~= ".." then
        table.remove(parts)
      elseif not is_abs then
        table.insert(parts, "..")
      end
    else
      table.insert(parts, seg)
    end
  end
  local joined = table.concat(parts, "/")
  if is_abs then
    return "/" .. joined
  end
  return joined == "" and "." or joined
end

local function is_under_dir(filepath, dirpath)
  if dirpath == "" then
    return false
  end
  local prefix = dirpath
  if prefix:sub(-1) ~= "/" then
    prefix = prefix .. "/"
  end
  return filepath:sub(1, #prefix) == prefix
end

local function strip_yaml_comment(val)
  local in_s, in_d = false, false
  for i = 1, #val do
    local ch = val:sub(i, i)
    if ch == "'" and not in_d then
      in_s = not in_s
    elseif ch == '"' and not in_s then
      in_d = not in_d
    elseif ch == "#" and not in_s and not in_d then
      return trim(val:sub(1, i - 1))
    end
  end
  return trim(val)
end

local function unquote_yaml(val)
  val = strip_yaml_comment(val)
  if #val >= 2 then
    local first, last = val:sub(1, 1), val:sub(-1, -1)
    if (first == '"' and last == '"') or (first == "'" and last == "'") then
      return val:sub(2, -2)
    end
  end
  return val
end

-- Parse optional `output:` field from a book.yaml file.
local function parse_book_output(book_yaml_path)
  local f = io.open(book_yaml_path, "r")
  if not f then
    return nil
  end
  local output_name = nil
  for line in f:lines() do
    local stripped = trim(line)
    if stripped ~= "" and stripped:sub(1, 1) ~= "#" then
      local val = line:match("^output%s*:%s*(.+)$")
      if val then
        val = unquote_yaml(val)
        if val:sub(-5) == ".epub" then
          val = val:sub(1, -6)
        elseif val:sub(-4) == ".pdf" then
          val = val:sub(1, -5)
        end
        if val ~= "" then
          output_name = val
        end
      end
    end
  end
  f:close()
  return output_name
end

-- Find whether `target_md` lives inside a book directory (ancestor under ORIGINAL_DIR with book.yaml).
local function find_book_dir(target_md, orig_dir)
  if orig_dir == "" or not is_under_dir(target_md, orig_dir) then
    return nil
  end
  local cur = path.directory(target_md)
  while is_under_dir(cur, orig_dir) do
    local candidate = path.join({ cur, "book.yaml" })
    if file_exists(candidate) then
      return cur, candidate
    end
    local parent = path.directory(cur)
    if parent == cur or parent == "" then
      break
    end
    cur = parent
  end
  return nil, nil
end

-- Resolve a cross-document .md path to its rendered .pdf path.
local function resolve_rendered_pdf(target_md)
  local orig = normalize_abs(ORIGINAL_DIR)
  local rend = normalize_abs(RENDERED_DIR)

  if orig ~= "" and rend ~= "" and is_under_dir(target_md, orig) then
    local book_dir, book_yaml = find_book_dir(target_md, orig)
    if book_dir then
      local rel_book = path.make_relative(book_dir, orig)
      local custom_out = parse_book_output(book_yaml)
      local rel_stem
      if custom_out then
        local parent = path.directory(rel_book)
        if parent == "." or parent == "" then
          rel_stem = custom_out
        else
          rel_stem = path.join({ parent, custom_out })
        end
      else
        rel_stem = rel_book
      end
      return normalize_abs(path.join({ rend, rel_stem .. ".pdf" }))
    end

    local rel = path.make_relative(target_md, orig)
    local stem = rel:gsub("%.[mM][dD]$", "")
    return normalize_abs(path.join({ rend, stem .. ".pdf" }))
  end

  local stem = target_md:gsub("%.[mM][dD]$", "")
  return normalize_abs(stem .. ".pdf")
end

-- Compute relative path from `from_dir` to `to_file` (handles sibling/parent dirs with `..`).
local function relative_path(from_dir, to_file)
  local f_norm = normalize_abs(from_dir)
  local t_norm = normalize_abs(to_file)

  local f_parts = path.split(f_norm)
  local t_parts = path.split(t_norm)

  local common = 0
  local limit = math.min(#f_parts, #t_parts)
  for i = 1, limit do
    if f_parts[i] == t_parts[i] then
      common = i
    else
      break
    end
  end

  local rel_parts = {}
  for _ = common + 1, #f_parts do
    table.insert(rel_parts, "..")
  end
  for i = common + 1, #t_parts do
    table.insert(rel_parts, t_parts[i])
  end

  if #rel_parts == 0 then
    return "."
  end
  return path.join(rel_parts)
end

local function extract_marker_path(block)
  if block.t == "RawBlock" and block.format == "html" then
    local txt = trim(block.text)
    if txt:sub(1, #MARKER_PREFIX) == MARKER_PREFIX and txt:sub(-#MARKER_SUFFIX) == MARKER_SUFFIX then
      return normalize_abs(trim(txt:sub(#MARKER_PREFIX + 1, -#MARKER_SUFFIX - 1)))
    end
  end
  return nil
end

local function is_pdf_format()
  return FORMAT:match("latex") ~= nil or FORMAT:match("pdf") ~= nil
end

local function get_md_links_mode(meta)
  local val = meta["md-links"]
  if not val then
    return "auto"
  end
  local s = trim(pandoc.utils.stringify(val)):lower()
  if s == "auto" or s == "unwrap" or s == "keep" then
    return s
  end
  io.stderr:write(string.format(
    "[sidoc-render] Warning: unknown md-links mode '%s' (expected auto, unwrap, or keep); using 'auto'\n",
    s
  ))
  return "auto"
end

function Pandoc(doc)
  local mode = get_md_links_mode(doc.meta)

  -- Build set of canonical paths included in this render
  local book_files = {}
  local book_order = {}
  if BOOK_FILES_ENV ~= "" then
    for line in BOOK_FILES_ENV:gmatch("[^\n]+") do
      local p = normalize_abs(trim(line))
      if p ~= "" then
        book_files[p] = true
        table.insert(book_order, p)
      end
    end
  elseif DEFAULT_INPUT ~= "" then
    local p = normalize_abs(DEFAULT_INPUT)
    book_files[p] = true
    table.insert(book_order, p)
  end

  -- Pass 1: Track which source file each block came from, strip markers,
  -- and record the first Header ID for each source file.
  local current_src = normalize_abs(DEFAULT_INPUT)
  local clean_blocks = {}
  local block_srcs = {}
  local chapter_anchor = {}
  local first_block_index = {}

  for _, blk in ipairs(doc.blocks) do
    local marker_src = extract_marker_path(blk)
    if marker_src then
      current_src = marker_src
    else
      table.insert(clean_blocks, blk)
      local idx = #clean_blocks
      block_srcs[idx] = current_src
      if current_src ~= "" and not first_block_index[current_src] then
        first_block_index[current_src] = idx
      end
      if current_src ~= "" and not chapter_anchor[current_src] and blk.t == "Header" then
        if blk.identifier and blk.identifier ~= "" then
          chapter_anchor[current_src] = blk.identifier
        end
      end
    end
  end

  if mode == "keep" then
    doc.blocks = clean_blocks
    return doc
  end

  -- Fallback synthetic anchors for heading-less chapters that are actually linked to
  local fallback_anchors = {}
  local fallback_counter = 0
  local function get_or_create_anchor(target_abs)
    if chapter_anchor[target_abs] then
      return chapter_anchor[target_abs]
    end
    if not fallback_anchors[target_abs] then
      fallback_counter = fallback_counter + 1
      fallback_anchors[target_abs] = "sidoc-chapter-" .. tostring(fallback_counter)
    end
    return fallback_anchors[target_abs]
  end

  local out_dir = OUTPUT_FILE ~= "" and path.directory(normalize_abs(OUTPUT_FILE)) or ""
  local is_pdf = is_pdf_format()

  -- Pass 2: Rewrite Link elements in each block with awareness of its source file
  for i, blk in ipairs(clean_blocks) do
    local src_file = block_srcs[i] or ""
    local src_dir = src_file ~= "" and path.directory(src_file) or ""

    clean_blocks[i] = blk:walk({
      Link = function(el)
        local target = el.target or ""
        if target == "" or target:sub(1, 1) == "#" or has_uri_scheme(target) then
          return nil
        end

        local path_part, frag = target:match("^([^#]*)#(.*)$")
        if not path_part then
          path_part = target
          frag = nil
        end

        local decoded_path = url_decode(path_part)
        if not decoded_path:match("%.[mM][dD]$") then
          return nil
        end

        local resolved_abs
        if path.is_absolute(decoded_path) then
          resolved_abs = normalize_abs(decoded_path)
        elseif src_dir ~= "" then
          resolved_abs = normalize_abs(path.join({ src_dir, decoded_path }))
        else
          resolved_abs = normalize_abs(decoded_path)
        end

        -- Case 1: Intra-book / intra-document link
        if book_files[resolved_abs] then
          if frag and frag ~= "" then
            el.target = "#" .. frag
          else
            el.target = "#" .. get_or_create_anchor(resolved_abs)
          end
          return el
        end

        -- Case 2: Broken local .md link
        if not file_exists(resolved_abs) then
          io.stderr:write(string.format(
            "[sidoc-render] Warning: broken Markdown link '%s' in '%s'\n",
            target,
            src_file ~= "" and src_file or "<input>"
          ))
          return el.content
        end

        -- Case 3: Cross-document link
        if mode == "unwrap" or not is_pdf then
          return el.content
        end

        -- PDF auto mode: rewrite to relative .pdf path
        local target_pdf = resolve_rendered_pdf(resolved_abs)
        local new_target
        if out_dir ~= "" then
          new_target = relative_path(out_dir, target_pdf)
        else
          new_target = target_pdf
        end
        new_target = url_encode_path(new_target)
        if frag and frag ~= "" then
          new_target = new_target .. "#" .. frag
        end
        el.target = new_target
        return el
      end,
    })
  end

  -- Insert fallback anchors only for heading-less chapters that were actually targeted
  if fallback_counter > 0 then
    local insert_before = {}
    for target_abs, anchor_id in pairs(fallback_anchors) do
      local idx = first_block_index[target_abs]
      if idx then
        insert_before[idx] = insert_before[idx] or {}
        table.insert(insert_before[idx], pandoc.Div({}, pandoc.Attr(anchor_id)))
      end
    end
    local final_blocks = {}
    for i, blk in ipairs(clean_blocks) do
      if insert_before[i] then
        for _, anchor_div in ipairs(insert_before[i]) do
          table.insert(final_blocks, anchor_div)
        end
      end
      table.insert(final_blocks, blk)
    end
    doc.blocks = final_blocks
  else
    doc.blocks = clean_blocks
  end

  return doc
end
