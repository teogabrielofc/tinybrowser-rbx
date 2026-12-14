-- TinyBrowserServer.luau (Script em ServerScriptService)
-- Faz a ponte entre o cliente e o gateway HTTPS/OISD, com cache e protecao contra o personagem morrer.

local Players = game:GetService("Players")
local HttpService = game:GetService("HttpService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")

-- A URL e o token do gateway ficam no ModuleScript GatewayConfig (fora do git; veja GatewayConfig.example.luau).
local GatewayConfig = require(script.Parent:WaitForChild("GatewayConfig"))
local GATEWAY_URL = GatewayConfig.GATEWAY_URL or "http://127.0.0.1:48765"
local GATEWAY_TOKEN = GatewayConfig.GATEWAY_TOKEN or ""

-- Personagem nunca morre: nao carrega personagem automaticamente e, se algum existir, fica invencivel.
pcall(function() Players.CharacterAutoLoads = false end)
pcall(function() workspace.FallenPartsDestroyHeight = -math.huge end)

local function ensureFloor()
	if workspace:FindFirstChild("TinyBrowserFloor") then return end
	local floor = Instance.new("Part")
	floor.Name = "TinyBrowserFloor"
	floor.Size = Vector3.new(512, 4, 512)
	floor.Position = Vector3.new(0, -2, 0)
	floor.Anchored = true
	floor.CanCollide = true
	floor.TopSurface = Enum.SurfaceType.Smooth
	floor.BottomSurface = Enum.SurfaceType.Smooth
	floor.Color = Color3.fromRGB(15, 23, 42)
	floor.Material = Enum.Material.SmoothPlastic
	floor.Parent = workspace
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "TinyBrowserSpawn"
	spawn.Size = Vector3.new(12, 1, 12)
	spawn.Position = Vector3.new(0, 1.5, 0)
	spawn.Anchored = true
	spawn.Neutral = true
	spawn.Duration = 0
	spawn.Transparency = 1
	spawn.CanCollide = true
	spawn.Parent = workspace
end
ensureFloor()

local function protectCharacter(character)
	local humanoid = character:WaitForChild("Humanoid", 6)
	if humanoid then
		humanoid.MaxHealth = 1e9
		humanoid.Health = 1e9
		pcall(function() humanoid:SetStateEnabled(Enum.HumanoidStateType.Dead, false) end)
		humanoid.HealthChanged:Connect(function(h)
			if h < humanoid.MaxHealth then humanoid.Health = humanoid.MaxHealth end
		end)
	end
end
Players.PlayerAdded:Connect(function(plr)
	if plr.Character then protectCharacter(plr.Character) end
	plr.CharacterAdded:Connect(protectCharacter)
end)

-- Remotes ---------------------------------------------------------------------
local old = ReplicatedStorage:FindFirstChild("TinyBrowserRemotes")
if old then old:Destroy() end
local remotes = Instance.new("Folder")
remotes.Name = "TinyBrowserRemotes"
remotes.Parent = ReplicatedStorage

local function makeRemote(className, name, cb)
	local r = Instance.new(className)
	r.Name = name
	if className == "RemoteFunction" then r.OnServerInvoke = cb end
	r.Parent = remotes
	return r
end

-- HTTP helper -------------------------------------------------------------------
local function encode(s)
	return HttpService:UrlEncode(tostring(s or ""))
end

local function gatewayGet(path)
	local lastErr = "falha desconhecida"
	for attempt = 1, 3 do
		local ok, res = pcall(function()
			return HttpService:RequestAsync({
				Url = GATEWAY_URL .. path,
				Method = "GET",
				Headers = GATEWAY_TOKEN ~= "" and { Accept = "application/json", ["x-tb-token"] = GATEWAY_TOKEN } or { Accept = "application/json" },
			})
		end)
		if ok and type(res) == "table" then
			local body = res.Body or ""
			local decOk, data = pcall(function() return HttpService:JSONDecode(body) end)
			if decOk and type(data) == "table" then
				return data, nil, false
			end
			local code = res.StatusCode
			lastErr = "gateway respondeu HTTP " .. tostring(code) .. " sem JSON valido"
			if code and code >= 400 and code < 500 then
				return nil, lastErr, false
			end
		else
			lastErr = tostring(res)
		end
		if attempt < 3 then task.wait(0.8) end
	end
	return nil, lastErr, true
end

local function pruneCache(cache, maxEntries)
	local count = 0
	local oldestKey, oldestAt = nil, math.huge
	for k, v in pairs(cache) do
		count += 1
		if v.at < oldestAt then oldestAt = v.at; oldestKey = k end
	end
	if count > maxEntries and oldestKey then cache[oldestKey] = nil end
end

local pageCache = {}
local imageCache = {}
local PAGE_TTL = 90
local IMAGE_TTL = 600

local function offlineResult(detail)
	return { ok = false, error = "gateway_offline", code = "gateway_offline", message = "Nao foi possivel conectar ao gateway do TinyBrowser", detail = tostring(detail or "") }
end

-- Fetch remote -----------------------------------------------------------------
local fetchFn
fetchFn = makeRemote("RemoteFunction", "Fetch", function(player, request)
	if type(request) ~= "table" then return { ok = false, error = "invalid_request", message = "Requisicao invalida" } end
	local kind = tostring(request.kind or "")
	local js = request.js ~= false
	local path
	if kind == "url" then
		local url = tostring(request.url or "")
		if #url == 0 or #url > 2048 then return { ok = false, error = "invalid_url", message = "URL invalida" } end
		path = "/fetch?url=" .. encode(url) .. "&js=" .. (js and "1" or "0")
	elseif kind == "search" then
		local q = tostring(request.q or "")
		if #q > 200 then q = q:sub(1, 200) end
		path = "/search?q=" .. encode(q)
	elseif kind == "demo" then
		local name = tostring(request.name or ""):lower()
		if not name:match("^[%w_%-]+$") then return { ok = false, error = "invalid_demo", message = "Demo invalida" } end
		path = "/demo/" .. name
	else
		return { ok = false, error = "invalid_request", message = "Tipo de requisicao desconhecido: " .. kind }
	end

	local now = os.time()
	local cached = pageCache[path]
	if cached and (now - cached.at) < PAGE_TTL then
		return cached.data
	end
	local data, err, offline = gatewayGet(path)
	if not data then
		if offline then return offlineResult(err) end
		return { ok = false, error = "gateway_error", message = err or "Erro no gateway" }
	end
	if data.ok == true then
		pageCache[path] = { at = now, data = data }
		pruneCache(pageCache, 70)
	end
	return data
end)

-- Image remote -----------------------------------------------------------------
local imageFn = makeRemote("RemoteFunction", "Image", function(player, url, width)
	if type(url) ~= "string" or #url == 0 or #url > 2048 then return { ok = false, error = "invalid_url", message = "URL de imagem invalida" } end
	if not url:match("^https?://") then return { ok = false, error = "invalid_url", message = "Imagem precisa ser http(s)" } end
	width = math.clamp(tonumber(width) or 360, 64, 480)
	local path = "/img?u=" .. encode(url) .. "&w=" .. tostring(math.floor(width))
	local now = os.time()
	local cached = imageCache[path]
	if cached and (now - cached.at) < IMAGE_TTL then
		return cached.data
	end
	local data, err, offline = gatewayGet(path)
	if not data then
		if offline then return offlineResult(err) end
		return { ok = false, error = "gateway_error", message = err or "Erro no gateway" }
	end
	if data.ok == true then
		imageCache[path] = { at = now, data = data }
		pruneCache(imageCache, 50)
	end
	return data
end)

-- Visual mode remote (tinybrowser WASM no gateway) ------------------------------
local shotCache = {}
local SHOT_TTL = 300
makeRemote("RemoteFunction", "Shot", function(player, url, width)
	if type(url) ~= "string" or #url == 0 or #url > 2048 then return { ok = false, error = "invalid_url", message = "URL invalida" } end
	if not url:match("^https?://") then return { ok = false, error = "invalid_url", message = "Modo visual exige URL http(s)" } end
	width = math.clamp(tonumber(width) or 480, 320, 560)
	local path = "/shot?url=" .. encode(url) .. "&w=" .. tostring(math.floor(width))
	local now = os.time()
	local cached = shotCache[path]
	if cached and (now - cached.at) < SHOT_TTL then
		return cached.data
	end
	local data, err, offline = gatewayGet(path)
	if not data then
		if offline then return offlineResult(err) end
		return { ok = false, error = "gateway_error", message = err or "Erro no gateway" }
	end
	if data.ok == true then
		shotCache[path] = { at = now, data = data }
		pruneCache(shotCache, 10)
	end
	return data
end)

-- Status remote ----------------------------------------------------------------
makeRemote("RemoteFunction", "Status", function(player)
	local data, err, offline = gatewayGet("/health")
	if not data then
		if offline then return offlineResult(err) end
		return { ok = false, error = "gateway_error", message = err or "Erro no gateway" }
	end
	return data
end)

print("[TinyBrowser] servidor pronto · gateway:", GATEWAY_URL, "· personagem invencivel ativo")