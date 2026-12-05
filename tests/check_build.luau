-- Checks 3DAudioEnjin_Showcase.rbxl after a build: the world is the Baseplate template and nothing else, the Bacon
-- has its sound attachments, the module tree matches src, and the panel has its rows.
-- Run from the repository root: lune run build_showcase.luau && lune run tests/check_build.luau
local fs = require("@lune/fs")
local roblox = require("@lune/roblox")

local game = roblox.deserializePlace(fs.readFile("3DAudioEnjin_Showcase.rbxl"))
local failures = 0
local function check(name: string, ok: boolean, detail: string?)
	print(string.format("%s  %s%s", if ok then "ok  " else "FAIL", name, if detail then "  (" .. detail .. ")" else ""))
	if not ok then
		failures += 1
	end
end

-- the world: a baseplate and a spawn, nothing else
local workspace = game:GetService("Workspace")
local names = {}
for _, c in workspace:GetChildren() do
	table.insert(names, c.ClassName .. " " .. c.Name)
end
table.sort(names)
check("Workspace holds only the baseplate and the spawn", #names == 2 and names[1] == "Part Baseplate" and names[2] == "SpawnLocation SpawnLocation", table.concat(names, ", "))
local baseplate = workspace:FindFirstChild("Baseplate")
check("baseplate top at y = 0", baseplate ~= nil and math.abs(baseplate.CFrame.Position.Y + baseplate.Size.Y / 2) < 1e-3)
check("baseplate has its grid texture", baseplate ~= nil and baseplate:FindFirstChildOfClass("Texture") ~= nil)
local sky = game:GetService("Lighting"):FindFirstChildOfClass("Sky")
check("Lighting has a Sky", sky ~= nil)

-- the Bacon and its sound attachments (no gun model)
local assets = game:GetService("ReplicatedStorage"):FindFirstChild("3DAudioEnjinShowcase")
local bacon = assets and assets:FindFirstChild("Bacon")
check("Bacon in ReplicatedStorage[\"3DAudioEnjinShowcase\"]", bacon ~= nil)
local hrp = bacon and bacon:FindFirstChild("HumanoidRootPart")
local hand = bacon and bacon:FindFirstChild("RightHand")
check("Bacon has HumanoidRootPart.Feet", hrp ~= nil and hrp:FindFirstChild("Feet") ~= nil)
check("Bacon has RightHand.Gunshot", hand ~= nil and hand:FindFirstChild("Gunshot") ~= nil)
check("Bacon is R15", bacon ~= nil and bacon:FindFirstChildOfClass("Humanoid").RigType == roblox.Enum.HumanoidRigType.R15)
local parts = 0
if bacon then
	for _, d in bacon:GetDescendants() do
		if d:IsA("BasePart") then
			parts += 1
		end
	end
end
check("Bacon has no extra parts (16 body and hair meshes + root)", parts == 17, parts .. " parts")

-- the module tree, unchanged from src
local module = game:GetService("ReplicatedStorage"):FindFirstChild("3DAudioEnjin")
check("ReplicatedStorage[\"3DAudioEnjin\"] is a ModuleScript", module ~= nil and module.ClassName == "ModuleScript")
for name, file in { init = "init.luau", Model = "Model.luau", Chain = "Chain.luau", Occlusion = "Occlusion.luau" } do
	local inst = if name == "init" then module else module and module:FindFirstChild(name)
	check("3DAudioEnjin " .. name .. " matches src", inst ~= nil and inst.Source == fs.readFile("src/3DAudioEnjin/" .. file))
end
check("module defines setListener", module ~= nil and string.find(module.Source, "function AudioEnjin:setListener(", 1, true) ~= nil)

-- the panel
local playerScripts = game:GetService("StarterPlayer"):FindFirstChild("StarterPlayerScripts")
local client = playerScripts and playerScripts:FindFirstChild("ShowcaseClient")
check("ShowcaseClient in StarterPlayerScripts", client ~= nil and client.ClassName == "LocalScript")
local src = if client then client.Source else ""
check("client requires the module by its name", string.find(src, 'require(ReplicatedStorage:WaitForChild("3DAudioEnjin"))', 1, true) ~= nil)
for _, text in { 'addSource("Footsteps"', 'addSource("Gunshots"', '"PhonesOn"', '"ItdOn"', '"WallsOn"', '"ReverbOn"', '"ListenerCharacter"', '"VoicesUp"', '"ResetAll"', "audio:setListener(head)" } do
	check("panel has " .. text, string.find(src, text, 1, true) ~= nil)
end
for _, text in { "River", "Fountain", "Growl", "noise", "tone", "Tests." } do
	check("panel has no " .. text, string.find(src, text, 1, true) == nil)
end

assert(failures == 0, failures .. " build check(s) failed")
print("build checks passed")
