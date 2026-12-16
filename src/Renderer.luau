-- Renderer.luau: turns a TinyBrowser render tree (or a mutated DOM) into Roblox GUI.
-- Blocks use UIListLayout + manual word wrapping so alignment and inline links work.

local TextService = game:GetService("TextService")
local Theme = require(script.Parent:WaitForChild("Theme"))
local Media = require(script.Parent:WaitForChild("Media"))

local Renderer = {}

local BLOCK_TAGS = {
	p = true, div = true, section = true, article = true, main = true, header = true, footer = true, aside = true, nav = true,
	h1 = true, h2 = true, h3 = true, h4 = true, h5 = true, h6 = true, ul = true, ol = true, li = true, blockquote = true,
	pre = true, hr = true, table = true, form = true, figure = true, figcaption = true, details = true, summary = true, fieldset = true,
	dl = true, dt = true, dd = true, address = true, center = true,
}
local INLINE_TAGS = { b = true, strong = true, i = true, em = true, u = true, s = true, strike = true, del = true, code = true, kbd = true, samp = true, span = true, a = true, small = true, big = true, sub = true, sup = true, mark = true, font = true, label = true }
local HEADING_TAGS = { h1 = 32, h2 = 26, h3 = 22, h4 = 19, h5 = 16, h6 = 14 }

local function newEl(tag, fields)
	local el = {
		tag = tag or "div", kind = fields and fields.kind or "para",
		id = fields and fields.id or nil, classes = {}, classOrder = {},
		style = {}, listeners = {}, children = {}, attrs = {}, parent = fields and fields.parent or nil,
		block = fields and fields.block or nil, jsCreated = fields and fields.jsCreated or false,
		text = fields and fields.text or nil, runs = fields and fields.runs or nil,
	}
	return el
end

local function setClasses(el, cls)
	el.classes = {}; el.classOrder = {}
	if type(cls) ~= "string" then return end
	for word in string.gmatch(cls, "%S+") do
		if not el.classes[word] then el.classes[word] = true; table.insert(el.classOrder, word) end
	end
end

local function styleFromOverrides(ov)
	if not ov then return nil end
	local s = {}
	if ov.fg then s.fg = ov.fg end
	if ov.bold ~= nil then s.bold = ov.bold end
	if ov.italic ~= nil then s.italic = ov.italic end
	if ov.underline ~= nil then s.underline = ov.underline end
	if ov.strike ~= nil then s.strike = ov.strike end
	if ov.fs then s.fs = ov.fs end
	if ov.font then s.font = ov.font end
	if ov.align then s.align = ov.align end
	if ov.tt then s.tt = ov.tt end
	return s
end

function Renderer.parseColor(str, fallback)
	if type(str) ~= "string" then return fallback end
	local v = str:lower():match("^%s*(.-)%s*$")
	if v == "" or v == "transparent" or v == "none" then return nil end
	if v:sub(1,1) == "#" then return Theme.hex(v, fallback) end
	local rgb = v:match("^rgba?%s*%(([^)]+)%)$")
	if rgb then
		local parts = {}
		for p in string.gmatch(rgb, "[^,%s/]+") do table.insert(parts, p) end
		if #parts >= 3 then
			local function ch(x)
				local n = tonumber(x:match("^%-?[%d%.]+") or "0") or 0
				if x:find("%%") then n = n * 2.55 end
				return math.clamp(math.floor(n + 0.5), 0, 255)
			end
			local a = tonumber(parts[4] or "1") or 1
			if a <= 0.08 then return nil end
			return Color3.fromRGB(ch(parts[1]), ch(parts[2]), ch(parts[3]))
		end
	end
	local named = { white = Color3.fromRGB(255,255,255), black = Color3.fromRGB(0,0,0), red = Color3.fromRGB(220,38,38), green = Color3.fromRGB(22,163,74), blue = Color3.fromRGB(37,99,235), yellow = Color3.fromRGB(250,204,21), orange = Color3.fromRGB(249,115,22), purple = Color3.fromRGB(147,51,234), gray = Color3.fromRGB(107,114,128), grey = Color3.fromRGB(107,114,128), pink = Color3.fromRGB(236,72,153), transparent = false }
	if named[v] == false then return nil end
	if named[v] then return named[v] end
	return fallback
end

local function parsePx(val)
	if type(val) == "number" then return val end
	if type(val) ~= "string" then return nil end
	local n = tonumber(val:match("^%s*(%-?[%d%.]+)"))
	return n
end

local function colorToHex(c)
	if not c then return nil end
	return string.format("#%02x%02x%02x", math.floor(c.R * 255 + 0.5), math.floor(c.G * 255 + 0.5), math.floor(c.B * 255 + 0.5))
end

function Renderer.getOverride(el, rc)
	local ov = nil
	if el.classOrder then
		for _, cls in ipairs(el.classOrder) do
			local cs = (not (el.initialClasses and el.initialClasses[cls])) and rc.classStyles[cls] or nil
			if cs then
				ov = ov or {}
				if cs.fg then ov.fg = Theme.hex(cs.fg) end
				if cs.bg then ov.bg = Theme.hex(cs.bg) end
				if cs.hide then ov.hide = true end
				if cs.bold ~= nil then ov.bold = cs.bold end
				if cs.italic ~= nil then ov.italic = cs.italic end
				if cs.underline ~= nil then ov.underline = cs.underline end
				if cs.strike ~= nil then ov.strike = cs.strike end
				if cs.align then ov.align = cs.align end
				if cs.fs then ov.fs = cs.fs end
				if cs.font then ov.font = cs.font end
				if cs.tt then ov.tt = cs.tt end
			end
		end
	end
	local st = el.style
	if st then
		for k, v in pairs(st) do
			if v ~= nil and v ~= "" then
				if k == "color" then local c = Renderer.parseColor(v); if c then ov = ov or {}; ov.fg = c end
				elseif k == "backgroundColor" or k == "background" then local c = Renderer.parseColor(v); ov = ov or {}; ov.bg = c
				elseif k == "display" then if tostring(v):lower() == "none" then ov = ov or {}; ov.hide = true end
				elseif k == "visibility" then if tostring(v):lower() == "hidden" then ov = ov or {}; ov.hide = true end
				elseif k == "opacity" then local n = tonumber(v); if n and n <= 0.05 then ov = ov or {}; ov.hide = true end
				elseif k == "fontWeight" then local sv = tostring(v):lower(); ov = ov or {}; ov.bold = (sv == "bold" or sv == "bolder" or (tonumber(sv) or 0) >= 600)
				elseif k == "fontStyle" then ov = ov or {}; ov.italic = (tostring(v):lower() == "italic")
				elseif k == "fontSize" then local n = parsePx(v); if n then ov = ov or {}; ov.fs = n end
				elseif k == "textAlign" then local sv = tostring(v):lower(); if sv == "center" or sv == "right" or sv == "left" then ov = ov or {}; ov.align = sv end
				elseif k == "textDecoration" or k == "textDecorationLine" then local sv = tostring(v):lower(); ov = ov or {}; if sv:find("underline") then ov.underline = true end; if sv:find("line%-through") then ov.strike = true end; if sv == "none" then ov.underline = false; ov.strike = false end
				elseif k == "fontFamily" then local sv = tostring(v):lower(); ov = ov or {}; ov.font = sv:find("mono") and "mono" or (sv:find("serif") and not sv:find("sans") and "serif" or "sans")
				elseif k == "textTransform" then ov = ov or {}; ov.tt = tostring(v):lower()
				end
			end
		end
	end
	return ov
end

local function applyStyle(style, diff, ov)
	local s = { fg = style.fg, fs = style.fs, bold = style.bold, italic = style.italic, underline = style.underline, strike = style.strike, align = style.align, font = style.font, tt = style.tt or "" }
	if diff then
		if diff.fg then s.fg = Theme.hex(diff.fg, s.fg) end
		if diff.fs then s.fs = diff.fs end
		if diff.bold ~= nil then s.bold = diff.bold end
		if diff.italic ~= nil then s.italic = diff.italic end
		if diff.underline ~= nil then s.underline = diff.underline end
		if diff.strike ~= nil then s.strike = diff.strike end
		if diff.align then s.align = diff.align end
		if diff.font then s.font = diff.font end
		if diff.tt then s.tt = diff.tt end
	end
	if ov then
		if ov.fg then s.fg = ov.fg end
		if ov.fs then s.fs = ov.fs end
		if ov.bold ~= nil then s.bold = ov.bold end
		if ov.italic ~= nil then s.italic = ov.italic end
		if ov.underline ~= nil then s.underline = ov.underline end
		if ov.strike ~= nil then s.strike = ov.strike end
		if ov.align then s.align = ov.align end
		if ov.font then s.font = ov.font end
		if ov.tt then s.tt = ov.tt end
	end
	return s
end

-- DOM ------------------------------------------------------------------------
local function defaultTag(kind, block)
	if kind == "para" then return "p"
	elseif kind == "heading" then return "h" .. tostring(block.level or 2)
	elseif kind == "list" then return block.ordered and "ol" or "ul"
	elseif kind == "pre" then return "pre"
	elseif kind == "table" then return "table"
	elseif kind == "image" then return "img"
	elseif kind == "video" then return "video"
	elseif kind == "audio" then return "audio"
	elseif kind == "embed" then return "iframe"
	elseif kind == "input" or kind == "check" or kind == "hidden" then return "input"
	elseif kind == "textarea" then return "textarea"
	elseif kind == "select" then return "select"
	elseif kind == "button" then return "button"
	elseif kind == "hr" then return "hr"
	elseif kind == "note" then return "div"
	elseif kind == "container" then return block.tag or "div"
	end
	return "div"
end

local function inflate(block, parent, meta)
	if type(block) ~= "table" then return nil end
	local kind = block.t or "para"
	local el = newEl(defaultTag(kind, block), { kind = kind, block = block, id = block.id, parent = parent })
	setClasses(el, block.cls)
	el.initialClasses = {}
	for k in pairs(el.classes) do el.initialClasses[k] = true end
	el.runs = block.runs
	el.src = block.src; el.href = block.href; el.alt = block.alt; el.title = block.title
	el.formId = block.formId; el.name = block.name; el.inputType = block.inputType or block.kind
	el.options = block.options; el.value = block.value; el.checked = block.checked or false
	el.label = block.label; el.placeholder = block.placeholder; el.blockId = block.id
	el.attrs = {}
	if block.href then el.attrs.href = block.href end
	if block.src then el.attrs.src = block.src end
	if block.name then el.attrs.name = block.name end
	if block.id then el.attrs.id = block.id end
	if kind == "select" and block.options then
		for _, opt in ipairs(block.options) do if opt.selected then el.value = opt.value break end end
		if el.value == nil and block.options[1] then el.value = block.options[1].value end
	end
	if block.blocks then
		for _, child in ipairs(block.blocks) do
			local c = inflate(child, el, meta)
			if c then table.insert(el.children, c) end
		end
	end
	if el.id and el.id ~= "" then meta.byId[el.id] = el end
	return el
end

local inflateBlock = inflate

function Renderer.newDom(tree)
	local page = tree.page or {}
	local meta = {
		page = { bg = page.bg or "#ffffff", fg = page.fg or "#1a1a1a", font = page.font or "sans", fs = page.fs or 16, align = page.align, pad = page.pad, maxWidth = page.maxWidth, center = page.center, linkColor = page.linkColor },
		classStyles = page.classStyles or {},
		url = tree.url or "", title = tree.title or "", byId = {},
	}
	local root = newEl("body", { kind = "root", id = "body" })
	root.isRoot = true
	for _, block in ipairs(page.nodes or {}) do
		local c = inflate(block, root, meta)
		if c then table.insert(root.children, c) end
	end
	root._meta = meta
	return root
end

local function domText(el)
	if type(el) ~= "table" then return "" end
	if el.isText then return el.text or "" end
	local parts = {}
	if (el.jsCreated or el.contentReplaced) and el.text and el.text ~= "" then table.insert(parts, el.text) end
	if el.runs and not el.contentReplaced then
		for _, r in ipairs(el.runs) do table.insert(parts, r.text or "") end
	end
	if el.kind == "list" and el.block and not el.contentReplaced and el.block.items then
		for _, it in ipairs(el.block.items) do
			if it.runs then for _, r in ipairs(it.runs) do table.insert(parts, r.text or "") end end
		end
	end
	for _, c in ipairs(el.children or {}) do table.insert(parts, domText(c)) end
	return table.concat(parts)
end
Renderer.domText = domText

local function hasClass(el, cls)
	return el.classes and el.classes[cls] == true
end

function Renderer.queryAll(root, selector)
	local out = {}
	local sel = tostring(selector or ""):match("^%s*(.-)%s*$")
	if sel == "" then return out end
	local mode, name, extra
	if sel:sub(1,1) == "#" then mode, name = "id", sel:sub(2)
	elseif sel:sub(1,1) == "." then mode, name = "class", sel:sub(2)
	else
		local tag, cls = sel:match("^([%w%-]+)%.([%w%-_]+)$")
		if tag then mode, name, extra = "tagclass", tag:lower(), cls
		else mode, name = "tag", sel:lower() end
	end
	local function matches(el)
		if el.isText then return false end
		if mode == "id" then return el.id == name
		elseif mode == "class" then return hasClass(el, name)
		elseif mode == "tagclass" then return el.tag == name and hasClass(el, extra)
		else return el.tag == name end
	end
	local function visit(el)
		for _, c in ipairs(el.children or {}) do
			if not c.isText then
				if matches(c) then table.insert(out, c) end
				visit(c)
			end
		end
	end
	visit(root)
	return out
end

function Renderer.querySelector(root, selector)
	local all = Renderer.queryAll(root, selector)
	return all[1]
end

-- Measurement & inline layout ------------------------------------------------
local measureCache = {}
local function measureText(text, size, fontKind, bold, italic)
	local key = text .. "|" .. size .. "|" .. fontKind .. (bold and "b" or "n") .. (italic and "i" or "n")
	local w = measureCache[key]
	if w then return w end
	local font = Theme.font(fontKind, bold, italic)
	local ok, res = pcall(function() return TextService:GetTextSize(text, size, font, Vector2.new(10000, 10000)) end)
	if not ok or not res then
		res = TextService:GetTextSize(text, size, Theme.fontEnum(fontKind, bold), Vector2.new(10000, 10000))
	end
	w = res.X
	measureCache[key] = w
	return w
end

local function linkColorFor(bg)
	if Theme.isDark(bg) then return Color3.fromRGB(125, 211, 252) else return Color3.fromRGB(37, 99, 235) end
end

local function textTransform(text, tt)
	if tt == "uppercase" then return text:upper()
	elseif tt == "lowercase" then return text:lower()
	elseif tt == "capitalize" then return (text:gsub("(^%s*)(%S)", function(a, b) return a .. b:upper() end)) end
	return text
end

-- Build a list of inline runs from a JS-mutated / JS-created element.
local function runsFromDom(el, baseStyle, rc, inherited)
	inherited = inherited or {}
	local runs = {}
	local function push(text, st, extra)
		if not text or text == "" then return end
		local run = { text = text }
		if st.bold ~= baseStyle.bold then run.b = st.bold end
		if st.italic ~= baseStyle.italic then run.i = st.italic end
		if st.underline ~= baseStyle.underline then run.u = st.underline end
		if st.strike ~= baseStyle.strike then run.s = st.strike end
		if st.fg ~= baseStyle.fg then run.c = colorToHex(st.fg) end
		if st.fs ~= baseStyle.fs then run.fs = st.fs end
		if st.font ~= baseStyle.font then run.font = st.font end
		if st.tt and st.tt ~= "" then text = textTransform(text, st.tt) end
		if extra.code then run.code = true end
		if extra.href then run.href = extra.href end
		local prev = runs[#runs]
		if prev and prev.text ~= "\n" and text ~= "\n" and prev.b == run.b and prev.i == run.i and prev.u == run.u and prev.s == run.s and prev.c == run.c and prev.fs == run.fs and prev.font == run.font and prev.code == run.code and prev.href == run.href then
			prev.text = prev.text .. text
		else
			runs[#runs + 1] = run
		end
	end
	local function walk(node, st, extra)
		if node.isText then push(node.text or "", st, extra); return end
		local tag = node.tag or "span"
		local cs = st
		if tag == "br" then push("\n", st, {}); return end
		local diff = {}
		local ov = Renderer.getOverride(node, rc)
		if ov then for k, v in pairs(styleFromOverrides(ov)) do diff[k] = v end end
		if tag == "b" or tag == "strong" then diff.bold = true
		elseif tag == "i" or tag == "em" then diff.italic = true
		elseif tag == "u" or tag == "ins" then diff.underline = true
		elseif tag == "s" or tag == "strike" or tag == "del" then diff.strike = true
		elseif HEADING_TAGS[tag] then diff.bold = true; diff.fs = HEADING_TAGS[tag]
		elseif tag == "small" then diff.fs = (cs.fs or baseStyle.fs) * 0.85
		elseif tag == "big" then diff.fs = (cs.fs or baseStyle.fs) * 1.2
		end
		local nst = applyStyle(cs, diff, nil)
		local nextra = { code = extra.code or tag == "code" or tag == "kbd" or tag == "samp", href = extra.href }
		if tag == "code" or tag == "kbd" or tag == "samp" then nst.font = "mono" end
		if tag == "a" then local h = (node.attrs and node.attrs.href) or node.href; if h and h ~= "" then nextra.href = h; nst.underline = true end end
		if node.text and node.text ~= "" and #(node.children or {}) == 0 then push(node.text, nst, nextra) end
		for _, c in ipairs(node.children or {}) do walk(c, nst, nextra) end
	end
	local st0 = applyStyle(baseStyle, nil, Renderer.getOverride(el, rc))
	if el.text and el.text ~= "" then push(el.text, st0, inherited) end
	for _, c in ipairs(el.children or {}) do
		if not c.isText and BLOCK_TAGS[c.tag or ""] then
			push("\n", st0, {})
			walk(c, st0, inherited)
		else
			walk(c, st0, inherited)
		end
	end
	return runs
end

-- Render inline runs into a wrap frame with manual word wrapping.
local function renderInline(runs, parent, width, baseStyle, rc, opts)
	opts = opts or {}
	width = math.max(80, width)
	local zoom = rc.zoom or 1
	local tokens = {}
	local gap = false
	for _, run in ipairs(runs or {}) do
		local text = run.text or ""
		if text == "\n" then
			table.insert(tokens, { br = true })
			gap = false
		elseif text:find("\n", 1, true) then
			local first = true
			for part in string.gmatch(text .. "\n", "([^\n]*)\n") do
				if not first then table.insert(tokens, { br = true }); gap = false end
				first = false
				local i, n = 1, #part
				while i <= n do
					local ch = string.sub(part, i, i)
					if ch == " " or ch == "\t" then gap = true; i += 1
					else
						local j = string.find(part, "%s", i) or (n + 1)
						table.insert(tokens, { word = string.sub(part, i, j - 1), space = gap, run = run })
						gap = false; i = j
					end
				end
				if string.sub(part, -1) == " " then gap = true end
			end
		else
			local i, n = 1, #text
			while i <= n do
				local ch = string.sub(text, i, i)
				if ch == " " or ch == "\t" or ch == "\r" then gap = true; i += 1
				else
					local j = string.find(text, "%s", i) or (n + 1)
					table.insert(tokens, { word = string.sub(text, i, j - 1), space = gap, run = run })
					gap = false; i = j
				end
			end
			if text:sub(-1) == " " then gap = true end
		end
	end

	local lines = {}
	local cur = { items = {}, w = 0, h = 0 }
	local function pushLine(force)
		if #cur.items > 0 or force then
			cur.h = math.max(cur.h, cur.space or 0)
			table.insert(lines, cur)
		end
		cur = { items = {}, w = 0, h = 0 }
	end
	local function styleFor(run)
		local fsBase = baseStyle.fs or 16
		local fsPx = (run.fs or fsBase) * zoom
		fsPx = math.clamp(math.floor(fsPx + 0.5), 9, 74)
		local bold = run.b
		if bold == nil then bold = baseStyle.bold end
		local italic = run.i
		if italic == nil then italic = baseStyle.italic end
		local underline = run.u
		if underline == nil then underline = baseStyle.underline end
		local strike = run.s
		if strike == nil then strike = baseStyle.strike end
		local isCode = run.code and true or false
		local fontKind = run.font or (isCode and "mono" or baseStyle.font or "sans")
		local color
		if run.c then color = Theme.hex(run.c, baseStyle.fg)
		elseif run.href then color = rc.linkColor or linkColorFor(rc.pageBg)
		else color = baseStyle.fg end
		return { px = fsPx, bold = bold, italic = italic, underline = underline, strike = strike, code = isCode, font = fontKind, color = color, href = run.href }
	end
	local spaceW = {}
	for idx, tok in ipairs(tokens) do
		if tok.br then
			pushLine(false)
		else
			local st = styleFor(tok.run)
			local w = math.ceil(measureText(tok.word, st.px, st.font, st.bold, st.italic)) + 1
			if st.code then w += 8 end
			local sp = spaceW[st.px] or math.max(3, math.floor(st.px * 0.28))
			spaceW[st.px] = sp
			local add = w + ((tok.space and #cur.items > 0) and sp or 0)
			if #cur.items > 0 and cur.w + add > width then pushLine(false); add = w end
			local x = cur.w + ((tok.space and #cur.items > 0) and sp or 0)
			local lineH = math.ceil(st.px * 1.36) + 3
			table.insert(cur.items, { x = x, word = tok.word, w = w, st = st })
			cur.w = x + w
			if lineH > cur.h then cur.h = lineH end
		end
	end
	pushLine(false)
	if #lines == 0 then
		local empty = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 4), BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
		empty.Parent = parent
		return empty, 4
	end

	local totalH = 0
	for _, line in ipairs(lines) do totalH += line.h end
	local wrap = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, totalH), BackgroundTransparency = 1, BorderSizePixel = 0, ClipsDescendants = false }, {})
	wrap.Parent = parent
	local y = 0
	for _, line in ipairs(lines) do
		local align = baseStyle.align or "left"
		local off = 0
		if align == "center" then off = math.max(0, math.floor((width - line.w) / 2))
		elseif align == "right" then off = math.max(0, math.floor(width - line.w)) end
		local lineFrame = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, line.h), Position = UDim2.fromOffset(0, y), BackgroundTransparency = 1, BorderSizePixel = 0, ClipsDescendants = false }, {})
		lineFrame.Parent = wrap
		for _, it in ipairs(line.items) do
			local st = it.st
			local label
			if st.href then
				label = Theme.new("TextButton", {
					Position = UDim2.fromOffset(off + it.x + (st.code and 0 or 0), 0), Size = UDim2.new(0, it.w, 0, line.h),
					BackgroundTransparency = 1, BorderSizePixel = 0, AutoButtonColor = false, Text = it.word,
					FontFace = Theme.font(st.font, st.bold, st.italic), TextSize = st.px, TextColor3 = st.color,
					TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextTruncate = Enum.TextTruncate.None,
					TextStrokeTransparency = 1,
				}, {})
				local href = st.href
				label.MouseButton1Click:Connect(function()
					if href == "#" then
						rc.scroll.CanvasPosition = Vector2.new(0, 0)
					elseif href:sub(1, 1) == "#" then
						rc.scrollToAnchor(href:sub(2))
					else
						rc.navigate(href)
					end
				end)
				label.MouseEnter:Connect(function() label.TextColor3 = Theme.mix(st.color, Color3.fromRGB(255, 255, 255), 0.25) end)
				label.MouseLeave:Connect(function() label.TextColor3 = st.color end)
			else
				label = Theme.new("TextLabel", {
					Position = UDim2.fromOffset(off + it.x, 0), Size = UDim2.new(0, it.w, 0, line.h),
					BackgroundTransparency = 1, BorderSizePixel = 0, Text = it.word,
					FontFace = Theme.font(st.font, st.bold, st.italic), TextSize = st.px, TextColor3 = st.color,
					TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, TextTruncate = Enum.TextTruncate.None,
				}, {})
			end
			label.Parent = lineFrame
			if st.code then
				label.BackgroundColor3 = Theme.isDark(rc.pageBg) and Color3.fromRGB(30, 41, 59) or Color3.fromRGB(238, 242, 247)
				label.BackgroundTransparency = 0
				label.Position = UDim2.fromOffset(off + it.x + 4, 0)
				local corner = Instance.new("UICorner"); corner.CornerRadius = UDim.new(0, 4); corner.Parent = label
				if not st.href then label.TextXAlignment = Enum.TextXAlignment.Left end
			end
			if st.underline and not st.code then
				local ul = Theme.new("Frame", { Size = UDim2.new(0, it.w - 2, 0, 1), Position = UDim2.fromOffset(off + it.x, st.px + 2), BackgroundColor3 = st.color, BackgroundTransparency = st.href and 0.15 or 0.05, BorderSizePixel = 0 }, {})
				ul.Parent = lineFrame
			end
			if st.strike then
				local sl = Theme.new("Frame", { Size = UDim2.new(0, it.w - 1, 0, math.max(1, math.floor(st.px / 16))), Position = UDim2.fromOffset(off + it.x, math.floor(st.px * 0.62)), BackgroundColor3 = st.color, BackgroundTransparency = 0.1, BorderSizePixel = 0 }, {})
				sl.Parent = lineFrame
			end
		end
		y += line.h
	end
	return wrap, totalH
end

-- Forms registry --------------------------------------------------------------
local function registerControl(rc, el)
	if el.formId and el.formId ~= "" then
		rc.forms[el.formId] = rc.forms[el.formId] or {}
		table.insert(rc.forms[el.formId], el)
	end
end

local function collectForms(el, rc)
	if not el.isText then
		local k = el.kind
		if (k == "input" or k == "textarea" or k == "select" or k == "check" or k == "hidden" or k == "button") and el.formId then
			registerControl(rc, el)
		end
	end
	for _, c in ipairs(el.children or {}) do collectForms(c, rc) end
end

-- Rendering helpers -----------------------------------------------------------
local function makeWrapper(order)
	return Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = order or 1, ClipsDescendants = false }, {})
end

local function padOf(block)
	local p = block and block.style and block.style.pad
	if type(p) == "table" then return p[1] or 0, p[2] or 0, p[3] or 0, p[4] or 0 end
	return 0, 0, 0, 0
end

local function controlLabel(el)
	if el.contentReplaced or el.jsCreated then return domText(el) end
	return (el.block and el.block.label) or domText(el) or "Botao"
end

local RenderBlocks -- forward declaration

local function renderGeneric(el, parent, rc, parentStyle, width, order, ownBgInherit)
	-- Render a JS-created or content-replaced element.
	local ov = Renderer.getOverride(el, rc)
	if ov and ov.hide then return nil end
	local blockStyle = el.block and el.block.style or nil
	local style = applyStyle(parentStyle, blockStyle, ov)
	local ownBg = (ov and ov.bg) or (blockStyle and blockStyle.bg and Theme.hex(blockStyle.bg)) or nil
	local tag = el.tag or "div"
	local hasBlockChildren = false
	for _, c in ipairs(el.children or {}) do
		if not c.isText and (BLOCK_TAGS[c.tag or ""] or c.tag == "ul" or c.tag == "ol" or c.tag == "li" or c.tag == "p") then hasBlockChildren = true; break end
	end
	local wrapper = makeWrapper(order)
	wrapper.Parent = parent
	if tag == "ul" or tag == "ol" then
		-- generic list from children
		local contentW = width
		local function addItem(child, idx)
			local row = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = idx }, {})
			row.Parent = wrapper
			local marker = Theme.label({ Size = UDim2.fromOffset(28, 22), Position = UDim2.fromOffset(0, 0), FontFace = Theme.font(style.font, false, false), TextSize = math.floor((style.fs or 16) * (rc.zoom or 1)), TextColor3 = style.fg, Text = tag == "ol" and (tostring(idx) .. ".") or "•" }, "")
			marker.Parent = row
			local inner = Theme.new("Frame", { Size = UDim2.new(1, -30, 0, 0), Position = UDim2.fromOffset(30, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
			inner.Parent = row
			local runs = runsFromDom(child, style, rc)
			local _, h = renderInline(runs, inner, contentW - 30, style, rc)
			row.Size = UDim2.new(1, 0, 0, math.max(22, h))
			-- row height managed by inner; keep auto
			row.AutomaticSize = Enum.AutomaticSize.Y
		end
		-- wrapper needs a vertical layout
		Theme.list(wrapper, { dir = Enum.FillDirection.Vertical, padding = 4 })
		local idx = 0
		if el.text and el.text ~= "" then
			idx += 1
			local fake = newEl("span", { text = el.text, jsCreated = true })
			addItem(fake, idx)
		end
		for _, c in ipairs(el.children or {}) do
			if not c.isText then idx += 1; addItem(c, idx) end
		end
		if ownBg then
			wrapper.BackgroundColor3 = ownBg; wrapper.BackgroundTransparency = 0; wrapper.AutomaticSize = Enum.AutomaticSize.Y
			Theme.corner(wrapper, 10); Theme.padding(wrapper, 12)
		end
		return wrapper
	end
	if hasBlockChildren or el.isListContainer then
		-- container
		if ownBg then
			wrapper.BackgroundColor3 = ownBg; wrapper.BackgroundTransparency = 0
			Theme.corner(wrapper, 12); Theme.padding(wrapper, 14); Theme.list(wrapper, { dir = Enum.FillDirection.Vertical, padding = 8 })
		else
			Theme.list(wrapper, { dir = Enum.FillDirection.Vertical, padding = 8 })
		end
		local pad = ownBg and 14 or 0
		local innerW = math.max(80, width - pad * 2)
		local idx = 0
		if el.text and el.text ~= "" and #(el.children or {}) == 0 then
			idx += 1
			local p = makeWrapper(idx); p.Parent = wrapper
			renderInline(runsFromDom(el, style, rc), p, innerW, style, rc)
		else
			if el.text and el.text ~= "" then
				idx += 1
				local p = makeWrapper(idx); p.Parent = wrapper
				renderInline({ { text = el.text } }, p, innerW, style, rc)
			end
			for _, c in ipairs(el.children or {}) do
				if not c.isText then
					idx += 1
					renderGeneric(c, wrapper, rc, style, innerW, idx)
				elseif c.text and c.text ~= "" then
					idx += 1
					local p = makeWrapper(idx); p.Parent = wrapper
					renderInline({ { text = c.text } }, p, innerW, style, rc)
				end
			end
		end
		return wrapper
	end
	-- paragraph-like
	local runs = {}
	if el.text and (el.contentReplaced or el.jsCreated) and #(el.children or {}) == 0 then
		runs = { { text = el.text } }
	else
		runs = runsFromDom(el, style, rc)
	end
	if #runs == 0 then wrapper:Destroy(); return nil end
	if ownBg then
		wrapper.BackgroundColor3 = ownBg; wrapper.BackgroundTransparency = 0
		Theme.corner(wrapper, 8); Theme.padding(wrapper, { 8, 12, 8, 12 })
		Theme.list(wrapper, { dir = Enum.FillDirection.Vertical, padding = 0 })
		local _, hh = renderInline(runs, wrapper, math.max(80, width - 24), style, rc)
		wrapper.AutomaticSize = Enum.AutomaticSize.None
		wrapper.Size = UDim2.new(1, 0, 0, hh + 16)
	else
		local _, hh = renderInline(runs, wrapper, width, style, rc)
		wrapper.AutomaticSize = Enum.AutomaticSize.None
		wrapper.Size = UDim2.new(1, 0, 0, hh)
	end
	return wrapper
end


local function renderBlock(el, parent, rc, parentStyle, width, order)
	local kind = el.kind
	local block = el.block
	if block and block.style and block.style.hide then return nil end
	local ov = Renderer.getOverride(el, rc)
	if ov and ov.hide then return nil end
	local style = applyStyle(parentStyle, block and block.style or nil, ov)
	local ownBg = (ov and ov.bg) or (block and block.style and block.style.bg and Theme.hex(block.style.bg)) or nil
	local zoom = rc.zoom or 1

	if el.jsCreated or el.contentReplaced or (not block) then
		if kind == "hidden" then return nil end
		if kind == "check" or kind == "input" or kind == "button" or kind == "textarea" or kind == "select" then
			-- controls stay rendered by dedicated code below when they carry gateway kind
		else
			return renderGeneric(el, parent, rc, parentStyle, width, order)
		end
	end

	if kind == "para" or kind == "heading" then
		local wrapper = makeWrapper(order)
		wrapper.Parent = parent
		if el.id then rc.anchors[el.id] = wrapper end
		local isQuote = block and block.quote
		local runs = el.runs
		if el.contentReplaced or el.jsCreated or runs == nil then
			if el.text and (el.contentReplaced or el.jsCreated) and #(el.children or {}) == 0 then runs = { { text = el.text } }
			else runs = runsFromDom(el, style, rc) end
		end
		if isQuote then
			-- A barra decorativa e o texto sao posicionados manualmente: um UIListLayout aqui
			-- empilharia a barra como item e empurraria o texto para fora do card (bug do blockquote).
			local barColor = Theme.mix(style.fg, rc.pageBg, 0.55)
			local holder = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), BackgroundColor3 = ownBg or Theme.mix(rc.pageBg, style.fg, 0.06), BackgroundTransparency = ownBg and 0 or 0.35, BorderSizePixel = 0, Corner = 8, ClipsDescendants = false }, {})
			holder.Parent = wrapper
			local bar = Theme.new("Frame", { Size = UDim2.new(0, 4, 1, -8), Position = UDim2.fromOffset(8, 4), BackgroundColor3 = barColor, BorderSizePixel = 0, Corner = 2, ZIndex = 3 }, {})
			bar.Parent = holder
			local wrap, h = renderInline(runs, holder, math.max(80, width - 34), style, rc)
			wrap.Position = UDim2.fromOffset(20, 4)
			wrap.Size = UDim2.new(1, -34, 0, h)
			holder.Size = UDim2.new(1, 0, 0, h + 8)
			wrapper.AutomaticSize = Enum.AutomaticSize.None
			wrapper.Size = UDim2.new(1, 0, 0, h + 8)
			return wrapper
		end
		local borderBottom = block and block.style and block.style.borderBottom
		if ownBg then
			wrapper.BackgroundColor3 = ownBg; wrapper.BackgroundTransparency = 0
			Theme.corner(wrapper, 8); Theme.padding(wrapper, { 8, 12, 8, 12 })
			Theme.list(wrapper, { dir = Enum.FillDirection.Vertical, padding = 0 })
			local _, h = renderInline(runs, wrapper, math.max(80, width - 24), style, rc)
			wrapper.AutomaticSize = Enum.AutomaticSize.None
			wrapper.Size = UDim2.new(1, 0, 0, h + 16)
		else
			local _, h = renderInline(runs, wrapper, width, style, rc)
			wrapper.AutomaticSize = Enum.AutomaticSize.None
			if borderBottom then
				local rule = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 1), Position = UDim2.fromOffset(0, h + 3), BackgroundColor3 = Theme.hex(borderBottom, Theme.mix(style.fg, rc.pageBg, 0.7)), BorderSizePixel = 0 }, {})
				rule.Parent = wrapper
				wrapper.Size = UDim2.new(1, 0, 0, h + 8)
			else
				wrapper.Size = UDim2.new(1, 0, 0, h)
			end
		end
		return wrapper
	end

	if kind == "container" then
		if el.contentReplaced or el.jsCreated then
			return renderGeneric(el, parent, rc, parentStyle, width, order)
		end
		local pt, pr, pb, pl = padOf(block)
		if block and block.pill and ownBg then
			local pillW = math.clamp(tonumber(block.pillW) or 160, 40, width)
			if pt == 0 and pb == 0 and (pl > 0 or pr > 0) then pt, pb = 4, 4 end
			local card = Theme.new("Frame", { Size = UDim2.new(0, pillW, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = ownBg, BorderSizePixel = 0, LayoutOrder = order }, {})
			card.Parent = parent
			Theme.corner(card, 10)
			if pl > 0 or pr > 0 or pt > 0 or pb > 0 then Theme.padding(card, { pt, pr, pb, pl }) end
			Theme.list(card, { dir = Enum.FillDirection.Vertical, padding = 0 })
			local innerW = math.max(30, pillW - pl - pr)
			local idxP = 0
			for _, child in ipairs(el.children or {}) do
				if not child.isText then idxP += 1; renderBlock(child, card, rc, style, innerW, idxP) end
			end
			if idxP == 0 then card:Destroy(); return nil end
			return card
		end
		local wrapper = makeWrapper(order)
		wrapper.Parent = parent
		if el.id then rc.anchors[el.id] = wrapper end
		if ownBg then
			if pt == 0 and pr == 0 and pb == 0 and pl == 0 then pt, pr, pb, pl = 14, 16, 14, 16
			elseif pt == 0 and pb == 0 and (pl > 0 or pr > 0) then pt, pb = 8, 8 end
			wrapper.BackgroundColor3 = ownBg; wrapper.BackgroundTransparency = 0
			Theme.corner(wrapper, 12)
			Theme.stroke(wrapper, Theme.mix(ownBg, Color3.fromRGB(148, 163, 184), 0.45), 1, 0.55)
		elseif pl > 0 or pr > 0 or pt > 0 or pb > 0 then
			-- padding without background still indents
		end
		if pt > 0 or pr > 0 or pb > 0 or pl > 0 then Theme.padding(wrapper, { pt, pr, pb, pl }) end
		local innerW = math.max(80, width - pl - pr)
		local layout = block and block.layout
		if layout and type(layout) == "table" and (tonumber(layout.cols) or 0) >= 2 then
			local cols = math.clamp(tonumber(layout.cols) or 2, 2, 6)
			local gap = math.clamp(tonumber(layout.gap) or 0, 0, 32)
			if layout.auto then
				local fit = math.max(1, math.floor((innerW + gap) / (160 + gap)))
				cols = math.max(1, math.min(cols, fit))
				if cols < 2 then
					Theme.list(wrapper, { dir = Enum.FillDirection.Vertical, padding = gap })
					local idxA = 0
					for _, child in ipairs(el.children or {}) do
						if not child.isText then idxA += 1; renderBlock(child, wrapper, rc, style, innerW, idxA) end
					end
					return wrapper
				end
			end
			Theme.list(wrapper, { dir = Enum.FillDirection.Vertical, padding = gap })
			local cellW = math.max(70, math.floor((innerW - gap * (cols - 1)) / cols))
			local kids = {}
			for _, child in ipairs(el.children or {}) do
				if not child.isText then table.insert(kids, child) end
			end
			local idx = 0
			local rowIdx = 0
			for start = 1, #kids, cols do
				rowIdx += 1
				local row = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = rowIdx }, {})
				row.Parent = wrapper
				Theme.list(row, { dir = Enum.FillDirection.Horizontal, padding = gap })
				for c = 0, cols - 1 do
					local child = kids[start + c]
					if child then
						idx += 1
						local cell = Theme.new("Frame", { Size = UDim2.new(0, cellW, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = c + 1 }, {})
						cell.Parent = row
						renderBlock(child, cell, rc, style, cellW, idx)
					end
				end
			end
			if idx == 0 then wrapper:Destroy(); return nil end
			return wrapper
		end
		Theme.list(wrapper, { dir = Enum.FillDirection.Vertical, padding = (ownBg and 8) or 8 })
		local idx = 0
		for _, child in ipairs(el.children or {}) do
			if not child.isText then
				idx += 1
				renderBlock(child, wrapper, rc, style, innerW, idx)
			end
		end
		if idx == 0 then
			wrapper:Destroy(); return nil
		end
		return wrapper
	end

	if kind == "columns" then
		local wrapper = makeWrapper(order)
		wrapper.Parent = parent
		local gap = tonumber(block.gap) or 24
		local rightW = math.clamp(tonumber(block.rightWidth) or 300, 200, math.max(200, width - 200))
		if width < 520 then rightW = math.min(rightW, math.max(200, math.floor(width * 0.42))) end
		local leftW = math.max(140, width - rightW - gap)
		Theme.list(wrapper, { dir = Enum.FillDirection.Horizontal, padding = gap })
		wrapper.AutomaticSize = Enum.AutomaticSize.Y
		local left = Theme.new("Frame", { Size = UDim2.new(0, leftW, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 1 }, {})
		left.Parent = wrapper
		Theme.list(left, { dir = Enum.FillDirection.Vertical, padding = 10 })
		local right = Theme.new("Frame", { Size = UDim2.new(0, rightW, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 2 }, {})
		right.Parent = wrapper
		Theme.list(right, { dir = Enum.FillDirection.Vertical, padding = 10 })
		local meta = rc.domRoot._meta or { byId = {} }
		for i, raw in ipairs(block.left or {}) do
			local fake = inflateBlock(raw, nil, meta)
			if fake then renderBlock(fake, left, rc, style, leftW, i) end
		end
		for i, raw in ipairs(block.right or {}) do
			local fake = inflateBlock(raw, nil, meta)
			if fake then renderBlock(fake, right, rc, style, rightW, i) end
		end
		return wrapper
	end

	if kind == "infobox" then
		local wrapper = makeWrapper(order)
		wrapper.Parent = parent
		local ib = block or {}
		local cardBg = Theme.hex(ib.bg or "#f8f9fa", Color3.fromRGB(248, 249, 250))
		local fg = Theme.hex(ib.fg or "#202122", Color3.fromRGB(32, 33, 34))
		local baseFs = math.clamp(math.floor((tonumber(ib.fs) or 13.5) * zoom + 0.5), 9, 20)
		local card = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = cardBg, BorderSizePixel = 0, Corner = 2 }, {})
		card.Parent = wrapper
		Theme.stroke(card, Color3.fromRGB(162, 169, 177), 1)
		Theme.list(card, { dir = Enum.FillDirection.Vertical, padding = 0 })
		local innerW = math.max(120, width - 14)
		if ib.title and #ib.title > 0 then
			local tBg = Theme.hex(ib.titleBg or "#eaecf0", Theme.mix(cardBg, fg, 0.08))
			local tFg = Theme.hex(ib.titleFg or "#202122", fg)
			local head = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = tBg, BorderSizePixel = 0, LayoutOrder = 1 }, {})
			head.Parent = card
			Theme.padding(head, { 6, 6, 6, 6 })
			local tStyle = { fg = tFg, fs = math.clamp(math.floor((tonumber(ib.titleFs) or 16) * zoom + 0.5), 11, 26), bold = true, italic = false, underline = false, strike = false, align = "center", font = "sans", tt = "" }
			local _, th = renderInline(ib.title, head, innerW, tStyle, rc)
			head.Size = UDim2.new(1, 0, 0, th + 12)
		end
		local imgs = ib.images or {}
		if #imgs > 0 then
			local imgWrap = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Color3.fromRGB(0, 0, 0), BorderSizePixel = 0, LayoutOrder = 2 }, {})
			imgWrap.Parent = card
			Theme.padding(imgWrap, { 4, 4, 4, 4 })
			Theme.list(imgWrap, { dir = Enum.FillDirection.Vertical, padding = 4 })
			local iw = math.max(100, width - 12)
			local first = Media.createImage(imgs[1], { width = iw, pageBg = cardBg, onNavigate = rc.navigate })
			first.LayoutOrder = 1; first.Parent = imgWrap
			if #imgs >= 3 then
				local rowIdx = 1
				for rowStart = 2, #imgs, 2 do
					rowIdx += 1
					local rowImg = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = rowIdx }, {})
					rowImg.Parent = imgWrap
					Theme.list(rowImg, { dir = Enum.FillDirection.Horizontal, padding = 4 })
					local cellW = math.floor((iw - 4) / 2)
					local rowH = 0
					for k = 0, 1 do
						local node = imgs[rowStart + k]
						if node then
							local cell = Theme.new("Frame", { Size = UDim2.new(0, cellW, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = k + 1 }, {})
							cell.Parent = rowImg
							local cimg = Media.createImage(node, { width = cellW, pageBg = Color3.fromRGB(0, 0, 0), onNavigate = rc.navigate })
							cimg.Parent = cell
						end
					end
					rowImg.Size = UDim2.new(1, 0, 0, 0)
				end
			end
		end
		if ib.caption and #ib.caption > 0 then
			local cap = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 3 }, {})
			cap.Parent = card
			Theme.padding(cap, { 4, 8, 4, 8 })
			local cStyle = { fg = Theme.mix(fg, cardBg, 0.35), fs = math.clamp(math.floor(12 * zoom + 0.5), 9, 16), bold = false, italic = false, underline = false, strike = false, align = "center", font = "sans", tt = "" }
			local _, ch = renderInline(ib.caption, cap, math.max(80, width - 16), cStyle, rc)
			cap.Size = UDim2.new(1, 0, 0, ch + 8)
		end
		local rowStyleBase = { fg = fg, fs = baseFs, bold = false, italic = false, underline = false, strike = false, align = "left", font = "sans", tt = "" }
		for ri, row in ipairs(ib.rows or {}) do
			local rowF = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 10 + ri }, {})
			rowF.Parent = card
			if row.header then
				local hStyle = { fg = fg, fs = baseFs, bold = true, italic = false, underline = false, strike = false, align = "center", font = "sans", tt = "" }
				local _, hh = renderInline(row.value or {}, rowF, math.max(80, width - 12), hStyle, rc)
				local headerPad = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 1), BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
				-- rowF has no layout; renderInline wrap is child at (0,0), so add vertical padding via size
				rowF.Size = UDim2.new(1, 0, 0, hh + 6)
			else
				Theme.list(rowF, { dir = Enum.FillDirection.Horizontal, padding = 0 })
				local labelW = math.floor((width - 4) * 0.37)
				local labelF = Theme.new("Frame", { Size = UDim2.new(0, labelW, 0, 0), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 1 }, {})
				labelF.Parent = rowF
				Theme.padding(labelF, { 3, 4, 3, 4 })
				local lStyle = { fg = fg, fs = baseFs, bold = true, italic = false, underline = false, strike = false, align = "left", font = "sans", tt = "" }
				local _, lh = renderInline(row.label or {}, labelF, math.max(40, labelW - 8), lStyle, rc)
				labelF.Size = UDim2.new(0, labelW, 0, lh + 6)
				local valW = math.max(60, width - labelW)
				local valF = Theme.new("Frame", { Size = UDim2.new(0, valW, 0, 0), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 2 }, {})
				valF.Parent = rowF
				Theme.padding(valF, { 3, 4, 3, 4 })
				local _, vh = renderInline(row.value or {}, valF, math.max(40, valW - 8), rowStyleBase, rc)
				valF.Size = UDim2.new(0, valW, 0, vh + 6)
				rowF.Size = UDim2.new(1, 0, 0, math.max(lh, vh) + 6)
			end
		end
		return wrapper
	end

	if kind == "figure" then
		local wrapper = makeWrapper(order)
		wrapper.Parent = parent
		local imgNode = block and block.image
		local caption = block and block.caption or {}
		local naturalW = (imgNode and tonumber(imgNode.w)) or 250
		local cardW = math.min(width, math.max(180, math.floor(naturalW)))
		local outer = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
		outer.Parent = wrapper
		Theme.list(outer, { dir = Enum.FillDirection.Horizontal, padding = 0 })
		local align = (block and block.align) or "right"
		local spacerW = 0
		if align == "right" then spacerW = math.max(0, width - cardW)
		elseif align == "center" then spacerW = math.max(0, math.floor((width - cardW) / 2)) end
		if spacerW > 0 then
			local sp = Theme.new("Frame", { Size = UDim2.new(0, spacerW, 0, 8), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 1 }, {})
			sp.Parent = outer
		end
		local card = Theme.new("Frame", { Size = UDim2.new(0, cardW, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Theme.isDark(rc.pageBg) and Color3.fromRGB(23, 30, 42) or Color3.fromRGB(248, 249, 250), BorderSizePixel = 0, Corner = 2, LayoutOrder = 2 }, {})
		card.Parent = outer
		Theme.stroke(card, Color3.fromRGB(200, 204, 209), 1)
		Theme.list(card, { dir = Enum.FillDirection.Vertical, padding = 4 })
		Theme.padding(card, { 4, 4, 4, 4 })
		if imgNode then
			local img = Media.createImage(imgNode, { width = math.max(80, cardW - 10), pageBg = rc.pageBg, onNavigate = rc.navigate })
			img.LayoutOrder = 1; img.Parent = card
		end
		if #caption > 0 then
			local cap = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 2 }, {})
			cap.Parent = card
			local cStyle = { fg = Theme.mix(style.fg, rc.pageBg, 0.28), fs = math.clamp(math.floor(12.5 * zoom + 0.5), 9, 18), bold = false, italic = false, underline = false, strike = false, align = (align == "center" and "center" or "left"), font = "sans", tt = "" }
			local _, ch = renderInline(caption, cap, math.max(60, cardW - 14), cStyle, rc)
			cap.Size = UDim2.new(1, 0, 0, ch)
		end
		return wrapper
	end

	if kind == "list" then
		local wrapper = makeWrapper(order)
		wrapper.Parent = parent
		if el.id then rc.anchors[el.id] = wrapper end
		Theme.list(wrapper, { dir = Enum.FillDirection.Vertical, padding = 6 })
		local ordered = block and block.ordered
		local start = block and block.start or 1
		local items = {}
		if not el.contentReplaced and block and block.items then
			for _, it in ipairs(block.items) do table.insert(items, { runs = it.runs, children = it.children, blockStyle = it.style, domEl = it }) end
		elseif el.text and el.text ~= "" then
			table.insert(items, { runs = { { text = el.text } } })
		end
		for _, cc in ipairs(el.children or {}) do
			if not cc.isText then
				local childStyle = applyStyle(style, nil, Renderer.getOverride(cc, rc))
				table.insert(items, { runs = runsFromDom(cc, childStyle, rc), children = nil, domEl = cc })
			end
		end
		local innerW = math.max(80, width - 32)
		for i, it in ipairs(items) do
			local row = makeWrapper(i)
			row.Parent = wrapper
			local rowStyle = applyStyle(style, it.blockStyle, nil)
			local marker = Theme.label({ Size = UDim2.new(0, 28, 0, math.ceil((rowStyle.fs or 16) * zoom * 1.3)), Position = UDim2.fromOffset(0, 0), FontFace = Theme.font(rowStyle.font, false, false), TextSize = math.clamp(math.floor((rowStyle.fs or 16) * zoom + 0.5), 9, 60), TextColor3 = rowStyle.fg, Text = ordered and (tostring(start + i - 1) .. ".") or "•" }, "")
			marker.Parent = row
			local content = Theme.new("Frame", { Size = UDim2.new(1, -32, 0, 0), Position = UDim2.fromOffset(32, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
			content.Parent = row
			Theme.list(content, { dir = Enum.FillDirection.Vertical, padding = 6 })
			if it.runs and #it.runs > 0 then
				renderInline(it.runs, content, innerW, rowStyle, rc)
			end
			if it.children and #it.children > 0 then
				local childOrder = 0
				for _, ch in ipairs(it.children) do
					if type(ch) == "table" and ch.t then
						childOrder += 1
						local fake = inflateBlock(ch, nil, rc.domRoot._meta or { byId = {} })
						if fake then renderBlock(fake, content, rc, rowStyle, innerW, childOrder) end
					end
				end
			end
			if it.domEl then rc.gui[it.domEl] = rc.gui[it.domEl] or {} end
		end
		return wrapper
	end

	if kind == "pre" then
		local wrapper = makeWrapper(order)
		wrapper.Parent = parent
		if el.id then rc.anchors[el.id] = wrapper end
		local panel = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Color3.fromRGB(9, 14, 27), BorderSizePixel = 0, Corner = 12 }, {})
		panel.Parent = wrapper
		Theme.stroke(panel, Color3.fromRGB(43, 55, 84), 1)
		Theme.padding(panel, { 12, 14, 12, 14 })
		Theme.list(panel, { dir = Enum.FillDirection.Vertical, padding = 6 })
		if block and block.lang then
			local lang = Theme.label({ Size = UDim2.new(1, 0, 0, 16), TextSize = 11, FontFace = Theme.font("mono", true, false), TextColor3 = Color3.fromRGB(125, 211, 252), Text = tostring(block.lang):upper() }, "")
			lang.LayoutOrder = 1; lang.Parent = panel
		end
		local codeText = el.contentReplaced and (el.text or "") or (block and block.text) or el.text or ""
		codeText = codeText:gsub("\t", "    ")
		local code = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextSize = math.clamp(math.floor(13.5 * zoom + 0.5), 9, 40), FontFace = Theme.font("mono", false, false), TextColor3 = Color3.fromRGB(226, 232, 240), TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = codeText, LayoutOrder = 2 }, "")
		code.Parent = panel
		return wrapper
	end

	if kind == "hr" then
		local wrapper = makeWrapper(order)
		wrapper.Parent = parent
		local line = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 1), Position = UDim2.new(0, 0, 0, 8), BackgroundColor3 = Theme.mix(style.fg, rc.pageBg, 0.78), BackgroundTransparency = 0.2, BorderSizePixel = 0 }, {})
		line.Parent = wrapper
		wrapper.AutomaticSize = Enum.AutomaticSize.None
		wrapper.Size = UDim2.new(1, 0, 0, 18)
		return wrapper
	end

	if kind == "table" then
		local wrapper = makeWrapper(order)
		wrapper.Parent = parent
		if el.id then rc.anchors[el.id] = wrapper end
		local rows = block and block.rows or {}
		if #rows == 0 then wrapper:Destroy(); return nil end
		local colCount = 0
		local colWeight = {}
		for _, row in ipairs(rows) do
			local col = 0
			for _, cell in ipairs(row.cells or {}) do
				local span = math.max(1, cell.colspan or 1)
				local chars = 0
				for _, r in ipairs(cell.runs or {}) do chars += #(r.text or "") end
				for s = 0, span - 1 do
					col += 1
					colCount = math.max(colCount, col)
					local wgt = math.max(4, math.min(44, chars / span))
					if s == 0 then colWeight[col] = math.max(colWeight[col] or 0, wgt) end
				end
			end
		end
		local totalWeight = 0
		for c = 1, colCount do totalWeight += (colWeight[c] or 8) end
		local cellGap = 2
		local tableStyle = { fg = style.fg, fs = math.min(style.fs or 16, 15), bold = style.bold, italic = style.italic, underline = false, strike = false, align = "left", font = style.font, tt = style.tt or "" }
		local panel = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Theme.isDark(rc.pageBg) and Color3.fromRGB(15, 23, 42) or Color3.fromRGB(255, 255, 255), BackgroundTransparency = 0, BorderSizePixel = 0, Corner = 10, ClipsDescendants = true }, {})
		panel.Parent = wrapper
		Theme.stroke(panel, Theme.mix(style.fg, rc.pageBg, 0.72), 1, 0.2)
		Theme.padding(panel, { 2, 2, 4, 2 })
		Theme.list(panel, { dir = Enum.FillDirection.Vertical, padding = 2 })
		for ri, row in ipairs(rows) do
			local rowFrame = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = (row.header and not Theme.isDark(rc.pageBg)) and Color3.fromRGB(238, 242, 255) or ((row.header) and Color3.fromRGB(30, 41, 59) or (ri % 2 == 0 and (Theme.isDark(rc.pageBg) and Color3.fromRGB(13, 20, 36) or Color3.fromRGB(248, 250, 252)) or (Theme.isDark(rc.pageBg) and Color3.fromRGB(17, 25, 42) or Color3.fromRGB(255, 255, 255)))), BackgroundTransparency = 0, BorderSizePixel = 0, LayoutOrder = ri }, {})
			rowFrame.Parent = panel
			Theme.list(rowFrame, { dir = Enum.FillDirection.Horizontal, padding = 0 })
			local col = 0
			for _, cell in ipairs(row.cells or {}) do
				col += 1
				local span = math.max(1, math.min(cell.colspan or 1, colCount - col + 1))
				local weight = 0
				for s = 0, span - 1 do weight += (colWeight[col + s] or 8) end
				col += span - 1
				local cellFrame = Theme.new("Frame", { Size = UDim2.new(weight / totalWeight, -cellGap, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = col }, {})
				cellFrame.Parent = rowFrame
				Theme.padding(cellFrame, { 8, 8, 8, 8 })
				local cStyle = { fg = tableStyle.fg, fs = tableStyle.fs, bold = (row.header or cell.header) and true or tableStyle.bold, italic = tableStyle.italic, underline = false, strike = false, align = cell.align or "left", font = tableStyle.font, tt = tableStyle.tt }
				local runs = cell.runs or {}
				if #runs > 0 then
					renderInline(runs, cellFrame, math.max(30, (width * (weight / totalWeight)) - cellGap - 16), cStyle, rc)
				else
					local spacer = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
					spacer.Parent = cellFrame
				end
			end
		end
		return wrapper
	end

	if kind == "image" then
		local node = block or { src = el.src, alt = el.alt, w = el.w, h = el.h, href = el.href, blocked = el.blocked }
		local card = Media.createImage(node, { width = width, pageBg = rc.pageBg, onNavigate = rc.navigate })
		card.LayoutOrder = order
		card.Parent = parent
		if el.id then rc.anchors[el.id] = card end
		return card
	end

	if kind == "video" then
		local card = Media.createVideo(block, { width = width, cleanup = rc.cleanup, tabId = rc.tabId })
		card.LayoutOrder = order; card.Parent = parent
		return card
	end
	if kind == "audio" then
		rc.audioCount += 1
		local card = Media.createAudio(block, { width = width, cleanup = rc.cleanup, tabId = rc.tabId, index = rc.audioCount })
		card.LayoutOrder = order; card.Parent = parent
		return card
	end
	if kind == "embed" then
		local card = Media.createEmbed(block, { width = width, onNavigate = rc.navigate })
		card.LayoutOrder = order; card.Parent = parent
		return card
	end
	if kind == "note" then
		local wrapper = makeWrapper(order); wrapper.Parent = parent
		local blocked = block and block.tone == "blocked"
		local panel = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = blocked and Color3.fromRGB(127, 29, 29) or Color3.fromRGB(30, 41, 59), BackgroundTransparency = blocked and 0.8 or 0.35, Corner = 10, BorderSizePixel = 0 }, {})
		panel.Parent = wrapper
		Theme.padding(panel, 12); Theme.list(panel, { dir = Enum.FillDirection.Vertical })
		local lbl = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, TextSize = math.clamp(math.floor(13.5 * zoom + 0.5), 9, 30), FontFace = Theme.font("sans", false, false), TextColor3 = blocked and Color3.fromRGB(254, 202, 202) or Color3.fromRGB(203, 213, 225), Text = (el.contentReplaced and el.text) or (block and block.text) or "" }, "")
		lbl.Parent = panel
		return wrapper
	end
	if kind == "hidden" then return nil end

	-- Controls -----------------------------------------------------------------
	if kind == "input" then
		local fieldW = math.min(math.max(160, width), 460)
		local box = Theme.new("TextBox", {
			Size = UDim2.new(0, fieldW, 0, 40), BackgroundColor3 = Color3.fromRGB(248, 250, 252), BorderSizePixel = 0, Corner = 10,
			Text = tostring(el.value or ""), PlaceholderText = el.placeholder or "", PlaceholderColor3 = Color3.fromRGB(148, 163, 184),
			FontFace = Theme.font("sans", false, false), TextSize = math.clamp(math.floor(15 * zoom + 0.5), 10, 32), TextColor3 = Color3.fromRGB(15, 23, 42),
			TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Center, ClearTextOnFocus = false, LayoutOrder = order,
			ClipsDescendants = true,
		}, {})
		Theme.stroke(box, Color3.fromRGB(203, 213, 225), 1)
		Theme.padding(box, { 0, 12, 0, 12 })
		box.Parent = parent
		local syncing = false
		rc.gui[el] = rc.gui[el] or {}; rc.gui[el].box = box
		box:GetPropertyChangedSignal("Text"):Connect(function()
			if syncing then return end
			el.value = box.Text
			rc.opts.onDomEvent(el, "input", { value = box.Text })
		end)
		box.Focused:Connect(function()
			if rc.opts.onFocus then rc.opts.onFocus(el, #box.Text) end
		end)
		box.FocusLost:Connect(function(enter)
			el.value = box.Text
			rc.opts.onDomEvent(el, "change", { value = box.Text })
			if enter then
				local prevented = rc.opts.onDomEvent(el, "keydown", { key = "Enter" })
				if not prevented and el.formId and el.formId ~= "" and rc.opts.onSubmit then rc.opts.onSubmit(el) end
			end
		end)
		if rc.opts.focusEl == el then
			task.defer(function() if box.Parent then box:CaptureFocus(); pcall(function() box.CursorPosition = rc.opts.focusCursor or #box.Text + 1 end) end end)
		end
		return box
	end

	if kind == "textarea" then
		local fieldW = math.min(math.max(200, width), 560)
		local rows = (block and block.rows) or 3
		local height = math.max(84, rows * 22 + 24)
		local box = Theme.new("TextBox", {
			Size = UDim2.new(0, fieldW, 0, height), BackgroundColor3 = Color3.fromRGB(248, 250, 252), BorderSizePixel = 0, Corner = 10,
			Text = tostring(el.value or ""), PlaceholderText = el.placeholder or "", PlaceholderColor3 = Color3.fromRGB(148, 163, 184),
			FontFace = Theme.font("sans", false, false), TextSize = math.clamp(math.floor(15 * zoom + 0.5), 10, 32), TextColor3 = Color3.fromRGB(15, 23, 42),
			TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, ClearTextOnFocus = false, MultiLine = true, TextWrapped = true, LayoutOrder = order,
		}, {})
		Theme.stroke(box, Color3.fromRGB(203, 213, 225), 1)
		Theme.padding(box, 10)
		box.Parent = parent
		rc.gui[el] = rc.gui[el] or {}; rc.gui[el].box = box
		box:GetPropertyChangedSignal("Text"):Connect(function() el.value = box.Text; rc.opts.onDomEvent(el, "input", { value = box.Text }) end)
		box.FocusLost:Connect(function() el.value = box.Text; rc.opts.onDomEvent(el, "change", { value = box.Text }) end)
		return box
	end

	if kind == "select" then
		local fieldW = math.min(math.max(160, width), 360)
		local function currentLabel()
			for _, opt in ipairs(el.options or {}) do if opt.value == el.value then return opt.label or opt.value end end
			return (el.options and el.options[1] and (el.options[1].label or el.options[1].value)) or "Selecionar"
		end
		local btn = Theme.new("TextButton", {
			Size = UDim2.new(0, fieldW, 0, 40), BackgroundColor3 = Color3.fromRGB(248, 250, 252), BorderSizePixel = 0, Corner = 10, AutoButtonColor = true,
			Text = "  " .. currentLabel() .. "    ▼", FontFace = Theme.font("sans", false, false), TextSize = math.clamp(math.floor(15 * zoom + 0.5), 10, 32),
			TextColor3 = Color3.fromRGB(15, 23, 42), TextXAlignment = Enum.TextXAlignment.Left, LayoutOrder = order,
		}, {})
		Theme.stroke(btn, Color3.fromRGB(203, 213, 225), 1); Theme.padding(btn, { 0, 10, 0, 4 })
		btn.Parent = parent
		rc.gui[el] = rc.gui[el] or {}; rc.gui[el].btn = btn
		btn.MouseButton1Click:Connect(function()
			-- close any open select popup
			if rc.closePopup then rc.closePopup() end
			local count = math.min(#(el.options or {}), 12)
			if count == 0 then return end
			local popH = count * 36 + 8
			local popup = Theme.new("Frame", { Size = UDim2.fromOffset(fieldW, popH), BackgroundColor3 = Color3.fromRGB(15, 23, 42), BorderSizePixel = 0, Corner = 10, ZIndex = 60, ClipsDescendants = true }, {})
			Theme.stroke(popup, Theme.C.borderHi, 1)
			local absPos = btn.AbsolutePosition - rc.viewport.AbsolutePosition
			local x = absPos.X
			local y = absPos.Y + btn.AbsoluteSize.Y + 4
			if y + popH > rc.viewport.AbsoluteSize.Y then y = math.max(4, absPos.Y - popH - 4) end
			x = math.clamp(x, 4, math.max(4, rc.viewport.AbsoluteSize.X - fieldW - 4))
			popup.Position = UDim2.fromOffset(x, y)
			popup.Parent = rc.viewport
			local closer = Theme.new("TextButton", { Size = UDim2.new(1, 0, 1, 0), Position = UDim2.new(0, -x, 0, -y), BackgroundTransparency = 1, Text = "", AutoButtonColor = false, ZIndex = 59 }, {})
			closer.Parent = popup
			local function close()
				if popup.Parent then popup:Destroy() end
				if rc.closePopup == close then rc.closePopup = nil end
			end
			rc.closePopup = close
			closer.MouseButton1Click:Connect(close)
			local idx = 0
			for _, opt in ipairs(el.options or {}) do
				if idx >= 12 then break end
				idx += 1
				local selected = opt.value == el.value
				local item = Theme.new("TextButton", { Size = UDim2.new(1, -8, 0, 34), Position = UDim2.fromOffset(4, 4 + (idx - 1) * 36), BackgroundColor3 = selected and Color3.fromRGB(49, 46, 129) or Color3.fromRGB(15, 23, 42), BackgroundTransparency = 0, BorderSizePixel = 0, Corner = 6, AutoButtonColor = true, Text = "  " .. (opt.label or opt.value), FontFace = Theme.font("sans", selected, false), TextSize = 13, TextColor3 = Color3.fromRGB(226, 232, 240), TextXAlignment = Enum.TextXAlignment.Left, ZIndex = 61, ClipsDescendants = true }, {})
				item.Parent = popup
				item.MouseButton1Click:Connect(function()
					el.value = opt.value
					btn.Text = "  " .. (opt.label or opt.value) .. "    ▼"
					close()
					rc.opts.onDomEvent(el, "change", { value = opt.value })
				end)
			end
		end)
		return btn
	end

	if kind == "check" then
		local wrapper = makeWrapper(order); wrapper.Parent = parent
		local row = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 32), BackgroundTransparency = 1, BorderSizePixel = 0, Active = true }, {})
		row.Parent = wrapper
		local isRadio = el.inputType == "radio"
		local toggle = Theme.new("TextButton", { Size = UDim2.fromOffset(22, 22), Position = UDim2.fromOffset(0, 4), BackgroundColor3 = el.checked and Theme.C.accent or Color3.fromRGB(248, 250, 252), BorderSizePixel = 0, Corner = isRadio and 11 or 6, AutoButtonColor = true, Text = "", FontFace = Theme.font("sans", true, false), TextSize = 14, TextColor3 = Theme.C.white, ZIndex = 2 }, {})
		Theme.stroke(toggle, el.checked and Theme.C.accent or Color3.fromRGB(148, 163, 184), 1.5)
		toggle.Parent = row
		if el.checked then toggle.Text = "✓" end
		local lbl = Theme.new("TextButton", { Size = UDim2.new(1, -32, 0, 32), Position = UDim2.fromOffset(32, 0), BackgroundTransparency = 1, BorderSizePixel = 0, AutoButtonColor = false, TextSize = math.clamp(math.floor((style.fs or 16) * zoom + 0.5), 9, 34), FontFace = Theme.font(style.font, false, false), TextColor3 = style.fg, Text = el.label or "", TextWrapped = true, TextTruncate = Enum.TextTruncate.AtEnd, TextXAlignment = Enum.TextXAlignment.Left }, {})
		lbl.Parent = row
		local function syncVisual()
			toggle.BackgroundColor3 = el.checked and Theme.C.accent or Color3.fromRGB(248, 250, 252)
			toggle.Text = el.checked and "✓" or ""
			Theme.stroke(toggle, el.checked and Theme.C.accent or Color3.fromRGB(148, 163, 184), 1.5)
		end
		local function setChecked(v)
			if isRadio and v then
				-- uncheck sibling radios in same group
				local function scan(node)
					if node.isText then return end
					if node ~= el and node.kind == "check" and node.inputType == "radio" and node.name == el.name and (node.formId or "") == (el.formId or "") then
						node.checked = false
						local g = rc.gui[node]
						if g and g.syncVisual then g.syncVisual() end
					end
					for _, c in ipairs(node.children or {}) do scan(c) end
				end
				scan(rc.domRoot)
			end
			el.checked = v
			syncVisual()
		end
		rc.gui[el] = rc.gui[el] or {}; rc.gui[el].syncVisual = syncVisual
		local function toggleFn()
			if isRadio then setChecked(true) else setChecked(not el.checked) end
			rc.opts.onDomEvent(el, "click", {})
			rc.opts.onDomEvent(el, "change", { checked = el.checked })
		end
		toggle.MouseButton1Click:Connect(toggleFn)
		lbl.MouseButton1Click:Connect(toggleFn)
		return wrapper
	end

	if kind == "button" then
		local label = controlLabel(el)
		if label == nil or label == "" then label = "Botao" end
		local bkind = (block and block.kind) or el.inputType or "button"
		local fsPx = math.clamp(math.floor(14.5 * zoom + 0.5), 9, 32)
		local wpx = math.min(math.max(96, math.ceil(measureText(label, fsPx, "sans", true, false)) + 34), math.max(120, width))
		local hpx = 40
		local bg = bkind == "submit" and Theme.C.accent or (Theme.isDark(rc.pageBg) and Color3.fromRGB(51, 65, 85) or Color3.fromRGB(226, 232, 240))
		local fg = bkind == "submit" and Theme.C.white or (Theme.isDark(rc.pageBg) and Color3.fromRGB(226, 232, 240) or Color3.fromRGB(15, 23, 42))
		if ov and ov.bg then bg = ov.bg end
		if ov and ov.fg then fg = ov.fg end
		local btn = Theme.new("TextButton", {
			Size = UDim2.new(0, wpx, 0, hpx), BackgroundColor3 = bg, BorderSizePixel = 0, Corner = 10, AutoButtonColor = true,
			Text = label, FontFace = Theme.font("sans", true, false), TextSize = fsPx, TextColor3 = fg, LayoutOrder = order, ClipsDescendants = true,
		}, {})
		if bkind ~= "submit" and not (Theme.isDark(rc.pageBg)) then Theme.stroke(btn, Color3.fromRGB(203, 213, 225), 1) end
		Theme.padding(btn, { 0, 12, 0, 12 })
		btn.Parent = parent
		rc.gui[el] = rc.gui[el] or {}; rc.gui[el].btn = btn
		btn.MouseButton1Click:Connect(function()
			local prevented = rc.opts.onDomEvent(el, "click", {})
			if prevented then return end
			if bkind == "submit" then
				rc.opts.onSubmit(el)
			elseif bkind == "reset" then
				local formId = el.formId
				for _, ctl in ipairs(rc.forms[formId] or {}) do
					if ctl.block then
						ctl.value = ctl.block.value
						if ctl.kind == "check" then ctl.checked = ctl.block.checked or false; local g = rc.gui[ctl]; if g and g.syncVisual then g.syncVisual() end end
					end
				end
				if rc.opts.onRerender then rc.opts.onRerender() end
			end
		end)
		return btn
	end

	-- Fallback: render as paragraph text
	local wrapper = makeWrapper(order); wrapper.Parent = parent
	local txt = domText(el)
	if txt == "" then wrapper:Destroy(); return nil end
	renderInline({ { text = txt } }, wrapper, width, style, rc)
	return wrapper
end

RenderBlocks = function(el, parent, rc, parentStyle, width, order) return renderBlock(el, parent, rc, parentStyle, width, order) end

-- Public render ---------------------------------------------------------------
function Renderer.render(viewport, domRoot, opts)
	opts = opts or {}
	local meta = domRoot._meta or { page = { bg = "#ffffff", fg = "#1a1a1a", font = "sans", fs = 16 }, classStyles = {}, url = "" }
	local pageBg = Theme.hex(meta.page.bg or "#ffffff", Color3.fromRGB(255, 255, 255))
	local pageFg = Theme.hex(meta.page.fg or "#1a1a1a", Color3.fromRGB(26, 26, 26))
	local rc = {
		domRoot = domRoot, viewport = viewport, opts = opts, zoom = opts.zoom or 1,
		pageBg = pageBg, pageFg = pageFg, linkColor = meta.page.linkColor and Theme.hex(meta.page.linkColor, nil) or nil, classStyles = meta.classStyles or {}, cleanup = opts.cleanup or {},
		gui = {}, forms = {}, anchors = {}, tabId = opts.tabId or 0, audioCount = 0,
	}
	-- Clear previous render
	for _, c in ipairs(viewport:GetChildren()) do c:Destroy() end
	if rc.closePopup then rc.closePopup = nil end

	local viewportW = viewport.AbsoluteSize.X
	if viewportW < 100 then viewportW = 780 end
	local viewportH = viewport.AbsoluteSize.Y
	if viewportH < 100 then viewportH = 520 end
	local pageMeta = meta.page or {}
	local pageAlign = (pageMeta.align == "center" or pageMeta.align == "right") and pageMeta.align or "left"
	local bodyPad = type(pageMeta.pad) == "table" and pageMeta.pad or nil
	local topPad, bottomPad = 22, 46
	if bodyPad then
		local pt = tonumber(bodyPad[1]) or 0
		local pb = tonumber(bodyPad[3]) or 0
		if pt > 0 then topPad = math.clamp(math.floor(pt), 0, 220) end
		if pb > 0 then bottomPad = math.clamp(math.floor(pb), 24, 160) end
	end
	local margin = math.clamp(math.floor((viewportW - 860) / 2), 22, 170)
	local contentW = math.max(240, viewportW - margin * 2)
	local contentSize = UDim2.new(1, -margin * 2, 0, 0)
	-- Paginas com body { max-width: X; margin: 0 auto } (ex.: example.com) usam coluna fixa centralizada.
	local centeredMax = pageMeta.center == true and tonumber(pageMeta.maxWidth)
	if centeredMax and centeredMax > 0 then
		contentW = math.min(math.floor(centeredMax), math.max(240, viewportW - 44))
		margin = math.max(0, math.floor((viewportW - contentW) / 2))
		contentSize = UDim2.new(0, contentW, 0, 0)
	end

	local scroll = Theme.new("ScrollingFrame", {
		Size = UDim2.new(1, 0, 1, 0), Position = UDim2.fromOffset(0, 0), BackgroundColor3 = pageBg, BorderSizePixel = 0,
		CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollingEnabled = true, ScrollBarThickness = 6, ScrollBarImageColor3 = Theme.mix(pageFg, pageBg, 0.55), ScrollBarImageTransparency = 0.25,
		ClipsDescendants = true, Active = true,
	}, {})
	scroll.Parent = viewport
	rc.scroll = scroll
	rc.viewportW = viewportW

	local content = Theme.new("Frame", {
		Size = contentSize, Position = UDim2.fromOffset(margin, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1, BorderSizePixel = 0,
	}, {})
	content.Parent = scroll
	Theme.list(content, { dir = Enum.FillDirection.Vertical, padding = 10 })
	Theme.padding(content, { topPad, 0, bottomPad, 0 })

	local style = { fg = pageFg, fs = pageMeta.fs or 16, bold = false, italic = false, underline = false, strike = false, align = pageAlign, font = pageMeta.font or "sans", tt = "" }
	collectForms(domRoot, rc)
	rc.navigate = function(url)
		if opts.onNavigate then opts.onNavigate(url) end
	end
	rc.scrollToAnchor = function(id)
		local target = rc.anchors[id]
		if not target then return end
		local y = 0
		local obj = target
		if obj and obj.Parent then
			local pos = obj.AbsolutePosition.Y - scroll.AbsolutePosition.Y + scroll.CanvasPosition.Y
			y = math.max(0, pos - 18)
		end
		scroll.CanvasPosition = Vector2.new(0, y)
	end

	local order = 0
	for _, child in ipairs(domRoot.children or {}) do
		if not child.isText then
			order += 1
			renderBlock(child, content, rc, style, contentW, order)
		end
	end
	if order == 0 then
		local empty = Theme.label({ Size = UDim2.new(1, 0, 0, 40), TextSize = 16, TextColor3 = Theme.mix(pageFg, pageBg, 0.4), Text = "Pagina vazia.", LayoutOrder = 1 }, "")
		Theme.padding(content, { 0, 0, 0, 0 })
		empty.Parent = content
	end

	if opts.preserveScrollY and opts.preserveScrollY > 0 then
		local y = opts.preserveScrollY
		task.defer(function()
			if scroll.Parent then scroll.CanvasPosition = Vector2.new(0, y) end
		end)
	end
	return rc
end

function Renderer.getControlLabel(el) return controlLabel(el) end
function Renderer.runsFromDom(el, style, rc) return runsFromDom(el, style, rc) end

return Renderer
