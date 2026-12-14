-- Theme.luau: palette, fonts, color helpers and tiny UI constructors.

local Theme = {}

Theme.C = {
	bg0 = Color3.fromRGB(7, 10, 18),
	bg1 = Color3.fromRGB(12, 18, 32),
	bg2 = Color3.fromRGB(17, 25, 44),
	win = Color3.fromRGB(14, 19, 32),
	chrome = Color3.fromRGB(17, 23, 39),
	chromeHi = Color3.fromRGB(23, 31, 51),
	surface = Color3.fromRGB(24, 33, 54),
	surface2 = Color3.fromRGB(32, 43, 68),
	border = Color3.fromRGB(43, 55, 84),
	borderHi = Color3.fromRGB(66, 82, 120),
	text = Color3.fromRGB(233, 238, 248),
	textDim = Color3.fromRGB(165, 177, 200),
	muted = Color3.fromRGB(122, 136, 162),
	accent = Color3.fromRGB(108, 140, 255),
	accent2 = Color3.fromRGB(56, 189, 248),
	violet = Color3.fromRGB(167, 139, 250),
	pink = Color3.fromRGB(244, 114, 182),
	green = Color3.fromRGB(52, 211, 153),
	greenDark = Color3.fromRGB(16, 74, 58),
	amber = Color3.fromRGB(251, 191, 36),
	red = Color3.fromRGB(248, 113, 113),
	white = Color3.fromRGB(255, 255, 255),
	black = Color3.fromRGB(0, 0, 0),
}

local colorCache = {}
function Theme.hex(str, fallback)
	if type(str) ~= "string" then return fallback or Color3.fromRGB(26, 26, 26) end
	local c = colorCache[str]
	if c then return c end
	local h = str:gsub("#", "")
	if #h == 3 then h = h:sub(1,1)..h:sub(1,1)..h:sub(2,2)..h:sub(2,2)..h:sub(3,3)..h:sub(3,3) end
	if #h ~= 6 or not h:match("^%x+$") then return fallback or Color3.fromRGB(26, 26, 26) end
	c = Color3.fromRGB(tonumber(h:sub(1,2), 16), tonumber(h:sub(3,4), 16), tonumber(h:sub(5,6), 16))
	colorCache[str] = c
	return c
end

function Theme.luminance(c)
	local function lin(x) return x <= 0.03928 and x / 12.92 or ((x + 0.055) / 1.055) ^ 2.4 end
	return 0.2126 * lin(c.R) + 0.7152 * lin(c.G) + 0.0722 * lin(c.B)
end

function Theme.isDark(c)
	return Theme.luminance(c) < 0.38
end

function Theme.readableOn(c, fallback)
	if not c then return fallback or Theme.C.text end
	return Theme.isDark(c) and Color3.fromRGB(241, 245, 249) or Color3.fromRGB(17, 24, 39)
end

function Theme.mix(a, b, t)
	return Color3.new(a.R + (b.R - a.R) * t, a.G + (b.G - a.G) * t, a.B + (b.B - a.B) * t)
end

-- Fonts ---------------------------------------------------------------------
local fontCache = {}
local FAMILIES = {
	sans = "rbxasset://fonts/families/GothamSSm.json",
	serif = "rbxasset://fonts/families/Merriweather.json",
	mono = "rbxasset://fonts/families/RobotoMono.json",
}
local FALLBACK = {
	sans = Enum.Font.GothamMedium, sansBold = Enum.Font.GothamBold,
	serif = Enum.Font.Merriweather, serifBold = Enum.Font.Merriweather,
	mono = Enum.Font.RobotoMono, monoBold = Enum.Font.RobotoMono,
}

function Theme.font(kind, bold, italic)
	kind = kind or "sans"
	local key = kind .. (bold and "|b" or "|n") .. (italic and "|i" or "|n")
	local f = fontCache[key]
	if f then return f end
	local ok, res = pcall(function()
		return Font.new(FAMILIES[kind] or FAMILIES.sans, bold and Enum.FontWeight.Bold or Enum.FontWeight.Medium, italic and Enum.FontStyle.Italic or Enum.FontStyle.Normal)
	end)
	if not ok or not res then
		local fb = kind == "mono" and FALLBACK.mono or (kind == "serif" and FALLBACK.serif or (bold and FALLBACK.sansBold or FALLBACK.sans))
		res = Font.fromEnum(fb)
	end
	fontCache[key] = res
	return res
end

function Theme.fontEnum(kind, bold)
	if kind == "mono" then return Enum.Font.RobotoMono end
	if kind == "serif" then return bold and Enum.Font.Merriweather or Enum.Font.Merriweather end
	return bold and Enum.Font.GothamBold or Enum.Font.GothamMedium
end

-- UI constructors -----------------------------------------------------------
local function applyPadding(inst, pad)
	if type(pad) == "number" then
		local p = Instance.new("UIPadding")
		p.PaddingTop = UDim.new(0, pad); p.PaddingBottom = UDim.new(0, pad)
		p.PaddingLeft = UDim.new(0, pad); p.PaddingRight = UDim.new(0, pad)
		p.Parent = inst
	elseif type(pad) == "table" then
		local p = Instance.new("UIPadding")
		p.PaddingTop = UDim.new(0, pad[1] or pad.Top or 0)
		p.PaddingRight = UDim.new(0, pad[2] or pad.Right or 0)
		p.PaddingBottom = UDim.new(0, pad[3] or pad.Bottom or 0)
		p.PaddingLeft = UDim.new(0, pad[4] or pad.Left or 0)
		p.Parent = inst
	end
end

function Theme.stroke(inst, color, thickness, transparency)
	local s = Instance.new("UIStroke")
	s.Color = color or Theme.C.border
	s.Thickness = thickness or 1
	s.Transparency = transparency or 0
	s.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	s.Parent = inst
	return s
end

function Theme.padding(inst, pad) applyPadding(inst, pad) end

function Theme.gradient(inst, c1, c2, rotation)
	local g = Instance.new("UIGradient")
	g.Color = ColorSequence.new(c1, c2)
	g.Rotation = rotation or 0
	g.Parent = inst
	return g
end

function Theme.corner(inst, radius)
	local c = Instance.new("UICorner")
	c.CornerRadius = UDim.new(0, radius or 12)
	c.Parent = inst
	return c
end

function Theme.list(inst, props)
	local l = Instance.new("UIListLayout")
	l.FillDirection = (props and props.dir) or Enum.FillDirection.Vertical
	l.SortOrder = Enum.SortOrder.LayoutOrder
	l.Padding = UDim.new(0, (props and props.padding) or 0)
	if props then
		if props.halign then l.HorizontalAlignment = props.halign end
		if props.valign then l.VerticalAlignment = props.valign end
		if props.wrap ~= nil then l.Wraplines = props.wrap end
	end
	l.Parent = inst
	return l
end

function Theme.grid(inst, props)
	local g = Instance.new("UIGridLayout")
	g.CellSize = props.cell or UDim2.new(0.25, -9, 0, 92)
	g.CellPadding = props.padding or UDim2.new(0, 12, 0, 12)
	g.SortOrder = Enum.SortOrder.LayoutOrder
	g.HorizontalAlignment = props.halign or Enum.HorizontalAlignment.Left
	g.Parent = inst
	return g
end

-- Generic instance helper: Theme.new("Frame", { Parent=..., Size=..., ... }, { child1, child2 })
function Theme.new(className, props, children)
	local inst = Instance.new(className)
	local corner = nil
	local strokeCfg = nil
	local padCfg = nil
	local gradCfg = nil
	local listCfg = nil
	local gridCfg = nil
	for k, v in pairs(props or {}) do
		if k == "Corner" then corner = v
		elseif k == "Stroke" then strokeCfg = v
		elseif k == "Pad" then padCfg = v
		elseif k == "Grad" then gradCfg = v
		elseif k == "List" then listCfg = v
		elseif k == "Grid" then gridCfg = v
		elseif k ~= "Parent" then inst[k] = v end
	end
	if corner then Theme.corner(inst, corner) end
	if strokeCfg then Theme.stroke(inst, strokeCfg.color or strokeCfg[1], strokeCfg.thickness or strokeCfg[2] or 1, strokeCfg.transparency or strokeCfg[3] or 0) end
	if padCfg then applyPadding(inst, padCfg) end
	if gradCfg then Theme.gradient(inst, gradCfg[1], gradCfg[2], gradCfg[3]) end
	if listCfg then Theme.list(inst, listCfg) end
	if gridCfg then Theme.grid(inst, gridCfg) end
	for _, c in ipairs(children or {}) do
		if c then c.Parent = inst end
	end
	if props and props.Parent then inst.Parent = props.Parent end
	return inst
end

function Theme.label(props, text)
	local p = {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		FontFace = Theme.font("sans", false, false),
		TextColor3 = Theme.C.text,
		TextSize = 14,
		Text = text or "",
		TextXAlignment = Enum.TextXAlignment.Left,
		TextYAlignment = Enum.TextYAlignment.Center,
		TextTruncate = Enum.TextTruncate.AtEnd,
	}
	for k, v in pairs(props or {}) do p[k] = v end
	if p.FontFace == nil then p.FontFace = Theme.font("sans", false, false) end
	return Theme.new("TextLabel", p, {})
end

-- Pill / chip button used across chrome.
function Theme.chip(props, text, onClick)
	local p = {
		BackgroundColor3 = props.bg or Theme.C.surface,
		BackgroundTransparency = props.bgTransparency or 0,
		AutoButtonColor = true,
		BorderSizePixel = 0,
		Corner = props.radius or 10,
		Text = text,
		FontFace = Theme.font("sans", props.bold or false, false),
		TextSize = props.textSize or 13,
		TextColor3 = props.color or Theme.C.text,
		TextTruncate = Enum.TextTruncate.AtEnd,
		Size = props.size or UDim2.new(0, 82, 0, 28),
		Position = props.position,
		Visible = props.visible ~= false,
	}
	local b = Theme.new("TextButton", p, {})
	if props.Parent then b.Parent = props.Parent end
	if props.stroke then Theme.stroke(b, props.stroke, 1) end
	if props.pad then applyPadding(b, props.pad) end
	if onClick then
		b.MouseButton1Click:Connect(onClick)
	end
	return b
end

function Theme.pill(parent, props, text)
	props = props or {}
	props.Parent = parent
	props.size = props.size or UDim2.new(0, 86, 0, 24)
	props.radius = props.radius or 12
	props.textSize = props.textSize or 11
	props.bold = props.bold ~= false
	local b = Theme.chip(props, text)
	if props.stroke then Theme.stroke(b, props.stroke, 1) end
	return b
end

return Theme
