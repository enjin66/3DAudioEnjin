-- Builds 3DAudioEnjin_Showcase.rbxl from the sources in this repository. Run from the repository root:
--   lune run build_showcase.luau
-- The world is Roblox's Baseplate template: the textured grey baseplate, a SpawnLocation, the template's lighting
-- and sky. The module goes to ReplicatedStorage["3DAudioEnjin"], the Bacon avatar to
-- ReplicatedStorage["3DAudioEnjinShowcase"] and the showcase client to StarterPlayerScripts.

local fs = require("@lune/fs")
local roblox = require("@lune/roblox")
local Instance = roblox.Instance
local Vector3 = roblox.Vector3
local CFrame = roblox.CFrame
local Color3 = roblox.Color3
local Enum = roblox.Enum

local OUT = "3DAudioEnjin_Showcase.rbxl"
local MODULE_DIR = "src/3DAudioEnjin"

local game = Instance.new("DataModel")
local workspace = game:GetService("Workspace")
local rs = game:GetService("ReplicatedStorage")

-- the Baseplate template's world ------------------------------------------------------------------------
local baseplate = Instance.new("Part")
baseplate.Name = "Baseplate"
baseplate.Anchored = true
baseplate.Locked = true
baseplate.Size = Vector3.new(2048, 16, 2048)
baseplate.CFrame = CFrame.new(0, -8, 0) -- Lune saves CFrame, not Position
baseplate.Color = Color3.fromRGB(91, 91, 91)
baseplate.Material = Enum.Material.Plastic
baseplate.TopSurface = Enum.SurfaceType.Smooth
baseplate.BottomSurface = Enum.SurfaceType.Smooth
baseplate.Parent = workspace
local grid = Instance.new("Texture")
grid.Name = "Texture"
grid.Texture = "rbxassetid://6372755229"
grid.Color3 = Color3.new(0, 0, 0)
grid.Transparency = 0.8
grid.StudsPerTileU = 8
grid.StudsPerTileV = 8
grid.Face = Enum.NormalId.Top
grid.Parent = baseplate

local spawn = Instance.new("SpawnLocation")
spawn.Name = "SpawnLocation"
spawn.Anchored = true
spawn.Size = Vector3.new(12, 1, 12)
spawn.CFrame = CFrame.new(0, 0.5, 0)
spawn.Color = Color3.fromRGB(163, 162, 165)
spawn.Material = Enum.Material.Plastic
spawn.TopSurface = Enum.SurfaceType.Smooth
spawn.BottomSurface = Enum.SurfaceType.Smooth
spawn.Parent = workspace
local spawnDecal = Instance.new("Decal")
spawnDecal.Name = "Decal"
spawnDecal.Texture = "rbxasset://textures/SpawnLocation.png"
spawnDecal.Face = Enum.NormalId.Top
spawnDecal.Parent = spawn

local lighting = game:GetService("Lighting")
lighting.Ambient = Color3.fromRGB(70, 70, 70)
lighting.OutdoorAmbient = Color3.fromRGB(70, 70, 70)
lighting.Brightness = 3
lighting.ClockTime = 14.5
lighting.GeographicLatitude = 0
lighting.EnvironmentDiffuseScale = 1
lighting.EnvironmentSpecularScale = 1
lighting.GlobalShadows = true
lighting.ShadowSoftness = 0.2
lighting.Technology = Enum.Technology.Future
local sky = Instance.new("Sky")
sky.Name = "Sky"
for _, face in { "Bk", "Ft", "Lf", "Rt" } do
	sky["Skybox" .. face] = "rbxassetid://6444884337"
end
sky.SkyboxDn = "rbxassetid://6444884785"
sky.SkyboxUp = "rbxassetid://6412503613"
sky.SunTextureId = "rbxassetid://6196665106"
sky.MoonTextureId = "rbxassetid://6444320592"
sky.SunAngularSize = 11
sky.MoonAngularSize = 11
sky.StarCount = 3000
sky.Parent = lighting
local atmosphere = Instance.new("Atmosphere")
atmosphere.Name = "Atmosphere"
atmosphere.Density = 0.3
atmosphere.Offset = 0.25
atmosphere.Color = Color3.fromRGB(199, 199, 199)
atmosphere.Decay = Color3.fromRGB(106, 112, 125)
atmosphere.Glare = 0
atmosphere.Haze = 0
atmosphere.Parent = lighting
local bloom = Instance.new("BloomEffect")
bloom.Name = "Bloom"
bloom.Intensity = 1
bloom.Size = 24
bloom.Threshold = 2
bloom.Parent = lighting
local dof = Instance.new("DepthOfFieldEffect")
dof.Name = "DepthOfField"
dof.Enabled = false
dof.FarIntensity = 0.1
dof.FocusDistance = 0.05
dof.InFocusRadius = 30
dof.NearIntensity = 0.75
dof.Parent = lighting
local sunRays = Instance.new("SunRaysEffect")
sunRays.Name = "SunRays"
sunRays.Intensity = 0.01
sunRays.Spread = 0.1
sunRays.Parent = lighting

-- the module's stock path uses the engine's Acoustic Simulation (off in the template)
game:GetService("SoundService").AcousticSimulationEnabled = true

-- the Bacon avatar ------------------------------------------------------------------------------------------
local assets = Instance.new("Folder")
assets.Name = "3DAudioEnjinShowcase"
assets.Parent = rs

local list = roblox.deserializeModel(fs.readFile("showcase/bacon_r15.rbxm"))
assert(#list == 1 and list[1].Name == "Bacon", "showcase/bacon_r15.rbxm: expected one model named Bacon")
local bacon = list[1]
local humanoid = bacon:FindFirstChildOfClass("Humanoid")
assert(humanoid, "Bacon has no Humanoid")
humanoid.DisplayDistanceType = Enum.HumanoidDisplayDistanceType.None
humanoid.HealthDisplayType = Enum.HumanoidHealthDisplayType.AlwaysOff
for _, p in bacon:GetDescendants() do
	if p:IsA("BasePart") then
		p.Anchored = false
	end
end
local hrp = bacon:FindFirstChild("HumanoidRootPart")
assert(hrp, "Bacon has no HumanoidRootPart")
local feet = Instance.new("Attachment") -- footsteps sound from here
feet.Name = "Feet"
feet.CFrame = CFrame.new(0, -2.7, 0)
feet.Parent = hrp
local rightHand = bacon:FindFirstChild("RightHand")
local grip = rightHand and rightHand:FindFirstChild("RightGripAttachment")
assert(grip, "Bacon has no RightHand.RightGripAttachment")
local shot = Instance.new("Attachment") -- gunshots sound from here; there is no gun model
shot.Name = "Gunshot"
shot.CFrame = grip.CFrame
shot.Parent = rightHand
bacon.Parent = assets

-- the module: init.luau becomes the ModuleScript, the other files its children ------------------------------
local module = Instance.new("ModuleScript")
module.Name = "3DAudioEnjin"
module.Source = fs.readFile(MODULE_DIR .. "/init.luau")
for _, file in fs.readDir(MODULE_DIR) do
	if file ~= "init.luau" and string.sub(file, -5) == ".luau" then
		local child = Instance.new("ModuleScript")
		child.Name = string.sub(file, 1, -6)
		child.Source = fs.readFile(MODULE_DIR .. "/" .. file)
		child.Parent = module
	end
end
module.Parent = rs

local client = Instance.new("LocalScript")
client.Name = "ShowcaseClient"
client.Source = fs.readFile("showcase/ShowcaseClient.client.luau")
local playerScripts = Instance.new("StarterPlayerScripts") -- a fresh DataModel has none
playerScripts.Parent = game:GetService("StarterPlayer")
client.Parent = playerScripts

fs.writeFile(OUT, roblox.serializePlace(game))
print("wrote " .. OUT)
