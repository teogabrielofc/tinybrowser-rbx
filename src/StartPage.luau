-- StartPage.luau: native "new tab" page with search, quick links and live gateway/OISD status.

local Theme = require(script.Parent:WaitForChild("Theme"))

local StartPage = {}

local function shortNum(n)
	local s = tostring(math.floor(tonumber(n) or 0))
	local out = s:reverse():gsub("(%d%d%d)", "%1."):reverse()
	out = out:gsub("^%.", ""):gsub("%.$", "")
	return out
end

local LINKS = {
	{ title = "Wikipedia", host = "pt.wikipedia.org", url = "https://pt.wikipedia.org/", color = Color3.fromRGB(96, 165, 250), glyph = "W" },
	{ title = "Hacker News", host = "news.ycombinator.com", url = "https://news.ycombinator.com/", color = Color3.fromRGB(251, 146, 60), glyph = "Y" },
	{ title = "Example", host = "example.com", url = "https://example.com/", color = Color3.fromRGB(167, 139, 250), glyph = "E" },
	{ title = "MDN Web Docs", host = "developer.mozilla.org", url = "https://developer.mozilla.org/pt-BR/", color = Color3.fromRGB(52, 211, 153), glyph = "M" },
	{ title = "Lab de CSS", host = "tb://demo/css", url = "tb://demo/css", color = Color3.fromRGB(244, 114, 182), glyph = "C" },
	{ title = "Lab de TinyJS", host = "tb://demo/js", url = "tb://demo/js", color = Color3.fromRGB(251, 191, 36), glyph = "J" },
	{ title = "Lab de Mídia", host = "tb://demo/media", url = "tb://demo/media", color = Color3.fromRGB(45, 212, 191), glyph = "V" },
	{ title = "Lab de Forms", host = "tb://demo/forms", url = "tb://demo/forms", color = Color3.fromRGB(196, 181, 253), glyph = "F" },
}

local FEATURES = {
	{ name = "HTML semântico", desc = "títulos, listas, tabelas", color = Theme.C.accent2 },
	{ name = "CSS (subset)", desc = "cores, fontes, alinhamento", color = Theme.C.violet },
	{ name = "TinyJS", desc = "interpretador JS + DOM", color = Theme.C.amber },
	{ name = "Imagens", desc = "sharp + EditableImage", color = Theme.C.pink },
	{ name = "Vídeo e som", desc = "VideoFrame e Sound", color = Theme.C.green },
	{ name = "Shield OISD", desc = "lista OISD + HTTPS", color = Theme.C.red },
}

function StartPage.build(parentFrame, opts)
	opts = opts or {}
	local viewportW = opts.width or parentFrame.AbsoluteSize.X
	if viewportW < 100 then viewportW = 780 end
	local viewportH = opts.height or parentFrame.AbsoluteSize.Y
	if viewportH < 100 then viewportH = 520 end

	local scroll = Theme.new("ScrollingFrame", {
		Size = UDim2.new(1, 0, 1, 0), BackgroundColor3 = Color3.fromRGB(9, 14, 26), BorderSizePixel = 0,
		CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y,
		ScrollingEnabled = true, ScrollBarThickness = 6, ScrollBarImageColor3 = Color3.fromRGB(70, 85, 120), ScrollBarImageTransparency = 0.25,
		ClipsDescendants = true, Active = true,
	}, {})
	scroll.Parent = parentFrame

	-- soft gradient backdrop
	local bgGlow = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 420), BackgroundColor3 = Color3.fromRGB(30, 41, 80), BackgroundTransparency = 0.55, BorderSizePixel = 0 }, {})
	bgGlow.Parent = scroll
	Theme.gradient(bgGlow, Color3.fromRGB(37, 46, 120), Color3.fromRGB(9, 14, 26), 90)
	-- decorative orbs (non-interactive because Active=false)
	local orb1 = Theme.new("Frame", { Size = UDim2.fromOffset(260, 260), Position = UDim2.new(1, -180, 0, -90), BackgroundColor3 = Color3.fromRGB(99, 102, 241), BackgroundTransparency = 0.86, BorderSizePixel = 0, Corner = 130, Active = false }, {})
	orb1.Parent = scroll
	local orb2 = Theme.new("Frame", { Size = UDim2.fromOffset(180, 180), Position = UDim2.new(0, -60, 0, 180), BackgroundColor3 = Color3.fromRGB(236, 72, 153), BackgroundTransparency = 0.9, BorderSizePixel = 0, Corner = 90, Active = false }, {})
	orb2.Parent = scroll

	local contentW = math.min(viewportW - 44, 920)
	local left = math.floor((viewportW - contentW) / 2)
	local content = Theme.new("Frame", {
		Size = UDim2.new(0, contentW, 0, 0), Position = UDim2.fromOffset(left, 0), AutomaticSize = Enum.AutomaticSize.Y,
		BackgroundTransparency = 1, BorderSizePixel = 0,
	}, {})
	content.Parent = scroll
	Theme.list(content, { dir = Enum.FillDirection.Vertical, padding = 18 })
	Theme.padding(content, { 30, 0, 40, 0 })

	-- Hero -----------------------------------------------------------------------
	local hero = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 1 }, {})
	hero.Parent = content
	Theme.list(hero, { dir = Enum.FillDirection.Vertical, padding = 10 })

	local pill = Theme.pill(hero, { size = UDim2.new(0, 214, 0, 24), bg = Color3.fromRGB(49, 46, 129), bgTransparency = 0.25, color = Color3.fromRGB(199, 210, 254), textSize = 11, stroke = Color3.fromRGB(99, 102, 241), bold = true, LayoutOrder = 1 }, "TINYBROWSER · ROBLOX EDITION")
	pill.LayoutOrder = 1

	local titleSize = contentW < 620 and 30 or 40
	local title = Theme.label({ Size = UDim2.new(1, 0, 0, titleSize + 14), LayoutOrder = 2, FontFace = Theme.font("sans", true, false), TextSize = titleSize, TextColor3 = Theme.C.white, Text = "A web, dentro do Roblox.", TextTruncate = Enum.TextTruncate.None }, "")
	title.Parent = hero
	Theme.gradient(title, Color3.fromRGB(255, 255, 255), Color3.fromRGB(147, 197, 253), 0)

	local subtitle = Theme.label({ Size = UDim2.new(1, -20, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 3, FontFace = Theme.font("sans", false, false), TextSize = 15, TextColor3 = Color3.fromRGB(148, 163, 184), TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "HTML, CSS, TinyJS, imagens, vídeo e som — tudo desenhado em UI de verdade, com o Shield OISD filtrando domínios antes de qualquer coisa chegar no Roblox." }, "")
	subtitle.Parent = hero

	-- Search bar ----------------------------------------------------------------
	local searchWrap = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 2 }, {})
	searchWrap.Parent = content
	local bar = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 54), BackgroundColor3 = Color3.fromRGB(15, 23, 42), BorderSizePixel = 0, Corner = 16 }, {})
	bar.Parent = searchWrap
	local barStroke = Theme.stroke(bar, Theme.C.border, 1.2)
	local box = Theme.new("TextBox", {
		Size = UDim2.new(1, -132, 1, 0), Position = UDim2.fromOffset(20, 0), BackgroundTransparency = 1, BorderSizePixel = 0,
		PlaceholderText = "Pesquise na web ou digite um endereço…", PlaceholderColor3 = Color3.fromRGB(100, 116, 139),
		Text = "", FontFace = Theme.font("sans", false, false), TextSize = 16, TextColor3 = Theme.C.text,
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Center, ClearTextOnFocus = false,
	}, {})
	box.Parent = bar
	local goBtn = Theme.new("TextButton", {
		Size = UDim2.new(0, 98, 0, 40), Position = UDim2.new(1, -108, 0.5, -20), BackgroundColor3 = Theme.C.accent, BorderSizePixel = 0, Corner = 12,
		Text = "Buscar  →", FontFace = Theme.font("sans", true, false), TextSize = 14, TextColor3 = Theme.C.white, AutoButtonColor = true,
	}, {})
	goBtn.Parent = bar
	local function submitSearch()
		local text = box.Text
		if text and text:match("%S") and opts.onSearchOrNavigate then opts.onSearchOrNavigate(text) end
	end
	goBtn.MouseButton1Click:Connect(submitSearch)
	box.FocusLost:Connect(function(enter) if enter then submitSearch() end end)
	box.Focused:Connect(function() barStroke.Color = Theme.C.accent end)
	box.FocusLost:Connect(function() barStroke.Color = Theme.C.border end)

	-- Quick links ----------------------------------------------------------------
	local linksHeader = Theme.label({ Size = UDim2.new(1, 0, 0, 20), LayoutOrder = 3, FontFace = Theme.font("sans", true, false), TextSize = 12, TextColor3 = Color3.fromRGB(122, 136, 162), Text = "ATALHOS" }, "")
	linksHeader.Parent = content

	local grid = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 4 }, {})
	grid.Parent = content
	local cols = contentW < 560 and 2 or 4
	Theme.grid(grid, { cell = UDim2.new(1 / cols, -9, 0, 92), padding = UDim2.new(0, 12, 0, 12) })

	for i, link in ipairs(LINKS) do
		local tile = Theme.new("TextButton", {
			BackgroundColor3 = Color3.fromRGB(17, 25, 43), BackgroundTransparency = 0, BorderSizePixel = 0, Corner = 14, Text = "", AutoButtonColor = false, LayoutOrder = i,
		}, {})
		local tileStroke = Theme.stroke(tile, Color3.fromRGB(36, 48, 76), 1)
		local icon = Theme.new("Frame", { Size = UDim2.fromOffset(38, 38), Position = UDim2.fromOffset(12, 12), BackgroundColor3 = link.color, BackgroundTransparency = 0.82, Corner = 11, BorderSizePixel = 0, Active = false }, {})
		icon.Parent = tile
		local glyph = Theme.label({ Size = UDim2.new(1, 0, 1, 0), FontFace = Theme.font("sans", true, false), TextSize = 18, TextColor3 = link.color, TextXAlignment = Enum.TextXAlignment.Center, TextYAlignment = Enum.TextYAlignment.Center, Text = link.glyph, Active = false }, "")
		glyph.Parent = icon
		local tTitle = Theme.label({ Size = UDim2.new(1, -70, 0, 20), Position = UDim2.fromOffset(60, 12), FontFace = Theme.font("sans", true, false), TextSize = 14, TextColor3 = Color3.fromRGB(233, 238, 248), Text = link.title, TextTruncate = Enum.TextTruncate.AtEnd, Active = false }, "")
		tTitle.Parent = tile
		local tHost = Theme.label({ Size = UDim2.new(1, -70, 0, 16), Position = UDim2.fromOffset(60, 32), FontFace = Theme.font("sans", false, false), TextSize = 11, TextColor3 = Color3.fromRGB(122, 136, 162), Text = link.host, TextTruncate = Enum.TextTruncate.AtEnd, Active = false }, "")
		tHost.Parent = tile
		local tag = Theme.label({ Size = UDim2.new(1, -24, 0, 14), Position = UDim2.new(0, 12, 1, -22), FontFace = Theme.font("sans", true, false), TextSize = 10, TextColor3 = Color3.fromRGB(94, 108, 136), Text = link.url:sub(1, 4) == "tb://" and "LABORATÓRIO INTERNO" or "SITE REAL VIA GATEWAY", Active = false }, "")
		tag.Parent = tile
		tile.MouseEnter:Connect(function() tile.BackgroundColor3 = Color3.fromRGB(24, 35, 61); tileStroke.Color = Theme.C.accent end)
		tile.MouseLeave:Connect(function() tile.BackgroundColor3 = Color3.fromRGB(17, 25, 43); tileStroke.Color = Color3.fromRGB(36, 48, 76) end)
		tile.MouseButton1Click:Connect(function()
			if opts.onNavigate then opts.onNavigate(link.url) end
		end)
		tile.Parent = grid
	end

	-- Info cards -----------------------------------------------------------------
	local cardsRow = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 5, ClipsDescendants = false }, {})
	cardsRow.Parent = content
	local gap = 14
	local halfW = math.floor((contentW - gap) / 2)

	local status = opts.status
	local online = opts.gatewayOnline == true and status ~= nil and status.ok == true
	local oisd = online and type(status.oisd) == "table" and status.oisd or nil

	local leftCard = Theme.new("Frame", { Size = UDim2.new(0, halfW, 0, 0), Position = UDim2.fromOffset(0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Color3.fromRGB(15, 23, 42), BackgroundTransparency = 0.25, BorderSizePixel = 0, Corner = 14 }, {})
	leftCard.Parent = cardsRow
	Theme.stroke(leftCard, Color3.fromRGB(36, 48, 76), 1)
	Theme.padding(leftCard, 16)
	Theme.list(leftCard, { dir = Enum.FillDirection.Vertical, padding = 7 })

	local lHead = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 24), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 1 }, {})
	lHead.Parent = leftCard
	local lTitle = Theme.label({ Size = UDim2.new(1, -100, 1, 0), FontFace = Theme.font("sans", true, false), TextSize = 14, TextColor3 = Theme.C.white, Text = "Shield OISD" }, "")
	lTitle.Parent = lHead
	local statePill = Theme.pill(lHead, { size = UDim2.new(0, 86, 0, 22), position = UDim2.new(1, -86, 0.5, -11), textSize = 10, bg = online and Color3.fromRGB(6, 78, 59) or Color3.fromRGB(120, 53, 15), color = online and Color3.fromRGB(167, 243, 208) or Color3.fromRGB(253, 230, 138), text = online and "ATIVO" or "SEM GATEWAY" }, "")
	if online then
		local big = Theme.label({ Size = UDim2.new(1, 0, 0, 34), LayoutOrder = 2, FontFace = Theme.font("sans", true, false), TextSize = 27, TextColor3 = Color3.fromRGB(110, 231, 183), Text = shortNum(oisd and oisd.entries or 0) .. " domínios" }, "")
		big.Parent = leftCard
		local sub = Theme.label({ Size = UDim2.new(1, 0, 0, 18), LayoutOrder = 3, TextSize = 12, TextColor3 = Color3.fromRGB(148, 163, 184), Text = "lista wildcard · versão " .. tostring(oisd and oisd.version or "?") }, "")
		sub.Parent = leftCard
		local desc = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 4, TextWrapped = true, TextSize = 13, TextColor3 = Color3.fromRGB(203, 213, 225), TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "Páginas, imagens, CSS e iframes passam pela lista OISD antes de sair do gateway. Redirecionamentos são checados salto a salto e domínios privados são recusados." }, "")
		desc.Parent = leftCard
		if opts.gatewayLatency then
			local lat = Theme.label({ Size = UDim2.new(1, 0, 0, 16), LayoutOrder = 5, TextSize = 11, TextColor3 = Color3.fromRGB(94, 108, 136), Text = "Gateway online · " .. tostring(opts.gatewayLatency) .. " ms · sessão com " .. tostring(opts.blockedCount or 0) .. " bloqueio(s)" }, "")
			lat.Parent = leftCard
		end
	else
		local big = Theme.label({ Size = UDim2.new(1, 0, 0, 30), LayoutOrder = 2, FontFace = Theme.font("sans", true, false), TextSize = 22, TextColor3 = Color3.fromRGB(253, 186, 116), Text = "Gateway offline" }, "")
		big.Parent = leftCard
		local desc = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 3, TextWrapped = true, TextSize = 13, TextColor3 = Color3.fromRGB(203, 213, 225), TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "Inicie o gateway na pasta gateway/ com:  bun run start  (porta 48765). Sem ele o TinyBrowser não busca páginas, mas os laboratórios internos continuam funcionando se você abrir o gateway." }, "")
		desc.Parent = leftCard
	end

	local rightCard = Theme.new("Frame", { Size = UDim2.new(0, halfW, 0, 0), Position = UDim2.fromOffset(halfW + gap, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Color3.fromRGB(15, 23, 42), BackgroundTransparency = 0.25, BorderSizePixel = 0, Corner = 14 }, {})
	rightCard.Parent = cardsRow
	Theme.stroke(rightCard, Color3.fromRGB(36, 48, 76), 1)
	Theme.padding(rightCard, 16)
	Theme.list(rightCard, { dir = Enum.FillDirection.Vertical, padding = 7 })

	local rTitle = Theme.label({ Size = UDim2.new(1, 0, 0, 22), LayoutOrder = 1, FontFace = Theme.font("sans", true, false), TextSize = 14, TextColor3 = Theme.C.white, Text = "O que roda aqui" }, "")
	rTitle.LayoutOrder = 1; rTitle.Parent = rightCard
	for i, feat in ipairs(FEATURES) do
		local row = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 22), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = i + 1 }, {})
		row.Parent = rightCard
		local dot = Theme.new("Frame", { Size = UDim2.fromOffset(8, 8), Position = UDim2.fromOffset(0, 7), BackgroundColor3 = feat.color, BorderSizePixel = 0, Corner = 4 }, {})
		dot.Parent = row
		local name = Theme.label({ Size = UDim2.fromOffset(132, 22), Position = UDim2.fromOffset(18, 0), FontFace = Theme.font("sans", true, false), TextSize = 13, TextColor3 = Color3.fromRGB(233, 238, 248), Text = feat.name, TextTruncate = Enum.TextTruncate.AtEnd }, "")
		name.Parent = row
		local desc = Theme.label({ Size = UDim2.new(1, -150, 0, 22), Position = UDim2.fromOffset(150, 0), TextSize = 12, TextColor3 = Color3.fromRGB(148, 163, 184), Text = feat.desc, TextTruncate = Enum.TextTruncate.AtEnd }, "")
		desc.Parent = row
	end

	local footer = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 6, TextWrapped = true, TextSize = 12, TextColor3 = Color3.fromRGB(100, 116, 139), TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "Dica: use a barra de endereço ou a busca acima. Digite uma URL (https://…) ou termos de busca. O Shield OISD bloqueia domínios listados antes de chegar ao Roblox." }, "")
	footer.Parent = content

	return scroll
end

return StartPage
