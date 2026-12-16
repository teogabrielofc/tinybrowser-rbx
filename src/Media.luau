-- Media.luau: EditableImage loader, VideoFrame player, Sound player and embed cards.

local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local AssetService = game:GetService("AssetService")
local Net = require(script.Parent:WaitForChild("Net"))
local Theme = require(script.Parent:WaitForChild("Theme"))

local Media = {}
Media.players = {}

-- Base64 ----------------------------------------------------------------------
local B64 = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/"
local DECODE = table.create(256, 0)
for i = 1, #B64 do DECODE[string.byte(B64, i)] = i - 1 end

local function b64decode(str)
	local n = #str
	if n == 0 or n % 4 ~= 0 then return nil end
	local pad = 0
	if string.byte(str, n) == 61 then pad = pad + 1 end
	if string.byte(str, n - 1) == 61 then pad = pad + 1 end
	local outLen = (n / 4) * 3 - pad
	local buf = buffer.create(outLen)
	local o = 0
	local i = 1
	while i <= n do
		local a, b, c, d = string.byte(str, i, i + 3)
		local va = DECODE[a] or 0
		local vb = DECODE[b] or 0
		local vc = DECODE[c] or 0
		local vd = DECODE[d] or 0
		local v = va * 262144 + vb * 4096 + vc * 64 + vd
		if o < outLen then buffer.writeu8(buf, o, math.floor(v / 65536) % 256); o += 1 end
		if o < outLen then buffer.writeu8(buf, o, math.floor(v / 256) % 256); o += 1 end
		if o < outLen then buffer.writeu8(buf, o, v % 256); o += 1 end
		i += 4
	end
	return buf, outLen
end

-- Image loader with cache + tiny concurrency queue ---------------------------
local imgCache = {}   -- url -> { state = "loading"|"ok"|"fail", ei = EditableImage?, err = string?, waiters = {} }
local imgQueue = {}
local imgActive = 0
local MAX_IMG_ACTIVE = 2

local function pumpQueue()
	while imgActive < MAX_IMG_ACTIVE and #imgQueue > 0 do
		local job = table.remove(imgQueue, 1)
		imgActive += 1
		task.spawn(function()
			local url = job.url
			local entry = imgCache[url]
			local res = Net.image(url, job.width or 360)
			if res.ok and res.data and res.w and res.h then
				local buf, outLen = b64decode(res.data)
				local w, h = res.w, res.h
				if buf and outLen == w * h * 4 then
					local ok, ei = pcall(function()
						local img = AssetService:CreateEditableImage({ Size = Vector2.new(w, h) })
						if not img then error("memoria de EditableImage esgotada") end
						img:WritePixelsBuffer(Vector2.zero, Vector2.new(w, h), buf)
						return img
					end)
					if ok and ei then
						entry.state = "ok"; entry.ei = ei
					else
						entry.state = "fail"; entry.err = tostring(ei)
					end
				else
					entry.state = "fail"; entry.err = "pixels invalidos"
				end
			else
				entry.state = "fail"; entry.err = res.message or res.error or "falha"
				entry.code = res.code or res.error
			end
			for _, cb in ipairs(entry.waiters) do task.spawn(function() cb(entry) end) end
			entry.waiters = {}
			imgActive -= 1
			pumpQueue()
		end)
	end
end

function Media.loadImage(url, width, callback)
	if not url or url == "" then task.spawn(function() callback({ state = "fail", err = "sem url" }) end); return end
	local entry = imgCache[url]
	if entry then
		if entry.state == "loading" then table.insert(entry.waiters, callback)
		else task.spawn(function() callback(entry) end) end
		return
	end
	entry = { state = "loading", waiters = { callback } }
	imgCache[url] = entry
	table.insert(imgQueue, { url = url, width = width or 360 })
	pumpQueue()
end

-- Utilities ------------------------------------------------------------------
local function formatTime(sec)
	sec = math.max(0, math.floor(tonumber(sec) or 0))
	return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

local function isRobloxAsset(src)
	return type(src) == "string" and (src:match("^rbxassetid://%d+") ~= nil or src:match("^rbxasset://") ~= nil)
end

local function shortUrl(u)
	if type(u) ~= "string" then return "" end
	return (u:gsub("^https?://", ""):gsub("^www%.", ""))
end

function Media.registerPlayer(tabId, pauseFn)
	local p = { tabId = tabId, pause = pauseFn }
	table.insert(Media.players, p)
	return p
end

function Media.pauseAll()
	for _, p in ipairs(Media.players) do
		pcall(p.pause)
	end
end

local function addCleanup(opts, fn)
	if opts and opts.cleanup then table.insert(opts.cleanup, fn) end
end

local function isAlive(frame)
	return frame and frame.Parent ~= nil
end

-- Video ----------------------------------------------------------------------
function Media.createVideo(node, opts)
	opts = opts or {}
	local avail = math.max(220, math.floor(opts.width or 620))
	local cardW = math.min(avail, 660)
	local cardH = math.max(150, math.min(420, math.floor(cardW * 9 / 16)))
	local src = node.src or ""
	local supported = isRobloxAsset(src)

	local card = Theme.new("Frame", {
		Size = UDim2.new(0, cardW, 0, cardH), BackgroundColor3 = Color3.fromRGB(7, 10, 18), BorderSizePixel = 0, Corner = 14,
		ClipsDescendants = true,
	}, {})
	Theme.stroke(card, Color3.fromRGB(40, 52, 82), 1)

	if not supported then
		-- External MP4/WebM: Roblox cannot stream arbitrary video URLs, show a card.
		local title = Theme.label({ Size = UDim2.new(1, -32, 0, 26), Position = UDim2.fromOffset(16, 14), FontFace = Theme.font("sans", true), TextSize = 16, Text = node.title or "Vídeo externo" }, "")
		title.Parent = card
		local msg = Theme.label({ Size = UDim2.new(1, -32, 0, 40), Position = UDim2.fromOffset(16, 42), TextWrapped = true, TextSize = 13, TextColor3 = Theme.C.muted, Text = "Este player do Roblox só toca assets de vídeo (rbxassetid://). Fonte externa: " .. shortUrl(src) }, "")
		msg.Parent = card
		return card
	end

	local vf = Instance.new("VideoFrame")
	vf.Size = UDim2.new(1, 0, 1, 0)
	vf.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	vf.BorderSizePixel = 0
	vf.Video = src
	vf.Looped = node.loop and true or false
	vf.Volume = 0.8
	vf.Parent = card

	-- loading overlay
	local loading = Theme.label({ Size = UDim2.new(1, -24, 0, 20), Position = UDim2.new(0, 12, 0.5, -10), TextSize = 13, TextColor3 = Color3.fromRGB(203, 213, 225), TextXAlignment = Enum.TextXAlignment.Center, Text = "CARREGANDO VÍDEO…" }, "")
	loading.ZIndex = 5
	loading.Parent = card

	local started = false
	local isPlaying = false

	local areaBtn = Theme.new("TextButton", {
		Size = UDim2.new(1, 0, 1, -36), BackgroundTransparency = 1, BorderSizePixel = 0, Text = "", AutoButtonColor = false, ZIndex = 2,
	}, {})
	areaBtn.Parent = card

	local playBadge = Theme.new("TextButton", {
		Size = UDim2.fromOffset(66, 66), Position = UDim2.new(0.5, -33, 0.5, -44), BackgroundColor3 = Color3.fromRGB(15, 23, 42), BackgroundTransparency = 0.15,
		Corner = 33, Text = "▶", FontFace = Theme.font("sans", true), TextSize = 28, TextColor3 = Theme.C.white, AutoButtonColor = true, ZIndex = 4, BorderSizePixel = 0,
	}, {})
	Theme.stroke(playBadge, Color3.fromRGB(255, 255, 255), 1.5, 0.55)
	playBadge.Parent = card

	-- control bar
	local bar = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 36), Position = UDim2.new(0, 0, 1, -36), BackgroundColor3 = Color3.fromRGB(8, 12, 24), BackgroundTransparency = 0.18, BorderSizePixel = 0, ZIndex = 6 }, {})
	bar.Parent = card
	local playBtn = Theme.new("TextButton", { Size = UDim2.fromOffset(36, 36), BackgroundTransparency = 1, Text = "▶", FontFace = Theme.font("sans", true), TextSize = 15, TextColor3 = Theme.C.white, AutoButtonColor = true, ZIndex = 7, BorderSizePixel = 0 }, {})
	playBtn.Parent = bar
	local timeLbl = Theme.label({ Size = UDim2.fromOffset(96, 36), Position = UDim2.fromOffset(40, 0), TextSize = 12, TextColor3 = Color3.fromRGB(226, 232, 240), Text = "0:00 / 0:00", ZIndex = 7 }, "")
	timeLbl.Parent = bar
	local track = Theme.new("Frame", { Size = UDim2.new(1, -150, 0, 5), Position = UDim2.new(0, 142, 0.5, -2), BackgroundColor3 = Color3.fromRGB(51, 65, 85), BorderSizePixel = 0, Corner = 3, ZIndex = 7 }, {})
	track.Parent = bar
	local fill = Theme.new("Frame", { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = Theme.C.accent2, BorderSizePixel = 0, Corner = 3, ZIndex = 8 }, {})
	fill.Parent = track
	local volBtn = Theme.new("TextButton", { Size = UDim2.fromOffset(34, 36), Position = UDim2.new(1, -36, 0, 0), BackgroundTransparency = 1, Text = "100%", FontFace = Theme.font("sans", true), TextSize = 10, TextColor3 = Color3.fromRGB(226, 232, 240), AutoButtonColor = true, ZIndex = 7, BorderSizePixel = 0 }, {})
	volBtn.Parent = bar

	local function updateBadge()
		if not started or not isPlaying then
			playBadge.Visible = true
			playBadge.Text = "▶"
		else
			playBadge.Visible = false
		end
		playBtn.Text = (isPlaying and "II") or "▶"
	end

	local function togglePlay()
		if not vf.IsLoaded then return end
		if isPlaying then
			vf:Pause(); isPlaying = false
		else
			started = true
			vf:Play(); isPlaying = true
		end
		updateBadge()
	end

	areaBtn.MouseButton1Click:Connect(togglePlay)
	playBadge.MouseButton1Click:Connect(togglePlay)
	playBtn.MouseButton1Click:Connect(togglePlay)
	playBadge.Text = "…"
	playBtn.Text = "▶"
	playBadge.Visible = true

	local muted = false
	volBtn.MouseButton1Click:Connect(function()
		muted = not muted
		vf.Volume = muted and 0 or 0.8
		volBtn.Text = muted and "MUTE" or "100%"
	end)

	local endedConn = vf.Ended:Connect(function()
		isPlaying = false; started = false
		vf.TimePosition = 0
		updateBadge()
		fill.Size = UDim2.new(0, 0, 1, 0)
	end)
	addCleanup(opts, function() if endedConn then endedConn:Disconnect() end end)

	local playRef = Media.registerPlayer(opts.tabId, function()
		if isPlaying then vf:Pause(); isPlaying = false; updateBadge() end
	end)

	task.spawn(function()
		local t0 = os.clock()
		while not vf.IsLoaded and os.clock() - t0 < 15 do
			if not isAlive(card) then return end
			task.wait(0.15)
		end
		if not isAlive(card) then return end
		if vf.IsLoaded then
			loading.Visible = false
			playBadge.Text = "▶"
			local tl = vf.TimeLength or 0
			timeLbl.Text = "0:00 / " .. formatTime(tl)
		else
			loading.Text = "VÍDEO INDISPONÍVEL (asset privado ou removido)"
			playBadge.Visible = false
		end
	end)

	local hb = RunService.Heartbeat:Connect(function()
		if not isAlive(card) then
			hb:Disconnect()
			return
		end
		if vf.IsLoaded then
			local tl = math.max(vf.TimeLength or 0, 0.01)
			local tp = math.clamp(vf.TimePosition or 0, 0, tl)
			fill.Size = UDim2.new(tp / tl, 0, 1, 0)
			timeLbl.Text = formatTime(tp) .. " / " .. formatTime(tl)
			if started and not vf.Playing and isPlaying and tp < tl - 0.05 and tp > 0.05 then
				isPlaying = false; updateBadge()
			end
		end
	end)
	addCleanup(opts, function() hb:Disconnect() end)
	-- Note: players list grows; prune dead entries lazily.
	if #Media.players > 60 then
		for i = #Media.players, 1, -1 do
			local p = Media.players[i]
			if not p.alive then table.remove(Media.players, i) end
		end
	end
	return card
end

-- Audio ----------------------------------------------------------------------
local BAR_COUNT = 5

function Media.createAudio(node, opts)
	opts = opts or {}
	local avail = math.max(240, math.floor(opts.width or 560))
	local cardW = math.min(avail, 620)
	local cardH = 66
	local src = node.src or ""
	local supported = isRobloxAsset(src)
	local title = node.title or "Áudio"
	local accent = ({ Theme.C.accent2, Theme.C.violet, Theme.C.green, Theme.C.amber, Theme.C.pink })[(opts.index or 1) % 6 + 1] or Theme.C.accent2

	local card = Theme.new("Frame", {
		Size = UDim2.new(0, cardW, 0, cardH), BackgroundColor3 = Color3.fromRGB(15, 23, 42), BorderSizePixel = 0, Corner = 14,
	}, {})
	Theme.stroke(card, Color3.fromRGB(47, 61, 94), 1)

	local playBtn = Theme.new("TextButton", {
		Size = UDim2.fromOffset(42, 42), Position = UDim2.fromOffset(12, 12), BackgroundColor3 = accent, Corner = 21, BorderSizePixel = 0,
		Text = "▶", FontFace = Theme.font("sans", true), TextSize = 17, TextColor3 = Color3.fromRGB(8, 12, 24), AutoButtonColor = true,
	}, {})
	playBtn.Parent = card

	local titleLbl = Theme.label({ Size = UDim2.new(1, -180, 0, 20), Position = UDim2.fromOffset(66, 10), TextSize = 15, FontFace = Theme.font("sans", true), Text = title, TextTruncate = Enum.TextTruncate.AtEnd }, "")
	titleLbl.Parent = card
	local subLbl = Theme.label({ Size = UDim2.new(1, -180, 0, 16), Position = UDim2.fromOffset(66, 30), TextSize = 11, TextColor3 = Theme.C.muted, Text = supported and ("Som Roblox · " .. shortUrl(src)) or "Fonte externa não suportada", TextTruncate = Enum.TextTruncate.AtEnd }, "")
	subLbl.Parent = card

	-- equalizer bars
	local bars = {}
	local barsFrame = Theme.new("Frame", { Size = UDim2.fromOffset(46, 26), Position = UDim2.new(1, -152, 0, 14), BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
	barsFrame.Parent = card
	for i = 1, BAR_COUNT do
		local b = Theme.new("Frame", { Size = UDim2.new(0, 5, 0, 4), Position = UDim2.fromOffset((i - 1) * 9, 22), AnchorPoint = Vector2.new(0, 1), BackgroundColor3 = accent, BorderSizePixel = 0, Corner = 3 }, {})
		b.Parent = barsFrame
		bars[i] = b
	end

	local timeLbl = Theme.label({ Size = UDim2.fromOffset(86, 26), Position = UDim2.new(1, -100, 0, 20), TextSize = 12, TextColor3 = Color3.fromRGB(203, 213, 225), TextXAlignment = Enum.TextXAlignment.Right, Text = "0:00" }, "")
	timeLbl.Parent = card

	local track = Theme.new("Frame", { Size = UDim2.new(1, -22, 0, 4), Position = UDim2.new(0, 11, 1, -5), BackgroundColor3 = Color3.fromRGB(38, 51, 82), BorderSizePixel = 0, Corner = 2 }, {})
	track.Parent = card
	local fill = Theme.new("Frame", { Size = UDim2.new(0, 0, 1, 0), BackgroundColor3 = accent, BorderSizePixel = 0, Corner = 2 }, {})
	fill.Parent = track

	if not supported then
		playBtn.Text = "×"
		playBtn.BackgroundColor3 = Color3.fromRGB(51, 65, 85)
		subLbl.Text = "Áudio externo (" .. shortUrl(src) .. ") — só rbxassetid:// toca no Roblox"
		return card
	end

	local sound = Instance.new("Sound")
	sound.SoundId = src
	sound.Volume = 0.65
	sound.Looped = node.loop and true or false
	sound.Parent = card

	local playing = false
	local selfEntry
	local function setPlaying(v)
		playing = v
		playBtn.Text = v and "II" or "▶"
	end

	local function toggle()
		if playing then
			sound:Pause(); setPlaying(false)
		else
			for _, p in ipairs(Media.players) do
				if p ~= selfEntry then pcall(p.pause) end
			end
			sound:Play(); setPlaying(true)
		end
	end
	playBtn.MouseButton1Click:Connect(toggle)

	local endedConn = sound.Ended:Connect(function() setPlaying(false); fill.Size = UDim2.new(0, 0, 1, 0); timeLbl.Text = "0:00" end)
	addCleanup(opts, function() endedConn:Disconnect(); sound:Stop() end)

	selfEntry = Media.registerPlayer(opts.tabId, function()
		if playing then sound:Pause(); setPlaying(false) end
	end)
	selfEntry.alive = true

	local hb = RunService.Heartbeat:Connect(function()
		if not isAlive(card) then
			hb:Disconnect()
			pcall(function() sound:Stop() end)
			selfEntry.alive = false
			return
		end
		local tl = sound.TimeLength or 0
		local tp = sound.TimePosition or 0
		if tl > 0 then
			fill.Size = UDim2.new(math.clamp(tp / tl, 0, 1), 0, 1, 0)
			timeLbl.Text = formatTime(tp) .. " / " .. formatTime(tl)
		else
			timeLbl.Text = playing and "tocando" or "0:00"
		end
		local t = os.clock()
		for i, b in ipairs(bars) do
			local h = 4
			if playing then
				h = 6 + math.abs(math.sin(t * (5 + i * 0.9) + i)) * 18
			end
			b.Size = UDim2.new(0, 5, 0, h)
		end
	end)
	addCleanup(opts, function() hb:Disconnect() end)

	task.spawn(function()
		task.wait(1.5)
		if isAlive(card) and not sound.IsLoaded then
			subLbl.Text = "Som indisponível (asset privado ou removido)"
			playBtn.Text = "×"
			playBtn.BackgroundColor3 = Color3.fromRGB(51, 65, 85)
		end
	end)
	return card
end

-- Embeds ---------------------------------------------------------------------
function Media.createEmbed(node, opts)
	opts = opts or {}
	local avail = math.max(240, math.floor(opts.width or 600))
	local cardW = math.min(avail, 640)
	local provider = (node.provider or "iframe"):lower()
	local hasThumb = type(node.thumb) == "string" and node.thumb ~= ""
	local thumbH = hasThumb and math.floor(cardW * 9 / 16) or 0
	local cardH = thumbH + 86
	local card = Theme.new("Frame", { Size = UDim2.new(0, cardW, 0, cardH), BackgroundColor3 = Color3.fromRGB(15, 23, 42), BorderSizePixel = 0, Corner = 14, ClipsDescendants = true }, {})
	Theme.stroke(card, Color3.fromRGB(47, 61, 94), 1)

	if hasThumb then
		local img = Theme.new("ImageLabel", { Size = UDim2.new(1, 0, 0, thumbH), BackgroundColor3 = Color3.fromRGB(17, 24, 39), BorderSizePixel = 0, ImageTransparency = 1, BackgroundTransparency = 0 }, {})
		img.Parent = card
		Media.loadImage(node.thumb, 480, function(entry)
			if not isAlive(card) then return end
			if entry.state == "ok" and entry.ei then
				img.ImageContent = Content.fromObject(entry.ei)
				img.ImageTransparency = 0
				img.ScaleType = Enum.ScaleType.Crop
			end
		end)
		local badge = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 56), Position = UDim2.new(0, 0, 0, thumbH - 56), BackgroundColor3 = Color3.fromRGB(8, 12, 24), BackgroundTransparency = 0.35, BorderSizePixel = 0 }, {})
		badge.Parent = card
		local play = Theme.new("TextButton", { Size = UDim2.fromOffset(52, 52), Position = UDim2.new(0.5, -26, 0, thumbH - 72), BackgroundColor3 = Color3.fromRGB(15, 23, 42), BackgroundTransparency = 0.1, Corner = 26, Text = "▶", FontFace = Theme.font("sans", true), TextSize = 22, TextColor3 = Theme.C.white, AutoButtonColor = true, BorderSizePixel = 0 }, {})
		play.Parent = card
		play.MouseButton1Click:Connect(function()
			if opts.onNavigate and node.href then opts.onNavigate(node.href) end
		end)
	end

	local pLabel = ({ youtube = "YOUTUBE", vimeo = "VIMEO", iframe = "IFRAME" })[provider] or "EMBED"
	local pill = Theme.pill(card, { size = UDim2.fromOffset(70, 20), textSize = 10, bg = Color3.fromRGB(49, 46, 129), color = Color3.fromRGB(199, 210, 254), position = UDim2.fromOffset(14, thumbH + 12) }, pLabel)
	pill.ZIndex = 3
	local titleLbl = Theme.label({ Size = UDim2.new(1, -110, 0, 22), Position = UDim2.fromOffset(92, thumbH + 11), TextSize = 15, FontFace = Theme.font("sans", true), Text = node.title or node.href or "Conteúdo incorporado", TextTruncate = Enum.TextTruncate.AtEnd }, "")
	titleLbl.Parent = card
	local urlLbl = Theme.label({ Size = UDim2.new(1, -28, 0, 18), Position = UDim2.fromOffset(14, thumbH + 40), TextSize = 12, TextColor3 = Theme.C.muted, Text = shortUrl(node.href or node.src or ""), TextTruncate = Enum.TextTruncate.AtEnd }, "")
	urlLbl.Parent = card
	local note = Theme.label({ Size = UDim2.new(1, -28, 0, 18), Position = UDim2.fromOffset(14, thumbH + 59), TextSize = 11, TextColor3 = Color3.fromRGB(125, 211, 252), Text = "Toque para abrir no TinyBrowser", TextTruncate = Enum.TextTruncate.AtEnd }, "")
	note.Parent = card

	local openBtn = Theme.new("TextButton", { Size = UDim2.new(1, 0, 0, cardH), BackgroundTransparency = 1, Text = "", AutoButtonColor = false }, {})
	openBtn.Parent = card
	openBtn.MouseButton1Click:Connect(function()
		if opts.onNavigate and node.href then opts.onNavigate(node.href) end
	end)
	return card
end

-- Image block ----------------------------------------------------------------
local function imageDisplaySize(avail, node, w, h)
	local maxW = avail
	if node.mw and node.mw > 0 then maxW = math.min(avail, node.mw) end
	local dispW
	if node.w and node.h and node.w <= 120 and node.h <= 120 then
		dispW = node.w
	else
		dispW = math.min(maxW, node.w or maxW)
	end
	local dispH = dispW * (h / math.max(w, 1))
	if dispH > 460 then
		local s = 460 / dispH
		dispH = 460
		dispW = dispW * s
	end
	return math.max(1, math.floor(dispW)), math.max(1, math.floor(dispH))
end

function Media.createImage(node, opts)
	opts = opts or {}
	local avail = math.max(160, math.floor(opts.width or 620))
	local pageBg = opts.pageBg or Color3.fromRGB(255, 255, 255)

	local wrapper = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 70), BackgroundTransparency = 1, BorderSizePixel = 0, AutomaticSize = Enum.AutomaticSize.Y }, {})
	if node.blocked then
		local ph = Theme.new("Frame", { Size = UDim2.new(0, math.min(avail, 460), 0, 56), BackgroundColor3 = Color3.fromRGB(127, 29, 29), BackgroundTransparency = 0.82, Corner = 10, BorderSizePixel = 0 }, {})
		Theme.stroke(ph, Color3.fromRGB(248, 113, 113), 1, 0.45)
		ph.Parent = wrapper
		local lbl = Theme.label({ Size = UDim2.new(1, -24, 1, 0), Position = UDim2.fromOffset(12, 0), TextSize = 13, TextColor3 = Color3.fromRGB(254, 202, 202), TextTruncate = Enum.TextTruncate.AtEnd, Text = "Imagem bloqueada pelo Shield OISD · " .. shortUrl(node.src or node.alt or "dominio") }, "")
		lbl.Parent = ph
		return wrapper
	end
	local src = node.src or ""
	if src == "" then return wrapper end

	local ph = Theme.new("Frame", { Size = UDim2.new(0, math.min(avail, 460), 0, 72), BackgroundColor3 = Color3.fromRGB(226, 232, 240), BackgroundTransparency = 0.55, Corner = 10, BorderSizePixel = 0 }, {})
	ph.Parent = wrapper
	local phText = "Carregando imagem… " .. ((node.alt and node.alt ~= "") and node.alt or shortUrl(src))
	local phLabel = Theme.label({ Size = UDim2.new(1, -24, 1, 0), Position = UDim2.fromOffset(12, 0), TextSize = 13, TextColor3 = Color3.fromRGB(100, 116, 139), TextTruncate = Enum.TextTruncate.AtEnd, Text = phText }, "")
	phLabel.Parent = ph

	local loadW = math.clamp(tonumber(node.w) or 360, 360, 720)
	Media.loadImage(src, loadW, function(entry)
		if not isAlive(wrapper) then return end
		if entry.state == "ok" and entry.ei then
			local ei = entry.ei
			local w, h = ei.Size.X, ei.Size.Y
			local dispW, dispH = imageDisplaySize(avail, node, w, h)
			local holder = Theme.new("Frame", { Size = UDim2.new(0, dispW, 0, dispH), BackgroundColor3 = pageBg, BackgroundTransparency = 1, BorderSizePixel = 0, ClipsDescendants = true, Corner = (dispW > 120) and 10 or 0 }, {})
			holder.Parent = wrapper
			local img = Theme.new("ImageLabel", { Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1, BorderSizePixel = 0, ImageContent = Content.fromObject(ei), ScaleType = Enum.ScaleType.Fit }, {})
			img.Parent = holder
			if dispW > 120 then Theme.stroke(holder, Color3.fromRGB(148, 163, 184), 1, 0.75) end
			if node.href and opts.onNavigate then
				local btn = Theme.new("TextButton", { Size = UDim2.new(1, 0, 1, 0), BackgroundTransparency = 1, Text = "", AutoButtonColor = false }, {})
				btn.Parent = holder
				btn.MouseButton1Click:Connect(function() opts.onNavigate(node.href) end)
			end
			ph:Destroy()
			phLabel = nil
		else
			local blocked = entry.code == "OISD_BLOCKED"
			ph.BackgroundColor3 = blocked and Color3.fromRGB(127, 29, 29) or Color3.fromRGB(148, 163, 184)
			phLabel.TextColor3 = blocked and Color3.fromRGB(254, 202, 202) or Color3.fromRGB(71, 85, 105)
			phLabel.Text = (blocked and "Imagem bloqueada pelo Shield OISD — " or "Imagem indisponível — ") .. ((node.alt and node.alt ~= "") and node.alt or shortUrl(src))
		end
	end)
	-- Store absolute placeholder label reference for later updates (phLabel updated by closure variable above:
	-- note: closure captures local phLabel variable, so updates reach the right instance).
	return wrapper
end

function Media.editableFromBase64(data, w, h)
	local buf, outLen = b64decode(data or "")
	if not buf or outLen ~= w * h * 4 then return nil, "pixels invalidos" end
	local ok, ei = pcall(function()
		local img = AssetService:CreateEditableImage({ Size = Vector2.new(w, h) })
		if not img then error("memoria de EditableImage esgotada") end
		img:WritePixelsBuffer(Vector2.zero, Vector2.new(w, h), buf)
		return img
	end)
	if ok and ei then return ei end
	return nil, tostring(ei)
end

return Media
