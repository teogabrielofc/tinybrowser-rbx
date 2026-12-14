-- Net.luau: client wrapper around the server RemoteFunctions.

local ReplicatedStorage = game:GetService("ReplicatedStorage")
local remotes = ReplicatedStorage:WaitForChild("TinyBrowserRemotes")
local fetchFn = remotes:WaitForChild("Fetch")
local imageFn = remotes:WaitForChild("Image")
local statusFn = remotes:WaitForChild("Status")
local shotFn = remotes:WaitForChild("Shot")

local Net = {}

local function offline(err)
	return { ok = false, error = "remote_failed", message = "Falha ao falar com o servidor do jogo: " .. tostring(err) }
end

function Net.fetch(request)
	local ok, res = pcall(function() return fetchFn:InvokeServer(request) end)
	if ok and type(res) == "table" then return res end
	return offline(res)
end

function Net.image(url, width)
	local ok, res = pcall(function() return imageFn:InvokeServer(url, width or 360) end)
	if ok and type(res) == "table" then return res end
	return offline(res)
end

function Net.shot(url, width)
	local ok, res = pcall(function() return shotFn:InvokeServer(url, width or 480) end)
	if ok and type(res) == "table" then return res end
	return offline(res)
end

function Net.status()
	local ok, res = pcall(function() return statusFn:InvokeServer() end)
	if ok and type(res) == "table" then return res end
	return offline(res)
end

return Net
