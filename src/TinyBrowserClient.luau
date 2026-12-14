-- TinyBrowserClient.luau: full-screen Roblox browser app (shell, tabs, history, navigation).

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local StarterGui = game:GetService("StarterGui")
local TextService = game:GetService("TextService")
local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")

local Theme = require(script.Parent:WaitForChild("Theme"))
local Net = require(script.Parent:WaitForChild("Net"))
local Media = require(script.Parent:WaitForChild("Media"))
local Renderer = require(script.Parent:WaitForChild("Renderer"))
local TinyJS = require(script.Parent:WaitForChild("TinyJS"))
local StartPage = require(script.Parent:WaitForChild("StartPage"))

pcall(function() StarterGui:SetCoreGuiEnabled(Enum.CoreGuiType.All, false) end)
pcall(function() StarterGui:SetCore("TopbarEnabled", false) end)

local C = Theme.C
local ui = {}
local state = {
	tabs = {}, order = {}, active = nil, nextId = 1,
	blockedCount = 0, gatewayOnline = nil, status = nil, gatewayLatency = nil,
	consoleOpen = false, toastToken = 0, layoutDebounce = 0,
}

local BOOKMARKS = {
	{ label = "Início", target = "tb://home" },
	{ label = "Wikipedia", target = "https://pt.wikipedia.org/" },
	{ label = "HN", target = "https://news.ycombinator.com/" },
	{ label = "Example", target = "https://example.com/" },
	{ label = "CSS", target = "tb://demo/css" },
	{ label = "JS", target = "tb://demo/js" },
	{ label = "Mídia", target = "tb://demo/media" },
	{ label = "Forms", target = "tb://demo/forms" },
}

local function urlencode(s)
	return (tostring(s):gsub("[^%w%-_%.~]", function(c) return string.format("%%%02X", string.byte(c)) end))
end

local function urldecode(s)
	return (tostring(s):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end):gsub("+", " "))
end

local function hostOfDisplay(u)
	if type(u) ~= "string" then return "" end
	local h = u:match("^%a+://([^/]+)") or u
	return (h:gsub("^www%.", ""))
end

local function hashColor(str)
	str = tostring(str or "")
	local sum = 0
	for i = 1, #str do sum = (sum * 31 + string.byte(str, i)) % 1000003 end
	local palette = { C.accent, C.violet, C.pink, C.green, C.amber, C.accent2, Color3.fromRGB(251, 146, 60) }
	return palette[(sum % #palette) + 1]
end

local function font(size, bold, kind)
	return Theme.font(kind or "sans", bold or false, false)
end

-- Forward declarations shared between early UI closures and later definitions.
local navigateFromInput, goBack, goForward, reloadTab, submitAddress, changeZoom, refreshAddress, refreshNavButtons, showHome, toggleVisual

-- Shell ----------------------------------------------------------------------
local function hoverButton(btn, normalTransparency, hoverTransparency, hoverColor)
	btn.MouseEnter:Connect(function()
		if btn.BackgroundTransparency == normalTransparency then
			btn.BackgroundColor3 = hoverColor or C.surface
			btn.BackgroundTransparency = hoverTransparency or 0
		end
	end)
	btn.MouseLeave:Connect(function()
		btn.BackgroundTransparency = normalTransparency
	end)
end

local function buildShell()
	local screen = Theme.new("ScreenGui", { Name = "TinyBrowserApp", IgnoreGuiInset = true, ResetOnSpawn = false, DisplayOrder = 100, ZIndexBehavior = Enum.ZIndexBehavior.Sibling }, {})
	pcall(function() screen.ScreenInsets = Enum.ScreenInsets.None end)
	screen.Parent = playerGui
	ui.screen = screen

	local backdrop = Theme.new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = C.bg0, BorderSizePixel = 0 }, {})
	backdrop.Parent = screen
	Theme.gradient(backdrop, Color3.fromRGB(9, 12, 24), Color3.fromRGB(4, 6, 12), 90)
	ui.backdrop = backdrop

	local orbA = Theme.new("Frame", { Size = UDim2.fromOffset(420, 420), Position = UDim2.new(0, -140, 0, -160), BackgroundColor3 = Color3.fromRGB(79, 70, 229), BackgroundTransparency = 0.9, Corner = 210, BorderSizePixel = 0, Active = false }, {})
	orbA.Parent = backdrop
	local orbB = Theme.new("Frame", { Size = UDim2.fromOffset(380, 380), Position = UDim2.new(1, -220, 1, -240), BackgroundColor3 = Color3.fromRGB(14, 165, 233), BackgroundTransparency = 0.92, Corner = 190, BorderSizePixel = 0, Active = false }, {})
	orbB.Parent = backdrop
	local orbC = Theme.new("Frame", { Size = UDim2.fromOffset(260, 260), Position = UDim2.new(0.7, 0, 0, -110), BackgroundColor3 = Color3.fromRGB(236, 72, 153), BackgroundTransparency = 0.94, Corner = 130, BorderSizePixel = 0, Active = false }, {})
	orbC.Parent = backdrop

	local shadow = Theme.new("Frame", { Size = UDim2.new(1, -24, 1, -20), Position = UDim2.fromOffset(16, 18), BackgroundColor3 = Color3.fromRGB(0, 0, 0), BackgroundTransparency = 0.45, BorderSizePixel = 0, Corner = 20, Active = false }, {})
	shadow.Parent = screen

	local win = Theme.new("Frame", { Size = UDim2.new(1, -24, 1, -22), Position = UDim2.fromOffset(12, 10), BackgroundColor3 = C.win, BorderSizePixel = 0, Corner = 18, ClipsDescendants = true }, {})
	win.Parent = screen
	Theme.stroke(win, Color3.fromRGB(44, 56, 88), 1.2)
	ui.win = win

	local CHROME_H = 112
	local STATUS_H = 26
	local chrome = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, CHROME_H), BackgroundColor3 = C.chrome, BorderSizePixel = 0 }, {})
	chrome.Parent = win
	Theme.gradient(chrome, Color3.fromRGB(19, 26, 44), Color3.fromRGB(14, 19, 33), 90)
	ui.chrome = chrome
	ui.CHROME_H = CHROME_H
	ui.STATUS_H = STATUS_H

	local tabsRow = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 38), BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
	tabsRow.Parent = chrome

	local brand = Theme.new("Frame", { Size = UDim2.fromOffset(128, 38), Position = UDim2.fromOffset(104, 0), BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
	brand.Parent = tabsRow
	local logo = Theme.new("Frame", { Size = UDim2.fromOffset(22, 22), Position = UDim2.fromOffset(12, 8), BackgroundColor3 = C.accent, BorderSizePixel = 0, Corner = 7 }, {})
	logo.Parent = brand
	Theme.gradient(logo, C.accent, C.accent2, 45)
	local logoText = Theme.label({ Size = UDim2.fromScale(1, 1), FontFace = font(13, true), TextSize = 13, TextColor3 = C.white, TextXAlignment = Enum.TextXAlignment.Center, Text = "T" }, "")
	logoText.Parent = logo
	local brandName = Theme.label({ Size = UDim2.fromOffset(84, 38), Position = UDim2.fromOffset(40, 0), FontFace = font(13, true), TextSize = 13, TextColor3 = C.text, Text = "TinyBrowser" }, "")
	brandName.Parent = brand

	local newTabBtn = Theme.new("TextButton", { Size = UDim2.fromOffset(26, 26), Position = UDim2.fromOffset(236, 6), BackgroundColor3 = C.surface, BackgroundTransparency = 0, BorderSizePixel = 0, Corner = 9, Text = "+", FontFace = font(18, true), TextSize = 18, TextColor3 = C.textDim, AutoButtonColor = false }, {})
	newTabBtn.Parent = tabsRow
	hoverButton(newTabBtn, 0, 0, C.surface2)
	ui.newTabBtn = newTabBtn

	local tabsClip = Theme.new("Frame", { Size = UDim2.new(1, -414, 0, 38), Position = UDim2.fromOffset(270, 0), BackgroundTransparency = 1, BorderSizePixel = 0, ClipsDescendants = true }, {})
	tabsClip.Parent = tabsRow
	Theme.list(tabsClip, { dir = Enum.FillDirection.Horizontal, padding = 4, valign = Enum.VerticalAlignment.Bottom })
	ui.tabsClip = tabsClip

	local shieldPill = Theme.new("Frame", { Size = UDim2.fromOffset(134, 24), Position = UDim2.new(1, -146, 0, 7), BackgroundColor3 = Color3.fromRGB(8, 47, 40), BackgroundTransparency = 0.15, BorderSizePixel = 0, Corner = 12 }, {})
	shieldPill.Parent = tabsRow
	local shieldStroke = Theme.stroke(shieldPill, C.green, 1, 0.45)
	local shieldDot = Theme.new("Frame", { Size = UDim2.fromOffset(7, 7), Position = UDim2.fromOffset(11, 8), BackgroundColor3 = C.green, BorderSizePixel = 0, Corner = 4 }, {})
	shieldDot.Parent = shieldPill
	local shieldLabel = Theme.label({ Size = UDim2.new(1, -26, 1, 0), Position = UDim2.fromOffset(23, 0), FontFace = font(11, true), TextSize = 11, TextColor3 = Color3.fromRGB(167, 243, 208), Text = "SHIELD OISD" }, "")
	shieldLabel.Parent = shieldPill
	ui.shieldPill = shieldPill; ui.shieldStroke = shieldStroke; ui.shieldDot = shieldDot; ui.shieldLabel = shieldLabel

	local toolbar = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 44), Position = UDim2.fromOffset(0, 38), BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
	toolbar.Parent = chrome

	local function navBtn(glyph, x, cb)
		local b = Theme.new("TextButton", { Size = UDim2.fromOffset(32, 32), Position = UDim2.fromOffset(x, 6), BackgroundColor3 = C.surface, BackgroundTransparency = 1, BorderSizePixel = 0, Corner = 10, Text = glyph, FontFace = font(17, true), TextSize = 17, TextColor3 = C.text, AutoButtonColor = false }, {})
		b.Parent = toolbar
		hoverButton(b, 1, 0, C.surface)
		b.MouseButton1Click:Connect(cb)
		return b
	end
	ui.backBtn = navBtn("←", 10, function() if state.active then goBack(state.active) end end)
	ui.fwdBtn = navBtn("→", 46, function() if state.active then goForward(state.active) end end)
	local function textBtn(label, x, w, cb)
		local b = Theme.new("TextButton", { Size = UDim2.fromOffset(w, 32), Position = UDim2.fromOffset(x, 6), BackgroundColor3 = C.surface, BackgroundTransparency = 1, BorderSizePixel = 0, Corner = 10, Text = label, FontFace = font(12, true), TextSize = 12, TextColor3 = C.textDim, AutoButtonColor = false }, {})
		b.Parent = toolbar
		hoverButton(b, 1, 0, C.surface)
		b.MouseEnter:Connect(function() b.TextColor3 = C.text end)
		b.MouseLeave:Connect(function() b.TextColor3 = C.textDim end)
		b.MouseButton1Click:Connect(cb)
		return b
	end
	ui.reloadBtn = textBtn("Atualizar", 84, 74, function() if state.active then reloadTab(state.active) end end)
	ui.homeBtn = textBtn("Início", 162, 52, function() if state.active then navigateFromInput(state.active, "tb://home") end end)

	local addrWrap = Theme.new("Frame", { Size = UDim2.new(1, -384, 0, 34), Position = UDim2.fromOffset(222, 5), BackgroundColor3 = Color3.fromRGB(9, 14, 26), BorderSizePixel = 0, Corner = 17 }, {})
	addrWrap.Parent = toolbar
	local addrStroke = Theme.stroke(addrWrap, Color3.fromRGB(44, 58, 92), 1)
	ui.addrStroke = addrStroke

	local lockDot = Theme.new("Frame", { Size = UDim2.fromOffset(6, 6), Position = UDim2.fromOffset(13, 14), BackgroundColor3 = C.green, BorderSizePixel = 0, Corner = 3 }, {})
	lockDot.Parent = addrWrap
	local lockLabel = Theme.label({ Size = UDim2.fromOffset(46, 34), Position = UDim2.fromOffset(24, 0), FontFace = font(10, true), TextSize = 10, TextColor3 = C.green, Text = "HTTPS" }, "")
	lockLabel.Parent = addrWrap
	ui.lockDot = lockDot; ui.lockLabel = lockLabel

	local addressBox = Theme.new("TextBox", {
		Size = UDim2.new(1, -74 - 38, 1, 0), Position = UDim2.fromOffset(74, 0), BackgroundTransparency = 1, BorderSizePixel = 0,
		PlaceholderText = "Digite uma URL ou pesquise…", PlaceholderColor3 = Color3.fromRGB(96, 110, 138),
		Text = "", FontFace = font(14, false), TextSize = 14, TextColor3 = C.text,
		TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Center, ClearTextOnFocus = false, TextTruncate = Enum.TextTruncate.AtEnd,
	}, {})
	addressBox.Parent = addrWrap
	ui.addressBox = addressBox
	local addrGo = Theme.new("TextButton", { Size = UDim2.fromOffset(28, 26), Position = UDim2.new(1, -33, 0.5, -13), BackgroundColor3 = C.accent, BorderSizePixel = 0, Corner = 13, Text = "→", FontFace = font(14, true), TextSize = 14, TextColor3 = C.white, AutoButtonColor = true }, {})
	addrGo.Parent = addrWrap
	addrGo.MouseButton1Click:Connect(function() submitAddress() end)
	addressBox.Focused:Connect(function() addrStroke.Color = C.accent end)
	addressBox.FocusLost:Connect(function(enter)
		addrStroke.Color = Color3.fromRGB(44, 58, 92)
		if enter then submitAddress() else refreshAddress() end
	end)

	local jsPill = Theme.new("TextButton", { Size = UDim2.fromOffset(56, 28), Position = UDim2.new(1, -150, 0, 8), BackgroundColor3 = Color3.fromRGB(30, 41, 70), BorderSizePixel = 0, Corner = 10, Text = "JS ON", FontFace = font(12, true), TextSize = 12, TextColor3 = Color3.fromRGB(199, 210, 254), AutoButtonColor = true }, {})
	jsPill.Parent = toolbar
	ui.jsPill = jsPill

	local bookmarksRow = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 30), Position = UDim2.fromOffset(0, 82), BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
	bookmarksRow.Parent = chrome
	local bx = 10
	for _, bm in ipairs(BOOKMARKS) do
		local w = math.max(44, math.ceil(TextService:GetTextSize(bm.label, 12, Theme.fontEnum("sans", false), Vector2.new(1000, 100)).X) + 20)
		local chip = Theme.new("TextButton", { Size = UDim2.fromOffset(w, 22), Position = UDim2.fromOffset(bx, 4), BackgroundColor3 = C.surface, BackgroundTransparency = 1, BorderSizePixel = 0, Corner = 8, Text = bm.label, FontFace = font(12, false), TextSize = 12, TextColor3 = C.textDim, AutoButtonColor = false }, {})
		chip.Parent = bookmarksRow
		hoverButton(chip, 1, 0, C.surface)
		chip.MouseEnter:Connect(function() chip.TextColor3 = C.text end)
		chip.MouseLeave:Connect(function() chip.TextColor3 = C.textDim end)
		local target = bm.target
		chip.MouseButton1Click:Connect(function() if state.active then navigateFromInput(state.active, target) end end)
		bx += w + 4
	end
	local blockedLabel = Theme.label({ Size = UDim2.fromOffset(170, 30), Position = UDim2.new(1, -180, 0, 0), TextSize = 11, TextColor3 = C.muted, TextXAlignment = Enum.TextXAlignment.Right, Text = "Shield OISD · 0 bloqueios" }, "")
	blockedLabel.Parent = bookmarksRow
	ui.blockedLabel = blockedLabel

	local chromeLine = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 1), Position = UDim2.fromOffset(0, CHROME_H - 1), BackgroundColor3 = C.border, BackgroundTransparency = 0.25, BorderSizePixel = 0 }, {})
	chromeLine.Parent = chrome

	local pagesHost = Theme.new("Frame", { Size = UDim2.new(1, 0, 1, -CHROME_H - STATUS_H), Position = UDim2.fromOffset(0, CHROME_H), BackgroundColor3 = Color3.fromRGB(9, 14, 26), BorderSizePixel = 0, ClipsDescendants = true }, {})
	pagesHost.Parent = win
	ui.pagesHost = pagesHost

	local loadingBar = Theme.new("Frame", { Size = UDim2.new(0.28, 0, 0, 3), Position = UDim2.new(-0.3, 0, 0, 0), BackgroundColor3 = C.accent2, BorderSizePixel = 0, ZIndex = 90, Visible = false }, {})
	loadingBar.Parent = pagesHost
	Theme.gradient(loadingBar, C.accent, C.accent2, 0)
	ui.loadingBar = loadingBar

	local drawer = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 152), Position = UDim2.new(0, 0, 1, -152), BackgroundColor3 = Color3.fromRGB(5, 9, 18), BackgroundTransparency = 0.03, BorderSizePixel = 0, ZIndex = 80, Visible = false }, {})
	drawer.Parent = pagesHost
	ui.drawer = drawer
	local drawerLine = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = C.borderHi, BorderSizePixel = 0, ZIndex = 81 }, {})
	drawerLine.Parent = drawer
	local drawerTitle = Theme.label({ Size = UDim2.fromOffset(140, 28), Position = UDim2.fromOffset(14, 0), FontFace = font(12, true), TextSize = 12, TextColor3 = C.accent2, Text = "Console TinyJS", ZIndex = 82 }, "")
	drawerTitle.Parent = drawer
	local consoleMeta = Theme.label({ Size = UDim2.new(1, -320, 0, 28), Position = UDim2.fromOffset(150, 0), TextSize = 11, TextColor3 = C.muted, Text = "0 logs", ZIndex = 82 }, "")
	consoleMeta.Parent = drawer
	local consoleClear = Theme.new("TextButton", { Size = UDim2.fromOffset(66, 22), Position = UDim2.new(1, -146, 0, 3), BackgroundColor3 = C.surface, BorderSizePixel = 0, Corner = 8, Text = "Limpar", FontFace = font(11, true), TextSize = 11, TextColor3 = C.textDim, AutoButtonColor = true, ZIndex = 82 }, {})
	consoleClear.Parent = drawer
	local consoleClose = Theme.new("TextButton", { Size = UDim2.fromOffset(28, 24), Position = UDim2.new(1, -34, 0, 2), BackgroundColor3 = C.surface, BackgroundTransparency = 1, BorderSizePixel = 0, Corner = 8, Text = "×", FontFace = font(16, true), TextSize = 16, TextColor3 = C.textDim, AutoButtonColor = true, ZIndex = 82 }, {})
	consoleClose.Parent = drawer
	local logScroll = Theme.new("ScrollingFrame", { Size = UDim2.new(1, -20, 1, -34), Position = UDim2.fromOffset(10, 30), BackgroundTransparency = 1, BorderSizePixel = 0, CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y, ScrollBarThickness = 4, ScrollBarImageColor3 = C.borderHi, ZIndex = 82 }, {})
	logScroll.Parent = drawer
	Theme.list(logScroll, { dir = Enum.FillDirection.Vertical, padding = 2 })
	ui.consoleMeta = consoleMeta; ui.logScroll = logScroll
	consoleClear.MouseButton1Click:Connect(function()
		local tab = state.active
		if tab then tab.consoleLogs = {} end
		updateConsole()
	end)
	consoleClose.MouseButton1Click:Connect(function()
		state.consoleOpen = false
		updateConsole()
	end)

	local statusBar = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, STATUS_H), Position = UDim2.new(0, 0, 1, -STATUS_H), BackgroundColor3 = Color3.fromRGB(10, 15, 27), BorderSizePixel = 0 }, {})
	statusBar.Parent = win
	local sbLine = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 1), BackgroundColor3 = C.border, BackgroundTransparency = 0.35, BorderSizePixel = 0 }, {})
	sbLine.Parent = statusBar
	local statusLabel = Theme.label({ Size = UDim2.new(1, -320, 1, 0), Position = UDim2.fromOffset(12, 0), TextSize = 11, TextColor3 = C.muted, Text = "Pronto" }, "")
	statusLabel.Parent = statusBar
	ui.statusLabel = statusLabel
	local sbBtns = Theme.new("Frame", { Size = UDim2.fromOffset(300, STATUS_H), Position = UDim2.new(1, -300, 0, 0), BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
	sbBtns.Parent = statusBar

	local function sbBtn(text, x, w, cb, color)
		local b = Theme.new("TextButton", { Size = UDim2.fromOffset(w, 20), Position = UDim2.fromOffset(x, 3), BackgroundColor3 = C.surface, BackgroundTransparency = 1, BorderSizePixel = 0, Corner = 6, Text = text, FontFace = font(11, true), TextSize = 11, TextColor3 = color or C.textDim, AutoButtonColor = false }, {})
		b.Parent = sbBtns
		hoverButton(b, 1, 0, C.surface)
		b.MouseButton1Click:Connect(cb)
		return b
	end
	sbBtn("A−", 8, 30, function() changeZoom(-0.1) end)
	local zoomLbl = Theme.label({ Size = UDim2.fromOffset(44, STATUS_H), Position = UDim2.fromOffset(38, 0), TextSize = 11, FontFace = font(11, true), TextColor3 = C.textDim, TextXAlignment = Enum.TextXAlignment.Center, Text = "100%" }, "")
	zoomLbl.Parent = sbBtns
	sbBtn("A+", 82, 30, function() changeZoom(0.1) end)
	sbBtn("Console", 120, 62, function() state.consoleOpen = not state.consoleOpen; updateConsole() end, C.accent2)
	ui.visualBtn = sbBtn("Visual", 192, 62, function() toggleVisual() end, C.violet)
	ui.zoomLbl = zoomLbl

	local toast = Theme.new("Frame", { Size = UDim2.new(0, 10, 0, 34), Position = UDim2.new(0.5, 0, 1, -40), AnchorPoint = Vector2.new(0.5, 1), BackgroundColor3 = Color3.fromRGB(15, 23, 42), BorderSizePixel = 0, Corner = 12, Visible = false, ZIndex = 120, AutomaticSize = Enum.AutomaticSize.X }, {})
	toast.Parent = win
	Theme.stroke(toast, C.borderHi, 1); Theme.padding(toast, { 0, 16, 0, 16 })
	local toastLbl = Theme.label({ Size = UDim2.new(1, 0, 1, 0), FontFace = font(13, true), TextSize = 13, TextColor3 = C.text, TextXAlignment = Enum.TextXAlignment.Center, Text = "", ZIndex = 121 }, "")
	toastLbl.Parent = toast
	ui.toast = toast; ui.toastLbl = toastLbl
end

function showToast(text)
	local toast = ui.toast
	if not toast then return end
	state.toastToken += 1
	local token = state.toastToken
	ui.toastLbl.Text = tostring(text)
	toast.Visible = true
	task.delay(2.8, function()
		if state.toastToken == token and ui.toast then ui.toast.Visible = false end
	end)
end

-- Status / shield ------------------------------------------------------------
local function updateShield()
	local online = state.gatewayOnline
	local pill, stroke, dot, label = ui.shieldPill, ui.shieldStroke, ui.shieldDot, ui.shieldLabel
	if not pill then return end
	if online == true then
		pill.BackgroundColor3 = Color3.fromRGB(8, 47, 40); pill.BackgroundTransparency = 0.15
		stroke.Color = C.green; stroke.Transparency = 0.45
		dot.BackgroundColor3 = C.green
		label.Text = "SHIELD OISD"; label.TextColor3 = Color3.fromRGB(167, 243, 208)
	elseif online == false then
		pill.BackgroundColor3 = Color3.fromRGB(69, 26, 3); pill.BackgroundTransparency = 0.1
		stroke.Color = C.amber; stroke.Transparency = 0.4
		dot.BackgroundColor3 = C.amber
		label.Text = "SEM GATEWAY"; label.TextColor3 = Color3.fromRGB(253, 230, 138)
	else
		pill.BackgroundColor3 = Color3.fromRGB(30, 41, 59); pill.BackgroundTransparency = 0.2
		stroke.Color = C.borderHi; stroke.Transparency = 0.5
		dot.BackgroundColor3 = C.muted
		label.Text = "CONECTANDO"; label.TextColor3 = C.textDim
	end
	if ui.blockedLabel then ui.blockedLabel.Text = "Shield OISD · " .. tostring(state.blockedCount) .. (state.blockedCount == 1 and " bloqueio" or " bloqueios") end
end

local function refreshStatus(silent, attempt)
	attempt = attempt or 0
	task.spawn(function()
		local t0 = os.clock()
		local res = Net.status()
		state.gatewayLatency = math.floor((os.clock() - t0) * 1000)
		if res and res.ok then
			state.gatewayOnline = true
			state.status = res
		else
			state.gatewayOnline = false
			state.status = nil
			-- Cold starts na Vercel podem falhar na primeira tentativa; tenta de novo algumas vezes.
			if attempt < 4 then
				task.delay(2.2, function() refreshStatus(true, attempt + 1) end)
			end
		end
		updateShield()
		local tab = state.active
		if tab and tab.kind == "home" and tab.hIndex == 1 and #tab.history <= 1 then
			if not (ui.addressBox and ui.addressBox:IsFocused()) and tab.homeNeedsStatus ~= false then
				tab.homeNeedsStatus = false
				showHome(tab, true)
			end
		end
	end)
end

-- Console --------------------------------------------------------------------
local LOG_COLORS = { log = Color3.fromRGB(203, 213, 225), info = Color3.fromRGB(147, 197, 253), warn = Color3.fromRGB(251, 191, 36), error = Color3.fromRGB(248, 113, 113) }

local function addConsoleLog(tab, level, msg)
	if not tab then return end
	level = level or "log"
	tab.consoleLogs = tab.consoleLogs or {}
	tab.consoleLogs[#tab.consoleLogs + 1] = { level = level, text = tostring(msg) }
	if #tab.consoleLogs > 240 then table.remove(tab.consoleLogs, 1) end
	if state.consoleOpen and state.active == tab then
		local scroll = ui.logScroll
		if scroll then
			local line = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, TextSize = 12, FontFace = Theme.font("mono", false, false), TextColor3 = LOG_COLORS[level] or LOG_COLORS.log, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "[" .. level .. "] " .. tostring(msg) }, "")
			line.Parent = scroll
			task.defer(function() if scroll.Parent then scroll.CanvasPosition = Vector2.new(0, math.max(0, scroll.AbsoluteCanvasSize.Y)) end end)
			local warns, errs = 0, 0
			for _, l in ipairs(tab.consoleLogs) do if l.level == "warn" then warns += 1 elseif l.level == "error" then errs += 1 end end
			ui.consoleMeta.Text = tostring(#tab.consoleLogs) .. " logs · " .. tostring(warns) .. " avisos · " .. tostring(errs) .. " erros"
		end
	end
end

function updateConsole()
	local drawer, scroll = ui.drawer, ui.logScroll
	if not drawer then return end
	local tab = state.active
	if not state.consoleOpen or not tab then
		drawer.Visible = false
		return
	end
	drawer.Visible = true
	for _, c in ipairs(scroll:GetChildren()) do if c:IsA("TextLabel") then c:Destroy() end end
	local logs = tab.consoleLogs or {}
	local warns, errs = 0, 0
	for _, l in ipairs(logs) do
		if l.level == "warn" then warns += 1 elseif l.level == "error" then errs += 1 end
		local line = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, TextWrapped = true, TextSize = 12, FontFace = Theme.font("mono", false, false), TextColor3 = LOG_COLORS[l.level] or LOG_COLORS.log, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "[" .. l.level .. "] " .. l.text }, "")
		line.Parent = scroll
	end
	if #logs == 0 then
		local empty = Theme.label({ Size = UDim2.new(1, 0, 0, 24), TextSize = 12, FontFace = Theme.font("mono", false, false), TextColor3 = C.muted, Text = "Sem logs nesta aba. console.log(...) aparece aqui." }, "")
		empty.Parent = scroll
	end
	ui.consoleMeta.Text = tostring(#logs) .. " logs · " .. tostring(warns) .. " avisos · " .. tostring(errs) .. " erros"
	task.defer(function()
		if scroll.Parent then scroll.CanvasPosition = Vector2.new(0, math.max(0, scroll.AbsoluteCanvasSize.Y)) end
	end)
end

-- Tab rendering ---------------------------------------------------------------
local function stopLoadingBar()
	if ui.loadingBar then ui.loadingBar.Visible = false end
end
local function startLoadingBar()
	if ui.loadingBar then ui.loadingBar.Visible = true end
end

local function tabScrollY(tab)
	if tab.rc and tab.rc.scroll and tab.rc.scroll.Parent then return tab.rc.scroll.CanvasPosition.Y end
	return 0
end

local function cleanupTabRender(tab)
	tab.visual = false
	tab.visualLoading = false
	tab.visualToken = (tab.visualToken or 0) + 1
	if tab.runtime then
		pcall(function() tab.runtime:destroy() end)
		tab.runtime = nil
	end
	pcall(Media.pauseAll)
	if tab.rc and tab.rc.closePopup then pcall(tab.rc.closePopup) end
	for _, fn in ipairs(tab.cleanup or {}) do pcall(fn) end
	tab.cleanup = {}
	tab.rc = nil
end

local function updateTabChrome(tab)
	if not tab.el then return end
	local active = state.active == tab
	tab.titleLbl.Text = tab.title or "Nova aba"
	tab.titleLbl.TextColor3 = active and C.text or C.textDim
	tab.dot.BackgroundColor3 = tab.loading and C.amber or hashColor(tab.displayUrl ~= "" and tab.displayUrl or tab.title)
	tab.dot.BackgroundTransparency = 0
	tab.el.BackgroundColor3 = active and C.win or C.chrome
	tab.el.BackgroundTransparency = active and 0 or 1
	tab.elStroke.Transparency = active and 0 or 1
end

refreshAddress = function()
	local tab = state.active
	local box, lockLabel, lockDot = ui.addressBox, ui.lockLabel, ui.lockDot
	if not tab or not box then return end
	if box:IsFocused() then return end
	if tab.kind == "home" then
		box.Text = ""
		lockLabel.Text = "INÍCIO"; lockLabel.TextColor3 = C.accent; lockDot.BackgroundColor3 = C.accent
	else
		box.Text = tab.displayUrl or ""
		local u = tab.displayUrl or ""
		if u:sub(1, 6) == "https:" then
			lockLabel.Text = "HTTPS"; lockLabel.TextColor3 = C.green; lockDot.BackgroundColor3 = C.green
		elseif u:sub(1, 5) == "tb://" then
			lockLabel.Text = "LOCAL"; lockLabel.TextColor3 = C.violet; lockDot.BackgroundColor3 = C.violet
		else
			lockLabel.Text = "HTTP"; lockLabel.TextColor3 = C.amber; lockDot.BackgroundColor3 = C.amber
		end
	end
end

refreshNavButtons = function()
	local tab = state.active
	if not tab then return end
	local canBack = tab.hIndex > 1
	local canFwd = tab.hIndex < #tab.history
	ui.backBtn.TextColor3 = canBack and C.text or Color3.fromRGB(70, 84, 110)
	ui.fwdBtn.TextColor3 = canFwd and C.text or Color3.fromRGB(70, 84, 110)
	ui.reloadBtn.TextColor3 = C.text
	ui.homeBtn.TextColor3 = C.text
	ui.jsPill.Text = tab.jsEnabled and "JS ON" or "JS OFF"
	ui.jsPill.Size = UDim2.fromOffset(tab.jsEnabled and 56 or 60, 28)
	ui.jsPill.Position = UDim2.new(1, tab.jsEnabled and -150 or -154, 0, 8)
	if tab.jsEnabled then
		ui.jsPill.BackgroundColor3 = Color3.fromRGB(30, 41, 70); ui.jsPill.TextColor3 = Color3.fromRGB(199, 210, 254)
	else
		ui.jsPill.BackgroundColor3 = Color3.fromRGB(38, 45, 62); ui.jsPill.TextColor3 = C.muted
	end
	ui.zoomLbl.Text = tostring(math.floor((tab.zoom or 1) * 100 + 0.5)) .. "%"
	if ui.visualBtn then ui.visualBtn.TextColor3 = tab.visual and C.violet or C.textDim end
end

local function setActiveTab(tab)
	state.active = tab
	for _, t in ipairs(state.tabs) do
		t.viewport.Visible = (t == tab)
		updateTabChrome(t)
	end
	if tab then
		refreshAddress()
		refreshNavButtons()
		if tab.loading then startLoadingBar() else stopLoadingBar() end
		updateConsole()
	end
end

local scheduleRerender, submitForm

local function onFocus(el, cursor)
	local tab = state.active
	if tab then tab.focusEl = el; tab.focusCursor = cursor or (#Renderer.domText(el) + 1) end
end

local function handleDomEvent(tab, el, evType, extra)
	if evType == "click" or evType == "keydown" then tab.focusEl = nil end
	if tab.runtime then
		local prevented = tab.runtime:dispatch(el, evType, extra)
		if tab.runtime:consumeDirty() then
			scheduleRerender(tab)
		end
		return prevented
	end
	return false
end

local function refreshMeta(tab)
	if not tab or state.active ~= tab then return end
	local tree = tab.tree
	if tab.kind == "page" and tree and tree.meta then
		local m = tree.meta
		local parts = {}
		local host = hostOfDisplay(tab.displayUrl ~= "" and tab.displayUrl or (tree.url or ""))
		if host ~= "" then table.insert(parts, host) end
		if m.blocks then table.insert(parts, tostring(m.blocks) .. " blocos") end
		if m.scripts and m.scripts > 0 then table.insert(parts, tostring(m.scripts) .. " script(s) TinyJS") end
		if m.blockedSubresources and m.blockedSubresources > 0 then table.insert(parts, tostring(m.blockedSubresources) .. " sub-recurso(s) bloqueado(s)") end
		if m.ms then table.insert(parts, tostring(m.ms) .. " ms") end
		ui.statusLabel.Text = table.concat(parts, "  ·  ")
	end
end

local function destroyViewportChildren(tab)
	for _, c in ipairs(tab.viewport:GetChildren()) do c:Destroy() end
end

local function paintTab(tab, opts)
	opts = opts or {}
	local oldY = opts.preserveScroll or 0
	local viewport = tab.viewport
	local rc = Renderer.render(viewport, tab.dom, {
		zoom = tab.zoom, tabId = tab.id, cleanup = tab.cleanup,
		preserveScrollY = oldY, focusEl = tab.focusEl, focusCursor = tab.focusCursor,
		onNavigate = function(url) navigateFromInput(tab, url) end,
		onSubmit = function(btnEl) submitForm(tab, btnEl) end,
		onDomEvent = function(el, evType, extra) return handleDomEvent(tab, el, evType, extra) end,
		onFocus = onFocus,
		onRerender = function() scheduleRerender(tab) end,
	})
	tab.rc = rc
end

local function rerenderTab(tab)
	if tab.closed or tab.kind ~= "page" or not tab.dom or tab.visual then return end
	local y = tabScrollY(tab)
	paintTab(tab, { preserveScroll = y })
	refreshMeta(tab)
end

scheduleRerender = function(tab)
	if tab.rerenderQueued or tab.closed then return end
	tab.rerenderQueued = true
	task.defer(function()
		tab.rerenderQueued = false
		if not tab.closed and tab.kind == "page" and tab.dom then
			rerenderTab(tab)
		end
	end)
end

-- Visual mode (tinybrowser WASM screenshots) -----------------------------------
local exitVisual, enterVisual
local function cleanupGuiOnly(tab)
	pcall(Media.pauseAll)
	if tab.rc and tab.rc.closePopup then pcall(tab.rc.closePopup) end
	for _, fn in ipairs(tab.cleanup or {}) do pcall(fn) end
	tab.cleanup = {}
	tab.rc = nil
end

local function visualViewportSize(tab)
	local vw = tab.viewport.AbsoluteSize.X; if vw < 100 then vw = ui.pagesHost.AbsoluteSize.X end
	local vh = tab.viewport.AbsoluteSize.Y; if vh < 100 then vh = ui.pagesHost.AbsoluteSize.Y end
	return vw, vh
end

local function showVisualLoading(tab)
	local vw, vh = visualViewportSize(tab)
	local root = Theme.new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(7, 10, 20), BorderSizePixel = 0 }, {})
	root.Parent = tab.viewport
	Theme.gradient(root, Color3.fromRGB(30, 27, 75), Color3.fromRGB(7, 10, 20), 90)
	local cardW = math.min(540, vw - 44)
	local card = Theme.new("Frame", { Size = UDim2.new(0, cardW, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), BackgroundColor3 = Color3.fromRGB(15, 23, 42), BorderSizePixel = 0, Corner = 18 }, {})
	card.Parent = root
	Theme.stroke(card, C.violet, 1, 0.45); Theme.padding(card, 24); Theme.list(card, { dir = Enum.FillDirection.Vertical, padding = 10 })
	local pill = Theme.pill(card, { size = UDim2.fromOffset(236, 24), bg = Color3.fromRGB(76, 29, 149), color = Color3.fromRGB(221, 214, 254), textSize = 11, bold = true, stroke = C.violet }, "MODO VISUAL · TINYBROWSER WASM")
	pill.LayoutOrder = 1
	local title = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 2, FontFace = font(23, true), TextSize = 23, TextColor3 = C.white, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "Capturando a página com o motor real…" }, "")
	title.Parent = card
	local desc = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 3, TextWrapped = true, TextSize = 14, TextColor3 = Color3.fromRGB(203, 213, 225), TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "O gateway está executando o tinybrowser (QuickJS-ng em WebAssembly) para renderizar HTML, CSS e JavaScript desta página. Cada requisição passa pelo Shield OISD. Costuma levar de 2 a 5 segundos." }, "")
	desc.Parent = card
	local note = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 4, TextWrapped = true, TextSize = 12, FontFace = Theme.font("mono", false, false), TextColor3 = C.violet, Text = "@tinybrowser/wasm 0.0.24 · captura estática · Modo Estruturado continua disponível" }, "")
	note.Parent = card
	local btnRow = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 40), LayoutOrder = 5, BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
	btnRow.Parent = card
	local cancel = Theme.new("TextButton", { Size = UDim2.fromOffset(170, 38), BackgroundColor3 = Color3.fromRGB(30, 41, 59), BorderSizePixel = 0, Corner = 10, Text = "Cancelar e voltar", FontFace = font(13, true), TextSize = 13, TextColor3 = C.text, AutoButtonColor = true }, {})
	Theme.stroke(cancel, C.borderHi, 1); cancel.Parent = btnRow
	cancel.MouseButton1Click:Connect(function() exitVisual(tab) end)
end

local function showVisualError(tab, res)
	local vw, vh = visualViewportSize(tab)
	local root = Theme.new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(7, 10, 20), BorderSizePixel = 0 }, {})
	root.Parent = tab.viewport
	Theme.gradient(root, Color3.fromRGB(58, 24, 20), Color3.fromRGB(7, 10, 20), 90)
	local cardW = math.min(560, vw - 44)
	local card = Theme.new("Frame", { Size = UDim2.new(0, cardW, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.fromScale(0.5, 0.5), BackgroundColor3 = Color3.fromRGB(15, 23, 42), BorderSizePixel = 0, Corner = 18 }, {})
	card.Parent = root
	Theme.stroke(card, C.amber, 1, 0.45); Theme.padding(card, 24); Theme.list(card, { dir = Enum.FillDirection.Vertical, padding = 10 })
	local pill = Theme.pill(card, { size = UDim2.fromOffset(190, 24), bg = Color3.fromRGB(120, 53, 15), color = Color3.fromRGB(253, 230, 138), textSize = 11, bold = true, stroke = C.amber }, "MODO VISUAL · FALHOU")
	pill.LayoutOrder = 1
	local title = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 2, FontFace = font(23, true), TextSize = 23, TextColor3 = C.white, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "O tinybrowser não conseguiu capturar esta página" }, "")
	title.Parent = card
	local msg = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 3, TextWrapped = true, TextSize = 14, TextColor3 = Color3.fromRGB(203, 213, 225), TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = tostring(res.message or res.error or "Erro desconhecido") }, "")
	msg.Parent = card
	local btnRow = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 40), LayoutOrder = 4, BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
	btnRow.Parent = card
	local retry = Theme.new("TextButton", { Size = UDim2.fromOffset(140, 38), BackgroundColor3 = C.accent, BorderSizePixel = 0, Corner = 10, Text = "Tentar de novo", FontFace = font(13, true), TextSize = 13, TextColor3 = C.white, AutoButtonColor = true }, {})
	retry.Parent = btnRow
	retry.MouseButton1Click:Connect(function() enterVisual(tab, true) end)
	local back = Theme.new("TextButton", { Size = UDim2.fromOffset(190, 38), Position = UDim2.fromOffset(150, 0), BackgroundColor3 = Color3.fromRGB(30, 41, 59), BorderSizePixel = 0, Corner = 10, Text = "Voltar ao modo estruturado", FontFace = font(13, true), TextSize = 13, TextColor3 = C.text, AutoButtonColor = true }, {})
	Theme.stroke(back, C.borderHi, 1); back.Parent = btnRow
	back.MouseButton1Click:Connect(function() exitVisual(tab) end)
end

local function buildVisualShell(tab, res, ei)
	local vw, vh = visualViewportSize(tab)
	destroyViewportChildren(tab)
	local root = Theme.new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(7, 10, 20), BorderSizePixel = 0 }, {})
	root.Parent = tab.viewport

	-- header
	local header = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 66), BackgroundColor3 = Color3.fromRGB(15, 23, 42), BorderSizePixel = 0 }, {})
	header.Parent = root
	Theme.gradient(header, Color3.fromRGB(24, 20, 58), Color3.fromRGB(15, 23, 42), 0)
	local pill = Theme.pill(header, { size = UDim2.fromOffset(238, 20), position = UDim2.fromOffset(14, 9), textSize = 10, bg = Color3.fromRGB(76, 29, 149), color = Color3.fromRGB(221, 214, 254), bold = true, stroke = C.violet }, "MODO VISUAL · TINYBROWSER WASM")
	local titleLbl = Theme.label({ Size = UDim2.new(1, -340, 0, 24), Position = UDim2.fromOffset(14, 32), FontFace = font(16, true), TextSize = 16, TextColor3 = C.white, Text = res.title or tab.title or res.finalUrl or "", TextTruncate = Enum.TextTruncate.AtEnd }, "")
	titleLbl.Parent = header
	local refreshBtn = Theme.new("TextButton", { Size = UDim2.fromOffset(100, 34), Position = UDim2.new(1, -236, 0, 16), BackgroundColor3 = Color3.fromRGB(30, 41, 59), BorderSizePixel = 0, Corner = 10, Text = "Atualizar", FontFace = font(13, true), TextSize = 13, TextColor3 = C.text, AutoButtonColor = true }, {})
	Theme.stroke(refreshBtn, C.borderHi, 1); refreshBtn.Parent = header
	refreshBtn.MouseButton1Click:Connect(function() enterVisual(tab, true) end)
	local backBtn = Theme.new("TextButton", { Size = UDim2.fromOffset(132, 34), Position = UDim2.new(1, -132, 0, 16), BackgroundColor3 = C.violet, BorderSizePixel = 0, Corner = 10, Text = "Modo estruturado", FontFace = font(13, true), TextSize = 13, TextColor3 = Color3.fromRGB(17, 12, 40), AutoButtonColor = true }, {})
	backBtn.Parent = header
	backBtn.MouseButton1Click:Connect(function() exitVisual(tab) end)

	local blocked = res.blockedSubresources or 0
	local metaParts = { res.engine or "tinybrowser-wasm", "captura " .. tostring(res.w) .. "×" .. tostring(res.h) .. " px", tostring(res.ms or 0) .. " ms" }
	if blocked > 0 then table.insert(metaParts, tostring(blocked) .. " sub-recurso(s) bloqueado(s) pelo Shield OISD") end
	local meta = Theme.label({ Size = UDim2.new(1, -28, 0, 26), Position = UDim2.fromOffset(14, 66), FontFace = Theme.font("mono", false, false), TextSize = 11, TextColor3 = Color3.fromRGB(148, 163, 184), Text = table.concat(metaParts, "  ·  "), TextTruncate = Enum.TextTruncate.AtEnd }, "")
	meta.Parent = root
	local metaStrip = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 26), Position = UDim2.fromOffset(0, 66), BackgroundColor3 = Color3.fromRGB(9, 14, 26), BorderSizePixel = 0 }, {})
	metaStrip.Parent = root
	meta.Parent = metaStrip

	local scroll = Theme.new("ScrollingFrame", { Size = UDim2.new(1, 0, 1, -92), Position = UDim2.fromOffset(0, 92), BackgroundColor3 = Color3.fromRGB(8, 12, 24), BorderSizePixel = 0, CanvasSize = UDim2.new(0, 0, 0, 0), AutomaticCanvasSize = Enum.AutomaticSize.Y, ScrollingDirection = Enum.ScrollingDirection.Y, ScrollingEnabled = true, ScrollBarThickness = 6, ScrollBarImageColor3 = C.borderHi }, {})
	scroll.Parent = root

	local margin = 18
	local contentW = math.min(vw - margin * 2, 840)
	local cardW = math.min(contentW, 800)
	local content = Theme.new("Frame", { Size = UDim2.new(0, cardW, 0, 0), Position = UDim2.fromOffset(math.floor((vw - cardW) / 2), 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
	content.Parent = scroll
	Theme.padding(content, { 16, 0, 28, 0 })

	local card = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, BackgroundColor3 = Color3.fromRGB(15, 23, 42), BorderSizePixel = 0, Corner = 14 }, {})
	card.Parent = content
	Theme.stroke(card, Color3.fromRGB(59, 48, 110), 1.2); Theme.padding(card, 10)
	Theme.list(card, { dir = Enum.FillDirection.Vertical, padding = 8 })

	local chromeRow = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 20), BackgroundTransparency = 1, BorderSizePixel = 0, LayoutOrder = 1 }, {})
	chromeRow.Parent = card
	for i, col in ipairs({ Color3.fromRGB(248, 113, 113), Color3.fromRGB(251, 191, 36), Color3.fromRGB(52, 211, 153) }) do
		local dot = Theme.new("Frame", { Size = UDim2.fromOffset(8, 8), Position = UDim2.fromOffset((i - 1) * 13, 6), BackgroundColor3 = col, BackgroundTransparency = 0.15, Corner = 4, BorderSizePixel = 0 }, {})
		dot.Parent = chromeRow
	end
	local urlLbl = Theme.label({ Size = UDim2.new(1, -70, 0, 20), Position = UDim2.fromOffset(52, 0), FontFace = Theme.font("mono", false, false), TextSize = 11, TextColor3 = Color3.fromRGB(148, 163, 184), Text = res.finalUrl or res.url or tab.displayUrl or "", TextTruncate = Enum.TextTruncate.AtEnd }, "")
	urlLbl.Parent = chromeRow

	local innerW = cardW - 20
	local dispW = innerW
	local dispH = math.max(80, math.floor(dispW * (res.h / math.max(1, res.w))))
	local imgHolder = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, dispH), LayoutOrder = 2, BackgroundColor3 = Color3.fromRGB(8, 12, 24), BorderSizePixel = 0, Corner = 10, ClipsDescendants = true }, {})
	imgHolder.Parent = card
	local img = Theme.new("ImageLabel", { Size = UDim2.fromScale(1, 1), BackgroundTransparency = 1, BorderSizePixel = 0, ImageContent = Content.fromObject(ei), ScaleType = Enum.ScaleType.Fit }, {})
	img.Parent = imgHolder

	local caption = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 3, TextWrapped = true, TextSize = 12, TextColor3 = Color3.fromRGB(122, 136, 162), TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = "Renderizado pelo motor real do tinybrowser (@tinybrowser/wasm, QuickJS-ng) dentro do gateway, com cada requisição passando pelo Shield OISD. É uma captura estática: use o Modo Estruturado para clicar, rolar e interagir." }, "")
	caption.Parent = card

	if state.active == tab then
		ui.statusLabel.Text = "Modo Visual (tinybrowser WASM)  ·  " .. tostring(res.ms or 0) .. " ms  ·  " .. tostring(blocked) .. " bloqueio(s) em sub-recursos  ·  " .. tostring(res.engine or "")
		if ui.visualBtn then ui.visualBtn.TextColor3 = C.violet end
	end
end

exitVisual = function(tab)
	if not tab or tab.closed then return end
	if not tab.visual then return end
	tab.visual = false
	tab.visualLoading = false
	tab.visualToken = (tab.visualToken or 0) + 1
	stopLoadingBar()
	destroyViewportChildren(tab)
	if tab.kind == "page" and tab.dom then
		paintTab(tab, { preserveScroll = tab.visualScrollY or 0 })
		refreshMeta(tab)
	end
	if ui.visualBtn then ui.visualBtn.TextColor3 = C.textDim end
end

enterVisual = function(tab, refresh)
	if not tab or tab.closed then return end
	if tab.kind ~= "page" then showToast("Abra uma página da web para usar o Modo Visual"); return end
	local url = tab.displayUrl or ""
	if not url:match("^https?://") then showToast("O Modo Visual funciona em páginas http(s) externas"); return end
	if tab.visualLoading then return end
	if not tab.visual then tab.visualScrollY = tabScrollY(tab) end
	tab.visual = true
	tab.visualLoading = true
	tab.visualToken = (tab.visualToken or 0) + 1
	local token = tab.visualToken
	cleanupGuiOnly(tab)
	destroyViewportChildren(tab)
	showVisualLoading(tab)
	if state.active == tab then ui.statusLabel.Text = "Modo Visual · capturando com tinybrowser WASM…" end
	if ui.visualBtn then ui.visualBtn.TextColor3 = C.violet end
	task.spawn(function()
		local res = Net.shot(url, 480)
		if tab.closed or token ~= tab.visualToken then return end
		tab.visualLoading = false
		if not res or not res.ok then
			showVisualError(tab, res or {})
			return
		end
		local ei, derr = Media.editableFromBase64(res.data, res.w, res.h)
		if not ei then
			showVisualError(tab, { message = "Falha ao pintar a captura: " .. tostring(derr) })
			return
		end
		buildVisualShell(tab, res, ei)
	end)
end

toggleVisual = function()
	local tab = state.active
	if not tab then return end
	if tab.visual then exitVisual(tab) else enterVisual(tab, false) end
end

local function renderTree(tab, tree)
	cleanupTabRender(tab)
	tab.kind = "page"
	tab.tree = tree
	tab.focusEl = nil; tab.focusCursor = nil
	tab.runtime = nil
	destroyViewportChildren(tab)
	tab.dom = Renderer.newDom(tree)
	paintTab(tab, {})
	local scripts = tree.scripts or {}
	if tab.jsEnabled and #scripts > 0 then
		local rt = TinyJS.new({
			domRoot = tab.dom, url = tree.url or tab.displayUrl or "", title = tree.title or tab.title or "",
			onLog = function(level, msg) addConsoleLog(tab, level, msg) end,
			onTitle = function(t)
				tab.title = tostring(t)
				updateTabChrome(tab)
			end,
			onDirty = function() scheduleRerender(tab) end,
			onAlert = function(msg) showToast(msg) end,
			onNavigate = function(u) navigateFromInput(tab, u) end,
		})
		tab.runtime = rt
		rt:runScripts(scripts)
		if rt:consumeDirty() then
			paintTab(tab, { preserveScroll = tabScrollY(tab) })
		end
	end
	refreshMeta(tab)
end

local function buildMessagePage(tab, cfg)
	cleanupTabRender(tab)
	tab.kind = "error"
	tab.dom = nil
	destroyViewportChildren(tab)
	local viewport = tab.viewport
	local vw = viewport.AbsoluteSize.X; if vw < 100 then vw = ui.pagesHost.AbsoluteSize.X end
	local vh = viewport.AbsoluteSize.Y; if vh < 100 then vh = ui.pagesHost.AbsoluteSize.Y end
	local root = Theme.new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(8, 12, 24), BorderSizePixel = 0 }, {})
	root.Parent = viewport
	Theme.gradient(root, cfg.bg1 or Color3.fromRGB(22, 24, 58), Color3.fromRGB(8, 12, 24), 90)
	local orb = Theme.new("Frame", { Size = UDim2.fromOffset(340, 340), Position = UDim2.new(0.5, -170, 0, -160), BackgroundColor3 = cfg.accent, BackgroundTransparency = 0.9, Corner = 170, BorderSizePixel = 0 }, {})
	orb.Parent = root
	local cardW = math.min(600, vw - 48)
	local card = Theme.new("Frame", { Size = UDim2.new(0, cardW, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, AnchorPoint = Vector2.new(0.5, 0.5), Position = UDim2.new(0.5, 0, 0.5, -10), BackgroundColor3 = Color3.fromRGB(15, 23, 42), BackgroundTransparency = 0.06, BorderSizePixel = 0, Corner = 18 }, {})
	card.Parent = root
	Theme.stroke(card, cfg.accent, 1, 0.5)
	Theme.padding(card, { 26, 28, 26, 28 })
	Theme.list(card, { dir = Enum.FillDirection.Vertical, padding = 10, halign = Enum.HorizontalAlignment.Left })

	local pill = Theme.pill(card, { size = UDim2.new(0, cfg.pillWidth or 190, 0, 24), bg = cfg.pillBg, color = cfg.accent, textSize = 11, bold = true, stroke = cfg.accent }, cfg.pill)
	pill.LayoutOrder = 1
	local icon = Theme.new("Frame", { Size = UDim2.fromOffset(56, 56), BackgroundColor3 = cfg.accent, BackgroundTransparency = 0.85, Corner = 28, BorderSizePixel = 0, LayoutOrder = 2 }, {})
	icon.Parent = card
	local iconTxt = Theme.label({ Size = UDim2.fromScale(1, 1), FontFace = font(26, true), TextSize = 26, TextColor3 = cfg.accent, TextXAlignment = Enum.TextXAlignment.Center, TextYAlignment = Enum.TextYAlignment.Center, Text = cfg.glyph or "!" }, "")
	iconTxt.Parent = icon
	local title = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 3, FontFace = font(27, true), TextSize = 27, TextColor3 = C.white, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = cfg.title }, "")
	title.Parent = card
	if cfg.host and cfg.host ~= "" then
		local hostLbl = Theme.label({ Size = UDim2.new(1, 0, 0, 22), LayoutOrder = 4, FontFace = font(16, true), TextSize = 16, TextColor3 = cfg.accent, Text = cfg.host, TextTruncate = Enum.TextTruncate.AtEnd }, "")
		hostLbl.Parent = card
	end
	local desc = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 5, FontFace = font(14, false), TextSize = 14, TextColor3 = Color3.fromRGB(203, 213, 225), TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = cfg.message }, "")
	desc.Parent = card
	if cfg.detail and cfg.detail ~= "" then
		local detail = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 6, FontFace = Theme.font("mono", false, false), TextSize = 12, TextColor3 = C.muted, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = cfg.detail }, "")
		detail.Parent = card
	end
	local btnRow = Theme.new("Frame", { Size = UDim2.new(1, 0, 0, 42), LayoutOrder = 7, BackgroundTransparency = 1, BorderSizePixel = 0 }, {})
	btnRow.Parent = card
	local bx = 0
	for _, b in ipairs(cfg.buttons or {}) do
		local w = math.max(110, math.ceil(TextService:GetTextSize(b.label, 14, Theme.fontEnum("sans", true), Vector2.new(1000, 100)).X) + 36)
		local btn = Theme.new("TextButton", { Size = UDim2.fromOffset(w, 40), Position = UDim2.fromOffset(bx, 0), BackgroundColor3 = b.primary and C.accent or Color3.fromRGB(30, 41, 59), BorderSizePixel = 0, Corner = 11, Text = b.label, FontFace = font(14, true), TextSize = 14, TextColor3 = C.white, AutoButtonColor = true }, {})
		if not b.primary then Theme.stroke(btn, C.borderHi, 1) end
		btn.Parent = btnRow
		local cb = b.onClick
		btn.MouseButton1Click:Connect(function() cb() end)
		bx += w + 10
	end
	local footer = Theme.label({ Size = UDim2.new(1, 0, 0, 0), AutomaticSize = Enum.AutomaticSize.Y, LayoutOrder = 8, FontFace = font(12, false), TextSize = 12, TextColor3 = C.muted, TextWrapped = true, TextXAlignment = Enum.TextXAlignment.Left, TextYAlignment = Enum.TextYAlignment.Top, Text = cfg.footer or "O TinyBrowser nunca executa conteúdo bloqueado: o gateway recusa o domínio antes de buscar qualquer byte." }, "")
	footer.Parent = card
	tab.rc = nil
end

local function renderFailure(tab, res, request, display)
	res = res or {}
	local err = res.error or "fetch_failed"
	tab.displayUrl = display or ""
	if err == "blocked" or res.code == "OISD_BLOCKED" then
		state.blockedCount += 1
		updateShield()
		local host = res.host or hostOfDisplay(res.url or display or "")
		local oisd = res.oisd or {}
		local entries = oisd.entries and tostring(oisd.entries) or "?"
		tab.title = "Bloqueado · " .. host
		local buttons = {}
		if tab.hIndex > 1 then table.insert(buttons, { label = "← Voltar", onClick = function() goBack(tab) end }) end
		table.insert(buttons, { label = "Ir para o início", primary = true, onClick = function() navigateFromInput(tab, "tb://home") end })
		buildMessagePage(tab, {
			accent = C.red, pill = "BLOQUEADO · SHIELD OISD", pillBg = Color3.fromRGB(127, 29, 29), pillWidth = 210,
			bg1 = Color3.fromRGB(52, 18, 34), glyph = "!",
			title = "Este domínio está bloqueado",
			host = host,
			message = "O Shield OISD bloqueou este endereço antes de qualquer requisição sair do gateway. É assim que o TinyBrowser mantém a navegação limpa e compatível com o Roblox.",
			detail = "Lista OISD (wildcard) · " .. entries .. " domínios · versão " .. tostring(oisd.version or "?") .. (res.redirectFrom and (" · redirecionamento de " .. tostring(res.redirectFrom)) or ""),
			buttons = buttons,
			footer = "O Shield OISD também bloqueia imagens, CSS e iframes de domínios listados. Redirecionamentos são verificados salto a salto.",
		})
		if tab.entry then tab.entry.payload = res; tab.entry.title = tab.title end
	elseif err == "gateway_offline" or err == "remote_failed" then
		state.gatewayOnline = false
		updateShield()
		tab.title = "Gateway offline"
		buildMessagePage(tab, {
			accent = C.amber, pill = "GATEWAY OFFLINE", pillBg = Color3.fromRGB(120, 53, 15), pillWidth = 170,
			bg1 = Color3.fromRGB(50, 32, 12), glyph = "!",
			title = "O gateway não respondeu",
			host = display or "",
			message = "O TinyBrowser precisa do gateway local para buscar páginas com HTTPS e aplicar a lista OISD. Inicie-o na pasta gateway/ com:  bun run start  (porta 48765).",
			detail = res.detail or res.message or "",
			buttons = {
				{ label = "Tentar de novo", primary = true, onClick = function() reloadTab(tab) end },
				{ label = "Início", onClick = function() navigateFromInput(tab, "tb://home") end },
			},
		})
		if tab.entry then tab.entry.payload = res; tab.entry.title = tab.title end
	else
		local host = hostOfDisplay(display or res.url or "")
		tab.title = "Erro · " .. (host ~= "" and host or "página")
		local friendly = res.message or "Falha ao carregar a página."
		if err == "timeout" then friendly = "O site demorou demais para responder (timeout do gateway)." end
		if err == "private_host" or err == "invalid_url" then friendly = "Endereço inválido ou bloqueado pelo gateway." end
		buildMessagePage(tab, {
			accent = C.accent2, pill = "ERRO AO ABRIR", pillBg = Color3.fromRGB(12, 74, 110), pillWidth = 150,
			bg1 = Color3.fromRGB(14, 34, 56), glyph = "×",
			title = "Não foi possível abrir esta página",
			host = host,
			message = friendly,
			detail = (res.error and ("código: " .. tostring(res.error)) or "") .. (res.code and res.code ~= res.error and (" · " .. tostring(res.code)) or "") .. (res.url and (" · " .. tostring(res.url)) or ""),
			buttons = {
				{ label = "Tentar de novo", primary = true, onClick = function() reloadTab(tab) end },
				{ label = "Início", onClick = function() navigateFromInput(tab, "tb://home") end },
			},
			footer = "O gateway busca a página via HTTPS e devolve HTML limpo. Erros HTTP, DNS ou timeout aparecem aqui sem derrubar o navegador; alguns sites bloqueiam requisições automatizadas com HTTP 429/403.",
		})
		if tab.entry then tab.entry.payload = res; tab.entry.title = tab.title end
	end
	refreshNavButtons()
	refreshAddress()
	updateTabChrome(tab)
	if state.active == tab then stopLoadingBar() end
end

-- Parsing input & navigation ---------------------------------------------------
local function parseInput(text)
	if type(text) ~= "string" then return nil end
	local raw = text:match("^%s*(.-)%s*$")
	if raw == "" then return nil end
	local lower = raw:lower()
	if lower == "tb://home" or lower == "about:home" or lower == "home" or lower == "início" or lower == "inicio" then
		return { request = { kind = "home" }, display = "" }
	end
	local demo = lower:match("^tb://demo/([%w_%-]+)") or lower:match("^about:demo/([%w_%-]+)") or lower:match("^demo:([%w_%-]+)")
	if demo then
		return { request = { kind = "demo", name = demo }, display = "tb://demo/" .. demo }
	end
	local sq = raw:match("^[tT][bB]://search%?q=(.*)$") or raw:match("^[aA]bout:search%?q=(.*)$")
	if sq then
		local q = urldecode(sq)
		return { request = { kind = "search", q = q }, display = "tb://search?q=" .. urlencode(q) }
	end
	if lower == "tb://search" then return { request = { kind = "search", q = "" }, display = "tb://search" } end
	if lower:match("^https?://") then
		return { request = { kind = "url", url = raw }, display = raw }
	end
	if lower:match("^[%w%-]+%.[%w%.%-]+") and not raw:find("%s") then
		local full = "https://" .. raw
		return { request = { kind = "url", url = full }, display = full }
	end
	return { request = { kind = "search", q = raw }, display = "tb://search?q=" .. urlencode(raw) }
end

local function provisionalTitle(req)
	if req.kind == "url" then local h = hostOfDisplay(req.url); return h ~= "" and h or "Carregando…" end
	if req.kind == "search" then return "Busca: " .. tostring(req.q) end
	if req.kind == "demo" then return "Lab: " .. tostring(req.name) end
	return "Nova aba"
end

local function fetchEntry(tab, entry)
	local token = tab.navToken
	entry.loading = true
	entry.tree = nil
	entry.payload = nil
	tab.loading = true
	tab.title = provisionalTitle(entry.request)
	tab.displayUrl = entry.display or ""
	if state.active == tab then startLoadingBar() end
	updateTabChrome(tab)
	if state.active == tab then refreshNavButtons(); refreshAddress() end
	local req = entry.request
	local payload = { kind = req.kind, url = req.url, q = req.q, name = req.name, js = tab.jsEnabled }
	task.spawn(function()
		local res = Net.fetch(payload)
		if tab.closed or token ~= tab.navToken then return end
		tab.loading = false
		entry.loading = false
		if state.active == tab then stopLoadingBar() end
		if res and res.ok then
			entry.tree = res
			entry.payload = nil
			entry.title = res.title or entry.title
			tab.title = entry.title
			tab.displayUrl = entry.display
			if type(res.oisd) == "table" and res.oisd.entries then
				state.gatewayOnline = true
				if state.status and state.status.oisd then
					state.status.oisd.entries = res.oisd.entries
					state.status.oisd.version = res.oisd.version
					state.status.oisd.lastModified = res.oisd.lastModified
				end
				updateShield()
			end
			renderTree(tab, res)
			if type(res.meta) == "table" and (res.meta.blockedSubresources or 0) > 0 then
				state.blockedCount += res.meta.blockedSubresources
				updateShield()
			end
			updateTabChrome(tab)
			refreshNavButtons()
			if state.active == tab then refreshAddress(); refreshMeta(tab) end
		else
			if res and (res.error == "gateway_offline" or res.error == "remote_failed") then state.gatewayOnline = false; updateShield() end
			entry.title = res and res.error == "blocked" and ("Bloqueado · " .. tostring(res.host or "")) or "Erro"
			renderFailure(tab, res, entry.request, entry.display)
			updateTabChrome(tab)
		end
	end)
end

showHome = function(tab, keepTitle)
	cleanupTabRender(tab)
	tab.kind = "home"
	tab.dom = nil
	tab.tree = nil
	tab.focusEl = nil; tab.focusCursor = nil
	tab.displayUrl = ""
	if not keepTitle then tab.title = "Nova aba" end
	destroyViewportChildren(tab)
	local vw = tab.viewport.AbsoluteSize.X
	if vw < 100 then vw = ui.pagesHost.AbsoluteSize.X end
	local vh = tab.viewport.AbsoluteSize.Y
	if vh < 100 then vh = ui.pagesHost.AbsoluteSize.Y end
	StartPage.build(tab.viewport, {
		width = vw, height = vh,
		status = state.status, gatewayOnline = state.gatewayOnline, gatewayLatency = state.gatewayLatency, blockedCount = state.blockedCount,
		onNavigate = function(target) navigateFromInput(tab, target) end,
		onSearchOrNavigate = function(text) navigateFromInput(tab, text) end,
	})
	tab.currentEntry = tab.history[tab.hIndex]
	tab.entry = tab.currentEntry
	if state.active == tab then
		stopLoadingBar(); refreshAddress(); refreshNavButtons()
		ui.statusLabel.Text = "Página inicial  ·  " .. (state.gatewayOnline == true and ("gateway online · Shield OISD " .. tostring(state.status and state.status.oisd and state.status.oisd.version or "ON")) or (state.gatewayOnline == false and "gateway offline" or "conectando ao gateway…"))
	end
	updateTabChrome(tab)
end

local function layoutTabs()
	local n = #state.order
	if n == 0 or not ui.tabsClip then return end
	local clipW = ui.tabsClip.AbsoluteSize.X
	if clipW < 100 then clipW = 500 end
	local w = math.clamp(math.floor((clipW - 4 * (n - 1)) / n), 96, 166)
	for _, t in ipairs(state.order) do
		if t.el then t.el.Size = UDim2.fromOffset(w, 30) end
	end
end

local function createTab(activate)
	state.nextId += 1
	local id = state.nextId
	local viewport = Theme.new("Frame", { Size = UDim2.fromScale(1, 1), BackgroundColor3 = Color3.fromRGB(9, 14, 26), BorderSizePixel = 0, ClipsDescendants = true, Visible = false }, {})
	viewport.Parent = ui.pagesHost

	local tab = {
		id = id, viewport = viewport, title = "Nova aba", displayUrl = "", kind = "home",
		history = {}, hIndex = 0, tree = nil, dom = nil, runtime = nil, cleanup = {}, rc = nil,
		zoom = 1, jsEnabled = true, consoleLogs = {}, loading = false, navToken = 0, closed = false,
		focusEl = nil, focusCursor = nil, rerenderQueued = false, homeNeedsStatus = true,
		visual = false, visualLoading = false, visualToken = 0, visualScrollY = 0,
	}
	table.insert(state.tabs, tab)
	table.insert(state.order, tab)

	local el = Theme.new("TextButton", { Size = UDim2.fromOffset(166, 30), BackgroundColor3 = C.win, BackgroundTransparency = 0, BorderSizePixel = 0, Corner = 10, Text = "", AutoButtonColor = false }, {})
	local elStroke = Theme.stroke(el, Color3.fromRGB(44, 58, 92), 1)
	local dot = Theme.new("Frame", { Size = UDim2.fromOffset(8, 8), Position = UDim2.fromOffset(11, 11), BackgroundColor3 = C.accent, BorderSizePixel = 0, Corner = 4 }, {})
	dot.Parent = el
	local titleLbl = Theme.label({ Size = UDim2.new(1, -50, 1, 0), Position = UDim2.fromOffset(25, 0), FontFace = font(12, false), TextSize = 12, TextColor3 = C.text, Text = "Nova aba", TextTruncate = Enum.TextTruncate.AtEnd }, "")
	titleLbl.Parent = el
	local closeBtn = Theme.new("TextButton", { Size = UDim2.fromOffset(22, 22), Position = UDim2.new(1, -24, 0.5, -11), BackgroundColor3 = C.surface, BackgroundTransparency = 1, BorderSizePixel = 0, Corner = 7, Text = "×", FontFace = font(14, true), TextSize = 14, TextColor3 = C.muted, AutoButtonColor = false }, {})
	closeBtn.Parent = el
	closeBtn.MouseEnter:Connect(function() closeBtn.BackgroundTransparency = 0; closeBtn.TextColor3 = C.red end)
	closeBtn.MouseLeave:Connect(function() closeBtn.BackgroundTransparency = 1; closeBtn.TextColor3 = C.muted end)
	el.MouseButton1Click:Connect(function()
		if state.active ~= tab then
			pcall(Media.pauseAll)
			setActiveTab(tab)
		end
	end)
	closeBtn.MouseButton1Click:Connect(function() closeTab(tab) end)
	el.MouseEnter:Connect(function() if state.active ~= tab then el.BackgroundColor3 = C.surface; el.BackgroundTransparency = 0.4 end end)
	el.MouseLeave:Connect(function() updateTabChrome(tab) end)
	el.Parent = ui.tabsClip
	tab.el = el; tab.elStroke = elStroke; tab.dot = dot; tab.titleLbl = titleLbl
	layoutTabs()

	tab.history = { { kind = "home", request = { kind = "home" }, display = "", title = "Nova aba" } }
	tab.hIndex = 1
	tab.currentEntry = tab.history[1]
	tab.entry = tab.currentEntry
	if activate ~= false then
		showHome(tab)
		setActiveTab(tab)
	else
		showHome(tab)
		tab.viewport.Visible = false
		updateTabChrome(tab)
	end
	return tab
end

function closeTab(tab)
	if tab.closed then return end
	tab.closed = true
	tab.navToken += 1
	cleanupTabRender(tab)
	pcall(Media.pauseAll)
	if tab.el then tab.el:Destroy() end
	if tab.viewport then tab.viewport:Destroy() end
	for i, t in ipairs(state.tabs) do if t == tab then table.remove(state.tabs, i); break end end
	for i, t in ipairs(state.order) do if t == tab then table.remove(state.order, i); break end end
	layoutTabs()
	if state.active == tab then
		local nxt = state.order[1]
		if nxt then setActiveTab(nxt) else createTab(true) end
	else
		refreshNavButtons()
	end
end

local function pushHistory(tab, entry, addHistory, replaceCurrent)
	if addHistory then
		for i = #tab.history, tab.hIndex + 1, -1 do table.remove(tab.history, i) end
		table.insert(tab.history, entry)
		tab.hIndex = #tab.history
	elseif replaceCurrent and tab.history[tab.hIndex] then
		tab.history[tab.hIndex] = entry
	else
		for i = #tab.history, tab.hIndex + 1, -1 do table.remove(tab.history, i) end
		table.insert(tab.history, entry)
		tab.hIndex = #tab.history
	end
	tab.currentEntry = entry
	tab.entry = entry
end

local function navigateRequest(tab, parsed, opts)
	opts = opts or {}
	local req = parsed.request
	local display = parsed.display or ""
	tab.navToken += 1
	if req.kind == "home" then
		local entry = { kind = "home", request = req, display = "", title = "Nova aba" }
		pushHistory(tab, entry, opts.addHistory ~= false, opts.replaceCurrent)
		showHome(tab)
		return
	end
	local entry = { kind = req.kind, request = req, display = display, title = provisionalTitle(req) }
	pushHistory(tab, entry, opts.addHistory ~= false, opts.replaceCurrent)
	fetchEntry(tab, entry)
end

navigateFromInput = function(tab, text)
	if not tab or tab.closed then return end
	local parsed = parseInput(text)
	if not parsed then return end
	navigateRequest(tab, parsed, { addHistory = true })
end

goBack = function(tab)
	if not tab or tab.hIndex <= 1 then return end
	tab.hIndex -= 1
	tab.navToken += 1
	local entry = tab.history[tab.hIndex]
	tab.currentEntry = entry
	tab.entry = entry
	if entry.kind == "home" then
		showHome(tab)
		return
	end
	tab.displayUrl = entry.display or ""
	if entry.tree then
		tab.loading = false
		stopLoadingBar()
		tab.title = entry.title or provisionalTitle(entry.request)
		renderTree(tab, entry.tree)
		updateTabChrome(tab); refreshAddress(); refreshNavButtons(); refreshMeta(tab)
	elseif entry.payload then
		tab.loading = false
		stopLoadingBar()
		tab.title = entry.title or "Erro"
		renderFailure(tab, entry.payload, entry.request, entry.display)
		updateTabChrome(tab)
	else
		tab.displayUrl = entry.display or ""
		fetchEntry(tab, entry)
	end
end

goForward = function(tab)
	if not tab or tab.hIndex >= #tab.history then return end
	tab.hIndex += 1
	tab.navToken += 1
	local entry = tab.history[tab.hIndex]
	tab.currentEntry = entry
	tab.entry = entry
	if entry.kind == "home" then showHome(tab); return end
	tab.displayUrl = entry.display or ""
	if entry.tree then
		tab.loading = false; stopLoadingBar()
		tab.title = entry.title or provisionalTitle(entry.request)
		renderTree(tab, entry.tree)
		updateTabChrome(tab); refreshAddress(); refreshNavButtons(); refreshMeta(tab)
	elseif entry.payload then
		tab.loading = false; stopLoadingBar()
		tab.title = entry.title or "Erro"
		renderFailure(tab, entry.payload, entry.request, entry.display)
		updateTabChrome(tab)
	else
		fetchEntry(tab, entry)
	end
end

reloadTab = function(tab)
	if not tab then return end
	local entry = tab.currentEntry or tab.history[tab.hIndex]
	if not entry then return end
	if tab.kind == "home" or entry.kind == "home" then
		tab.navToken += 1
		tab.homeNeedsStatus = true
		refreshStatus(false)
		showHome(tab, true)
		showToast("Página inicial atualizada")
		return
	end
	tab.navToken += 1
	entry.title = provisionalTitle(entry.request)
	fetchEntry(tab, entry)
end

submitAddress = function()
	local tab = state.active
	if not tab then return end
	local text = ui.addressBox.Text
	if not text or not text:match("%S") then return end
	ui.addressBox:ReleaseFocus()
	navigateFromInput(tab, text)
end

changeZoom = function(delta)
	local tab = state.active
	if not tab then return end
	if tab.visual then showToast("Saia do Modo Visual para alterar o zoom"); return end
	tab.zoom = math.clamp(math.floor(((tab.zoom or 1) + delta) * 10 + 0.5) / 10, 0.7, 1.5)
	ui.zoomLbl.Text = tostring(math.floor(tab.zoom * 100 + 0.5)) .. "%"
	if tab.kind == "page" and tab.dom then rerenderTab(tab) else showHome(tab, true) end
end

-- Form submission ---------------------------------------------------------------
submitForm = function(tab, btnEl)
	local formId = btnEl and btnEl.formId
	if not formId or not tab.rc then return end
	local controls = tab.rc.forms[formId] or {}
	local pairsList = {}
	for _, ctl in ipairs(controls) do
		if ctl ~= btnEl and ctl.name and ctl.name ~= "" then
			if ctl.kind == "check" then
				if ctl.checked then table.insert(pairsList, { ctl.name, ctl.value or "on" }) end
			elseif ctl.kind ~= "button" then
				table.insert(pairsList, { ctl.name, ctl.value or "" })
			end
		end
	end
	if btnEl.name and btnEl.name ~= "" then table.insert(pairsList, { btnEl.name, btnEl.value or "" }) end
	local parts = {}
	for _, pr in ipairs(pairsList) do table.insert(parts, urlencode(pr[1]) .. "=" .. urlencode(pr[2])) end
	local query = table.concat(parts, "&")

	local formEl = nil
	local function scan(n)
		if formEl or n.isText then return end
		if n.tag == "form" and (n.formId == formId or n.id == formId) then formEl = n; return end
		for _, c in ipairs(n.children or {}) do scan(c) end
	end
	scan(tab.dom)
	local action = formEl and ((formEl.block and formEl.block.formAction) or formEl.attrs.action) or tab.displayUrl or ""
	if action == "" or action == "#" then action = tab.displayUrl or "" end
	if action:sub(1, 5) == "tb://search" then
		local q = ""
		for _, pr in ipairs(pairsList) do if pr[1] == "q" then q = pr[2]; break end end
		if q == "" and pairsList[1] then q = pairsList[1][2] end
		navigateRequest(tab, { request = { kind = "search", q = q }, display = "tb://search?q=" .. urlencode(q) }, { addHistory = true })
		return
	end
	if action == "" then showToast("Formulário sem action"); return end
	local method = formEl and formEl.block and formEl.block.formMethod or "get"
	if method == "post" then addConsoleLog(tab, "warn", "Formulário POST convertido em GET pelo TinyBrowser") end
	local full = action
	if type(full) == "string" and not full:match("^%a[%w+.-]*://") then full = "https://" .. full end
	if query ~= "" then full = full .. (full:find("?", 1, true) and "&" or "?") .. query end
	local parsed = parseInput(full)
	if parsed then navigateRequest(tab, parsed, { addHistory = true }) end
end

-- Toolbar / chrome events -------------------------------------------------------
local function wireShell()
	ui.newTabBtn.MouseButton1Click:Connect(function() createTab(true) end)
	ui.jsPill.MouseButton1Click:Connect(function()
		local tab = state.active
		if not tab then return end
		tab.jsEnabled = not tab.jsEnabled
		refreshNavButtons()
		showToast(tab.jsEnabled and "TinyJS ativado para os próximos carregamentos" or "TinyJS desativado para os próximos carregamentos")
	end)
	pcall(function()
		ui.pagesHost:GetPropertyChangedSignal("AbsoluteSize"):Connect(function()
			if not state.active then return end
			layoutTabs()
			state.layoutDebounce += 1
			local token = state.layoutDebounce
			task.delay(0.22, function()
				if token ~= state.layoutDebounce or not state.active then return end
				local tab = state.active
				if tab.kind == "home" then
					showHome(tab, true)
				elseif tab.kind == "page" and tab.dom then
					rerenderTab(tab)
				end
			end)
		end)
	end)
end

local function startAnimation()
	RunService.RenderStepped:Connect(function()
		local bar = ui.loadingBar
		if bar and bar.Visible then
			local t = (tick() * 1.15) % 1
			bar.Position = UDim2.new(t * 1.3 - 0.3, 0, 0, 0)
		end
	end)
end

buildShell()
wireShell()
startAnimation()
updateShield()
refreshStatus(true)
createTab(true)